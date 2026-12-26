import AppKit
import Observation
import SwiftUI

/// State + behaviour of the ⌘T / ⌘L bar. The panel and SwiftUI view read
/// from here; MainWindowController owns commits.
@MainActor
@Observable
final class CommandBarController {
    var isOpen = false
    /// How many times the bar has opened, so a command can tell it opened the bar itself (CommandBarShortcut, #1428).
    @ObservationIgnored var openings = 0

    var mode: CommandBarMode = .newTab

    var query = ""

    var result = SuggestionResult()

    var selectedIndex = 0

    /// Text pushed into the field from outside (prefill); bump version to apply.
    var fieldText = ""

    var fieldTextVersion = 0

    /// Pushed text arrives selected (a prefill); false puts the caret after it, or at `fieldTextCaret`.
    var fieldTextSelected = true

    /// Where the caret goes in pushed text that isn't selected: the developer bar's caret, carried into the panel (#1736).
    var fieldTextCaret: Int?

    var allowCompletion = true

    /// Text shown in the field while arrowing through rows (Chrome/Arc fill the
    /// field with the selected row); nil shows what was typed. Bump version to apply.
    var previewText: String?

    var previewVersion = 0

    /// Layout hints set by the window controller before opening.
    var panelWidth: CGFloat = CraMetrics.commandBarWidth

    var attached = false

    /// Arc's address panel (#663): opened by a click on the sidebar's address, it hangs from that
    /// field, sized to the address (CraCore SidebarAddressPanel), not centred in the window.
    var compact = false

    /// Arc's ⌘L on a page with the developer bar (#663 follow-up): the bar's address edited in place, the panel over the
    /// bar and across the card (CraCore DeveloperBarPanel). nil for every other bar.
    var developer: CommandBarDeveloperInput?

    /// The space whose palette colours the selected row and the info badge (CraCore CommandBarTones).
    var theme: SpaceTheme?

    var focusedSpaceID: UUID?

    /// The space "Switch to" leaves out when it isn't the focused one: a Little Window's (#316).
    var spaceShown: UUID?

    /// The window the bar belongs to. A Little Window's lists open tabs and archived pages as pages
    /// to load in it, not tabs to switch to in the browser window (CraCore LittleBarRows, #599).
    var window: CommandBarOpening.Window = .browser

    /// Arc's scoped search: Tab on "youtube" scopes the bar to YouTube, on "%" to the space's open
    /// tabs, on the empty field to the browser's actions (a pill before the field) until Backspace
    /// on an empty field or Escape.
    private(set) var scope: CommandBarScope?

    /// What was typed when Tab entered the scope; Backspace puts it back.
    private var scopeTyped = ""

    /// The URL ⌘L opened with (the page's), nil for ⌘T.
    private(set) var openedPrefill: String?

    /// Rows that open or change under a still pointer don't take the selection from the top row (#382).
    @ObservationIgnored private var hoverGate = HoverGate()

    /// The arrows moved the selection since the text last changed: a late answer leaves the rows as they are
    /// (CraCore CommandBarRelist). Set by ↑ and ↓, cleared by the next edit, wherever the selection is.
    @ObservationIgnored private var arrowed = false

    @ObservationIgnored private var searchEngineWatcher: DispatchSourceFileSystemObject?

    unowned let engine: SuggestionEngine

    unowned let store: SidebarStore

    var onCommit: (Suggestion?, String, CommandBarMode) -> Void = { _, _, _ in }

    /// Opens the row in a background tab; false when it has no page to open there.
    var onOpenInBackground: (Suggestion?, String) -> Bool = { _, _ in false }

    /// Opens the row as a split pane beside the current tab; false when it can't go there.
    var onOpenInSplit: (Suggestion?, String) -> Bool = { _, _ in false }

    /// Shift-Return on a search (Instant Links, #407): the phrase and the engine the bar searched with.
    /// Nil where the host has no space to open results in (a Little Window).
    var onInstantLinks: ((String, ChromiumSearchEngine) -> Void)?

    var onClose: () -> Void = {}

    /// Supplied by this bar's window, not the globally selected tab (which may belong to another window).
    var currentPageURL: () -> String? = { nil }

    @ObservationIgnored private var quickActionTask: Task<Void, Never>?
    @ObservationIgnored private var quickActionRequest: QuickActionRequest?
    @ObservationIgnored private var quickActionURL: String?
    @ObservationIgnored private var quickActionCommit: (() -> Void)?

    private struct QuickActionRequest: Equatable {
        let query: String
        let invocation: QuickActionInvocation
    }

    /// Arc's search-suggestions notice (CraCore SearchSuggestionsNotice, #314): the (i) at the field's end
    /// opens a banner in the bottom row's place for this ⌘T.
    private(set) var noticePressed = false

    /// The banner's Search Settings… and its "here" (Cra's privacy page).
    var onNoticeSettings: () -> Void = {}

    var onNoticeLearnMore: () -> Void = {}

    init(engine: SuggestionEngine, store: SidebarStore) {
        self.engine = engine
        self.store = store
    }

    /// The group whose + row opened the bar (Open folders on cards), where its new tab goes; every opening sets it.
    private(set) var group: UUID?

    /// How the bar is closing, read by `onClose`: a pick, or a dismissal (Esc, its ✕, a click past it). Add Split
    /// View's empty pane goes with a dismissed bar (EmptyPaneBar, #1226).
    private(set) var closing: EmptyPaneBar.Closing = .dismissed

    /// Open on the home page: it lists nothing until something is typed (CraCore HomePage.listsRows). Set before `open`.
    var quietUntilTyped = false
    /// Set while Escape closes the bar (HomePage.escapeClosesTab).
    var closingByEscape = false
}

extension CommandBarController {
    /// Settings ▸ Advanced ▸ Command bar (#457, not in Arc): a site search fills the bar with the
    /// site's colour (CraCore ScopedSearchFill).
    var fillsSiteScope: Bool { store.settings.commandBarSiteColor }
    /// Settings ▸ Design ▸ Command bar ▸ Liquid Glass command bar, where macOS can draw it (Discussion #2011).
    var liquidGlass: Bool {
        store.settings.commandBarGlass(supported: SidebarControlGlass.isSupported, reduceTransparency: ReduceTransparency.shared.isOn)
    }

    var placeholder: String {
        if case .site(let site)? = scope { return site.placeholder }
        if scope != nil { return L10n.tr("Search…") }
        switch mode {
        case .newTab: return L10n.tr("Search or Enter URL…")
        case .editURL: return L10n.tr("Edit URL or search…")
        }
    }

    func open(mode: CommandBarMode, prefill: String?, group: UUID? = nil) {
        openings += 1
        let hasPrefill = !(prefill?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
        engine.beginSession(spaceShown: spaceShown, prepareAsync: !hasPrefill) { [weak self] in
            guard let self, self.isOpen else { return }
            self.relist()
        }
        searchEngineWatcher?.cancel()
        searchEngineWatcher = engine.watchSearchEngines { [weak self] in self?.relist() }
        self.mode = mode
        self.group = group
        scope = nil
        openedPrefill = prefill
        query = prefill ?? ""
        fieldText = query
        fieldTextSelected = true
        fieldTextVersion += 1
        allowCompletion = false
        selectedIndex = 0
        arrowed = false
        previewText = nil
        noticePressed = false
        refreshQuickAction()
        result = listed(engine.suggestions(for: query, mode: mode, currentTabID: store.selectedTabID, spaceShown: spaceShown, folderSpace: window == .browser ? focusedSpaceID : nil))
        isOpen = true
        if onInstantLinks != nil { InstantLinksService.shared.prewarm(store) }
    }

    /// The window's space changed under the open bar: its tab list follows, as Arc's does (#721).
    /// "Only this space's tabs" and the other-space labels both read the space when the bar lists.
    func follow(space: UUID) {
        guard isOpen, focusedSpaceID != space else { return }
        focusedSpaceID = space
        engine.spaceChanged()
        if scope == .tabs { update(query: query, allowCompletion: allowCompletion) } else { relist() }
    }

    /// Open on the home page: it lists nothing until something is typed (CraCore HomePage.listsRows), so the site cards
    /// under it stay in view. Set before `open`.
    private var quiet: Bool { quietUntilTyped && !HomePage.listsRows(query: query, scoped: scope != nil) }

    /// Text typed on the home page before the bar was open: it goes in with the caret after it, so typing goes on. The
    /// developer bar's edit comes with its caret (#1736): inside the text, nothing is completed after it.
    func typeIn(_ text: String, caret: Int? = nil) {
        let end = (text as NSString).length
        let at = caret.map { min(max(0, $0), end) }
        fieldText = text
        fieldTextSelected = false
        fieldTextCaret = at
        fieldTextVersion += 1
        update(query: text, allowCompletion: at == nil || at == end)
    }

    /// Replace the typed text (scripting / tests).
    func setQuery(_ text: String) {
        fieldText = text
        fieldTextSelected = true
        fieldTextVersion += 1
        update(query: text, allowCompletion: true)
    }

    func update(query newQuery: String, allowCompletion: Bool) {
        query = newQuery
        self.allowCompletion = allowCompletion
        arrowed = false
        quickActionCommit = nil
        refreshQuickAction()
        if let scope {
            switch scope {
            case .site(let site):
                // The profile's older searches there come in a moment later (#2478).
                if engine.listsPastSearches {
                    engine.fetchHistory(for: newQuery, spaceShown: spaceShown) { [weak self] in
                        guard let self, self.isOpen, self.query == newQuery, self.scope == scope, !self.arrowed else { return }
                        self.result = self.listed(self.engine.suggestions(for: newQuery, in: site, completing: self.allowCompletion, spaceShown: spaceShown))
                    }
                }
                result = listed(engine.suggestions(for: newQuery, in: site, completing: allowCompletion, spaceShown: spaceShown))
            case .tabs:
                result = listed(engine.suggestions(for: newQuery, inTabsOf: focusedSpaceID ?? store.focusedSpaceID, currentTabID: store.selectedTabID))
            case .actions:
                result = listed(engine.suggestions(forActionsMatching: newQuery, currentTabID: store.selectedTabID, spaceShown: spaceShown))
            }
            selectedIndex = 0
            previewText = nil
            return
        }
        // Asked first: while the answer loads, the previous one keeps its rows.
        let typed = newQuery
        engine.fetchSearchSuggestions(for: typed) { [weak self] in
            guard let self, self.isOpen, self.query == typed else { return }
            self.relist()
        }
        engine.fetchHistory(for: typed, spaceShown: spaceShown) { [weak self] in
            guard let self, self.isOpen, self.query == typed else { return }
            self.relist()
        }
        result = listed(engine.suggestions(for: newQuery, mode: mode, currentTabID: store.selectedTabID, spaceShown: spaceShown, folderSpace: window == .browser ? focusedSpaceID : nil))
        if !allowCompletion { result.inlineCompletion = nil }
        selectedIndex = 0
        previewText = nil
    }

    /// Search suggestions, history or engines changed: list again, keeping the selection on its row while that is
    /// listed. Once the arrows moved the selection for what is typed, nothing that comes in changes the rows: only
    /// one that went away leaves (CraCore CommandBarRelist).
    private func relist() {
        guard scope == nil else { return }
        if arrowed {
            dropGoneRows()
            return
        }
        let shown = result.items.map(\.id)
        let selectedID = shown.indices.contains(selectedIndex) ? shown[selectedIndex] : nil
        result = listed(engine.suggestions(for: query, mode: mode, currentTabID: store.selectedTabID, spaceShown: spaceShown, folderSpace: window == .browser ? focusedSpaceID : nil))
        if !allowCompletion { result.inlineCompletion = nil }
        selectedIndex = CommandBarRelist.rows(shown: shown, selected: selectedIndex, fresh: result.items.map(\.id), arrowed: false).selected
        let stillSelected = result.items.indices.contains(selectedIndex) && result.items[selectedIndex].id == selectedID
        if !stillSelected, previewText != nil {
            previewText = nil
            previewVersion += 1
        }
    }

    /// A row whose tab closed leaves the arrowed list; the row that takes its place is selected if it was (`gone`: also
    /// a row deleted from history).
    @discardableResult
    private func dropGoneRows(also gone: String? = nil) -> Bool {
        let shown = result.items
        let rows = CommandBarRelist.rows(shown: shown.map(\.id), selected: selectedIndex, fresh: [], arrowed: true) { id in
            id == gone || shown.first { $0.id == id }.map(self.isGone) == true
        }
        guard rows.ids.count != shown.count else { return false }
        // The completion goes with the row that supplies it.
        result.inlineCompletion = CommandBarRelist.completion(result.inlineCompletion, from: result.completionRowID, listed: rows.ids)
        let wasSelected = shown.indices.contains(selectedIndex) ? shown[selectedIndex].id : nil
        hoverGate.listChanged(pointerAt: NSEvent.mouseLocation)
        result.items = shown.filter { rows.ids.contains($0.id) }
        selectedIndex = rows.selected
        if result.items.indices.contains(selectedIndex), result.items[selectedIndex].id == wasSelected { return true }
        previewText = selectedIndex == 0 ? nil : result.items.indices.contains(selectedIndex) ? fillText(for: result.items[selectedIndex]) : nil
        previewVersion += 1
        return true
    }

    /// A tab's row whose tab is closed.
    private func isGone(_ s: Suggestion) -> Bool {
        if case .switchToTab(let id) = s.kind { return store.item(id) == nil }
        return false
    }

    /// cra://debug?commandBarAnswer: the search engine's answer for `text` (what is typed, by default) comes in, as
    /// from the network, to the request cra://debug?commandBarHold kept waiting. false when none waits for it.
    func debugSearchAnswer(_ texts: [String], for text: String?) -> Bool {
        engine.debugSearchAnswer(for: text ?? query, texts: texts)
    }

    func moveSelection(by delta: Int) {
        guard !result.items.isEmpty else { return }
        quickActionCommit = nil
        let n = result.items.count
        selectedIndex = ((selectedIndex + delta) % n + n) % n
        arrowed = true
        // The top row is what was typed (plus its inline completion).
        previewText = selectedIndex == 0 ? nil : fillText(for: result.items[selectedIndex])
        previewVersion += 1
    }

    /// What the field shows for a selected row: the address for pages, the
    /// query for searches, the name for commands.
    private func fillText(for s: Suggestion) -> String {
        if s.id == "typed" { return query }
        switch s.kind {
        case .search, .command, .switchSpace, .moveToSpace, .moveToFolder, .revealFolder:
            return s.title
        case .switchToTab, .archived, .history, .navigate, .topDomain:
            // Arc's: https:// stays, so the field copies as a working link; http:// goes (#1074).
            guard let url = s.url else { return s.title }
            return CommandBarFill.address(url)
        }
    }

    /// Tab on text that starts a site search's host, on "%", or on the empty field: scope the bar to it.
    func enterScope() -> Bool {
        guard scope == nil, previewText == nil, let offered = result.scope else { return false }
        scopeTyped = query
        scope = offered
        pushFieldText("")
        return true
    }

    /// Space typed after a search engine's keyword (`before`, now `after`): scope the bar to that engine, as Chromium's
    /// omnibox does (#944). Backspace on the empty field gives back the keyword with its space.
    func enterScopeBySpace(before: String, after: String, typed: Bool) -> Bool {
        guard scope == nil, let site = engine.spaceScope(before: before, after: after, typed: typed) else { return false }
        scopeTyped = after
        scope = .site(site)
        pushFieldText("")
        return true
    }

    /// ⌥⌘G with ChatGPT in the Command Bar on (#828): the bar, just opened, scoped to ChatGPT, as Arc's is.
    func openScoped(to site: SiteSearch) {
        scopeTyped = ""
        scope = .site(site)
        pushFieldText("")
    }

    /// The home page's Tabs and Actions chips (Search Scopes): the bar, just opened, in that scope.
    func openScoped(_ to: CommandBarScope) {
        scopeTyped = ""
        scope = to
        pushFieldText("")
    }

    /// Backspace on the empty scoped field: back to what was typed, the hint showing again.
    func leaveScope() {
        guard scope != nil else { return }
        scope = nil
        pushFieldText(scopeTyped)
    }

    /// Escape in a scope goes back to how the bar opened rather than closing it (Arc).
    func cancelScope() {
        guard scope != nil else { return }
        open(mode: mode, prefill: openedPrefill, group: group)
    }

    private func pushFieldText(_ text: String) {
        fieldText = text
        fieldTextSelected = false
        fieldTextVersion += 1
        update(query: text, allowCompletion: false)
    }

    /// Accept the inline completion (Tab / →).
    func acceptCompletion() -> Bool {
        guard let c = result.inlineCompletion else { return false }
        fieldText = c
        fieldTextSelected = true
        fieldTextVersion += 1
        update(query: c, allowCompletion: false)
        return true
    }

    func commit() {
        if waitForQuickAction({ [weak self] in self?.commit() }) { return }
        guard let (selected, typed) = committed() else { return }
        close(for: .pick)
        onCommit(selected, typed, mode)
    }

    /// Shift-Return (Instant Links): on a search row, with the feature on and Apple Intelligence able,
    /// the bar closes and the model plans what was typed. Anything else is Return.
    func commitInstantLinks() {
        if waitForQuickAction({ [weak self] in self?.commitInstantLinks() }) { return }
        guard let (selected, typed) = committed() else { return }
        if let onInstantLinks, InstantLinksService.shared.isAvailable(store), let phrase = instantLinksPhrase(selected) {
            // Before close(): the row needs to know whether the New Tab row is the open one.
            onInstantLinks(phrase, engine.searchEngine)
            close(for: .pick)
            return
        }
        close(for: .pick)
        onCommit(selected, typed, mode)
    }

    /// What Shift-Return searches: what was typed (never the inline completion Return would take), or a
    /// search suggestion's text; nil for any other row.
    private func instantLinksPhrase(_ selected: Suggestion?) -> String? {
        guard scope == nil else { return nil }
        let text: String
        if let selected {
            guard selected.kind == .search else { return nil }
            text = selected.id == "typed" ? query : selected.title
        } else {
            guard !engine.isAddress(query) else { return nil }
            text = query
        }
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return phrase.isEmpty ? nil : phrase
    }

    /// ⌘Return (Arc): the row's page opens in a new background tab and the bar stays open with
    /// what was typed, so the next ⌘Return opens another. Rows that open no page, and hosts with
    /// no tabs to open (a Little Window), take it as Return.
    func commitInBackground() {
        if waitForQuickAction({ [weak self] in self?.commitInBackground() }) { return }
        guard let (selected, typed) = committed() else { return }
        if onOpenInBackground(selected, typed) { return }
        close(for: .pick)
        onCommit(selected, typed, mode)
    }

    /// ⌥Return: the row opens in Split View with the current tab. Rows that open no page, and
    /// hosts with no split to make (a Little Window, an empty tab), take it as Return.
    func commitInSplit() {
        if waitForQuickAction({ [weak self] in self?.commitInSplit() }) { return }
        guard let (selected, typed) = committed() else { return }
        close(for: .pick)
        if !onOpenInSplit(selected, typed) { onCommit(selected, typed, mode) }
    }

    private func committed() -> (Suggestion?, String)? {
        // The selected row's tab closed while the arrows held the list: the row leaves, and Return runs nothing.
        if arrowed, result.items.indices.contains(selectedIndex), isGone(result.items[selectedIndex]) {
            dropGoneRows()
            return nil
        }
        return target
    }

    /// The row Return runs and the text it takes, nil when it runs nothing.
    private var target: (Suggestion?, String)? {
        if quiet { return nil }
        if case .site(let site)? = scope, result.query.isEmpty {
            return site.homeURL.map { (nil, $0) }
        }
        let selected = result.items.indices.contains(selectedIndex) ? result.items[selectedIndex] : nil
        // No tab or action matched: Return has nowhere to go, and neither scope searches the web.
        if scope == .tabs || scope == .actions, selected == nil { return nil }
        var typed = query
        // Enter on the typed row with an inline completion goes to the completion.
        if selectedIndex == 0, let c = result.inlineCompletion, selected?.id == "typed" { typed = c }
        return (selected, typed)
    }

    /// cra://debug?commandBarTarget: what Return would run, without running it: the selected row's id and the text
    /// it takes, then the text the field shows for an arrowed-to row ("-" while it shows what was typed).
    var debugTarget: String {
        guard let (selected, typed) = target else { return "none" }
        return "\(selected?.id ?? "-") \(typed) preview=\(previewText ?? "-")"
    }

    /// A row clicked (or picked by cra://debug?commandBarPick): a pick like Return, so Add Split View's empty pane
    /// takes it instead of closing with the bar (#645, #1226).
    func commit(_ suggestion: Suggestion) {
        if suggestion.id == "typed", quickActionTask != nil {
            quickActionCommit = { [weak self] in
                guard let self else { return }
                self.commit(self.scriptedQuickActionRow ?? suggestion)
            }
            return
        }
        close(for: .pick)
        onCommit(suggestion, query, mode)
    }

    private var suggestionsOn: Bool { store.settings.searchSuggestions }

    private var noticeDismissed: Bool { store.prefs.searchSuggestionsNoticeDismissed }

    /// The trailing shortcut hint offered on the field while unscoped and not arrowed onto a row;
    /// nil for actions (Arc shows no hint on the empty field).
    var offeredScopeHint: CommandBarScopeHint? {
        guard scope == nil, previewText == nil, let offered = result.scope, offered != .actions else { return nil }
        return CommandBarScopeHint(text: offered.hint, acceptsSpace: result.scopeAcceptsSpace)
    }

    var showsNoticeBadge: Bool {
        SearchSuggestionsNotice.showsBadge(suggestionsOn: suggestionsOn, dismissed: noticeDismissed, bannerShown: noticePressed,
                                           scoped: scope != nil, offersSite: offeredScopeHint != nil)
    }

    var showsNoticeBanner: Bool {
        SearchSuggestionsNotice.showsBanner(suggestionsOn: suggestionsOn, dismissed: noticeDismissed, bannerShown: noticePressed)
    }

    /// Row places the panel is sized for: the rows and the banner.
    /// The places the bar is sized for: the rows in view (Arc's five; more scroll behind them, #805) and the banner's.
    var rowPlaces: Int {
        SearchSuggestionsNotice.rowPlaces(rows: CommandBarRowWindow.shown(count: result.items.count, banner: showsNoticeBanner), banner: showsNoticeBanner)
    }

    /// The (i): the banner takes the last row's place.
    func showNotice() {
        guard showsNoticeBadge else { return }
        noticePressed = true
        result = listed(result)
        if selectedIndex >= result.items.count { selectedIndex = max(0, result.items.count - 1) }
    }

    /// Dismiss: the banner and the badge go for good, and the last row comes back.
    func dismissNotice() {
        store.prefs.searchSuggestionsNoticeDismissed = true
        noticePressed = false
        relist()
    }

    func openNoticeSettings() {
        close()
        onNoticeSettings()
    }

    func openNoticeLearnMore() {
        close()
        onNoticeLearnMore()
    }

    /// Whether row `index` is a visited page's or an archived tab's, which Arc's ✕ and ⌥⌘⌫ delete (#779).
    func canDelete(row index: Int) -> Bool {
        guard scope == nil, result.items.indices.contains(index), !store.window().isIncognito else { return false }
        return SuggestionDeletion.deletes(rowID: result.items[index].id)
    }

    /// Arc's Delete Suggestion (#779): row `index` (the ✕ clicked) or the selected row (⌥⌘⌫) leaves the bar's
    /// profile's history and the list (an archived tab's row leaves the archive too); the selection stays on its line.
    /// false when the row is neither a visited page's nor an archived tab's.
    @discardableResult
    func delete(row index: Int? = nil) -> Bool {
        let i = index ?? selectedIndex
        guard canDelete(row: i), engine.delete(result.items[i]) else { return false }
        if arrowed {
            // The arrows hold the list: only the deleted row leaves it.
            dropGoneRows(also: result.items[i].id)
            return true
        }
        let selectedID = i == selectedIndex ? nil : result.items.indices.contains(selectedIndex) ? result.items[selectedIndex].id : nil
        result = listed(engine.suggestions(for: query, mode: mode, currentTabID: store.selectedTabID, spaceShown: spaceShown, folderSpace: window == .browser ? focusedSpaceID : nil))
        if !allowCompletion { result.inlineCompletion = nil }
        selectedIndex = result.items.firstIndex { $0.id == selectedID }
            ?? SuggestionDeletion.selection(afterDeleting: i, count: result.items.count)
        previewText = selectedIndex == 0 ? nil : result.items.indices.contains(selectedIndex) ? fillText(for: result.items[selectedIndex]) : nil
        previewVersion += 1
        return true
    }

    /// The pointer is over row `index`: it selects the row once the pointer has moved since the
    /// rows last changed (CraCore HoverGate, #382).
    func hover(row index: Int) {
        guard hoverGate.isHover(pointerAt: NSEvent.mouseLocation), selectedIndex != index else { return }
        selectedIndex = index
    }

    /// What the engine listed, as this window lists it. All of it: the rows past the ones in view
    /// scroll into it (#805); the banner takes a place in view, not a row.
    private func listed(_ r: SuggestionResult) -> SuggestionResult {
        hoverGate.listChanged(pointerAt: NSEvent.mouseLocation)
        var r = r
        if scope == nil, let request = quickActionRequest, request.query == query, quickActionTask == nil {
            let row: Suggestion
            if let action = scriptedQuickActionRow {
                r.items.removeAll { $0.id == action.id }
                row = action
                r.scope = nil
            } else {
                // A declined action searches the whole original query, and names the default engine in the visible row.
                r.items.removeAll { $0.id == "typed" }
                let caption = L10n.tr("Search \(engine.searchEngine.name)")
                row = Suggestion(id: "typed", kind: .search, title: query, subtitle: caption, url: engine.searchURL(query),
                                 faviconKey: nil, symbol: "magnifyingglass", trailing: caption, score: 1000)
            }
            r.items.insert(row, at: 0)
            r.items = Array(r.items.prefix(CommandBarRowWindow.rows(store.settings)))
            r.inlineCompletion = nil
            r.completionRowID = nil
            r.scopeAcceptsSpace = false
        }
        if quiet {
            r.items = []
            r.inlineCompletion = nil
        }
        r.items = r.items.map(inWindow)
        return r
    }

    /// The list scrolled under a resting pointer (#805): the row now under it isn't hovered.
    func listScrolled() {
        hoverGate.listChanged(pointerAt: NSEvent.mouseLocation)
    }

    /// An open tab's or an archived page's row as this window's bar lists it: in a Little Window, and for
    /// an archived page under ⌘L, a page to load there, listed like a history row (no "Switch to Tab" or "Restore").
    private func inWindow(_ s: Suggestion) -> Suggestion {
        let row: LittleBarRows.Row
        switch s.kind {
        case .switchToTab: row = .openTab
        case .archived: row = .archivedPage
        default: return s
        }
        var tabsScope = false
        if case .tabs = scope { tabsScope = true }
        guard LittleBarRows.action(for: row, in: window, tabsScope: tabsScope, editingAddress: mode == .editURL) == .loadInWindow,
              let url = s.url, !url.isEmpty else { return s }
        return Suggestion(id: s.id, kind: .history, title: s.title, subtitle: SuggestionEngine.humanURL(url), url: url,
                          faviconKey: s.faviconKey, symbol: s.symbol, trailing: nil, score: s.score, loose: s.loose)
    }

    /// Escape on the field (no scope to leave): the bar closes, and the home page's New Tab with nothing typed closes
    /// with it (HomePage.escapeClosesTab).
    func escape() {
        closingByEscape = true
        defer { closingByEscape = false }
        close()
    }

    func close() { close(for: .dismissed) }

    private func close(for how: EmptyPaneBar.Closing) {
        guard isOpen else { return }
        closing = how
        defer { closing = .dismissed }
        isOpen = false
        quickActionTask?.cancel()
        quickActionTask = nil
        quickActionRequest = nil
        quickActionURL = nil
        quickActionCommit = nil
        scope = nil
        searchEngineWatcher?.cancel()
        searchEngineWatcher = nil
        engine.endSession()
        onClose()
    }

    private var scriptedQuickActionRow: Suggestion? {
        guard let request = quickActionRequest, request.query == query, let url = quickActionURL else { return nil }
        return Suggestion(id: "scriptedQuickAction:\(request.invocation.alias)", kind: .navigate, title: query, subtitle: url,
                          url: url, faviconKey: nil, symbol: "bolt.fill", trailing: L10n.tr("Quick Action"), score: 1000)
    }

    /// Enter pressed before the local worker replies waits for that reply, rather than accidentally searching the command.
    private func waitForQuickAction(_ commit: @escaping () -> Void) -> Bool {
        guard quickActionTask != nil, scope == nil, selectedIndex == 0, !arrowed else { return false }
        quickActionCommit = commit
        return true
    }

    private func refreshQuickAction() {
        let invocation = scope == nil ? store.quickActions.invocation(for: query, currentURL: currentPageURL()) : nil
        let request = invocation.map { QuickActionRequest(query: query, invocation: $0) }
        guard request != quickActionRequest else { return }
        quickActionTask?.cancel()
        quickActionTask = nil
        quickActionRequest = request
        quickActionURL = nil
        quickActionCommit = nil
        guard let request, let executable = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("CraPluginHost") else { return }

        // Only a matching alias launches the existing plugin host; unrelated text never executes user code.
        quickActionTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> String? in
                guard !Task.isCancelled else { return nil }
                return request.invocation.resolve(executable: executable)
            }
            let url = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, let self, self.quickActionRequest == request, self.isOpen else { return }
            self.quickActionTask = nil
            self.quickActionURL = url
            let selectedFirst = self.selectedIndex == 0 && !self.arrowed
            self.relist()
            if selectedFirst { self.selectedIndex = 0 }
            let commit = self.quickActionCommit
            self.quickActionCommit = nil
            commit?()
        }
    }
}

extension NSApplication {
    /// Another app's floating panel has the keyboard over Cra, still the active app (CommandBarClosing, #2793).
    var otherAppsPanelHasKeys: Bool {
        CommandBarClosing.otherAppsPanelHasKeys(craActive: isActive, keyWindowHasKeys: keyWindow?.isKeyWindow)
    }
}

/// Borderless floating panel that can take keyboard focus.
final class CommandBarPanel: InWindowPanel {
    /// The panel lost the keys: tells `finish` which window holds them, which decides whether the bar
    /// closes (#551) and where the keys go (#429). A click says at once, so a click on the bar's own
    /// window still closes the bar and focuses its page before the click lands; anything else (⌘`, the Window menu) is read once AppKit has handed the keys over.
    /// `owns` is true for the bar's window and the windows that belong to it (its page, its Peek).
    @MainActor
    func keysWent(owns: @escaping (NSWindow) -> Bool, finish: @escaping (CommandBarClosing.KeyHolder) -> Void) {
        func holder(_ w: NSWindow?) -> CommandBarClosing.KeyHolder {
            guard let w, w !== self else { return .none }
            var x: NSWindow? = w
            while let c = x {
                if owns(c) { return .barsWindow }
                x = c.parent
            }
            return .otherWindow
        }
        let event = NSApp.currentEvent
        if let event, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), let clicked = event.window {
            finish(holder(clicked))
            return
        }
        DispatchQueue.main.async {
            finish(!NSApp.isActive ? .none : NSApp.otherAppsPanelHasKeys ? .otherAppsPanel : holder(NSApp.keyWindow))
        }
    }

    /// Another app came to the front with the bar open (#551): the bar waits at the normal level, right over its own
    /// window, so the app in front covers it as it covers that window. At the floating level it stayed over the other
    /// app (Discord, nyx). Ordered over its window as well: a window that isn't a child of it goes in front of every
    /// window at its new level, the other app's too.
    func waitsBehindOtherApps(over window: NSWindow?) {
        level = .normal
        guard let window, window.isVisible else { return }
        order(.above, relativeTo: window.windowNumber)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// ⌥⌘⌫ deletes the selected visited page, as Arc's Delete Suggestion (#779). The field editor never turns it into a
    /// command (⌘⌫ and ⌥⌫ are its own), so the panel takes it as it arrives; on any other row it does nothing.
    override func sendEvent(_ event: NSEvent) {
        if takesHostedKey(event) { return }
        super.sendEvent(event)
    }

    /// Drawn in the browser window (#1927), the panel's keys come through the window's sendEvent, which asks here.
    override func takesHostedKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, SuggestionDeletion.isShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue),
              let bar = content as? CommandBarView else { return false }
        bar.deleteSelectedSuggestion()
        return true
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 680, height: 60),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }
}
