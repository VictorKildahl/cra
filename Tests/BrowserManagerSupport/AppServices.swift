import AppKit
import CraEngine

/// Records each sheet the manager puts up; a test answers it with `answer(_:)` or closes it.
@MainActor final class AppDialog {
    static var presented: [AppDialog] = []
    let title: String
    private(set) var completion: ((NSApplication.ModalResponse) -> Void)?
    var isUp: Bool { completion != nil }
    init(title: String, actions: [DialogAction], question: String? = nil, symbol: String = "") { self.title = title }
    /// The prompt from the site controls (#943), recorded as the card is.
    var onEnd: (() -> Void)?
    func present(from anchor: NSRect, in window: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        present(over: window, completion: completion)
    }
    func present(over window: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        self.completion = completion
        Self.presented.append(self)
    }
    /// The permission card (#371) records itself the same way, with the page it sits on.
    private(set) var anchor: NSView?
    func present(relativeTo rect: NSRect, of view: NSView, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        anchor = view
        present(over: view.window ?? NSWindow(), completion: completion)
    }
    /// The production sheet's close(): ends it as Escape would (.abort) when nothing was chosen.
    func close() { answer(.abort) }
    func answer(_ response: NSApplication.ModalResponse) {
        let done = completion
        completion = nil
        let ended = onEnd
        onEnd = nil
        ended?()
        done?(response)
    }
}

/// The manager's permission popover (#371) is recorded with the sheets, so #286's test reads both.
typealias PermissionPopover = AppDialog

// Unrelated shell services required to typecheck the complete production manager.
// The tab store deliberately remains observable so stale callbacks can be asserted.
struct TestTab { var url: String; var savedTitle = ""; var muted = false; var faviconKey: String?; var themeColor: String?; var activeTabBeforeCreationID: UUID?; var referrerID: UUID? }
struct TestItem {
    let id: UUID
    var tab: TestTab?
    var parentID: UUID?
    var children: [UUID] = []
    var isEmptyTab = false
    var isSplit = false
    var isTab: Bool { tab != nil }
}
enum TestRoot { case today }
@MainActor final class BlockLists {
    static let shared = BlockLists()
    /// What the lists hide on a host, as a case sets it: the hiding stylesheet and the procedural selectors.
    var styles: [String: String] = [:]
    var procedurals: [String: [String]] = [:]
    func isPaused(url: String) -> Bool { false }
    /// Settings ▸ Privacy ▸ Ad blocker, as a case sets it.
    var adBlocker = AdBlocker.cra
    func blocks(on engine: PageEngine) -> Bool { adBlocker.blocker(on: engine) == .cra }
    /// The pop-ups a case's `$popup` rules stop, by address, and the page each was asked from (PopupFilters).
    var stoppedPopups: Set<String> = []
    private(set) var popupOpeners: [String] = []
    func blocksPopup(url: String, opener: String) -> Bool {
        popupOpeners.append(opener)
        return stoppedPopups.contains(url)
    }
    func style(for host: String) -> String { styles[host] ?? "" }
    func procedural(for host: String) -> [String] { procedurals[host] ?? [] }
}
/// The filter lists' page scripts (#845): the selectors named, so a case can see which ran.
@MainActor enum FilterPageScripts {
    static func proceduralExpression(_ selectors: [String]) -> String? { "cra-procedural:" + selectors.joined(separator: ",") }
}

/// CraCore's LinkTabPlacement as the manager names it: its slot is the stub store's, and its order for a page's new
/// tab (LinkTabPlacement+Popups.swift) is the real one.
enum LinkTabPlacement { typealias Slot = SidebarStore.LinkSlot }
@MainActor final class SidebarStore {
    static let documentReplaced = Notification.Name("CraSidebarDocumentReplaced")
    struct Settings {
        var autoPictureInPicture = false
        /// Hosts whose Site Control Center switch turned automatic Picture in Picture off.
        var autoPictureInPictureOff: Set<String> = []
        func allowsAutoPictureInPicture(url: String) -> Bool {
            autoPictureInPicture && !autoPictureInPictureOff.contains(URL(string: url)?.host ?? "")
        }
        var shareThemeWithWebsites = true
        var removesAdblockWarnings = false
        var blockCookieBanners = false
        var blockAdsAndTrackers = true
        var littleWindowOnOptionCommandClick = false
        /// Settings ▸ Links ▸ a middle click in a split adds a pane (#498), off by default.
        var splitMiddleClickAddsPane = false
        /// Settings ▸ Links ▸ "Open background tabs below the current tab" (#532), on by default.
        var backgroundTabsBelowCurrent = true
        /// Settings ▸ Links ▸ "Keep links in pinned folders", off by default.
        var linksStayInPinnedFolders = false
        var reuseExistingTabs = false
        /// Settings ▸ Tabs ▸ "New tabs at the top", on by default.
        var newTabsAtTop = true
        /// Settings ▸ Tabs ▸ "Always keep these sites active" (#458), by host; AppSettings matches subdomains.
        var keepActiveHosts: Set<String> = []
        /// Only the island reads playback time. Expanded Arc cards may ask for the cover.
        var nowPlayingStyle: NowPlayingStyle = .arc
        var nowPlayingArtworkGradient = false
        /// Settings ▸ Privacy ▸ "Translate with Google" (#1311), off by default.
        var translateWithGoogle = false
        /// Settings ▸ Advanced ▸ "Full-screen videos in their own Space" (FullscreenVideoSpaces), off by default.
        var fullscreenVideosOwnSpace = false
        func keepsActive(url: String) -> Bool { keepActiveHosts.contains(URL(string: url)?.host ?? "") }
        var defaultLinkDestination: LinkDestination = .littleWindowInUse
        var linkRoutes: [LinkRoute] = []
        /// Settings ▸ Pages ▸ Dark websites and its sites kept light (#1452), by host; AppSettings matches subdomains.
        var darkenWebsites = false
        var keptLightHosts: Set<String> = []
        func keptLightCSS(url: String) -> String {
            darkenWebsites && keptLightHosts.contains(URL(string: url)?.host ?? "") ? KeptLightPage.css : ""
        }
    }
    func cookieBannerCSS(item: UUID) -> String? { settings.blockCookieBanners ? "#onetrust-banner-sdk { display: none !important; }" : nil }
    func themeDataCSS(item: UUID, systemDark: Bool) -> String? {
        settings.shareThemeWithWebsites ? ":root { --arc-palette-title: #211A00FF; }" : nil
    }
    var settings = Settings()
    var items: [UUID: TestItem] = [:]
    func item(_ id: UUID) -> TestItem? { items[id] }
    var focusedSpace = UUID()
    func focusedSpaceID(window: UUID?) -> UUID { focusedSpace }
    var spaces: Set<UUID> = []
    func space(_ id: UUID) -> UUID? { (spaces.contains(id) || id == focusedSpace) ? id : nil }
    var standaloneSpaces: Set<UUID> = []
    var standaloneWindows: Set<UUID> = []
    func isStandalone(space id: UUID?) -> Bool { id.map { standaloneSpaces.contains($0) || incognitoItems.contains($0) } ?? false }
    func isStandalone(window id: UUID?) -> Bool { id.map(standaloneWindows.contains) ?? false || isStandalone(space: focusedSpace) }
    /// Tabs of a locked space (Discussion #929).
    var lockedItems: Set<UUID> = []
    func isLocked(item id: UUID) -> Bool { lockedItems.contains(id) }
    var pinnedItems: Set<UUID> = []
    var favoriteItems: Set<UUID> = []
    func isPinned(_ id: UUID) -> Bool { pinnedItems.contains(id) || favoriteItems.contains(id) }
    func isFavorite(_ id: UUID) -> Bool { favoriteItems.contains(id) }
    var incognitoItems: Set<UUID> = []
    func isIncognito(item: UUID) -> Bool { incognitoItems.contains(item) }
    var profilePaths: [UUID: String] = [:]
    var spaceProfiles: [UUID: String] = [:]
    func profilePath(space sid: UUID) -> String? { spaceProfiles[sid] }
    func profilePath(item: UUID) -> String? {
        if let path = profilePaths[item] { return path }
        return itemSpaces[item].flatMap { spaceProfiles[$0] }
    }
    func profileDirectoryName(item: UUID) -> String { "Default" }
    func profileID(item: UUID) -> UUID? { nil }
    /// A tab's container (#1535): the harness's tabs are in none unless a case puts one in, so Delete browsing data
    /// clears Cra's history as before.
    var itemContainers: [UUID: TabContainer] = [:]
    func container(ofItem id: UUID) -> TabContainer? { itemContainers[id] }
    var itemSpaces: [UUID: UUID] = [:]
    func reusableTab(for url: String, in spaceID: UUID, referrer: UUID? = nil, fresh: Bool = false,
                     window: UUID? = nil) -> UUID? {
        guard settings.reuseExistingTabs, !isStandalone(window: window), !isStandalone(space: spaceID) else { return nil }
        let profile = referrer.flatMap { profilePath(item: $0) } ?? profilePath(space: spaceID)
        let candidates = items.values.filter { itemSpaces[$0.id] == spaceID }.compactMap { item -> TabReuse.Candidate? in
            guard let tab = item.tab else { return nil }
            return TabReuse.Candidate(id: item.id, url: tab.url, profile: profilePath(item: item.id))
        }
        return TabReuse.match(url, profile: profile, candidates: candidates)
    }
    /// Favorites every space shares (#154): as SidebarStore's, one is in the window's space.
    var sharedFavoriteItems: Set<UUID> = []
    func spaceID(ofItem id: UUID) -> UUID? { sharedFavoriteItems.contains(id) ? focusedSpace : itemSpaces[id] }
    var selectedTabPerSpace: [UUID: UUID] = [:]
    func splitContaining(_ id: UUID) -> TestItem? {
        guard let p = items[id]?.parentID, let parent = items[p], parent.isSplit else { return nil }
        return parent
    }
    func paneID(for tabID: UUID, in split: TestItem) -> UUID? {
        if split.children.contains(tabID) { return tabID }
        return split.children.first { items[$0]?.tab?.activeTabBeforeCreationID == tabID }
    }
    /// A split's panes, as SidebarStore reads them (#498): the tab alone when it isn't in one.
    func paneTabIDs(for tabID: UUID) -> [UUID] { splitContaining(tabID)?.children ?? [tabID] }
    var splitPaneLimit: Int { 4 }
    /// The panes a middle click in a split added (#498), in order.
    var linkPanes: [String] = []
    func openLinkInSplit(_ url: String, from tabID: UUID, window: UUID? = nil) -> TestItem? {
        guard paneTabIDs(for: tabID).count < splitPaneLimit else { return nil }
        linkPanes.append(url)
        return createTab(url: url)
    }
    func rootContainer(of: UUID) -> TestRoot? { nil }
    /// The slot below a link's source tab (#532); CraCore's LinkTabPlacementTests pin where it is.
    struct LinkSlot { let parent: UUID; let index: Int }
    /// The slots asked for, in order, each answered with `linkSlot` (nil: where new tabs go), with the space whose Today a
    /// pinned tab's or a favorite's later links line up in.
    var linkSlotRequests: [(source: UUID, afterEarlierLinks: Bool, space: UUID?)] = []
    var linkSlot: LinkSlot?
    /// Settings ▸ Links ▸ "Group links you ⌘-click" (#999) is off in these tests: no link is grouped.
    func linkGroupSlot(for source: UUID) -> LinkSlot? { nil }
    func linkOpenedUngrouped(_ tab: UUID, from source: UUID) {}
    /// Settings ▸ Links ▸ "⌥⇧-click opens tab in group": the clicks asked about, in order, each answered with
    /// `groupLinkClick` (nil: the click stays a Shift-click); CraCore's GroupLinkClickTests pin the rule.
    var groupLinkClickRequests: [(url: String, source: UUID, clickModifiers: UInt, clickAge: TimeInterval)] = []
    var groupLinkClick: LinkSlot?
    func groupLinkClickSlot(_ url: String, from source: UUID, clickModifiers: UInt, clickAge: TimeInterval) -> LinkSlot? {
        groupLinkClickRequests.append((url, source, clickModifiers, clickAge))
        return groupLinkClick
    }

    func linkTabSlot(below source: UUID, afterEarlierLinks: Bool, space: UUID? = nil) -> LinkSlot? {
        linkSlotRequests.append((source, afterEarlierLinks, space))
        return linkSlot
    }
    /// The Tidy Tabs group slot (LinkTabPlacement.inTabGroup), or on cards where new tabs go in any group (inGroup): the sources
    /// asked for, in order, each answered with `tabGroupSlot` (nil: the source isn't in a group).
    var tabGroupSlotRequests: [UUID] = []
    var tabGroupSlot: LinkSlot?
    func linkTabGroupSlot(for source: UUID) -> LinkSlot? {
        tabGroupSlotRequests.append(source)
        return tabGroupSlot
    }
    /// Settings ▸ Links ▸ "Keep links in pinned folders": the sources asked for, in order, each answered with
    /// `pinnedFolderSlot` (nil: the source isn't in a pinned folder); CraCore's LinkTabPlacementTests pin the rule.
    var pinnedFolderSlotRequests: [UUID] = []
    var pinnedFolderSlot: LinkSlot?
    func pinnedFolderLinkSlot(for source: UUID) -> LinkSlot? {
        pinnedFolderSlotRequests.append(source)
        return pinnedFolderSlot
    }
    /// The error page's title a tab's row shows while it shows one (SidebarItem.errorPageTitle), never saved.
    var errorPageTitles: [UUID: String] = [:]
    func setMuted(_ id: UUID, _ muted: Bool) { items[id]?.tab?.muted = muted }

    func updateTab(_ id: UUID, url: String? = nil, title: String? = nil, errorPage: Bool = false) {
        if let url { items[id]?.tab?.url = url }
        guard let title else { return }
        if errorPage { errorPageTitles[id] = title } else { errorPageTitles[id] = nil; items[id]?.tab?.savedTitle = title }
    }
    func endErrorPage(_ id: UUID) { errorPageTitles[id] = nil }
    func setThemeColor(_ id: UUID, _ hex: String) { items[id]?.tab?.themeColor = hex }
    func setFaviconKey(_ id: UUID, _ key: String) { items[id]?.tab?.faviconKey = key }
    /// The URLs a finished load counted as visits, in order.
    var visits: [String] = []
    func recordVisit(url: String, title: String, profile: UUID?) { visits.append(url) }
    /// The titles a page set while it loaded or just after, by the visit they went to (HistoryTitle, PR #1029).
    var retitled: [(url: String, title: String)] = []
    func retitleVisit(url: String, title: String) { retitled.append((url, title)) }
    func clearHistory(_ range: BrowsingDataClear.Range) {}
    func forgetPagesDeletedInHistory(_ urls: [String], profilePath: String?) {}
    /// The tabs selected, in order (Picture in Picture's Back to Tab selects; Minimize doesn't),
    /// and the space each selection asked for (#843).
    private(set) var selections: [UUID] = []
    private(set) var selectedSpaces: [UUID?] = []
    func selectTab(_ id: UUID, in space: UUID? = nil, window: UUID?) {
        let sid = space ?? itemSpaces[id] ?? focusedSpace
        focusedSpace = sid
        selectedTabPerSpace[sid] = id
        selections.append(id)
        selectedSpaces.append(space)
    }
    var unreadItems: Set<UUID> = []
    func markUnread(_ id: UUID, _ unread: Bool) {
        if unread { unreadItems.insert(id) } else { unreadItems.remove(id) }
    }
    var movedTabs: [(id: UUID, toSpace: UUID, followed: Bool)] = []
    func moveTab(_ id: UUID, toSpace sid: UUID) {
        guard items[id]?.isTab == true, space(sid) != nil else { return }
        itemSpaces[id] = sid
        movedTabs.append((id, sid, false))
    }
    func selectedTabID(window: UUID?) -> UUID? { selectedTabPerSpace[focusedSpace] }
    /// As the app's: the window follows only the tab it has selected; any other tab moves on its own.
    func rerouteTab(_ id: UUID, toSpace sid: UUID, window: UUID?) {
        guard items[id]?.isTab == true, !isPinned(id), space(sid) != nil, !isStandalone(space: sid) else { return }
        guard selectedTabID(window: window) == id else { return moveTab(id, toSpace: sid) }
        let from = itemSpaces[id]
        let previous = items[id]?.tab?.activeTabBeforeCreationID
        itemSpaces[id] = sid
        if let from, from != sid, selectedTabPerSpace[from] == id {
            selectedTabPerSpace[from] = previous.flatMap { itemSpaces[$0] == from ? $0 : nil }
        }
        focusedSpace = sid
        selectedTabPerSpace[sid] = id
        movedTabs.append((id, sid, true))
    }
    /// Where each tab was created: the parent and index it was given (nil, nil: where new tabs go).
    var createdAt: [UUID: (parent: UUID?, index: Int?)] = [:]
    @discardableResult
    func createTab(url: String, in space: UUID? = nil, select: Bool = false,
                   parent: UUID? = nil, index: Int? = nil, window: UUID? = nil, referrer: UUID? = nil) -> TestItem {
        let sid = space ?? focusedSpace
        spaces.insert(sid)
        let previous = selectedTabPerSpace[sid]
        let item = TestItem(id: UUID(), tab: TestTab(url: url, activeTabBeforeCreationID: previous, referrerID: referrer))
        items[item.id] = item
        createdAt[item.id] = (parent, index)
        itemSpaces[item.id] = sid
        if select {
            focusedSpace = sid
            selectedTabPerSpace[sid] = item.id
        }
        return item
    }
}
typealias AppSettings = SidebarStore.Settings
/// The extensions turned on in the Default profile.
@MainActor final class ExtensionStore {
    struct Entry { let extensionID: String }
    static let shared = ExtensionStore()
    var entries: [Entry] = []
    func entries(inProfile name: String) -> [Entry] { entries }
    func proxyLine(inProfile name: String) -> String { "not set by an extension" }
    /// The profiles a loaded page asked for Web Store installs in (#203), in order.
    var webStoreProfiles: [String] = []
    func installFromWebStore(using browser: CraBrowser, profile: String) { webStoreProfiles.append(profile) }
    /// The profiles a loaded page brought its shared extensions up to date in (discussion #595), in order.
    var sharedProfiles: [String] = []
    func reconcileShared(profile: String, using browser: CraBrowser? = nil) { sharedProfiles.append(profile) }
    /// The container folders a loaded page brought the profiles' extensions to (#1535), in order.
    var containerFolders: [String] = []
    func reconcileContainer(_ folder: String, using browser: CraBrowser? = nil) { containerFolders.append(folder) }
}
enum BrowsingDataClear {
    enum Range { case allTime }
    static func historyRange(messageJSON: String, now: Date) -> Range? { nil }
    struct WebKitClear {}
    static func webKitClear(messageJSON: String, now: Date) -> WebKitClear? { nil }
}
enum TabSwitcherMetrics { static let thumbnail = NSSize(width: 320, height: 200) }
enum HitchMonitor { static func mark(_ event: String) {} }
/// BrowserManager wakes a profile's sleeping filter worker when a page opens (#2145); the harness has no filters.
enum ChromiumFilterLists { @MainActor static func syncIfNeeded(for browser: CraBrowser) {} }
/// A committed page lets its own redirect to another app ask once again (#560); no sheets here.
@MainActor enum AppLinkPrompt { static func pageLoaded(_ browser: CraBrowser) {} }
@MainActor
enum MCPPage {
    private static var blockerStore = MCPBlockerStore<ObjectIdentifier>()
    static func blocker(of browser: CraBrowser) -> MCPBlocker? { blockerStore.current(for: ObjectIdentifier(browser)) }
    @discardableResult static func noteBlocker(_ blocker: MCPBlocker, for browser: CraBrowser) -> UUID {
        blockerStore.set(blocker, for: ObjectIdentifier(browser))
    }
    static func finishBlocker(for browser: CraBrowser, token: UUID, state: MCPBlocker.State) {
        blockerStore.finish(for: ObjectIdentifier(browser), token: token, state: state)
    }
    static func clearBlocker(for browser: CraBrowser, token: UUID? = nil) {
        blockerStore.clear(for: ObjectIdentifier(browser), token: token)
    }
    static func didNavigateMainFrame(for browser: CraBrowser) {
        blockerStore.didNavigate(for: ObjectIdentifier(browser), isMainFrame: true)
    }
    static func removeBlocker(for browser: CraBrowser) {
        blockerStore.remove(for: ObjectIdentifier(browser))
    }
}
enum EmbeddedPages {
    static var viewsByHost: [ObjectIdentifier: [NSView]] = [:]
    static func isHost(_ window: NSWindow) -> Bool { viewsByHost[ObjectIdentifier(window)] != nil }
    static func pageViews(of window: NSWindow) -> [NSView]? { viewsByHost[ObjectIdentifier(window)] }
}
/// The engine's DevTools in a card (Sources/Cra/UI/Windows/EmbeddedDevTools.swift): the same rule for whose they
/// are, and no card here, so no frontend is ever in one.
@MainActor enum EmbeddedDevTools {
    final class Holder: NSView {}
    static func applies(to browser: CraBrowser?) -> Bool {
        guard let browser else { return false }
        return browser.hostWindow == nil && !(browser is WebKitBrowser)
    }
    static func holder(of w: NSWindow?) -> Holder? { nil }
}
final class LiveFolderManager {
    static let shared = LiveFolderManager()
    func pageChanged(tab: UUID, to url: String) {}
}
struct PictureInPictureActions {
    var backToTab: () -> Void
    var togglePlayback: () -> Void
    var skip: (Double) -> Void
    var seek: (Double) -> Void
    var close: () -> Void
    var minimize: () -> Void = {}
    var captions: (String, @escaping (String?) -> Void) -> Void = { _, _ in }
}
final class PictureInPictureChrome {
    static let shared = PictureInPictureChrome()
    var actions: PictureInPictureActions?
    var isPlaying = false
    var time: (position: Double, duration: Double) = (0, 0)
    var address = ""
    /// Whether Chromium's video window is up (#2210): a test puts one up or takes it away.
    var windowUp = false
    func videoEntered() {}
    func videoLeft() {}
}
/// Document Picture in Picture windows on screen (Sources/Cra/UI/PictureInPicture): here none, for the call's log lines.
final class DocumentPictureInPictureSpring {
    static let shared = DocumentPictureInPictureSpring()
    func readout() -> String { "windows=0" }
    static func windows() -> [NSObject] { [] }
}
/// The WebKit page (Sources/Cra/Services/WebKit/WebKitBrowser.swift): here only its type, which
/// is what PageEngines and BrowserManager decide on.
final class WebKitBrowser: CraBrowser {
    var isContentFullscreen = false
    var serviceName = ""
    var savedInteractionState: Data?
    /// Where a page that moved here for a protected video seeks to (the real page's user script).
    var resume: (url: String, seconds: Double)?
    convenience init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool, profilePath: String?,
                     interactionState: Data?, resume: (url: String, seconds: Double)? = nil) {
        self.init(frame: frame, url: url, delegate: delegate, incognito: incognito, profilePath: profilePath)
        savedInteractionState = interactionState
        self.resume = resume
    }
    /// Another tab's video went into Picture in Picture (#1309): how many times this page was asked to take its back.
    var leftPictureInPicture = 0
    func leavePictureInPicture() { leftPictureInPicture += 1 }
    /// The island player's artwork (#2045): the real page fetches it without cookies; here there is nothing to fetch.
    func fetchArtwork(_ url: URL) async -> Data? { nil }
}
/// WebKit's stores (Sources/Cra/Services/WebKit/WebKitStores.swift): here only what was copied in.
@MainActor
enum WebKitStores {
    static var added: [(cookies: [HTTPCookie], profilePath: String?, incognito: Bool)] = []
    static func add(_ cookies: [HTTPCookie], profilePath: String?, incognito isIncognito: Bool, done: @escaping @MainActor () -> Void) {
        added.append((cookies, profilePath, isIncognito))
        done()
    }
    static func clear(_ clear: BrowsingDataClear.WebKitClear, profilePath: String?) {}
    static func profileKey(_ profilePath: String?) -> String { profilePath ?? "Default" }
}

/// The extensions a page that won't load may wait for (extension-busy-stalls-pages.scenario runs the real one).
@MainActor
enum ExtensionPulseCheck {
    static func checkForStalledPage(_ browser: CraBrowser) {}
}
