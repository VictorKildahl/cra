import CraEngine
import Foundation

enum SuggestionKind: Equatable {
    case switchToTab(UUID)
    case archived(UUID)
    case history
    case navigate
    case search
    case topDomain
    case command(String)
    case switchSpace(UUID)
    case moveToSpace(UUID)
    case revealFolder(UUID)
    case moveToFolder(UUID)
}

struct Suggestion: Identifiable, Equatable {
    let id: String
    let kind: SuggestionKind
    let title: String
    var subtitle: String
    let url: String?
    var faviconKey: String?
    let symbol: String?
    let trailing: String?
    var score: Double
    var spaceID: UUID? = nil
    /// Matched only as scattered letters ("pota" in "grænselandsPOrTAl"): listed after the
    /// search engine's suggestions, which Arc shows instead of such matches.
    var loose = false
    /// A search engine's suggestion that is an address (a `.history` row the user may never have visited).
    var fromSearchEngine = false
    /// A space's row: the space's name, drawn in a pill after "Focus on" with its icon, as Arc does.
    var pillName: String? = nil
    /// A command whose name the typed text starts (CraCore CommandBarRanking.namedCommand lifts it over the pages, #1775).
    var startsName = false
    /// A site the user may never have been to, whose icon is not asked for (SiteIconQueue): anything but
    /// one of the user's tabs, archived tabs or visited pages.
    var isPresetSite: Bool {
        switch kind {
        case .switchToTab, .archived: return false
        case .history: return fromSearchEngine
        default: return true
        }
    }
    var tabID: UUID? {
        if case .switchToTab(let id) = kind { return id }
        return nil
    }
    /// A row that opens a page (a tab, an archived tab, history, an address, a top site), not a search or a command:
    /// what ⇧⌘C copies with the bar open (CraCore CopyURL, #1758).
    var isPage: Bool {
        switch kind {
        case .switchToTab, .archived, .history, .navigate, .topDomain: return true
        default: return false
        }
    }
}

struct SuggestionResult {
    var items: [Suggestion] = []
    /// Host (or more) to complete the typed text to, e.g. "github.com".
    var inlineCompletion: String?
    /// The row that supplies `inlineCompletion` (listed first): a held list keeps the completion only while that
    /// row is listed (CraCore CommandBarRelist.completion).
    var completionRowID: String?
    /// What Tab scopes the bar to ("Search YouTube  Tab", "Search Tabs  Tab").
    var scope: CommandBarScope?
    /// Whether Space also scopes the bar to `scope` for the current raw query (#2048).
    var scopeAcceptsSpace = false
    var query: String = ""
}

/// What makes ⌘T feel like Arc: open tabs, archived tabs, history, the
/// typed URL or search, popular domains and commands, ranked with
/// recency/frequency/learned signals (Arc: CommandBarRanking*).
@MainActor
final class SuggestionEngine {
    unowned let store: SidebarStore
    unowned let bindings: KeyBindingRegistry
    private let remote = SearchSuggestions()
    /// The profile's whole Chromium history, beyond history.json's newest 5,000 pages (#730).
    private let chromium = ChromiumHistory()
    /// Arc's command bar always shows five rows; search suggestions make up what the
    /// tabs, history and commands don't fill, so the bar keeps its height while you type.
    /// More rows than that scroll behind them (CraCore CommandBarRowWindow, #805).
    static let maxRows = CommandBarRowWindow.visibleRows
    /// "Open in Safari's Engine" or "Open in Chromium" for the page in front, nil for no such command
    /// (#1203; MainWindowController.safariEngineCommandTitle).
    var safariEngineCommand: () -> String? = { nil }
    /// The extensions of the browser window's page in front, as Arc's "Extension: <name>" rows (ExtensionCommand, #1580).
    var extensionCommands: () -> [ExtensionCommand.Item] = { [] }
    /// Whether the icon of an extension that made a tab group is on hand for that group's row, by the group (GroupIcon).
    var groupMakerIcon: (_ extensionID: String, _ group: UUID) -> Bool = { _, _ in false }

    init(store: SidebarStore, bindings: KeyBindingRegistry) {
        self.store = store
        self.bindings = bindings
    }

    // MARK: Entry

    /// `spaceShown` is the space the bar's window shows, which "Switch to" leaves out: a Little
    /// Window's own target (#316); nil, the focused space.
    func suggestions(for rawQuery: String, mode: CommandBarMode, currentTabID: UUID?, spaceShown: UUID? = nil, folderSpace: UUID? = nil) -> SuggestionResult {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        // A typed chrome:// finds Chromium's pages, which show as cra:// (#944).
        let q = ChromePageAddress.query(query.lowercased())
        var result = SuggestionResult(query: query)
        barProfile = profile(spaceShown: spaceShown)
        let settings = store.settings
        if q.isEmpty {
            result.items = Array(recentSuggestions(excluding: currentTabID).prefix(CommandBarRowWindow.recentRows(settings)))
            // Tab on the empty field lists the actions (Arc's typeTravel), with no hint at the end of it.
            result.scope = .actions
            return result
        }

        // Hoist search engine snapshot once per query instead of copying the tuple at each use.
        let currentEngines = engines
        let shortcut = ChromiumSearchEngine.shortcut(for: query, among: currentEngines.keywords)
        let typed = shortcut.map(shortcutRow) ?? typedRow(query: query, engine: currentEngines.default)
        let index = searchIndex
        let scoreQuery = CommandBarScore.Query(q)
        let learned = store.ranking.queriesToSelected[q]
        let maxListedRows = CommandBarRowWindow.rows(settings)
        let sourceCap = max(maxListedRows * 3, 64)
        let isIncognito = incognito
        let localKey = LocalResultKey(
            query: q,
            currentTabID: currentTabID,
            spaceShown: spaceShown,
            incognito: isIncognito,
            tabStamp: index.tabs.stamp,
            archiveStamp: index.archive.stamp,
            historyStamp: index.history.stamp,
            sourceCap: sourceCap,
            folderCards: settings.folderCards,
            learned: learned
        )
        var items: [Suggestion]
        if let cached = localResultCache, cached.key == localKey {
            now = cached.scoredAt
            items = cached.items
        } else {
            // One clock reading for the keystroke, not two per matching row (#617).
            now = Date()
            localScoreCount += 1
            var local: [Suggestion] = []
            local.append(contentsOf: tabSuggestions(q, query: scoreQuery, index: index, excluding: currentTabID, learned: learned))
            // Incognito: the window's own tabs, search and commands; nothing from the normal profile.
            if !isIncognito {
                let canNarrow = narrowCache.map {
                    $0.archiveStamp == index.archive.stamp && $0.historyStamp == index.history.stamp
                        && CommandBarScore.canNarrow(from: $0.query, to: q)
                } ?? false
                let recordHits = CommandBarScore.isNarrowable(q)
                let archiveMatch = archiveSuggestions(q, query: scoreQuery, index: index,
                                                      candidateIndices: canNarrow ? narrowCache?.archiveHits : nil,
                                                      recordHits: recordHits, learned: learned, capacity: sourceCap)
                let historyMatch = historySuggestions(q, query: scoreQuery, index: index, openURLs: index.openURLs,
                                                      candidateIndices: canNarrow ? narrowCache?.historyHits : nil,
                                                      recordHits: recordHits, learned: learned, capacity: sourceCap)
                if recordHits {
                    narrowCache = QueryNarrowCache(query: q, archiveStamp: index.archive.stamp, historyStamp: index.history.stamp,
                                                   archiveHits: archiveMatch.hits, historyHits: historyMatch.hits)
                }
                local.append(contentsOf: archiveMatch.items)
                local.append(contentsOf: historyMatch.items)
                local.append(contentsOf: topDomainSuggestions(q, learned: learned))
            }
            local.append(contentsOf: commandSuggestions(q, currentTabID: currentTabID, spaceShown: spaceShown, folderCards: settings.folderCards))
            localResultCache = LocalResultCache(key: localKey, items: local, scoredAt: now)
            items = local
        }
        if !isIncognito {
            items.append(contentsOf: chromiumHistorySuggestions(q, query: scoreQuery, openURLs: index.openURLs, learned: learned))
        }

        // CommandBarDedupe.kept returns rows already sorted by descending score with stable tiebreak order.
        items = dedupe(items)

        // Arc's order: the row that supplies the inline completion comes first,
        // then what you typed, then everything else.
        var completion = incognito ? inlineCompletion(q, candidates: items)
            : typedCompletion(q, index: index, items: &items) ?? inlineCompletion(q, candidates: items)
        let endsInSpace = rawQuery.hasSuffix(" ")
        // Arc 1.171 lists a command the text names above it too: "sett" → Settings,
        // "clear" → Clear Cache and Refresh, "clear cook" → Clear Cookies and Refresh.
        // And one whose name the text starts, over the pages that outrank it: "dar" → Extension: Dark Reader (#1775).
        let namedCommandID = CommandBarRanking.namedCommand(q, in: items, named: { row in
            if case .command = row.kind { return row.score >= 68 }
            return false
        }, startsName: \.startsName).map { items[$0].id }
        let namedCommand = namedCommandID != nil
        // A space the text names, from wherever it ranked: "finan" → Focus on FINANCE (CraCore CommandBarRanking.firstRow).
        func spaceTitle(_ row: Suggestion) -> String? {
            if case .switchSpace(let id) = row.kind { return store.space(id)?.title }
            return nil
        }
        let space = CommandBarRanking.leadingSpace(q, endsInSpace: endsInSpace, in: items, spaceTitle: spaceTitle).flatMap { i in spaceTitle(items[i]).map { (index: i, name: $0) } }
        // A trailing space rejects the site's completion, as in Arc: the site stays listed, but Return searches.
        // A space the text names still leads with the completing row one down (#911).
        if endsInSpace, space == nil { completion = nil }
        if shortcut != nil { completion = nil }
        let first = shortcut != nil ? .typed : CommandBarRanking.firstRow(rawQuery, space: space, completion: completion.flatMap { c in items.firstIndex { $0.id == c.candidateID } },
                                               command: namedCommand)
        func liftNamedCommand() {
            guard let slot = CommandBarRanking.namedCommandSlot(first), let id = namedCommandID,
                  let at = items.firstIndex(where: { $0.id == id }), at != slot else { return }
            items.insert(items.remove(at: at), at: min(slot, items.count - 1))
        }
        switch first {
        case .space(let lead):
            // The row that completed the text goes one row down, and the field completes nothing: Return goes to the space.
            let focus = items.remove(at: lead)
            let completing = completion.flatMap { c in items.firstIndex { $0.id == c.candidateID } }.map { items.remove(at: $0) }
            items.insert(contentsOf: [focus, completing, typed].compactMap { $0 }, at: 0)
            completion = nil
        case .completion(let idx):
            items.insert(items.remove(at: idx), at: 0)
            items.insert(typed, at: 1)
            liftNamedCommand()
        case .command:
            liftNamedCommand()
            items.insert(typed, at: 1)
        case .typed:
            items.insert(typed, at: 0)
            if let shortcut {
                // Its page from history or the top sites would only repeat the row; an open tab still offers to switch.
                items.removeAll { ($0.kind == .history || $0.kind == .topDomain) && $0.url == shortcut.url }
                items.insert(typedRow(query: query, id: "typedSearch", engine: currentEngines.default), at: 1)
            }
        }
        // "pin to" means the folders: they come before the pages whose titles have the words (#2798).
        if let at = items.firstIndex(where: { $0.id == typed.id }) {
            items = FolderMoveTarget.leading(items, query: q, typed: at) { if case .moveToFolder = $0.kind { true } else { false } }
        }
        if case .newTab = mode, let folderSpace, let space = store.space(folderSpace) {
            // The bar shows `maxRows` rows: a folder named as typed comes first, and otherwise at most one
            // whose name has a word the query finds, so a letter or two never pushes the tabs out.
            let folders = searchableFolders(in: space, cards: settings.folderCards, siteIcons: settings.siteIconsOnFolders)
            let named = folders.filter { $0.title.lowercased() == q }
            let begins = folders.filter { f in
                f.title.lowercased() != q && FolderMoveTarget.names(q, in: f.title.lowercased())
            }
            let ranked = named + begins.prefix(1)
            let exact = !named.isEmpty
            items.insert(contentsOf: ranked, at: exact ? 0 : min(items.count, 2))
            if exact { completion = nil }
        }
        // An exact alias wins even over a named folder or an already open tab. Keep search one arrow away.
        if let url = store.quickActions.url(for: rawQuery) {
            let action = Suggestion(id: "quickAction", kind: .navigate, title: query, subtitle: url, url: url,
                                    faviconKey: FaviconKey.sectionKey(for: url), symbol: "globe", trailing: L10n.tr("Quick Action"), score: 0)
            items.removeAll { $0.id == typed.id }
            items.insert(contentsOf: [action, typed], at: 0)
            completion = nil
        } else if settings.searchSuggestions, store.quickActions.invocation(for: rawQuery, currentURL: nil) == nil {
            let at = items.firstIndex(where: \.loose) ?? items.count
            if at < Self.maxRows {
                items.insert(contentsOf: searchSuggestions(query, after: items, engine: currentEngines.default).prefix(Self.maxRows - at), at: at)
            }
        }
        // Arc Max's ChatGPT in the Command Bar (#828): "Ask ChatGPT" for what is typed, third.
        if ChatGPTCommandBar.offersAskRow(query: query, enabled: settings.chatGPTInCommandBar, looksLikeURL: isAddress(query)) {
            let site = ChatGPTCommandBar.site
            items.insert(Suggestion(id: "askChatGPT", kind: .search, title: query, subtitle: "", url: site.searchURL(query),
                                    faviconKey: site.host, symbol: "magnifyingglass", trailing: ChatGPTCommandBar.ask, score: 0),
                         at: ChatGPTCommandBar.askRowIndex(rowCount: items.count))
        }
        // Rows are scored without their subtitles; only the ones listed get them (#617). The bar holds
        // Arc's MaxSuggestions and shows five, the rest a scroll away (#805).
        result.items = items.prefix(maxListedRows).map(finished)
        result.inlineCompletion = completion?.text
        result.completionRowID = completion?.candidateID
        result.scope = TabSearchScope.isOffered(by: query) ? .tabs
            : SiteSearch.match(q, completion: completion?.text, keywords: currentEngines.keywords,
                               sites: ChatGPTCommandBar.sites(enabled: settings.chatGPTInCommandBar, among: currentEngines.sites)).map(CommandBarScope.site)
        if case .site(let site) = result.scope {
            // A dynamic alias keeps Space for its arguments; Tab can still explicitly choose the site's search.
            result.scopeAcceptsSpace = store.quickActions.invocation(for: rawQuery, currentURL: nil) == nil
                && SiteSearch.acceptsSpace(for: rawQuery, site: site, keywords: currentEngines.keywords, sites: currentEngines.sites, spaceTriggers: spaceTriggersEnabled)
        }
        return result
    }

    /// The bar scoped to a site (after Tab): the typed text searched there, and with "Past searches in site search" on
    /// (#2478) the searches made there before that it starts, from the bar's profile's history. While the field may
    /// complete (`completing`), those that begin with it are above it and the newest completes it, as in Arc.
    func suggestions(for rawQuery: String, in site: SiteSearch, completing: Bool, spaceShown: UUID? = nil) -> SuggestionResult {
        barProfile = profile(spaceShown: spaceShown)
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        var result = SuggestionResult(query: query)
        guard !query.isEmpty else { return result }
        result.items = [Suggestion(id: "typed", kind: .search, title: query, subtitle: site.rowCaption ?? "", url: site.searchURL(query),
                                   faviconKey: nil, symbol: "magnifyingglass", trailing: nil, score: 1000)]
        guard listsPastSearches, let history = SiteSearchHistory(site) else { return result }
        let pages = searchIndex.history.rows.map { (url: $0.0.url, lastVisit: $0.0.lastVisit) }
            + chromium.rows(for: query, profile: barProfile).map { (url: $0.entry.url, lastVisit: $0.entry.lastVisit) }
        let past = history.rows(typed: rawQuery, completing: completing, pages: pages, limit: CommandBarRowWindow.rows(store.settings) - 1)
        func row(_ words: String) -> Suggestion {
            Suggestion(id: "past:\(words)", kind: .search, title: words, subtitle: "", url: site.searchURL(words), faviconKey: nil,
                       symbol: "magnifyingglass", trailing: nil, score: 0)
        }
        if let first = past.above.first {
            result.items.insert(contentsOf: past.above.map(row), at: 0)
            result.inlineCompletion = first
            result.completionRowID = result.items[0].id
        }
        result.items += past.below.map(row)
        return result
    }

    /// Whether a site search lists the searches made there before (#2478). An incognito window suggests nothing from
    /// the normal profile.
    var listsPastSearches: Bool { store.settings.siteSearchHistory && !incognito }

    /// The bar scoped to a space's open tabs ("%" Tab): its favorites, pinned and today tabs but
    /// the one in front, and nothing from history, the archive or the network.
    func suggestions(for rawQuery: String, inTabsOf spaceID: UUID, currentTabID: UUID?) -> SuggestionResult {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        // A typed chrome:// finds Chromium's pages, which show as cra:// (#944).
        let q = ChromePageAddress.query(query.lowercased())
        var result = SuggestionResult(query: query)
        let tabs = store.visibleTabs(in: spaceID).filter { $0.id != currentTabID && $0.tab != nil }
        let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let scoreQuery = CommandBarScore.Query(q)
        let ranked = TabSearchScope.rank(tabs.map { tab in
            let score = q.isEmpty ? 0 : Self.score(scoreQuery, Self.searchable(title: tab.displayTitle, url: tab.tab?.url ?? ""))
            return TabSearchScope.Candidate(id: tab.id, score: score, lastActive: tab.tab?.timeLastActiveAt)
        }, typed: !q.isEmpty)
        // As many as the unscoped bar holds: five in view, the rest a scroll away (#2588).
        result.items = ranked.prefix(CommandBarRowWindow.rows(store.settings)).compactMap { byID[$0] }.map { tab in
            Suggestion(id: "tab:\(tab.id)", kind: .switchToTab(tab.id), title: tab.displayTitle, subtitle: Self.humanURL(tab.tab?.url ?? ""),
                       url: tab.tab?.url, faviconKey: tab.tab?.faviconKey, symbol: nil, trailing: L10n.tr("Switch to Tab"), score: 0, spaceID: spaceID)
        }
        return result
    }

    /// The bar scoped to actions (Tab on the empty field, Arc's typeTravel): commands, space
    /// switches and moves, the most used first, narrowed by what is typed.
    func suggestions(forActionsMatching rawQuery: String, currentTabID: UUID?, spaceShown: UUID? = nil) -> SuggestionResult {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        // A typed chrome:// finds Chromium's pages, which show as cra:// (#944).
        let q = ChromePageAddress.query(query.lowercased())
        var result = SuggestionResult(query: query)
        let rows = actionRows(q, currentTabID: currentTabID, spaceShown: spaceShown, scoped: true)
        let ranked = ActionSearchScope.rank(rows.indices.map {
            ActionSearchScope.Candidate(id: $0, score: rows[$0].suggestion.score, uses: rows[$0].uses)
        }, typed: !q.isEmpty)
        // Every one of them, as in Arc: five in view, the rest a scroll or a ↓ away (#2588).
        result.items = ranked.map { rows[$0].suggestion }
        return result
    }

    // MARK: Search index

    /// What scoring needs from a title and a URL. Worked out per keystroke for every tab,
    /// archived tab and history entry (a URL parse each) it held up typing in the command bar.
    /// A row's text for scoring, prepared once per bar opening (CraCore CommandBarScore, #617).
    typealias Searchable = CommandBarScore.Key

    private struct TabStamp: Equatable {
        let profile: UUID?
        let revision: Int
        let itemChanges: Int
        let currentSpaceOnly: Bool
        let spaceScope: UUID?
        let incognitoWindowID: UUID?
    }

    private struct ArchiveStamp: Equatable {
        let profile: UUID?
        let archiveVersion: Int
        /// The spaces whose tabs are hidden (#929).
        let lockedSpaces: Set<UUID>
        let spaceProfiles: [UUID: UUID?]
    }

    private struct HistoryStamp: Equatable {
        let profile: UUID?
        let historyVersion: Int
    }

    private struct TabSlice {
        let stamp: TabStamp
        let rows: [(SidebarItem, Searchable)]
        let openURLs: Set<String>
    }

    private struct ArchiveSlice {
        let stamp: ArchiveStamp
        let rows: [(ArchivedItem, Searchable)]
    }

    private struct HistorySlice {
        let stamp: HistoryStamp
        let rows: [(HistoryEntry, Searchable)]
        let urlSet: Set<String>
        /// The visited pages whose address was entered in the bar, for TypedCompletion (#667), with their entries.
        let typedPages: [TypedCompletion.Page]
        let typedEntries: [String: HistoryEntry]
    }

    private struct SearchIndex {
        let tabs: TabSlice
        let archive: ArchiveSlice
        let history: HistorySlice

        var openURLs: Set<String> { tabs.openURLs }
        var historyURLSet: Set<String> { history.urlSet }
        var typedPages: [TypedCompletion.Page] { history.typedPages }
        var typedEntries: [String: HistoryEntry] { history.typedEntries }
    }

    private struct QueryNarrowCache {
        let query: String
        let archiveStamp: ArchiveStamp
        let historyStamp: HistoryStamp
        let archiveHits: [Int]
        let historyHits: [Int]
    }

    private struct LocalResultKey: Equatable {
        let query: String
        let currentTabID: UUID?
        let spaceShown: UUID?
        let incognito: Bool
        let tabStamp: TabStamp
        let archiveStamp: ArchiveStamp
        let historyStamp: HistoryStamp
        let sourceCap: Int
        let folderCards: Bool
        let learned: String?
    }

    private struct LocalResultCache {
        let key: LocalResultKey
        let items: [Suggestion]
        let scoredAt: Date
    }

    /// A space's Show in Sidebar rows, made once per opening, and again when Open folders on cards is turned on or off
    /// or Site icons on folders while the bar is open, as either changes the icon of every group (`cards`, `siteIcons`).
    private var folderRows: (space: UUID, cards: Bool, siteIcons: Bool, rows: [Suggestion])?

    private func searchableFolders(in space: Space, cards: Bool, siteIcons: Bool) -> [Suggestion] {
        if let folderRows, folderRows.space == space.id, folderRows.cards == cards, folderRows.siteIcons == siteIcons {
            return folderRows.rows
        }
        var rows: [Suggestion] = []
        guard !store.isLocked(space: space.id) else { return rows }
        func collect(in parent: UUID) {
            for folder in store.children(of: parent) where folder.isFolder && !folder.isTabGroup {
                // The icon its sidebar row draws (GroupIcon): on cards a group's logo, picked icon or extension's own, and Group under it.
                let icon = GroupIcon.shown(folder, item: store.item, cards: cards, siteIcons: siteIcons,
                                           makerIcon: { groupMakerIcon($0, folder.id) }).commandBar
                rows.append(Suggestion(id: "reveal:\(folder.id)", kind: .revealFolder(folder.id),
                                       title: folder.displayTitle, subtitle: TabGroupEdits.containerName(cards: cards),
                                       url: nil, faviconKey: icon.key,
                                       symbol: icon.symbol, trailing: L10n.tr("Show in Sidebar"), score: 0))
                collect(in: folder.id)
            }
        }
        collect(in: space.pinnedContainerID)
        collect(in: space.todayContainerID)
        folderRows = (space.id, cards, siteIcons, rows)
        return rows
    }

    private final class InFlightBuild: @unchecked Sendable {
        let generation: Int
        let targetProfile: UUID?
        let tabStamp: TabStamp?
        let archiveStamp: ArchiveStamp?
        let historyStamp: HistoryStamp?
        var tabWork: (stamp: TabStamp, items: [SidebarItem])?
        var archiveWork: (stamp: ArchiveStamp, items: [ArchivedItem])?
        var historyWork: (stamp: HistoryStamp, items: [HistoryEntry])?
        var tabKeys: [Searchable]?
        var archiveKeys: [Searchable]?
        var historyKeys: [Searchable]?

        init(generation: Int, targetProfile: UUID?, work: PendingSliceWork) {
            self.generation = generation
            self.targetProfile = targetProfile
            self.tabStamp = work.tab?.stamp
            self.archiveStamp = work.archive?.stamp
            self.historyStamp = work.history?.stamp
            self.tabWork = work.tab.map { ($0.stamp, $0.items) }
            self.archiveWork = work.archive.map { ($0.stamp, $0.items) }
            self.historyWork = work.history.map { ($0.stamp, $0.items) }
        }

        func clearPayloads() {
            tabWork = nil
            archiveWork = nil
            historyWork = nil
            tabKeys = nil
            archiveKeys = nil
            historyKeys = nil
        }
    }

    private var tabSlice: TabSlice?
    private var archiveSlice: ArchiveSlice?
    private var historySlice: HistorySlice?
    private var narrowCache: QueryNarrowCache?
    private var localResultCache: LocalResultCache?
    private var inFlightBuild: (build: InFlightBuild, workItem: DispatchWorkItem)?
    private var inBarSession = false
    private var onEnginesRefresh: (@MainActor () -> Void)?
    /// Build and scoring counters for tests verifying persistent index and local-result cache reuse.
    private(set) var tabBuildCount = 0
    private(set) var archiveBuildCount = 0
    private(set) var historyBuildCount = 0
    private(set) var localScoreCount = 0
    /// The profile of the space the bar is in: its archive and history rows are that profile's (#609).
    private var barProfile: UUID?

    private func profile(spaceShown: UUID?) -> UUID? { store.profileID(space: spaceShown ?? store.focusedSpaceID) }

    private func currentStamps(profile: UUID?) -> (tab: TabStamp, archive: ArchiveStamp, history: HistoryStamp) {
        let currentOnly = store.settings.commandBarCurrentSpaceOnly
        let win = store.window()
        let tab = TabStamp(profile: profile, revision: store.revision, itemChanges: store.items.changeCount,
                           currentSpaceOnly: currentOnly, spaceScope: currentOnly ? store.focusedSpaceID : nil,
                           incognitoWindowID: win.isIncognito ? win.id : nil)
        var spaceProfiles: [UUID: UUID?] = [:]
        spaceProfiles.reserveCapacity(store.spaces.count)
        for (id, space) in store.spaces { spaceProfiles[id] = space.profileID }
        let archive = ArchiveStamp(profile: profile, archiveVersion: store.archiveVersion,
                                   lockedSpaces: store.lockedSpaces, spaceProfiles: spaceProfiles)
        let history = HistoryStamp(profile: profile, historyVersion: store.historyVersion)
        return (tab, archive, history)
    }

    /// Raw rows captured on the main actor for any stale slice that needs key generation.
    private struct PendingSliceWork {
        var tab: (stamp: TabStamp, items: [SidebarItem], text: [(title: String, url: String)])?
        var archive: (stamp: ArchiveStamp, items: [ArchivedItem], text: [(title: String, url: String)])?
        var history: (stamp: HistoryStamp, items: [HistoryEntry], text: [(title: String, url: String)])?

        var isEmpty: Bool { tab == nil && archive == nil && history == nil }
    }

    private func pendingWork(profile: UUID?) -> PendingSliceWork {
        let stamps = currentStamps(profile: profile)
        var work = PendingSliceWork()
        if tabSlice?.stamp != stamps.tab {
            let tabs = commandBarTabs().filter { $0.tab != nil }
            work.tab = (stamps.tab, tabs, tabs.map { ($0.displayTitle, $0.tab!.url) })
        }
        if archiveSlice?.stamp != stamps.archive {
            let archive = Array(store.shownArchive.filter { $0.item.tab != nil && suggests($0, on: profile) })
            work.archive = (stamps.archive, archive, archive.map { ($0.item.displayTitle, $0.item.tab!.url) })
        }
        if historySlice?.stamp != stamps.history {
            let history = store.history.values.filter { CommandBarProfileScope.suggests($0, on: profile) }
            work.history = (stamps.history, history, history.map { ($0.title, $0.url) })
        }
        return work
    }

    private static func makeTabSlice(_ stamp: TabStamp, items: [SidebarItem], keys: [Searchable]) -> TabSlice {
        TabSlice(stamp: stamp, rows: Array(zip(items, keys)), openURLs: Set(items.compactMap { $0.tab?.url }))
    }

    private static func makeArchiveSlice(_ stamp: ArchiveStamp, items: [ArchivedItem], keys: [Searchable]) -> ArchiveSlice {
        ArchiveSlice(stamp: stamp, rows: Array(zip(items, keys)))
    }

    private static func makeHistorySlice(_ stamp: HistoryStamp, items: [HistoryEntry], keys: [Searchable]) -> HistorySlice {
        var typedPages: [TypedCompletion.Page] = []
        var typedEntries: [String: HistoryEntry] = [:]
        var urlSet = Set<String>()
        urlSet.reserveCapacity(items.count)
        for h in items {
            urlSet.insert(h.url)
            guard let n = h.typedCount, n > 0, let page = TypedCompletion.Page(url: h.url, typedCount: n) else { continue }
            typedPages.append(page)
            typedEntries[h.url] = h
        }
        return HistorySlice(stamp: stamp, rows: Array(zip(items, keys)),
                            urlSet: urlSet, typedPages: typedPages, typedEntries: typedEntries)
    }

    /// An archived tab is suggested on the profile of the space it was closed in (#609), also once that space is deleted (#2811).
    private func suggests(_ entry: ArchivedItem, on profile: UUID?) -> Bool {
        CommandBarProfileScope.suggests(entry, spaceProfile: { store.liveProfile(space: $0) }, on: profile)
    }

    /// Which invalidation generation an async build belongs to: an older build is dropped.
    private var indexGeneration = 0

    /// Starts a command bar opening, reusing still-valid slices and warming keywords off-thread.
    func beginSession(spaceShown: UUID? = nil, prepareAsync: Bool = true, onEnginesRefresh: (@MainActor () -> Void)? = nil) {
        inBarSession = true
        self.onEnginesRefresh = onEnginesRefresh
        folderRows = nil
        enginesRead = nil
        narrowCache = nil
        localResultCache = nil
        remote.reset()
        chromium.reset()
        let profilePath = store.profilePath(space: store.focusedSpaceID)
        SearchEngines.shared.warmKeywords(profilePath: profilePath) { [weak self] in
            guard let self else { return }
            self.enginesRead = nil
            self.onEnginesRefresh?()
        }
        if prepareAsync { prepareIndex(spaceShown: spaceShown) }
    }

    /// Ends a command bar opening without discarding the persistent SearchIndex slices.
    func endSession() {
        inBarSession = false
        onEnginesRefresh = nil
        folderRows = nil
        enginesRead = nil
        narrowCache = nil
        localResultCache = nil
        remote.reset()
        chromium.reset()
    }

    private func finishInFlightBuild(_ build: InFlightBuild) {
        if inFlightBuild?.build === build { inFlightBuild = nil }
        guard indexGeneration == build.generation else {
            build.clearPayloads()
            return
        }
        let current = currentStamps(profile: build.targetProfile)
        if let w = build.tabWork, let k = build.tabKeys, current.tab == w.stamp, tabSlice?.stamp != w.stamp {
            tabSlice = nil
            tabSlice = Self.makeTabSlice(w.stamp, items: w.items, keys: k)
            tabBuildCount += 1
        }
        if let w = build.archiveWork, let k = build.archiveKeys, current.archive == w.stamp, archiveSlice?.stamp != w.stamp {
            archiveSlice = nil
            archiveSlice = Self.makeArchiveSlice(w.stamp, items: w.items, keys: k)
            archiveBuildCount += 1
        }
        if let w = build.historyWork, let k = build.historyKeys, current.history == w.stamp, historySlice?.stamp != w.stamp {
            historySlice = nil
            historySlice = Self.makeHistorySlice(w.stamp, items: w.items, keys: k)
            historyBuildCount += 1
        }
        build.clearPayloads()
    }

    /// Builds any stale slices off the main thread so the first keystroke finds the index ready (#617).
    func prepareIndex(spaceShown: UUID? = nil) {
        let targetProfile = profile(spaceShown: spaceShown)
        let work = pendingWork(profile: targetProfile)
        guard !work.isEmpty else { return }
        if let active = inFlightBuild?.build,
           active.generation == indexGeneration,
           active.targetProfile == targetProfile,
           active.tabStamp == work.tab?.stamp,
           active.archiveStamp == work.archive?.stamp,
           active.historyStamp == work.history?.stamp {
            return
        }
        inFlightBuild?.workItem.cancel()
        inFlightBuild = nil
        // Release stale slices before allocating replacements so old and new slices never coexist.
        if work.tab != nil { tabSlice = nil }
        if work.archive != nil { archiveSlice = nil }
        if work.history != nil { historySlice = nil }
        let build = InFlightBuild(generation: indexGeneration, targetProfile: targetProfile, work: work)
        let tabText = work.tab?.text
        let archiveText = work.archive?.text
        let historyText = work.history?.text
        let workItem = DispatchWorkItem(qos: .userInitiated) { [weak self] in
            build.tabKeys = tabText.map(Self.searchables)
            build.archiveKeys = archiveText.map(Self.searchables)
            build.historyKeys = historyText.map(Self.searchables)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.finishInFlightBuild(build)
                }
            }
        }
        inFlightBuild = (build, workItem)
        DispatchQueue.global(qos: .userInitiated).async(execute: workItem)
    }

    /// Reuses cached slices whose underlying data hasn't changed; coalesces with an in-flight prepareIndex
    /// build for the same stamps and rebuilds only remaining stale slices on demand.
    private var searchIndex: SearchIndex {
        let stamps = currentStamps(profile: barProfile)
        if let (build, workItem) = inFlightBuild, build.generation == indexGeneration, build.targetProfile == barProfile {
            let matchesNeeded = (tabSlice?.stamp != stamps.tab && build.tabStamp == stamps.tab)
                || (archiveSlice?.stamp != stamps.archive && build.archiveStamp == stamps.archive)
                || (historySlice?.stamp != stamps.history && build.historyStamp == stamps.history)
            if matchesNeeded {
                workItem.wait()
                finishInFlightBuild(build)
            } else {
                workItem.cancel()
                inFlightBuild = nil
            }
        }
        let work = pendingWork(profile: barProfile)
        if let w = work.tab {
            tabSlice = nil
            tabSlice = Self.makeTabSlice(w.stamp, items: w.items, keys: Self.searchables(w.text))
            tabBuildCount += 1
        }
        if let w = work.archive {
            archiveSlice = nil
            archiveSlice = Self.makeArchiveSlice(w.stamp, items: w.items, keys: Self.searchables(w.text))
            archiveBuildCount += 1
        }
        if let w = work.history {
            historySlice = nil
            historySlice = Self.makeHistorySlice(w.stamp, items: w.items, keys: Self.searchables(w.text))
            historyBuildCount += 1
        }
        return SearchIndex(tabs: tabSlice!, archive: archiveSlice!, history: historySlice!)
    }

    /// Arc's Delete Suggestion (#779): a visited page's row leaves the bar's profile's history, Cra's and Chromium's.
    /// An archived tab's row leaves the archive, with every archived copy of its page this bar suggests, and its page
    /// leaves the history the same way, so nothing brings it back (#779 follow-up). false for any other row
    /// (CraCore SuggestionDeletion).
    @discardableResult
    func delete(_ s: Suggestion) -> Bool {
        guard !incognito else { return false }
        let url: String
        var deletedArchive = false
        if let page = SuggestionDeletion.page(rowID: s.id) {
            url = page
        } else if let archived = SuggestionDeletion.archivedTab(rowID: s.id),
                  let page = store.archive.first(where: { $0.id == archived })?.item.tab?.url {
            let suggested = store.shownArchive.filter { suggests($0, on: barProfile) }.compactMap { e in e.item.tab.map { (id: e.id, url: $0.url) } }
            store.removeFromArchive(SuggestionDeletion.archivedCopies(of: archived, in: suggested))
            url = page
            deletedArchive = true
            CraLog.note("command bar deleted an archived tab")
        } else {
            return false
        }
        store.deleteHistoryPage(url, profile: barProfile)
        let deleted = CraEngineRuntime.deleteHistoryURL(url, profilePath: store.profilePath(profile: barProfile))
        CraLog.note("command bar deleted a visited page\(deleted ? "" : " (Chromium's history not loaded)")")
        chromium.forget(url)
        if deletedArchive { archiveSlice = nil }
        historySlice = nil
        narrowCache = nil
        localResultCache = nil
        inFlightBuild?.workItem.cancel()
        inFlightBuild = nil
        indexGeneration &+= 1
        return true
    }

    /// The window's space changed under the open bar (#721): clears per-space folder rows and query narrowing cache.
    func spaceChanged() {
        folderRows = nil
        enginesRead = nil
        narrowCache = nil
        localResultCache = nil
    }

    /// Drops cached search index slices under critical memory pressure; rebuilt lazily on the next bar query.
    func evictCachedIndex() {
        folderRows = nil
        tabSlice = nil
        archiveSlice = nil
        historySlice = nil
        narrowCache = nil
        localResultCache = nil
        inFlightBuild?.workItem.cancel()
        inFlightBuild = nil
        indexGeneration &+= 1
    }

    /// Explicit full invalidation for debug benchmarks and tests.
    func resetIndex() {
        evictCachedIndex()
        enginesRead = nil
        remote.reset()
        chromium.reset()
    }

    // MARK: Search engines

    private var enginesRead: (default: ChromiumSearchEngine, keywords: [ChromiumSearchEngine], sites: [SiteSearch])?
    /// The changed site addresses `enginesRead` was made with: another set reads it again.
    private var enginesReadAddresses: [String: String] = [:]

    func watchSearchEngines(onChange: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        SearchEngines.shared.watchKeywords(profilePath: store.profilePath(space: store.focusedSpaceID)) { [weak self] in
            guard let self, let previous = self.enginesRead else { return }
            self.enginesRead = nil
            if self.engines != previous { onChange() }
        }
    }

    /// Chromium's, in the window's space's profile (an incognito window's are its Default's),
    /// cached while the bar is open. The default is the space's own engine where it has one (#306).
    private var engines: (default: ChromiumSearchEngine, keywords: [ChromiumSearchEngine], sites: [SiteSearch]) {
        // A site's address changed in Settings ▸ Profiles ▸ Site shortcuts holds in the profile's row for it too.
        let addresses = store.settings.siteSearchAddresses
        if let enginesRead, enginesReadAddresses == addresses { return enginesRead }
        let space = store.focusedSpaceID
        let profile = store.profilePath(space: space)
        // Arc's sites in the profile's keywords (#2563), before its rows are read, so a seed confirmed now decides on the
        // rows that hold it. A loaded profile not seeded yet (one whose seed didn't finish at its load) tries again here;
        // only that reads Web Data on the main thread as the bar opens, once per profile.
        SearchEngines.shared.seedSiteSearches(profilePath: profile)
        let rowsDecide = SearchEngines.shared.rowsDecideSiteSearch(profilePath: profile)
        let rows: [ChromiumSearchEngine]
        if inBarSession {
            rows = SearchEngines.shared.cachedKeywords(profilePath: profile) { [weak self] in
                guard let self else { return }
                self.enginesRead = nil
                self.onEnginesRefresh?()
            }
        } else {
            rows = SearchEngines.shared.keywords(profilePath: profile)
        }
        // Settings ▸ Profiles' engines are in every profile, and take Tab as the profile's own keywords do; so do Cra's own
        // engines (Kagi, Ecosia…) where the profile's list lacks them, as its Search engine menu offers them.
        let keywords = ChromiumSearchEngine.withCrasOwnKeywords(
            CustomSearchEngine.joined(SiteSearchSeed.keywords(rows, addresses: addresses), store.settings.customSearchEngines))
        // A profile that never picked how keyword shortcuts start takes Arc's Tab alone as the bar opens (#944).
        _ = SearchEngines.shared.spaceTriggers(profilePath: profile)
        let fallback = SearchEngines.shared.defaultEngine(profilePath: profile, legacy: store.settings.searchEngine)
        let own = ChromiumSearchEngine.forSpace(keyword: store.space(space)?.searchEngine, default: fallback, among: keywords)
        // Arc's sites by the typed text's start: the profile's rows for them once it's seeded, else Arc's list.
        let sites = SiteSearchSeed.sites(seeded: rowsDecide, keywords: keywords, addresses: addresses)
        let read = (SearchEngines.shared.withKagiSession(own, profilePath: profile), keywords, sites)
        enginesRead = read
        enginesReadAddresses = addresses
        return read
    }

    private var spaceTriggersEnabled: Bool {
        SearchEngines.shared.spaceTriggers(profilePath: store.profilePath(space: store.focusedSpaceID))
    }

    /// The engine whose keyword `before` is, when Space typed after it should scope the bar to it (#944): Chromium's
    /// keyword shortcuts take Space as well as Tab unless the profile's settings page says Tab alone.
    func spaceScope(before: String, after: String, typed: Bool) -> SiteSearch? {
        guard store.quickActions.invocation(for: before, currentURL: nil) == nil else { return nil }
        return SiteSearch.spaceMatch(before: before, after: after, typed: typed, keywords: engines.keywords, sites: engines.sites,
                                     spaceTriggers: spaceTriggersEnabled)
    }

    /// Where typed text that isn't an address is searched.
    var searchEngine: ChromiumSearchEngine { engines.default }

    func searchURL(_ text: String) -> String { engines.default.searchURL(text) }

    /// Asks the search engine about `rawQuery`; `done` runs when its answer is in, to list again.
    func fetchSearchSuggestions(for rawQuery: String, done: @escaping @MainActor () -> Void) {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        guard store.settings.searchSuggestions, !query.isEmpty, !query.contains("://"), store.quickActions.url(for: rawQuery) == nil,
              store.quickActions.invocation(for: rawQuery, currentURL: nil) == nil else { return }
        remote.fetch(query, engine: searchEngine, done: done)
    }

    /// cra://debug?commandBarAnswer: the search engine's answer for `rawQuery` arrives now, to the request held for it.
    func debugSearchAnswer(for rawQuery: String, texts: [String]) -> Bool {
        remote.debugAnswer(rawQuery.trimmingCharacters(in: .whitespaces), texts: texts)
    }

    /// Asks the bar's profile's Chromium history about `rawQuery` (#730); `done` runs when its answer is in,
    /// to list again. Not in an incognito window, which suggests nothing from the normal profile.
    func fetchHistory(for rawQuery: String, spaceShown: UUID? = nil, done: @escaping @MainActor () -> Void) {
        guard !incognito else { return }
        let profile = profile(spaceShown: spaceShown)
        chromium.fetch(rawQuery, profile: profile, profilePath: store.profilePath(profile: profile),
                       known: { [weak self] in
                           guard let self, self.barProfile == profile else { return [] }
                           return self.searchIndex.historyURLSet
                       }, done: done)
    }

    /// The engine's suggestions not already listed, as search rows (or site rows).
    private func searchSuggestions(_ query: String, after items: [Suggestion], engine: ChromiumSearchEngine) -> [Suggestion] {
        let titles = Set(items.map { $0.title.lowercased() })
        let urls = Set(items.compactMap(\.url))
        return remote.items(for: query, engine: engine).compactMap { r in
            let t = r.text.lowercased()
            guard t != query.lowercased(), !titles.contains(t) else { return nil }
            guard let url = r.url else {
                return Suggestion(id: "sugg:\(t)", kind: .search, title: r.text, subtitle: "", url: engine.searchURL(r.text),
                                  faviconKey: nil, symbol: "magnifyingglass", trailing: nil, score: 0)
            }
            guard !urls.contains(url) else { return nil }
            return Suggestion(id: "sugg:\(url)", kind: .history, title: r.text, subtitle: "", url: url,
                              faviconKey: FaviconKey.sectionKey(for: url), symbol: "globe", trailing: nil, score: 0, fromSearchEngine: true)
        }
    }

    // MARK: Typed text

    static func looksLikeURL(_ s: String) -> Bool { TypedURL.looksLikeURL(s) }

    static func urlFromInput(_ s: String) -> String { TypedURL.fromInput(s) }

    /// Whether text typed in the bar opens as an address, in the bar's profile.
    func isAddress(_ typed: String) -> Bool { store.isAddress(typed, profile: barProfile) }

    private func typedRow(query: String, id: String = "typed", engine: ChromiumSearchEngine) -> Suggestion {
        if isAddress(query) {
            let url = Self.urlFromInput(query)
            return Suggestion(id: id, kind: .navigate, title: query, subtitle: L10n.tr("Open URL"), url: url,
                              faviconKey: FaviconKey.sectionKey(for: url), symbol: "globe", trailing: nil, score: 1000)
        }
        return Suggestion(id: id, kind: .search, title: query, subtitle: L10n.tr("Search \(engine.name)"),
                          url: engine.searchURL(query), faviconKey: nil, symbol: "magnifyingglass", trailing: nil, score: 1000)
    }

    /// The typed row for a keyword shortcut: its name and its address, as Chromium's omnibox lists one (#1785).
    private func shortcutRow(_ engine: ChromiumSearchEngine) -> Suggestion {
        Suggestion(id: "typed", kind: .navigate, title: engine.name, subtitle: Self.humanURL(engine.url), url: engine.url,
                   faviconKey: FaviconKey.sectionKey(for: engine.url), symbol: "globe", trailing: nil, score: 1000)
    }

    // MARK: Sources

    /// The command bar is open in an incognito window (it acts on the window in use).
    private var incognito: Bool { store.window().isIncognito }

    /// The "New …" command the bar offers: the focused space's profile's choice (#375).
    var newDocumentApp: NewDocumentApp? {
        store.settings.newDocumentCommand(profileID: store.profileID(space: store.focusedSpaceID), incognito: incognito)
    }

    private func tabSuggestions(_ q: String, query: CommandBarScore.Query, index: SearchIndex,
                                excluding current: UUID?, learned: String?) -> [Suggestion] {
        var out: [Suggestion] = []
        let rows = index.tabs.rows
        for i in rows.indices {
            let baseScore = Self.score(query, rows[i].1)
            let tab = rows[i].0
            guard tab.id != current, let t = tab.tab else { continue }
            var score = baseScore
            let customPrefix = tab.title?.lowercased().hasPrefix(q) ?? false
            let loose = score < Self.looseBelow && !customPrefix
            if customPrefix { score += 40 }
            if score < 30 { continue }
            score += recencyBoost(t.timeLastActiveAt)
            score += Double(CommandBarRanking.recentSwitches(store.ranking.recentlySwitchedToTabs[tab.id], now: now)) * 3
            if t.url == learned { score += 150 }
            // Its space, pin and subtitle come in `finished`, for the rows shown (#617).
            out.append(Suggestion(id: "tab:\(tab.id)", kind: .switchToTab(tab.id), title: tab.displayTitle, subtitle: "",
                                  url: t.url, faviconKey: t.faviconKey, symbol: nil, trailing: L10n.tr("Switch to Tab"), score: score, loose: loose))
        }
        return out
    }

    /// Below this a text score means only scattered letters matched (`fuzzy`).
    private static let looseBelow = 50.0

    private static func hostCompletes(_ q: String, key: Searchable, firstCharacter: Bool) -> Bool {
        let bare = key.host.hasPrefix("www.") ? key.host.dropFirst(4) : key.host[...]
        if bare.hasPrefix(q) && bare != q { return true }
        if !firstCharacter && key.host.hasPrefix(q) && key.host != q { return true }
        return false
    }

    private func archiveSuggestions(_ q: String, query: CommandBarScore.Query, index: SearchIndex,
                                    candidateIndices: [Int]?, recordHits: Bool,
                                    learned: String?, capacity: Int) -> (items: [Suggestion], hits: [Int]) {
        let rows = index.archive.rows
        var top = CommandBarRanking.TopScored<(index: Int, score: Double, loose: Bool)>(capacity: capacity)
        var comparableCache: [String: String] = [:]
        var hits: [Int] = []
        let canComplete = !q.contains(" ") && (!Self.looksLikeURL(q) || !q.contains("/"))
        let firstChar = q.count == 1
        var bestCompletion: (index: Int, score: Double, loose: Bool)?
        func visit(_ n: Int) {
            let text = Self.score(query, rows[n].1)
            guard text > 0 else { return }
            if recordHits { hits.append(n) }
            var score = text * 0.85
            if score < 30 { return }
            let entry = rows[n].0
            guard let t = entry.item.tab else { return }
            let key = rows[n].1
            score += recencyBoost(entry.archivedAt) * 0.5
            if t.url == learned { score += 150 }
            let loose = text < Self.looseBelow
            top.consider(score: score, key: {
                guard !key.host.isEmpty else { return "arch:\(entry.id)" }
                if let cached = comparableCache[t.url] { return cached }
                let value = CommandBarDedupe.comparableURL(t.url)
                comparableCache[t.url] = value
                return value
            }) { (n, score, loose) }
            if canComplete, score >= 90, Self.hostCompletes(q, key: key, firstCharacter: firstChar) {
                if bestCompletion == nil || score > bestCompletion!.score {
                    bestCompletion = (n, score, loose)
                }
            }
        }
        if let candidateIndices {
            for n in candidateIndices { visit(n) }
        } else {
            for n in rows.indices { visit(n) }
        }
        var selected = top.items
        if let bestCompletion, !selected.contains(where: { $0.index == bestCompletion.index }) {
            selected.append(bestCompletion)
        }
        let out = selected.compactMap { row -> Suggestion? in
            let entry = rows[row.index].0
            guard let t = entry.item.tab else { return nil }
            return Suggestion(id: "arch:\(entry.id)", kind: .archived(entry.id), title: entry.item.displayTitle, subtitle: "",
                              url: t.url, faviconKey: t.faviconKey, symbol: nil, trailing: L10n.tr("Restore"), score: row.score,
                              loose: row.loose)
        }
        return (out, hits)
    }

    private func historySuggestions(_ q: String, query: CommandBarScore.Query, index: SearchIndex, openURLs: Set<String>,
                                    candidateIndices: [Int]?, recordHits: Bool,
                                    learned: String?, capacity: Int) -> (items: [Suggestion], hits: [Int]) {
        let rows = index.history.rows
        var top = CommandBarRanking.TopScored<(index: Int, score: Double, loose: Bool)>(capacity: capacity)
        var comparableCache: [String: String] = [:]
        var hits: [Int] = []
        let canComplete = !q.contains(" ") && (!Self.looksLikeURL(q) || !q.contains("/"))
        let firstChar = q.count == 1
        var bestCompletion: (index: Int, score: Double, loose: Bool)?
        func visit(_ n: Int) {
            let text = Self.score(query, rows[n].1)
            guard text > 0 else { return }
            if recordHits { hits.append(n) }
            let h = rows[n].0
            guard !openURLs.contains(h.url) else { return }
            var score = text * 0.8
            if score < 30 { return }
            let key = rows[n].1
            score += min(Double(h.visitCount), 20) * 1.5 + recencyBoost(h.lastVisit) * 0.6
            if h.url == learned { score += 150 }
            let loose = text < Self.looseBelow
            top.consider(score: score, key: {
                guard !key.host.isEmpty else { return "hist:\(h.url)" }
                if let cached = comparableCache[h.url] { return cached }
                let value = CommandBarDedupe.comparableURL(h.url)
                comparableCache[h.url] = value
                return value
            }) { (n, score, loose) }
            if canComplete, score >= 90, Self.hostCompletes(q, key: key, firstCharacter: firstChar) {
                if bestCompletion == nil || score > bestCompletion!.score {
                    bestCompletion = (n, score, loose)
                }
            }
        }
        if let candidateIndices {
            for n in candidateIndices { visit(n) }
        } else {
            for n in rows.indices { visit(n) }
        }
        var selected = top.items
        if let bestCompletion, !selected.contains(where: { $0.index == bestCompletion.index }) {
            selected.append(bestCompletion)
        }
        let out: [Suggestion] = selected.map { row in
            let h = rows[row.index].0
            // Its favicon key (an address parse) comes in `finished`, for the rows shown (#617).
            return Suggestion(id: "hist:\(h.url)", kind: .history, title: h.title.isEmpty ? Self.humanURL(h.url) : h.title,
                              subtitle: "", url: h.url, faviconKey: nil,
                              symbol: "clock", trailing: nil, score: row.score, loose: row.loose)
        }
        return (out, hits)
    }

    private func chromiumHistorySuggestions(_ q: String, query: CommandBarScore.Query, openURLs: Set<String>,
                                            learned: String?) -> [Suggestion] {
        var out: [Suggestion] = []
        // The pages only the profile's Chromium history has (#730), ranked the same way.
        for (h, key) in chromium.rows(for: q, profile: barProfile) where !openURLs.contains(h.url) {
            let text = Self.score(query, key)
            var score = text * 0.8
            if score < 30 { continue }
            score += min(Double(h.visitCount), 20) * 1.5 + recencyBoost(h.lastVisit) * 0.6
            if h.url == learned { score += 150 }
            out.append(Suggestion(id: "hist:\(h.url)", kind: .history, title: h.title.isEmpty ? Self.humanURL(h.url) : h.title,
                                  subtitle: "", url: h.url, faviconKey: nil,
                                  symbol: "clock", trailing: nil, score: score, loose: text < Self.looseBelow))
        }
        return out
    }

    private func topDomainSuggestions(_ q: String, learned: String?) -> [Suggestion] {
        guard !q.contains(" ") else { return [] }
        var out: [Suggestion] = []
        for (i, d) in PopularDomains.list.enumerated() {
            let bare = d.hasPrefix("www.") ? String(d.dropFirst(4)) : d
            guard bare.hasPrefix(q) || d.hasPrefix(q) else { continue }
            let url = "https://\(d)/"
            let score = 72 - Double(i) * 0.1 + (url == learned ? 150 : 0)
            out.append(Suggestion(id: "top:\(d)", kind: .topDomain, title: bare, subtitle: L10n.tr("Open URL"), url: url,
                                  faviconKey: FaviconKey.sectionKey(for: url), symbol: "globe", trailing: nil,
                                  score: score))
        }
        return out
    }

    /// A command's name score when the typed text starts its name (`nameScore`, ExtensionCommand.score).
    static let startsNameScore: Double = 80

    private func commandSuggestions(_ q: String, currentTabID: UUID?, spaceShown: UUID?, folderCards: Bool) -> [Suggestion] {
        guard q.count >= 2 else { return [] }
        return actionRows(q, currentTabID: currentTabID, spaceShown: spaceShown, folderCards: folderCards).map { row in
            var s = row.suggestion
            s.score += Double(min(row.uses, 10)) * 2
            return s
        }
    }

    /// Commands, space switches and moves the text names (all of them with nothing typed), each
    /// scored by its name alone, with how often it was run from the bar. `scoped`: for the Actions scope, whose list is
    /// ActionSearchScope's.
    private func actionRows(_ q: String, currentTabID: UUID?, spaceShown: UUID?, folderCards: Bool? = nil, scoped: Bool = false) -> [(suggestion: Suggestion, uses: Int)] {
        var out: [(suggestion: Suggestion, uses: Int)] = []
        func nameScore(_ name: String, triggers: [String]) -> Double {
            let n = name.lowercased()
            if n.hasPrefix(q) { return 80 }
            if n.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 68 }
            if triggers.contains(where: { $0.hasPrefix(q) }) { return 70 }
            if n.contains(q) { return 50 }
            return 0
        }
        // The commands of cards only while Open folders on cards is on (TabGroupEdits.offers).
        let cards = folderCards ?? store.settings.folderCards
        let pageURL = currentTabID.flatMap { store.item($0)?.tab?.url }
        let lock = store.lockState(space: store.focusedSpaceID), standalone = store.isStandalone(space: store.focusedSpaceID)
        for a in bindings.actions where (scoped ? ActionSearchScope.lists(actionID: a.id, inCommandBar: a.inCommandBar) : a.inCommandBar)
            && TabGroupEdits.offers(action: a.id, cards: cards) {
            if a.id == PageWatchCommand.id, !PageWatchCommand.offered(url: pageURL, incognito: incognito) { continue }
            guard SpaceLockCommand.offers(a.id, state: lock, standalone: standalone) else { continue }
            // On cards New Folder is New Group (TabGroupEdits.commandName). The row shows the name in Cra's language; typing
            // finds it by that name, its English one, Arc's other words for it (#2590), and the search words its
            // translators gave it (#240).
            let english = SpaceLockCommand.name(a.id, name: TabGroupEdits.commandName(a.id, name: a.name, cards: cards), state: lock)
            let name = L10n.lookup(english)
            let triggers = a.triggers + ActionAliases.words(a.id) + L10n.searchWords(a.id)
            var s = L10n.searchNames(english).map { nameScore($0, triggers: triggers) }.max() ?? 0
            if scoped { s = ActionSearchScope.score(s, typed: q, words: a.triggers) }
            guard s > 0 else { continue }
            out.append((Suggestion(id: "cmd:\(a.id)", kind: .command(a.id), title: name, subtitle: L10n.tr("Command"),
                                   url: nil, faviconKey: nil, symbol: a.symbol ?? "command", trailing: a.primary?.display, score: s,
                                   startsName: s >= Self.startsNameScore),
                        store.ranking.commandUsage[a.id] ?? 0))
        }
        // The profile's "New documents" app as one command, "New Google Doc" (Arc, #375); none while it's "——".
        if let doc = newDocumentApp {
            let s = nameScore(doc.commandName, triggers: doc.triggers)
            if s > 0 {
                let id = NewDocumentApp.commandID
                out.append((Suggestion(id: "cmd:\(id)", kind: .command(id), title: doc.commandName, subtitle: L10n.tr("Command"),
                                       url: nil, faviconKey: nil, symbol: "doc.badge.plus", trailing: nil, score: s,
                                       startsName: s >= Self.startsNameScore),
                            store.ranking.commandUsage[id] ?? 0))
            }
        }
        // Either engine for the page in front (#1203): the Site Control Center's Safari's Engine switch.
        if let title = safariEngineCommand() {
            let s = nameScore(title, triggers: SafariEngineCommand.triggers)
            if s > 0 {
                let id = SafariEngineCommand.id
                out.append((Suggestion(id: "cmd:\(id)", kind: .command(id), title: title, subtitle: L10n.tr("Command"),
                                       url: nil, faviconKey: nil, symbol: "safari", trailing: nil, score: s,
                                       startsName: s >= Self.startsNameScore),
                            store.ranking.commandUsage[id] ?? 0))
            }
        }
        // Arc's "Replace Pin with Current Page" (#1537): the tab in front, a pin away from its pinned page.
        if let id = currentTabID, let tab = store.item(id)?.tab,
           ReplacePinCommand.offered(pinned: store.isPinned(id), liveItem: tab.liveItemURL != nil, url: tab.url, savedURL: tab.savedURL) {
            let s = nameScore(ReplacePinCommand.title, triggers: ReplacePinCommand.triggers)
            if s > 0 {
                let cid = ReplacePinCommand.id
                out.append((Suggestion(id: "cmd:\(cid)", kind: .command(cid), title: ReplacePinCommand.title, subtitle: L10n.tr("Command"),
                                       url: nil, faviconKey: nil, symbol: ReplacePinCommand.symbol, trailing: nil, score: s,
                                       startsName: s >= Self.startsNameScore),
                            store.ranking.commandUsage[cid] ?? 0))
            }
        }
        // Arc's "Extension: <name>" for each extension turned on in the page's profile (#1580): Return runs its action. Only
        // with a page to run it on (not in a Little Window's bar, which asks with no tab).
        if currentTabID != nil {
            for e in ExtensionCommand.offered(extensionCommands()) {
                let title = ExtensionCommand.title(name: e.name)
                let s = ExtensionCommand.score(query: q, name: e.name)
                guard s > 0 else { continue }
                let id = ExtensionCommand.commandID(e.extensionID)
                out.append((Suggestion(id: "cmd:\(id)", kind: .command(id), title: title, subtitle: L10n.tr("Extension"), url: nil,
                                       faviconKey: ExtensionCommand.iconKey(e.extensionID), symbol: "puzzlepiece.extension",
                                       trailing: nil, score: s, startsName: s >= Self.startsNameScore),
                            store.ranking.commandUsage[id] ?? 0))
            }
        }
        for space in incognito ? [] : store.orderedSpaces {
            // Arc's "Focus on <space>", the space in a pill (CommandBarSpaceRow).
            let title = CommandBarSpaceRow.title(space: space.title)
            // Typed words that start the name's words ("lo s", LONG SPACE NEME) find the row as a word of its title does.
            let s = max(nameScore(title, triggers: [space.title.lowercased()]), CommandBarRanking.namesSpace(q, name: space.title) ? 68 : 0)
            if s > 0 && space.id != (spaceShown ?? store.focusedSpaceID) {
                var row = Suggestion(id: "space:\(space.id)", kind: .switchSpace(space.id), title: title,
                                     subtitle: L10n.tr("Space"), url: nil, faviconKey: nil, symbol: nil, trailing: nil, score: s)
                row.pillName = space.title
                out.append((row, 0))
            }
            if currentTabID != nil, space.id != store.focusedSpaceID {
                let m = max(nameScore("Move Tab to \(space.title)", triggers: ["move"]),
                            nameScore(L10n.tr("Move Tab to \(space.title)"), triggers: []))
                if m > 0 {
                    out.append((Suggestion(id: "move:\(space.id)", kind: .moveToSpace(space.id), title: L10n.tr("Move Tab to \(space.title)"),
                                           subtitle: L10n.tr("Space"), url: nil, faviconKey: nil, symbol: "arrow.right.square", trailing: nil, score: m - 5), 0))
                }
            }
        }
        // Arc's "Pin to <space> / <folder path>" (#1040): every folder of every space, nested ones too, found by the start
        // of a word in its own name (not its path, so "Blandet" doesn't list every folder inside it), or by the row's own
        // words, "pin to rel" (#1832), also with a slip in it (#2798; FolderMoveTarget.score). Group on cards.
        if currentTabID != nil {
            let kind = TabGroupEdits.containerName(cards: cards)
            let spaces = incognito ? [] : store.orderedSpaces.filter { !store.isLocked(space: $0.id) }
            for target in FolderMoveTarget.all(in: spaces, children: { self.store.children(of: $0) }) {
                let m = target.score(query: q)
                if m > 0 {
                    out.append((Suggestion(id: "folder:\(target.folderID)", kind: .moveToFolder(target.folderID), title: target.title,
                                           subtitle: kind, url: nil, faviconKey: nil, symbol: "folder", trailing: nil, score: m - 5, spaceID: target.spaceID,
                                           loose: m < FolderMoveTarget.looseBelow), 0))
                }
            }
        }
        return out
    }

    /// The open tabs ⌘T searches: the profile's, or the window's space's with Settings ▸ Advanced
    /// "Search only the current space’s tabs" (#307). A tab open in another space
    /// then doesn't hide its history row either.
    private func commandBarTabs() -> [SidebarItem] {
        TabSearchScope.commandBarTabs(store.profileTabs(window: nil), space: { self.store.spaceID(ofItem: $0.id) },
                                      windowSpace: store.focusedSpaceID, currentSpaceOnly: store.settings.commandBarCurrentSpaceOnly)
    }

    private func recentSuggestions(excluding current: UUID?) -> [Suggestion] {
        // The latest without sorting every tab (#617): seven, or as many as the bar lists (#1333).
        let tabs = CommandBarRanking.mostRecent(commandBarTabs().lazy.filter { $0.id != current },
                                                count: max(7, CommandBarRowWindow.recentRows(store.settings))) {
            $0.tab?.timeLastActiveAt ?? .distantPast
        }
        var out: [Suggestion] = tabs.map { tab in
            let sid = store.spaceID(ofItem: tab.id)
            return Suggestion(id: "tab:\(tab.id)", kind: .switchToTab(tab.id), title: tab.displayTitle,
                              subtitle: [sid.flatMap { store.space($0)?.title } ?? "", Self.humanURL(tab.tab?.url ?? "")].filter { !$0.isEmpty }.joined(separator: " · "),
                              url: tab.tab?.url, faviconKey: tab.tab?.faviconKey, symbol: nil, trailing: L10n.tr("Switch to Tab"), score: 0, spaceID: sid)
        }
        for entry in store.shownArchive.lazy.filter({ self.suggests($0, on: self.barProfile) }).prefix(incognito ? 0 : 2) {
            guard let t = entry.item.tab else { continue }
            out.append(Suggestion(id: "arch:\(entry.id)", kind: .archived(entry.id), title: entry.item.displayTitle,
                                  subtitle: L10n.tr("Archived \(Self.relative(entry.archivedAt))"), url: t.url, faviconKey: t.faviconKey,
                                  symbol: nil, trailing: L10n.tr("Restore"), score: 0))
        }
        return out
    }

    // MARK: Scoring

    /// Keys for many rows, in order, built in parallel chunks.
    nonisolated static func searchables(_ rows: [(title: String, url: String)]) -> [Searchable] {
        guard rows.count > 512 else { return rows.map { searchable(title: $0.title, url: $0.url) } }
        let chunks = max(1, min(ProcessInfo.processInfo.activeProcessorCount, 4))
        var parts = [[Searchable]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { out in
            let out = out
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let lo = rows.count * c / chunks, hi = rows.count * (c + 1) / chunks
                out[c] = rows[lo..<hi].map { searchable(title: $0.title, url: $0.url) }
            }
        }
        return parts.flatMap { $0 }
    }

    /// What the old Searchable kept: the title and human address lowercased, the host from the address.
    nonisolated static func searchable(title: String, url: String) -> Searchable {
        Searchable(title: title.lowercased(), url: SuggestionEngine.humanURL(url).lowercased(), host: (URL(string: url)?.host ?? "").lowercased())
    }

    /// The match score (CraCore CommandBarScore: on bytes for ASCII text, #617, and before Characters for any other).
    /// The query is prepared once per keystroke, not once per row.
    private static func score(_ query: CommandBarScore.Query, _ key: Searchable) -> Double { CommandBarScore.score(query, key) }

    /// The keystroke's clock reading (`suggestions(for:)` sets it once per query).
    private var now = Date()

    private func recencyBoost(_ date: Date?) -> Double {
        CommandBarRanking.recencyBoost(age: date.map { now.timeIntervalSince($0) })
    }

    /// A scored row as the bar shows it: a tab's space, pin and address, an archived tab's age, space and
    /// address, a visited page's address. Only the rows shown are finished: dedupe, ranking and the inline
    /// completion read none of this, and at 5,000 tabs a short query matched thousands of rows (#617).
    private func finished(_ s: Suggestion) -> Suggestion {
        guard s.subtitle.isEmpty else { return s }
        var s = s
        switch s.kind {
        case .switchToTab(let id) where s.id.hasPrefix("tab:"):
            let sid = store.spaceID(ofItem: id)
            let spaceName = sid.flatMap { store.space($0)?.title } ?? ""
            s.spaceID = sid
            s.subtitle = [spaceName, store.isPinned(id) ? L10n.tr("Pinned") : "", Self.humanURL(s.url ?? "")].filter { !$0.isEmpty }.joined(separator: " · ")
        case .archived(let id) where s.id.hasPrefix("arch:"):
            guard let entry = store.archive.first(where: { $0.id == id }) else { break }
            let spaceName = entry.sourceSpaceID.flatMap { store.space($0)?.title } ?? ""
            s.spaceID = spaceName.isEmpty ? nil : entry.sourceSpaceID
            s.subtitle = [L10n.tr("Archived \(Self.relative(entry.archivedAt))"), spaceName, Self.humanURL(s.url ?? "")].filter { !$0.isEmpty }.joined(separator: " · ")
        case .history where s.id.hasPrefix("hist:"):
            s.subtitle = Self.humanURL(s.url ?? "")
            s.faviconKey = s.url.flatMap { FaviconKey.sectionKey(for: $0) }
        default: break
        }
        return s
    }

    private func dedupe(_ items: [Suggestion]) -> [Suggestion] {
        let rows = items.map { s -> CommandBarDedupe.Row in
            let isCommand: Bool
            if case .command = s.kind { isCommand = true } else { isCommand = false }
            let keys = CommandBarDedupe.keys(id: s.id, url: isCommand ? nil : s.url, title: s.title)
            return CommandBarDedupe.Row(keys: keys, score: s.score, isOpenTab: s.tabID != nil)
        }
        return CommandBarDedupe.kept(rows).map { kept in
            var s = items[kept.index]
            s.score = kept.score
            return s
        }
    }

    /// Arc's (Chromium's) completion of a site's name (#667): to the address typed most on that site, its
    /// row first. An open tab on that very page is the row, so Return switches to it; otherwise the
    /// visited page's, made here if dedupe kept another row for it (an archived tab: Return opens the
    /// page, as Arc's does). nil when nothing on a matching site was typed.
    private func typedCompletion(_ q: String, index: SearchIndex, items: inout [Suggestion]) -> (text: String, candidateID: String)? {
        guard !Self.looksLikeURL(q) || !q.contains("/") else { return nil }
        guard !index.typedPages.isEmpty, let lead = TypedCompletion.lead(for: q, pages: index.typedPages) else { return nil }
        let page = CommandBarDedupe.comparableURL(lead.url)
        func on(_ s: Suggestion) -> Bool {
            guard let url = s.url else { return false }
            return CommandBarDedupe.comparableURL(url) == page
        }
        if let tab = items.first(where: { $0.tabID != nil && on($0) }) { return (lead.completion, tab.id) }
        if let row = items.first(where: { $0.kind == .history && on($0) }) { return (lead.completion, row.id) }
        guard let entry = index.typedEntries[lead.url] else { return nil }
        items.removeAll { if case .archived = $0.kind { return on($0) } else { return false } }
        let row = Suggestion(id: "hist:\(entry.url)", kind: .history, title: entry.title.isEmpty ? Self.humanURL(entry.url) : entry.title,
                             subtitle: "", url: entry.url, faviconKey: nil, symbol: "clock", trailing: nil, score: 100)
        items.append(row)
        return (lead.completion, row.id)
    }

    private func inlineCompletion(_ q: String, candidates: [Suggestion]) -> (text: String, candidateID: String)? {
        guard !q.isEmpty, !q.contains(" "), !Self.looksLikeURL(q) || !q.contains("/") else { return nil }
        let firstCharacter = q.count == 1
        func completion(_ c: Suggestion) -> String? {
            // A single letter recalls a known site (a tab, an archived tab, a visited page), never a preset the user
            // may not have been to, and only one strong enough to complete from two letters as well, so typing on
            // doesn't drop it (#1244).
            guard firstCharacter ? c.score >= 90 && !c.isPresetSite : c.score >= 90 || c.kind == .topDomain,
                  let url = c.url, let host = URL(string: url)?.host?.lowercased() else { return nil }
            let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if bare.hasPrefix(q) && bare != q { return bare }
            if !firstCharacter && host.hasPrefix(q) && host != q { return host }
            return nil
        }
        guard let best = candidates.lazy.compactMap({ c in completion(c).map { (text: $0, candidateID: c.id) } }).first else { return nil }
        // An open tab on the completed host leads, so Return switches to it rather than opening the
        // site again from history, and completes to its whole address (Arc 1.171: "semrush" →
        // semrush.com/projects for a tab on www.semrush.com/projects/).
        if let tab = candidates.first(where: { $0.tabID != nil && completion($0) == best.text }), let url = tab.url {
            let address = CommandBarDedupe.completionAddress(url)
            return (address.lowercased().hasPrefix(q) && address.count > q.count ? address : best.text, tab.id)
        }
        return best
    }

    // MARK: Formatting

    nonisolated static func humanURL(_ url: String) -> String {
        ChromePageAddress.commandBarPreview(url)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: L10n.language)
        f.unitsStyle = .short
        return f
    }()

    static func relative(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}

/// What Tab scopes the bar to, a pill before the field until Backspace on the empty field or
/// Escape (Arc's ScopedSearchType).
enum CommandBarScope: Equatable {
    /// Arc's Site Search: "youtube" Tab searches YouTube.
    case site(SiteSearch)
    /// The open tabs of the window's space (#49).
    case tabs
    /// Arc's typeTravel: Tab on the empty field lists the browser's actions (#195).
    case actions

    var name: String {
        switch self {
        case .site(let site): return site.name
        case .tabs: return TabSearchScope.name
        case .actions: return ActionSearchScope.name
        }
    }

    /// The hint at the field's end while Tab offers the scope: "Search YouTube", ChatGPT's "Ask ChatGPT" (#828).
    var hint: String {
        if case .site(let site) = self { return site.hint }
        return L10n.tr("Search \(name)")
    }
}

enum PopularDomains {
    static let list: [String] = [
        "google.com", "youtube.com", "github.com", "gmail.com", "mail.google.com", "docs.google.com", "drive.google.com",
        "calendar.google.com", "maps.google.com", "chatgpt.com", "claude.ai", "x.com", "twitter.com", "reddit.com",
        "wikipedia.org", "en.wikipedia.org", "amazon.com", "apple.com", "developer.apple.com", "netflix.com", "linkedin.com",
        "facebook.com", "instagram.com", "notion.so", "figma.com", "slack.com", "app.slack.com", "discord.com", "zoom.us",
        "vercel.com", "stackoverflow.com", "npmjs.com", "medium.com", "nytimes.com", "bbc.com", "spotify.com",
        "open.spotify.com", "dr.dk", "tv2.dk", "jysk.com", "jysk.dk", "stripe.com", "dashboard.stripe.com", "cloudflare.com",
        "aws.amazon.com", "console.cloud.google.com", "linear.app", "trello.com", "asana.com", "dropbox.com",
        "icloud.com", "twitch.tv", "pinterest.com", "ebay.com", "booking.com", "airbnb.com", "paypal.com",
        "convex.dev", "supabase.com", "openai.com", "platform.openai.com", "anthropic.com", "huggingface.co",
        "producthunt.com", "news.ycombinator.com", "arc.net", "tryspook.com", "kildahl.dk", "localhost:3000",
    ]
}

