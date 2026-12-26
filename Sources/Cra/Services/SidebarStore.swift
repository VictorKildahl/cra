import CryptoKit
import Foundation
import Observation

/// The single source of truth for spaces, tabs, folders, favorites, the
/// archive and window preferences. Mutations here are what Arc's
/// SidebarDataStore mutations do; persistence mirrors its Storable*.json files.
@MainActor
@Observable
final class SidebarStore {
    // MARK: State

    private(set) var spaces: [UUID: Space] = [:]

    /// The stored theme of a space whose theme an editor is previewing (`previewTheme`): what
    /// goes to disk until the editor saves, and what Cancel or Escape puts back.
    @ObservationIgnored private var storedThemes: [UUID: SpaceTheme] = [:]

    private(set) var spaceOrder: [UUID] = []

    /// Profiles besides Default, in the order they were made.
    private(set) var profiles: [BrowserProfile] = []

    /// Tab containers (#1535), in the order menus list them: each keeps its tabs' cookies and storage apart.
    /// The tab containers (#1535): Firefox's four until the person changes the list (on by default, Victor 14 Dec 2026).
    var tabContainers: [TabContainer] = TabContainer.starters()
    /// Whether the list is the person's own (changed, or a tab put in one), and so saved in sidebar.json.
    var tabContainersChanged = false
    /// Profile spaces already asked this session what to do with their container tabs (Discussion #1749): a question closed
    /// unanswered comes back at the next launch, not at every refresh. Not saved.
    @ObservationIgnored var containerQuestionAsked: Set<UUID> = []
    /// Profile spaces a container tab was just dragged or moved into: their question comes at once, from the window in use,
    /// whichever space it shows (Discussion #1749, Victor 16 Dec 2026). Not saved.
    @ObservationIgnored var containerQuestionDue: Set<UUID> = []

    /// The Default profile's name once renamed (#666); nil shows "Default".
    private(set) var defaultProfileName: String?

    /// Arc's favorites per profile, with Share Favorites on (#154): the list each profile's
    /// spaces show. One stays while no space uses its profile.
    private(set) var profileFavorites: [ProfileFavorites] = []

    /// Observed item by item (ItemTable): a view re-renders when an item it read changes.
    let items = ItemTable()

    private(set) var archive: [ArchivedItem] = [] {
        didSet {
            archiveChanged = true; archiveVersion &+= 1
            // The whole file, unless `archiveInFront` says it was only that.
            archiveGrowth = ArchiveGrowth()
            // An entry that leaves the archive (overflow, Remove, Clear, browsing data, auto-archive passes) takes its
            // "closed while unselected" mark with it (#1133).
            if !closedWhileUnselected.isEmpty { closedWhileUnselected.formIntersection(archive.lazy.map(\.id)) }
        }
    }

    @ObservationIgnored private(set) var archiveVersion = 0
    @ObservationIgnored private(set) var historyVersion = 0
    @ObservationIgnored private var typedHostsKept: (version: Int, profile: UUID?, hosts: Set<String>)?
    /// archive.json is by far the largest file; it is written only when the archive changed.
    @ObservationIgnored private var archiveChanged = false
    /// What the archive's next save writes: the entries put in front of it, or the whole file (ArchiveRecent).
    @ObservationIgnored private var archiveGrowth = ArchiveGrowth()
    @ObservationIgnored private var lastSavedPrefs: WindowPrefs?
    @ObservationIgnored private var isLoadingInitialState = false

    var prefs = WindowPrefs() {
        didSet {
            if !isLoadingInitialState { savePrefsIfChanged() }
            notifyItemReaders(of: oldValue)
            followSpaceInFront()
        }
    }

    var settings = AppSettings() {
        didSet {
            guard !isLoadingInitialState else { return }
            // Deliver the disable edge inline, including master-switch/replacement and same-turn off/on.
            if oldValue.askOnPage && !settings.askOnPage {
                NotificationCenter.default.post(name: AskOnPage.disabledNotification, object: self)
            }
            scheduleSettingsSave()
            changedHere()
            if settings.tidyDownloads != oldValue.tidyDownloads { tidyDownloadsChanged(settings.tidyDownloads) }
            if settings.tidyTabs != oldValue.tidyTabs { tidyTabsChanged(settings.tidyTabs) }
            if settings.fiveSecondPreviews != oldValue.fiveSecondPreviews { fiveSecondPreviewsChanged(settings.fiveSecondPreviews) }
            if settings.tidyTabTitles != oldValue.tidyTabTitles { tidyTabTitlesChanged(settings.tidyTabTitles) }
            if settings.tidyGroupNames != oldValue.tidyGroupNames { tidyGroupNamesChanged(settings.tidyGroupNames) }
            if settings.notifyMe != oldValue.notifyMe { notifyMeChanged(settings.notifyMe) }
        }
    }

    @ObservationIgnored var fiveSecondPreviewsChanged: (Bool) -> Void = { _ in }

    private(set) var history: [String: HistoryEntry] = [:] { didSet { historyVersion &+= 1 } }

    private(set) var ranking = RankingData()

    private(set) var quickActions = QuickActions()
    /// Bumped on every structural change; cheap way for AppKit code to observe.
    private(set) var revision = 0

    /// The browser window that menu commands, new tabs and the command bar act on:
    /// the one the user is in (AppDelegate follows the key window).
    @ObservationIgnored var activeWindowID = UUID() {
        didSet {
            if !isStandalone(window: activeWindowID) { lastNormalWindowID = activeWindowID }
            followSpaceInFront()
        }
    }

    /// Discussion #929: the spaces whose lock is open now. What the sidebar and the windows follow; never saved.
    private(set) var openLocks: Set<UUID> = []
    /// Which of them is in front, and when the others lock again (CraCore SpaceLockSession).
    @ObservationIgnored private var lockSession = SpaceLockSession()
    @ObservationIgnored private var lockAgain: (at: Date, work: ScheduledWork)?
    /// Whether Cra is the app in use: a space is in front only then (AppDelegate).
    @ObservationIgnored var appInUse = true { didSet { if appInUse != oldValue { followSpaceInFront() } } }
    /// Told at once which spaces locked (none when one opened), with the store already hiding them.
    @ObservationIgnored var onLocksChanged: (Set<UUID>) -> Void = { _ in }

    /// The normal window in use last: where links from other apps and the Library go
    /// while an incognito or Blank Window is in front.
    @ObservationIgnored private(set) var lastNormalWindowID = UUID()

    /// Spaces of incognito windows. Not in `spaceOrder`, never saved.
    private(set) var incognitoSpaceIDs: Set<UUID> = []

    /// Spaces of Blank Windows (BlankWindow, #220): saved with the window, in no space list.
    private(set) var blankSpaceIDs: Set<UUID> = []
    /// The Favorite each tab of a dragged-out window was opened from (#2589), this run only: after a relaunch a click on
    /// the Favorite finds its tab by address.
    private var draggedOutFavorites: [UUID: UUID] = [:]

    /// Told once when a window that shows no tab comes to show one (window, tab): set while Cra has just started on a
    /// new tab, so the log says what opened a tab then (#1298).
    @ObservationIgnored var onShowsATabAgain: ((UUID, UUID) -> Void)?
    /// Per window, every tab it showed before, newest first: a close walks back through them to one still loaded
    /// (CloseSuccessor, #1443), as a Favorite's ⌘W does (#870). Not saved: after a relaunch none of them has a page.
    @ObservationIgnored private var shownTabs: [UUID: ShownTabs<UUID>] = [:]

    /// Per window and space, the pinned row a collapsed pinned section keeps in sight (PinnedPeek).
    /// Not saved, like Arc's peekedPinnedSidebarItemID. Observed: the collapsed list draws it.
    private var pinnedPeeks: [UUID: [UUID: UUID]] = [:]

    /// Per window and space, the open tab a drop on the collapsed name pinned (#1014): Arc lists a collapsed section's
    /// peeked row, set when a pinned tab comes on screen, so a tab pinned while open isn't listed until it comes on
    /// screen again (offline Arc 1.174.3, 30 Nov 2026).
    private var droppedOpen: [UUID: [UUID: UUID]] = [:]
    /// Copies a tab's live page into its duplicate as Duplicate makes it, before the original moves on or closes (#1893).
    @ObservationIgnored var duplicatePage: (UUID, UUID) -> Void = { _, _ in }
    /// Whether a tab's page is loaded; AppDelegate asks the windows' browser managers.
    @ObservationIgnored var hasPage: (UUID) -> Bool = { _ in true }

    /// A tab came into a space's pinned tabs from elsewhere (⌘D, a drag, a menu): Tidy Tab Titles
    /// may give it a shorter name (TidyTitlesService).
    @ObservationIgnored var tabPinned: (UUID) -> Void = { _ in }

    /// A link group got a tab, or a tab in one its title: Max ▸ Tidy Group Names may name it (LinkGroupNames).
    @ObservationIgnored var linkGroupChanged: (UUID) -> Void = { _ in }

    @ObservationIgnored var tidyGroupNamesChanged: (Bool) -> Void = { _ in }

    /// A tab's page went to another host, with no change to the sidebar's tree: the group the tab is in may now hold tabs
    /// from two sites (GroupAutoColorService, GroupEmojiService).
    @ObservationIgnored var tabChangedSite: (UUID) -> Void = { _ in }

    /// Max ▸ Notify Me turned on or off: checks start, or the one under way stops (PageWatchService).
    @ObservationIgnored var notifyMeChanged: (Bool) -> Void = { _ in }

    /// A page Chrome keeps out of incognito was opened from an incognito window and went to this
    /// normal window instead (#412): AppDelegate brings that window to the front.
    @ObservationIgnored var pageLeftIncognito: (UUID) -> Void = { _ in }

    /// Synchronous so an off/on change in one actor turn cannot revive an older download name.
    @ObservationIgnored var tidyDownloadsChanged: (Bool) -> Void = { _ in }

    @ObservationIgnored var tidyTabsChanged: (Bool) -> Void = { _ in }

    @ObservationIgnored var tidyTabsSpaceRemoved: (UUID) -> Void = { _ in }

    /// The UI window performing a synchronous tree edit; nested edits restore their caller's origin.
    @ObservationIgnored private(set) var pinningWindowID: UUID?

    /// Settings replacement and Turn Off Max must invalidate any outstanding title generation.
    @ObservationIgnored var tidyTabTitlesChanged: (Bool) -> Void = { _ in }

    @ObservationIgnored var liveFolderChanged: (UUID) -> Void = { _ in }

    @ObservationIgnored private var liveFolderVersions: [UUID: UUID] = [:]

    // MARK: Persistence

    private let sidebarFile = JSONStore<SidebarDocument>("sidebar.json", prettyPrinted: false)
    @ObservationIgnored private var sidebarBackup: (document: SidebarDocument, windows: WindowPrefs)?
    private let archiveFile = ArchiveFile()
    private let prefsStore = JSONStore<WindowPrefs>("windows.json", prettyPrinted: false)
    private let settingsStore = JSONStore<AppSettings>("settings.json")
    private let historyFile = JSONStore<[HistoryEntry]>("history.json", prettyPrinted: false)
    private let rankingFile = JSONStore<RankingData>("commandbar.json", prettyPrinted: false)

    /// Every date the store stamps or compares (AppComposition passes the app's clock).
    @ObservationIgnored let clock: Scheduler

    /// When this launch's session began: ⌃Tab lists only tabs shown since (RecentTabOrder, #1576).
    @ObservationIgnored let sessionStart: Date
    @ObservationIgnored private var shownInWindow: [UUID: [UUID: Date]] = [:]  // tab → window → last shown (#1910)
    /// When a copy was made behind the current tab: ⌃Tab counts it from then until it is shown (#2575). Not saved, as Arc
    /// saves a copy as never visited (markDuplicateRead).
    @ObservationIgnored private var duplicatedAt: [UUID: Date] = [:]

    init(clock: Scheduler? = nil, deferSecondaryLoad: Bool = false, secondaryLoadBarrier: (@Sendable () -> Void)? = nil) {
        self.clock = clock ?? LiveScheduler.shared
        sessionStart = self.clock.now
        loadInitialState(deferSecondaryLoad: deferSecondaryLoad, secondaryLoadBarrier: secondaryLoadBarrier)
    }

    /// Whether asOneChange is running, and whether a touch() came while it ran.
    @ObservationIgnored private var holdingChange = false

    @ObservationIgnored private var changeHeld = false

    /// Told, at once, of every change to the sidebar or the settings: sync writes its bundle a few
    /// seconds after the last one instead of at its next 30-second look (#598).
    @ObservationIgnored var onChange: [@MainActor () -> Void] = []

    /// Windows showing Arc's Create a Space page. Such a window shows the new space's empty page,
    /// not the page of the space it was opened on, so it has no selected tab and no panes until the
    /// page is left; what each space has selected is untouched.
    var windowsMakingSpace: Set<UUID> = []

    /// Favorites closed with ⌘W whose pages kept running (#740): ⌃Tab leaves them out until they're picked again,
    /// as in Arc (RecentTabOrder.listsPane, #784). Not saved: a relaunch unloads them anyway.
    var favoritesClosedWithCmdW: Set<UUID> = []
    /// The Today copies made this session of each pinned tab or favorite for a split, oldest first (`paneID(for:in:)`).
    @ObservationIgnored private var splitCopies: [UUID: [UUID]] = [:]

    /// Link groups that lost a row since the last change.
    private var linkGroupsToCheck: Set<UUID> = []

    /// A pinned tab's or a favorite's first ⌘-clicked link's tab, which its second link gathers into a group (#999, after
    /// Dia). Not saved: after a relaunch the next link opens loose again, and a group already made is found by its
    /// `linkGroupSource`.
    private var linkTabsWaitingForASecond: [UUID: UUID] = [:]

    /// What ⌘Z takes back right after New Group with Tab or New Group with N Tabs (TabGroupEdits.MadeGroup), when the group
    /// was made, and the space whose collapsed Pinned it opened. Until a tab closes, a tidy runs or a favorite is removed,
    /// each of which ⌘Z takes back first, as for lastTidy. In memory only.
    @ObservationIgnored private var lastMadeGroup: (made: TabGroupEdits.MadeGroup, at: Date, collapsedPinned: UUID?)?

    // MARK: Archive

    /// Archived tabs closed while no window showed them as its selected tab, such as with the ✕ on a row the pointer
    /// was on: with "Reopen tabs without switching to them" on, ⇧⌘T and ⌘Z bring them back unselected. Recorded only
    /// while that switch is on, and only for tabs still in the archive (`archive`'s didSet drops the rest). Not saved:
    /// after a relaunch every tab comes back selected, as in Arc.
    @ObservationIgnored private(set) var closedWhileUnselected: Set<UUID> = []

    /// The groups a header's ✕ or Delete Folder closed, and the ⌘-click groups that went with a closed tab (archiveTab),
    /// newest first (ReopenClosedGroup.Records), for ⇧⌘T and ⌘Z to build again with their tabs. In memory only, so the
    /// Archive's entries keep the shape they are saved in; after a relaunch ⇧⌘T brings the tabs back one at a time, as
    /// before.
    @ObservationIgnored private var closedGroups = ReopenClosedGroup.Records()

    /// The picks of each ⌘W on tabs picked in the sidebar, newest first (ReopenClosedPicks.Records), for one ⇧⌘T or ⌘Z to
    /// bring all of them back. In memory only, as closedGroups.
    @ObservationIgnored private var closedPicks = ReopenClosedPicks.Records()

    /// The tabs the last restoreArchived brought back from one ⌘W on picks, for the window to pick them again
    /// (takeReopenedPicks).
    @ObservationIgnored private var reopenedPicks: Set<UUID> = []

    // MARK: Closed pinned tabs (⌘W "Close and Keep Pinned")

    /// Pinned tabs (or favorites) closed while open, kept in the sidebar and unloaded.
    /// ⇧⌘T and ⌘Z reopen them, in reverse chronological order with archived tabs and Peek.
    private(set) var closedPinnedTabs: [ReopenClosedTab.ClosedPinnedTab] = []
    /// The tabs closed in incognito windows, in memory only, for ⇧⌘T there (#1369).
    @ObservationIgnored private var closedIncognito = IncognitoClosedTabs()

    @ObservationIgnored private var lastRemovedFavorite: RemovedFavorite?

    /// The empty spaces Delete Space took, newest last, for ⌘Z (undoDeleteSpace). In memory only.
    @ObservationIgnored private var deletedSpaces: [SpaceDeletion.Deleted] = []

    // MARK: Tab groups (Tidy Tabs)

    /// Spaces whose Today tabs the model is sorting: the divider draws its squiggle meanwhile.
    private(set) var tidyingSpaces: Set<UUID> = []

    /// Per space, Today's tabs already considered by Tidy; an unseen loose tab keeps it offered.
    /// Not saved, like Arc's.
    private(set) var tidiedTabs: [UUID: Set<UUID>] = [:]

    /// What ⌘Z puts back: the last tidy, until a tab closes or a group's header is used.
    @ObservationIgnored private var lastTidy: (spaceID: UUID, todayBefore: [UUID], moved: [UUID])?

    /// Run after a profile is named or renamed: the app tells Chromium (ChromiumProfileNames).
    @ObservationIgnored var onProfileNamesChanged: () -> Void = {}

    /// When the archive pass last ran (runAutoArchive): the card for old tabs counts by it, so a tab that turns a day old
    /// brings the card at the next pass, with no clock of its own. Observed: the sidebars look again after each pass.
    private(set) var archivePassAt: Date?

    /// In-flight background load of archive, history, commandbar and quick actions when deferred at launch.
    @ObservationIgnored private var secondaryLoad: SecondaryLoad?
    /// The sidebar's tabs as sidebar.json had them, before auto-archive ran at launch.
    @ObservationIgnored private var tabsAtLaunch: Set<UUID> = []
}

private final class SecondaryLoad: @unchecked Sendable {
    let group = DispatchGroup()
    private let lock = NSLock()
    private var archive: (archive: [ArchivedItem], recentCount: Int) = ([], 0)
    private var history: [HistoryEntry] = []
    private var ranking = RankingData()
    private var quickActions = QuickActions()

    var archiveCleared = false
    var archiveReplaced = false
    var archiveRemovedIDs: Set<UUID> = []
    var archiveClearedRanges: [BrowsingDataClear.Range] = []
    var archiveNeedsSave = false
    var archiveSaveNow = false
    var historyClearedRanges: [BrowsingDataClear.Range] = []
    var historyDeleted: [(url: String, profile: UUID?)] = []
    var historyNeedsSave = false
    var historySaveNow = false
    var rankingNeedsSave = false
    var rankingSaveNow = false
    var waiters: [@MainActor () -> Void] = []

    func setArchive(_ value: (archive: [ArchivedItem], recentCount: Int)) { lock.lock(); archive = value; lock.unlock() }
    func setHistory(_ value: [HistoryEntry]) { lock.lock(); history = value; lock.unlock() }
    func setRanking(_ value: RankingData) { lock.lock(); ranking = value; lock.unlock() }
    func setQuickActions(_ value: QuickActions) { lock.lock(); quickActions = value; lock.unlock() }

    func snapshot() -> ((archive: [ArchivedItem], recentCount: Int), [HistoryEntry], RankingData, QuickActions) {
        lock.lock()
        defer { lock.unlock() }
        return (archive, history, ranking, quickActions)
    }
}

extension SidebarStore {
    var isSecondaryLoaded: Bool { secondaryLoad == nil }

    func whenSecondaryLoaded(_ body: @escaping @MainActor () -> Void) {
        if let pending = secondaryLoad {
            pending.waiters.append(body)
        } else {
            body()
        }
    }

    func waitForSecondaryLoad() {
        guard let pending = secondaryLoad else { return }
        pending.group.wait()
        finishSecondaryLoadIfNeeded()
    }

    private func loadInitialState(deferSecondaryLoad: Bool, secondaryLoadBarrier: (@Sendable () -> Void)?) {
        isLoadingInitialState = true
        defer { isLoadingInitialState = false }
        // Decode archive.json, history.json, commandbar.json and the Quick Actions files concurrently while the main thread
        // decodes sidebar.json, windows.json, settings.json and runs startup repair.
        let pending = SecondaryLoad()
        secondaryLoad = pending
        let loadQueue = DispatchQueue.global(qos: .userInitiated)
        let archiveStore = archiveFile
        let historyStore = historyFile
        let rankingStore = rankingFile
        let quickActionsStore = Self.quickActionsFile
        let quickActionScriptsStore = Self.quickActionScriptsFile

        pending.group.enter()
        loadQueue.async {
            secondaryLoadBarrier?()
            pending.setArchive(archiveStore.load())
            pending.group.leave()
        }
        pending.group.enter()
        loadQueue.async {
            secondaryLoadBarrier?()
            pending.setHistory(historyStore.load(or: { [] }))
            pending.group.leave()
        }
        pending.group.enter()
        loadQueue.async { [sessionStart] in
            secondaryLoadBarrier?()
            var loadedRanking = rankingStore.load(or: { RankingData() })
            CommandBarRanking.pruneExpiredSwitches(in: &loadedRanking, now: sessionStart)
            pending.setRanking(loadedRanking)
            pending.group.leave()
        }
        pending.group.enter()
        loadQueue.async {
            secondaryLoadBarrier?()
            pending.setQuickActions(QuickActions(quickActionsStore.load(or: { [:] }),
                                                 scripts: quickActionScriptsStore.load(or: { [:] })))
            pending.group.leave()
        }

        let (doc, backup) = sidebarFile.loadProtectingBackup(or: SidebarDocument.fresh)
        let loadedPrefs = prefsStore.load(or: { WindowPrefs() })
        sidebarBackup = backup.map { ($0, loadedPrefs) }
        let rawSettings = settingsStore.load(or: { AppSettings() })
        var loaded = rawSettings
        loaded.migrateToolbarDefault(arcShowsToolbar: ArcImporter.showsToolbar)
        settings = loaded
        installInitialSidebar(doc, windows: loadedPrefs)

        if settings != rawSettings { scheduleSettingsSave() }
        if !loadedPrefs.windows.isEmpty && prefs.withoutIncognito != loadedPrefs.withoutIncognito {
            schedulePrefsSave()
        }

        if deferSecondaryLoad {
            pending.group.notify(queue: .main) { [weak self] in
                MainActor.assumeIsolated { self?.finishSecondaryLoadIfNeeded() }
            }
        } else {
            waitForSecondaryLoad()
        }
    }

    /// Local recovery uses the same repair, window selection and pinned-tab resets as a normal
    /// launch. A document from sync would discard this Mac's Blank Windows.
    private func installInitialSidebar(_ doc: SidebarDocument, windows: WindowPrefs) {
        for var s in doc.spaces {
            // An Auto theme saved before #677 gets today's dark half: its colours as Arc keeps them, not darkened.
            if let theme = SpaceThemeVariants.upgradedDarkHalf(s.theme) { s.theme = theme }
            // And one saved with the lifted light half (a pale lavender grey) gets the pad's colours as they are, as Light.
            if let theme = SpaceThemeVariants.upgradedLightHalf(s.theme) { s.theme = theme }
            spaces[s.id] = s
            if s.standaloneWindowID != nil { blankSpaceIDs.insert(s.id) }
        }
        profiles = doc.profiles ?? []
        tabContainers = TabContainerRule.shown(saved: doc.tabContainers)
        tabContainersChanged = doc.tabContainers != nil
        defaultProfileName = doc.defaultProfileName
        profileFavorites = doc.profileFavorites ?? []
        spaceOrder = BlankWindow.spaceOrder(saved: doc.spaceOrder, spaces: doc.spaces)
        for it in doc.items { items[it.id] = it }
        prefs = windows
        // Settings ▸ General ▸ "Reset pinned tabs when Cra opens" (PinnedLaunchReset): back on their pinned pages before
        // any page loads, so the selected one opens there too.
        if settings.resetPinnedTabsOnLaunch { for it in PinnedLaunchReset.reset(doc.items) { items[it.id] = it } }
        // A Blank Window's space without its window goes; repair drops what was in it.
        for sid in BlankWindow.orphans(spaces: Array(spaces.values), windows: prefs.windows) {
            spaces[sid] = nil
            blankSpaceIDs.remove(sid)
        }
        repair()
        if prefs.windows.isEmpty { prefs.windows = [WindowSession()] }
        for i in prefs.windows.indices where prefs.windows[i].focusedSpaceID.flatMap({ spaces[$0] }) == nil {
            prefs.windows[i].focusedSpaceID = spaceOrder.first
        }
        activeWindowID = prefs.windows[0].id
        lastNormalWindowID = prefs.windows.first { !isStandalone(window: $0.id) }?.id ?? activeWindowID
        lastSavedPrefs = prefs.withoutIncognito
        splitSharedFavorites(doc.favoritesContainerID)
        // Lists as the setting has them, also in a file an older Cra or a hand edit wrote.
        settings.sharedFavorites ? shareFavorites() : unshareFavorites()
        tabsAtLaunch = Set(allTabs().map(\.id))
    }

    private func finishSecondaryLoadIfNeeded() {
        guard let pending = secondaryLoad else { return }
        secondaryLoad = nil
        let (diskArchive, diskHistory, diskRanking, diskQuickActions) = pending.snapshot()

        let hadArchiveMutations = !archive.isEmpty || pending.archiveCleared || pending.archiveReplaced
            || !pending.archiveRemovedIDs.isEmpty || !pending.archiveClearedRanges.isEmpty
        if !pending.archiveReplaced {
            var baseArchive = pending.archiveCleared ? [] : diskArchive.archive
            for range in pending.archiveClearedRanges {
                baseArchive = BrowsingDataClear.keptArchive(baseArchive, clearing: range)
            }
            if !pending.archiveRemovedIDs.isEmpty {
                baseArchive.removeAll { pending.archiveRemovedIDs.contains($0.id) }
            }
            if archive.isEmpty {
                archive = baseArchive
            } else {
                let liveIDs = Set(archive.map(\.id))
                baseArchive.removeAll { liveIDs.contains($0.id) }
                var merged = archive + baseArchive
                merged.sort { $0.archivedAt > $1.archivedAt }
                let overflow = ArchiveLimit.overflow(merged.count)
                if overflow > 0 { merged.removeLast(overflow) }
                archive = merged
            }
        }
        if !hadArchiveMutations {
            // As it is on disk: the next closed tab goes to the small file. Anything that changed while it loaded writes
            // archive.json whole (ArchiveGrowth).
            archiveChanged = false
            archiveGrowth = ArchiveGrowth(added: diskArchive.recentCount)
        }
        if pending.archiveSaveNow {
            archiveChanged = false
            archiveFile.saveNow(archive)
            archiveGrowth = ArchiveGrowth(added: 0)
        } else if pending.archiveNeedsSave {
            archiveChanged = false
            scheduleArchiveSave()
        }

        var baseHistory: [String: HistoryEntry] = [:]
        baseHistory.reserveCapacity(diskHistory.count)
        for h in diskHistory { baseHistory[h.url] = h }
        var baseRanking = diskRanking
        for range in pending.historyClearedRanges {
            (baseHistory, baseRanking) = BrowsingDataClear.clearing(range, history: baseHistory, ranking: baseRanking)
        }
        for del in pending.historyDeleted {
            (baseHistory, baseRanking) = SuggestionDeletion.deleting(del.url, profile: del.profile, history: baseHistory, ranking: baseRanking)
        }
        if !history.isEmpty {
            for (url, live) in history {
                if var existing = baseHistory[url] {
                    existing.visitCount += live.visitCount
                    let typed = (existing.typedCount ?? 0) + (live.typedCount ?? 0)
                    if typed > 0 { existing.typedCount = typed }
                    if live.lastVisit > existing.lastVisit { existing.lastVisit = live.lastVisit }
                    if !live.title.isEmpty { existing.title = live.title }
                    if let liveProfiles = live.profiles {
                        var mergedProfiles = existing.profiles ?? []
                        for p in liveProfiles where !mergedProfiles.contains(p) { mergedProfiles.append(p) }
                        existing.profiles = mergedProfiles
                    }
                    baseHistory[url] = existing
                } else {
                    baseHistory[url] = live
                }
            }
        }
        history = baseHistory
        if !history.isEmpty { trimHistory() }
        if pending.historySaveNow {
            historyFile.saveNow(Array(history.values))
        } else if pending.historyNeedsSave {
            scheduleHistorySave()
        }

        for (tabID, dates) in ranking.recentlySwitchedToTabs {
            baseRanking.recentlySwitchedToTabs[tabID, default: []].append(contentsOf: dates)
        }
        CommandBarRanking.pruneExpiredSwitches(in: &baseRanking, now: clock.now)
        for (q, url) in ranking.queriesToSelected {
            baseRanking.queriesToSelected[q] = url
        }
        while baseRanking.queriesToSelected.count > ImportedCommandBarPicks.cap, let k = baseRanking.queriesToSelected.keys.first {
            baseRanking.queriesToSelected[k] = nil
        }
        for (cmd, count) in ranking.commandUsage {
            baseRanking.commandUsage[cmd, default: 0] += count
        }
        ranking = baseRanking
        if pending.rankingSaveNow {
            rankingFile.saveNow(ranking)
        } else if pending.rankingNeedsSave {
            scheduleRankingSave()
        }

        if quickActions.entries.isEmpty {
            quickActions = diskQuickActions
        }

        let waiters = pending.waiters
        pending.waiters = []
        for waiter in waiters { waiter() }
    }

    func withPinningWindow(_ windowID: UUID, _ change: () -> Void) {
        let previous = pinningWindowID
        pinningWindowID = windowID
        defer { pinningWindowID = previous }
        change()
    }

    /// Make sure every space has its containers and no item points at a
    /// parent that is gone.
    func repair() {
        for (id, var space) in spaces {
            if items[space.favoritesContainerID] == nil {
                let c = SidebarItem.container(.favorites(spaceID: id), id: space.favoritesContainerID)
                items[c.id] = c
            }
            if items[space.pinnedContainerID] == nil {
                let c = SidebarItem.container(.pinned(spaceID: id), id: space.pinnedContainerID)
                items[c.id] = c
            }
            if items[space.todayContainerID] == nil {
                let c = SidebarItem.container(.today(spaceID: id), id: space.todayContainerID)
                items[c.id] = c
            }
            // A profile that is gone: the space falls back to Default (Arc does the same).
            if let p = space.profileID, !profiles.contains(where: { $0.id == p }) { space.profileID = nil }
            spaces[id] = space
        }
        // No space a window can list (none, or only Blank Windows' own).
        if spaceOrder.isEmpty {
            let doc = SidebarDocument.fresh()
            for s in doc.spaces { spaces[s.id] = s }
            spaceOrder = doc.spaceOrder
            for it in doc.items { items[it.id] = it }
        }
        // Containers of a space that is gone, with everything in them: an incognito window's,
        // which updateTab used to write to disk. Its tabs never showed in a space again, but
        // the command bar offered them in normal windows. They go before the orphan pass below
        // would move them into a space.
        func drop(_ id: UUID) {
            for c in items[id]?.children ?? [] { drop(c) }
            items[id] = nil
        }
        for (id, it) in items.all {
            guard let sid = it.container?.spaceID, spaces[sid] == nil, sid != ContainerKind.sharedFavoritesSpaceID else { continue }
            drop(id)
        }
        // Drop children references that do not resolve and orphans.
        for (id, var it) in items.all {
            it.children = it.children.filter { items[$0] != nil && items[$0]?.parentID == id }
            items[id] = it
        }
        // A split with no panes, or one, that a sync merge made before the fix: a row with nothing
        // to close, on every Mac (#921). Its pane, if any, takes its place.
        var table = items.all
        for id in ThinSplits.collapse(&table) { items[id] = table[id] }
        // Orphans: put them in the first space's today list rather than losing them. What a list still holds here points
        // back at it (the pass above), so listed anywhere is listed by its parent.
        if let today = spaceOrder.first.flatMap({ spaces[$0] })?.todayContainerID {
            let listed = Set(items.values.lazy.flatMap(\.children))
            let orphans = items.values.filter { $0.container == nil && !listed.contains($0.id) }
            for var it in orphans {
                it.parentID = today
                items[it.id] = it
            }
            items[today]?.children += orphans.map(\.id)
        }
    }

    /// Favorites used to be one set every space shared. Each space gets its own
    /// copy of that set so nothing disappears anywhere; the focused space keeps
    /// the original tabs, other spaces get copies.
    private func splitSharedFavorites(_ sharedID: UUID?) {
        guard let sharedID, let shared = items[sharedID] else { return }
        for sid in spaceOrder {
            guard let space = spaces[sid] else { continue }
            var copies: [UUID: UUID] = [:]
            for child in shared.children {
                if sid == focusedSpaceID {
                    items[child]?.parentID = space.favoritesContainerID
                    items[space.favoritesContainerID]?.children.append(child)
                } else {
                    copySubtree(child, into: space.favoritesContainerID, copies: &copies)
                }
            }
            // A favorite open in this space stays open: it is now this space's copy.
            for i in prefs.windows.indices {
                if let sel = prefs.windows[i].selectedTabPerSpace[sid], let copy = copies[sel] { prefs.windows[i].selectedTabPerSpace[sid] = copy }
            }
            changeFoldersEverywhere { f in for (old, new) in copies where f.expandedFolders.contains(old) { f.expandedFolders.insert(new) } }
        }
        items[sharedID] = nil
        touch()
    }

    private func copySubtree(_ id: UUID, into parent: UUID, copies: inout [UUID: UUID]) {
        guard var it = items[id] else { return }
        let kids = it.children
        it.id = UUID()
        it.parentID = parent
        it.children = []
        copies[id] = it.id
        items[it.id] = it
        items[parent]?.children.append(it.id)
        for k in kids { copySubtree(k, into: it.id, copies: &copies) }
    }

    func savePrefsIfChanged() {
        let clean = prefs.withoutIncognito
        guard clean != lastSavedPrefs else { return }
        lastSavedPrefs = clean
        schedulePrefsSave()
    }

    private func scheduleSidebarSave(delay: TimeInterval = 0.4) {
        sidebarFile.save(delay: delay) { [weak self] in self?.document }
    }

    private func scheduleArchiveSave() {
        if let pending = secondaryLoad { pending.archiveNeedsSave = true; return }
        archiveFile.save(delay: 0.4) { [weak self] in self.map { ($0.archive, $0.archiveGrowth.next()) } }
    }

    /// A closed tab goes first in the archive, and the oldest go past the limit: the one change that doesn't write
    /// archive.json whole.
    private func archiveInFront(_ entry: ArchivedItem) {
        let growth = archiveGrowth.withOneMore()
        archive.insert(entry, at: 0)
        if ArchiveLimit.overflow(archive.count) > 0 { archive.removeLast(ArchiveLimit.overflow(archive.count)) }
        archiveGrowth = growth
    }

    /// windows.json belongs to a sidebar that isn't the one in memory: the question whether to restore it is still open, or
    /// its file couldn't be read. The stand-in's windows would lose its Blank Windows and open tabs.
    private var keepsSavedWindows: Bool { sidebarBackup != nil || sidebarFile.isProtected }

    private func schedulePrefsSave(delay: TimeInterval = 0.4) {
        prefsStore.save(delay: delay) { [weak self] in
            guard let self, !keepsSavedWindows else { return nil }
            let clean = self.prefs.withoutIncognito
            self.lastSavedPrefs = clean
            return clean
        }
    }

    private func scheduleSettingsSave() {
        settingsStore.save(delay: 0.4) { [weak self] in self?.settings }
    }

    /// Every page visited changes history.json, 1.5 MB with its 5,000 pages, and every tab switch commandbar.json: each is
    /// written at most once per window, so a day's browsing isn't a full write per page. Quitting writes both
    /// (`saveAll`), and what the user deletes goes at once (`clearHistory`, `deleteHistoryPage`).
    static let historySaveWindow: TimeInterval = 30
    static let rankingSaveWindow: TimeInterval = 10
    static let sidebarMetadataSaveWindow: TimeInterval = 12

    private func scheduleHistorySave() {
        if let pending = secondaryLoad { pending.historyNeedsSave = true; return }
        historyFile.saveWithin(Self.historySaveWindow) { [weak self] in self.map { Array($0.history.values) } }
    }

    private func scheduleRankingSave() {
        if let pending = secondaryLoad { pending.rankingNeedsSave = true; return }
        rankingFile.saveWithin(Self.rankingSaveWindow) { [weak self] in self?.ranking }
    }

    func save(sidebarWindow: TimeInterval? = nil) {
        if let sidebarWindow {
            sidebarFile.saveWithin(sidebarWindow) { [weak self] in self?.document }
        } else {
            scheduleSidebarSave()
        }
        if archiveChanged {
            archiveChanged = false
            scheduleArchiveSave()
        }
    }

    func saveAll() {
        waitForSecondaryLoad()
        archiveChanged = false
        let cleanPrefs = prefs.withoutIncognito
        lastSavedPrefs = cleanPrefs
        sidebarFile.saveNow(document)
        archiveFile.saveNow(archive)
        archiveGrowth = ArchiveGrowth(added: 0)
        if !keepsSavedWindows { prefsStore.saveNow(cleanPrefs) }
        settingsStore.saveNow(settings)
        historyFile.saveNow(Array(history.values))
        rankingFile.saveNow(ranking)
    }

    /// Writes every save still waiting out its delay now, as the delay would have: a test that reads the files next,
    /// as a relaunch would, waits for nothing.
    func flushSaves() {
        waitForSecondaryLoad()
        for file in [sidebarFile.flush, archiveFile.flush, prefsStore.flush, settingsStore.flush, historyFile.flush, rankingFile.flush] {
            file()
        }
    }

    /// Flushes all pending debounced writes off the main thread (used on app resign).
    func flushSavesAsync() {
        for file in [sidebarFile.flushAsync, archiveFile.flushAsync, prefsStore.flushAsync, settingsStore.flushAsync, historyFile.flushAsync, rankingFile.flushAsync] {
            file()
        }
    }

    /// The icon keys and addresses of everything that may show a site's icon again: tabs, their pinned pages, folders and
    /// groups, the archive and history. nil until history and the archive are read: their icons would look unused.
    func faviconReferences() -> FaviconReferences? {
        guard isSecondaryLoaded else { return nil }
        var refs = FaviconReferences()
        func collect(_ item: SidebarItem) {
            if let tab = item.tab {
                refs.keys += [tab.customIconKey, tab.faviconKey].compactMap { $0 }
                refs.urls.append(tab.url)
                if tab.savedURL != tab.url { refs.urls.append(tab.savedURL) }
            }
            if let key = item.groupIconKey { refs.keys.append(key) }
        }
        for item in items.all.values { collect(item) }
        for archived in archive { collect(archived.item) }
        refs.urls += history.keys
        return refs
    }

    struct FaviconReferences: Sendable {
        var keys: [String] = []
        var urls: [String] = []
    }

    /// Every key `refs`' icons are kept under. Off the main thread: a long history takes a while to go through.
    nonisolated static func faviconKeys(_ refs: FaviconReferences) -> Set<String> {
        var keys = Set<String>()
        func add(_ key: String?) {
            guard let key, !key.isEmpty, keys.insert(key).inserted else { return }
            keys.formUnion(FaviconKey.chain(of: key))
        }
        refs.keys.forEach(add)
        for url in refs.urls {
            add(FaviconKey.sectionKey(for: url))
            add(FaviconKey.key(for: url))
        }
        return keys
    }

    private func touch(sidebarWindow: TimeInterval? = nil) {
        dissolveLinkGroups()
        pruneEmptyGroups()
        // Inside asOneChange each step still tidies the tree; the change is counted, saved and told once, at its end.
        if holdingChange { changeHeld = true; return }
        revision &+= 1
        save(sidebarWindow: sidebarWindow)
        changedHere()
    }

    /// Runs `steps` as one change to the sidebar, as archiveTabs is one for its lot (#614): the revision, the save and the
    /// change notice come once, at the end, when a step changed something. A nested call joins the outer one.
    private func asOneChange(_ steps: () -> Void) {
        guard !holdingChange else { return steps() }
        holdingChange = true
        steps()
        holdingChange = false
        if changeHeld {
            changeHeld = false
            touch()
        }
    }

    private func changedHere() { for f in onChange { f() } }

    // MARK: Windows

    private func windowIndex(_ id: UUID?) -> Int {
        prefs.windows.firstIndex { $0.id == (id ?? activeWindowID) } ?? prefs.windows.firstIndex { $0.id == activeWindowID } ?? 0
    }

    /// A window's state; an unknown id (a window that is gone) reads as the active window.
    func window(_ id: UUID? = nil) -> WindowSession { prefs.windows[windowIndex(id)] }

    /// No-op for a window that is gone.
    func updateWindow(_ id: UUID?, _ change: (inout WindowSession) -> Void) {
        guard let i = prefs.windows.firstIndex(where: { $0.id == (id ?? activeWindowID) }) else { return }
        var w = prefs.windows[i]
        change(&w)
        guard w != prefs.windows[i] else { return }
        // Whatever changes what the window shows (a pick, a close, a space switch), the tab it
        // showed is the newest one a close goes back to (CloseSuccessor; Arc counts space switches too).
        let shown = { (s: WindowSession) in s.focusedSpaceID.flatMap { s.selectedTabPerSpace[$0] } }
        if shown(w) != shown(prefs.windows[i]) {
            if shown(prefs.windows[i]) == nil, let tab = shown(w) { onShowsATabAgain?(w.id, tab) }
            if let left = shown(prefs.windows[i]) { shownTabs[w.id, default: ShownTabs()].left(left) }
        }
        // A pinned tab coming on screen is the one its collapsed section keeps in sight; a
        // favorite or a Today tab leaves the one before (Arc's peekedPinnedSidebarItemID).
        var peeks = pinnedPeeks[w.id] ?? [:]
        for (sid, tab) in w.selectedTabPerSpace where prefs.windows[i].selectedTabPerSpace[sid] != tab {
            peeks[sid] = PinnedPeek.showing(pinnedRow: pinnedRow(of: tab, in: sid), peek: peeks[sid])
            droppedOpen[w.id]?[sid] = nil
        }
        if peeks != (pinnedPeeks[w.id] ?? [:]) { pinnedPeeks[w.id] = peeks }
        prefs.windows[i] = w
    }

    /// The row a tab draws in a space's pinned section (the tab, or the split holding it); nil
    /// when it isn't pinned there.
    private func pinnedRow(of tab: UUID, in sid: UUID) -> UUID? {
        guard let row = splitContaining(tab) ?? items[tab], rootContainer(of: row.id) == .pinned(spaceID: sid) else { return nil }
        return row.id
    }

    /// A new window on `spaceID` with nothing open yet (never on another window's own space).
    func addWindow(spaceID: UUID, frame: String?) -> WindowSession {
        // Its folders open and closed as in the window it was opened from, as in Arc (#1664).
        let w = WindowSession(focusedSpaceID: isStandalone(space: spaceID) ? spaceOrder.first : spaceID, frame: frame,
                              sidebarVisible: prefs.sidebarVisibleInNewWindows, folders: _prefs.folders(in: lastNormalWindowID))
        prefs.windows.append(w)
        return w
    }

    /// The sidebar hidden or shown by choice (⌘S, a drag of its edge): the window's, and what a new window
    /// opens with from now on, as in Arc (#644). The Library bringing a hidden sidebar out is no choice.
    func chooseSidebar(visible: Bool, window id: UUID) {
        updateWindow(id) { $0.sidebarVisible = visible }
        if prefs.sidebarVisibleInNewWindows != visible { prefs.sidebarVisibleInNewWindows = visible }
    }

    /// Arc's "When opening Arc, restore windows from previous session" turned off: launch keeps
    /// one window, the one in use last (a normal one when that was a Blank or incognito window).
    func keepOnlyActiveWindow() {
        let keep = prefs.windows.first { $0.id == activeWindowID && !isStandalone(window: $0.id) }
            ?? prefs.windows.first { !isStandalone(window: $0.id) } ?? prefs.windows.first
        guard let keep else { return }
        for w in prefs.windows where w.id != keep.id { removeWindow(w.id) }
        activeWindowID = keep.id
    }

    /// The last window is never removed: closing it only hides it. An incognito or Blank
    /// Window's tabs go with it (not to the Library): Arc drops a Blank Window's sidebar.
    func removeWindow(_ id: UUID) {
        guard prefs.windows.count > 1, let gone = prefs.windows.first(where: { $0.id == id }) else { return }
        let own = isStandalone(window: id) ? gone.focusedSpaceID : nil
        prefs.windows.removeAll { $0.id == id }
        pinnedPeeks[id] = nil
        for tab in shownInWindow.keys { shownInWindow[tab]?[id] = nil }
        if activeWindowID == id { activeWindowID = prefs.windows.first { !isStandalone(window: $0.id) }?.id ?? prefs.windows[0].id }
        if let sid = own, let space = spaces[sid] {
            invalidateTidySpace(sid)
            var ids = Set<UUID>()
            collectSubtree(of: space, into: &ids)
            for i in ids { items[i] = nil; draggedOutFavorites[i] = nil }
            spaces[sid] = nil
            incognitoSpaceIDs.remove(sid)
            closedIncognito.forget(sid)
            blankSpaceIDs.remove(sid)
            touch()
        }
    }

    /// Arc's Blank Window (⌃⌘N, #220): a normal (not incognito) window with a sidebar of its
    /// own, "This Window", that none of the spaces' tabs show in. Saved and restored with it.
    /// `profileID` is the profile of the space it was opened from, as in Arc (#954); nil or a
    /// profile that is gone: Default.
    func addBlankWindow(frame: String?, profileID: UUID? = nil) -> WindowSession {
        var w = WindowSession(frame: frame, sidebarVisible: prefs.sidebarVisibleInNewWindows)
        let (space, containers) = BlankWindow.space(window: w.id, at: clock.now, profileID: profile(profileID)?.id)
        for c in containers { items[c.id] = c }
        spaces[space.id] = space
        blankSpaceIDs.insert(space.id)
        w.focusedSpaceID = space.id
        prefs.windows.append(w)
        touch()
        return w
    }

    /// A torn-off tab (#219) moves into a Blank Window's tabs and opens there; the window it left
    /// loses it, as in Arc (no other tab opens in its place). A new Blank Window takes the tab's
    /// profile, so its page stays signed in and isn't loaded again elsewhere (#288; Arc keeps the
    /// window on the space's profile).
    func moveToBlankWindow(_ id: UUID, window: UUID) {
        let sid = focusedSpaceID(window: window)
        guard isBlank(space: sid), let space = spaces[sid], items[id]?.isTab == true else { return }
        if children(of: space.todayContainerID).isEmpty {
            let profile = profileID(item: id), from = tornOffSource(of: id)
            spaces[sid]?.profileID = profile
            spaces[sid]?.tornOffFromSpaceID = from
        }
        moveItem(id, to: space.todayContainerID, index: 0)
        guard items[id]?.parentID == space.todayContainerID else { return }
        tookTab(id, into: window, open: true)
    }

    /// A torn-off pinned tab (#219) stays where it is, in its folder too, and the Blank Window opens the same
    /// address as a tab of its own (TabTearOff.copiesTab, Arc 1.174.2). The window takes the tab's profile (#288).
    func copyToBlankWindow(_ id: UUID, window: UUID) {
        let sid = focusedSpaceID(window: window)
        guard isBlank(space: sid), let space = spaces[sid], let tab = items[id]?.tab else { return }
        if children(of: space.todayContainerID).isEmpty {
            let profile = profileID(item: id), from = tornOffSource(of: id)
            spaces[sid]?.profileID = profile
            spaces[sid]?.tornOffFromSpaceID = from
        }
        let made = createTab(url: tab.url, title: tab.savedTitle, in: sid, parent: space.todayContainerID, index: 0, window: window)
        if isFavorite(id) { draggedOutFavorites[made.id] = id }
    }

    /// The space whose Favorites a window made by dragging `id` out can show (#2589): the tab's, or for a tab of a window
    /// that was dragged out itself, that window's.
    private func tornOffSource(of id: UUID) -> UUID? {
        guard let from = spaceID(ofItem: id) else { return nil }
        return isBlank(space: from) ? spaces[from]?.tornOffFromSpaceID : from
    }

    /// The Favorites list a space's sidebar shows: its own, or for a dragged-out window the one it looks up (#2589).
    func shownFavoritesID(of space: Space) -> UUID { draggedOutFavoritesID(of: space) ?? space.favoritesContainerID }

    private func draggedOutFavoritesID(of space: Space) -> UUID? {
        guard space.tornOffFromSpaceID != nil else { return nil }
        return BlankWindow.shownFavorites(of: space, enabled: settings.favoritesInDraggedOutWindows, shared: settings.sharedFavorites,
                                          source: space.tornOffFromSpaceID.flatMap { spaces[$0] }, lists: profileFavorites)
    }

    /// The tab a dragged-out window has for a Favorite it shows, nil before the first click on it (#2589).
    private func draggedOutTab(for favorite: UUID, in space: Space) -> UUID? {
        guard let page = items[favorite]?.tab?.savedURL else { return nil }
        return BlankWindow.openTab(for: favorite, page: page, tabs: tabs(under: space.todayContainerID).map { ($0.id, $0.tab?.url ?? "") },
                                   openedFrom: draggedOutFavorites)
    }

    /// Whether the window's open tab is the one it opened from this Favorite: its tile is lit then.
    func showsDraggedOutFavorite(_ id: UUID, window: UUID) -> Bool {
        let sid = focusedSpaceID(window: window)
        guard let space = spaces[sid], let open = selectedTabID(in: sid, window: window) else { return false }
        return draggedOutTab(for: id, in: space) == open
    }

    /// A Favorite picked in a dragged-out window (#2589) opens its page as a tab of that window, or goes back to the tab it
    /// opened there. false in every other window, which opens the Favorite itself.
    @discardableResult
    func openDraggedOutFavorite(_ id: UUID, window: UUID) -> Bool {
        let sid = focusedSpaceID(window: window)
        guard isBlank(space: sid), let space = spaces[sid], let shown = draggedOutFavoritesID(of: space),
              rootContainerItem(of: id)?.id == shown, let tab = items[id]?.tab else { return false }
        if let open = draggedOutTab(for: id, in: space) {
            selectTab(open, window: window)
            return true
        }
        let made = createTab(url: tab.savedURL.isEmpty ? tab.url : tab.savedURL, title: tab.homeTitle ?? tab.savedTitle, in: sid,
                             parent: space.todayContainerID, window: window, container: tab.containerID)
        draggedOutFavorites[made.id] = id
        return true
    }

    /// A tab that came into a window's list from another window (a tear-off, or a drop on its
    /// sidebar): windows that had it open in another space let it go, and it opens here if it
    /// was open there (Arc showed a dropped tab in the window it was dropped on) or `open` says
    /// so. Windows on the same space keep it open (#4).
    func tookTab(_ id: UUID, into window: UUID, open: Bool = false) {
        guard let sid = spaceID(ofItem: id), sid == focusedSpaceID(window: window) else { return }
        var wasOpen = open
        for w in prefs.windows where w.id != window {
            for (s, tab) in w.selectedTabPerSpace where tab == id && s != sid {
                wasOpen = wasOpen || w.focusedSpaceID == s
                updateWindow(w.id) { $0.selectedTabPerSpace[s] = nil }
            }
        }
        if wasOpen { selectTab(id, window: window) }
    }

    /// A Blank Window's "Move to…" (Arc 1.172): its tabs go to the top of the space's Today in
    /// their order and the window lets them go. Returns the tab it had open, which AppDelegate
    /// opens in the main window before it closes the Blank Window.
    @discardableResult
    func moveBlankWindowTabs(_ window: UUID, toSpace sid: UUID) -> UUID? {
        let own = focusedSpaceID(window: window)
        guard isBlank(space: own), let blank = spaces[own], let target = spaces[sid], !isStandalone(space: sid) else { return nil }
        let open = selectedTabID(in: own, window: window)
        moveItems(children(of: blank.todayContainerID).map(\.id), to: target.todayContainerID, index: 0)
        updateWindow(window) { $0.selectedTabPerSpace[own] = nil }
        touch()
        return open
    }

    func isBlank(space id: UUID?) -> Bool { id.map(blankSpaceIDs.contains) ?? false }

    /// A space only its own window shows: an incognito or Blank Window's.
    func isStandalone(space id: UUID?) -> Bool { isIncognito(space: id) || isBlank(space: id) }

    func isBlank(window id: UUID?) -> Bool {
        guard let w = prefs.windows.first(where: { $0.id == (id ?? activeWindowID) }), let sid = w.focusedSpaceID else { return false }
        return spaces[sid]?.standaloneWindowID == w.id
    }

    /// A window showing only a space of its own (incognito or Blank): no space list, no paging.
    func isStandalone(window id: UUID?) -> Bool { window(id).isIncognito || isBlank(window: id) }

    /// Arc's New Incognito Window: a window with a space of its own whose tabs load
    /// in an off-the-record profile and are never written anywhere. That is `profileID`'s, the profile
    /// of the space it was opened from, as each Chrome profile has its own incognito (GitHub #620): its
    /// extensions and their "Allow in Incognito". nil or a profile that is gone: Default's.
    func addIncognitoWindow(frame: String?, profileID: UUID? = nil) -> WindowSession {
        let id = UUID()
        let favorites = SidebarItem.container(.favorites(spaceID: id))
        let pinned = SidebarItem.container(.pinned(spaceID: id))
        let today = SidebarItem.container(.today(spaceID: id))
        for c in [favorites, pinned, today] { items[c.id] = c }
        spaces[id] = Space(id: id, title: "Incognito", emoji: "🕶️", theme: .incognito, favoritesContainerID: favorites.id,
                           pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: clock.now)
        spaces[id]?.profileID = profile(profileID)?.id
        incognitoSpaceIDs.insert(id)
        let w = WindowSession(focusedSpaceID: id, frame: frame, sidebarVisible: prefs.sidebarVisibleInNewWindows, isIncognito: true)
        prefs.windows.append(w)
        return w
    }

    func isIncognito(space id: UUID?) -> Bool { id.map(incognitoSpaceIDs.contains) ?? false }

    func isIncognito(item id: UUID) -> Bool { isIncognito(space: spaceID(ofItem: id)) }

    /// The spaces a window pages between: an incognito or Blank Window has only its own.
    func pagedSpaces(window id: UUID?) -> [Space] {
        let w = window(id)
        if isStandalone(window: w.id), let s = w.focusedSpaceID.flatMap({ spaces[$0] }) { return [s] }
        return orderedSpaces
    }

    /// The tabs a window may show and the command bar may offer there: an incognito or Blank
    /// Window's own tabs, or every tab of the spaces.
    func profileTabs(window id: UUID?) -> [SidebarItem] {
        let sid = focusedSpaceID(window: id)
        if isStandalone(space: sid), let s = spaces[sid] {
            return tabs(under: s.favoritesContainerID) + tabs(under: s.pinnedContainerID) + tabs(under: s.todayContainerID)
        }
        // Not the favorites of a profile no space uses (#154): nothing shows them. Walked space by space, each
        // container once (spaces can share one favorites list), not a parent walk per tab: at 5,000 tabs that
        // was most of ⌘T's first keystroke (#617). The same tabs; allTabs() had no order either.
        var walked = Set<UUID>()
        var out: [SidebarItem] = []
        func walk(_ id: UUID, depth: Int) {
            guard depth < 64 else { return }
            for c in children(of: id) {
                if c.isTab { out.append(c) } else { walk(c.id, depth: depth + 1) }
            }
        }
        for (sid, s) in spaces where !isStandalone(space: sid) && !isLocked(space: sid) {
            for c in [s.favoritesContainerID, s.pinnedContainerID, s.todayContainerID] where walked.insert(c).inserted {
                walk(c, depth: 0)
            }
        }
        return out
    }

    private func collectSubtree(of space: Space, into ids: inout Set<UUID>) {
        func walk(_ id: UUID) {
            ids.insert(id)
            for c in items[id]?.children ?? [] { walk(c) }
        }
        for c in [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID] { walk(c) }
    }

    // MARK: Lookup

    var orderedSpaces: [Space] { spaceOrder.compactMap { spaces[$0] } }

    /// Arc's single-space mode: one space and the header turned off. Incognito and Blank Windows keep theirs.
    /// Arc's "Allow websites to get your theme data": the `:root` rule a tab's pages get, from its
    /// space's theme in the scheme pages see (View ▸ Appearance, else the Mac's); nil when off or
    /// incognito.
    /// Arc's "Block Cookie Banners": the stylesheet a tab's pages get, nil while it's off.
    func cookieBannerCSS(item id: UUID) -> String? { cookieBannerCSS }
    var cookieBannerCSS: String? { settings.blockCookieBanners ? CookieBanners.css : nil }

    func themeDataCSS(item id: UUID, systemDark: Bool) -> String? { themeDataCSS(space: spaceID(ofItem: id), systemDark: systemDark) }

    /// The space's palette for its pages (Arc's "Allow websites to get your theme data"), nil when they get none.
    func themeDataCSS(space id: UUID?, systemDark: Bool) -> String? {
        guard settings.shareThemeWithWebsites, !isIncognito(space: id), let theme = id.flatMap({ spaces[$0]?.theme }) else { return nil }
        let dark = settings.websiteAppearance == .dark || (settings.websiteAppearance == .automatic && systemDark)
        return ":root { " + ArcThemeData.declarations(palette: ArcThemeData.palette(theme: theme, dark: dark), gradient: theme.colors) + " }"
    }

    /// The space's header at the top of its list is hidden (SpaceHeaderVisibility): Settings ▸ Tabs ▸ Space header
    /// off, or Arc's single-space mode.
    func hidesSpaceHeader(_ id: UUID) -> Bool {
        SpaceHeaderVisibility(settings, spaceCount: spaceOrder.count).hidesHeader(standalone: isStandalone(space: id))
    }

    /// The space icons at the bottom of the sidebar are hidden: only Arc's single-space mode drops them.
    func hidesSpaceIcons(_ id: UUID) -> Bool {
        SpaceHeaderVisibility(settings, spaceCount: spaceOrder.count).hidesSpaceIcons(standalone: isStandalone(space: id))
    }

    /// "Show Space Header" on the tab list's menu, with the header hidden.
    func showSpaceHeader() {
        switch SpaceHeaderVisibility(settings, spaceCount: spaceOrder.count).showAction {
        case .showSpaceHeader: settings.showSpaceHeader = true
        case .showOnSingleSpace: settings.showSpaceHeaderOnSingleSpace = true
        }
    }

    func focusedSpaceID(window id: UUID?) -> UUID {
        window(id).focusedSpaceID.flatMap { spaces[$0] != nil ? $0 : nil } ?? spaceOrder.first!
    }

    func focusedSpace(window id: UUID?) -> Space { spaces[focusedSpaceID(window: id)] ?? orderedSpaces.first! }

    var focusedSpaceID: UUID { focusedSpaceID(window: nil) }

    var focusedSpace: Space { focusedSpace(window: nil) }

    func item(_ id: UUID) -> SidebarItem? { items[id] }

    func space(_ id: UUID) -> Space? { spaces[id] }

    func children(of id: UUID) -> [SidebarItem] {
        (items[id]?.children ?? []).compactMap { items[$0] }
    }

    /// Depth-first list of every tab under a container or folder.
    func tabs(under id: UUID) -> [SidebarItem] {
        var out: [SidebarItem] = []
        func walk(_ id: UUID) {
            for c in children(of: id) {
                if c.isTab { out.append(c) } else if c.isFolder || c.isSplit { walk(c.id) }
            }
        }
        walk(id)
        return out
    }

    /// Count of every tab under a container or folder without allocating intermediate arrays.
    func tabCount(under id: UUID) -> Int {
        guard let childIDs = items[id]?.children else { return 0 }
        var total = 0
        for childID in childIDs {
            guard let c = items[childID] else { continue }
            if c.isTab { total += 1 } else if c.isFolder || c.isSplit { total += tabCount(under: childID) }
        }
        return total
    }

    /// Whether a container or folder holds at least one tab, stopping at the first match.
    func hasTabs(under id: UUID) -> Bool {
        guard let childIDs = items[id]?.children else { return false }
        for childID in childIDs {
            guard let c = items[childID] else { continue }
            if c.isTab { return true }
            if (c.isFolder || c.isSplit), hasTabs(under: childID) { return true }
        }
        return false
    }

    func allTabs() -> [SidebarItem] { items.values.filter { $0.isTab } }

    /// Both MCP discovery and direct ID access use the same private-tab boundary. A locked space's tabs are outside it (#929).
    func mcpTab(_ id: UUID) -> SidebarItem? {
        guard let item = items[id], item.isTab, !isIncognito(item: id),
              spaceID(ofItem: id) != nil, !isLocked(item: id) else { return nil }
        return item
    }

    /// Tab rows of a space's pinned and today lists in sidebar order, open
    /// folders included (what a ⇧-click range spans, and the order picked tabs move in).
    /// With "Show loaded tabs in closed folders" on, the tabs a closed folder keeps in
    /// sight are rows too, the same FolderPeek.shown as the sidebar (#1031); off, a closed
    /// folder adds none, as before.
    func listedTabIDs(in spaceID: UUID, window: UUID? = nil) -> [UUID] {
        pickableRows(in: spaceID, window: window).filter { !$0.folder }.map(\.id)
    }

    /// The rows a ⌘/⇧-click picks (SidebarRowPicks, #1972), in sidebar order: `listedTabIDs`' tab rows and the folder rows
    /// of Pinned and Today, open or closed. A live folder isn't one: its tabs are the service's.
    func pickableRows(in spaceID: UUID, window: UUID? = nil) -> [SidebarRowPicks.Row] {
        guard let space = spaces[spaceID], !isLocked(space: spaceID) else { return [] }
        var out: [SidebarRowPicks.Row] = []
        let showsLoaded = settings.showLoadedTabsInClosedFolders
        func walk(_ id: UUID, pinned: Bool) {
            for c in children(of: id) {
                if c.isTab {
                    out.append(.init(id: c.id, pinned: pinned))
                    continue
                }
                guard c.isFolder else { continue }
                if !c.isLiveFolder { out.append(.init(id: c.id, pinned: pinned, folder: true)) }
                if isExpanded(c.id, window: window) {
                    walk(c.id, pinned: pinned)
                } else if showsLoaded {
                    out += FolderPeek.shown(peeked: peekedTabs(in: c.id, window: window).map(\.id), showsLoaded: true, isLoaded: hasPage) {
                        tabs(under: c.id).map(\.id)
                    }.map { .init(id: $0, pinned: pinned) }
                }
            }
        }
        walk(space.pinnedContainerID, pinned: true)
        walk(space.todayContainerID, pinned: false)
        return out
    }

    /// The top-level pinned rows a space's list draws. Collapsed, only the pinned row of the open
    /// tab stays, and the one last open after a favorite or a Today tab is picked (PinnedPeek).
    func listedPinnedItems(in space: Space, window: UUID? = nil) -> [SidebarItem] {
        guard isPinnedCollapsed(space.id) else { return children(of: space.pinnedContainerID) }
        let wid = self.window(window).id
        let openID = selectedTabID(in: space.id, window: wid).flatMap { pinnedRow(of: $0, in: space.id) }
        func path(_ id: UUID) -> [UUID] { folderChain(of: id) + [id] }
        let open = openID.flatMap { droppedOpen[wid]?[space.id] == $0 ? nil : path($0) }
        // A peek can have moved out of Pinned or become a pane since it was last shown.
        let peek = pinnedPeeks[wid]?[space.id].flatMap { pinnedRow(of: $0, in: space.id) == $0 ? path($0) : nil }
        return PinnedPeek.listed(open: open, peek: peek, root: space.pinnedContainerID) { items[$0]?.children ?? [] }
            .compactMap { items[$0] }
    }

    /// Every tab of a space, favorites + pinned + today, in sidebar order, each pane of a split
    /// on its own (⌘1…⌘9 count a split once: `numberedTabs`).
    func visibleTabs(in spaceID: UUID) -> [SidebarItem] {
        guard let space = spaces[spaceID], !isLocked(space: spaceID) else { return [] }
        return tabs(under: space.favoritesContainerID) + tabs(under: space.pinnedContainerID) + tabs(under: space.todayContainerID)
    }

    /// Keyboard navigation follows the rows this window draws. Cycling visits each pane of a
    /// visible split; a numbered shortcut counts its row once and opens the focused pane.
    func shortcutTabs(in spaceID: UUID, window: UUID? = nil, onePerSplit: Bool = false, upTo limit: Int = .max) -> [UUID] {
        guard let space = spaces[spaceID], limit > 0, !isLocked(space: spaceID) else { return [] }
        var tabs: [UUID] = []
        func walk(_ ids: [UUID]) {
            for id in ids {
                guard tabs.count < limit else { return }
                guard let row = items[id] else { continue }
                if row.isTab { tabs.append(id) }
                else if row.isSplit {
                    if onePerSplit {
                        if let pane = focusedPane(of: row) { tabs.append(pane) }
                    } else { walk(row.children) }
                } else if row.isFolder {
                    if isExpanded(id, window: window) { walk(row.children) }
                    // A closed folder's rows as the sidebar draws them: its peek, and with "Show loaded tabs in closed
                    // folders" on its loaded tabs too (#1031), so ⌘1…⌘9 and Next Tab reach every row in sight.
                    else {
                        walk(FolderPeek.shown(peeked: peekedTabs(in: id, window: window).map(\.id), showsLoaded: settings.showLoadedTabsInClosedFolders,
                                              isLoaded: hasPage) { self.tabs(under: id).map(\.id) })
                    }
                }
            }
        }
        walk(items[space.favoritesContainerID]?.children ?? [])
        if tabs.count < limit {
            if isPinnedCollapsed(spaceID) { walk(listedPinnedItems(in: space, window: window).map(\.id)) }
            else { walk(items[space.pinnedContainerID]?.children ?? []) }
        }
        walk(items[space.todayContainerID]?.children ?? [])
        return tabs
    }

    /// Menu validation needs only the current tab and one place to go, even if the current
    /// tab itself is hidden. Stop walking as soon as the menu has enough information.
    func visibleTabCount(in spaceID: UUID, upTo limit: Int, window: UUID? = nil, including current: UUID? = nil) -> Int {
        let targets = shortcutTabs(in: spaceID, window: window, upTo: limit)
        guard targets.count < limit, let current, !targets.contains(current) else { return targets.count }
        return targets.count + 1
    }

    func numberedTabs(in spaceID: UUID, window: UUID? = nil) -> [UUID] {
        shortcutTabs(in: spaceID, window: window, onePerSplit: true)
    }

    /// The pane a split opens on: the one focused last, else its first.
    func focusedPane(of split: SidebarItem) -> UUID? {
        split.split?.focusTabID.flatMap { split.children.contains($0) ? $0 : nil } ?? split.children.first
    }

    /// Which container an item ultimately lives in.
    func rootContainer(of id: UUID) -> ContainerKind? { rootContainerItem(of: id)?.container }

    private func rootContainerItem(of id: UUID) -> SidebarItem? {
        var cur = items[id]
        var hops = 0
        while let c = cur, hops < 64 {
            if c.container != nil { return c }
            guard let p = c.parentID else { return nil }
            cur = items[p]
            hops += 1
        }
        return nil
    }

    /// The space an item is in. Shared favorites (#154) are in every space of their profile:
    /// then it's the window's space when that is one of them, else the first.
    func spaceID(ofItem id: UUID, window: UUID? = nil) -> UUID? {
        guard let root = rootContainerItem(of: id), let kind = root.container else { return nil }
        guard case .favorites(let owner) = kind, owner == ContainerKind.sharedFavoritesSpaceID else { return kind.spaceID }
        if let focused = untrackedWindow(window).focusedSpaceID, spaces[focused]?.favoritesContainerID == root.id { return focused }
        return spaceOrder.first { spaces[$0]?.favoritesContainerID == root.id }
    }

    /// Whether a space lists the item: its own, or favorites it shares.
    func isInSpace(_ id: UUID, _ sid: UUID) -> Bool {
        guard let root = rootContainerItem(of: id)?.id, let s = spaces[sid] else { return false }
        return [s.favoritesContainerID, s.pinnedContainerID, s.todayContainerID].contains(root)
    }

    /// The spaces that show an item: one, every space on its profile for a shared favorite, or
    /// none for one on a profile no space uses.
    func spaceIDs(ofItem id: UUID) -> [UUID] {
        guard let root = rootContainerItem(of: id), let kind = root.container else { return [] }
        guard case .favorites(let owner) = kind, owner == ContainerKind.sharedFavoritesSpaceID else { return [kind.spaceID] }
        return spaceOrder.filter { spaces[$0]?.favoritesContainerID == root.id }
    }

    func isPinned(_ id: UUID) -> Bool {
        switch rootContainer(of: id) {
        case .pinned, .favorites: return true
        default: return false
        }
    }

    func isFavorite(_ id: UUID) -> Bool {
        if case .favorites? = rootContainer(of: id) { return true }
        return false
    }

    func pinnedTodayURL(_ id: UUID, modified: Bool = false) -> String? {
        PinnedTabOpening.todayURL(for: id, enabled: settings.openPinnedTabsInToday, modified: modified) { self.items[$0] }
    }

    @discardableResult
    func openPinnedTabInToday(_ id: UUID, modified: Bool = false, window: UUID?) -> Bool {
        guard let url = pinnedTodayURL(id, modified: modified), let item = items[id], let tab = item.tab,
              let sid = spaceID(ofItem: id, window: window), let space = spaces[sid] else { return false }

        // Creation bypasses URL reuse and pinned-folder link placement, preserving the pin's sign-in context.
        createTab(url: url, title: item.title ?? tab.homeTitle ?? tab.savedTitle, in: sid,
                  parent: space.todayContainerID, window: window, container: tab.containerID)
        return true
    }

    func openPinnedFolderInToday(_ id: UUID, window: UUID?) {
        let tabs = PinnedTabOpening.folderTabs(id) { self.items[$0] }
        guard !tabs.isEmpty, let sid = spaceID(ofItem: id, window: window), let space = spaces[sid] else { return }
        let start = settings.newTabsAtTop ? 0 : (items[space.todayContainerID]?.children.count ?? 0)

        // Explicit slots preserve the folder's order even when new tabs normally go at the top.
        asOneChange {
            for (offset, item) in tabs.enumerated() {
                guard let tab = item.tab else { continue }
                createTab(url: tab.savedURL, title: item.title ?? tab.homeTitle ?? tab.savedTitle, in: sid,
                          select: offset == 0, parent: space.todayContainerID, index: start + offset,
                          window: window, container: tab.containerID)
            }
        }
    }

    /// The tab open in the space, nil while the space is locked (#929): the tab stays its open one and is back when it opens.
    func selectedTabID(in spaceID: UUID, window: UUID? = nil) -> UUID? {
        guard !isLocked(space: spaceID), let id = self.window(window).selectedTabPerSpace[spaceID], items[id]?.isTab == true else { return nil }
        return id
    }

    func selectedTabID(window: UUID?) -> UUID? {
        isMakingSpace(window: window) ? nil : selectedTabID(in: focusedSpaceID(window: window), window: window)
    }

    func isMakingSpace(window: UUID?) -> Bool {
        !windowsMakingSpace.isEmpty && windowsMakingSpace.contains(window ?? activeWindowID)
    }

    func selectedTab(window: UUID?) -> SidebarItem? { selectedTabID(window: window).flatMap { items[$0] } }

    var selectedTabID: UUID? { selectedTabID(window: nil) }

    var selectedTab: SidebarItem? { selectedTab(window: nil) }

    // MARK: Tabs

    private func newTabContainer(in space: Space, referrer: UUID?, container: UUID? = nil, fresh: Bool) -> UUID? {
        let inherited = TabContainerRule.inherited(from: container ?? referrer.flatMap { items[$0]?.tab?.containerID }, in: tabContainers)
        let spaceDefault = SpaceContainerRule.defaultContainer(space.defaultContainerID, spaceProfile: space.profileID,
                                                              incognito: isIncognito(space: space.id), in: tabContainers,
                                                              enabled: settings.tabContainersEnabled)
        let chosen = SpaceContainerRule.newTab(inherited: inherited, fresh: fresh, spaceDefault: spaceDefault)
        return SpaceContainerRule.kept(chosen, spaceProfile: space.profileID,
                                       containerProfile: self.container(chosen)?.profileID)
    }

    /// Only new-tab entry points ask this; duplication, navigation, Peek and split creation stay unchanged.
    func reusableTab(for url: String, in spaceID: UUID, referrer: UUID? = nil, fresh: Bool = false,
                     window: UUID? = nil) -> UUID? {
        guard settings.reuseExistingTabs, !isStandalone(window: window), !isStandalone(space: spaceID),
              let space = spaces[spaceID] else { return nil }
        let container = newTabContainer(in: space, referrer: referrer, fresh: fresh).flatMap { self.container($0) }
        let profile = container.map { containerPath($0) } ?? profilePath(space: spaceID)
        let candidates = visibleTabs(in: spaceID).compactMap { item -> TabReuse.Candidate? in
            guard let tab = item.tab else { return nil }
            return TabReuse.Candidate(id: item.id, url: tab.url, profile: profilePath(item: item.id))
        }
        return TabReuse.match(url, profile: profile, candidates: candidates)
    }

    @discardableResult
    func createTab(url: String, title: String = "", customTitle: String? = nil, in spaceID: UUID? = nil,
                   pinned: Bool = false, select: Bool = true, parent: UUID? = nil, index: Int? = nil,
                   window: UUID? = nil, referrer: UUID? = nil, container: UUID? = nil,
                   fresh: Bool = false) -> SidebarItem {
        var sid = spaceID ?? focusedSpaceID(window: window), window = window, parent = parent, index = index
        // Chrome's Settings, Extensions, History and password pages never load in incognito: as in
        // Chrome they open in the normal window in use last, which comes to the front (#412).
        let leavesIncognito = isIncognito(space: sid) && !IncognitoPages.allows(url)
        if leavesIncognito {
            window = lastNormalWindowID
            sid = focusedSpaceID(window: lastNormalWindowID)
            parent = nil
            index = nil
        }
        let space = spaces[sid] ?? focusedSpace(window: window)
        let requestedParent = parent ?? (pinned ? space.pinnedContainerID : space.todayContainerID)
        let parentID = liveFolder(containing: requestedParent) == nil ? requestedParent : space.todayContainerID
        var tab = SidebarItem.tab(url, title: title, parent: parentID)
        tab.title = customTitle
        tab.data = .tab({
            var t = TabData(url: url, title: title)
            t.activeTabBeforeCreationID = selectedTabID(in: sid, window: window)
            t.referrerID = referrer
            // A link, pop-up or Peek's page stays in its opener's container, sign-ins and all (#1535).
            // `container`: a page that comes with its live browser (a Peek's) stays in the container it loaded in.
            // A space on another profile than the container's (#2012) has none: there the tab takes the space's profile.
            // `fresh`: a tab from nothing (⌘T, the command bar, a link from another app) opens in the space's default
            // container, if it picked one (Discussion #1749).
            if !leavesIncognito {
                t.containerID = newTabContainer(in: space, referrer: referrer, container: container, fresh: fresh)
                // A starter in use has a folder now, as Move to Container keeps it: a tab opened straight into one
                // (an `ext+container:` link, #1716, or Clear Data…) lists its folder with the others.
                if t.containerID != nil { tabContainersChanged = true }
            }
            // A background tab joins ⌃Tab's recent tabs when opened, as in Arc.
            if !select { t.timeLastActiveAt = clock.now }
            return t
        }())
        tab.isUnread = !select
        items[tab.id] = tab
        var p = items[parentID]!
        let at = index ?? (settings.newTabsAtTop && !pinned ? 0 : p.children.count)
        p.children.insert(tab.id, at: min(max(0, at), p.children.count))
        items[parentID] = p
        if select { selectTab(tab.id, window: window) } else {
            if let window { shownInWindow[tab.id, default: [:]][window] = clock.now }
            touch()
        }
        if leavesIncognito, let window {
            activeWindowID = window
            pageLeftIncognito(window)
        }
        return tab
    }

    /// Where a tab a link in `source` opens goes when it goes below `source` (`LinkTabPlacement`, #532). A pinned tab's or a
    /// favorite's later links line up in the Today of `space`, the space `source` was in when the link opened (a favorite
    /// every space shares is in the window's), else of the space it is in now.
    func linkTabSlot(below source: UUID, afterEarlierLinks: Bool, space: UUID? = nil) -> LinkTabPlacement.Slot? {
        let today = (space ?? spaceID(ofItem: source)).flatMap { spaces[$0]?.todayContainerID }
        return LinkTabPlacement.belowSource(source, afterEarlierLinks: afterEarlierLinks, today: today,
                                            newTabsAtTop: settings.newTabsAtTop) { self.items[$0] }
    }

    /// Where a tab a link in `source` opens goes when `source` is in a Tidy Tabs group: where new tabs go, inside
    /// the group (`LinkTabPlacement.inTabGroup`); nil outside one. With "Open folders on cards" on, where new tabs go
    /// (its top or its end, as "New tabs at the top" says) in any group in Today that `source` is in, at any depth, as in
    /// Dia (`LinkTabPlacement.inGroup`).
    func linkTabGroupSlot(for source: UUID) -> LinkTabPlacement.Slot? {
        LinkTabPlacement.inGroup(of: source, atTop: settings.newTabsAtTop, cards: settings.folderCards) { self.items[$0] }
    }

    /// Settings ▸ Links ▸ "Keep links in pinned folders": below `source` in the pinned folder it is in, after the tabs it
    /// opened before, for a tab a link in it opened (`LinkTabPlacement.inPinnedFolder`); nil when the switch is off or
    /// `source` is in none.
    func pinnedFolderLinkSlot(for source: UUID) -> LinkTabPlacement.Slot? {
        guard settings.linksStayInPinnedFolders else { return nil }
        return LinkTabPlacement.inPinnedFolder(of: source) { self.items[$0] }
    }

    /// Settings ▸ Links ▸ "⌥⇧-click opens tab in group" (`GroupLinkClick`): where new tabs go in `source`'s group (its top
    /// or its end, as "New tabs at the top" says) for a link to `url`
    /// ⌥⇧-clicked in it, the click's keys `clickModifiers` `clickAge` seconds ago; nil when the switch is off, the click
    /// wasn't one it takes or `source` is in no group, and the click stays a Shift-click.
    func groupLinkClickSlot(_ url: String, from source: UUID, clickModifiers: UInt, clickAge: TimeInterval) -> LinkTabPlacement.Slot? {
        GroupLinkClick.slot(url, from: source, clickModifiers: clickModifiers, clickAge: clickAge,
                            enabled: settings.optionShiftClickOpensTabInGroup, atTop: settings.newTabsAtTop) { self.items[$0] }
    }

    /// What Back does on tab `id`, whose page `canGoBack` or not: a tab a link opened, with no
    /// page behind, closes to the tab it came from while that one is still in the sidebar (#273).
    /// `swipe`: a two-finger swipe back over the page asks (#370).
    func backStep(_ id: UUID, canGoBack: Bool, swipe: Bool = false) -> BackToReferrer.Step {
        let referrer = items[id]?.tab?.referrerID.flatMap { items[$0]?.isTab == true ? $0 : nil }
        let inSplit = splitContaining(id) != nil, pinned = isPinned(id)
        return swipe
            ? BackToReferrer.swipeBack(pageCanGoBack: canGoBack, tab: id, referrer: referrer, inSplit: inSplit, pinned: pinned)
            : BackToReferrer.step(canGoBack: canGoBack, tab: id, referrer: referrer, inSplit: inSplit, pinned: pinned)
    }

    /// Back's `.close`: the tab goes to the archive like ⌘W and `referrer` is shown in `window`.
    func closeToReferrer(_ id: UUID, referrer: UUID, window: UUID?) {
        archiveTab(id, reason: .manual)
        selectTab(referrer, window: window)
    }

    func selectTab(_ id: UUID?, in preferredSpace: UUID? = nil, window: UUID? = nil) {
        var w = self.window(window).id
        // A space's tab picked while an incognito or Blank Window is in front (a link from
        // another app, the Library) opens in the last normal window.
        if window == nil, let id, isStandalone(window: w), spaceID(ofItem: id) != focusedSpaceID(window: w) { w = lastNormalWindowID }
        let focused = focusedSpaceID(window: w)
        guard let id, let it = items[id], it.isTab else {
            updateWindow(w) { $0.selectedTabPerSpace[focused] = nil }
            touch(sidebarWindow: Self.sidebarMetadataSaveWindow)
            return
        }
        // A shared favorite belongs to every space on its profile; callers that know which space
        // the action started in (Picture in Picture's Back to Tab, #843) pass it so it returns
        // there rather than the window's current space or the first space in sidebar order.
        let sid = preferredSpace.flatMap { isInSpace(id, $0) ? $0 : nil } ?? spaceID(ofItem: id, window: w) ?? focused
        // Incognito and Blank Windows show only their own tabs, and only there.
        guard isStandalone(window: w) ? sid == focused : !isStandalone(space: sid) else { return }
        // The tab on screen since launch, left now, was shown this session though its time is the last one's: ⌃Tab
        // keeps it (RecentTabOrder, #1576).
        if let left = self.window(w).selectedTabPerSpace[focused], left != id { noteOnScreenSinceLaunch(left) }
        updateWindow(w) {
            $0.focusedSpaceID = sid
            $0.selectedTabPerSpace[sid] = id
        }
        favoritesClosedWithCmdW.remove(id)
        noteShown(id, window: w)
        if !isIncognito(space: sid) {
            var dates = ranking.recentlySwitchedToTabs[id] ?? []
            dates.append(clock.now)
            if dates.count > 10 { dates.removeFirst(dates.count - 10) }
            ranking.recentlySwitchedToTabs[id] = dates
            scheduleRankingSave()
            touch(sidebarWindow: Self.sidebarMetadataSaveWindow)
        } else {
            revision &+= 1
        }
    }

    /// A tab on screen when this session began keeps the session's start as its last-active time once it is left, if
    /// it has none later: it was shown this session, so ⌃Tab lists it (#1576).
    private func noteOnScreenSinceLaunch(_ id: UUID) {
        guard var it = items[id], var t = it.tab, !(t.timeLastActiveAt ?? .distantPast).isAtOrAfter(sessionStart) else { return }
        t.timeLastActiveAt = sessionStart
        it.data = .tab(t)
        items[id] = it
    }

    /// A tab coming on screen, picked or handed the selection by a close: it's read and last
    /// active now (Arc clears the unread mark either way).
    private func noteShown(_ id: UUID, window: UUID) {
        guard var it = items[id] else { return }
        it.isUnread = false
        if var t = it.tab { t.timeLastActiveAt = clock.now; it.data = .tab(t); shownInWindow[id, default: [:]][window] = clock.now }
        items[id] = it
        // Selecting a pane focuses it inside its split (Arc: focusItemID).
        if let p = it.parentID, var split = items[p], var s = split.split {
            s.focusTabID = id
            s.timeLastActiveAt = clock.now
            split.data = .split(s)
            items[p] = split
        }
        // In a closed folder the tab shows under the outermost closed one (Arc, GitHub #85), in the window it shows in.
        changeFolders(window) { $0.peekedFolders = peeksOpening(id, in: $0) }
    }

    /// The peeks once `tab` is open (FolderPeek), each folder around it open or closed as recorded: a Tidy Tabs group
    /// closed on Open folders on cards keeps the tab in sight also while cards are off, for when they are back.
    private func peeksOpening(_ tab: UUID, in folders: FolderState) -> [UUID: [UUID]] {
        FolderPeek.opening(tab, folders: folderChain(of: tab),
                           isExpanded: { folders.isRecordedExpanded($0, tabGroup: self.items[$0]?.isTabGroup == true) },
                           peeks: folders.peekedFolders)
    }

    /// The open tabs among `ids`, or inside them, stay in sight under the closed folder they went into, as when a folder
    /// closes around one: items dropped on a folder, tabs Tidy Tabs put in a group.
    /// Each window keeps its own open tabs in sight (#1664).
    private func peekOpenTabs(in ids: [UUID]) {
        for w in _prefs.windows {
            for tab in Set(w.selectedTabPerSpace.values) where ids.contains(where: { $0 == tab || isDescendant(tab, of: $0) }) {
                changeFolders(w.id) { $0.peekedFolders = peeksOpening(tab, in: $0) }
            }
        }
    }

    /// `errorPage`: the title is the engine's error page's (ErrorPageTitle), which only shows in the row.
    func updateTab(_ id: UUID, url: String? = nil, title: String? = nil, errorPage: Bool = false) {
        guard let was = items[id], var t = was.tab else { return }
        var it = was
        if let url, !url.isEmpty, url != "about:blank" {
            t.url = url
            // A pinned tab that never had a page (a new pane of a pinned split) takes its first one as home.
            if !isPinned(id) || t.savedURL.isEmpty || t.savedURL == "about:blank" { t.savedURL = url }
            t.faviconKey = FaviconKey.key(after: t.faviconKey, goingTo: url)
        }
        if let liveURL = t.liveItemURL, LiveItemPage.shows(t.url, item: liveURL) {
            if let parentID = it.parentID,
               let item = items[parentID]?.liveFolder?.plugin?.snapshot?.items.first(where: { $0.url == liveURL }) {
                t.savedTitle = item.title
            }
            it.data = .tab(t)
        } else {
            it.data = .tab(t)
            if let title { it.notePageTitle(title, errorPage: errorPage, pinned: isPinned(id)) }
        }
        // Pages report titles and addresses over and over while they load, and every write to
        // `items` re-renders the sidebar's lists: only real changes are written.
        guard it != was else { return }
        let retitled = title != nil && it.tab?.savedTitle != was.tab?.savedTitle
        let otherSite = it.tab?.url != was.tab?.url
            && it.tab.flatMap { URL(string: $0.url)?.host } != was.tab.flatMap { URL(string: $0.url)?.host }
        items[id] = it
        if retitled, let g = LinkGroupFolder.group(of: id, item: { self.items[$0] }) { linkGroupChanged(g) }
        // The window's layout (refresh) depends on a tab becoming or ceasing to be an empty pane, and on whether its
        // page's site carries the developer bar or a floating toolbar (#2142: a link onto a Developer Mode site showed the
        // bar only at the next tab switch); the rows and the toolbar observe the tab themselves.
        if it.isEmptyTab != was.isEmptyTab || settings.changesWindowBar(from: was.tab?.url, to: it.tab?.url) { revision &+= 1 }
        // The document leaves incognito windows' tabs out, and the error page's title isn't saved.
        if it.data != was.data, !isIncognito(item: id) { scheduleSidebarSave(delay: 2) }
        if otherSite { tabChangedSite(id) }
    }

    /// The tab's error page is gone (ErrorPageTitle.committed): its row shows the saved title until the next page sets
    /// one.
    func endErrorPage(_ id: UUID) {
        guard var it = items[id], it.errorPageTitle != nil else { return }
        it.errorPageTitle = nil
        items[id] = it
    }

    /// The tab's page loaded its own icon, cached under `key` (#211).
    func setFaviconKey(_ id: UUID, _ key: String) {
        guard var it = items[id], var t = it.tab, t.faviconKey != key else { return }
        t.faviconKey = key
        it.data = .tab(t)
        items[id] = it
        // Rows and the toolbar observe the tab; the window's layout doesn't change.
        if !isIncognito(item: id) { scheduleSidebarSave(delay: 2) }
    }

    /// Only saved: nothing on screen reads it back until the tab's page is made again. Incognito
    /// tabs are never restored, so they keep none.
    func setThemeColor(_ id: UUID, _ hex: String) {
        guard !isIncognito(item: id), var it = items[id], var t = it.tab, t.themeColor != hex else { return }
        t.themeColor = hex
        it.data = .tab(t)
        items[id] = it
        scheduleSidebarSave(delay: 2)
    }

    func markUnread(_ id: UUID, _ unread: Bool = true) {
        guard var it = items[id] else { return }
        it.isUnread = unread
        items[id] = it
        revision &+= 1
    }

    func setMuted(_ id: UUID, _ muted: Bool) {
        guard var it = items[id], var t = it.tab else { return }
        t.muted = muted
        it.data = .tab(t)
        items[id] = it
        touch()
    }

    func rename(_ id: UUID, to title: String?) {
        guard var it = items[id] else { return }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        it.title = (trimmed?.isEmpty ?? true) ? nil : trimmed
        // A link group someone names is theirs to keep: it stays when its tabs go (LinkGroupFolder).
        if it.isLinkGroup, it.title != nil { it.linkGroup = nil; it.linkGroupSource = nil }
        items[id] = it
        touch()
    }

    /// Max ▸ Tidy Group Names: the name Apple Intelligence gave a link group. Unlike `rename`, it stays a link group: the
    /// name is Cra's, so ⌘-clicked links still gather in it and it still goes when its tabs do (LinkGroupFolder).
    func nameLinkGroup(_ id: UUID, to name: String) {
        guard var it = items[id], it.isLinkGroup else { return }
        it.title = name
        items[id] = it
        touch()
    }

    /// Pinned tabs have a home URL. Reset returns there (Arc: resetTab).
    func resetPinnedTab(_ id: UUID) -> String? {
        guard var it = items[id], var t = it.tab, isPinned(id) else { return nil }
        t.returnHome()
        it.data = .tab(t)
        items[id] = it
        // Closed, it no longer shows under a closed folder or a collapsed pinned section (Arc), in any window.
        changeFoldersEverywhere { $0.peekedFolders = FolderPeek.removing(id, peeks: $0.peekedFolders) }
        let row = splitContaining(id)?.id
        let pinned = pinnedPeeks.mapValues { $0.compactMapValues { PinnedPeek.closing(id, rowOfClosed: row, peek: $0) } }
        if pinned != pinnedPeeks { pinnedPeeks = pinned }
        touch()
        return t.savedURL
    }

    /// Make the current page the pinned home (Arc: replacePinnedTab).
    func setPinnedHomeToCurrent(_ id: UUID) {
        guard var it = items[id], var t = it.tab else { return }
        t.makeCurrentPageHome()
        it.data = .tab(t)
        items[id] = it
        touch()
    }

    /// Edit Pinned URL…: a new pinned URL for a pinned tab or favorite (#54). A tab
    /// on its pinned page goes with it; one navigated away keeps its page until Back to Pinned Page.
    @discardableResult
    func setPinnedURL(_ id: UUID, to url: String) -> Bool {
        guard var it = items[id], var t = it.tab, isPinned(id), t.liveItemURL == nil else { return false }
        if t.url == t.savedURL, t.url != url {
            t.url = url
            t.savedTitle = ""
            t.faviconKey = FaviconKey.key(for: url)
        }
        if t.savedURL != url { t.homeTitle = nil }
        t.savedURL = url
        it.data = .tab(t)
        items[id] = it
        touch()
        return true
    }

    /// Arc's Duplicate (#600, checked in Arc 1.173.1): a copy of the tab's page right after it, in
    /// the same list (a pinned tab's copy is pinned), left in the background, keeping any custom name
    /// (#2376). A favorite's copy is a Today tab where new tabs go, and a split pane's copy goes right
    /// below its split, not into it as one pane more. Every Duplicate, the menu bar's and the command
    /// bar's too, leaves it in the background, as Arc's do; `select` opens it (the folder preview's).
    @discardableResult
    func duplicateTab(_ id: UUID, window: UUID? = nil, select: Bool = false) -> SidebarItem? {
        guard let it = items[id], let t = it.tab, var parent = it.parentID else { return nil }
        let space = spaceID(ofItem: id, window: window)
        let copy: SidebarItem
        if isFavorite(id) {
            copy = createTab(url: t.url, title: t.savedTitle, customTitle: it.title, in: space, select: select, window: window,
                             container: t.containerID)
        } else {
            var after = id
            if let split = items[parent], split.isSplit, let outer = split.parentID { (after, parent) = (split.id, outer) }
            let idx = (items[parent]?.children.firstIndex(of: after) ?? 0) + 1
            // A duplicate stays in the tab's container (#1535).
            copy = createTab(url: t.url, title: t.savedTitle, customTitle: it.title, in: space, pinned: false,
                             select: select, parent: parent, index: idx, window: window, container: t.containerID)
        }
        duplicatePage(id, copy.id)
        guard !select else { return copy }
        markDuplicateRead(copy.id)
        duplicatedAt[copy.id] = clock.now
        return items[copy.id]
    }

    /// Arc's ⌥-drag (#1067, Arc 1.175, SidebarOptionDrop): a new tab of the dragged tab's page where it was let go,
    /// at `index` of `parent` (the pinned list, Today or a folder), and open; the dragged tab stays where it was.
    @discardableResult
    func copyTab(_ id: UUID, to parent: UUID, index: Int, window: UUID? = nil) -> SidebarItem? {
        guard let t = items[id]?.tab, items[parent] != nil, let space = spaceID(ofItem: parent, window: window) else { return nil }
        return createTab(url: t.url, title: t.savedTitle, in: space, select: true, parent: parent, index: index, window: window,
                         container: t.containerID)
    }

    /// Arc saves a duplicate (and a Favorite's separated page, #801) read and never visited (isUnread false, no timeLastActiveAt): no unread
    /// dot, unlike a tab a link opens in the background. ⌃Tab lists a duplicate all the same (`duplicatedAt`, #2575).
    func markDuplicateRead(_ id: UUID) {
        guard var it = items[id], var t = it.tab else { return }
        t.timeLastActiveAt = nil
        it.data = .tab(t)
        it.isUnread = false
        items[id] = it
        touch()
    }

    /// Arc's Duplicate on a split's menu (#600, Arc 1.173.1): a new split right after this one, in the
    /// same list, with a new tab for each pane's page in order, its orientation and sizes, left in the
    /// background and saved read. A favorite split's copy goes to Today where new tabs go, as a
    /// favorite tab's does.
    @discardableResult
    func duplicateSplit(_ id: UUID, window: UUID? = nil) -> SidebarItem? {
        guard let original = items[id], let data = original.split, var parent = original.parentID,
              var at = items[parent]?.children.firstIndex(of: id).map({ $0 + 1 }) else { return nil }
        if isFavorite(id) {
            let space = spaceID(ofItem: id, window: window).flatMap { spaces[$0] } ?? focusedSpace(window: window)
            parent = space.todayContainerID
            at = settings.newTabsAtTop ? 0 : (items[parent]?.children.count ?? 0)
        }
        var split = SidebarItem.split(parent: parent)
        split.title = original.title
        var copies: [UUID: UUID] = [:]
        for pane in original.children {
            guard let t = items[pane]?.tab else { continue }
            var copy = SidebarItem.tab(t.url, title: t.savedTitle, parent: split.id)
            copy.title = items[pane]?.title
            copy.data = .tab({
                var c = TabData(url: t.url, title: t.savedTitle)
                c.faviconKey = t.faviconKey
                c.activeTabBeforeCreationID = selectedTabID(window: window)
                return c
            }())
            items[copy.id] = copy
            split.children.append(copy.id)
            copies[pane] = copy.id
        }
        guard !split.children.isEmpty, items[parent] != nil else { return nil }
        var s = SplitData()
        s.orientation = data.orientation
        s.emoji = data.emoji
        s.symbol = data.symbol
        s.widthFactors = Dictionary(uniqueKeysWithValues: data.widthFactors.compactMap { k, v in copies[k].map { ($0, v) } })
        s.grid = data.grid
        s.stacks = data.stacks.map { st in
            SplitStacks(lines: st.lines.map { $0.compactMap { copies[$0] } }.filter { !$0.isEmpty }, lineFactors: st.lineFactors,
                        paneFactors: Dictionary(uniqueKeysWithValues: st.paneFactors.compactMap { k, v in copies[k].map { ($0, v) } }))
        }
        s.focusTabID = data.focusTabID.flatMap { copies[$0] } ?? split.children.first
        split.data = .split(s)
        items[split.id] = split
        items[parent]!.children.insert(split.id, at: min(at, items[parent]!.children.count))
        if let focus = s.focusTabID { duplicatedAt[focus] = clock.now }
        touch()
        return items[split.id]
    }

    // MARK: Import helpers

    func insertItem(_ item: SidebarItem, into parent: UUID, at index: Int?) {
        var it = item
        it.parentID = parent
        items[it.id] = it
        guard var p = items[parent] else { return }
        p.children.insert(it.id, at: min(index ?? p.children.count, p.children.count))
        items[parent] = p
    }

    /// A Little Window closed: its page goes to the Library like a closed tab
    /// (Arc archives Little Arcs with source `littleArc`). It never had a
    /// sidebar slot, so `sourceSpaceID` is nil and restore uses the focused space. `profile` (nil: Default) is the one
    /// its page was on: the command bar suggests it there only (#1019).
    /// `origin` is the space it was opened from when that one has a lock: its page is then hidden with the space's (#929).
    func archiveLittleWindowPage(url: String, title: String, profile: UUID?, origin: UUID? = nil) {
        let it = SidebarItem.tab(url, title: title, parent: nil)
        let source = origin.flatMap { spaces[$0]?.isLockable == true ? $0 : nil }
        archiveInFront(ArchivedItem(archivedAt: clock.now, reason: .manual, sourceSpaceID: source, wasPinned: false, item: it, fromLittleWindow: true,
                                    sourceProfile: CommandBarProfileScope.key(profile)))
        touch()
    }

    func appendArchived(_ entry: ArchivedItem) { appendArchived(contentsOf: [entry]) }

    /// An import's archive goes in at once and is sorted once: sorted after each entry, an import of 10,000 of Arc's held
    /// the main thread for over 30 s in the store harness (#1726). With none, the archive (and archive.json) stays as it was.
    func appendArchived(contentsOf entries: [ArchivedItem]) {
        guard !entries.isEmpty else { return }
        archive.append(contentsOf: entries)
        archive.sort { $0.archivedAt > $1.archivedAt }
    }

    func touchAfterImport() { touch() }

    /// What the iPhone asked for through sync (PhonePins.plan, SettingsSyncService): each pinned tab at the end of its
    /// Space's pinned tabs or folder, as Arc puts a pin made on the phone, each tab it unpinned archived as
    /// unpinning it here would, and each tab it left at the top of a Space's Today, following the phone's page after.
    func applyPhonePins(_ steps: [PhonePins.Step]) {
        var added = false
        var unpinned: [UUID] = []
        for step in steps {
            switch step {
            case .add(let item):
                guard let parent = item.parentID, items[parent] != nil, items[item.id] == nil else { continue }
                insertItem(item, into: parent, at: nil)
                added = true
            case .unpin(let id):
                unpinned.append(id)
            case .today(let item):
                // A tab the phone left (u/VonkOne, Reddit 14 Dec 2026): at the top of the Space's Today, as a new tab goes.
                guard let parent = item.parentID, items[parent] != nil, items[item.id] == nil else { continue }
                insertItem(item, into: parent, at: 0)
                added = true
            case .update(let id, let url, let title):
                updateTab(id, url: url, title: title.isEmpty ? nil : title)
            }
        }
        if added { touch() }
        if !unpinned.isEmpty { archiveTabs(unpinned, reason: .manual) }
    }

    /// Posted with the store once `replace(document:)` has put a synced sidebar in: the browser
    /// managers put each live page's own address back (BrowserManager.reassertLivePages).
    static let documentReplaced = Notification.Name("CraSidebarDocumentReplaced")

    /// Once at launch, after profile cleanup but before the first window or sync. A backup can
    /// still name a deleted profile. Keep the file in that case, never recreate the profile.
    func offerSidebarRecovery(_ confirm: () -> Bool) {
        guard let backup = sidebarBackup else { return }
        let restores = backup.document.canRecover(deletedProfiles: ProfileCleanup.removedAtLaunch) && confirm()
        // Until the answer windows.json stays the old sidebar's (keepsSavedWindows).
        sidebarBackup = nil
        guard restores else { return schedulePrefsSave() }
        isLoadingInitialState = true
        defer { isLoadingInitialState = false }
        spaces.removeAll()
        blankSpaceIDs.removeAll()
        for id in items.all.keys { items[id] = nil }
        installInitialSidebar(backup.document, windows: backup.windows)
        sidebarFile.saveNow(document)
        prefsStore.saveNow(prefs.withoutIncognito)
    }

    /// The sidebar another Mac wrote to the sync folder (SettingsSyncService), in place of this
    /// one's: spaces, items, profiles and profile favorites. Incognito and Blank Windows keep their
    /// spaces; they are this Mac's windows, never in a synced document (`SidebarDocument.forSync`).
    /// Repaired like a file at launch, so a profile the other Mac deleted leaves its spaces on
    /// Default, and a window whose space is gone shows the first.
    func replace(document synced: SidebarDocument) {
        let previousAskProfiles = askProfileOwnership(of: allTabs().map(\.id))
        let previousSpaceProfiles = spaces.mapValues(\.profileID)
        let wereLocked = lockedSpaces
        defer {
            // A lock made or taken off on the other Mac.
            let nowLocked = lockedSpaces
            if nowLocked != wereLocked { onLocksChanged(nowLocked.subtracting(wereLocked)) }
            let changedSpaces = Set(previousSpaceProfiles.keys.filter { previousSpaceProfiles[$0]! != spaces[$0]?.profileID })
            notifyAskProfileChanges(previousAskProfiles, spaces: changedSpaces)
        }
        let doc = synced.forSync()
        var kept = Set<UUID>()
        for sid in incognitoSpaceIDs.union(blankSpaceIDs) { if let s = spaces[sid] { collectSubtree(of: s, into: &kept) } }
        for id in items.all.keys where !kept.contains(id) { items[id] = nil }
        for (id, _) in spaces where !isStandalone(space: id) { invalidateTidySpace(id); spaces[id] = nil }
        storedThemes = [:]
        shownTabs = [:]
        for s in doc.spaces { spaces[s.id] = s }
        profiles = doc.profiles ?? []
        tabContainers = TabContainerRule.shown(saved: doc.tabContainers)
        tabContainersChanged = doc.tabContainers != nil
        defaultProfileName = doc.defaultProfileName
        profileFavorites = doc.profileFavorites ?? []
        spaceOrder = BlankWindow.spaceOrder(saved: doc.spaceOrder, spaces: doc.spaces)
        for it in doc.items where !kept.contains(it.id) { items[it.id] = it }
        repair()
        var windows = prefs.windows
        for i in windows.indices where !isStandalone(window: windows[i].id) {
            if windows[i].focusedSpaceID.flatMap({ spaces[$0] }) == nil { windows[i].focusedSpaceID = spaceOrder.first }
            windows[i].selectedTabPerSpace = windows[i].selectedTabPerSpace.filter { spaces[$0.key] != nil && items[$0.value] != nil }
        }
        prefs.windows = windows
        splitSharedFavorites(doc.favoritesContainerID)
        settings.sharedFavorites ? shareFavorites() : unshareFavorites()
        touch()
        NotificationCenter.default.post(name: Self.documentReplaced, object: self)
    }

    /// What goes to disk: everything but incognito windows' spaces and tabs. Blank Windows'
    /// spaces go too, outside `spaceOrder`.
    var document: SidebarDocument { document(withItems: true) }

    /// What `document` is made of: the same key, the same document, without building its items
    /// (sync looks every 30 seconds and encodes the sidebar again only when this changed, #615).
    /// Every item write moves `items.changeCount`; the rest is small and compared as it is.
    struct DocumentKey: Equatable {
        var itemChanges: Int
        var rest: SidebarDocument
        var incognito: Set<UUID>
    }

    var documentKey: DocumentKey {
        DocumentKey(itemChanges: items.changeCount, rest: document(withItems: false), incognito: incognitoSpaceIDs)
    }

    private func document(withItems: Bool) -> SidebarDocument {
        var hidden = Set<UUID>()
        if withItems {
            for sid in incognitoSpaceIDs { if let s = spaces[sid] { collectSubtree(of: s, into: &hidden) } }
        }
        // A theme still being previewed goes to disk as it was stored.
        let saved = storedThemes.isEmpty ? orderedSpaces : orderedSpaces.map { s in
            var s = s
            if let t = storedThemes[s.id] { s.theme = t }
            return s
        }
        let blank = blankSpaceIDs.compactMap { spaces[$0] }.sorted { $0.createdAt < $1.createdAt }
        let kept: [SidebarItem] = !withItems ? [] : hidden.isEmpty ? Array(items.values) : items.values.filter { !hidden.contains($0.id) }
        var doc = SidebarDocument(version: 1, spaceOrder: spaceOrder, spaces: saved + blank, items: kept,
                                  profiles: profiles, profileFavorites: profileFavorites.isEmpty ? nil : profileFavorites,
                                  defaultProfileName: defaultProfileName)
        doc.tabContainers = TabContainerRule.stored(tabContainers, changed: tabContainersChanged)
        return doc
    }

    /// The tab switcher's list (⌃Tab): a space's most recently used tabs, newest first
    /// (Arc shows five, the current tab first), a split as one card (#554).
    func recentCards(in sid: UUID, limit: Int, window: UUID? = nil) -> [RecentTabOrder.Card] {
        // A tab opened in the background since is newer than the current one, which still comes first.
        Array(RecentTabOrder.cards(recentEntries(in: sid, window: window), current: selectedTabID(in: sid, window: window),
                                   since: sessionStart).prefix(limit))
    }

    /// ⌃⌥Tab (#467, not in Arc): the recent tabs of every space the window can show, its own tab
    /// first. An incognito or Blank Window has only its own space.
    func recentCardsInAllSpaces(limit: Int, window: UUID? = nil) -> [RecentTabOrder.Card] {
        let w = self.window(window).id
        let focused = focusedSpaceID(window: w)
        let sids = isStandalone(window: w) ? [focused] : spaceOrder.filter { !isStandalone(space: $0) }
        let current = selectedTabID(in: focused, window: w)
        return Array(RecentTabOrder.cards(sids.flatMap { recentEntries(in: $0, window: w) }, current: current,
                                          since: sessionStart).prefix(limit))
    }

    /// The tabs ⌃Tab's cards open, one per card.
    func recentTabs(in sid: UUID, limit: Int, window: UUID? = nil) -> [UUID] {
        recentCards(in: sid, limit: limit, window: window).map(\.opens)
    }

    func recentTabsInAllSpaces(limit: Int, window: UUID? = nil) -> [UUID] {
        recentCardsInAllSpaces(limit: limit, window: window).map(\.opens)
    }

    /// `shownInWindow` holds when each tab was last shown in each window this session (#1910): ⌃Tab in one window leaves
    /// out what only another window showed since (RecentTabOrder.lastActive). Not saved: after a launch ⌃Tab lists only
    /// what is shown again anyway (#1576). A copy made this session counts from when it was made (#2575).
    private func recentEntries(in sid: UUID, window: UUID?) -> [RecentTabOrder.Entry] {
        let w = self.window(window).id
        return shortcutTabs(in: sid, window: window).compactMap { items[$0] }.map { t in
            let shown = shownInWindow[t.id] ?? [:]
            let lastActive = RecentTabOrder.lastActive(t.tab?.timeLastActiveAt ?? duplicatedAt[t.id], inWindow: shown[w],
                                                       elsewhere: shown.filter { $0.key != w }.values.max())
            return RecentTabOrder.Entry(id: t.id, lastActive: lastActive,
                                 split: t.parentID.flatMap { items[$0]?.isSplit == true ? $0 : nil })
        }
    }

    // MARK: Tree moves

    /// Detach an item from its parent without deleting it.
    private func detach(_ id: UUID) {
        guard let it = items[id], let p = it.parentID, var parent = items[p] else { return }
        parent.children.removeAll { $0 == id }
        items[p] = parent
        // Checked once the change is done (touch): a move inside the group detaches and puts back.
        if parent.isLinkGroup { linkGroupsToCheck.insert(p) }
    }

    /// A link group down to one tab or none goes, and that tab takes its place (LinkGroupFolder, after Dia).
    private func dissolveLinkGroups() {
        guard !linkGroupsToCheck.isEmpty else { return }
        let ids = linkGroupsToCheck
        linkGroupsToCheck = []
        for id in ids {
            guard let group = items[id], LinkGroupFolder.dissolves(group), let p = group.parentID, var parent = items[p],
                  let at = parent.children.firstIndex(of: id) else { continue }
            parent.children.remove(at: at)
            parent.children.insert(contentsOf: group.children, at: at)
            items[p] = parent
            for c in group.children { items[c]?.parentID = p }
            items[id] = nil
            changeFoldersEverywhere { $0.forget(id) }
        }
    }

    /// Settings ▸ Links ▸ "Group links you ⌘-click" (after Dia, LinkGroupFolder): where the tab of a link ⌘-clicked in
    /// `source` goes, the group made first when `source` is a loose Today tab (open, `source` in it, still the tab
    /// shown), or around the tab a pinned tab's or a favorite's first link opened (#999); nil when the link isn't grouped
    /// (then the caller tells `linkOpenedUngrouped`). The caller adds the tab, so the new group never stands with one tab.
    func linkGroupSlot(for source: UUID) -> LinkTabPlacement.Slot? {
        guard settings.groupCommandClickedLinks, let sid = spaceID(ofItem: source), !isIncognito(space: sid) else { return nil }
        let titles = Set(items.values.compactMap { $0.isFolder && spaceID(ofItem: $0.id) == sid ? $0.title : nil })
        switch LinkGroupFolder.plan(source: source, item: { self.items[$0] }, folderTitles: titles,
                                    today: spaces[sid]?.todayContainerID, pending: linkTabsWaitingForASecond[source]) {
        case .none:
            return nil
        case .append(let folder, let index):
            linkGroupChanged(folder)
            return LinkTabPlacement.Slot(parent: folder, index: index)
        case .group(let parentID, let index, let name):
            // Named after the site the links come from (#999), "Group N" for a page that isn't one. A pane's whole split
            // goes in, as one row (#1339).
            let name = LinkGroupNames.newGroupName(sourceURL: items[source]?.tab?.url, otherwise: name)
            let row = LinkGroupFolder.row(of: source, item: { self.items[$0] })
            var group = SidebarItem.folder(name, parent: parentID)
            group.linkGroup = true
            group.children = [row]
            items[group.id] = group
            guard var parent = items[parentID] else { return nil }
            parent.children.removeAll { $0 == row }
            parent.children.insert(group.id, at: min(index, parent.children.count))
            items[parentID] = parent
            items[row]?.parentID = group.id
            changeFoldersEverywhere { $0.expandedFolders.insert(group.id) }
            // Should the link's tab never come, the next change takes the group away again.
            linkGroupsToCheck.insert(group.id)
            linkGroupChanged(group.id)
            return LinkTabPlacement.Slot(parent: group.id, index: 1)
        case .gather(let parentID, let index, let name, let first):
            // A pinned tab's or a favorite's second link (#999, Dia 1.58.2): its first link's tab and this one in a
            // group in the first's place, the pinned tab or favorite staying where it is.
            guard var parent = items[parentID] else { return nil }
            let name = LinkGroupNames.newGroupName(sourceURL: items[source]?.tab?.url, otherwise: name)
            var group = SidebarItem.folder(name, parent: parentID)
            group.linkGroup = true
            group.linkGroupSource = source
            group.children = [first]
            items[group.id] = group
            parent.children.removeAll { $0 == first }
            parent.children.insert(group.id, at: min(index, parent.children.count))
            items[parentID] = parent
            items[first]?.parentID = group.id
            changeFoldersEverywhere { $0.expandedFolders.insert(group.id) }
            linkTabsWaitingForASecond[source] = nil
            linkGroupsToCheck.insert(group.id)
            linkGroupChanged(group.id)
            return LinkTabPlacement.Slot(parent: group.id, index: 1)
        }
    }

    /// The caller opened `tab`, a link ⌘-clicked in `source`, where new tabs go because `linkGroupSlot` had no group for
    /// it: a pinned tab's or a favorite's waits for the next link to gather it (#999).
    func linkOpenedUngrouped(_ tab: UUID, from source: UUID) {
        guard settings.groupCommandClickedLinks, LinkGroupFolder.waitsForASecondLink(source: source, item: { self.items[$0] }) else { return }
        linkTabsWaitingForASecond[source] = tab
    }

    private func isDescendant(_ candidate: UUID, of ancestor: UUID) -> Bool {
        var cur = items[candidate]?.parentID
        var hops = 0
        while let c = cur, hops < 64 {
            if c == ancestor { return true }
            cur = items[c]?.parentID
            hops += 1
        }
        return false
    }

    /// Move an item (tab or folder) under `newParent` at `index`. Folders may
    /// only live in pinned sections or favorites; dropping a folder into the
    /// today list unpacks it. On Open folders on cards a group in Today stays
    /// a group (TabGroupEdits.unpacksIntoToday).
    func moveItem(_ id: UUID, to newParent: UUID, index: Int?) {
        guard var it = items[id], items[newParent] != nil, id != newParent, !isDescendant(newParent, of: id) else { return }
        // A page can't change profile: nothing moves into or out of an incognito window.
        guard isIncognito(item: id) == isIncognito(item: newParent) else { return }
        // A Blank Window holds tabs only: nothing goes into its (hidden) favorites or pinned section.
        if isBlank(space: spaceID(ofItem: newParent)) {
            guard case .today? = rootContainerKind(newParent) else { return }
        }
        // Only tabs live inside a split; dropping onto a split adds a pane.
        if items[newParent]?.isSplit == true {
            if it.isTab { addToSplit(newParent, tabID: id, at: index) }
            return
        }
        let fromParent = it.parentID
        let movingLiveFolders = liveFolderRoots(under: id)
        let movingIDs = Set(movingLiveFolders.map(\.id))
        let destinationSpaces = Set(spaceIDs(ofItem: newParent))
        for folder in movingLiveFolders {
            guard let live = folder.liveFolder else { continue }
            if liveFolders.contains(where: { other in
                guard !movingIDs.contains(other.id), let otherLive = other.liveFolder,
                      !destinationSpaces.isDisjoint(with: spaceIDs(ofItem: other.id)) else { return false }
                if let plugin = live.plugin {
                    return otherLive.plugin?.id == plugin.id && otherLive.plugin?.settings == plugin.settings
                }
                guard otherLive.source == live.source else { return false }
                return live.source == .github || otherLive.serverURL.flatMap(GitLabLiveClient.serverURL) == live.serverURL.flatMap(GitLabLiveClient.serverURL)
            }) { return }
        }
        if !movingLiveFolders.isEmpty, case .today? = rootContainerKind(newParent) { return }
        let previousProfiles = Dictionary(uniqueKeysWithValues: movingLiveFolders.map { ($0.id, profileDirectoryName(item: $0.id)) })
        // A tab group lives at the top of Today and holds tabs and splits only (Arc's tabGroup items).
        if it.isTabGroup, items[newParent]?.container != .today(spaceID: spaceID(ofItem: id) ?? UUID()) { return }
        if let group = items[newParent], group.isFolder, !GroupNesting.holds(it, in: group) { return }
        // A live folder fills itself: nothing is dropped into it, and it never unpacks into Today.
        if liveFolder(containing: newParent) != nil, fromParent != newParent { return }
        if it.isLiveFolder, case .today? = rootContainerKind(newParent) { return }
        if fromParent != newParent, let from = fromParent, let live = liveFolder(containing: from) { hideLiveItem(id, in: live.id) }
        let oldIndex = fromParent.flatMap { items[$0]?.children.firstIndex(of: id) }
        let wasPinned = fromParent.map { if case .pinned? = rootContainerKind($0) { return true } else { return false } } ?? false
        let previousAskProfiles = askProfileOwnership(of: it.isTab ? [id] : tabs(under: id).map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        // A link group lives in Today as Dia's do (LinkGroupFolder); any other folder dropped there unpacks, unless
        // cards keep every group there.
        if TabGroupEdits.unpacksIntoToday(it, cards: settings.folderCards), case .today? = rootContainerKind(newParent) {
            // Unpack: move the folder's tabs instead.
            let kids = it.children
            detach(id)
            items[id] = nil
            var at = index ?? 0
            for k in kids {
                moveItem(k, to: newParent, index: at)
                at += 1
            }
            touch()
            return
        }
        detach(id)
        it = items[id] ?? it
        var parent = items[newParent]!
        var at = index ?? parent.children.count
        if fromParent == newParent, let old = oldIndex, old < at { at -= 1 }
        at = min(max(0, at), parent.children.count)
        parent.children.insert(id, at: at)
        // A ⌘-click group that a folder is dropped into is the person's, and stays (LinkGroupFolder.taking).
        items[newParent] = LinkGroupFolder.taking(it, into: parent)
        it.parentID = newParent
        if var t = it.tab {
            // Moving into a pinned section makes the current page the home.
            let kind = rootContainerKind(newParent)
            switch kind {
            case .pinned, .favorites: t.makeCurrentPageHome()
            default: break
            }
            it.data = .tab(t)
        }
        items[id] = it
        for (folder, profile) in previousProfiles where profileDirectoryName(item: folder) != profile {
            invalidateLiveFolder(folder)
        }
        if it.isSplit, isPinned(newParent) {
            // A pinned split keeps each pane's page as that pane's home.
            for c in it.children {
                guard var pane = items[c], var t = pane.tab else { continue }
                t.makeCurrentPageHome()
                pane.data = .tab(t)
                items[c] = pane
            }
        }
        if let from = fromParent, from != newParent { collapseSplitIfNeeded(from) }
        touch()
        if !wasPinned, it.isTab, it.title == nil, !isIncognito(item: id), case .pinned? = rootContainerKind(newParent) { tabPinned(id) }
    }

    /// Moves several items so they end up next to each other, in the given
    /// order, starting at `index` (appended when nil).
    func moveItems(_ ids: [UUID], to newParent: UUID, index: Int?) {
        var at = index
        for id in ids {
            moveItem(id, to: newParent, index: at)
            if at != nil, let i = items[newParent]?.children.firstIndex(of: id) { at = i + 1 }
        }
    }

    /// Items let go on a folder's row go in at the top, in their order, and the folder stays as
    /// it was (Arc 1.172, a real drag in an offline copy, 9 Nov 2026, #266). A closed folder keeps
    /// an open tab it took in sight under it, as when a folder closes around one.
    func dropIntoFolder(_ ids: [UUID], folder: UUID) {
        moveItems(ids, to: folder, index: 0)
        peekOpenTabs(in: ids)
    }

    /// Tabs let go on a space's name while its pinned tabs are collapsed join them, at the end as Pin Tab puts one, in
    /// their order, a pane as its whole split (#1014, CollapsedPinnedDrop). Only the space's own Today rows move; the
    /// section stays collapsed.
    func pinDropped(_ ids: [UUID], in sid: UUID) {
        guard let space = spaces[sid] else { return }
        let rows = CollapsedPinnedDrop.rows(ids.map { splitContaining($0)?.id ?? $0 })
            .filter { rootContainer(of: $0) == .today(spaceID: sid) }
        moveItems(rows, to: space.pinnedContainerID, index: nil)
        // An open tab pinned this way isn't listed under the collapsed name until it comes on screen again, as in Arc.
        guard isPinnedCollapsed(sid) else { return }
        for w in prefs.windows {
            if let open = w.selectedTabPerSpace[sid].flatMap({ pinnedRow(of: $0, in: sid) }), rows.contains(open) {
                droppedOpen[w.id, default: [:]][sid] = open
            }
        }
    }

    private func rootContainerKind(_ id: UUID) -> ContainerKind? { rootContainer(of: id) }

    // MARK: Split view (Arc: SidebarSplitViewData + WindowAction.SplitViewAction)

    /// The split item a tab is a pane of, if any.
    func splitContaining(_ tabID: UUID) -> SidebarItem? {
        guard let p = items[tabID]?.parentID, let parent = items[p], parent.isSplit else { return nil }
        return parent
    }

    /// The panes shown when `tabID` is selected: its split's children in pane
    /// order, or just the tab itself.
    /// The most panes a split holds: Arc's four, or eight with Settings ▸ Links ▸ "More than four
    /// panes in a split" on (GitHub #498, `SplitPaneLimit`).
    var splitPaneLimit: Int { SplitPaneLimit.maximum(morePanes: settings.splitMorePanes) }

    func paneTabIDs(for tabID: UUID) -> [UUID] {
        if let split = splitContaining(tabID) { return split.children.filter { items[$0]?.isTab == true } }
        return [tabID]
    }

    /// Panes shown in a space right now (the selected tab's split).
    func visiblePaneTabIDs(in spaceID: UUID, window: UUID? = nil) -> [UUID] {
        guard !isMakingSpace(window: window), let sel = selectedTabID(in: spaceID, window: window) else { return [] }
        return paneTabIDs(for: sel)
    }

    /// Put tabs into a new split, panes in the given order, at the place of
    /// `anchorID` (default: the first tab) in the sidebar. `inPlace` keeps a pinned anchor's split
    /// where the anchor is, with the tabs themselves as panes (a sidebar drop, `combineIntoSplit`).
    @discardableResult
    func createSplit(with tabIDs: [UUID], at anchorID: UUID? = nil, inPlace: Bool = false) -> SidebarItem? {
        let tabs = tabIDs.compactMap { items[$0] }.filter { $0.isTab }
        guard let first = anchorID.flatMap({ a in tabs.first { $0.id == a } }) ?? tabs.first else { return nil }
        if let existing = splitContaining(first.id) {
            for t in tabs where t.id != first.id { addToSplit(existing.id, tabID: t.id, at: nil) }
            return items[existing.id]
        }
        let previousAskProfiles = askProfileOwnership(of: tabs.map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        // Observed in Arc 1.170: splitting a favorite or pinned tab leaves it in
        // place and builds the split in Today from a copy of the page; a Today
        // tab moves into the split at its own slot.
        var parentID = first.parentID ?? focusedSpace.todayContainerID
        var at = items[parentID]?.children.firstIndex(of: first.id) ?? 0
        if isPinned(first.id), !inPlace {
            parentID = (spaceID(ofItem: first.id).flatMap { spaces[$0] } ?? focusedSpace).todayContainerID
            at = 0
        }
        var split = SidebarItem.split(parent: parentID)
        var s = SplitData()
        s.timeLastActiveAt = clock.now
        split.data = .split(s)
        items[split.id] = split
        var p = items[parentID]!
        p.children.insert(split.id, at: min(at, p.children.count))
        items[parentID] = p
        var paneIDs: [UUID] = []
        var anchorPane: UUID?
        for t in tabs {
            let paneID: UUID
            if isPinned(t.id), !inPlace, let data = t.tab {
                // Keep the pinned tab; the pane is a Today copy of its page.
                var copy = SidebarItem.tab(data.url, title: data.savedTitle, parent: split.id)
                copy.data = .tab({ var c = TabData(url: data.url, title: data.savedTitle); c.faviconKey = data.faviconKey; c.activeTabBeforeCreationID = t.id; return c }())
                items[copy.id] = copy
                splitCopies[t.id, default: []].append(copy.id)
                paneID = copy.id
            } else {
                detach(t.id)
                var moved = items[t.id]!
                moved.parentID = split.id
                items[t.id] = moved
                paneID = t.id
            }
            items[split.id]!.children.append(paneID)
            paneIDs.append(paneID)
            if t.id == first.id { anchorPane = paneID }
        }
        if var sp = items[split.id], var sd = sp.split {
            sd.focusTabID = anchorPane ?? paneIDs.first
            sp.data = .split(sd)
            items[split.id] = sp
        }
        touch()
        return items[split.id]
    }

    /// A tab dropped on the middle of another tab's row (Arc: `draggedToCombineSplitCompatibleItems`,
    /// GitHub #191, #180): the two become one split in the target's place, so a drop on a pinned tab
    /// makes a pinned split, inside its folder if it has one. Both tabs move into it, the dropped
    /// one on the side it was dropped; nothing is copied. The dropped tab first moves next to the
    /// target the way any drop there would move it (pinning or unpinning it). `picks`: the tabs
    /// picked with it, in sidebar order, the dropped one among them; they all go in on that side, in
    /// that order (SplitDropPicks), and the dropped tab's pane is the focused one.
    @discardableResult
    func combineIntoSplit(_ draggedID: UUID, picks: [UUID]? = nil, onto targetID: UUID, leading: Bool) -> SidebarItem? {
        let panes = SplitDropPicks.panes(picks: picks ?? [draggedID], onto: targetID, leading: leading)
        let dragged = panes.filter { $0 != targetID }
        guard draggedID != targetID, dragged.allSatisfy({ items[$0]?.isTab == true }), let target = items[targetID], target.isTab,
              let parentID = target.parentID, items[parentID]?.isSplit == false, !isFavorite(targetID) else {
            return createSplit(with: panes, at: targetID)
        }
        for id in dragged where items[id]?.parentID != parentID {
            moveItem(id, to: parentID, index: items[parentID]?.children.firstIndex(of: targetID))
            guard items[id]?.parentID == parentID else { return nil }
        }
        guard let split = createSplit(with: panes, at: targetID, inPlace: true), var sd = split.split else { return nil }
        // Arc focuses the dropped tab's pane (the ring and the full toolbar are on it).
        sd.focusTabID = draggedID
        items[split.id]?.data = .split(sd)
        touch()
        return items[split.id]
    }

    /// The pane that stands for `tabID` in its split (the tab itself, or the
    /// Today copy made for a pinned tab).
    func paneID(for tabID: UUID, in split: SidebarItem) -> UUID? {
        if split.children.contains(tabID) { return tabID }
        // The copy made last. A tab opened while the pinned tab was open names it as the tab before it too, and was
        // taken for the copy when it came first (#922).
        if let copy = splitCopies[tabID]?.last(where: split.children.contains) { return copy }
        return split.children.first { items[$0]?.tab?.activeTabBeforeCreationID == tabID }
    }

    /// Arc's "Add Split View": an empty page becomes a new pane next to `tabID`
    /// (after it by default). Returns the new tab. `select: false` (an agent's split, #799) leaves the
    /// window as it is: the split shows when the user next picks it.
    @discardableResult
    func addEmptyPane(nextTo tabID: UUID, placement: NewPanePlacement = .afterAnchor, url: String = "", title: String = "",
                      window: UUID? = nil, select: Bool = true, container: UUID? = nil) -> SidebarItem? {
        guard let anchor = items[tabID], anchor.isTab else { return nil }
        let split: SidebarItem
        if let s = splitContaining(tabID) { split = s } else if let s = createSplit(with: [tabID]) { split = s } else { return nil }
        guard let anchorPane = paneID(for: tabID, in: items[split.id] ?? split),
              let idx = items[split.id]?.children.firstIndex(of: anchorPane) else { return nil }
        var tab = SidebarItem.tab(url, title: title, parent: split.id)
        tab.data = .tab({ var t = TabData(url: url, title: title); t.activeTabBeforeCreationID = tabID; t.containerID = container; return t }())
        items[tab.id] = tab
        var sp = items[split.id]!
        sp.children.insert(tab.id, at: placement.index(anchor: idx, count: sp.children.count))
        items[split.id] = sp
        if select { selectTab(tab.id, window: window) } else { touch() }
        return tab
    }

    /// A page's "Open Link in Split View" (#257): the link opens in a new pane of the split of the page it was
    /// clicked in (`tabID`), or a new split beside it, and is the open pane. It goes at the end of the split, as in
    /// Arc (`NewPanePlacement.openLink`, #1112); an agent's tab beside a tab passes `.afterAnchor`.
    /// Nil when the split already has its most panes, Arc's four or Cra's eight (`splitPaneLimit`; the
    /// window says "Cannot Add New Pane").
    /// The pane is in the clicked tab's container, as a ⌘-clicked link's tab is (#1751, #1752): with none, an ⌥-click's
    /// page loaded in the space's profile, and a middle click's, which keeps its opener's folder, sat on a row showing none.
    /// An agent's page beside a tab (MCP tab_open's splitWith, `byPage` false) is no link of the tab's: it has none.
    @discardableResult
    func openLinkInSplit(_ url: String, from tabID: UUID, window: UUID? = nil, select: Bool = true,
                         placement: NewPanePlacement = .openLink, byPage: Bool = true) -> SidebarItem? {
        guard items[tabID]?.isTab == true, paneTabIDs(for: tabID).count < splitPaneLimit else { return nil }
        let container = byPage ? TabContainerRule.inherited(from: items[tabID]?.tab?.containerID, in: tabContainers) : nil
        return addEmptyPane(nextTo: tabID, placement: placement, url: url, window: window, select: select, container: container)
    }

    /// Add an existing tab as a pane of a split (Arc: onDropSidebarItem). A
    /// pinned or favorite tab stays where it is; a Today copy becomes the pane.
    /// A split already holding its most panes takes nothing (#498): Arc's four, or eight with
    /// "More than four panes in a split" on (`splitPaneLimit`), unless the tab takes the place of
    /// one of its panes (`replacing`, a drop on a pane), which leaves right after.
    func addToSplit(_ splitID: UUID, tabID: UUID, at index: Int?, replacing: UUID? = nil) {
        guard var split = items[splitID], split.isSplit, var tab = items[tabID], tab.isTab, tab.parentID != splitID else {
            if let i = index, let sp = items[splitID], sp.children.firstIndex(of: tabID) != nil { moveWithinSplit(splitID, tabID: tabID, to: i) }
            return
        }
        guard split.children.count < splitPaneLimit || replacing.map(split.children.contains) == true else { return }
        let previousAskProfiles = askProfileOwnership(of: [tabID])
        defer { notifyAskProfileChanges(previousAskProfiles) }
        let from = tab.parentID
        var paneID = tabID
        if isPinned(tabID), let data = tab.tab {
            var copy = SidebarItem.tab(data.url, title: data.savedTitle, parent: splitID)
            copy.data = .tab({ var c = TabData(url: data.url, title: data.savedTitle); c.faviconKey = data.faviconKey; c.activeTabBeforeCreationID = tabID; return c }())
            items[copy.id] = copy
            splitCopies[tabID, default: []].append(copy.id)
            paneID = copy.id
        } else {
            detach(tabID)
            tab.parentID = splitID
            items[tabID] = tab
        }
        split = items[splitID]!
        let at = min(max(0, index ?? split.children.count), split.children.count)
        split.children.insert(paneID, at: at)
        items[splitID] = split
        if paneID == tabID, let from, from != splitID { collapseSplitIfNeeded(from) }
        touch()
    }

    func moveWithinSplit(_ splitID: UUID, tabID: UUID, to index: Int) {
        guard var split = items[splitID], let old = split.children.firstIndex(of: tabID) else { return }
        split.children.remove(at: old)
        var at = index
        if old < at { at -= 1 }
        split.children.insert(tabID, at: min(max(0, at), split.children.count))
        items[splitID] = split
        touch()
    }

    /// Take a pane out of its split: it goes right after the split in the
    /// sidebar (Arc: "Separate Tab from Split"). A split with one pane left
    /// dissolves.
    func separateFromSplit(_ tabID: UUID) {
        guard let split = splitContaining(tabID), let gp = split.parentID, var grand = items[gp],
              let splitIndex = grand.children.firstIndex(of: split.id), var tab = items[tabID] else { return }
        detach(tabID)
        tab.parentID = gp
        items[tabID] = tab
        grand = items[gp]!
        grand.children.insert(tabID, at: min(splitIndex + 1, grand.children.count))
        items[gp] = grand
        collapseSplitIfNeeded(split.id)
        touch()
    }

    func separateAll(_ splitID: UUID) {
        guard let split = items[splitID], split.isSplit else { return }
        for id in split.children.reversed() { separateFromSplit(id) }
    }

    /// Arc's Change Icon… on a split (#600): an emoji or a glyph, or `.none` to take it away.
    func setSplitIcon(_ splitID: UUID, _ icon: SpaceIcon) {
        guard var split = items[splitID], var s = split.split else { return }
        s.icon = icon
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    /// Arc's Reset Name and Icon: the split shows its panes again.
    func resetSplitNameAndIcon(_ splitID: UUID) {
        setSplitIcon(splitID, .none)
        rename(splitID, to: nil)
    }

    /// Two panes of one split trade places, each place keeping its size (`SplitPaneSwap`, #1417): the pane menu's
    /// Swap Panes and a pane dragged by its toolbar onto another.
    @discardableResult
    func swapSplitPanes(_ a: UUID, _ b: UUID) -> Bool {
        guard let split = splitContaining(a), splitContaining(b)?.id == split.id, var item = items[split.id], let data = item.split,
              let out = SplitPaneSwap.swapped(data, children: item.children, a, b) else { return false }
        item.children = out.children
        item.data = .split(out.data)
        items[split.id] = item
        touch()
        return true
    }

    /// A split's panes in another order, places and sizes, as a pane dragged by its bar leaves them (`SplitPaneMove`).
    /// Only a rearrangement: the panes must be the ones the split has. Its name, icon and focus stay.
    @discardableResult
    func rearrangeSplit(_ splitID: UUID, children: [UUID], layout: SplitData) -> Bool {
        guard var item = items[splitID], var data = item.split, children.count == item.children.count,
              Set(children) == Set(item.children) else { return false }
        data.orientation = layout.orientation
        data.widthFactors = layout.widthFactors
        data.stacks = layout.stacks
        item.children = children
        item.data = .split(data)
        items[splitID] = item
        touch()
        return true
    }

    func setSplitWidthFactors(_ splitID: UUID, _ factors: [UUID: Double]) {
        guard var split = items[splitID], var s = split.split else { return }
        s.widthFactors = factors
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    /// A grid split's column and row sizes after a divider drag; nil goes back to equal shares (Discussion #1050).
    func setSplitGridFactors(_ splitID: UUID, _ factors: SplitGridFactors?) {
        guard var split = items[splitID], var s = split.split else { return }
        s.grid = factors
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    /// A stacked split's lines and sizes (Links ▸ "Stack panes in a split"); nil goes back to Arc's row or column.
    func setSplitStacks(_ splitID: UUID, _ stacks: SplitStacks?) {
        guard var split = items[splitID], var s = split.split else { return }
        s.stacks = stacks.map { $0.pruned(to: split.children) }
        // The panes in reading order, down each stack, so the sidebar's row and pane order match what shows.
        if let order = s.stacks?.order, order.count == split.children.count { split.children = order }
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    func flipSplitOrientation(_ splitID: UUID) {
        guard var split = items[splitID], var s = split.split else { return }
        s.orientation = s.orientation == .horizontal ? .vertical : .horizontal
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    /// Zero or one pane left: the split goes away and the pane takes its slot.
    private func collapseSplitIfNeeded(_ splitID: UUID) {
        guard let split = items[splitID], split.isSplit, split.children.count <= 1 else { return }
        let sid = spaceID(ofItem: splitID)
        if let gp = split.parentID, var grand = items[gp] {
            let at = grand.children.firstIndex(of: splitID) ?? grand.children.count
            grand.children.removeAll { $0 == splitID }
            for c in split.children {
                if var child = items[c] {
                    child.parentID = gp
                    items[c] = child
                    grand.children.insert(c, at: min(at, grand.children.count))
                }
            }
            items[gp] = grand
        }
        items[splitID] = nil
        if let sid {
            for w in prefs.windows {
                if let sel = w.selectedTabPerSpace[sid], items[sel] == nil {
                    updateWindow(w.id) { $0.selectedTabPerSpace[sid] = split.children.first }
                }
            }
        }
    }

    func pinTab(_ id: UUID) {
        guard let sid = spaceID(ofItem: id), let space = spaces[sid] else { return }
        if isFavorite(id) {
            moveItem(id, to: space.pinnedContainerID, index: nil)
        } else {
            moveItem(id, to: space.pinnedContainerID, index: nil)
        }
    }

    func unpinTab(_ id: UUID) {
        guard let sid = spaceID(ofItem: id), let space = spaces[sid] else { return }
        moveItem(id, to: space.todayContainerID, index: 0)
    }

    /// ⌘D on `open` with `picks` (sidebar order, `open` among them) picked: every pick goes the way `open` goes, a pane
    /// with its whole split, and they keep their order (PickedTabsPin, #1018).
    func togglePinned(_ picks: [UUID], following open: UUID) {
        var seen = Set<UUID>()
        let ids = picks.map { splitContaining($0)?.id ?? $0 }.filter { seen.insert($0).inserted }
        let openID = splitContaining(open)?.id ?? open
        let m = PickedTabsPin.moves(picks: ids.map { ($0, isPinned($0)) }, openPinned: isPinned(openID))
        for id in m.order { if m.pin { pinTab(id) } else { unpinTab(id) } }
    }

    /// A pane pins and unpins its whole split.
    func togglePinned(_ id: UUID) {
        let id = splitContaining(id)?.id ?? id
        if isPinned(id) { unpinTab(id) } else { pinTab(id) }
    }

    /// Favorites belong to one space: the tab's own unless another is given.
    /// `index` is a place among the favorites container's children (#176: a tab dropped between tiles); nil appends.
    func addToFavorites(_ id: UUID, in spaceID: UUID? = nil, at index: Int? = nil) {
        // A pane brings its whole split: Arc's top apps hold a split as one tile (AppItem.childItems).
        let id = splitContaining(id)?.id ?? id
        guard let it = items[id], it.isTab || it.isSplit else { return }
        guard let space = spaces[spaceID ?? self.spaceID(ofItem: id) ?? focusedSpaceID], !isBlank(space: space.id) else { return }
        // A new favorite takes the tile color when every existing one shares it.
        let colors = Set(favoriteTabs(in: space).map { $0.tab?.tileColor })
        moveItem(id, to: space.favoritesContainerID, index: index)
        if colors.count == 1, let color = colors.first!, items[id]?.tab?.tileColor == nil { setTileColor(color, for: [id]) }
    }

    /// The favorites' own tabs, not the panes of favorite splits.
    func favoriteTabs(in space: Space) -> [SidebarItem] { children(of: space.favoritesContainerID).filter(\.isTab) }

    func setTileColor(_ hex: String?, for ids: [UUID]) {
        for id in ids {
            guard var it = items[id], var t = it.tab else { continue }
            t.tileColor = hex
            it.data = .tab(t)
            items[id] = it
        }
        touch()
    }

    func setCustomIcon(_ key: String?, for id: UUID) {
        guard var it = items[id], var t = it.tab else { return }
        t.customIconKey = key
        it.data = .tab(t)
        items[id] = it
        touch()
    }

    func removeFromFavorites(_ id: UUID) {
        let id = splitContaining(id)?.id ?? id
        // Arc's Remove Favorite (1.171, shared favorites): the favorite is gone, not pinned or archived.
        if profileList(ofItem: id) != nil {
            let tabs = items[id]?.isSplit == true ? children(of: id).filter(\.isTab).map(\.id) : [id]
            archiveTabs(tabs, reason: .manual)
            archive.removeAll { tabs.contains($0.id) }
            return
        }
        guard let space = spaceID(ofItem: id).flatMap({ spaces[$0] }) else { return }
        moveItem(id, to: space.pinnedContainerID, index: nil)
    }

    // MARK: Shared favorites (#154)

    /// Settings ▸ Tabs ▸ Share Favorites: Arc's favorites, one list per profile. On, each
    /// profile's spaces show its list, which takes in their own favorites (a page in two of them
    /// once); off, each space gets its own list again.
    func setFavoritesShared(_ on: Bool) {
        guard settings.sharedFavorites != on else { return }
        settings.sharedFavorites = on
        on ? shareFavorites() : unshareFavorites()
    }

    private func entries(_ container: UUID) -> [FavoritesSharing.Entry] {
        children(of: container).map { FavoritesSharing.Entry(id: $0.id, key: FavoritesSharing.key(of: $0, children: children(of: $0.id))) }
    }

    private func favoritesBySpace() -> [FavoritesSharing.SpaceFavorites] {
        orderedSpaces.map {
            FavoritesSharing.SpaceFavorites(spaceID: $0.id, profileID: $0.profileID, containerID: $0.favoritesContainerID,
                                            items: entries($0.favoritesContainerID))
        }
    }

    /// A profile's list, made empty when it has none (a space moving to a new profile).
    private func profileList(_ profileID: UUID?) -> UUID {
        if let l = profileFavorites.first(where: { $0.profileID == profileID }), items[l.containerID] != nil { return l.containerID }
        let c = SidebarItem.container(.favorites(spaceID: ContainerKind.sharedFavoritesSpaceID))
        items[c.id] = c
        profileFavorites.removeAll { $0.profileID == profileID }
        profileFavorites.append(ProfileFavorites(profileID: profileID, containerID: c.id))
        return c.id
    }

    private func isProfileList(_ container: UUID) -> Bool { profileFavorites.contains { $0.containerID == container } }

    /// Arc's Move to ▸ Profile on a favorite: it joins the end of that profile's list.
    func moveFavorite(_ id: UUID, toProfile profileID: UUID?) {
        let id = splitContaining(id)?.id ?? id
        guard let from = profileList(ofItem: id), from.profileID != profileID, profileID == nil || profile(profileID) != nil else { return }
        let previousAskProfiles = askProfileOwnership(of: items[id]?.isTab == true ? [id] : tabs(under: id).map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        reparent(id, to: profileList(profileID))
        touch()
    }

    /// Makes the sidebar match FavoritesSharing.share; nothing changes when it already does.
    private func shareFavorites() {
        let previousAskProfiles = askProfileOwnership(of: allTabs().filter { isFavorite($0.id) }.map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        profileFavorites.removeAll { items[$0.containerID] == nil }
        let lists = profileFavorites.map { FavoritesSharing.ProfileList($0, items: entries($0.containerID)) }
        let plan = FavoritesSharing.share(favoritesBySpace(), lists: lists)
        for c in plan.created { items[c] = SidebarItem.container(.favorites(spaceID: ContainerKind.sharedFavoritesSpaceID), id: c) }
        // Raw moves: a favorite keeps its home (moveItem would make the current page it).
        for m in plan.moves { reparent(m.item, to: m.container) }
        // A window that had a dropped duplicate open shows the kept one (a split's panes in order).
        var replaced: [UUID: UUID] = [:]
        // A copy's own name, icon or tile colour stays with the kept favorite (#1830), the first Space's first.
        for dup in plan.duplicateOrder {
            guard let kept = plan.duplicates[dup], let k = items[kept], let d = items[dup] else { continue }
            items[kept] = FavoritesSharing.merged(kept: k, dropped: d)
        }
        for (dup, kept) in plan.duplicates {
            replaced[dup] = kept
            let keptPanes = items[kept]?.children ?? []
            for (i, pane) in (items[dup]?.children ?? []).enumerated() { replaced[pane] = keptPanes.indices.contains(i) ? keptPanes[i] : kept }
            detach(dup)
            func drop(_ id: UUID) {
                for c in items[id]?.children ?? [] { drop(c) }
                items[id] = nil
            }
            drop(dup)
        }
        for c in plan.dropped { items[c] = nil }
        var changed = !plan.created.isEmpty || !plan.moves.isEmpty || !plan.duplicates.isEmpty || !plan.dropped.isEmpty
        profileFavorites = plan.lists
        for (sid, c) in plan.containers where spaces[sid]?.favoritesContainerID != c {
            spaces[sid]?.favoritesContainerID = c
            changed = true
        }
        if !replaced.isEmpty {
            var windows = prefs.windows
            for i in windows.indices {
                for (sid, tid) in windows[i].selectedTabPerSpace { if let r = replaced[tid] { windows[i].selectedTabPerSpace[sid] = r } }
            }
            prefs.windows = windows
            for w in shownTabs.keys { for (old, new) in replaced { shownTabs[w]?.replace(old, with: new) } }
        }
        if changed { touch() }
    }

    /// Each space showing a list gets one of its own: the first takes the favorites and their
    /// pages, the others copies. A list no space shows stays with its profile for next time.
    private func unshareFavorites() {
        let previousAskProfiles = askProfileOwnership(of: allTabs().filter { isFavorite($0.id) }.map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        let splits = FavoritesSharing.unshare(favoritesBySpace(), lists: profileFavorites)
        guard !splits.isEmpty else { return }
        var windows = prefs.windows
        var copied: [UUID: UUID] = [:]
        var own: [UUID: UUID] = [:]
        for s in splits {
            let c = SidebarItem.container(.favorites(spaceID: s.spaceID))
            items[c.id] = c
            own[s.spaceID] = c.id
        }
        // Copies first: the space that takes the favorites empties the list.
        for s in splits where !s.takes {
            var map: [UUID: UUID] = [:]
            for child in items[s.from]?.children ?? [] { copySubtree(child, into: own[s.spaceID]!, copies: &map) }
            // A favorite open in this space stays open: it is now this space's copy.
            for i in windows.indices {
                if let sel = windows[i].selectedTabPerSpace[s.spaceID], let copy = map[sel] { windows[i].selectedTabPerSpace[s.spaceID] = copy }
            }
            copied.merge(map) { a, _ in a }
        }
        for s in splits where s.takes {
            for child in items[s.from]?.children ?? [] { reparent(child, to: own[s.spaceID]!) }
        }
        for s in splits { spaces[s.spaceID]?.favoritesContainerID = own[s.spaceID]! }
        let emptied = Set(splits.map(\.from))
        for c in emptied { items[c] = nil }
        profileFavorites.removeAll { emptied.contains($0.containerID) }
        // A favorite left open in a space that changed profile now belongs to one space.
        for i in windows.indices {
            for (sid, tid) in windows[i].selectedTabPerSpace where items[tid] != nil && !isInSpace(tid, sid) && profileList(ofItem: tid) == nil {
                windows[i].selectedTabPerSpace[sid] = nil
            }
        }
        var p = prefs
        p.windows = windows
        // Each window has a copied folder open where it has its original open.
        p.changeFoldersEverywhere { f in for (old, new) in copied where f.expandedFolders.contains(old) { f.expandedFolders.insert(new) } }
        prefs = p
        touch()
    }

    private func reparent(_ id: UUID, to parent: UUID) {
        guard var it = items[id] else { return }
        detach(id)
        it.parentID = parent
        items[id] = it
        items[parent]?.children.append(id)
    }

    /// What to ask before the person moves these items to `sid` (CraCore ProfileMove, #2320): their pages, a folder's and a
    /// split's too, would load anew in its profile. nil when they stay in theirs, are there already, or can't go there.
    func profileMove(_ ids: [UUID], toSpace sid: UUID) -> ProfileMove? {
        guard let space = spaces[sid] else { return nil }
        var seen = Set<UUID>()
        let moving = ids.filter { !isInSpace($0, sid) && isIncognito(item: $0) == isIncognito(space: sid) }
            .flatMap { id in items[id]?.isTab == true ? [id] : tabs(under: id).map(\.id) }
            .filter { items[$0]?.isEmptyTab == false && seen.insert($0).inserted }
        return ProfileMove.question(moving: moving.map { .init(profile: profilePath(item: $0), inContainer: container(ofItem: $0) != nil) },
                                    to: space.title, on: profilePath(space: sid))
    }

    /// `following`: the window that goes along to `sid`.
    func moveTab(_ id: UUID, toSpace sid: UUID, following: UUID? = nil) {
        moveTabs([id], toSpace: sid, following: following)
    }

    /// Items of one space, in sidebar order, moved together (picked tabs dropped on a space):
    /// favorites and pinned tabs join the end of their section, Today tabs lead the new Today,
    /// each keeping its order. What the space already lists stays where it is, favorites it shares (#154) too.
    func moveTabs(_ ids: [UUID], toSpace sid: UUID, following: UUID? = nil) {
        let ids = SpaceDock.taken(ids.filter { items[$0] != nil }) { isInSpace($0, sid) }
        guard let space = spaces[sid], let first = ids.first else { return }
        let from = spaceID(ofItem: first)
        let moved = Set(ids + ids.flatMap { tabs(under: $0).map(\.id) })
        // Each window's Today list as it draws it, its own folders open or closed (#1664).
        let today = Dictionary(uniqueKeysWithValues: prefs.windows.map { w in
            (w.id, from.flatMap { spaces[$0] }.map { shownTabs(under: $0.todayContainerID, window: w.id) } ?? [])
        })
        let favorites = ids.filter { isFavorite($0) }
        let pinned = ids.filter { !isFavorite($0) && isPinned($0) }
        moveItems(favorites, to: space.favoritesContainerID, index: nil)
        moveItems(pinned, to: space.pinnedContainerID, index: nil)
        moveItems(ids.filter { !isFavorite($0) && !pinned.contains($0) }, to: space.todayContainerID, index: 0)
        // A container tab dragged or moved into a space on a profile keeps its container until the person answers that
        // space's question, which comes at once (SpaceContainerRule.arrival; Discussion #1749, Victor 16 Dec 2026).
        if moved.contains(where: { spaceID(ofItem: $0) == sid && SpaceContainerRule.arrival(
            container: container(ofItem: $0)?.id, spaceProfile: space.profileID, routed: false,
            containerProfile: container(ofItem: $0)?.profileID) == .asks }) {
            containerQuestionAsked.remove(sid)
            containerQuestionDue.insert(sid)
        }
        // The window that goes along leaves nothing selected in the old space (Arc 1.171, Move to
        // Today in <space>); another window that had it open there picks the next tab, as on close.
        guard let from, from != sid, spaceID(ofItem: first) == sid else { return }
        for w in prefs.windows {
            guard let sel = w.selectedTabPerSpace[from], moved.contains(sel) else { continue }
            let shown = today[w.id] ?? []
            let list = shown.contains(sel) ? shown.filter { $0 == sel || !moved.contains($0) } : []
            let next = w.id == following ? nil
                : closeSuccessor(of: sel, openedFrom: items[sel]?.tab?.referrerID, in: from, window: w.id, list: list)
            updateWindow(w.id) { $0.selectedTabPerSpace[from] = next }
            if let next, w.focusedSpaceID == from { noteShown(next, window: w.id) }
        }
    }

    /// Arc's command bar "Move to Today in <space>": the tab goes to that space and the
    /// window follows it there with the tab still selected. A pane brings its split along.
    @discardableResult
    func moveTabAndFollow(_ id: UUID, toSpace sid: UUID, window: UUID? = nil) -> Bool {
        let moving = splitContaining(id)?.id ?? id
        guard items[id]?.isTab == true, spaces[sid] != nil, spaceID(ofItem: moving) != sid else { return false }
        moveTab(moving, toSpace: sid, following: self.window(window).id)
        guard spaceID(ofItem: moving) == sid else { return false }
        selectTab(id, window: window)
        return true
    }

    /// The command bar's "Pin to <space> / <folder>" (FolderMoveTarget, #1040, Arc 1.174.3): the tab, or the split it's
    /// in, goes last into the folder. A folder in another space takes the window there with the tab still open.
    @discardableResult
    func moveTabToFolder(_ id: UUID, folder: UUID, window: UUID? = nil) -> Bool {
        guard items[id]?.isTab == true, let f = items[folder], f.isFolder, !f.isLiveFolder, let sid = spaceID(ofItem: folder) else { return false }
        let moving = splitContaining(id)?.id ?? id
        if spaceID(ofItem: moving) != sid {
            guard moveTabAndFollow(id, toSpace: sid, window: window) else { return false }
        }
        moveItem(moving, to: folder, index: nil)
        return items[moving]?.parentID == folder
    }

    /// The sidebar's Move to: the tab the window has open (or its split) takes the window
    /// along, as in Arc (#86); any other tab moves on its own.
    func moveTab(_ id: UUID, toSpace sid: UUID, window: UUID?) {
        if let open = selectedTabID(window: window), open == id || splitContaining(open)?.id == id {
            moveTabAndFollow(open, toSpace: sid, window: window)
        } else {
            moveTab(id, toSpace: sid)
        }
    }

    /// Air Traffic Control redirect routing (#868): moves a newly opened non-pinned tab to `sid`,
    /// following with `window` when it was in front while restoring `activeTabBeforeCreationID` in the
    /// originating space so switching back keeps the originating tab selected.
    func rerouteTab(_ id: UUID, toSpace sid: UUID, window: UUID?) {
        guard items[id]?.isTab == true, !isPinned(id), spaces[sid] != nil, !isStandalone(space: sid) else { return }
        let from = spaceID(ofItem: id)
        let previous = items[id]?.tab?.activeTabBeforeCreationID
        let (due, asked) = (containerQuestionDue.contains(sid), containerQuestionAsked.contains(sid))
        moveTab(id, toSpace: sid, window: window)
        // Its link takes the space's profile, unasked, as Toni asked (Discussion #1749): no question for it.
        if SpaceContainerRule.arrival(container: container(ofItem: id)?.id, spaceProfile: spaces[sid]?.profileID, routed: true,
                                      containerProfile: container(ofItem: id)?.profileID) == .takesProfile {
            setContainer(nil, forTabs: [id])
            if !due { containerQuestionDue.remove(sid) }
            if asked { containerQuestionAsked.insert(sid) }
        }
        guard let from, from != sid, let previous, items[previous]?.isTab == true, isInSpace(previous, from) else { return }
        let w = self.window(window).id
        if prefs.windows.first(where: { $0.id == w })?.selectedTabPerSpace[from] == nil {
            updateWindow(w) { $0.selectedTabPerSpace[from] = previous }
            touch()
        }
    }

    // MARK: Folders

    @discardableResult
    func createFolder(named name: String, in parent: UUID, index: Int? = nil, open: Bool = true) -> SidebarItem {
        var folder = SidebarItem.folder(name, parent: parent)
        folder.parentID = parent
        items[folder.id] = folder
        var p = items[parent]!
        p.children.insert(folder.id, at: min(index ?? p.children.count, p.children.count))
        // A ⌘-click group that gets a folder inside it is the person's, and stays (LinkGroupFolder.taking).
        items[parent] = LinkGroupFolder.taking(folder, into: p)
        // New, it is open (or closed, imported) in every window alike: none has opened or closed it yet.
        if open { changeFoldersEverywhere { $0.expandedFolders.insert(folder.id) } }
        // A collapsed pinned list would hide the new folder (and its rename field).
        if case .pinned(let sid)? = rootContainer(of: parent) { prefs.collapsedPinnedSpaces.remove(sid) }
        touch()
        return folder
    }

    /// The icon picked in a group's Change Icon… on Open folders on cards, in Today or Pinned (GroupIcon): a favicon cache
    /// key saved only when set, nil for its first tab's logo again. A live folder keeps its own glyph and takes none,
    /// and so does a Tidy Tabs group, whose menu has no Change Icon….
    func setGroupIcon(_ key: String?, for id: UUID) {
        chooseGroupIcon(key.map { .picked($0) } ?? .logo, for: id)
    }

    /// A pick in a group's Change Icon… on cards (GroupIcon.choose, #1426): an icon, Arc's folder, or its first tab's
    /// logo again. Returns the picked icon's key it replaced, for the favicon cache to delete.
    @discardableResult
    func chooseGroupIcon(_ choice: GroupIcon.Choice, for id: UUID) -> String? {
        guard var it = items[id], it.isFolder, !it.isLiveFolder, !it.isTabGroup else { return nil }
        let before = it
        let dropped = GroupIcon.choose(choice, on: &it)
        guard it.groupIconKey != before.groupIconKey || it.groupShowsFolder != before.groupShowsFolder else { return nil }
        items[id] = it
        touch()
        return dropped
    }

    /// Where New Group in `group`'s menu puts its group on Open folders on cards (GroupNesting.newGroup(inside:)): nil
    /// with cards off, and in a Tidy Tabs group, a live folder or a group in favorites.
    func newGroupPlace(inside group: UUID) -> GroupNesting.Place? {
        guard settings.folderCards, let sid = spaceID(ofItem: group) else { return nil }
        let titles = Set(items.values.compactMap { $0.isFolder && spaceID(ofItem: $0.id) == sid ? $0.title : nil })
        return GroupNesting.newGroup(inside: group, item: { self.items[$0] }, folderTitles: titles)
    }

    /// Dia's New Group in a group's menu, on Open folders on cards: an empty group named Group N at the group's top,
    /// open, where Arc's New Folder Inside puts a folder, in Today too. Each closed group around it opens, so its row is
    /// there for the name to be typed. It is a plain folder, so it stays. Returns the new group.
    @discardableResult
    func newGroup(inside group: UUID) -> UUID? {
        guard let place = newGroupPlace(inside: group) else { return nil }
        let made = createFolder(named: place.name, in: place.parent, index: place.index)
        for f in folderChain(of: made.id) where !isExpanded(f) { setExpanded(f, true) }
        return made.id
    }

    /// Drop a tab onto another: both go into a new folder at the target's
    /// place. Folders only live in pinned sections, so a Today target puts
    /// the folder at the end of its space's pinned list. Without a name it is New Folder, New Group on cards
    /// (TabGroupEdits.newName).
    @discardableResult
    func createFolder(combining targetID: UUID, with tabID: UUID, named name: String? = nil) -> SidebarItem? {
        createFolder(combining: targetID, with: [tabID], named: name)
    }

    @discardableResult
    func createFolder(combining targetID: UUID, with tabIDs: [UUID], named name: String? = nil) -> SidebarItem? {
        let tabIDs = tabIDs.filter { $0 != targetID && items[$0]?.isTab == true }
        guard !tabIDs.isEmpty, items[targetID]?.isTab == true,
              let parent = items[targetID]?.parentID, let sid = spaceID(ofItem: targetID), let space = spaces[sid] else { return nil }
        guard liveFolder(containing: parent) == nil else { return nil }
        let inPinned = rootContainer(of: targetID) == .pinned(spaceID: sid)
        let folder = createFolder(named: name ?? TabGroupEdits.newName(cards: settings.folderCards),
                                  in: inPinned ? parent : space.pinnedContainerID,
                                  index: inPinned ? items[parent]?.children.firstIndex(of: targetID) : nil)
        moveItems([targetID] + tabIDs, to: folder.id, index: nil)
        return items[folder.id]
    }

    func setFolderIcon(_ style: FolderIconStyle?, for id: UUID) {
        guard var it = items[id], it.isFolder else { return }
        it.folderIcon = style
        items[id] = it
        touch()
    }

    func setTabColor(_ color: GroupColor?, for id: UUID) {
        guard var item = items[id], item.isTab, item.tabColor != color else { return }
        item.tabColor = color
        items[id] = item
        touch()
        rememberCustomColor(color)
    }

    /// Open folders on cards: a group's own color, as a click on its swatches leaves it (GroupColor.clicked); nil
    /// removes it, so the group inherits the nearest group around it that has one, or has none (GroupColor.drawn).
    func setGroupColor(_ color: GroupColor?, for id: UUID) {
        guard var it = items[id], it.isFolder, it.groupColor != color else { return }
        it.groupColor = color
        items[id] = it
        touch()
    }

    /// The extension that made the group with chrome.tabs.group (EngineTabGroups), whose icon it shows on cards (GroupIcon).
    func setGroupMaker(_ extensionID: String?, for id: UUID) {
        guard var it = items[id], it.isFolder, it.groupMaker != extensionID else { return }
        it.groupMaker = extensionID
        items[id] = it
        touch()
    }

    /// The ring's picker on Open folders on cards: `color` picked there is the folder's own, as a click on a swatch leaves
    /// it, and a custom color goes first under the picker's Recent (GroupColor.recents). nil, a second click on the
    /// folder's own color under Recent, removes it and leaves Recent as it is. A tab takes none, and Recent stays.
    func pickGroupColor(_ color: GroupColor?, for id: UUID) {
        guard items[id]?.isFolder == true else { return }
        setGroupColor(color, for: id)
        rememberCustomColor(color)
    }

    private func rememberCustomColor(_ color: GroupColor?) {
        guard let color else { return }
        let recents = GroupColor.recents(settings.recentGroupColors, adding: color)
        if recents != settings.recentGroupColors { settings.recentGroupColors = recents }
    }

    func setFolderSymbol(_ symbol: FolderSymbol?, for id: UUID) {
        setFolderIconPick(symbol.map(FolderIconPick.arc), for: id)
    }

    /// Change Icon… on a folder: one of Arc's glyphs or any SF Symbol (the picker's search), nil to remove it.
    func setFolderIconPick(_ pick: FolderIconPick?, for id: UUID) {
        guard var item = items[id], item.isFolder, !item.isLiveFolder, !item.isTabGroup,
              item.folderIconPick != pick else { return }
        item.folderIconPick = pick
        items[id] = item
        touch()
    }

    /// Inside Folder | Replace Folder under a folder's picker (More folder icons, FolderIconLook): whether its icon takes
    /// the glyph's place. Saved only when on.
    func setFolderIconReplaces(_ on: Bool, for id: UUID) {
        guard var item = items[id], item.isFolder, !item.isLiveFolder, !item.isTabGroup,
              (item.folderIconReplaces == true) != on else { return }
        item.folderIconReplaces = on ? true : nil
        items[id] = item
        touch()
    }

    /// A new folder at the top of the space's pinned list holding these tabs. Without a name it is New Folder, New Group
    /// on cards (TabGroupEdits.newName).
    @discardableResult
    func createFolder(with tabIDs: [UUID], named name: String? = nil) -> SidebarItem {
        let folder = createFolder(named: name ?? TabGroupEdits.newName(cards: settings.folderCards),
                                  in: focusedSpace.pinnedContainerID, index: 0)
        moveItems(tabIDs, to: folder.id, index: nil)
        return items[folder.id] ?? folder
    }

    /// Delete Folder archives the folder's tabs. ⇧⌘T then brings the folder back in its place first and its tabs one per
    /// press, as Arc 1.176.1 does, and ⌘Z all at once (keepClosedGroup, ReopenClosedGroup.next). `closing` is a group's ✕,
    /// Close or ⌘W on cards (TabGroupEdits.closesWhole): it writes a header ✕'s record, so one ⇧⌘T brings the group back
    /// whole with its tabs.
    func deleteFolder(_ id: UUID, closing: Bool = false) {
        guard let f = items[id], f.isFolder else { return }
        // A live folder's tabs are the service's items, not the user's: they go with it.
        if f.isLiveFolder {
            removeLiveTree(id)
            touch()
            return
        }
        keepClosedGroup(id, deleting: !closing)
        archiveTabs(tabs(under: id).map(\.id), reason: .manual)
        // Nested folders left behind (now empty) go too.
        for c in children(of: id) where c.isFolder { deleteFolder(c.id) }
        for c in children(of: id) where c.isSplit { items[c.id] = nil }
        detach(id)
        items[id] = nil
        forgetClosedPinnedTab(id)
        touch()
    }

    // MARK: Groups a person makes (Open folders on cards)

    /// Where New Group with Tab on `tab` puts its group (TabGroupEdits.newGroup): nil with cards off, in an incognito or
    /// Blank Window space, as a ⌘-click group is, and wherever a group can't go.
    func newGroupPlace(with tab: UUID) -> TabGroupEdits.NewGroup? {
        guard settings.folderCards, let sid = spaceID(ofItem: tab), !isIncognito(space: sid), !isBlank(space: sid) else { return nil }
        let titles = Set(items.values.compactMap { $0.isFolder && spaceID(ofItem: $0.id) == sid ? $0.title : nil })
        return TabGroupEdits.newGroup(with: tab, item: { self.items[$0] }, folderTitles: titles)
    }

    /// Dia's New Group with Tab: a group named Group N in the tab's place, open, holding the tab, or for a pane its whole
    /// split, as one row (#1338). It is a plain folder, not a ⌘-click group, so it stays with one tab. A closed group around
    /// it opens, so its row is there for the name to be typed. Returns the new group.
    @discardableResult
    func newGroup(with tab: UUID) -> UUID? {
        guard let place = newGroupPlace(with: tab) else { return nil }
        return makeGroup(at: place, holding: [LinkGroupFolder.row(of: tab, item: { self.items[$0] })])
    }

    /// New Group with Tab's and New Group with N Tabs' group at `place`, open, holding `tabs` in their order; a closed group
    /// around it opens. ⌘Z right after takes it back (undoNewGroup), so what the tabs' lists were is kept first.
    private func makeGroup(at place: TabGroupEdits.NewGroup, holding tabs: [UUID]) -> UUID {
        let before = TabGroupEdits.beforeGroup(of: tabs, item: { self.items[$0] }, isOpen: { self.isExpanded($0) })
        // createFolder opens a collapsed Pinned for the name field; ⌘Z collapses it again.
        let collapsed = spaceID(ofItem: place.parent).flatMap { sid in
            rootContainer(of: place.parent) == .pinned(spaceID: sid) && isPinnedCollapsed(sid) ? sid : nil
        }
        let group = createFolder(named: place.name, in: place.parent, index: place.index)
        moveItems(tabs, to: group.id, index: nil)
        for f in folderChain(of: group.id) where !isExpanded(f) { setExpanded(f, true) }
        lastMadeGroup = TabGroupEdits.made(group.id, before: before, item: { self.items[$0] }).map { ($0, clock.now, collapsed) }
        return group.id
    }

    /// The group ⌘Z would take back, for ⌘Z typed in its name field (TabGroupEdits.undoesFromNameField).
    var groupToUndo: UUID? { lastMadeGroup?.made.group }

    /// ⌘Z right after New Group with Tab or New Group with N Tabs, on Open folders on cards: the group goes, and each tab
    /// goes back to its place in its list as it was (TabGroupEdits.unmade), the groups around it open or closed as before.
    /// Not once anything else changed those lists, and not while a Peek closed since waits, which ⌘Z brings back first.
    func undoNewGroup(peek: ReopenClosedTab.ClosedPeek? = nil) -> Bool {
        guard settings.folderCards, let last = lastMadeGroup, (peek?.closedAt).map({ $0.isAtOrBefore(last.at) }) ?? true else { return false }
        lastMadeGroup = nil
        guard let back = TabGroupEdits.unmade(last.made, item: { self.items[$0] }) else { return false }
        let group = last.made.group
        for (id, it) in back { items[id] = it }
        items[group] = nil
        var p = prefs
        p.changeFoldersEverywhere { $0.forget(group) }
        if let sid = last.collapsedPinned { p.collapsedPinnedSpaces.insert(sid) }
        if p != prefs { prefs = p }
        for f in last.made.before.items where f.isFolder && items[f.id] != nil {
            let open = last.made.before.open.contains(f.id)
            if isExpanded(f.id) != open { setExpanded(f.id, open) }
        }
        touch()
        return true
    }

    /// Where New Group with N Tabs puts its group for tabs picked with ⌘/⇧-click (TabGroupEdits.newGroup(with:)): nil
    /// with cards off, and in an incognito or Blank Window space, as for New Group with Tab.
    func newGroupPlace(with picks: [UUID]) -> TabGroupEdits.NewGroup? {
        guard settings.folderCards, let sid = picks.first.flatMap({ spaceID(ofItem: $0) }), !isIncognito(space: sid),
              !isBlank(space: sid) else { return nil }
        let titles = Set(items.values.compactMap { $0.isFolder && spaceID(ofItem: $0.id) == sid ? $0.title : nil })
        return TabGroupEdits.newGroup(with: picks, item: { self.items[$0] }, folderTitles: titles)
    }

    /// On Open folders on cards, New Group with N Tabs on tabs picked with ⌘/⇧-click, `picks` in sidebar order: a group
    /// named Group N in the place of the first pick in Today, or in Pinned when every pick is pinned, open, holding the
    /// picks in their order. With cards off New Folder puts a folder at the top of Pinned (createFolder(with:)). The group
    /// is a plain folder, so it stays, and a closed group around it opens, so its row is there for the name to be typed.
    /// Returns the new group.
    @discardableResult
    func newGroup(with picks: [UUID]) -> UUID? {
        guard let place = newGroupPlace(with: picks) else { return nil }
        return makeGroup(at: place, holding: picks)
    }

    /// Where New Group puts its empty group in the space `sid`, where Arc's New Folder is (TabGroupEdits.newGroup(inToday:)):
    /// nil with cards off, and in an incognito or Blank Window space, as for New Group with Tab.
    func newGroupPlace(inSpace sid: UUID) -> TabGroupEdits.NewGroup? {
        guard settings.folderCards, let space = spaces[sid], !isIncognito(space: sid), !isBlank(space: sid) else { return nil }
        let titles = Set(items.values.compactMap { $0.isFolder && spaceID(ofItem: $0.id) == sid ? $0.title : nil })
        return TabGroupEdits.newGroup(inToday: space.todayContainerID, folderTitles: titles)
    }

    /// On Open folders on cards, New Group in the + menu, the Tabs menu, a space's menu and the command bar: an empty group
    /// named Group N at the top of the space's Today, open, for its name to be typed. With cards off New Folder puts a
    /// folder at the end of Pinned (newFolder(inSpace:)). It is a plain folder, so it stays. Returns the new group.
    @discardableResult
    func newGroup(inSpace sid: UUID) -> UUID? {
        guard let place = newGroupPlace(inSpace: sid) else { return nil }
        return createFolder(named: place.name, in: place.parent, index: place.index).id
    }

    /// Arc's New Folder with cards off, from the menu bar's Tabs menu, the command bar, the + menu and a space's menu: an
    /// empty folder named New Folder at the end of the space's Pinned, or its top with "New folders at the top", open,
    /// for its name to be typed (TabGroupEdits.newFolderIndex, #1649). A collapsed Pinned opens for it. Returns the new
    /// folder.
    @discardableResult
    func newFolder(inSpace sid: UUID) -> SidebarItem? {
        guard let space = spaces[sid], let pinned = items[space.pinnedContainerID] else { return nil }
        return createFolder(named: TabGroupEdits.newName(cards: false), in: pinned.id,
                            index: TabGroupEdits.newFolderIndex(inPinnedOf: pinned.children.count, atTop: settings.newFoldersAtTop))
    }

    /// Dia's Separate Tabs in a group's menu: what the group holds stays where it is, loose in the group's place and in
    /// its order, and the group goes, as Arc's Remove header does to a Tidy Tabs group. One save for the whole group.
    func separateTabs(_ id: UUID) {
        guard let g = items[id], g.isFolder, !g.isLiveFolder else { return }
        if g.isTabGroup {
            removeGroupHeader(id)
            return
        }
        guard let p = g.parentID, var parent = items[p], let at = parent.children.firstIndex(of: id) else { return }
        parent.children.replaceSubrange(at...at, with: g.children)
        items[p] = parent
        for c in g.children { items[c]?.parentID = p }
        items[id] = nil
        // Its open or closed state and the tab it kept in sight closed go with it: that tab is in sight loose.
        var after = prefs
        after.changeFoldersEverywhere { $0.forget(id) }
        if after != prefs { prefs = after }
        touch()
    }

    /// Dia's Pin in a group's menu: the group goes to the top of Pinned with what it holds, each tab's page its pinned
    /// page, as when a tab is pinned on its own. A ⌘-click group pinned is the person's from then on, so it stays with one
    /// tab. A Tidy Tabs group lives in Today, so Pin makes a pinned folder of it, as Arc's Create Folder on its header
    /// does. Nil with cards off, for a group pinned already, and in a Blank Window, which has no Pinned. Returns the
    /// pinned group.
    @discardableResult
    func pinGroup(_ id: UUID) -> UUID? {
        guard settings.folderCards, let g = items[id], g.isFolder, !g.isLiveFolder, !isPinned(id), let sid = spaceID(ofItem: id),
              let space = spaces[sid], !isBlank(space: sid) else { return nil }
        if g.isTabGroup { return folderFromGroup(id)?.id }
        moveItem(id, to: space.pinnedContainerID, index: 0)
        guard isPinned(id) else { return nil }
        let pinnedTabs = tabs(under: id)
        for tab in pinnedTabs {
            guard var it = items[tab.id], var t = it.tab else { continue }
            t.makeCurrentPageHome()
            it.data = .tab(t)
            items[tab.id] = it
        }
        items[id]?.linkGroup = nil
        touch()
        if !isIncognito(space: sid) { for tab in pinnedTabs where tab.title == nil { tabPinned(tab.id) } }
        return id
    }

    /// Dia's Unpin in a pinned group's menu: the group goes to the top of Today with what it holds, a group still
    /// (TabGroupEdits.unpacksIntoToday). Nothing with cards off, where a folder moved into Today unpacks.
    func unpinGroup(_ id: UUID) {
        guard settings.folderCards, let g = items[id], g.isFolder, !g.isLiveFolder, isPinned(id),
              let space = spaceID(ofItem: id).flatMap({ spaces[$0] }) else { return }
        moveItem(id, to: space.todayContainerID, index: 0)
    }

    /// Dia's Duplicate in a group's menu: a copy of the group and of what it holds right below it (TabGroupEdits.duplicate),
    /// each group in it open or closed as its original, in one save. `copyIcon` copies the picture of a group's icon to
    /// its copy's key (FaviconCache.copyCustomIcon) before the copy shows. Returns the copy.
    @discardableResult
    func duplicateGroup(_ id: UUID, window: UUID? = nil, copyIcon: (_ key: String, _ copy: String) -> Void = { _, _ in }) -> UUID? {
        guard let parent = items[id]?.parentID, let at = items[parent]?.children.firstIndex(of: id),
              let copy = TabGroupEdits.duplicate(id, item: { self.items[$0] }, opener: selectedTabID(window: window), now: clock.now)
        else { return nil }
        for (own, original) in copy.icons { copyIcon(original, own) }
        for c in copy.items { items[c.id] = c }
        items[parent]?.children.insert(copy.group, at: at + 1)
        // In each window the copy is open where its original is.
        let cards = settings.folderCards
        changeFoldersEverywhere { f in
            for (made, original) in copy.originals where items[made]?.isFolder == true
                && f.isExpanded(original, tabGroup: items[original]?.isTabGroup == true, cards: cards) {
                f.expandedFolders.insert(made)
            }
        }
        touch()
        return copy.group
    }

    /// The group or folder Dia's New Tab in Group (⌥⌘T) opens a tab at the end of, for the open `tab` (TabGroupEdits.group),
    /// cards on or off.
    func groupForNewTab(of tab: UUID) -> UUID? {
        TabGroupEdits.group(of: tab, item: { self.items[$0] })
    }

    /// The group File ▸ Close Group closes, for the open `tab` (TabGroupEdits.groupToClose).
    func groupToClose(with tab: UUID) -> UUID? {
        TabGroupEdits.groupToClose(with: tab, cards: settings.folderCards, item: { self.items[$0] })
    }

    /// The groups Dia's Move to Group ▸ lists for `tab`: its space's, in sidebar order (TabGroupEdits.moveTargets).
    func groupsToMoveTo(_ tab: UUID) -> [UUID] {
        guard let space = spaceID(ofItem: tab).flatMap({ spaces[$0] }) else { return [] }
        return TabGroupEdits.moveTargets(in: [space.pinnedContainerID, space.todayContainerID], item: { self.items[$0] })
    }

    /// Move to Group ▸: the tab goes to the group's end, and a closed group keeps it in sight while it is the open tab, as
    /// a closed folder keeps an open tab dropped on it.
    func moveTabToGroup(_ tab: UUID, group: UUID) {
        moveItem(tab, to: group, index: nil)
        peekOpenTabs(in: [tab])
    }

    // Rows read their own expansion, collapse and selection through these. They depend on
    // the item's signal, not on `prefs`, which changes on every tab switch and window move;
    // `notifyItemReaders` signals the items whose state actually changed.

    /// Arc's tab group is always open: it has a header, not a folder's disclosure (Arc's TabGroupHeaderCellView). On
    /// Settings ▸ Tabs ▸ "Open folders on cards" it opens and closes as a folder does (#1093, TabGroupCards).
    func isExpanded(_ id: UUID, window: UUID? = nil) -> Bool {
        folders(window).isExpanded(id, tabGroup: items[id]?.isTabGroup == true, cards: settings.folderCards)
    }

    /// Window `window`'s folders (#1664; the window in use when nil), read past `prefs` as the rows read their items.
    private func folders(_ window: UUID? = nil) -> FolderState { untrackedWindow(window).folders }

    /// Opens or closes folders in window `window` only (the window in use when nil), as in Arc (#1664).
    private func changeFolders(_ window: UUID? = nil, _ change: (inout FolderState) -> Void) {
        var p = prefs
        p.changeFolders(in: untrackedWindow(window).id, change)
        if p != prefs { prefs = p }
    }

    /// Changes the folders of every window: a folder made, copied or gone.
    private func changeFoldersEverywhere(_ change: (inout FolderState) -> Void) {
        var p = prefs
        p.changeFoldersEverywhere(change)
        if p != prefs { prefs = p }
    }

    /// The tabs a closed folder lists under itself (FolderPeek), in sidebar order.
    func peekedTabs(in folder: UUID, window: UUID? = nil) -> [SidebarItem] {
        items.observe(folder)
        let peeks = folders(window).peekedFolders
        guard peeks[folder] != nil else { return [] }
        let inside = tabs(under: folder)
        let listed = Set(FolderPeek.listed(in: folder, peeks: peeks, tabsInside: inside.map(\.id)))
        return inside.filter { listed.contains($0.id) }
    }

    /// The tabs a window showed before the one it shows now, newest first.
    func recentlyShownTabs(window: UUID) -> [UUID] { shownTabs[window]?.newestFirst ?? [] }

    /// The tabs a container shows as rows, top to bottom: an open folder's, a closed folder's
    /// peeked ones, one pane per split (its focused one). Arc hands a close over to the row
    /// above or below among these, never to a tab hidden in a closed folder (#105). With "Show
    /// loaded tabs in closed folders" on, a closed folder's loaded tabs are rows too (#1031):
    /// the same FolderPeek.shown as the sidebar, `hasPage` being its awake tabs.
    func shownTabs(under id: UUID, window: UUID? = nil) -> [UUID] {
        children(of: id).flatMap { c -> [UUID] in
            if c.isTab { return [c.id] }
            if c.isSplit { return [focusedPane(of: c)].compactMap { $0 } }
            guard c.isFolder else { return [] }
            if isExpanded(c.id, window: window) { return shownTabs(under: c.id, window: window) }
            return FolderPeek.shown(peeked: peekedTabs(in: c.id, window: window).map(\.id), showsLoaded: settings.showLoadedTabsInClosedFolders,
                                    isLoaded: hasPage) { tabs(under: c.id).map(\.id) }
        }
    }

    /// The folders an item sits in, outermost first (SidebarRowPicks.acted, #1972).
    func folderChain(of id: UUID) -> [UUID] {
        var out: [UUID] = []
        var p = items[id]?.parentID
        while let pid = p, let parent = items[pid] {
            if parent.isFolder { out.insert(pid, at: 0) }
            p = parent.parentID
        }
        return out
    }

    /// The open tab of the window's focused space: what `isSelected` compares with, worked out once for a
    /// whole list (#618). It observes no item; the list reads every item it shows anyway.
    func openTabID(window: UUID?) -> UUID? { Self.openTab(in: untrackedWindow(window), firstSpace: spaceOrder.first) }

    /// Whether `id` is the open tab of the window's focused space, or of `space`.
    func isSelected(_ id: UUID, inSpace space: UUID? = nil, window: UUID?) -> Bool {
        items.observe(id)
        let w = untrackedWindow(window)
        if let space { return w.selectedTabPerSpace[space] == id }
        return Self.openTab(in: w, firstSpace: spaceOrder.first) == id
    }

    private func untrackedWindow(_ id: UUID?) -> WindowSession {
        let windows = _prefs.windows
        return windows.first { $0.id == (id ?? activeWindowID) } ?? windows.first { $0.id == activeWindowID } ?? windows[0]
    }

    private static func openTab(in w: WindowSession, firstSpace: UUID?) -> UUID? {
        (w.focusedSpaceID ?? firstSpace).flatMap { w.selectedTabPerSpace[$0] }
    }

    private func notifyItemReaders(of old: WindowPrefs) {
        for id in old.collapsedPinnedSpaces.symmetricDifference(prefs.collapsedPinnedSpaces) { items.notify(id) }
        for id in old.favoritesEmptyStateDismissed.symmetricDifference(prefs.favoritesEmptyStateDismissed) { items.notify(id) }
        let first = spaceOrder.first
        for w in prefs.windows {
            let was = old.windows.first { $0.id == w.id }
            var changed: Set<UUID?> = []
            let before = was.flatMap { Self.openTab(in: $0, firstSpace: first) }, now = Self.openTab(in: w, firstSpace: first)
            if before != now { changed.formUnion([before, now]) }
            let oldPicks = was?.selectedTabPerSpace ?? [:]
            for space in Set(oldPicks.keys).union(w.selectedTabPerSpace.keys) where oldPicks[space] != w.selectedTabPerSpace[space] {
                changed.formUnion([oldPicks[space], w.selectedTabPerSpace[space]])
            }
            for case let id? in changed { items.notify(id) }
            // Its folders opened, closed or keeping other tabs in sight (#1664).
            if let was { for id in w.folders.changed(from: was.folders) { items.notify(id) } }
        }
    }

    /// Opens or closes a folder in window `window` (the window in use when nil) only, as in Arc (#1664).
    func setExpanded(_ id: UUID, _ expanded: Bool, window: UUID? = nil) {
        let w = untrackedWindow(window).id
        // Open, it shows everything; closed again, only the window's open tab stays in sight (Arc).
        let open = selectedTabID(window: w).flatMap { folderChain(of: $0).contains(id) ? $0 : nil }
        let tabGroup = items[id]?.isTabGroup == true
        changeFolders(w) {
            $0.setExpanded(id, expanded, tabGroup: tabGroup)
            $0.peekedFolders = FolderPeek.expanding(id, expanded, openTabInside: open, peeks: $0.peekedFolders)
        }
    }

    /// Closes again a folder a drag opened in window `window` (SidebarSpring).
    func closeAgain(_ opened: SidebarSpring.Opened, window: UUID) {
        guard let item = items[opened.folder] else { return }
        var p = prefs
        p.closeAgain(opened, in: window, tabGroup: item.isTabGroup, openTab: selectedTabID(window: window),
                     tabsInside: tabs(under: opened.folder).map(\.id))
        if p != prefs { prefs = p }
    }

    /// Arc's Collapse All Folders / Expand All Folders: every folder in the space, nested ones too. On Open folders on
    /// cards a Tidy Tabs group is one of them (#1093).
    func setAllFoldersExpanded(_ expanded: Bool, inSpace sid: UUID, window: UUID? = nil) {
        guard let space = spaces[sid] else { return }
        let cards = settings.folderCards
        var folders: [UUID] = []
        func walk(_ id: UUID) {
            for c in children(of: id) where c.isFolder && (!c.isTabGroup || cards) { folders.append(c.id); walk(c.id) }
        }
        walk(space.pinnedContainerID)
        walk(space.todayContainerID)
        for f in folders { setExpanded(f, expanded, window: window) }
    }

    /// Arc's Reveal Tab in Sidebar (⌃Space): open the folders the tab sits in, and its space's
    /// pinned section when that is collapsed and the tab is in it.
    func revealInSidebar(_ id: UUID, window: UUID? = nil) {
        for f in folderChain(of: id) where !isExpanded(f, window: window) { setExpanded(f, true, window: window) }
        if isPinned(id), let sid = spaceID(ofItem: id), isPinnedCollapsed(sid) { togglePinnedCollapsed(sid) }
    }

    /// Arc's spacesWithCollapsedPinnedSections: clicking the space name hides its pinned tabs.
    /// Collapsed under the space's header, and the header showing (SpaceHeaderVisibility.pinnedCollapsed, #1715).
    func isPinnedCollapsed(_ spaceID: UUID) -> Bool {
        items.observe(spaceID)
        return SpaceHeaderVisibility(settings, spaceCount: spaceOrder.count)
            .pinnedCollapsed(stored: _prefs.collapsedPinnedSpaces.contains(spaceID), standalone: isStandalone(space: spaceID))
    }

    /// Whether Collapse Pinned Tabs can act on the space: not while its header is hidden (#1715).
    func canCollapsePinned(_ spaceID: UUID) -> Bool {
        SpaceHeaderVisibility(settings, spaceCount: spaceOrder.count).canCollapsePinned(standalone: isStandalone(space: spaceID))
    }

    func togglePinnedCollapsed(_ spaceID: UUID) {
        // With the header hidden the pinned tabs show whatever is stored: a collapse now would only wait, unseen (#1715).
        guard canCollapsePinned(spaceID) else { return }
        for w in droppedOpen.keys { droppedOpen[w]?[spaceID] = nil }
        guard prefs.collapsedPinnedSpaces.remove(spaceID) == nil else { return }
        prefs.collapsedPinnedSpaces.insert(spaceID)
        // Collapsed, each window keeps only its open tab's row in sight, as a closed folder does.
        for w in prefs.windows {
            let open = w.selectedTabPerSpace[spaceID].flatMap { pinnedRow(of: $0, in: spaceID) }
            pinnedPeeks[w.id, default: [:]][spaceID] = PinnedPeek.collapsing(openPinnedRow: open)
        }
    }

    /// Arc's topAppsEmptyStateDismissedForProfiles: the × on the empty Favorites card closes it
    /// for that set of favorites, for good.
    func isFavoritesEmptyStateDismissed(_ favoritesID: UUID) -> Bool {
        items.observe(favoritesID)
        return _prefs.favoritesEmptyStateDismissed.contains(favoritesID)
    }

    func dismissFavoritesEmptyState(_ favoritesID: UUID) {
        prefs.favoritesEmptyStateDismissed.insert(favoritesID)
    }

    // MARK: Live folders

    var liveFolders: [SidebarItem] { items.values.filter(\.isLiveFolder) }

    struct LiveRequestContext: Equatable {
        var plugin: LiveFolderPluginConfiguration?
        var source: LiveFolderSource
        var serverURL: String?
        var profile: String
        var attributes: GitHubLiveFilter.Attributes
        var version: UUID?
    }

    func liveRequestContext(_ id: UUID) -> LiveRequestContext? {
        guard let live = items[id]?.liveFolder else { return nil }
        return LiveRequestContext(plugin: live.plugin.map { config in
            LiveFolderPluginConfiguration(id: config.id, settings: config.settings, filters: config.filters,
                                          state: config.state, sessionOrigins: config.sessionOrigins)
        }, source: live.source, serverURL: live.serverURL,
                                  profile: profileDirectoryName(item: id), attributes: live.filter.attributes,
                                  version: liveFolderVersions[id])
    }

    private func liveFolderRoots(under id: UUID) -> [SidebarItem] {
        guard let item = items[id] else { return [] }
        if item.isLiveFolder { return [item] }
        return children(of: id).flatMap { liveFolderRoots(under: $0.id) }
    }

    private func invalidateLiveFolder(_ id: UUID) {
        liveFolderVersions[id] = UUID()
        for tab in tabs(under: id) where tab.tab.map({ t in t.liveItemURL.map { !LiveItemPage.shows(t.url, item: $0) } ?? true }) == true {
            if let sid = spaceID(ofItem: id), let today = spaces[sid]?.todayContainerID { moveItem(tab.id, to: today, index: nil) }
        }
        for child in items[id]?.children ?? [] { removeLiveTree(child) }
        updateLiveFolder(id) {
            $0.hiddenItems = []
            $0.lastFetch = nil
            $0.lastError = nil
            $0.ssoOrganizations = []
            $0.enterprise = nil
            $0.plugin?.snapshot = nil
            $0.plugin?.state = [:]
        }
        liveFolderChanged(id)
    }

    func liveFolder(containing id: UUID) -> SidebarItem? {
        var current: UUID? = id
        for _ in 0..<64 {
            guard let key = current, let item = items[key] else { return nil }
            if item.isLiveFolder { return item }
            current = item.parentID
        }
        return nil
    }

    /// The space's live folder for a source (Dia: one Pull Requests folder per space).
    /// Walks only the space's own lists, so a view that asks depends on those items alone.
    func liveFolder(_ source: LiveFolderSource, inSpace sid: UUID, serverURL: String? = nil) -> SidebarItem? {
        guard let space = spaces[sid] else { return nil }
        let server = serverURL.flatMap(GitLabLiveClient.serverURL)
        func find(under id: UUID) -> SidebarItem? {
            for c in children(of: id) where c.isFolder || c.isSplit {
                if let live = c.liveFolder, live.source == source,
                   serverURL == nil || (server != nil && live.serverURL.flatMap(GitLabLiveClient.serverURL) == server) { return c }
                if let found = find(under: c.id) { return found }
            }
            return nil
        }
        for root in [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID] {
            if let found = find(under: root) { return found }
        }
        return nil
    }

    func updateLiveFolder(_ id: UUID, _ change: (inout LiveFolderData) -> Void) {
        guard var live = items[id]?.liveFolder else { return }
        let previous = live
        let previousFilters = live.plugin?.filters
        let previousSettings = live.plugin?.settings
        change(&live)
        if live.plugin?.snapshotFilters == nil, live.plugin?.filters != previousFilters {
            live.plugin?.snapshotFilters = previousFilters
        }
        if live.plugin?.snapshotSettings == nil, live.plugin?.settings != previousSettings {
            live.plugin?.snapshotSettings = previousSettings
        }
        guard live != previous else { return }
        items[id]?.liveFolder = live
        touch()
    }

    @discardableResult
    func createPluginFolder(_ configuration: LiveFolderPluginConfiguration, title: String, inSpace sid: UUID, legacySource: String? = nil) -> SidebarItem? {
        if let existing = liveFolders.first(where: { isInSpace($0.id, sid) && $0.liveFolder?.plugin?.id == configuration.id &&
            $0.liveFolder?.plugin?.settings == configuration.settings }) { return existing }
        guard let space = spaces[sid], !isStandalone(space: sid) else { return nil }
        let folder = createFolder(named: title, in: space.pinnedContainerID, index: 0)
        var live = LiveFolderData()
        live.plugin = configuration
        live.source = legacySource.flatMap(LiveFolderSource.init(rawValue:)) ?? .plugin
        items[folder.id]?.liveFolder = live
        touch()
        return items[folder.id]
    }

    func liveRepositories(_ id: UUID, fetched: [String]? = nil) -> [String] {
        guard let live = items[id]?.liveFolder else { return [] }
        let known = fetched ?? live.plugin?.snapshot?.items.compactMap(\.group)
            ?? children(of: id).compactMap { $0.tab?.liveItemURL.flatMap(live.repository) }
        var repositories: [String: String] = [:]
        for repository in known + live.filter.hiddenRepositories where repositories[repository.lowercased()] == nil {
            repositories[repository.lowercased()] = repository
        }
        return repositories.values.sorted { $0.lowercased() < $1.lowercased() }
    }

    private func removeLiveTree(_ id: UUID) {
        for child in items[id]?.children ?? [] { removeLiveTree(child) }
        detach(id)
        items[id] = nil
        forgetClosedPinnedTab(id)
        changeFoldersEverywhere { $0.forget(id) }
    }

    func applyPluginResults(_ snapshot: LiveFolderPluginSnapshot, to folderID: UUID, context: LiveRequestContext? = nil) {
        if let context, liveRequestContext(folderID) != context { return }
        guard var folder = items[folderID], var live = folder.liveFolder else { return }
        let hidden = Set(live.hiddenItems)
        let filtersChanged = live.plugin.map { config in
            (config.snapshotFilters.map { Set($0) != Set(config.filters) } ?? false)
                || (config.snapshotSettings.map { $0 != config.settings } ?? false)
        } ?? false
        let wanted = snapshot.items.filter { !hidden.contains($0.url) && !live.filter.isRepositoryHidden($0.group ?? "") }
        let groups = Dictionary(uniqueKeysWithValues: (live.plugin?.snapshot?.items ?? []).map { ($0.url, $0.group ?? "") })
        var existing: [String: UUID] = [:]
        for c in children(of: folderID) { if let u = c.tab?.liveItemURL { existing[u] = c.id } }
        let firstFill = live.lastFetch == nil || (live.lastError != nil && existing.isEmpty)
        let previousFolder = folder
        var itemsChanged = false
        var order: [UUID] = []
        for pr in wanted {
            let subtitle = pr.subtitle
            if let id = existing.removeValue(forKey: pr.url) ?? adoptablePluginTab(url: pr.url, folderID: folderID),
               let was = items[id], var t = was.tab {
                var it = was
                if it.parentID != folderID {
                    detach(id)
                    it.parentID = folderID
                    t.savedURL = pr.url
                }
                t.savedTitle = pr.title
                t.liveItemURL = pr.url
                t.liveSubtitle = subtitle
                t.liveGoneAt = nil
                it.data = .tab(t)
                if it != was {
                    items[id] = it
                    itemsChanged = true
                }
                order.append(id)
            } else {
                var tab = SidebarItem.tab(pr.url, title: pr.title, parent: folderID)
                var t = TabData(url: pr.url, title: pr.title)
                t.liveItemURL = pr.url
                t.liveSubtitle = subtitle
                tab.data = .tab(t)
                tab.isUnread = !firstFill
                tab.createdAt = pr.createdAt ?? clock.now
                items[tab.id] = tab
                itemsChanged = true
                order.append(tab.id)
            }
        }
        let preserved = Set(snapshot.preservedGroups.map { $0.lowercased() })
        for id in existing.values {
            guard var it = items[id], var t = it.tab else { continue }
            let preservesGroup = t.liveItemURL.flatMap { groups[$0] }.map { preserved.contains($0.lowercased()) } ?? false
            let hiddenGroup = t.liveItemURL.flatMap { groups[$0] }.map { live.filter.isRepositoryHidden($0) } ?? false
            if hiddenGroup || (filtersChanged && !preservesGroup) {
                if let url = t.liveItemURL, LiveItemPage.shows(t.url, item: url) {
                    removeLiveTree(id)
                    itemsChanged = true
                    for window in prefs.windows where window.selectedTabPerSpace.values.contains(id) {
                        updateWindow(window.id) { $0.selectedTabPerSpace = $0.selectedTabPerSpace.filter { $0.value != id } }
                    }
                } else if t.liveGoneAt != nil {
                    t.liveGoneAt = nil
                    it.data = .tab(t)
                    items[id] = it
                    itemsChanged = true
                }
                continue
            }
            guard t.liveGoneAt == nil else { continue }
            if let url = t.liveItemURL, let group = groups[url], preserved.contains(group.lowercased()) { continue }
            t.liveGoneAt = clock.now
            it.data = .tab(t)
            items[id] = it
            itemsChanged = true
        }
        folder = items[folderID] ?? folder
        folder.children = order + folder.children.filter { !order.contains($0) && items[$0] != nil }
        let previousLive = live
        live.lastFetch = clock.now
        live.lastError = nil
        var cached = snapshot
        let incoming = Set(snapshot.items.map(\.url))
        let retained = Set(folder.children.compactMap { items[$0]?.tab?.liveItemURL })
        cached.items += (live.plugin?.snapshot?.items ?? []).filter { !incoming.contains($0.url) && retained.contains($0.url) }
        live.plugin?.snapshot = cached
        if let state = snapshot.state { live.plugin?.state = state }
        let currentFilters = live.plugin?.filters
        let currentSettings = live.plugin?.settings
        live.plugin?.snapshotFilters = currentFilters
        live.plugin?.snapshotSettings = currentSettings
        var comparedLive = live
        comparedLive.lastFetch = previousLive.lastFetch
        let liveChanged = comparedLive != previousLive || folder.children != previousFolder.children
        folder.liveFolder = live
        items[folderID] = folder
        if itemsChanged || liveChanged { touch() }
    }

    private func adoptablePluginTab(url: String, folderID: UUID) -> UUID? {
        guard let sid = spaceID(ofItem: folderID), let space = spaces[sid] else { return nil }
        return children(of: space.todayContainerID).first { $0.tab?.url == url }?.id
    }

    /// Live tabs whose pull request left the results longer than `age` ago go; one open in a
    /// window stays until it isn't.
    func expireLiveItems(olderThan age: TimeInterval) {
        let expired = goneLiveItems.filter { clock.now.timeIntervalSince($0.goneAt) >= age }
        for item in expired where items[item.id] != nil {
            detach(item.id)
            items[item.id] = nil
        }
        if !expired.isEmpty { touch() }
    }

    /// When the first of the live tabs waiting to go left the results; nil when none waits.
    var firstGoneLiveItem: Date? { goneLiveItems.map(\.goneAt).min() }

    private var goneLiveItems: [(id: UUID, goneAt: Date)] {
        let folders = liveFolders
        guard !folders.isEmpty else { return [] }
        let open = Set(prefs.windows.flatMap { $0.selectedTabPerSpace.values })
        return folders.flatMap { tabs(under: $0.id) }.compactMap { c in
            guard !open.contains(c.id), let tab = c.tab, let goneAt = tab.liveGoneAt, let item = tab.liveItemURL,
                  LiveItemPage.shows(tab.url, item: item) else { return nil }
            return (c.id, goneAt)
        }
    }

    func applyLiveFailure(_ error: LiveFolderError, to folderID: UUID, context: LiveRequestContext? = nil) {
        if let context, liveRequestContext(folderID) != context { return }
        updateLiveFolder(folderID) {
            $0.lastFetch = clock.now
            $0.lastError = error
        }
    }

    /// Remembers a tab leaving its live folder so the next refresh doesn't bring it back;
    /// the tab itself becomes an ordinary one.
    private func hideLiveItem(_ id: UUID, in folderID: UUID) {
        guard var it = items[id], var t = it.tab, let url = t.liveItemURL, var live = items[folderID]?.liveFolder else { return }
        if !live.hiddenItems.contains(url) { live.hiddenItems.append(url) }
        // Arc keeps a short list; old pull requests are long closed.
        if live.hiddenItems.count > 200 { live.hiddenItems.removeFirst(live.hiddenItems.count - 200) }
        items[folderID]?.liveFolder = live
        t.liveItemURL = nil
        t.liveSubtitle = nil
        it.data = .tab(t)
        items[id] = it
    }

    /// One tab to the Archive: its row's ✕, ⌘W, its menu. A ⌘-click group it leaves at one tab goes as before, and ⇧⌘T and
    /// ⌘Z then build it again in its place with both tabs (ReopenClosedGroup.goingWith). An empty or incognito tab leaves
    /// nothing in the Archive for them to take, so no record.
    func archiveTab(_ id: UUID, reason: ArchiveReason) {
        let going = ReopenClosedGroup.goingWith(id, item: { self.items[$0] },
                                                isOpen: { self.folders().isRecordedExpanded($0, tabGroup: false) })
        if archiveOne(id, reason: reason, followSidebarOrder: reason == .manual && settings.followSidebarOrderOnClose) {
            touch()
        }
        if let going, archive.first?.id == id { closedGroups.keep(going) }
    }

    /// ⌘W on a Today tab, or Archive Tab in its menu on cards, which shows ⌘W's key (MainWindowController.closeTab): the
    /// tab goes as archiveTab sends it. On Open folders on cards the groups whose last tab it was go too, as Close removes
    /// a group, as in Dia (TabGroupEdits.goneWithCommandW). The outermost group that goes holds the others, so its ✕
    /// record, read before the tab goes, lets one ⇧⌘T bring back all of them with the tab (TabGroupEdits.closesWhole).
    func archiveTabClosedWithCommandW(_ id: UUID) {
        let emptied = settings.folderCards ? TabGroupEdits.goneWithCommandW(id, item: { self.items[$0] }) : []
        if let outer = emptied.last { keepClosedGroup(outer) }
        archiveTab(id, reason: .manual)
        for group in emptied where items[group] != nil { deleteFolder(group, closing: true) }
    }

    /// Archives `ids` in order, as archiveTab one by one would, with one save and one change for the
    /// lot. Clear Today, auto-archive, deleting a space and Archive Tabs Above/Below archive thousands
    /// at 5,000 tabs; a full touch() per tab (the document copied, empty groups pruned, a save) made
    /// them quadratic (#614).
    func archiveTabs<S: Sequence>(_ ids: S, reason: ArchiveReason, clearBatchID: UUID? = nil) where S.Element == UUID {
        var archived = false
        for id in ids { archived = archiveOne(id, reason: reason, clearBatchID: clearBatchID) || archived }
        if archived { touch() }
    }

    /// One tab out to the archive, without the touch() that saves: archiveTabs does that once.
    private func archiveOne(_ id: UUID, reason: ArchiveReason, clearBatchID: UUID? = nil, followSidebarOrder: Bool = false) -> Bool {
        guard let it = items[id], it.isTab else { return false }
        // ⌘Z now brings this tab back, not the tidy or the new group before it (Arc's undo stack).
        lastTidy = nil
        lastMadeGroup = nil
        let sid = spaceID(ofItem: id)
        // Each window and space that has it open, every space sharing it for a favorite.
        let shownIn = spaceIDs(ofItem: id)
        let selectedIn = prefs.windows.flatMap { w in shownIn.filter { w.selectedTabPerSpace[$0] == id }.map { (w.id, $0) } }
        let pinned = isPinned(id)
        let split = splitContaining(id)
        let folder = it.parentID.flatMap { items[$0]?.isFolder == true ? $0 : nil }
        // Its place in its folder, or right in Today or Pinned: ⇧⌘T puts it back there. Arc 1.176.0 does so in Today;
        // Pinned follows the same rule, not measured in Arc.
        let home = sid.flatMap { spaces[$0] }.map { pinned ? $0.pinnedContainerID : $0.todayContainerID }
        let index = it.parentID.flatMap { p in p == folder || p == home ? items[p]?.children.firstIndex(of: id) : nil }
        // The Today list a close successor is picked from, as each window draws it (#1664): walked only for a tab some
        // window has selected (#614).
        var lists: [UUID: [UUID]] = [:]
        for (w, _) in selectedIn where !pinned && lists[w] == nil {
            lists[w] = sid.flatMap { spaces[$0] }.map { shownTabs(under: $0.todayContainerID, window: w) } ?? []
        }
        // Closed out of a live folder: the item stays out (Arc: hiddenItems). The archive keeps
        // the live copy so ⇧⌘T can put it back.
        if let folder, let live = liveFolder(containing: folder) {
            hideLiveItem(id, in: live.id)
        }
        detach(id)
        items[id] = nil
        forgetClosedPinnedTab(id)
        // Empty panes never had a page and incognito pages leave no trace: nothing for the Library. An incognito tab is
        // kept in memory for its window's ⇧⌘T only, as Arc and Chrome do (#1369).
        if !it.isEmptyTab, isIncognito(space: sid) {
            closedIncognito.closed(ArchivedItem(archivedAt: clock.now, reason: reason, sourceSpaceID: sid, wasPinned: pinned, item: it,
                                                sourceFolderID: folder, sourceIndex: index, clearBatchID: clearBatchID))
        } else if !it.isEmptyTab {
            archiveInFront(ArchivedItem(archivedAt: clock.now, reason: reason, sourceSpaceID: sid, wasPinned: pinned, item: it,
                                        sourceFolderID: folder, sourceIndex: index,
                                        sourceProfile: sid.map { CommandBarProfileScope.key(profileID(space: $0)) }, clearBatchID: clearBatchID))
            if !settings.reopenClosedTabKeepsSelection || selectedIn.contains(where: { w, space in focusedSpaceID(window: w) == space }) {
                closedWhileUnselected.remove(id)
            } else {
                closedWhileUnselected.insert(id)
            }
        }
        if !selectedIn.isEmpty {
            for (w, sid) in selectedIn {
                // Closing a pane keeps the split on screen: focus a neighbour pane. The split
                // still goes back to the tab shown before it (Arc): the closed pane is skipped.
                let list = lists[w] ?? []
                let follow = followSidebarOrder && split == nil && focusedSpaceID(window: w) == sid
                let next = split.flatMap { s in items[s.id]?.children.first { items[$0]?.isTab == true } }
                    ?? (follow ? CloseSuccessor.inSidebarOrder(closing: id, list: list, prefer: settings.sidebarCloseDirection) : nil)
                    ?? closeSuccessor(of: id, openedFrom: it.tab?.referrerID, in: sid, window: w, list: list)
                updateWindow(w) { $0.selectedTabPerSpace[sid] = next }
                guard focusedSpaceID(window: w) == sid else { continue }
                if let next { noteShown(next, window: w) }
            }
        }
        if let split { collapseSplitIfNeeded(split.id) }
        return true
    }

    /// The tab shown once the selected `id` closes in window `w`: for a Today tab the first tab a link in it opened, else
    /// `openedFrom`, the tab whose link opened it; then the newest tab the window showed before that is still open with
    /// its page in `sid` (#1443), else for a Today tab a neighbour from `list`, the space's Today tabs while `id` is still
    /// among them (empty for a pinned tab).
    private func closeSuccessor(of id: UUID, openedFrom: UUID?, in sid: UUID, window w: UUID, list: [UUID]) -> UUID? {
        let opened = items.values.filter { $0.tab?.referrerID == id }.sorted { $0.createdAt < $1.createdAt }.map(\.id)
        return CloseSuccessor.next(closing: id, opened: opened, openedFrom: openedFrom, shownBefore: shownTabs[w]?.newestFirst ?? [],
                                   counts: { canGoBack(to: $0, in: sid) }, list: list)
    }

    /// A tab a close in space `sid` can go back to: still a tab there, loaded, and not a Favorite closed with ⌘W.
    private func canGoBack(to id: UUID, in sid: UUID) -> Bool {
        items[id]?.isTab == true && isInSpace(id, sid) && isOpenToGoBackTo(id)
    }

    /// A tab a close can go back to: loaded, and not a Favorite closed with ⌘W, whose page runs on (#740, #870).
    private func isOpenToGoBackTo(_ id: UUID) -> Bool {
        CloseSuccessor.counts(hasPage: hasPage(id), closedWithCmdW: favoritesClosedWithCmdW.contains(id))
    }

    /// A Favorite ⌘W deselected while selected (#740, #804): the tab to show instead, walking back through the tabs the
    /// window showed before, so repeated ⌘W goes F3 → F2 → F1 as in Arc, not back and forth (#870). Call it after the
    /// Favorite's panes are in `favoritesClosedWithCmdW`.
    func closeSuccessor(ofDeselectedFavorite id: UUID, window w: UUID) -> UUID? {
        guard let sid = spaceID(ofItem: id, window: w) else { return nil }
        return CloseSuccessor.afterDeselectedFavorite(closing: id, isSplit: splitContaining(id) != nil,
                                                      shownBefore: shownTabs[w]?.newestFirst ?? []) { canGoBack(to: $0, in: sid) }
    }

    /// The open tab unloaded with Unload Tab (TabUnload): the tab to show instead, walking back through the tabs the window
    /// showed before to the newest one in the same space that is still loaded, if any.
    func unloadSuccessor(of id: UUID, window w: UUID) -> UUID? {
        guard let sid = spaceID(ofItem: id, window: w) else { return nil }
        return TabUnload.successor(unloading: paneTabIDs(for: id), shownBefore: shownTabs[w]?.newestFirst ?? []) {
            canGoBack(to: $0, in: sid)
        }
    }

    /// A pinned tab, favorite or pinned split closed (unloaded) while selected: the tab to show
    /// instead, walking back through the tabs the window showed before (#1443), if any.
    func closeSuccessor(ofPinned id: UUID, window w: UUID) -> UUID? {
        guard let sid = spaceID(ofItem: id, window: w) else { return nil }
        return CloseSuccessor.afterPinned(closing: id, isSplit: splitContaining(id) != nil, shownBefore: shownTabs[w]?.newestFirst ?? []) {
            canGoBack(to: $0, in: sid)
        }
    }

    /// The Archive with another Mac's merged in, through CloudKit (ArchiveSync, #2166).
    func takeSyncedArchive(_ merged: [ArchivedItem]) {
        secondaryLoad?.archiveReplaced = true
        if merged != archive { archive = merged }
    }

    /// `inPlace` is ⇧⌘T's: a tab closed right in Today goes back at its place there, as Arc 1.176.0's Restore Last
    /// Closed Tab puts it, and a pinned tab at its place in Pinned by the same rule (not measured in Arc). A tab in a
    /// folder goes back at its place in the folder either way. ⇧⌘T and ⌘Z (`undo`) on a tab of a group that its ✕ or
    /// Delete Folder closed bring back what ReopenClosedGroup.next decides: after a ✕ the group with its tabs, after Delete
    /// Folder its folders first and nil, `id` still in the Archive. ⇧⌘T and ⌘Z on a tab of one ⌘W on picked tabs bring back
    /// every pick still in the Archive, each at its place, and open the one that was in front at the ⌘W; the window picks
    /// them again (takeReopenedPicks, ReopenClosedPicks).
    /// `into` is the space Air Traffic Control names for the page (the Library's Restore, #2320): in Today there, unless it
    /// was closed in that space, where it goes back as ever.
    @discardableResult
    func restoreArchived(_ id: UUID, select: Bool = true, inPlace: Bool = false, undo: Bool = false, into routed: UUID? = nil) -> SidebarItem? {
        if secondaryLoad != nil, !archive.contains(where: { $0.id == id }) { waitForSecondaryLoad() }
        guard let idx = archive.firstIndex(where: { $0.id == id }) else { return nil }
        // The newest first, so that each finds the list as it left it. Any other restore of a pick ends its record, as for
        // a group below. The tab in front was closed while selected, so it opens with "Reopen tabs without switching to
        // them" on too.
        if let back = closedPicks.reopening(id, inPlace: inPlace, archived: archive.map(\.id)) {
            let selects = select || back.opens != id
            for t in back.tabs { restoreArchived(t, select: selects && t == back.opens, inPlace: true, undo: undo) }
            reopenedPicks = back.picked
            return items[id]
        }
        let closedIn = archive[idx].sourceSpaceID
        let sid = routed.flatMap { spaces[$0] != nil && !isIncognito(space: $0) ? $0 : nil }
            ?? closedIn.flatMap { spaces[$0] != nil ? $0 : nil } ?? focusedSpaceID
        if sid == routed, sid != closedIn { archive[idx].wasPinned = false }
        let space = spaces[sid]!
        // Any other restore of one of its tabs ends a closed group's record: the Library and the command bar bring the tab
        // back alone, as before.
        let inArchive = Set(archive.map(\.id))
        if case let (back, open)? = closedGroups.reopening(id, inPlace: inPlace, undo: undo, today: space.todayContainerID,
                                                           pinned: space.pinnedContainerID, item: { self.items[$0] },
                                                           inSpace: { self.isInSpace($0, sid) }, inArchive: { inArchive.contains($0) }) {
            putBack(back, open: open, selected: select ? id : nil)
            if select, back.rows[id] != nil { selectTab(id) } else { touch() }
            return items[id]
        }
        let entry = archive.remove(at: idx)
        secondaryLoad?.archiveRemovedIDs.insert(id)
        closedWhileUnselected.remove(id)
        return putBackClosed(entry, in: sid, select: select, inPlace: inPlace)
    }

    /// Puts a closed tab back in space `sid`: restoreArchived's for the Archive, reopenLastClosed's for an incognito
    /// window (#1369). `window` is the one it is selected in, the active one when nil.
    @discardableResult
    private func putBackClosed(_ entry: ArchivedItem, in sid: UUID, select: Bool, inPlace: Bool, window: UUID? = nil) -> SidebarItem {
        let space = spaces[sid]!
        var it = entry.item
        // Back into the folder it was closed from, if that's still in the space.
        let folder = entry.sourceFolderID.flatMap { items[$0]?.isFolder == true && spaceID(ofItem: $0) == sid ? $0 : nil }
        let parent = folder ?? (entry.wasPinned ? space.pinnedContainerID : space.todayContainerID)
        if let folder, let url = it.tab?.liveItemURL, items[folder]?.isLiveFolder == true {
            updateLiveFolder(folder) { $0.hiddenItems.removeAll { $0 == url } }
        } else if var t = it.tab, t.liveItemURL != nil {
            t.liveItemURL = nil
            t.liveSubtitle = nil
            t.liveGoneAt = nil
            it.data = .tab(t)
        }
        // Back unselected (the Library's Restore, #1129): it came back now, so auto-archive counts from now, as for a
        // background tab opened now; selected, noteShown stamps it.
        if !select, var t = it.tab { t.timeLastActiveAt = clock.now; it.data = .tab(t) }
        it.parentID = parent
        it.children = []
        it.isUnread = false
        items[it.id] = it
        var p = items[parent]!
        // At its place in its folder, or for ⇧⌘T right in Today or Pinned when it was closed from this space's. The Library
        // and the command bar put it at the top of Today or the end of Pinned: Arc 1.176.0's View Archive puts it at the top.
        let place: Int? = folder != nil ? entry.sourceIndex ?? 0
            : inPlace && entry.sourceFolderID == nil && entry.sourceSpaceID == sid ? entry.sourceIndex : nil
        let index = place.map { min(max(0, $0), p.children.count) } ?? (entry.wasPinned ? p.children.count : 0)
        p.children.insert(it.id, at: index)
        items[parent] = p
        if select { selectTab(it.id, window: window) } else { touch() }
        return it
    }

    /// A group's header ✕ (SpaceListView.closeTabGroup) or Delete Folder (`deleting`) is about to archive the tabs of `id`:
    /// what ⇧⌘T and ⌘Z need to build it again, read before the first tab goes. The ✕ closes the tabs one at a time, each
    /// page asked first, so the group is still whole only now. A tab that never reaches the Archive (an empty one, an
    /// incognito one) leaves the record unused.
    func keepClosedGroup(_ id: UUID, deleting: Bool = false) {
        guard let closed = ReopenClosedGroup.closing(id, deleting: deleting, item: { self.items[$0] }, isOpen: { folder in
            self.folders().isRecordedExpanded(folder, tabGroup: self.items[folder]?.isTabGroup == true)
        }) else { return }
        closedGroups.keep(closed)
    }

    /// One ⌘W is about to send the picked tabs `ids` to the Archive (MainWindowController.closeCurrentTab), `front` the tab in
    /// front: one ⇧⌘T or ⌘Z then brings back all of them, each at its place, as in Dia, with `front` in front again
    /// (ReopenClosedPicks). A tab that never reaches the Archive (an empty one, an incognito one) is left out then.
    func keepClosedPicks(_ ids: [UUID], front: UUID?) { closedPicks.keep(ids, front: front) }

    /// The tabs that the last ⇧⌘T or ⌘Z brought back from one ⌘W on picks, for the window to pick them again, so a second
    /// ⌘W closes them together again (ReopenClosedPicks.Reopened.picked); empty after any other reopen. Reading it empties
    /// it.
    func takeReopenedPicks() -> Set<UUID> {
        defer { reopenedPicks = [] }
        return reopenedPicks
    }

    /// A page's "Leave site?" Cancel kept tab `id` open (MainWindowController.askPagesBeforeClosing): a header's ✕ that was
    /// closing it did not close its group, so ⇧⌘T no longer builds that group again (ReopenClosedGroup.Records.canceled),
    /// and a ⌘W on picks did not close it, so ⇧⌘T brings back the others without it (ReopenClosedPicks.Records.canceled).
    func closeCanceled(_ id: UUID) {
        closedGroups.canceled(id)
        closedPicks.canceled(id)
    }

    /// Puts back what ReopenClosedGroup.next gives for a closed group: its folders and splits, open or closed as they were
    /// (`open`), each tab in `back.rows` from the Archive or from where the group left it loose, and the group in its
    /// place. The tabs that come back unselected count from now for auto-archive, as restoreArchived's does (#1129); the
    /// one `selected` is stamped by noteShown.
    private func putBack(_ back: ReopenClosedGroup.Reopened, open: Set<UUID>, selected: UUID?) {
        var archived: [UUID: SidebarItem] = [:]
        for e in archive where back.rows[e.id] != nil { archived[e.id] = e.item }
        if !archived.isEmpty { archive.removeAll { back.rows[$0.id] != nil } }
        for (id, parent) in back.rows {
            guard var it = archived[id] else {
                // The row a ⌘-click group left loose in its place when it went with its tab (ReopenClosedGroup.goingWith).
                if items[id] != nil { detach(id); items[id]?.parentID = parent }
                continue
            }
            if id != selected, var t = it.tab { t.timeLastActiveAt = clock.now; it.data = .tab(t) }
            it.parentID = parent
            it.children = []
            it.isUnread = false
            items[id] = it
        }
        for g in back.frames { items[g.id] = g }
        if var p = items[back.parent] {
            p.children.insert(contentsOf: back.top, at: min(back.index, p.children.count))
            items[back.parent] = p
        }
        // Back in every window as it was: it left every window's folders when it went.
        changeFoldersEverywhere { f in for g in back.frames where g.isFolder { f.setExpanded(g.id, open.contains(g.id), tabGroup: g.isTabGroup) } }
    }

    @discardableResult
    func reopenLastArchived() -> SidebarItem? {
        waitForSecondaryLoad()
        guard let last = archive.first(where: { !isLocked(archived: $0) }) else { return nil }
        return restoreArchived(last.id, inPlace: true)
    }

    func recordClosedPinnedTab(
        _ id: UUID,
        url: String? = nil,
        title: String? = nil,
        paneStates: [ReopenClosedTab.PaneState] = [],
        at date: Date? = nil
    ) {
        lastTidy = nil
        lastMadeGroup = nil
        closedPinnedTabs.removeAll { $0.id == id }
        closedPinnedTabs.insert(
            ReopenClosedTab.ClosedPinnedTab(id: id, url: url, title: title, paneStates: paneStates, closedAt: date ?? clock.now),
            at: 0
        )
        if closedPinnedTabs.count > 50 { closedPinnedTabs.removeLast(closedPinnedTabs.count - 50) }
    }

    /// ⌘W or the minus on pinned tab `id` (Close and Keep Pinned): every pane of its split goes
    /// back to its pinned page. When it was the open tab, the pages the panes were on go on the
    /// stack ⇧⌘T takes from, so they come back where they were and not at home (#566). Returns
    /// the panes, for the windows to unload.
    @discardableResult
    func closePinnedTab(_ id: UUID, wasOpen: Bool) -> [UUID] {
        let panes = paneTabIDs(for: id)
        let pages = panes.map { p in ReopenClosedTab.PaneState(id: p, url: items[p]?.tab?.url, title: items[p]?.tab?.savedTitle) }
        for p in panes { _ = resetPinnedTab(p) }
        if wasOpen {
            let page = pages.first { $0.id == id } ?? pages.first
            recordClosedPinnedTab(id, url: page?.url, title: page?.title, paneStates: pages)
        }
        return panes
    }

    func forgetClosedPinnedTab(_ id: UUID) {
        closedPinnedTabs.removeAll { $0.id == id }
    }

    // MARK: Remove Favorite and ⌘Z (#806)

    /// The favorite Remove Favorite took off last, as it was: ⌘Z puts it back (Arc's undo).
    private struct RemovedFavorite {
        var id: UUID
        /// The favorite and, for a split, its panes.
        var items: [SidebarItem]
        var container: UUID
        var index: Int
        var removedAt: Date
        /// Window → the favorite's tab it had selected.
        var selected: [UUID: UUID]
    }

    /// Arc's Remove Favorite: a shared favorite is deleted; a space's own goes to the archive, where
    /// Library can bring it back. Either way ⌘Z puts it back where it was (#806).
    func removeFavorite(_ id: UUID) {
        let id = splitContaining(id)?.id ?? id
        guard isFavorite(id), let it = items[id], let container = it.parentID,
              let index = items[container]?.children.firstIndex(of: id) else { return }
        var subtree: [SidebarItem] = []
        func walk(_ i: UUID) {
            guard let x = items[i] else { return }
            subtree.append(x)
            x.children.forEach(walk)
        }
        walk(id)
        let tabs = subtree.filter(\.isTab).map(\.id)
        var selected: [UUID: UUID] = [:]
        for w in prefs.windows {
            if let t = w.selectedTabPerSpace.values.first(where: tabs.contains) { selected[w.id] = t }
        }
        if profileList(ofItem: id) != nil { removeFromFavorites(id) } else { archiveTabs(tabs, reason: .manual) }
        lastMadeGroup = nil
        lastRemovedFavorite = RemovedFavorite(id: id, items: subtree, container: container, index: index,
                                              removedAt: clock.now, selected: selected)
    }

    /// The removal ⌘Z can still undo: none once the favorite is back (Library, sync) or its list went.
    private var undoableRemovedFavorite: RemovedFavorite? {
        guard let r = lastRemovedFavorite, items[r.container] != nil, !isLocked(item: r.container), r.items.allSatisfy({ items[$0.id] == nil }) else { return nil }
        return r
    }

    /// ⌘Z after Remove Favorite, when nothing was closed since (that comes back first, as in Arc's
    /// undo): the favorite goes back in its place in the favorites, with its colour, icon and panes,
    /// and out of the archive. Window `windowID` shows it again if it had it open.
    func undoRemoveFavorite(in windowID: UUID? = nil, peek: ReopenClosedTab.ClosedPeek? = nil) -> Bool {
        guard let r = undoableRemovedFavorite else {
            lastRemovedFavorite = nil
            return false
        }
        let w = self.window(windowID).id
        let here = focusedSpaceID(window: w)
        // "Reopen tabs from this Space only" (#601): a favorite another space lists waits for it.
        if settings.reopenClosedTabCurrentSpaceOnly, spaces[here]?.favoritesContainerID != r.container { return false }
        let decision = ReopenClosedTab.next(
            closedPinned: closedPinnedTabs, closedPeek: peek,
            archived: archive.filter { $0.reopensAsLastClosed && !isLocked(archived: $0) }.map { ReopenClosedTab.ArchivedTab(id: $0.id, archivedAt: $0.archivedAt) },
            isPinnedTabAvailable: { [weak self] id in self?.isPinned(id) == true && self?.isLocked(item: id) == false },
            isTabSelected: { [weak self] id in id == self?.selectedTabID(window: w) },
            isInCurrentSpace: closedInSpace(here),
            removedFavorite: ReopenClosedTab.RemovedFavorite(id: r.id, removedAt: r.removedAt))
        guard decision?.restoration == .favorite(r.id) else { return false }
        lastRemovedFavorite = nil
        let ids = Set(r.items.map(\.id))
        archive.removeAll { ids.contains($0.id) }
        for var it in r.items {
            if it.id == r.id { it.parentID = r.container }
            items[it.id] = it
        }
        if var c = items[r.container] {
            c.children.insert(r.id, at: min(r.index, c.children.count))
            items[r.container] = c
        }
        if let t = r.selected[w] { selectTab(t, window: w) } else { touch() }
        return true
    }

    /// ⇧⌘T reopens a tab; ⌘Z can also undo a whole Clear or bring back a deleted folder with its tabs.
    @discardableResult
    func reopenLastClosed(in windowID: UUID? = nil, peek: ReopenClosedTab.ClosedPeek? = nil,
                          undo: Bool = false) -> ReopenClosedTab.Restoration? {
        let w = self.window(windowID).id
        reopenedPicks = []
        // An incognito window brings back what was closed in it, and only that (#1369).
        let here = focusedSpaceID(window: w)
        if isIncognito(space: here) {
            guard let entry = closedIncognito.reopen(in: here) else { return nil }
            if undo, let batch = entry.clearBatchID {
                putBackClear([entry] + closedIncognito.remainingClearBatch(batch, in: here), window: w)
            } else {
                putBackClosed(entry, in: here, select: true, inPlace: true, window: w)
            }
            return .archived(entry.id)
        }
        waitForSecondaryLoad()
        let currentSelected = selectedTabID(window: w)
        // #601, not in Arc: only what was closed in the window's space, which ⇧⌘T then stays in.
        // An archived tab counts by the space it was closed from; a pinned tab or a Peek's tab by
        // the space that lists it now (a shared favorite is in every space on its profile).
        let isInCurrentSpace = closedInSpace(focusedSpaceID(window: w))
        guard let decision = ReopenClosedTab.next(
            closedPinned: closedPinnedTabs,
            closedPeek: peek,
            archived: archive.filter { $0.reopensAsLastClosed && !isLocked(archived: $0) }.map { ReopenClosedTab.ArchivedTab(id: $0.id, archivedAt: $0.archivedAt) },
            isPinnedTabAvailable: { [weak self] id in
                guard let self else { return false }
                return items[id] != nil && isPinned(id) && !isLocked(item: id)
            },
            isTabSelected: { id in id == currentSelected },
            isInCurrentSpace: isInCurrentSpace,
            wasClosedUnselected: settings.reopenClosedTabKeepsSelection ? { [closedWhileUnselected] in closedWhileUnselected.contains($0) } : nil
        ) else { return nil }

        closedPinnedTabs = decision.remainingPinned

        switch decision.restoration {
        case .pinned(let id, let url, let title, let paneStates):
            for p in paneStates {
                if let u = p.url, !u.isEmpty, u != "about:blank" {
                    updateTab(p.id, url: u, title: p.title)
                }
            }
            if let url, !url.isEmpty, url != "about:blank" {
                updateTab(id, url: url, title: title)
            }
            selectTab(id, window: w)
        case .archived(let id):
            if undo, let batch = archive.first(where: { $0.id == id })?.clearBatchID {
                let entries = archive.filter { $0.clearBatchID == batch }
                archive.removeAll { $0.clearBatchID == batch }
                putBackClear(entries, window: w)
                return decision.restoration
            }
            restoreArchived(id, select: decision.selects, inPlace: true, undo: undo)
        case .peek, .favorite:
            break
        }
        return decision.restoration
    }

    /// Reversing the close order restores each tab at its original index. A bulk Clear
    /// spared the selected tab, so don't switch away from it as the background tabs return.
    private func putBackClear(_ entries: [ArchivedItem], window: UUID) {
        let focused = focusedSpaceID(window: window)
        let select = selectedTabID(window: window) == nil
        asOneChange {
            for entry in entries {
                let sid = entry.sourceSpaceID.flatMap { spaces[$0] != nil ? $0 : nil } ?? focused
                putBackClosed(entry, in: sid, select: false, inPlace: true, window: window)
            }
            if select, let tab = entries.first { selectTab(tab.id, window: window) }
        }
    }

    /// Settings ▸ Tabs ▸ "Reopen tabs from this Space only" (#601): whether a closed tab is space
    /// `here`'s, nil with the setting off.
    private func closedInSpace(_ here: UUID) -> ((UUID) -> Bool)? {
        guard settings.reopenClosedTabCurrentSpaceOnly else { return nil }
        let archivedFrom = Dictionary(archive.map { ($0.id, $0.sourceSpaceID) }, uniquingKeysWith: { a, _ in a })
        return { [weak self] id in
            guard let self else { return false }
            if let from = archivedFrom[id] { return from == here }
            return isInSpace(id, here)
        }
    }

    func removeFromArchive(_ id: UUID) { removeFromArchive([id]) }

    /// Several at once, with one save (the command bar's Delete Suggestion on an archived tab, #779).
    func removeFromArchive(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let going = Set(ids)
        secondaryLoad?.archiveRemovedIDs.formUnion(going)
        archive.removeAll { going.contains($0.id) }
        touch()
    }

    /// A locked space's tabs aren't in the list it clears, and stay.
    func clearArchive() {
        if !lockedSpaces.isEmpty {
            waitForSecondaryLoad()
            return removeFromArchive(shownArchive.map(\.id))
        }
        if let pending = secondaryLoad {
            pending.archiveCleared = true
            pending.archiveRemovedIDs.removeAll()
        }
        archive.removeAll()
        touch()
    }

    /// Today's top-level tabs, outside any group: what Tidy sorts.
    func looseTodayTabs(_ sid: UUID) -> [SidebarItem] {
        guard let space = spaces[sid] else { return [] }
        return children(of: space.todayContainerID).filter(\.isTab)
    }

    /// Request priority is separate from visible order: a fitted prefix must not starve unseen tabs.
    func tidyCandidates(_ sid: UUID) -> [SidebarItem] {
        TidyTabs.requestOrder(looseTabs: looseTodayTabs(sid).map(\.id), tidied: tidiedTabs[sid])
            .compactMap { items[$0] }
    }

    func tabsForNewHeader(_ picks: [UUID]) -> [UUID]? {
        guard settings.manualTabHeaders,
              let sid = picks.first.flatMap({ spaceID(ofItem: $0) }), !isIncognito(space: sid), !isBlank(space: sid),
              let space = spaces[sid], let today = items[space.todayContainerID] else { return nil }
        return TidyTabs.headerTabs(picks, today: today, item: { self.items[$0] })
    }

    @discardableResult
    func createTabHeader(named name: String, with picks: [UUID]) -> UUID? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let tabs = tabsForNewHeader(picks), let first = tabs.first,
              let sid = spaceID(ofItem: first), let today = spaces[sid]?.todayContainerID,
              let before = items[today]?.children, let index = before.firstIndex(of: first) else { return nil }

        var group = SidebarItem.tabGroup(title, parent: today)
        group.createdAt = clock.now
        items[group.id] = group
        items[today]?.children.insert(group.id, at: index)
        moveItems(tabs, to: group.id, index: nil)

        // Use the existing header undo without marking these tabs as processed by Apple Intelligence.
        lastTidy = (sid, before, tabs)
        lastMadeGroup = nil
        touch()
        return group.id
    }

    func tabGroups(in sid: UUID) -> [SidebarItem] {
        guard let space = spaces[sid] else { return [] }
        return children(of: space.todayContainerID).filter(\.isTabGroup)
    }

    /// Whether the divider offers Tidy now (the Apple Intelligence check is the caller's).
    func canTidy(_ sid: UUID) -> Bool {
        guard let space = spaces[sid], !isIncognito(space: sid) else { return false }
        // Read lazily, only as far as the answer needs (#618): the sidebar asks this on every rebuild.
        let today = space.todayContainerID
        let loose = (items[today]?.children ?? []).lazy.filter { self.items[$0]?.isTab == true }
        return TidyTabs.offers(todayTabs: lazyTabs(under: today), looseTabs: loose, tidied: tidiedTabs[sid])
    }

    /// The tabs under a container, depth first as `tabs(under:)` lists them, read one at a time.
    private func lazyTabs(under id: UUID) -> AnySequence<UUID> {
        AnySequence { () -> AnyIterator<UUID> in
            var stack: [IndexingIterator<[UUID]>] = [(self.items[id]?.children ?? []).makeIterator()]
            return AnyIterator {
                while !stack.isEmpty {
                    guard let next = stack[stack.count - 1].next() else { stack.removeLast(); continue }
                    guard let item = self.items[next] else { continue }
                    if item.isTab { return next }
                    if item.isFolder || item.isSplit { stack.append(item.children.makeIterator()) }
                }
                return nil
            }
        }
    }

    func setTidying(_ sid: UUID, _ on: Bool) {
        if on { tidyingSpaces.insert(sid) } else { tidyingSpaces.remove(sid) }
    }

    /// Sorts `tabIDs` (the loose tabs the model saw, in prompt order) as the plan says: new groups
    /// under the loose tabs left over, tabs joining groups Today already had. A plan that changes
    /// nothing still counts as a run, as Arc's did.
    func applyTidy(_ plan: TidyTabs.Plan, tabIDs: [UUID], in sid: UUID) {
        guard let space = spaces[sid] else { return }
        let today = space.todayContainerID
        if plan.newGroups.isEmpty && plan.joins.isEmpty { markTidied(sid, tabIDs: tabIDs); return }
        let before = items[today]?.children ?? []
        let looseOrder = Dictionary(uniqueKeysWithValues: looseTodayTabs(sid).enumerated().map { ($0.element.id, $0.offset) })
        func ids(_ indices: [Int]) -> [UUID] {
            indices.compactMap { tabIDs.indices.contains($0) ? tabIDs[$0] : nil }
                .filter { looseOrder[$0] != nil }.sorted { looseOrder[$0]! < looseOrder[$1]! }
        }
        var moved: [UUID] = []
        // Match captured identities against live Today headers, never against their current indexes.
        for group in tabGroups(in: sid) {
            guard let indices = plan.joins[group.id] else { continue }
            let tabs = ids(indices)
            moveItems(tabs, to: group.id, index: nil)
            moved += tabs
        }
        // A group closed on Open folders on cards keeps the open tab it took in sight, as a closed folder does.
        peekOpenTabs(in: moved)
        // Prompt priority can differ from Today order; it must not reorder the resulting rows.
        let proposals = plan.newGroups.map { (name: $0.name, tabs: ids($0.tabs)) }
            .filter { !$0.tabs.isEmpty }
            .sorted { looseOrder[$0.tabs[0]]! < looseOrder[$1.tabs[0]]! }
        var newGroups: [UUID] = []
        for p in proposals {
            let tabs = p.tabs
            var g = SidebarItem.tabGroup(p.name, parent: today)
            g.createdAt = clock.now
            items[g.id] = g
            var t = items[today]!
            t.children.append(g.id)
            items[today] = t
            moveItems(tabs, to: g.id, index: nil)
            newGroups.append(g.id)
            moved += tabs
        }
        if var t = items[today] {
            let rest = t.children.filter { !newGroups.contains($0) }
            t.children = TidyTabs.order(today: rest, isGroup: { self.items[$0]?.isTabGroup == true }, grouped: [], newGroups: newGroups)
            items[today] = t
        }
        lastTidy = moved.isEmpty ? nil : (sid, before, moved)
        if !moved.isEmpty { lastMadeGroup = nil }
        markTidied(sid, tabIDs: tabIDs)
        touch()
    }

    /// The tabs a run sent stop offering Tidy, whatever came back (Arc hid it even after a run that
    /// grouped nothing); tabs the run had no room for still do.
    func markTidied(_ sid: UUID, tabIDs: [UUID]) {
        guard let space = spaces[sid] else { return }
        let surviving = Set(tabs(under: space.todayContainerID).map(\.id))
        tidiedTabs[sid] = (tidiedTabs[sid] ?? []).union(tabIDs).intersection(surviving)
    }

    private func invalidateTidySpace(_ sid: UUID) {
        tidyTabsSpaceRemoved(sid)
        tidyingSpaces.remove(sid)
        tidiedTabs[sid] = nil
    }

    /// ⌘Z after a tidy: the tabs it moved go back where they were, its new groups go with them.
    func undoTidy() -> Bool {
        guard let u = lastTidy, let space = spaces[u.spaceID] else { return false }
        lastTidy = nil
        let today = space.todayContainerID
        for id in u.moved where items[id] != nil && items[id]?.parentID != today {
            moveItem(id, to: today, index: nil)
        }
        if var t = items[today] {
            let old = u.todayBefore.filter(t.children.contains)
            t.children = t.children.filter { !old.contains($0) } + old
            items[today] = t
        }
        tidiedTabs[u.spaceID] = nil
        touch()
        return true
    }

    /// Arc's "Remove header": the tabs stay where they are, loose.
    func removeGroupHeader(_ id: UUID) {
        guard let g = items[id], g.isTabGroup, let p = g.parentID, let at = items[p]?.children.firstIndex(of: id) else { return }
        lastTidy = nil
        moveItems(g.children, to: p, index: at)
        touch()
    }

    /// Arc's "Create Folder" on a group header: an open folder of that name leads the space's
    /// pinned tabs, holding the group's tabs (pinned now); the group goes.
    @discardableResult
    func folderFromGroup(_ id: UUID) -> SidebarItem? {
        guard let g = items[id], g.isTabGroup, let sid = spaceID(ofItem: id), let space = spaces[sid] else { return nil }
        lastTidy = nil
        let f = createFolder(named: g.title ?? TabGroupEdits.containerName(cards: settings.folderCards),
                             in: space.pinnedContainerID, index: 0)
        // The folder keeps the group's color (GroupColor), so on cards it looks as the group did.
        items[f.id]?.groupColor = g.groupColor
        moveItems(g.children, to: f.id, index: nil)
        touch()
        return items[f.id]
    }

    /// A group whose last tab closed or moved out goes too (Arc never shows an empty header).
    private func pruneEmptyGroups() {
        guard !items.emptyTabGroupIDs.isEmpty else { return }
        let ids = items.emptyTabGroupIDs
        for id in ids {
            guard let g = items[id], g.isTabGroup, g.children.isEmpty,
                  let p = g.parentID, var parent = items[p],
                  case .today(let sid) = parent.container,
                  spaces[sid]?.todayContainerID == p else { continue }
            let before = parent.children.count
            parent.children.removeAll { $0 == id }
            guard parent.children.count < before else { continue }
            items[p] = parent
            items[id] = nil
        }
    }

    /// Arc's Today tab menu "Archive Tabs Below": every Today row under this one (splits and
    /// groups with all their tabs). Pinned and favorite tabs don't offer it.
    func archiveTabsBelow(_ id: UUID) {
        guard let item = items[id], let parent = item.parentID, let sid = spaceID(ofItem: id),
              spaces[sid]?.todayContainerID == parent,
              let rows = items[parent]?.children, let i = rows.firstIndex(of: id) else { return }
        archiveTodayTabs(rows[(i + 1)...].flatMap { row -> [UUID] in
            guard let r = items[row] else { return [] }
            return (r.isTab ? [r] : tabs(under: row)).map(\.id)
        }, today: parent, reason: .manual)
    }

    /// Arc 1.173.1's ⌥ row under Archive Tabs Below: every Today row over this one (#600).
    func archiveTabsAbove(_ id: UUID) {
        guard let (rows, i) = todayRows(around: id) else { return }
        archiveRows(rows[..<i])
    }

    /// Arc 1.173.1's ⌥ row under Archive Tab: every Today row but this one (#600).
    func archiveOtherTabs(_ id: UUID) {
        guard let (rows, i) = todayRows(around: id) else { return }
        archiveRows(rows[..<i] + rows[(i + 1)...])
    }

    /// Whether Archive Tabs Above / Below have rows to archive (Arc dims the row otherwise).
    func hasTodayTabs(above id: UUID) -> Bool { todayRows(around: id).map { $0.index > 0 } ?? false }

    func hasTodayTabs(below id: UUID) -> Bool { todayRows(around: id).map { $0.index < $0.rows.count - 1 } ?? false }

    /// The Today rows and the index of `id`'s row, for a Today tab (or a split in Today); nil otherwise.
    private func todayRows(around id: UUID) -> (rows: [UUID], index: Int)? {
        let row = splitContaining(id)?.id ?? id
        guard let parent = items[row]?.parentID, let sid = spaceID(ofItem: row), spaces[sid]?.todayContainerID == parent,
              let rows = items[parent]?.children, let i = rows.firstIndex(of: row) else { return nil }
        return (rows, i)
    }

    /// `rows` are rows of one Today list (todayRows), so the first one's parent is that list.
    private func archiveRows<C: Collection>(_ rows: C) where C.Element == UUID {
        guard let today = rows.first.flatMap({ items[$0]?.parentID }) else { return }
        archiveTodayTabs(Array(rows).flatMap { row -> [UUID] in
            guard let r = items[row] else { return [] }
            return (r.isTab ? [r] : tabs(under: row)).map(\.id)
        }, today: today, reason: .manual)
    }

    /// Clear archives background Today tabs first, then the last selected tab on a separate press (Arc).
    func clearToday(_ sid: UUID? = nil, playing: Set<UUID>, windowID: UUID? = nil) {
        let w = window(windowID).id
        guard let space = spaces[sid ?? focusedSpaceID(window: w)] else { return }
        let tabs = todayClearing(space.id, playing: playing, windowID: w)
        guard !tabs.isEmpty else { return }
        // A background Clear restores without changing the open page, even if it
        // archived just one tab. The last selected tab returns as a normal close.
        let clearsSelected = tabs.count == 1 && tabs.first == selectedTabID(in: space.id, window: w)
        archiveTodayTabs(tabs, today: space.todayContainerID, reason: .clear,
                         clearBatchID: clearsSelected ? nil : UUID())
    }

    /// The Tabs menu can stop at the first ordinarily clearable row.
    func todayHasClearable(_ sid: UUID? = nil, playing: Set<UUID>, windowID: UUID? = nil) -> Bool {
        let w = window(windowID).id
        guard let space = spaces[sid ?? focusedSpaceID(window: w)], !isLocked(space: space.id) else { return false }
        let selections = clearSelections(space.id, window: w)
        let rows = (items[space.todayContainerID]?.children ?? []).lazy.compactMap { self.items[$0] }.map { self.clearRow($0) }
        return TodayClear.archivesAny(rows, selected: selections.all, playing: playing)
            || TodayClear.remainingSelected(rows, active: selections.active, otherSelections: selections.others, playing: playing) != nil
    }

    /// The tabs Clear on Today would archive now.
    func todayClearing(_ sid: UUID? = nil, playing: Set<UUID>, windowID: UUID? = nil) -> [UUID] {
        let w = window(windowID).id
        guard let space = spaces[sid ?? focusedSpaceID(window: w)], !isLocked(space: space.id) else { return [] }
        let selections = clearSelections(space.id, window: w)
        let rows = children(of: space.todayContainerID).map(clearRow)
        let archived = TodayClear.archived(rows, selected: selections.all, playing: playing)
        if !archived.isEmpty { return archived }
        return TodayClear.remainingSelected(rows, active: selections.active, otherSelections: selections.others, playing: playing).map { [$0] } ?? []
    }

    private func clearRow(_ item: SidebarItem) -> TodayClear.Row {
        TodayClear.Row(id: item.id, tabs: item.isTab ? [item.id] : tabs(under: item.id).map(\.id))
    }

    private func clearSelections(_ sid: UUID, window: UUID) -> (active: UUID?, all: Set<UUID>, others: Set<UUID>) {
        let others = Set(prefs.windows.filter { $0.id != window }.compactMap { $0.selectedTabPerSpace[sid] })
        let active = selectedTabID(in: sid, window: window)
        return (active, active.map { others.union([$0]) } ?? others, others)
    }

    /// Today tabs idle longer than their space's profile's timer are archived (Arc:
    /// ArchiveState+AutoArchive, autoArchiveTimeThreshold; per profile, #693). Returns how many went to the
    /// Archive, for Arc's "Auto archived N tabs" toast (AutoArchiveNotice): an empty or incognito tab leaves no
    /// entry there, so it isn't counted. On Open folders on cards a group whose every tab the pass takes goes too
    /// (archiveTodayTabs).
    @discardableResult
    func runAutoArchive() -> Int {
        var count = 0
        for space in orderedSpaces {
            let selected = Set(prefs.windows.compactMap { $0.selectedTabPerSpace[space.id] })
            let today = tabs(under: space.todayContainerID).map { AutoArchive.Tab(id: $0.id, lastActive: $0.tab?.timeLastActiveAt ?? $0.createdAt) }
            let due = AutoArchive.due(today, selected: selected, choice: settings.autoArchive(profileID: space.profileID), now: clock.now)
            if !isIncognito(space: space.id) { count += due.filter { items[$0]?.isEmptyTab == false }.count }
            archiveTodayTabs(due, today: space.todayContainerID, reason: .auto)
        }
        archivePassAt = clock.now
        return count
    }

    /// The sidebar's card for old tabs (OldTabsCard) in the Space a window shows: only a Space of the sidebar's list, as the
    /// archive pass takes, never an incognito or Blank Window's.
    func oldTabsCard(window: UUID?) -> OldTabsCard.Card? {
        guard settings.asksToCleanUpAnyTabs else { return nil }
        let space = focusedSpace(window: window)
        return spaceOrder.contains(space.id) && !isLocked(space: space.id) ? oldTabsCard(space) : nil
    }

    private func oldTabsCard(_ space: Space) -> OldTabsCard.Card? {
        OldTabsCard.card(spaceID: space.id,
                         today: tabs(under: space.todayContainerID).map { AutoArchive.Tab(id: $0.id, lastActive: $0.tab?.timeLastActiveAt ?? $0.createdAt) },
                         isEmpty: { items[$0]?.isEmptyTab == true },
                         selected: Set(prefs.windows.compactMap { $0.selectedTabPerSpace[space.id] }),
                         archive: settings.autoArchive(profileID: space.profileID), ask: settings.askToCleanUpTabs(profileID: space.profileID),
                         answered: settings.oldTabsCardAnswers[space.id.uuidString], now: archivePassAt ?? clock.now)
    }

    /// The card's answer in Space `sid`. Clean Up Once and Clean Up Daily archive its due set, the old empty tabs with the
    /// tabs it counts, into the Archive, as one Clear does, so ⌘Z brings them all back; the answer goes into the settings
    /// (AppSettings.answerOldTabsCard). Returns how many tabs it archived.
    @discardableResult
    func answerOldTabsCard(_ answer: OldTabsCard.Answer, space sid: UUID) -> Int {
        guard let space = spaces[sid] else { return 0 }
        let tabs = answer.archives ? oldTabsCard(space)?.due ?? [] : []
        if !tabs.isEmpty { archiveTodayTabs(tabs, today: space.todayContainerID, reason: .clear, clearBatchID: UUID()) }
        settings.answerOldTabsCard(answer, spaceID: sid, profileID: space.profileID, otherProfiles: profiles.map(\.id),
                                   spaces: Set(spaceOrder), now: clock.now)
        return tabs.count
    }

    /// Archives `ids`, tabs of the Today list `today`, as archiveTabs does: the automatic archive, Clear, and Archive Tabs
    /// Below, Above and Others. On Open folders on cards each group whose every tab they take goes too
    /// (TabGroupEdits.goneWithArchive): these archives are there to clear Today, and an emptied group would stay until the
    /// person removed it, so a tab brought back comes back loose at the top of Today. A tab closed on its own leaves its
    /// group. A Tidy Tabs group or a ⌘-click group may have gone by itself already, and a group inside another with it.
    /// The tabs and the groups go in one change (#614).
    private func archiveTodayTabs(_ ids: [UUID], today: UUID, reason: ArchiveReason, clearBatchID: UUID? = nil) {
        let emptied = settings.folderCards && !ids.isEmpty
            ? TabGroupEdits.goneWithArchive(Set(ids), today: today, item: { self.items[$0] }) : []
        asOneChange {
            archiveTabs(ids, reason: reason, clearBatchID: clearBatchID)
            for group in emptied where items[group] != nil { deleteFolder(group) }
        }
    }

    /// A tab's "Archive tabs after", by its space's profile: a tab in the sidebar, or one in the Archive by the space it
    /// came from (SyncAutoArchive).
    func autoArchiveChoice(forTab id: UUID) -> AutoArchiveChoice {
        let sid = spaceID(ofItem: id) ?? archive.first { $0.id == id }?.sourceSpaceID
        return settings.autoArchive(profileID: sid.flatMap { spaces[$0]?.profileID })
    }

    /// The pass's archives, id → when, for the sync bundle (SyncAutoArchive.listed).
    var autoArchivedTabs: [(id: UUID, at: Date)] {
        archive.filter { $0.reason == .auto }.map { (id: $0.id, at: $0.archivedAt) }
    }

    /// Tabs the archive pass took that sync brought back to the sidebar leave the Archive (SyncAutoArchive).
    func forgetAutoArchived(_ ids: Set<UUID>) {
        guard !ids.isEmpty, archive.contains(where: { $0.reason == .auto && ids.contains($0.id) }) else { return }
        archive.removeAll { $0.reason == .auto && ids.contains($0.id) }
        touch()
    }

    // MARK: Spaces

    @discardableResult
    /// `tintsIconImage`: the picture takes the theme's ink, as a symbol does (Space.iconImageTinted); the app says so
    /// for a picture of one colour (SpaceIconImage.tintsByDefault), which the store, without AppKit, can't read.
    func createSpace(title: String, emoji: String, symbol: String? = nil, iconImage: Data? = nil, tintsIconImage: Bool = false,
                     theme: SpaceTheme? = nil, focus: Bool = true) -> Space {
        let id = UUID()
        let favorites = SidebarItem.container(.favorites(spaceID: id))
        let pinned = SidebarItem.container(.pinned(spaceID: id))
        let today = SidebarItem.container(.today(spaceID: id))
        items[favorites.id] = favorites
        items[pinned.id] = pinned
        items[today.id] = today
        let t = theme ?? SpaceTheme.presets[spaceOrder.count % SpaceTheme.presets.count]
        var space = Space(id: id, title: title, emoji: emoji, theme: t, favoritesContainerID: favorites.id,
                          pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: clock.now, symbol: symbol, iconImage: iconImage)
        if iconImage != nil, tintsIconImage { space.iconImageTinted = true }
        spaces[id] = space
        spaceOrder.append(id)
        if settings.sharedFavorites { shareFavorites() }
        if focus, !isStandalone(window: nil) { updateWindow(nil) { $0.focusedSpaceID = id } }
        touch()
        return spaces[id] ?? space
    }

    /// The picture behind the space's home page (#1684); nil for none. Only that field: a theme being previewed stays a preview.
    func setHomeBackground(_ background: HomeBackground?, forSpace id: UUID) {
        guard spaces[id] != nil, spaces[id]?.homeBackground != background else { return }
        spaces[id]?.homeBackground = background
        touch()
    }

    /// The space's own row of sites on its home page (#1920); nil shows the shared row.
    func setHomeSites(_ sites: HomeSpaceSites?, forSpace id: UUID) {
        guard spaces[id] != nil, spaces[id]?.homeSites != sites else { return }
        spaces[id]?.homeSites = sites
        touch()
    }

    func updateSpace(_ space: Space) {
        guard let previous = spaces[space.id] else { return }
        defer {
            if previous.profileID != space.profileID {
                NotificationCenter.default.post(name: AskOnPage.profileChangedNotification, object: self, userInfo: ["spaceID": space.id])
            }
        }
        storedThemes[space.id] = nil
        spaces[space.id] = space
        // An editor's copy can be older than the lock: only setLocked changes it.
        spaces[space.id]?.locked = previous.locked
        touch()
    }

    /// A theme editor's change: drawn at once wherever the space shows, not written (Arc writes
    /// StorableSidebar.json when the editor commits). `endThemePreview` keeps or drops it.
    func previewTheme(_ theme: SpaceTheme, forSpace id: UUID) {
        guard var s = spaces[id] else { return }
        if storedThemes[id] == nil { storedThemes[id] = s.theme }
        s.theme = theme
        spaces[id] = s
    }

    /// The editor closed: `keep` writes the previewed theme, otherwise the stored one comes back.
    func endThemePreview(forSpace id: UUID, keep: Bool) {
        guard let stored = storedThemes.removeValue(forKey: id), var s = spaces[id] else { return }
        if keep {
            if s.theme != stored { touch() }
        } else if s.theme != stored {
            s.theme = stored
            spaces[id] = s
        }
    }

    func deleteSpace(_ id: UUID) {
        guard spaceOrder.count > 1, spaceOrder.contains(id), let space = spaces[id] else { return }
        invalidateTidySpace(id)
        let shownNext = SpaceDeletion.spaceShownAfterDeleting(id, in: spaceOrder)
        keepProfileOfArchive(from: id)
        // A profile's favorites stay with the profile (Arc).
        let shared = isProfileList(space.favoritesContainerID)
        let favorites = shared ? [] : [space.favoritesContainerID]
        archiveTabs((favorites + [space.pinnedContainerID, space.todayContainerID]).flatMap { tabs(under: $0) }.map(\.id),
                    reason: .spaceDeleted)
        for c in (favorites + [space.pinnedContainerID]).flatMap({ children(of: $0) }) where c.isFolder { deleteFolder(c.id) }
        for c in favorites { items[c] = nil }
        items[space.pinnedContainerID] = nil
        items[space.todayContainerID] = nil
        spaces[id] = nil
        storedThemes[id] = nil
        spaceOrder.removeAll { $0 == id }
        var windows = prefs.windows
        for i in windows.indices {
            windows[i].selectedTabPerSpace[id] = nil
            if windows[i].focusedSpaceID == id { windows[i].focusedSpaceID = shownNext ?? spaceOrder.first }
        }
        prefs.windows = windows
        touch()
    }

    /// Space `id` is about to go, and with it what tells the profile of the tabs archived from it before Cra kept that on
    /// each (#2811): without it, the command bar took them for Default's.
    private func keepProfileOfArchive(from id: UUID) {
        let profile = CommandBarProfileScope.key(profileID(space: id))
        let late = !isSecondaryLoaded
        whenSecondaryLoaded { [weak self] in
            guard let self else { return }
            let kept = CommandBarProfileScope.keeping(profile: profile, ofSpace: id, in: self.archive)
            guard kept != self.archive else { return }
            self.archive = kept
            // Read after the space went: deleteSpace has saved by then.
            if late { self.touch() }
        }
    }

    /// Delete Space on an empty space, which goes without asking: ⌘Z brings it back (undoDeleteSpace). Whether it went.
    func deleteEmptySpace(_ id: UUID) -> Bool {
        guard spaceOrder.count > 1, !isStandalone(space: id), var space = spaces[id] else { return false }
        // The theme it was saved with, not one being previewed.
        if let stored = storedThemes[id] { space.theme = stored }
        let own = [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID].filter { !isProfileList($0) }
        guard let deleted = SpaceDeletion.Deleted(space, lists: own.compactMap { items[$0] }, order: spaceOrder, at: clock.now) else {
            return false
        }
        deleteSpace(id)
        // ⌘Z now brings the space back, not the tidy or the new group before it (Arc's undo stack).
        lastTidy = nil
        lastMadeGroup = nil
        deletedSpaces.append(deleted)
        return true
    }

    /// ⌘Z after Delete Space on an empty space (#2320): the space goes back to its place, the same one with its name, icon,
    /// theme and profile, and window `windowID` shows it. Something closed, or a favorite removed, since comes back first.
    func undoDeleteSpace(in windowID: UUID? = nil, peek: ReopenClosedTab.ClosedPeek? = nil) -> Bool {
        // Sync may have brought it back already.
        deletedSpaces.removeAll { spaces[$0.space.id] != nil }
        guard let last = deletedSpaces.last else { return false }
        if let favorite = undoableRemovedFavorite, last.deletedAt < favorite.removedAt { return false }
        let w = self.window(windowID).id
        // The space stands where a removed favorite does among what was closed: it comes back when it went last.
        let decision = ReopenClosedTab.next(
            closedPinned: closedPinnedTabs, closedPeek: peek,
            archived: archive.filter { $0.reopensAsLastClosed && !isLocked(archived: $0) }.map { ReopenClosedTab.ArchivedTab(id: $0.id, archivedAt: $0.archivedAt) },
            isPinnedTabAvailable: { [weak self] id in self?.isPinned(id) == true && self?.isLocked(item: id) == false },
            isTabSelected: { [weak self] id in id == self?.selectedTabID(window: w) },
            isInCurrentSpace: closedInSpace(focusedSpaceID(window: w)),
            removedFavorite: ReopenClosedTab.RemovedFavorite(id: last.space.id, removedAt: last.deletedAt))
        guard decision?.restoration == .favorite(last.space.id) else { return false }
        deletedSpaces.removeLast()
        var space = last.space
        // Its profile may have been deleted since, which a space keeps from happening while it's there.
        if let p = space.profileID, profile(p) == nil { space.profileID = nil }
        // So may the container its new tabs open in (removeContainer clears it on the spaces that are there).
        if let c = space.defaultContainerID, container(c) == nil { space.defaultContainerID = nil }
        for list in last.lists { items[list.id] = list }
        // Favorites were shared when it went, and may not be now.
        if items[space.favoritesContainerID] == nil {
            let favorites = SidebarItem.container(.favorites(spaceID: space.id))
            items[favorites.id] = favorites
            space.favoritesContainerID = favorites.id
        }
        spaces[space.id] = space
        spaceOrder.insert(space.id, at: last.place(in: spaceOrder))
        if settings.sharedFavorites { shareFavorites() }
        focusSpace(space.id, window: w)
        touch()
        return true
    }

    /// Arc's "Export “<space>” into Folder": the space's favorites, pinned and Today items go into
    /// a folder named after it at the top of the target's pinned list, then the space is deleted
    /// (Arc logs it as "Space turned into folder"). Live folders fill themselves, so they go with it.
    @discardableResult
    func exportSpace(_ id: UUID, intoFolderIn target: UUID) -> SidebarItem? {
        // Incognito tabs never move into a saved space, nor out of their window (#413).
        guard id != target, !isIncognito(space: id), !isIncognito(space: target), let space = spaces[id], let dest = spaces[target],
              spaceOrder.count > 1 else { return nil }
        let folder = createFolder(named: space.title, in: dest.pinnedContainerID, index: 0)
        let moving = ((isProfileList(space.favoritesContainerID) ? [] : [space.favoritesContainerID]) + [space.pinnedContainerID, space.todayContainerID])
            .flatMap { children(of: $0) }
            .filter { !$0.isLiveFolder }
            .map(\.id)
        moveItems(moving, to: folder.id, index: nil)
        var windows = prefs.windows
        for i in windows.indices where windows[i].focusedSpaceID == id { windows[i].focusedSpaceID = target }
        prefs.windows = windows
        deleteSpace(id)
        return items[folder.id]
    }

    // MARK: Profiles

    /// Temporary snapshots at actual profile/tree mutations, not a store-wide owner registry.
    private struct AskProfileOwnership: Equatable {
        let profileID: UUID?
        let path: String?
        let incognito: Bool
    }

    private func askProfileOwnership(of id: UUID) -> AskProfileOwnership? {
        guard items[id]?.isTab == true else { return nil }
        return AskProfileOwnership(profileID: profileID(item: id), path: profilePath(item: id), incognito: isIncognito(item: id))
    }

    private func askProfileOwnership(of ids: [UUID]) -> [UUID: AskProfileOwnership] {
        var result: [UUID: AskProfileOwnership] = [:]
        for id in Set(ids) { if let ownership = askProfileOwnership(of: id) { result[id] = ownership } }
        return result
    }

    private func notifyAskProfileChanges(_ previous: [UUID: AskProfileOwnership], spaces: Set<UUID> = []) {
        let tabs = Set(previous.keys.filter { previous[$0] != askProfileOwnership(of: $0) })
        guard !tabs.isEmpty || !spaces.isEmpty else { return }
        NotificationCenter.default.post(name: AskOnPage.profileChangedNotification, object: self,
                                        userInfo: ["tabIDs": tabs, "spaceIDs": spaces])
    }

    func profile(_ id: UUID?) -> BrowserProfile? { id.flatMap { p in profiles.first { $0.id == p } } }

    func spaces(usingProfile id: UUID?) -> [Space] { orderedSpaces.filter { $0.profileID == id } }

    /// The Chromium folder a tab's pages load in: its space's profile, or nil for the
    /// Default profile. An incognito tab's pages load in that profile's off-the-record one (#620).
    func profilePath(item id: UUID) -> String? {
        if let c = container(ofItem: id) { return containerPath(c) }
        if let l = profileList(ofItem: id) {
            return profile(l.profileID).map { AppPaths.chromiumCache.appendingPathComponent($0.directoryName, isDirectory: true).path }
        }
        return spaceID(ofItem: id).flatMap { profilePath(space: $0) }
    }

    /// A shared favorite loads in its list's profile (#154): a space that changed profile with
    /// one open keeps showing it, in the profile it was opened in (Arc).
    func profileList(ofItem id: UUID) -> ProfileFavorites? {
        guard let root = rootContainerItem(of: id)?.id else { return nil }
        return profileFavorites.first { $0.containerID == root }
    }

    func profilePath(space sid: UUID) -> String? {
        profilePath(profile: spaces[sid]?.profileID)
    }

    /// A profile's Chromium folder, nil for Default (and for a profile that is gone).
    func profilePath(profile id: UUID?) -> String? {
        profile(id).map { AppPaths.chromiumCache.appendingPathComponent($0.directoryName, isDirectory: true).path }
    }

    /// The profile a page loads in, from its browser's folder (nil = Default).
    func profileID(path: String?) -> UUID? {
        guard let path else { return nil }
        return profiles.first { profilePath(profile: $0.id) == path }?.id
    }

    /// The profile a tab's pages load in: its shared-favorites list's, else its space's.
    func profileID(item id: UUID) -> UUID? {
        if let l = profileList(ofItem: id) { return profile(l.profileID)?.id }
        return spaceID(ofItem: id).flatMap(profileID(space:))
    }

    /// The profile a space's pages load in (nil = Default). An incognito space's is the profile whose
    /// off-the-record one it uses (#620).
    func profileID(space id: UUID) -> UUID? {
        profile(spaces[id]?.profileID)?.id
    }

    /// profileID(space:), or nil when there is no such space any more (`.some(nil)` is the Default profile).
    func liveProfile(space id: UUID) -> UUID?? {
        spaces[id] == nil ? nil : .some(profileID(space: id))
    }

    /// The Chromium profile folder ("Default" or "Profile <id>") a space's pages load in; an
    /// incognito space's is the one whose off-the-record profile it uses (#620).
    func profileDirectoryName(space id: UUID) -> String {
        guard let p = profile(spaces[id]?.profileID) else { return "Default" }
        return p.directoryName
    }

    func profileDirectoryName(item id: UUID) -> String {
        if let l = profileList(ofItem: id) { return profile(l.profileID)?.directoryName ?? "Default" }
        return spaceID(ofItem: id).map { profileDirectoryName(space: $0) } ?? "Default"
    }

    @discardableResult
    func createProfile(name: String) -> BrowserProfile {
        let p = BrowserProfile(id: UUID(), name: name)
        profiles.append(p)
        touch()
        return p
    }

    /// Renames profile `id`, Default (nil) too, as Arc does (#666). A name of only spaces does nothing.
    func renameProfile(_ id: UUID?, to typed: String) {
        guard let name = ProfileNames.cleaned(typed) else { return }
        if let id {
            guard let i = profiles.firstIndex(where: { $0.id == id }), profiles[i].name != name else { return }
            profiles[i].name = name
        } else {
            let stored = ProfileNames.stored(defaultProfileName: name)
            guard stored != defaultProfileName else { return }
            defaultProfileName = stored
        }
        touch()
        onProfileNamesChanged()
    }

    /// The name shown for profile `id` (nil: Default, "Default" until renamed, #666).
    func profileName(_ id: UUID?) -> String {
        ProfileNames.name(of: id, profiles: profiles, defaultProfileName: defaultProfileName)
    }

    /// Pages already open in the space load again in the new profile (BrowserManager). An
    /// incognito space takes none: its pages load off the record whatever it names (#413).
    func setProfile(_ profileID: UUID?, forSpace id: UUID) {
        guard var s = spaces[id], !isIncognito(space: id), s.profileID != profileID, profileID == nil || profile(profileID) != nil else { return }
        let previousProfiles = Dictionary(uniqueKeysWithValues: liveFolders.map { ($0.id, profileDirectoryName(item: $0.id)) })
        // Arc: favorites belong to the profile. The space shows its new profile's list and takes
        // nothing along; the old list stays with the old profile, shown or not. A favorite open in
        // the space stays open, in its own profile, though its tile is gone (Arc 1.171).
        if isProfileList(s.favoritesContainerID) { s.favoritesContainerID = profileList(profileID) }
        s.profileID = profileID
        spaces[id] = s
        NotificationCenter.default.post(name: AskOnPage.profileChangedNotification, object: self, userInfo: ["spaceID": id])
        for (folder, profile) in previousProfiles where profileDirectoryName(item: folder) != profile {
            invalidateLiveFolder(folder)
        }
        touch()
    }

    /// The container new tabs in the space open in (Discussion #1749); nil: none. One of the space's profile's (#2012), and
    /// tabs already open stay where they are.
    func setDefaultContainer(_ containerID: UUID?, forSpace id: UUID) {
        let cid = container(containerID)?.id
        guard var s = spaces[id], s.defaultContainerID != cid,
              cid == nil || (SpaceContainerRule.offers(spaceProfile: s.profileID, incognito: isIncognito(space: id))
                                && container(cid)?.profileID == s.profileID) else { return }
        s.defaultContainerID = cid
        spaces[id] = s
        if cid != nil { tabContainersChanged = true }  // a starter in use has a folder now: keep the list
        touch()
    }

    /// The tabs whose Back lists stay on disk at launch: the latest closed (PageHistory.kept), and every tab this launch
    /// began with, since auto-archive can close more at launch than those.
    var pageHistoriesKept: Set<UUID> {
        PageHistory.kept(sidebarTabs: Set(allTabs().map(\.id)), launchTabs: tabsAtLaunch, archive: archive.map(\.id))
    }

    // MARK: Locked spaces (Discussion #929, not in Arc)

    /// Lock Space (locked from now on) and Remove Space Lock. Never an incognito or Blank Window's, whose space goes with it.
    func setLocked(_ locked: Bool, forSpace id: UUID) {
        guard let space = spaces[id], !isStandalone(space: id), space.isLockable != locked else { return }
        spaces[id]?.locked = locked
        lockSession.lock(id)
        openLocks = lockSession.open
        touch()
        onLocksChanged(locked ? [id] : [])
    }

    /// Opens a locked space after Touch ID or the password, until it locks again.
    func unlock(space id: UUID) {
        guard isLocked(space: id) else { return }
        followSpaceInFront()
        changeLocks { $0.unlock(id, at: clock.now) }
    }

    /// Lock Space Now.
    func lock(space id: UUID) { changeLocks { $0.lock(id) } }

    /// The Mac goes to sleep or its screen locked.
    func lockAllSpaces() { changeLocks { $0.lockAll() } }

    func lockState(space id: UUID) -> SpaceLock.State {
        guard let space = spaces[id], space.isLockable else { return .off }
        return openLocks.contains(id) ? .open : .locked
    }

    func isLocked(space id: UUID?) -> Bool { id.map { lockState(space: $0) == .locked } ?? false }

    /// The spaces locked now.
    var lockedSpaces: Set<UUID> { Set(spaces.keys.filter { isLocked(space: $0) }) }

    /// Whether a tab, folder or list shows nowhere: each space that lists it is locked. A favorite a locked space shares with
    /// an open one shows in that one (#154).
    func isLocked(item id: UUID) -> Bool {
        guard !lockedSpaces.isEmpty else { return false }
        let ids = spaceIDs(ofItem: id)
        return !ids.isEmpty && ids.allSatisfy { isLocked(space: $0) }
    }

    /// Whether a closed tab stays out of the Library, the command bar and ⇧⌘T: it was closed in a space that is locked.
    func isLocked(archived entry: ArchivedItem) -> Bool { isLocked(space: entry.sourceSpaceID) }

    /// The archive without the locked spaces' tabs: what lists show. `archive` itself is what is saved and synced.
    var shownArchive: [ArchivedItem] {
        guard !lockedSpaces.isEmpty else { return archive }
        return archive.filter { !isLocked(archived: $0) }
    }

    /// Another space, window or app came to the front: the one left starts its fifteen minutes.
    private func followSpaceInFront() {
        guard !isLoadingInitialState, !spaceOrder.isEmpty, !prefs.windows.isEmpty else { return }
        let front = appInUse ? focusedSpaceID(window: activeWindowID) : nil
        guard front != lockSession.front else { return }
        changeLocks { $0.bringToFront(front, at: clock.now) }
    }

    private func changeLocks(_ change: (inout SpaceLockSession) -> Void) {
        let before = lockSession.open
        change(&lockSession)
        if lockSession.nextLock != lockAgain?.at {
            lockAgain?.work.cancel()
            lockAgain = lockSession.nextLock.map { due in
                (due, clock.after(max(0, due.timeIntervalSince(clock.now))) { [weak self] in
                    guard let self else { return }
                    lockAgain = nil
                    changeLocks { $0.lockAway(at: self.clock.now) }
                })
            }
        }
        guard lockSession.open != before else { return }
        openLocks = lockSession.open
        revision &+= 1
        onLocksChanged(before.subtracting(openLocks).filter { spaces[$0]?.isLockable == true })
    }

    /// The space's own search engine by Chromium keyword (GitHub #306); nil searches the default.
    func setSearchEngine(_ keyword: String?, forSpace id: UUID) {
        let keyword = keyword?.isEmpty == true ? nil : keyword
        guard var s = spaces[id], s.searchEngine != keyword else { return }
        s.searchEngine = keyword
        spaces[id] = s
        touch()
    }

    /// Arc: only profiles no space uses can be deleted. Chromium may still hold the
    /// folder open, so it goes at the next launch (ProfileCleanup).
    func deleteProfile(_ id: UUID) {
        guard let p = profile(id), spaces.values.allSatisfy({ $0.profileID != id }) else { return }
        let previousAskProfiles = askProfileOwnership(of: profileFavorites.filter { $0.profileID == id }
            .flatMap { tabs(under: $0.containerID).map(\.id) })
        defer { notifyAskProfileChanges(previousAskProfiles) }
        profiles.removeAll { $0.id == id }
        // Its favorites go with it.
        for l in profileFavorites where l.profileID == id {
            func drop(_ id: UUID) {
                for c in items[id]?.children ?? [] { drop(c) }
                items[id] = nil
            }
            drop(l.containerID)
        }
        profileFavorites.removeAll { $0.profileID == id }
        // Its containers go with it (#2012), their folders at the next launch, as a removed container's do.
        for c in tabContainers where c.profileID == id { removeContainer(c.id) }
        settings.downloadLocations[DownloadLocation.key(profileID: id)] = nil
        settings.setNewDocumentApp(nil, profileID: id)
        ProfileCleanup.schedule(p.directoryName)
        touch()
    }

    func moveSpace(_ id: UUID, to index: Int) {
        guard let from = spaceOrder.firstIndex(of: id) else { return }
        spaceOrder.remove(at: from)
        spaceOrder.insert(id, at: min(max(0, index), spaceOrder.count))
        touch()
    }

    /// Two windows can have the same tab open; its page shows in the one in use
    /// (MainWindowController.refresh).
    func focusSpace(_ id: UUID, window: UUID? = nil) {
        let w = self.window(window).id
        guard spaces[id] != nil, id != focusedSpaceID(window: w), !isStandalone(window: w), !isStandalone(space: id) else { return }
        // The tab left on screen by a space switch was shown this session, as one left by picking another tab: ⌃Tab
        // keeps it (RecentTabOrder, #1576).
        if let left = self.window(w).selectedTabPerSpace[focusedSpaceID(window: w)] { noteOnScreenSinceLaunch(left) }
        updateWindow(w) { $0.focusedSpaceID = id }
        revision &+= 1
    }

    func focusSpace(offset: Int, window: UUID? = nil) {
        guard let idx = spaceOrder.firstIndex(of: focusedSpaceID(window: window)), spaceOrder.count > 1 else { return }
        let n = spaceOrder.count
        focusSpace(spaceOrder[((idx + offset) % n + n) % n], window: window)
    }

    // MARK: History and ranking signals

    /// A page loaded in `profile` (nil = Default): the command bar suggests it in that profile's spaces (#609).
    func recordVisit(url: String, title: String, profile: UUID?) {
        guard url.hasPrefix("http") else { return }
        var e = history[url] ?? HistoryEntry(url: url, title: title, lastVisit: clock.now, visitCount: 0)
        e.visited(in: profile)
        e.visitCount += 1
        e.lastVisit = clock.now
        if !title.isEmpty { e.title = title }
        history[url] = e
        trimHistory()
        scheduleHistorySave()
    }

    static let historyCap = 5000
    static let historyTrimTarget = 4800

    /// History keeps up to 5000 pages visited last, trimming in batches to 4800 so navigation avoids
    /// sorting all 5000 entries on every visit.
    private func trimHistory() {
        guard history.count > Self.historyCap else { return }
        let drop = history.values.sorted { $0.lastVisit < $1.lastVisit }.prefix(history.count - Self.historyTrimTarget)
        for d in drop { history[d.url] = nil }
    }

    /// Entries an import brought from another browser (ImportedTypedHistory, #809), saved at once. They take the place
    /// of what is there, so what is on disk is read first.
    func adoptHistory(_ entries: [HistoryEntry]) {
        guard !entries.isEmpty else { return }
        waitForSecondaryLoad()
        for e in entries { history[e.url] = e }
        trimHistory()
        historyFile.saveNow(Array(history.values))
    }

    /// The page set a title history takes (HistoryTitle): its visit's entry gets it, if it has one.
    func retitleVisit(url: String, title: String) {
        guard let e = HistoryTitle.retitled(history[url], title: title) else { return }
        history[url] = e
        scheduleHistorySave()
    }

    /// History saved before #609 has no profiles, so every profile's bar suggested it: the profiles'
    /// own Chromium histories say whose each page was (CommandBarProfileScope.attributing, #729). Once,
    /// off the main thread, at launch; nothing changes if a profile's History can't be read.
    func attributeHistoryProfiles(chromium root: URL = AppPaths.chromiumCache, done: (@MainActor () -> Void)? = nil) {
        guard history.values.contains(where: { $0.profiles == nil }) else { done?(); return }
        let folders = [(CommandBarProfileScope.key(nil), "Default")]
            + profiles.map { (CommandBarProfileScope.key($0.id), $0.directoryName) }
        DispatchQueue.global(qos: .utility).async {
            let urls = Self.chromiumHistoryURLs(root: root, folders: folders)
            DispatchQueue.main.async { [weak self] in
                if let self, let urls {
                    let changed = CommandBarProfileScope.attributing(Array(self.history.values), chromiumURLs: urls)
                    for e in changed { self.history[e.url] = e }
                    if !changed.isEmpty {
                        self.scheduleHistorySave()
                        CraLog.note("history: \(changed.count) entries from before profiles took theirs from Chromium")
                    }
                }
                done?()
            }
        }
    }

    /// The addresses each profile's Chromium History has, by CommandBarProfileScope.key; a profile
    /// that never loaded a page has none. nil when a History is there but can't be read.
    nonisolated static func chromiumHistoryURLs(root: URL, folders: [(key: String, folder: String)]) -> [String: Set<String>]? {
        var out: [String: Set<String>] = [:]
        for (key, folder) in folders {
            let file = root.appendingPathComponent(folder, isDirectory: true).appendingPathComponent("History")
            guard FileManager.default.fileExists(atPath: file.path) else { out[key] = []; continue }
            guard let db = SQLiteSnapshot(copying: file), db.columns(of: "urls").contains("url") else { return nil }
            out[key] = Set(db.rows("SELECT url FROM urls").compactMap { $0["url"] as? String })
        }
        return out
    }

    /// An address entered in the command bar in `profile` (typed, or an Open URL or visited-page row picked;
    /// not a search): counted on its page, as Chromium's typed_count, so ⌘T completes the site's name to it
    /// (TypedCompletion, #667). A page not visited yet gets its entry now; its visit comes as it loads.
    func recordTyped(url: String, profile: UUID?) {
        guard url.hasPrefix("http"), !window().isIncognito else { return }
        let key = TypedCompletion.key(url)
        var e = history[key] ?? HistoryEntry(url: key, title: "", lastVisit: clock.now, visitCount: 0)
        e.visited(in: profile)
        e.typedCount = (e.typedCount ?? 0) + 1
        history[key] = e
        scheduleHistorySave()
    }

    /// The one-word hosts entered as addresses in `profile`, so "go/docs" opens there (#2344). Kept while history stays
    /// the same: the command bar asks on every key.
    func typedHosts(profile: UUID?) -> Set<String> {
        if let kept = typedHostsKept, kept.version == historyVersion, kept.profile == profile { return kept.hosts }
        let hosts = TypedURL.typedHosts(in: history.values, on: profile)
        typedHostsKept = (historyVersion, profile, hosts)
        return hosts
    }

    /// Whether text typed in `profile` opens as an address; the rest is searched.
    func isAddress(_ typed: String, profile: UUID?) -> Bool {
        TypedURL.looksLikeURL(typed, typedHosts: typedHosts(profile: profile))
    }

    func recordQuerySelection(query: String, url: String) {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !window().isIncognito, ranking.queriesToSelected[q] != url else { return }
        ranking.queriesToSelected[q] = url
        if ranking.queriesToSelected.count > ImportedCommandBarPicks.cap {
            if let k = ranking.queriesToSelected.keys.first { ranking.queriesToSelected[k] = nil }
        }
        scheduleRankingSave()
    }

    /// Picks an Arc import brought (ImportedCommandBarPicks, #1726), where Cra's own leave room, saved as the bar's own
    /// are. How many came: none when Cra had a pick for every text already, and then nothing is saved.
    func adoptCommandBarPicks(_ picks: [ImportedCommandBarPicks.Pick]) -> Int {
        guard !picks.isEmpty else { return 0 }
        waitForSecondaryLoad()
        let merged = ImportedCommandBarPicks.merging(picks, into: ranking)
        guard merged != ranking else { return 0 }
        let added = merged.queriesToSelected.count - ranking.queriesToSelected.count
        ranking = merged
        scheduleRankingSave()
        return added
    }

    /// Chrome's Delete browsing data deleted history: the command bar forgets it too, and the
    /// archive (Cra's History) drops the tabs closed in that time.
    func clearHistory(_ range: BrowsingDataClear.Range) {
        (history, ranking) = BrowsingDataClear.clearing(range, history: history, ranking: ranking)
        archive = BrowsingDataClear.keptArchive(archive, clearing: range)
        archiveChanged = false
        if let pending = secondaryLoad {
            pending.historyClearedRanges.append(range)
            pending.archiveClearedRanges.append(range)
            pending.historySaveNow = true
            pending.rankingSaveNow = true
            pending.archiveSaveNow = true
        } else {
            historyFile.saveNow(Array(history.values))
            rankingFile.saveNow(ranking)
            archiveFile.saveNow(archive)
            archiveGrowth = ArchiveGrowth(added: 0)
        }
        touch()
        CraLog.note("history cleared (\(range == .allTime ? "all time" : "a time range"))")
    }

    /// Arc's Delete Suggestion in the command bar (#779): the page leaves `profile`'s history.json entry and the
    /// picks learned for it (CraCore SuggestionDeletion). The bar deletes it from the profile's Chromium history too.
    /// Both files are written at once but off the main thread: waiting for them held the bar ~30 ms with a 1.5 MB
    /// history.json (#2223), and the page still leaves the disk within a moment.
    func deleteHistoryPage(_ url: String, profile: UUID?) {
        (history, ranking) = SuggestionDeletion.deleting(url, profile: profile, history: history, ranking: ranking)
        if let pending = secondaryLoad {
            pending.historyDeleted.append((url, profile))
            pending.historyNeedsSave = true
            pending.rankingNeedsSave = true
        } else {
            historyFile.save(Array(history.values), delay: 0)
            rankingFile.save(ranking, delay: 0)
        }
        touch()
    }

    /// Visits to `urls` deleted on the chrome://history of the profile in `profilePath` (nil: Default). Chromium has
    /// written its History by the time the page says so, and what it still has there decides which of them Cra forgets
    /// (CraCore DeletedHistoryPages). A page that is gone leaves the archive too, where ⌘T would still find it, as with
    /// Delete browsing data. A History that can't be read, also half a second later, says of none that it is gone, so the
    /// archive stays as it is. A container's (#1535) changes nothing: Cra's history isn't kept per container.
    func forgetPagesDeletedInHistory(_ urls: [String], profilePath: String?, done: (@MainActor () -> Void)? = nil) {
        let profile = profileID(path: profilePath)
        guard profile != nil || profilePath == nil else { done?(); return }
        whenSecondaryLoaded { [weak self] in
            guard let self else { return }
            let copies = self.archive.filter { a in
                CommandBarProfileScope.suggests(a, spaceProfile: { self.liveProfile(space: $0) }, on: profile)
            }
            let known = Set(urls).intersection(Set(self.history.keys).union(copies.compactMap { $0.item.tab?.url }))
            guard !known.isEmpty else { done?(); return }
            let folder = profilePath.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
            DispatchQueue.global(qos: .userInitiated).async {
                let file = folder.appendingPathComponent("History")
                var left = Self.chromiumVisits(to: known, in: file)
                if left == nil {
                    Thread.sleep(forTimeInterval: 0.5)
                    left = Self.chromiumVisits(to: known, in: file)
                }
                DispatchQueue.main.async { [left] in
                    let now = DeletedHistoryPages.forgetting(known, left: left, profile: profile, history: self.history, ranking: self.ranking)
                    (self.history, self.ranking) = (now.history, now.ranking)
                    self.historyFile.save(Array(self.history.values), delay: 0)
                    self.rankingFile.save(self.ranking, delay: 0)
                    self.removeFromArchive(copies.filter { $0.item.tab.map { now.gone.contains($0.url) } ?? false }.map(\.id))
                    self.touch()
                    if left == nil {
                        CraLog.fault("Chromium's History can't be read: \(known.count) pages deleted on chrome://history left Cra's, their archived tabs stay")
                    } else {
                        CraLog.note("history: \(now.gone.count) pages deleted on chrome://history left Cra's too")
                    }
                    done?()
                }
            }
        }
    }

    /// The visits a Chromium History has left of each of `urls`; a page with none is left out. nil when it can't be read.
    nonisolated private static func chromiumVisits(to urls: Set<String>, in file: URL) -> [String: DeletedHistoryPages.Visits]? {
        guard let db = SQLiteSnapshot(copying: file) else { return nil }
        var out: [String: DeletedHistoryPages.Visits] = [:]
        for url in urls {
            guard let rows = db.allRows(DeletedHistoryPages.query(url)) else { return nil }
            out[url] = DeletedHistoryPages.visits(rows.first)
        }
        return out
    }

    func recordCommandUse(_ id: String) {
        ranking.commandUsage[id, default: 0] += 1
        scheduleRankingSave()
    }
}


/// Tab containers (#1535): a tab's cookies, site storage and cache kept in a Chromium folder of its own
/// (TabContainer), so two accounts of one site can be open side by side.
extension SidebarStore {
    /// The container a tab's pages load in; nil for none, a removed one, and incognito.
    func container(ofItem id: UUID) -> TabContainer? {
        guard let tab = items[id]?.tab, tab.containerID != nil else { return nil }
        return TabContainerRule.container(of: tab.containerID, in: tabContainers, incognito: isIncognito(item: id))
    }

    func container(_ id: UUID?) -> TabContainer? { TabContainerRule.container(of: id, in: tabContainers) }

    /// Its Chromium folder, beside Default and the spaces' profiles.
    func containerPath(_ c: TabContainer) -> String {
        AppPaths.chromiumCache.appendingPathComponent(c.directoryName, isDirectory: true).path
    }

    /// Every container's Chromium folder name; none while the starters are untouched, as none of them has a folder yet.
    var containerFolders: [String] { tabContainersChanged ? tabContainers.map(\.directoryName) : [] }

    /// Every Chromium folder Cra loads pages in besides Default: the profiles', then the containers', for the
    /// settings Cra keeps in each one (dark websites, shared extensions and the like).
    var chromiumFolders: [String] { profiles.map(\.directoryName) + containerFolders }

    /// Default (nil), then `chromiumFolders` as paths.
    var chromiumProfilePaths: [String?] {
        [nil] + chromiumFolders.map { AppPaths.chromiumCache.appendingPathComponent($0, isDirectory: true).path }
    }

    /// The containers Move to Container ▸ lists for a tab: its space's profile's (#2012), Firefox's four for Default from
    /// the start, as Ardia starts out too.
    func containersForMenu(item id: UUID) -> [TabContainer] {
        SpaceContainerRule.containers(forProfile: spaceID(ofItem: id).flatMap { spaces[$0]?.profileID }, in: tabContainers)
    }

    /// Default's containers, the list a space on Default offers.
    var containersForMenu: [TabContainer] { SpaceContainerRule.containers(forProfile: nil, in: tabContainers) }

    /// The containers a space lists (its profile's, #2012).
    func containers(forSpace sid: UUID) -> [TabContainer] {
        SpaceContainerRule.containers(forProfile: spaces[sid]?.profileID, in: tabContainers)
    }

    /// Puts tabs in `c`, one of `containersForMenu`.
    func moveTabs(_ ids: [UUID], to c: TabContainer?, offered: [TabContainer]) {
        setContainer(c?.id, forTabs: ids)
    }

    /// Puts tabs in a container (nil: none). Their pages reload in its folder, as a space moved to another
    /// profile does: the window's refresh unloads a page in the wrong folder (BrowserManager.pruneMissingTabs).
    /// A tab goes only in a container of its space's profile (#2012).
    func setContainer(_ containerID: UUID?, forTabs ids: [UUID]) {
        let cid = container(containerID)?.id
        let cProfile = container(cid)?.profileID
        var changed = false
        for id in ids {
            guard var it = items[id], var t = it.tab, t.containerID != cid, !isIncognito(item: id),
                  cid == nil || (offersContainers(item: id) && spaceID(ofItem: id).flatMap { spaces[$0] }?.profileID == cProfile)
            else { continue }
            t.containerID = cid
            it.data = .tab(t)
            items[id] = it
            changed = true
        }
        guard changed else { return }
        if cid != nil { tabContainersChanged = true }  // a starter in use has a folder now: keep the list
        touch()
    }

    /// Whether a space offers containers: every space but incognito, its profile's (#2012).
    func offersContainers(space sid: UUID?) -> Bool {
        guard let sid, let s = spaces[sid] else { return false }
        return SpaceContainerRule.offers(spaceProfile: s.profileID, incognito: isIncognito(space: sid))
    }

    func offersContainers(item id: UUID) -> Bool { offersContainers(space: spaceID(ofItem: id)) }

    /// Move to Container ▸ on this tab's menu: offered, or hidden in incognito.
    func containerMenuRow(item id: UUID) -> SpaceContainerRule.MenuRow {
        guard let sid = spaceID(ofItem: id), let s = spaces[sid] else { return .hidden }
        return SpaceContainerRule.menuRow(spaceProfile: s.profileID, incognito: isIncognito(space: sid),
                                          enabled: settings.tabContainersEnabled, inContainer: container(ofItem: id) != nil)
    }

    /// The space's tabs in another profile's containers (#2012), in sidebar order: its favorites, pinned and Today tabs, in
    /// folders and splits too.
    func containerTabs(inSpace sid: UUID) -> [UUID] {
        guard let s = spaces[sid] else { return [] }
        return [s.favoritesContainerID, s.pinnedContainerID, s.todayContainerID].flatMap { tabs(under: $0) }
            .filter { container(ofItem: $0.id).map { $0.profileID != s.profileID } ?? false }.map(\.id)
    }

    /// Every tab of the space in a container, its profile's or another's (cra://debug?containerSpaces).
    func allContainerTabs(inSpace sid: UUID) -> [UUID] {
        guard let s = spaces[sid] else { return [] }
        return [s.favoritesContainerID, s.pinnedContainerID, s.todayContainerID].flatMap { tabs(under: $0) }
            .filter { container(ofItem: $0.id) != nil }.map(\.id)
    }

    /// Whether the space asks what to do with its tabs in another profile's containers now (SpaceContainerRule.asks).
    func asksAboutContainerTabs(inSpace sid: UUID) -> Bool {
        // Cheap on every window refresh: a space on Default while every container is Default's, or one asked already,
        // walks none of its tabs.
        guard let s = spaces[sid], !containerQuestionAsked.contains(sid),
              s.profileID != nil || tabContainers.contains(where: { $0.profileID != nil }) else { return false }
        return SpaceContainerRule.asks(incognito: isIncognito(space: sid), otherProfileTabs: containerTabs(inSpace: sid).count,
                                       asked: containerQuestionAsked.contains(sid))
    }

    /// The profile the containers of the space's tabs in another profile's containers belong to: the first's.
    func containerTabsProfile(inSpace sid: UUID) -> UUID? {
        containerTabs(inSpace: sid).first.flatMap { container(ofItem: $0)?.profileID }
    }

    /// The space a window asks about now: the one it shows, else one a container tab was just dragged or moved into.
    func spaceToAskAboutContainers(window: UUID?) -> UUID? {
        let shown = focusedSpaceID(window: window)
        if asksAboutContainerTabs(inSpace: shown) { return shown }
        return orderedSpaces.lazy.map(\.id).first { self.containerQuestionDue.contains($0) && self.asksAboutContainerTabs(inSpace: $0) }
    }

    /// The space on the container's profile (`containerProfile`, nil for Default) a tab opened straight into a container
    /// goes to (SpaceContainerRule.spaceForContainerTab), made when there is none (#2012); nil from a standalone window
    /// (incognito, Blank Window).
    func spaceForContainerTab(window: UUID?, make: Bool = true, containerProfile: UUID? = nil) -> UUID? {
        let spaces = orderedSpaces.filter { !isStandalone(space: $0.id) }.map { (id: $0.id, profile: $0.profileID) }
        if let sid = SpaceContainerRule.spaceForContainerTab(focused: focusedSpaceID(window: window), spaces: spaces,
                                                             containerProfile: containerProfile) { return sid }
        guard make else { return nil }
        let made = createSpace(title: SpaceContainerRule.newSpaceTitle, emoji: "", focus: false).id
        if containerProfile != nil, profile(containerProfile) != nil { setProfile(containerProfile, forSpace: made) }
        return made
    }

    /// The question's "Move to a space on <profile>": the space's tabs in another profile's containers go to a space on
    /// that profile (one made when there is none) and keep their containers and sign-ins, each to its own profile's. A
    /// pane brings its split along. Returns the first such space.
    @discardableResult
    func moveContainerTabs(ofSpace sid: UUID, window: UUID?) -> UUID? {
        let ids = containerTabs(inSpace: sid)
        guard !ids.isEmpty else { return nil }
        var first: UUID?
        var byProfile: [UUID?: [UUID]] = [:]
        var order: [UUID?] = []
        for id in ids {
            let p = container(ofItem: id)?.profileID
            if byProfile[p] == nil { order.append(p) }
            byProfile[p, default: []].append(id)
        }
        for p in order {
            guard let target = spaceForContainerTab(window: window, containerProfile: p) else { continue }
            var seen = Set<UUID>()
            let units = (byProfile[p] ?? []).map { splitContaining($0)?.id ?? $0 }.filter { seen.insert($0).inserted }
            moveTabs(units, toSpace: target)
            if first == nil { first = target }
        }
        return first
    }

    /// The question's "Keep in <space>": the tabs leave their containers and load again with the space's sign-ins.
    func keepContainerTabs(inSpace sid: UUID) { setContainer(nil, forTabs: containerTabs(inSpace: sid)) }

    @discardableResult
    func addContainer(name: String, color: TabContainer.Color, profileID: UUID? = nil) -> TabContainer {
        let c = TabContainer(name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Container" : name, color: color,
                             profileID: profile(profileID)?.id)
        tabContainers.append(c)
        tabContainersChanged = true
        touch()
        return c
    }

    func updateContainer(_ c: TabContainer) {
        guard let i = tabContainers.firstIndex(where: { $0.id == c.id }) else { return }
        tabContainers[i] = c
        tabContainersChanged = true
        touch()
    }

    /// Removes a container: its tabs load in their space's profile again, and its folder (cookies and all)
    /// goes at the next launch, as a deleted profile's does.
    func removeContainer(_ id: UUID) {
        guard let c = container(id) else { return }
        let tabs = items.values.filter { $0.tab?.containerID == id }.map(\.id)
        for tid in tabs {
            guard var it = items[tid], var t = it.tab else { continue }
            t.containerID = nil
            it.data = .tab(t)
            items[tid] = it
        }
        // A space whose default it was opens new tabs in none again (Discussion #1749).
        for (sid, var s) in spaces where s.defaultContainerID == id {
            s.defaultContainerID = nil
            spaces[sid] = s
        }
        tabContainers = TabContainerRule.removing(id, from: tabContainers)
        tabContainersChanged = true
        ProfileCleanup.schedule(c.directoryName)
        touch()
    }
}

extension SidebarStore {
    /// How many tabs closed in incognito windows ⇧⌘T can still bring back.
    var closedIncognitoTabs: Int { closedIncognito.total }

    /// Quick Actions stay outside settings sync. Separate string dictionaries keep URLs readable by older Cra versions.
    static var quickActionsFile: JSONStore<[String: String]> { JSONStore("quick-actions.json") }
    static var quickActionScriptsFile: JSONStore<[String: String]> { JSONStore("quick-action-scripts.json") }

    /// Saves an alias for `url`, in place of `replacing` when one is being edited; the message to show when it can't.
    func saveQuickAction(alias: String, url: String, replacing old: String? = nil) -> String? {
        saveQuickAction(alias: alias, action: .url(url), replacing: old)
    }

    func saveQuickAction(alias: String, action: QuickAction, replacing old: String? = nil) -> String? {
        waitForSecondaryLoad()
        var actions = quickActions
        let problem = actions.save(alias: alias, action: action, replacing: old)
        if problem == nil { setQuickActions(actions) }
        return problem
    }

    func removeQuickAction(_ alias: String) {
        waitForSecondaryLoad()
        var actions = quickActions
        actions.remove(alias)
        setQuickActions(actions)
    }

    private func setQuickActions(_ actions: QuickActions) {
        guard actions != quickActions else { return }
        quickActions = actions
        _ = Self.quickActionsFile.saveNow(actions.destinations)
        _ = Self.quickActionScriptsFile.saveNow(actions.scripts)
    }
}

/// archive.json, and the tabs archived since it was last written whole in archive-recent.json (ArchiveRecent). Saves are
/// asked for on the main thread; what is on disk is read and written on `persistenceQueue`, but for `load` at launch.
final class ArchiveFile: @unchecked Sendable {
    private let whole = JSONStore<[ArchivedItem]>("archive.json", prettyPrinted: false)
    private let recent = JSONStore<ArchiveRecent>("archive-recent.json", prettyPrinted: false)
    /// archive.json as this store read or wrote it; nil: the next save writes it whole.
    private var base: (checksum: String, stamp: FileStamp)?
    /// How many of the entries counted as new `base` already has: they were asked for alone, but it had to be written whole.
    private var alreadyInBase = 0
    private var waiting: DispatchWorkItem?
    private var make: (() -> (archive: [ArchivedItem], added: Int?)?)?

    /// The archive, and how many of its first entries are in the small file.
    func load(read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> (archive: [ArchivedItem], recentCount: Int) {
        let stamp = FileStamp(whole.url)
        let loaded = whole.loadWithData(or: { [] }, read: read)
        let checksum = loaded.data.map { WrittenFile.checksum(SHA256.hash(data: $0)) }
        let saved = FileManager.default.fileExists(atPath: recent.url.path)
            ? recent.load(or: { ArchiveRecent(base: "", entries: []) }) : nil
        if !loaded.corrupt, let checksum, let stamp { base = (checksum, stamp) }
        let joined = ArchiveRecent.joined(saved, whole: loaded.value, wholeChecksum: checksum, wholeUnreadable: loaded.corrupt)
        guard loaded.corrupt, joined.recentCount > 0 else { return joined }
        // They have no archive.json to belong to any more, so the next launch would leave them out.
        persistenceQueue.sync { write(joined.archive, added: nil) }
        return (joined.archive, 0)
    }

    /// `make` runs on the main thread after `delay`, a later call starting the wait over: the archive, and how many of
    /// its first entries are all that is new (nil: write it whole).
    func save(delay: TimeInterval, make: @escaping () -> (archive: [ArchivedItem], added: Int?)?) {
        waiting?.cancel()
        self.make = make
        let work = DispatchWorkItem { [weak self] in
            guard let self, let next = self.take() else { return }
            persistenceQueue.async { self.write(next.archive, added: next.added) }
        }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Writes a save still waiting out its delay before returning.
    func flush() {
        guard let next = take() else { return }
        persistenceQueue.sync { write(next.archive, added: next.added) }
    }

    /// Schedules any waiting archive save immediately on `persistenceQueue` without blocking the caller.
    func flushAsync() {
        guard let next = take() else { return }
        persistenceQueue.async { [self] in write(next.archive, added: next.added) }
    }

    /// Writes archive.json whole before returning (quit, cleared history).
    func saveNow(_ archive: [ArchivedItem]) {
        _ = take()
        persistenceQueue.sync { write(archive, added: nil) }
    }

    private func take() -> (archive: [ArchivedItem], added: Int?)? {
        waiting?.cancel()
        waiting = nil
        defer { make = nil }
        return make?()
    }

    private func write(_ archive: [ArchivedItem], added: Int?) {
        // Only in front of the archive.json that is there: another one, or none, is written whole.
        if let added, let base, FileStamp(whole.url) == base.stamp,
           recent.write(ArchiveRecent(base: base.checksum, entries: Array(archive.prefix(added - alreadyInBase)))) { return }
        base = nil
        alreadyInBase = added ?? 0
        guard whole.write(archive), let written = whole.written else { return }
        base = (WrittenFile.checksum(written.digest), written.stamp)
        // Its entries are in the whole file now. Left behind by a crash here, its checksum is another file's.
        for url in [recent.url, recent.url.appendingPathExtension("bak")] { try? FileManager.default.removeItem(at: url) }
    }
}
