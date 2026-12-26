import AppKit
import CraEngine

/// MCP stays attached to the live page when another window adopts it into a new TabRuntime.
@MainActor
extension CraBrowser {
    private static let agentFocusByBrowser = NSMapTable<CraBrowser, MCPPageFocus>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    var agentFocus: MCPPageFocus {
        if let focus = Self.agentFocusByBrowser.object(forKey: self) { return focus }
        let focus = MCPPageFocus()
        Self.agentFocusByBrowser.setObject(focus, forKey: self)
        return focus
    }

    func setCallLeftForPictureInPicture(_ left: Bool) {
        let wasEmulated = agentFocus.emulated
        agentFocus.callLeftForPictureInPicture = left
        guard agentFocus.emulated != wasEmulated, !isClosed else { return }
        sendDevToolsMethod("Emulation.setFocusEmulationEnabled",
                           params: agentFocus.emulated ? #"{"enabled":true}"# : #"{"enabled":false}"#) { _, _ in }
    }
}

/// One live Chromium browser for a tab. Tabs that have not been opened since
/// launch have no runtime; archiving a tab destroys its runtime.
@MainActor
final class TabRuntime {
    let tabID: UUID
    let browser: CraBrowser
    /// The saved referrer ID survives closing and restoring a tab. Only the original pair of pages counts for MCP.
    fileprivate weak var opener: TabRuntime? {
        didSet { openerGeneration = opener?.pageGeneration }
    }
    private var openerGeneration: Int?
    private var pageGeneration = 0

    func liveOpener(in store: SidebarStore, runtime: (UUID) -> TabRuntime?) -> UUID? {
        guard let opener, runtime(opener.tabID) === opener, opener.pageGeneration == openerGeneration,
              !discarded, !opener.discarded, !browser.isClosed, !opener.browser.isClosed,
              !browser.isIncognito, !opener.browser.isIncognito,
              browser.profilePath == opener.browser.profilePath,
              browser.profilePath == store.profilePath(item: tabID),
              opener.browser.profilePath == store.profilePath(item: opener.tabID) else { return nil }
        return opener.tabID
    }

    var closeQuestion: PageCloseAsk?
    /// Cra asked for the page loading now (a typed address, a tab opened for one), not a link in a page: a download it
    /// turns out to be was clicked nowhere (#1747). Over once a page commits.
    var addressLoad = false
    /// What Cra put on the page's document (PageStyle); a page from a Little Window brings its own.
    var style = PageStyle()
    var progress: Double = 0
    var lastCanGoBack: Bool?
    var lastCanGoForward: Bool?
    /// Ask on Page has nothing read of this page until the load under way ends, a frame's too: the window reads it then.
    var askOnPageAwaitsLoad = false
    /// Whether a title the page sets now goes in its history entry (HistoryTitle).
    var historyTitle = HistoryTitle()
    /// Whether the document showing now reported a title since it started (PageTitleAfterLoad, #1560).
    var titleSinceDocumentStarted = true
    /// Whether a title the page sets now names the tab: not the error page's (ErrorPageTitle).
    var errorPageTitle = ErrorPageTitle()
    /// The toolbar's colour as read off the page (ToolbarSampler), "" until read.
    var themeColor: String = ""
    /// The page finished a load that hasn't been read for the toolbar yet: it loaded behind,
    /// where it paints nothing, so it is read when it comes on screen (#629).
    var toolbarSamplePending = false
    /// The main-frame navigation (CraBrowser.navigationStarts) whose toolbar reading was started last: a load that ends on
    /// it was a frame's (an ad, a widget), and isn't read or captured again. Cleared when that reading is dropped.
    var readNavigation: Int?
    /// The main-frame navigation whose first load end was told and saved: later load ends on it are a frame's. Apart from
    /// `readNavigation`, which a page behind doesn't get until it is on screen. Cleared as a main document starts.
    var finishedNavigation: Int?
    /// The main-frame navigation whose reading stored `themeColor`: until a reading of the page the tab is on comes back,
    /// that color can be a site the tab has left (GroupAutoColor.swatch). 0 before the first, as navigationStarts is,
    /// while the color is the one the tab saved with its page.
    var toolbarReadLoad = 0
    /// Chrome's bars over the page: Cra's card draws them.
    var infoBars: [PageInfoBar] = []
    /// What the page paints behind its content ("#RRGGBB", "" until reported).
    var backgroundColor: String = ""
    /// Cra popped this tab's video out because the user left the tab (Arc's
    /// auto Picture in Picture); coming back brings the video home.
    var autoPictureInPicture = false
    var pendingAutoPictureInPicture = false
    /// Cra asked the page for its video in Picture in Picture when the tab was left. Coming back
    /// takes the video out of Picture in Picture even if Cra never heard the window open (#1061).
    var askedPictureInPictureOnLeave = false
    /// When Cra heard the page enter Picture in Picture; nil once it left (#2210).
    var pictureInPictureSince: Date?
    /// When Cra last ran the page's own `enterpictureinpicture` handler on leaving the tab (a
    /// Google Meet call opens its Document Picture in Picture window); coming back closes it.
    var sessionPictureInPictureAt: Date?
    /// The space this tab was last shown in, so Picture in Picture started after leaving it
    /// still remembers where to return (#843).
    var lastShownSpaceID: UUID?
    /// The space that held this tab when Picture in Picture started (#843).
    var pictureInPictureSpaceID: UUID?
    /// The tab switcher's thumbnail, taken while the page was last on screen.
    var snapshot: NSImage?
    var snapshotWork: DispatchWorkItem?
    var snapshotNavigation: Int?
    var snapshotCapturedAt: Date?
    /// The page's back and forward list saved after it settles (PageHistory, #273).
    var historyWork: ScheduledWork?
    /// The page probe for this time on screen, until it has run (BrowserManager.scheduleProbe).
    var probeWork: DispatchWorkItem?
    /// Cra votes to freeze the page (BrowserManager.freezeIdleTabs); Chromium decides.
    var freezeVoted = false
    /// When the page last went off screen (nil while shown); tab sleeping counts from here.
    var hiddenAt: Date?
    /// The `hiddenAt` its page window last drew for, so Chromium's evicted frame let go (HiddenFrameRelease, #195).
    var hiddenFrameReleasedFor: Date?
    /// When the page last started or stopped playing sound; tab sleeping waits as long after it.
    var audibleAt: Date?
    /// The 2 s a page of Chrome's framework stays audible after it goes quiet, kept here because the framework
    /// says its sound as it is (BrowserManager.holdAudible), and the wait for them to end.
    var audibleHold = AudibleHold()
    /// Muted because its space is locked (quietForLock), whatever the tab's own Mute says.
    var mutedForLock = false
    var audibleQuiet: ScheduledWork?
    /// The page is playing sound or stopped less than 2 s ago, as Chrome's tab speaker has it: what the tab's
    /// speaker, tab sleeping and the player read.
    var isAudible: Bool { browser.isAudible || audibleHold.audible }
    /// Immediate sound state for music notes; the speaker's audible state has a 2 s hold.
    var soundPlaying = false
    var videoPlaying = false
    var videoWatchRevision = 0
    var videoDocumentReady = false
    /// The sidebar player's card from the page's media session (#411), on an engine that reports it.
    var playerCard = PlayerCardSession()
    /// The card's removal after its media session ended, until it runs or is called off.
    var playerCardRemoval: ScheduledWork?
    /// The tab's sidebar card was made by its call (a capture, #1054), not by music: it leaves when the call does.
    var callCard = false
    /// Tab sleeping discarded the page in place (Cra.discard): Chromium keeps its history and
    /// scroll position and loads it again when the tab is shown.
    var discarded = false {
        didSet {
            // Chromium reuses the runtime when a sleeping tab wakes.
            if discarded {
                opener = nil
                pageGeneration += 1
            }
        }
    }
    /// Invalidates a pending sleep probe even when navigation returns to the same URL.
    var navigationRevision: UInt = 0
    /// A page that refused to sleep isn't asked again before this (nil: ask on the next pass).
    var sleepProbeAfter: Date?
    /// Why the page last refused to sleep ("" when it didn't), so the log says it once.
    var sleepRefusal: String?
    /// Why tab sleeping last passed the page over without asking it (nil: it didn't), so the log
    /// and the recorder say it once (#214).
    var sleepHold: TabSleepPolicy.Hold?
    /// Whether this page's DevTools are open, closing or asked for (DevToolsToggle).
    var devTools = DevToolsToggle()
    /// What its DevTools frontend is asked once it is up, and when it takes the keys (CraCore DevToolsFrontendCalls).
    var devToolsCalls = DevToolsFrontendCalls()
    /// Loads of an extension's page Chromium blocked because the extension wasn't up yet
    /// (ExtensionPageRetry); back to 0 once a page loads.
    var extensionPageRetries = 0
    /// Times the engine gave up holding this page's first load for the ad filter (HeldPageRetry); back to 0 likewise.
    var heldPageRetries = 0
    /// Focus the page was given while the engine held that load (HeldPageFocus).
    var heldFocus = HeldPageFocus()
    /// Which ask of the page for its next Widevine request is the live one (BrowserManager.watchProtectedVideo).
    var protectedVideoWatch: UInt = 0
    /// Which ask of the page for its next Widevine failure is the live one (BrowserManager.watchWidevineFailure).
    var widevineFailureWatch: UInt = 0
    /// The page is on its way to WebKit for a protected video (its sign-in is being copied).
    var movingToWebKit = false
    /// The next of those loads (LiveScheduler runs work only while its handle is kept).
    var pageRetry: ScheduledWork?
    /// Chromium's translate state for the page (#310).
    var chromiumTranslation: PageTranslation?
    /// A translation Cra made on the Mac (#1201), while the page shows it.
    var onDeviceTranslation: OnDeviceTranslation.Page?
    /// What Arc's translate button and popover draw: Chromium's state, with Cra's own translation on top.
    var translation: PageTranslation? {
        chromiumTranslation.map { OnDeviceTranslation.state($0, page: onDeviceTranslation) }
    }
    /// Pop-ups Chromium's blocker held back on the page (#357), for the blocked pop-ups button.
    var blockedPopups = BlockedPopups()
    /// Reader over the page while it is open (#1202; the window's ReaderOverlayView), and how much article the page had
    /// when it last loaded (ReaderArticle.probeScript, nil until it answers): the URL field offers Reader from there.
    var reader: NSView?
    var readerScore: Double?
    /// The page finished loading while hidden, so Reader article probing waits until the tab comes on screen.
    var readerProbePending = false
    /// Chrome-style hosting: the page's own window (nil until created, or for an embedded page).
    var hostWindow: NSWindow? { browser.hostWindow }
    /// The window the page shows in: its Chrome window over the card (Chrome-style hosting) or the Cra window
    /// whose card holds its view (the Chromium engine, which has no window per page).
    var pageWindow: NSWindow? { hostWindow?.parent ?? hostWindow ?? browser.containerView.window }
    /// The page's views in its card: what EmbeddedPages moved out of its Chrome window (the page's input view last),
    /// else the page's own view (the Chromium engine puts it in the card itself).
    var pageViews: [NSView] {
        if let host = hostWindow { return EmbeddedPages.pageViews(of: host) ?? [] }
        return [browser.containerView]
    }
    /// Where the page is on screen, or nil while it isn't shown: its Chrome window's frame, else its view's.
    var pageScreenFrame: NSRect? {
        if let host = hostWindow { return host.isVisible ? host.frame : nil }
        let view = browser.containerView
        guard let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
    init(tabID: UUID, browser: CraBrowser) {
        self.tabID = tabID
        self.browser = browser
    }
}

@MainActor
protocol BrowserManagerDelegate: AnyObject {
    func browserManagerDidUpdate(_ tabID: UUID)
    /// A page began to make sound.
    func browserManagerSoundStarted()
    /// The status bubble's text (a hovered link's URL, "" when the pointer leaves it) and the tab whose page shows it.
    func browserManager(statusMessage: String, tabID: UUID?)
    func browserManager(findState state: AskOnPage.FindState)
    /// The page `tabID` loaded after its load ended the find bar's search there (FindAfterLoad): the bar may search it again.
    func browserManager(findPageLoaded tabID: UUID)
    /// `tabID` went to another page (FindAfterLoad.closesBar): a find bar over it closes, as Arc's does (#2149).
    func browserManager(findPageLeft tabID: UUID)
    func browserManagerDidLoadFormPage(_ browser: CraBrowser)
    func browserManager(findAction action: CraFindAction)
    func browserManager(download: CraDownloadInfo)
    func browserManager(fullscreen: Bool, tabID: UUID)
    /// Settings ▸ Advanced ▸ "Full-screen videos in their own Space" (FullscreenVideoSpaces): the tab's page went into its
    /// own full screen, and its view goes into a window of its own on its own Space.
    func browserManager(videoSpaceOpens tabID: UUID, page: NSView)
    /// The page left its full screen (Esc, the player's button, its tab closing or moving to another window): its Space's
    /// window closes. `pageStays`: the page is still this window's, and comes back into its tab (bringPageHome).
    func browserManager(videoSpaceCloses tabID: UUID, pageStays: Bool)
    /// Arc's toast for what a page took (its full screen, the pointer): ExclusiveAccessNotice.
    func browserManager(exclusiveAccessToast toast: ExclusiveAccessNotice.Toast, tabID: UUID)
    func browserManagerDevToolsHost(for tabID: UUID) -> NSView?
    /// A DevTools pane appeared or closed; the shell decides whether to show the dock.
    func browserManagerDevToolsChanged()
    /// The tab's DevTools take the keys: they opened, or a command keeps them shown (DevToolsFrontendCalls).
    func browserManagerDevToolsTakeKeys(_ tabID: UUID)
    /// A call's tab sharing changed on one of the pages (CraBrowser.isBeingShared, canShareInstead).
    func browserManagerTabSharingChanged()
    /// Chrome's docked frontend moved its page placeholder (streamed while its splitter is dragged).
    func browserManagerDevToolsPageBoundsChanged()
    /// Chrome-style hosting: page windows appeared/changed; the shell re-attaches and orders them.
    func browserManagerPageWindowsChanged(focus: Bool)
    func browserManagerHandleKey(_ event: NSEvent) -> Bool
    func browserManagerHandleUnhandledKey(_ event: NSEvent) -> Bool
    func browserManagerFocusedBrowser(_ tabID: UUID)
    /// Whether something other than the tab's page has the keys (HeldPageFocus): the command bar, a text field of Cra's,
    /// the find bar, a Peek or another window.
    func browserManagerKeysAreElsewhere(than tabID: UUID) -> Bool
    /// The page closed itself (window.close()).
    func browserManagerPageClosedTab(_ tabID: UUID)
    /// An extension asked for this tab to be in front (chrome.tabs.update with active: true),
    /// or with byPage the page did (window.focus(), clients.focus() from a notification click).
    func browserManagerActivationRequested(_ tabID: UUID, byPage: Bool)
    /// Arc's toast for the page's translation (#310): done, failed, or back to the original.
    func browserManagerTranslationToast(_ tabID: UUID, text: String)
    /// Arc's Peek: a link the user clicked (or Shift-clicked) in `tabID`, whose page is at
    /// `pageURL`. Return true when it opens in a Peek instead.
    func browserManagerOpensPeek(url: String, fromTab tabID: UUID, pageURL: String, shiftClick: Bool, newTab: Bool) -> Bool
    /// Arc's Peek for a page's pop-up (a sign-in window, #1371) from `tabID`, whose page is at `pageURL`: the Peek's
    /// browser, which `opener` fills with the pop-up's page, or nil when it goes to a tab (PeekTrigger.popUpPeeks).
    func browserManagerPeekPopupHost(url: String, fromTab tabID: UUID, pageURL: String, reopenedFromBlocked: Bool,
                                     opener: CraBrowser) -> CraBrowser?
    /// Arc's ⌥⌘-click: a link clicked in `tabID` with both keys down, the switch on. Return true when it opens
    /// in a Little Window (after Chromium's call returns).
    func browserManagerOpensLittleWindow(url: String, fromTab tabID: UUID) -> Bool
    /// The page's context menu: Open Link in New Window, Little Window or Incognito Window.
    func browserManagerOpenLink(_ url: String, in kind: CraLinkWindow, space: UUID?, fromIncognito: Bool)
    /// The page's context menu: Open Link in Split View, a pane beside `tabID`'s (#257).
    func browserManagerOpenLinkInSplit(_ url: String, fromTab tabID: UUID)
    /// The page's context menu on an image: Capture Image… (page points from the top left).
    func browserManagerCaptureImage(at point: NSPoint, tabID: UUID)
    /// A page made tab `tabID` behind it (a ⌘-click, a middle click, Open Link in New Tab, a Peek's
    /// ⌘-click): Arc says so in its toast while the sidebar is hidden (BackgroundTabToast, #543).
    func browserManagerOpenedInBackground(_ tabID: UUID)
    /// A page of a mixed site (YouTube) asked for Widevine and waits for an answer, or it moved on
    /// from the page that did: the window shows the prompt while that page is in front, and takes
    /// it down otherwise (PageEngines.videoPages).
    func browserManagerProtectedVideoPromptChanged(_ tabID: UUID)
    /// Chromium's extension install prompt for a page here (#998), as the engine hands it over: Cra's sheet over the
    /// window when it takes the prompt, and the way to take the sheet down; nil leaves the prompt to Chromium.
    func browserManagerAsksExtensionInstall(_ prompt: [String: Any], icon: NSImage?, acceptDelay: TimeInterval,
                                            answer: @escaping (Bool) -> Void) -> (() -> Void)?
    /// Chromium's "Save password?" for a page here (#1513): Arc's sheet over the window, and the way to take it down;
    /// nil leaves the prompt to Chromium's bubble.
    func browserManagerAsksPasswordSave(_ prompt: [String: Any],
                                        answer: @escaping (PasswordSavePrompt.Answer) -> Void) -> (() -> Void)?
}

extension BrowserManagerDelegate {
    func browserManager(findPageLoaded tabID: UUID) {}
    func browserManager(findPageLeft tabID: UUID) {}
    func browserManagerDidLoadFormPage(_ browser: CraBrowser) {}
    func browserManagerProtectedVideoPromptChanged(_ tabID: UUID) {}
    func browserManagerAsksExtensionInstall(_ prompt: [String: Any], icon: NSImage?, acceptDelay: TimeInterval,
                                            answer: @escaping (Bool) -> Void) -> (() -> Void)? { nil }
    func browserManagerAsksPasswordSave(_ prompt: [String: Any],
                                        answer: @escaping (PasswordSavePrompt.Answer) -> Void) -> (() -> Void)? { nil }
}

/// A page's permission request on its way to Cra's card (#371); `completion` answers it in Chromium.
private struct PermissionRequest {
    let tabID: UUID
    let browser: CraBrowser
    let origin: String
    /// What cra.log calls the site: its host, or "(incognito)".
    let logName: String
    let kinds: UInt
    let blockerToken: UUID
    let completion: (Bool) -> Void
}

/// Creates, shows, hides and tears down pages (the engine's and WebKit's) inside a container view.
@MainActor
final class BrowserManager: NSObject, @preconcurrency CraBrowserDelegate, WebKitPageDelegate {
    let store: SidebarStore
    let favicons: FaviconCache
    let container: NSView
    weak var delegate: BrowserManagerDelegate?
    private(set) var runtimes: [UUID: TabRuntime] = [:]
    /// A tab of this window has its video in Picture in Picture (Chromium's window or WebKit's system one).
    var hasVideoInPictureInPicture: Bool { runtimes.values.contains { $0.browser.isInPictureInPicture } }
    /// The focused pane's tab (the one toolbar actions and DevTools apply to).
    private(set) var visibleTabID: UUID?
    /// Stops an Ask snapshot from surviving a focus switch away and back to the same document.
    private(set) var askOnPageFocusRevision: UInt = 0
    private(set) var findState = AskOnPage.FindState()
    private var findOwner: AskOnPageContext?
    /// The tab whose page load ended the find bar's search, until that load ends.
    private var findAfterLoad = FindAfterLoad()
    /// The main-frame navigation of the tab the bar searched, when it searched: a later one is another page (FindAfterLoad).
    private var findNavigation: Int?
    /// One current document's type probe, never page text or a URL-wide cache.
    var askOnPageDocument: AskOnPageDocumentSnapshot?
    var askOnPageQuoteOperation: AskOnPageQuoteOperation?
    var askOnPageDocumentRead: (id: UUID, context: AskOnPageContext)?
    /// Every tab on screen, in pane order (one entry outside split view).
    private(set) var visibleTabIDs: [UUID] = []
    private var statusOwner: UUID?
    private var toolbarAppearanceRevision = 0
    // Allow the engine to paint first, then give sites that animate their theme one more look.
    private static let toolbarAppearancePaintDelay: TimeInterval = 0.20
    private static let toolbarAppearanceRetryDelay: TimeInterval = 0.55
    private static let snapshotFreshness: TimeInterval = 30
    static let visibleVideoPlaybackDidChange = Notification.Name("CraVisibleVideoPlaybackDidChange")
    var isShowingPlayingVideo: Bool { visibleTabIDs.contains { runtimes[$0]?.videoPlaying == true } }

    private func reportVideoChange(since previous: Bool) {
        if previous != isShowingPlayingVideo {
            NotificationCenter.default.post(name: Self.visibleVideoPlaybackDidChange, object: self)
        }
    }

    /// Tabs whose page tab sleeping closed and that haven't been shown since.
    private(set) var sleptTabs: Set<UUID> = []
    /// Split view: the view a tab's embedded page view (its containerView) should live in.
    var paneHost: ((UUID) -> NSView?)?
    /// A page's view shown in its pane's card (the Chromium engine's, with no window of its own).
    var pageViewShown: ((NSView) -> Void)?
    /// The address field's site controls on screen when `tabID` is the tab in front and they show (the toolbar's or
    /// the sidebar's): a permission prompt hangs from them, as in Arc (#943). Nil leaves it to the card.
    var siteControlsAnchor: ((UUID) -> NSRect?)?
    /// Holds the address field's buttons out while a prompt hangs from its site controls (true), lets go (false).
    var holdSiteControls: ((Bool) -> Void)?
    /// The browser window this manager shows pages in (tabs it opens are selected there).
    var windowID: UUID?
    /// A tab's live page held by another window's manager, handed over (see `release`).
    var takeRuntimeFromOtherWindow: ((UUID) -> TabRuntime?)?
    /// A live page arriving from another browser window brings its running downloads' source.
    var pageAdopted: ((UUID, UUID) -> Void)?
    /// A WebKit page's video is coming back from the system's Picture in Picture window (true), or is back or never
    /// came (false): the floating sidebar goes over that window meanwhile (PictureInPictureReturn, #1844).
    var pictureInPictureReturning: ((Bool) -> Void)?
    private var pictureInPictureReturnGeneration = 0
    /// The window's sidebar player (Arc's "now playing"), fed with this manager's pages.
    var nowPlaying: NowPlaying?
    /// The island player's next read of what its cards play (scheduleMediaPoll).
    private var mediaPoll: ScheduledWork?
    /// A tab's page closed (the tab closed or went to sleep), with what Chromium kept for it.
    var pageClosed: (UUID) -> Void = { _ in }
    private var byBrowser: [ObjectIdentifier: UUID] = [:]
    /// Pages' permission requests that haven't asked yet: their tab is behind, or another
    /// request's card is up (PermissionAsk, #286).
    private var waitingPermissions: [PermissionRequest] = []
    /// The request whose card is up.
    private var permissionSheet: (request: PermissionRequest, dialog: PermissionPopover)?
    /// The bridge's page observer holds its CraBrowser weakly; keep retired browsers alive until teardown finishes.
    private var closingBrowsers: [ObjectIdentifier: CraBrowser] = [:]
    /// New tabs (a page's link, ⌘T, another app's link) that Air Traffic Control may still move while they
    /// redirect on their way to their first page (#868). A tab leaves once it moves or settles.
    private var redirectStates: [UUID: LinkRedirectState] = [:]

    /// Tab sleeping's clock: a test advances it instead of waiting out the idle threshold.
    let clock: Scheduler

    init(store: SidebarStore, favicons: FaviconCache, container: NSView, clock: Scheduler? = nil) {
        self.store = store
        self.favicons = favicons
        self.container = container
        self.clock = clock ?? LiveScheduler.shared
        super.init()
        PageMiddleClick.install()
        PageLastClick.install()
        documentObserver = NotificationCenter.default.addObserver(forName: SidebarStore.documentReplaced, object: store, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.reassertLivePages() }
        }
        pictureInPictureObserver = NotificationCenter.default.addObserver(forName: Self.videoEnteredPictureInPicture, object: nil, queue: nil) { [weak self] note in
            guard let newcomer = note.object as? CraBrowser else { return }
            MainActor.assumeIsolated { self?.anotherVideoEnteredPictureInPicture(newcomer) }
        }
        // Cra hidden (⌘H): the shown pages stop drawing, as Chrome's do, and draw again as Cra comes back, before its
        // windows are on screen (#1912).
        appHideObservers = [(NSApplication.didHideNotification, true), (NSApplication.willUnhideNotification, false)].map { name, hidden in
            NotificationCenter.default.addObserver(forName: name, object: NSApp, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.appHiddenChanged(hidden) }
            }
        }
    }

    deinit {
        for observer in ([documentObserver, pictureInPictureObserver] + appHideObservers).compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private var documentObserver: NSObjectProtocol?
    private var pictureInPictureObserver: NSObjectProtocol?
    private var appHideObservers: [NSObjectProtocol?] = []
    /// Cra is hidden (⌘H) and the shown pages' views with it (AppHiddenPages, #1912).
    private(set) var pagesHiddenWithApp = false
    private var windowOccluded = false

    private var mediaPollPaused: Bool {
        pagesHiddenWithApp || NSApp?.isHidden == true || windowOccluded
    }

    /// Hides the shown pages' views as Cra hides, as a background tab's are, so they stop drawing and their documents are
    /// hidden; shows them again as Cra unhides (AppHiddenPages, #1912).
    private func appHiddenChanged(_ hidden: Bool) {
        guard hidden != pagesHiddenWithApp else { return }
        pagesHiddenWithApp = hidden
        var changed = 0
        for id in visibleTabIDs {
            guard let v = runtimes[id]?.browser.containerView else { continue }
            let hide = AppHiddenPages.viewHidden(appHidden: hidden, inOwnSpace: videoSpaces.contains(id))
            if v.isHidden != hide { v.isHidden = hide; changed += 1 }
        }
        syncMediaPollVisibility()
        CraLog.note("pages \(hidden ? "hidden with Cra" : "shown as Cra unhides"): \(changed) of \(visibleTabIDs.count) shown")
    }

    func windowOcclusionChanged(occluded: Bool) {
        guard occluded != windowOccluded else { return }
        windowOccluded = occluded
        syncMediaPollVisibility()
    }

    private func syncMediaPollVisibility() {
        if mediaPollPaused {
            mediaPoll?.cancel()
            mediaPoll = nil
        } else {
            refreshShownMedia()
        }
    }

    /// The island's cards, or the expanded compact cards that show their cover's colours.
    private func refreshShownMedia() {
        guard let np = nowPlaying else { return }
        if store.settings.nowPlayingStyle == .island {
            for e in np.shown { refreshMediaInfo(e.id) }
        } else {
            for id in np.compactArtwork.visible { refreshMediaInfo(id) }
        }
    }

    /// A tab's video went into Picture in Picture; the object is its CraBrowser. Every window's BrowserManager hears it.
    static let videoEnteredPictureInPicture = Notification.Name("CraVideoEnteredPictureInPicture")

    /// One Picture in Picture window at a time, whichever engine plays the video (#1309): a video in this window
    /// that is out comes back into its page when another tab's goes in, in this window or another. Chromium already
    /// replaces its own (PictureInPictureOneAtATime).
    private func anotherVideoEnteredPictureInPicture(_ newcomer: CraBrowser) {
        func engine(_ b: CraBrowser) -> PictureInPictureOneAtATime.Engine { b is WebKitBrowser ? .webKit : .chromium }
        for (id, rt) in runtimes where rt.browser !== newcomer && rt.browser.isInPictureInPicture
            && PictureInPictureOneAtATime.leaves(engine(rt.browser), when: engine(newcomer)) {
            log(id, "takes its video back from Picture in Picture: a \(engine(newcomer) == .webKit ? "WebKit" : "Chromium") video went in")
            if let webKit = rt.browser as? WebKitBrowser { webKit.leavePictureInPicture() } else { rt.browser.exitPictureInPicture() }
        }
    }

    /// A synced sidebar (SettingsSyncService) replaced the document, with the other Mac's address
    /// and title for each tab. A page here did not move: its tab shows what the page shows, as the
    /// bar did before (seen with the other Mac's address over this page, 13 Nov 2026). A tab asleep
    /// has no page and takes the synced address. In the replacement itself, so the sync service's
    /// hashes have it and nothing goes back to the other Mac for it.
    func reassertLivePages() {
        for (id, rt) in runtimes where !rt.discarded {
            let url = rt.browser.currentURL
            guard !url.isEmpty, url != "about:blank", !url.hasPrefix("data:text/html;base64,") else { continue }
            let title = rt.browser.currentTitle
            store.updateTab(id, url: url, title: title.isEmpty ? nil : title, errorPage: !rt.errorPageTitle.namesTab)
        }
    }

    func runtime(for tabID: UUID) -> TabRuntime? { runtimes[tabID] }

    enum CloseQuestionStart { case asking, alreadyAsking, noPage }

    /// Tab `id`'s page is still being asked whether it may close (for test hooks that read the tab after a close).
    func isAskingBeforeClosing(_ id: UUID) -> Bool { runtimes[id]?.closeQuestion != nil }

    /// The user closes tab `id`: its page's beforeunload runs first, as Chrome's and Arc's ⌘W (PageCloseAsk). `done`
    /// says how it went; on `.closed` the page is already gone (Leave, or nothing to ask), on `.forced` it still has
    /// to be released. A tab without a page here, or one already being asked, isn't asked again. `asked`: its "Leave
    /// site?" is up.
    func askBeforeClosing(_ id: UUID, asked: @escaping () -> Void = {}, done: @escaping (PageCloseAsk.Outcome) -> Void) -> CloseQuestionStart {
        guard let rt = runtimes[id] else { return .noPage }
        guard rt.closeQuestion == nil else { return .alreadyAsking }
        let ask = PageCloseAsk(browser: rt.browser, asked: asked) { [weak self, weak rt] outcome in
            rt?.closeQuestion = nil
            self?.log(id, "close asked: \(outcome.rawValue)")
            done(outcome)
        }
        rt.closeQuestion = ask
        ask.start()
        return .asking
    }

    /// The loaded pages that can ask "Leave site?": Chrome lets only a page the user has clicked or typed in since it
    /// loaded ask, so the others needn't be (#2334, a quit that puts the browser away for an open app). One that hasn't
    /// said within `limit` counts as one that can: closed unasked, its draft would be lost. The ones on screen come last:
    /// they are what is seen going.
    func pagesThatCanAsk(within limit: TimeInterval, done: @escaping ([UUID]) -> Void) {
        var canAsk = Set(runtimes.filter { !$0.value.discarded }.keys)
        var waiting = canAsk
        var answered = false
        let finish: @MainActor @Sendable () -> Void = { [weak self] in
            guard !answered else { return }
            answered = true
            let shown = self?.visibleTabIDs ?? []
            done(canAsk.filter { !shown.contains($0) } + canAsk.filter(shown.contains))
        }
        for id in waiting {
            runtimes[id]?.browser.sendDevToolsMethod("Runtime.evaluate", params: Self.userActedProbe, completion: Self.replyOnMain { result, _ in
                if result?.contains("\"value\":false") == true { canAsk.remove(id) }
                waiting.remove(id)
                if waiting.isEmpty { finish() }
            })
        }
        if waiting.isEmpty { return finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: finish)
    }

    private static let userActedProbe = evaluateParams("navigator.userActivation?.hasBeenActive === true", userGesture: false)

    /// A shown page that is not in its pane: show placed it before the window had made the
    /// pane's card. A link opened in a new tab is shown from inside the page's pop-up request,
    /// before the window lays out the tab, and its page waited outside the card for good: the
    /// tab stayed blank (GitHub #469). The window shows its panes again until each page is in.
    func waitsForItsPane(_ tabID: UUID) -> Bool {
        guard let rt = runtimes[tabID], rt.browser.hostWindow == nil, let host = paneHost?(tabID) else { return false }
        return rt.browser.containerView.superview !== host
    }
    /// The tab whose page the download being reported came from (set only during that report).
    private(set) var downloadSourceTab: UUID?
    /// Whether an address started the download being reported, not a click in a page (#1747); asking ends it, so the
    /// next download from the page that stayed is a click's again.
    func takeDownloadOpenedByAddress() -> Bool {
        guard let rt = downloadSourceTab.flatMap({ runtimes[$0] }), rt.addressLoad else { return false }
        rt.addressLoad = false
        return true
    }
    var visibleRuntime: TabRuntime? { visibleTabID.flatMap { runtimes[$0] } }

    @discardableResult
    func ensureRuntime(for tabID: UUID, loadInitialURL: Bool = true, duplicating source: CraBrowser? = nil) -> TabRuntime? {
        if let r = runtimes[tabID] { return r }
        // An empty split pane has no page yet (Arc shows the tinted card and the command bar).
        guard let item = store.item(tabID), let tab = item.tab, !item.isEmptyTab else { return nil }
        assert(loadInitialURL || PageEngines.engine(for: tab.url, tab: tabID) != .webKit, "Deferred initial load requires Chromium")
        // The page moves between windows with its history and state, never loads twice.
        if let rt = takeRuntimeFromOtherWindow?(tabID) {
            receive(rt)
            if inRightProfile(rt) { log(tabID, "moves its page in from another window"); return rt }
            unload(tabID)
        }
        log(tabID, "opens a page for \(site(tab.url, tabID))")
        if sleptTabs.remove(tabID) != nil { Perf.begin(.tabWake, tabID.uuidString) }
        // Chromium, or WebKit for a DRM service (ProtectedMediaSites), with the back and forward
        // list the tab had (PageHistory, #273): after a relaunch or a close, Back goes where it went.
        let incognito = store.isIncognito(item: tabID)
        let history = incognito ? nil : PageHistoryStore.shared.load(tabID)
        let profilePath = store.profilePath(item: tabID)
        // The profile's spare page if there is one (SparePages): made ahead, so this click doesn't
        // wait for Chromium to make the page.
        let fill = PageEngines.spareFill(url: tab.url, incognito: incognito, history: history, tab: tabID)
        let browser = Perf.time(.pageCreate) { () -> CraBrowser in
            if source == nil, fill.canTake, let spare = SparePages.shared.take(profilePath: profilePath) {
                spare.delegate = self
                // Hold off loading the tab's URL when an MCP caller needs Network.enable armed first, using
                // "about:blank" (not "") so a renderer-less spare starts a document and answers DevTools.
                spare.takeSpare(withURL: loadInitialURL ? tab.url : "about:blank", history: loadInitialURL ? fill.history : nil)
                log(tabID, "takes a spare page")
                return spare
            }
            return PageEngines.makeBrowser(frame: container.bounds, url: loadInitialURL ? tab.url : "about:blank", delegate: self,
                                           incognito: incognito, profilePath: profilePath, history: loadInitialURL ? history : nil, tab: tabID, duplicating: source)
        }
        if !incognito { SparePages.shared.refill(profilePath: profilePath, frame: container.bounds, clock: clock) }
        let page = register(browser: browser, tabID: tabID)
        page.addressLoad = loadInitialURL && tab.referrerID == nil
        return page
    }

    /// Moving a tab between main windows keeps its pending close with the same live page.
    private func receive(_ rt: TabRuntime) {
        transferDownloadSource(rt.browser, tab: rt.tabID)
        rt.browser.delegate = self
        add(rt)
    }

    /// An explicit handoff also updates the tab from the page the source window was showing.
    func adopt(_ rt: TabRuntime) {
        receive(rt)
        log(rt.tabID, "takes over another window's page")
        store.updateTab(rt.tabID, url: rt.browser.currentURL, title: rt.browser.currentTitle)
    }

    /// Take over a live browser from elsewhere (a Little Window being promoted
    /// to a tab): it keeps its history, scroll position and page state. `style`: what the Little Window put on the
    /// page, kept so its boost's script doesn't run again; the theme data becomes the tab's space's.
    @discardableResult
    func adopt(_ browser: CraBrowser, for tabID: UUID, from origin: String = "a Little Window's", style: PageStyle? = nil) -> TabRuntime {
        transferDownloadSource(browser, tab: tabID)
        if let host = browser.hostWindow, let parent = host.parent { parent.removeChildWindow(host) }
        browser.containerView.removeFromSuperview()
        browser.delegate = self
        let rt = register(browser: browser, tabID: tabID)
        if let style {
            rt.style = style
            style.applyTheme(to: browser, settings: styleSettings(tabID))
        }
        rt.videoDocumentReady = browser.isCreated
        log(tabID, "takes over \(origin) page")
        store.updateTab(tabID, url: browser.currentURL, title: browser.currentTitle)
        return rt
    }

    private func transferDownloadSource(_ browser: CraBrowser, tab: UUID) {
        guard let previous = browser.delegate as? BrowserManager, previous !== self,
              let previousWindow = previous.windowID else { return }
        pageAdopted?(tab, previousWindow)
    }

    /// Popup host: a browser shell its opener's engine will fill with window.open content, or
    /// Chromium with an extension's chrome.tabs.create (no opener of this window's).
    func makePopupHost(for tabID: UUID, opener: CraBrowser?) -> CraBrowser {
        let browser = PageEngines.makeBrowser(frame: container.bounds, url: nil, delegate: self, incognito: store.isIncognito(item: tabID),
                                              profilePath: store.profilePath(item: tabID), opener: opener)
        let page = register(browser: browser, tabID: tabID)
        if let opener, let source = self.tabID(of: opener) { page.opener = runtimes[source] }
        return browser
    }

    @discardableResult
    private func register(browser: CraBrowser, tabID: UUID) -> TabRuntime {
        browser.userInfo = tabID.uuidString
        let rt = TabRuntime(tabID: tabID, browser: browser)
        rt.hiddenAt = clock.now
        if let t = store.item(tabID)?.tab {
            rt.mutedForLock = store.isLocked(item: tabID)
            if t.muted || rt.mutedForLock { browser.setAudioMuted(true) }
            // A slept or restored page's toolbar keeps its colour while it loads (Arc).
            rt.themeColor = t.themeColor ?? ""
        }
        // A live page can arrive playing (a Little Window made a tab, a page handed over by a window that closes):
        // a page of Chrome's framework then went quiet at its first pause with nothing held, and its speaker went
        // at once. Its hold starts playing, so that pause holds 2 s as any other. A page made here is never audible.
        if browser.reportsMediaSession, browser.isAudible { _ = rt.audibleHold.setPlaying(true) }
        add(rt)
        ChromiumFilterLists.syncIfNeeded(for: browser)
        return rt
    }

    private func add(_ rt: TabRuntime) {
        let v = rt.browser.containerView
        v.frame = container.bounds
        v.autoresizingMask = [.width, .height]
        v.isHidden = true
        container.addSubview(v)
        runtimes[rt.tabID] = rt
        byBrowser[ObjectIdentifier(rt.browser)] = rt.tabID
        // On CEF the page's window was made inside CraBrowser's init, before the tab was known here,
        // so didCreateHostWindow could not place it: a background tab's window stayed shown.
        if rt.browser.hostWindow != nil { delegate?.browserManagerPageWindowsChanged(focus: false) }
        // A page of Chrome's framework that went quiet less than 2 s ago in the window it left: the rest of its
        // wait runs here, or its speaker stayed on and tab sleeping passed it over. The hold began at audibleAt.
        if rt.browser.reportsMediaSession, rt.audibleHold.holding {
            let since = rt.audibleAt.map { clock.now.timeIntervalSince($0) } ?? AudibleHold.quiet
            waitOutQuiet(rt, for: AudibleHold.quietLeft(after: since))
        }
    }

    /// Gives up a tab's live page so another window can show it. Its DevTools close:
    /// their window belongs to this one.
    func release(_ tabID: UUID) -> TabRuntime? {
        if statusOwner == tabID { clearLinkStatus() }
        invalidateAskOnPageDocument(for: tabID)
        if findOwner?.tabID == tabID { stopFinding(false) }
        let wasPlayingVideo = isShowingPlayingVideo
        guard let rt = runtimes.removeValue(forKey: tabID) else { return nil }
        rt.browser.endCaptureFreeze()
        reportVideoChange(since: wasPlayingVideo)
        nowPlaying?.remove(tabID)
        nowPlaying?.pictureInPicture.remove(tabID)
        byBrowser[ObjectIdentifier(rt.browser)] = nil
        // A page in full screen leaves it with its tab (#636), as in Chrome and Arc: ⌘W on a video in full
        // screen, or the tab dragged to another window. Chromium's own word for a closing page comes once
        // the tab is no longer this window's, so the window the video took full screen never came back.
        if fullscreenTabs.remove(tabID) != nil {
            rt.browser.exitFullscreen()
            pageLeftFullscreen(tabID, pageStays: false)
        }
        rt.snapshotWork?.cancel()
        rt.snapshotWork = nil
        rt.probeWork?.cancel()
        rt.probeWork = nil
        rt.historyWork?.cancel()
        rt.historyWork = nil
        rt.playerCardRemoval?.cancel()
        rt.playerCardRemoval = nil
        // Its wait for the 2 s of quiet to end is this window's; the window it arrives in runs the rest (add).
        rt.audibleQuiet?.cancel()
        rt.audibleQuiet = nil
        if rt.browser.hasDevTools { rt.browser.closeDevTools() }
        devToolsViews[tabID] = nil
        devToolsPlaceholders[tabID] = nil
        devToolsDockedState[tabID] = nil
        if visibleTabID == tabID { visibleTabID = nil; askOnPageFocusRevision &+= 1 }
        visibleTabIDs.removeAll { $0 == tabID }
        SelectionTranslator.shared.dismiss(ifOwnedBy: rt.browser.containerView)
        handOffPermissions(of: tabID, browser: rt.browser)
        if let host = rt.hostWindow {
            // Embedded page views live in the pane card, outside their host window.
            // Detach them now; their cached identity remains available for a handoff.
            if EmbeddedPages.isHost(host), let views = EmbeddedPages.pageViews(of: host) {
                for view in views where view.superview !== host.contentView { view.removeFromSuperview() }
            }
            host.parent?.removeChildWindow(host)
            host.orderOut(nil)
        }
        // A WebKit page in (or on its way into) its own full screen keeps its view where it is: taken out of the
        // window then, WebKit's full-screen controller went with an entry pending and WebKit trapped. Closing,
        // WebKitBrowser takes it down once WebKit is out; moving, the new window's add() takes it.
        if PageEngines.isInOwnFullscreen(rt.browser) {
            rt.browser.containerView.isHidden = true
        } else {
            rt.browser.containerView.removeFromSuperview()
        }
        delegate?.browserManagerDevToolsChanged()
        return rt
    }

    func show(_ tabID: UUID?, focus: Bool) {
        show(tabID.map { [$0] } ?? [], focused: tabID, focus: focus)
    }

    /// The window moved to another space while keeping the same visible tab(s) on screen (e.g. a
    /// shared favorite selected in both spaces): update their remembered space (#843).
    func spaceChanged(to spaceID: UUID) {
        for id in visibleTabIDs { runtimes[id]?.lastShownSpaceID = spaceID }
    }

    /// Show several tabs at once (split view); `focused` gets keyboard focus.
    /// `autoPictureInPicture` false: the pages going out of sight don't open their automatic Picture in Picture
    /// (another space came on screen, #703).
    func show(_ tabIDs: [UUID], focused: UUID?, focus: Bool, autoPictureInPicture: Bool = true) {
        // Whoever asks, a locked space's page stays off the screen (#929).
        if tabIDs.contains(where: { store.isLocked(item: $0) }) {
            let open = tabIDs.filter { !store.isLocked(item: $0) }
            return show(open, focused: focused.flatMap { open.contains($0) ? $0 : nil }, focus: focus, autoPictureInPicture: false)
        }
        let started = Perf.now()
        let previousFocus = visibleTabID
        let currentSpace = store.focusedSpaceID(window: windowID)
        let newSet = Set(tabIDs)
        // A video coming home from Picture in Picture still has the window: a call left now waits for it (#1044).
        let videoComesHome = tabIDs.contains { !visibleTabIDs.contains($0) && runtimes[$0]?.browser.isInPictureInPicture == true }
        // Asked once their pages are out of sight, below (#1044).
        var leaving: [UUID] = []
        for previous in visibleTabIDs where !newSet.contains(previous) {
            // Where the page was scrolled to goes with its history.
            saveHistory(previous)
            runtimes[previous]?.snapshotWork?.cancel()
            runtimes[previous]?.snapshotWork = nil
            // A page full screen in its own Space stays there, on screen and playing (FullscreenVideoSpaces).
            if videoSpaces.keepsPage(whenLeaving: previous) { continue }
            runtimes[previous]?.hiddenAt = clock.now
            // A page in its own full screen leaves it as its tab goes out of sight, as in Arc and Chrome: ⌘T and Return
            // from a video in full screen opened the new page in the window the video took full screen, with the sidebar
            // hidden. The window comes back unless the user made it full screen first (PageFullscreenWindow), and the
            // video goes to Picture in Picture as from any tab. A space switch takes it out too; a WebKit page's full
            // screen is WebKit's own window and never comes through here.
            if fullscreenTabs.remove(previous) != nil {
                runtimes[previous]?.browser.exitFullscreen()
                delegate?.browserManager(fullscreen: false, tabID: previous)
            }
            if let copy = tabIDs.first(where: { !visibleTabIDs.contains($0) && isSplitCopy($0, of: previous) }) {
                // A split copy gets its own page until the original finishes answering the close.
                if runtimes[previous]?.closeQuestion == nil, !handOver(previous, to: copy) { hibernate(previous) }
            } else if autoPictureInPicture {
                runtimes[previous]?.lastShownSpaceID = currentSpace
                leaving.append(previous)
            }
        }
        let wasVisible = Set(visibleTabIDs)
        var shown: [UUID] = []
        // A tab without a page gets one here, timed as pageCreate: tabSwitch leaves it out (#136).
        var creating = 0.0
        for id in tabIDs {
            let made = runtimes[id] == nil ? Perf.now() : nil
            guard let rt = ensureRuntime(for: id) else { shown.append(id); continue }
            if let made { creating += Perf.ms(since: made) }
            rt.lastShownSpaceID = currentSpace
            if !wasVisible.contains(id) {
                wake(id, rt)
                callsWaitingForPictureInPicture.remove(id)
                rt.browser.setCallLeftForPictureInPicture(false)
                returnToTab(rt)
                // A page can change its colours while hidden. One still loading reports them as it
                // paints; asked now, before its styles arrive, it would answer white.
                if !rt.browser.isLoading { rt.browser.probeBackgroundColor() }
            }
            rt.hiddenAt = nil
            rt.sleepProbeAfter = nil
            if rt.freezeVoted { setFreezingVote(rt, false) }
            // Its page is in its own Space: the tab's card stands in for it until it comes back (bringPageHome).
            if videoSpaces.contains(id) {
                rt.browser.endCaptureFreeze()
                shown.append(id)
                continue
            }
            let v = rt.browser.containerView
            // Embedded hosting only: the page's view moves into its pane. Chrome-style
            // pages live in their own windows; re-parenting their view makes Chrome
            // spawn stock windows.
            if rt.browser.hostWindow == nil, let host = paneHost?(id), v.superview !== host {
                v.removeFromSuperview()
                host.addSubview(v)
            }
            v.frame = v.superview?.bounds ?? container.bounds
            fitPageView(rt)
            if rt.browser.hostWindow == nil { pageViewShown?(v) }
            // Shown while Cra is hidden (a link from another app, an agent), it waits for Cra to show too (#1912).
            v.isHidden = AppHiddenPages.viewHidden(appHidden: pagesHiddenWithApp, inOwnSpace: false)
            shown.append(id)
        }
        for (id, other) in runtimes where !newSet.contains(id) && !videoSpaces.contains(id) {
            other.browser.endCaptureFreeze()
            other.browser.containerView.isHidden = true
            if other.browser.hostWindow == nil, other.browser.containerView.superview !== container {
                other.browser.containerView.removeFromSuperview()
                container.addSubview(other.browser.containerView)
            }
        }
        // The pages left are asked for their automatic Picture in Picture only now that they are hidden: asked before,
        // a call's `enterpictureinpicture` reached it while it still said visible and focused, and Meet, which opens its
        // window only from a hidden page, opened none. A switch to a space with another profile's page on screen did
        // that every time, while a tab switch worked by Chrome's own second ask and an empty space by luck (#1044).
        for previous in leaving {
            if let rt = runtimes[previous],
               AutoPictureInPictureMoment.callWaitsForWindow(isCall: rt.browser.isCapturingMedia && !(rt.browser is WebKitBrowser),
                                                             videoComesHome: videoComesHome) {
                waitForPictureInPictureWindow(previous)
            } else {
                leaveTab(previous)
            }
        }
        let wasPlayingVideo = isShowingPlayingVideo
        visibleTabIDs = shown
        reportVideoChange(since: wasPlayingVideo)
        for id in shown where !wasVisible.contains(id) {
            if let rt = runtimes[id], rt.videoDocumentReady { watchVideoPlayback(rt) }
        }
        if let np = nowPlaying, np.onScreen != Set(shown) { np.onScreen = Set(shown) }
        visibleTabID = focused.flatMap { newSet.contains($0) ? $0 : nil } ?? shown.first
        if visibleTabID != previousFocus || wasVisible != Set(shown) { clearLinkStatus() }
        if visibleTabID != previousFocus {
            if let prevID = previousFocus, let prevView = runtimes[prevID]?.browser.containerView {
                SelectionTranslator.shared.dismiss(ifOwnedBy: prevView)
            }
            askOnPageFocusRevision &+= 1
            invalidateAskOnPageDocument()
            stopFinding(false)
        }
        for id in wasVisible where !newSet.contains(id) {
            SelectionTranslator.shared.dismiss(ifOwnedBy: runtimes[id]?.browser.containerView)
        }
        if wasVisible != Set(shown) {
            // A page that stays on screen as a split forms or dissolves needs a new crop.
            for id in shown where wasVisible.contains(id) {
                scheduleSnapshot(id)
            }
            HitchMonitor.mark("page-shown")
            if let rt = visibleRuntime {
                Perf.visibleSite(rt.browser.isIncognito ? nil : SiteNames.siteHost(of: rt.browser.currentURL))
                Perf.phase("firstPageShown")
            }
        }
        if focus, let f = visibleTabID, let rt = runtimes[f] {
            if !(rt.browser is WebKitBrowser) { rt.heldFocus.focused(loading: rt.browser.isLoading, committed: rt.browser.hasCommittedLoad) }
            rt.browser.setFocused(true)
        }
        for id in shown where !wasVisible.contains(id) {
            if let rt = runtimes[id] {
                // A loading or uncommitted page (such as an initial download or 204) must not be captured (#136, #1554).
                if PageCaptureReadiness.automaticProblem(isCreated: rt.browser.isCreated, isClosed: rt.browser.isClosed,
                                                         isLoading: rt.browser.isLoading, hasCommittedLoad: rt.browser.hasCommittedLoad) == nil {
                    if needsSnapshot(rt) { scheduleSnapshot(id) }
                    if rt.toolbarSamplePending { sampleToolbarColor(id) }
                }
                // Not held back by a frame still loading (an ad): the article itself had loaded, and no later event asks again.
                if rt.readerProbePending { probeReader(id, rt.browser) }
                log(id, "shown: \(site(rt.browser.currentURL, id, rt.browser))\(rt.browser.isLoading ? ", loading" : "")\(rt.browser.isCreated ? "" : ", page not created yet")")
                // A loading page is probed once it has loaded (didChangeLoading), or says it never did.
                scheduleProbe(id, rt, after: rt.browser.isLoading ? 12 : 3)
            }
        }
        syncDevToolsVisibility()
        delegate?.browserManagerPageWindowsChanged(focus: focus)
        if wasVisible != Set(shown) { Perf.time(.tabSwitch, ms: Perf.ms(since: started) - creating) }
        stepAsideIfHidden()
        askNextPermission()
    }

    // MARK: Diagnostics

    /// Tab ids are cut to 8 characters, enough to follow one tab through the log.
    private func log(_ id: UUID, _ message: String) { CraLog.note("tab \(id.uuidString.prefix(8)) \(message)") }

    /// The page's own profile when there is one: an incognito tab can leave the store before a late line.
    private func site(_ url: String, _ id: UUID, _ browser: CraBrowser? = nil) -> String {
        browser?.isIncognito ?? store.isIncognito(item: id) ? "(incognito)" : CraLog.host(url)
    }

    /// A moment after a tab comes on screen and its page has loaded, the log gets what the page
    /// holds and where Cra put it: for the tab that "shows a white page until reloaded", the line
    /// that says why. Not sooner: the probe runs in the page, which is busiest while it loads (#136).
    private func scheduleProbe(_ id: UUID, _ rt: TabRuntime, after delay: TimeInterval) {
        rt.probeWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak rt] in
            guard let self, let rt, self.runtimes[id] === rt else { return }
            rt.probeWork = nil
            guard self.visibleTabIDs.contains(id) else { return }
            PageProbe.run(rt.browser) { [weak self] probe in
                guard let self, self.runtimes[id] === rt else { return }
                self.log(id, "page \(self.site(rt.browser.currentURL, id, rt.browser))\(rt.browser.isLoading ? " still loading" : ""): \(probe) \(PageProbe.viewState(rt))")
                if rt.browser.isLoading { ExtensionPulseCheck.checkForStalledPage(rt.browser) }
            }
        }
        rt.probeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Tab switcher thumbnails

    /// Chromium renders nothing for a hidden page, so thumbnails are taken while a tab is
    /// on screen: a moment after it appears or finishes loading, and when the switcher opens.
    // MARK: Page history

    /// The tab's back and forward list goes to its file a second after the page settles, so a
    /// burst of loads (redirects, pushState) writes once.
    private func scheduleHistorySave(_ id: UUID) {
        guard let rt = runtimes[id], !rt.browser.isIncognito else { return }
        rt.historyWork?.cancel()
        rt.historyWork = clock.after(1) { [weak self] in self?.saveHistory(id) }
    }

    /// Asks the page for its back and forward list and saves it as the tab's (PageHistory, #273),
    /// as Chrome's session service and Arc keep it: Chromium's serialized entries, or WKWebView's
    /// interactionState. Incognito pages and easels keep none; a page with nothing committed
    /// leaves the last saved list. `now` writes before `completion` (quit).
    func saveHistory(_ id: UUID, now: Bool = false, completion: (() -> Void)? = nil) {
        guard let rt = runtimes[id], !rt.browser.isIncognito, PageEngines.savesHistory(rt.browser), rt.browser.isCreated,
              !rt.browser.isClosed, store.item(id)?.isTab == true else { completion?(); return }
        rt.historyWork?.cancel()
        rt.historyWork = nil
        PageEngines.readHistory(of: rt.browser, at: { [clock] in clock.now }) { [weak self, weak rt] history in
            defer { completion?() }
            guard let self, let rt, self.runtimes[id] === rt, let history else { return }
            PageHistoryStore.shared.save(history, for: id, now: now)
        }
    }

    /// Every page's list, written before `completion` (quit).
    func saveAllHistory(completion: @escaping () -> Void) {
        let group = DispatchGroup()
        for id in runtimes.keys {
            group.enter()
            saveHistory(id, now: true) { group.leave() }
        }
        group.notify(queue: .main, execute: completion)
    }

    func browser(_ browser: CraBrowser, didRestoreHistoryEntries count: Int, error: String?) {
        guard let id = tabID(of: browser) else { return }
        if let error { log(id, "opens without its history: \(error)") } else { log(id, "opens with \(count) \(count == 1 ? "page" : "pages") of history") }
    }

    private func needsSnapshot(_ rt: TabRuntime) -> Bool {
        guard rt.snapshot != nil,
              rt.snapshotNavigation == rt.browser.navigationStarts,
              let capturedAt = rt.snapshotCapturedAt else { return true }
        return clock.now.timeIntervalSince(capturedAt) >= Self.snapshotFreshness
    }

    func clearHiddenSnapshots() {
        for (id, rt) in runtimes where rt.discarded || !visibleTabIDs.contains(id) {
            rt.snapshot = nil
            rt.snapshotNavigation = nil
            rt.snapshotCapturedAt = nil
        }
    }

    /// `again`: captured once more that long after this capture, if the page is still on screen.
    private func scheduleSnapshot(_ id: UUID, after delay: TimeInterval = 1, again: TimeInterval? = nil) {
        guard let rt = runtimes[id] else { return }
        rt.snapshotWork?.cancel()
        // Not before the page has drawn its content: the capture would put its empty document on screen (#2070).
        let work = DispatchWorkItem { [weak self] in
            guard let browser = self?.runtimes[id]?.browser else { return }
            browser.whenContentPainted {
                self?.captureSnapshot(id) {
                    guard let self, let again, self.visibleTabIDs.contains(id) else { return }
                    self.scheduleSnapshot(id, after: again)
                }
            }
        }
        rt.snapshotWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The width-to-height ratio a tab's thumbnail is taken at: the switcher's card, or a split
    /// pane's place on its split's card (#554). The window sets it.
    var snapshotAspect: (UUID) -> CGFloat? = { _ in nil }

    /// The visible viewport, cropped to the switcher's thumbnail shape from the top.
    /// No `clip`: a clipped screenshot makes Chromium emulate the clip's size and scale on
    /// the live page, which drew the page shrunk into its corner for a few frames, a
    /// second after every tab switch and page load. Without one it copies the frame
    /// already on screen, and the crop and downscale happen here instead.
    func captureSnapshot(_ id: UUID, completion: (() -> Void)? = nil) {
        guard let rt = runtimes[id], visibleTabIDs.contains(id),
              PageCaptureReadiness.automaticProblem(isCreated: rt.browser.isCreated, isClosed: rt.browser.isClosed,
                                                    isLoading: rt.browser.isLoading, hasCommittedLoad: rt.browser.hasCommittedLoad) == nil else {
            completion?()
            return
        }
        rt.snapshotWork?.cancel()
        rt.snapshotWork = nil
        let navigation = rt.browser.navigationStarts
        let thumb = TabSwitcherMetrics.thumbnail
        let aspect = snapshotAspect(id) ?? thumb.width / thumb.height
        let keep: @MainActor (NSImage?) -> Void = { [weak self, weak rt] image in
            // A tab put to sleep while its capture decoded keeps no thumbnail.
            if let image, let rt, self?.runtimes[id] === rt, !rt.discarded {
                rt.snapshot = image
                rt.snapshotNavigation = navigation
                rt.snapshotCapturedAt = self?.clock.now
            }
            completion?()
        }
        // The engine copies the thumbnail from the frame on screen at the thumbnail's own size (#2230).
        if let copy = PagePicture.thumbnail(page: rt.browser.copyablePictureSize, scale: Double(rt.browser.containerView.window?.backingScaleFactor ?? 2),
                                            aspect: aspect, limit: CGSize(width: thumb.width * 2, height: thumb.height * 2)) {
            rt.browser.copyPicture(copy) { [weak rt] image in
                if let image {
                    keep(NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)))
                } else if let rt {
                    Self.screenshotThumbnail(of: rt.browser, aspect: aspect, completion: keep)
                } else {
                    keep(nil)
                }
            }
        } else {
            Self.screenshotThumbnail(of: rt.browser, aspect: aspect, completion: keep)
        }
    }

    /// The thumbnail from a screenshot of the whole page: an older engine, a Safari page, nothing to copy.
    private static func screenshotThumbnail(of browser: CraBrowser, aspect: CGFloat, completion: @escaping @MainActor (NSImage?) -> Void) {
        browser.captureScreenshot(params: #"{"format":"jpeg","quality":60,"optimizeForSpeed":true}"#) { shot, _ in
            DispatchQueue.global(qos: .utility).async {
                let image = shot.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                    .flatMap { $0["data"] as? String }.flatMap { Data(base64Encoded: $0) }.flatMap { Self.thumbnail(fromViewport: $0, aspect: aspect) }
                DispatchQueue.main.async { MainActor.assumeIsolated { completion(image) } }
            }
        }
    }

    /// The top of the viewport at `aspect` (width to height), centred horizontally, at most
    /// twice the thumbnail's width and height in pixels.
    /// The page's whole viewport as it is on screen now, at full size, for a window that shows the page while another
    /// window has it (#2290): Arc draws that snapshot sharp, so the switcher's small thumbnail, cropped to its card's
    /// shape, won't do. The frame already on screen, as `captureSnapshot` takes it; nil when the page can't be captured.
    static func captureViewport(of rt: TabRuntime, completion: @escaping (NSImage?) -> Void) {
        guard PageCaptureReadiness.automaticProblem(isCreated: rt.browser.isCreated, isClosed: rt.browser.isClosed,
                                                    isLoading: rt.browser.isLoading, hasCommittedLoad: rt.browser.hasCommittedLoad) == nil else {
            return completion(nil)
        }
        rt.browser.captureScreenshot(params: #"{"format":"jpeg","quality":85}"#) { shot, _ in
            DispatchQueue.global(qos: .userInitiated).async {
                let image = shot.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                    .flatMap { $0["data"] as? String }.flatMap { Data(base64Encoded: $0) }.flatMap(Self.viewport)
                DispatchQueue.main.async { completion(image) }
            }
        }
    }

    nonisolated static func viewport(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    nonisolated static func thumbnail(fromViewport data: Data, aspect: CGFloat) -> NSImage? {
        guard aspect > 0, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let thumb = TabSwitcherMetrics.thumbnail
        let full: CGImage
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let pw = props[kCGImagePropertyPixelWidth] as? CGFloat,
           let ph = props[kCGImagePropertyPixelHeight] as? CGFloat, pw > 0, ph > 0 {
            let cw = min(pw, ph * aspect)
            let outW = min(cw, thumb.width * 2, thumb.height * 2 * aspect)
            let maxSide = max(pw, ph)
            let scaledMax = Int(ceil(maxSide * (outW / cw) * 2))
            if scaledMax > 0, CGFloat(scaledMax) < maxSide {
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: scaledMax,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCache: false,
                ]
                guard let downscaled = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
                full = downscaled
            } else {
                guard let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                full = decoded
            }
        } else {
            guard let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            full = decoded
        }
        guard full.width > 0, full.height > 0 else { return nil }
        let w = CGFloat(full.width), h = CGFloat(full.height)
        let cw = min(w, h * aspect), ch = cw / aspect
        guard let crop = full.cropping(to: CGRect(x: ((w - cw) / 2).rounded(), y: 0, width: cw.rounded(), height: ch.rounded())) else { return nil }
        let outW = Int(min(cw, thumb.width * 2, thumb.height * 2 * aspect).rounded()), outH = Int((CGFloat(outW) / aspect).rounded())
        guard outW > 0, outH > 0,
              let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        return ctx.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: outW, height: outH)) }
    }

    func browser(_ browser: CraBrowser, didCreateHostWindow window: NSWindow) {
        delegate?.browserManagerPageWindowsChanged(focus: tabID(of: browser) == visibleTabID)
    }

    /// The tab whose page `loadBehind` is making, while it makes it.
    private var makingBehind: UUID?

    /// Makes the page of `tabID`, a tab opened behind the page in front, hidden until its tab is shown, so a
    /// video on it waits (#552; Arc 1.173.1, and Chromium's own ⌘-click tabs).
    @discardableResult
    private func loadBehind(_ tabID: UUID, duplicating source: CraBrowser? = nil) -> TabRuntime? {
        let previous = makingBehind
        makingBehind = tabID
        defer { makingBehind = previous }
        return ensureRuntime(for: tabID, duplicating: source)
    }

    /// Settings ▸ General ▸ "Load pinned tabs when Cra opens" (#1283): a pinned tab or Favorite loads behind the open tab.
    func loadInBackground(_ tabID: UUID) { loadBehind(tabID) }

    func duplicatePage(_ source: CraBrowser, into copy: UUID) { loadBehind(copy, duplicating: source) }

    /// Only a page `loadBehind` makes starts hidden. Every other page starts shown, as Chromium makes it:
    /// a tab in front or selected later, an agent's tab that is never shown, a spare (the tab that takes it
    /// asks again, as it takes it).
    func browserStartsHidden(_ browser: CraBrowser) -> Bool { makingBehind != nil }

    func unload(_ tabID: UUID) {
        // A page closes asynchronously. Retire ownership first so reopening the tab
        // creates a new browser, and late callbacks cannot mutate its replacement.
        if let dyingBrowser = runtimes[tabID]?.browser {
            SelectionTranslator.shared.dismiss(ifOwnedBy: dyingBrowser.containerView)
            dropPermissions(.tabGone) { $0.browser === dyingBrowser }
            MCPPage.removeBlocker(for: dyingBrowser)
        }
        guard let rt = release(tabID) else { return }
        clearClosedPageState(tabID)
        log(tabID, "closes its page")
        rt.browser.containerView.isHidden = true
        closingBrowsers[ObjectIdentifier(rt.browser)] = rt.browser
        rt.closeQuestion?.cancel()
        rt.closeQuestion = nil
        rt.browser.close()
        delegate?.browserManagerDidUpdate(tabID)
        delegate?.browserManagerPageWindowsChanged(focus: false)
    }

    /// Chromium can finish a close before the sidebar unloads the tab. Both paths retire the page's state once.
    private func clearClosedPageState(_ tabID: UUID) {
        redirectStates[tabID] = nil
        PageHistoryStore.shared.closed(tabID)
        // No page, no error page: the row shows the saved title of the last page that loaded (ErrorPageTitle).
        store.endErrorPage(tabID)
        Perf.cancel(.pageLoad, tabID.uuidString)
        Perf.cancel(.tabWake, tabID.uuidString)
        pageClosed(tabID)
        scheduleMemoryReclaim()
    }

    /// Slept pages beyond the window's budget close, oldest hidden first, a few a pass (RetainedPageBudget,
    /// #616): tab sleeping ended their renderers, but their browsers, hidden windows and thumbnails stayed for
    /// the whole session. A closed one loads again when shown, with its back/forward list, as a slept one does.
    @discardableResult
    func closeSleptPages(budget: Int = RetainedPageBudget.perWindow, limit: Int = RetainedPageBudget.perPass) -> Int {
        let pages = runtimes.values.map { rt in
            let b = rt.browser
            return RetainedPageBudget.Page(id: rt.tabID, discarded: rt.discarded, hiddenAt: rt.hiddenAt,
                                           visible: onScreenTabIDs.contains(rt.tabID),
                                           busy: rt.isAudible || b.isInPictureInPicture || b.isCapturingMedia || b.isLoading || b.hasDevTools)
        }
        let ids = RetainedPageBudget.unloads(pages, budget: budget, limit: limit)
        guard !ids.isEmpty else { return 0 }
        for id in ids { unload(id) }
        CraLog.note("slept pages: \(ids.count) closed beyond the \(budget) a window keeps, \(runtimes.count) pages left")
        return ids.count
    }

    private var memoryReclaimWork: ScheduledWork?
    /// Idle seconds since the last user input event; overridden in tests for deterministic reclaim scheduling.
    var secondsSinceInput: () -> TimeInterval = {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Chromium's browser process returns what closed pages freed, once closing has settled and
    /// nobody is typing (MemoryReclaim). Any page can carry the call: it acts on the whole process.
    func scheduleMemoryReclaim(after delay: TimeInterval = MemoryReclaim.settle) {
        memoryReclaimWork?.cancel()
        memoryReclaimWork = clock.after(delay) { [weak self] in
            guard let self else { return }
            let idle = self.secondsSinceInput()
            guard MemoryReclaim.runsNow(secondsSinceInput: idle) else {
                self.scheduleMemoryReclaim(after: MemoryReclaim.retry)
                return
            }
            guard let carrier = self.runtimes.values.first(where: { $0.browser.isCreated && !$0.browser.isClosed })?.browser else { return }
            carrier.sendDevToolsMethod("Cra.reclaimMemory", params: "{}") { _, error in
                if let error { CraLog.note("memory reclaim: \(error)") }
            }
        }
    }

    /// Immediately asks Chromium's browser process to reclaim memory under macOS memory pressure.
    @discardableResult
    func reclaimMemoryNow() -> Bool {
        guard let carrier = runtimes.values.first(where: { $0.browser.isCreated && !$0.browser.isClosed })?.browser else { return false }
        memoryReclaimWork?.cancel()
        memoryReclaimWork = nil
        carrier.sendDevToolsMethod("Cra.reclaimMemory", params: "{\"pressure\":true}") { _, error in
            if let error { CraLog.note("memory reclaim: \(error)") }
        }
        return true
    }

    /// Delivers DevTools results on the next main-queue turn, where the tab and its runtime are owned.
    private static func replyOnMain(_ handle: @escaping @MainActor @Sendable (String?, String?) -> Void) -> @Sendable (String?, String?) -> Void {
        { result, error in DispatchQueue.main.async { handle(result, error) } }
    }

    // MARK: Tab sleeping

    /// The pages `policy` picks (by default Arc's: out of sight 4 hours, not one of the 10 tabs
    /// used last) are discarded like Arc's: Chromium ends the page and keeps its back/forward list
    /// and scroll position, and loads it again when the tab is shown. Pages that are loading,
    /// playing sound, recording, in Picture in Picture or DevTools, holding text the user typed,
    /// asking before they close (their own onbeforeunload), in a call (even with the camera and
    /// microphone off), using a device or allowed to show notifications (#1310) stay awake, and are asked again only after
    /// `refusalBackoff`; those don't count toward the policy's limit. The log says once why a page
    /// stays awake. Pages on a site Settings keeps active are never asked by the clock and come
    /// last under memory pressure (TabSleepPolicy.candidates, #458). `recent`: `recentlyShown(in:)`; nil counts this window alone.
    func sleepIdleTabs(_ policy: TabSleepPolicy, recent: Set<UUID>? = nil) {
        let now = clock.now
        let cutoff = now.addingTimeInterval(-policy.hiddenFor)
        var asked = 0, waiting = 0
        var held: [TabSleepPolicy.Hold: Int] = [:]
        let pass = SleepPass(reason: policy.reason, done: sleepPassLogged)
        for id in policy.candidates(sleepPages, visible: onScreenTabIDs, protectedRecent: protectedRecentTabs, recent: recent, now: now) {
            guard let rt = runtimes[id] else { continue }
            if let hold = sleepHold(rt, before: cutoff) {
                held[hold, default: 0] += 1
                passOver(rt, hold)
                continue
            }
            rt.sleepHold = nil
            guard rt.sleepProbeAfter.map({ $0.isAtOrBefore(now) }) ?? true else {
                waiting += 1
                continue
            }
            if let limit = policy.limit, asked >= limit { break }
            asked += 1
            let b = rt.browser
            let url = b.currentURL
            let navigationRevision = rt.navigationRevision
            // Cra's isolated world sees typed text and media; the page's own onbeforeunload is only
            // visible from the page's world, so that's asked second.
            b.evaluate(inIsolatedWorld: PageScript.world, params: Self.sleepProbe, completion: Self.replyOnMain { [weak self, weak rt] result, _ in
                guard let self, let rt, self.stillSleepable(id, rt, url, navigationRevision, cutoff) else { return }
                let refusal = Self.sleepRefusal(result)
                guard refusal.isEmpty else { return self.keepAwake(rt, url, refusal, pass) }
                rt.browser.sendDevToolsMethod("Runtime.evaluate", params: Self.beforeUnloadProbe, completion: Self.replyOnMain { [weak self, weak rt] result, _ in
                    guard let self, let rt, self.stillSleepable(id, rt, url, navigationRevision, cutoff) else { return }
                    let refusal = Self.sleepRefusal(result)
                    guard refusal.isEmpty else { return self.keepAwake(rt, url, refusal, pass) }
                    // Chromium knows about calls, devices and capture that the page's own
                    // world can't show; a WebKit page doesn't say.
                    rt.browser.sendDevToolsMethod("Cra.getFreezingState", params: "{}", completion: Self.replyOnMain { [weak self, weak rt] result, _ in
                        guard let self, let rt, self.stillSleepable(id, rt, url, navigationRevision, cutoff) else { return }
                        let refusal = TabSleepPolicy.refusal(freezingReasons: Self.freezingReasons(result))
                        guard refusal.isEmpty else { return self.keepAwake(rt, url, refusal, pass) }
                        self.discard(id, rt, url, policy, pass)
                    })
                })
            })
        }
        // A pressure sweep that asks nothing says why (#237); the minute's timer pass, with
        // nothing old enough most of the time, stays quiet.
        if asked == 0, policy.reason == .memoryPressure {
            let why = policy.nothingToClose(sleepPages, visible: onScreenTabIDs, held: held, waiting: waiting, now: now)
            CraLog.note("tab sleep for memory pressure closes nothing: \(why)")
        }
    }

    /// One pass's closed pages, logged as one line once the last of its pages has answered and
    /// its callbacks let it go (#237: a sweep of twelve pages wrote twelve identical lines).
    private final class SleepPass {
        var log: TabSleepPolicy.PassLog
        let done: (TabSleepPolicy.PassLog) -> Void
        init(reason: TabSleepPolicy.Reason, done: @escaping (TabSleepPolicy.PassLog) -> Void) {
            log = TabSleepPolicy.PassLog(reason: reason)
            self.done = done
        }
        deinit { done(log) }
    }

    /// Where a finished pass's lines go: cra.log (a test reads them here).
    var sleepPassLogged: (TabSleepPolicy.PassLog) -> Void = { for line in $0.lines { CraLog.note(line) } }

    /// Chrome's in-place discard (Cra.discard, which needs WebContentsDiscard). A page without it (a WebKit page)
    /// answers an error: the page closes instead, and its tab loads the URL again when shown.
    private func discard(_ id: UUID, _ rt: TabRuntime, _ url: String, _ policy: TabSleepPolicy, _ pass: SleepPass) {
        rt.browser.sendDevToolsMethod("Cra.discard", params: "{}", completion: Self.replyOnMain { [weak self, weak rt] result, error in
            guard let self, let rt, self.runtimes[id] === rt, !self.visibleTabIDs.contains(id) else { return }
            let reply = error == nil ? Self.jsonObject(result) : nil
            let discarded = reply?["discarded"] as? Bool == true
            // Chromium keeps a page whose navigation was about to commit; ask again later.
            // A split's copy can't wait: the hidden page would play on. It closes instead.
            if error == nil, !discarded, policy.reason != .splitCopy { return self.keepAwake(rt, url, "navigating", pass) }
            self.sleptTabs.insert(id)
            Perf.count(.tabSlept, policy.reason.rawValue)
            if !rt.browser.isIncognito {
                pass.log.closed(host: CraLog.host(url), hiddenFor: self.clock.now.timeIntervalSince(rt.hiddenAt ?? self.clock.now),
                                discarded: discarded, processEnded: reply?["processEnded"] as? Bool == true)
            }
            guard discarded else { return self.unload(id) }
            // The browser process keeps what the page's end freed, as after a close: a pass of sleeping tabs gives it back.
            self.scheduleMemoryReclaim()
            rt.browser.endCaptureFreeze()
            rt.discarded = true
            rt.snapshotWork?.cancel()
            rt.snapshotWork = nil
            rt.snapshot = nil
            rt.snapshotNavigation = nil
            rt.snapshotCapturedAt = nil
            rt.soundPlaying = false
            rt.readerProbePending = false
            rt.readerScore = nil
            rt.sleepRefusal = nil
            // The error page went with the page: a sleeping row shows the saved title (ErrorPageTitle).
            rt.errorPageTitle = ErrorPageTitle()
            self.store.endErrorPage(id)
            // Its page is gone, as a closed one's is: the card would play nothing (#275).
            self.nowPlaying?.remove(id)
            if rt.freezeVoted { self.setFreezingVote(rt, false) }
            self.delegate?.browserManagerDidUpdate(id)
        })
    }

    /// A hidden page whose process ran away (PerfEngine, past PerfRunawaySleep.bytes) sleeps at once,
    /// without the probes a timer pass asks first, as Chrome's urgent discarding: a page holding
    /// gigabytes costs the whole Mac more than what it would keep. Shown pages, Picture in Picture
    /// and calls stay. Returns whether it was asked.
    @discardableResult
    func sleepRunaway(_ id: UUID) -> Bool {
        guard let rt = runtimes[id], !rt.discarded, !visibleTabIDs.contains(id), !rt.browser.isInPictureInPicture,
              !rt.browser.isCapturingMedia, rt.browser.isCreated, !rt.browser.isClosed else { return false }
        discard(id, rt, rt.browser.currentURL, .runaway, SleepPass(reason: .runaway, done: sleepPassLogged))
        return true
    }

    /// An MCP client works in the page (MCPServer): that counts as use, so sleeping and freezing
    /// wait as they do after the user looks at a tab, and a discarded page loads again.
    func touchedByAgent(_ id: UUID) {
        guard let rt = runtimes[id] else { return }
        if rt.hiddenAt != nil { rt.hiddenAt = clock.now }
        if rt.freezeVoted { setFreezingVote(rt, false) }
        wake(id, rt)
    }

    /// Shown again: Chromium loads a discarded page when it becomes visible; Cra.load starts it
    /// now, as Chrome does on selecting the tab, so a covered window doesn't wait. Either load asks
    /// the server whether the page changed while it slept (#1533, cra-returning-page-loads-fresh.patch).
    private func wake(_ id: UUID, _ rt: TabRuntime) {
        guard rt.discarded else { return }
        rt.discarded = false
        if sleptTabs.remove(id) != nil { Perf.begin(.tabWake, id.uuidString) }
        log(id, "loads its discarded page again")
        rt.browser.sendDevToolsMethod("Cra.load", params: "{}") { _, _ in }
    }

    private static func jsonObject(_ s: String?) -> [String: Any]? {
        s?.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// Cra.getFreezingState's reasons for the page and the pages connected to it.
    private static func freezingReasons(_ result: String?) -> [String] {
        guard let json = jsonObject(result) else { return [] }
        return (json["reasons"] as? [String] ?? []) + (json["connectedReasons"] as? [String] ?? [])
    }

    private func stillSleepable(_ id: UUID, _ rt: TabRuntime, _ url: String, _ revision: UInt, _ cutoff: Date) -> Bool {
        runtimes[id] === rt && rt.navigationRevision == revision && rt.browser.currentURL == url && canSleep(rt, before: cutoff)
    }

    /// Asked again after the back-off; the log names the site once per reason (never an incognito
    /// one), and the recorder counts the page once per reason and its later refusals as retries (#214).
    private func keepAwake(_ rt: TabRuntime, _ url: String, _ refusal: String, _ pass: SleepPass) {
        rt.sleepProbeAfter = clock.now.addingTimeInterval(Self.refusalBackoff)
        pass.log.refused(refusal)
        guard rt.sleepRefusal != refusal else { return Perf.count(.sleepRetry, refusal) }
        Perf.count(.sleepRefusal, refusal)
        if !rt.browser.isIncognito { CraLog.note("tab sleep keeps \(CraLog.host(url)) awake: \(refusal)") }
        rt.sleepRefusal = refusal
    }

    /// A candidate held awake before its page is asked (loading, DevTools…): said once per reason,
    /// so a sweep that comes late can be explained from cra.log and the recorder (#214).
    private func passOver(_ rt: TabRuntime, _ hold: TabSleepPolicy.Hold) {
        guard rt.sleepHold != hold else { return }
        rt.sleepHold = hold
        Perf.count(.sleepSkip, hold.rawValue)
        if !rt.browser.isIncognito { CraLog.note("tab sleep passes over \(CraLog.host(rt.browser.currentURL)): \(hold.rawValue)") }
    }

    static let refusalBackoff: TimeInterval = 10 * 60

    /// Arc's WebContentLifecycleOptimization freezes a page out of sight for `timeToFreezeTab`
    /// (30 minutes), unless it is one of the 10 tabs used last (`recent`) or has a media player open, by
    /// voting for it in Chromium's freezing policy (its freeze token). The policy freezes it only
    /// while nothing it knows forbids that: sound now or lately, capture, a Web Lock or IndexedDB
    /// lock, a device, a WebRTC connection, notification permission. Showing the tab drops the
    /// vote. Needs "Cra.setFreezingVote" (engine/chromium/cra/page_protocol.mm); an engine without it
    /// answers that the method doesn't exist and nothing freezes (GitHub #136).
    func freezeIdleTabs(hiddenLongerThan seconds: TimeInterval, recent: Set<UUID>? = nil) {
        let cutoff = clock.now.addingTimeInterval(-seconds)
        let recent = recent ?? recentlyShown
        for (id, rt) in runtimes {
            let b = rt.browser
            // A site the user keeps active keeps running too, as in Chrome, whose freezing reads the
            // same list (#458); one listed after its vote drops the vote on the next pass.
            let vote = !recent.contains(id) && !rt.discarded && rt.hiddenAt.map { $0 < cutoff } == true && b.isCreated && !b.isClosed
                && !(nowPlaying?.entries.contains { $0.id == id } ?? false) && !keptActive(rt)
            if vote != rt.freezeVoted { setFreezingVote(rt, vote) }
        }
    }

    private func setFreezingVote(_ rt: TabRuntime, _ vote: Bool) {
        rt.freezeVoted = vote
        log(rt.tabID, vote ? "votes to freeze its page" : "drops its freezing vote")
        rt.browser.sendDevToolsMethod("Cra.setFreezingVote", params: vote ? #"{"vote":true}"# : #"{"vote":false}"#) { _, error in
            guard let error, vote else { return }
            DispatchQueue.main.async {
                guard !Self.loggedFreezingError else { return }
                Self.loggedFreezingError = true
                CraLog.note("tab freezing unavailable: \(error)")
            }
        }
    }

    private(set) static var loggedFreezingError = false

    /// cra://debug?freezingState=1: each page's freezing state as Chromium has it, for scenarios.
    /// The title comes from the browser side, which a frozen page doesn't hold up.
    func logFreezingStates() {
        for rt in runtimes.values where rt.browser.isCreated && !rt.browser.isClosed {
            let title = rt.browser.currentTitle, url = rt.browser.currentURL
            rt.browser.sendDevToolsMethod("Cra.getFreezingState", params: "{}") { result, error in
                let r = (result?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                let line = "freezing state \(url) title=\(title): frozen=\(r["frozen"] as? Bool ?? false)"
                    + " liveConnection=\(r["liveConnection"] as? Bool ?? false)"
                    + " reasons=\((r["reasons"] as? [String] ?? []).joined(separator: ","))\(error.map { " error=\($0)" } ?? "")"
                DispatchQueue.main.async { CraLog.note(line) }
            }
        }
    }

    /// Arc never freezes or discards the pages of the 10 tabs used last, however long ago that
    /// was (TabSleepPolicy.protectedRecentTabs, GitHub #136).
    var protectedRecentTabs = TabSleepPolicy.protectedRecentTabs

    /// The tabs used last over all `windows`, counted once before a pass so every window keeps the same ones.
    static func recentlyShown(in windows: [BrowserManager]) -> Set<UUID> {
        TabSleepPolicy.recentlyShown(windows.flatMap(\.sleepPages), visible: windows.flatMap(\.onScreenTabIDs),
                                     count: TabSleepPolicy.protectedRecentTabs)
    }

    private var sleepPages: [TabSleepPolicy.Page] {
        // A discarded page has given its memory back, like a closed one: it holds none of the 10 places.
        runtimes.values.filter { !$0.discarded }.map {
            TabSleepPolicy.Page(id: $0.tabID, hiddenAt: $0.hiddenAt, audibleAt: $0.audibleAt, keptActive: keptActive($0))
        }
    }

    /// Settings ▸ Tabs ▸ "Always keep these sites active" lists the page's site (#458). Incognito
    /// pages too: the list names sites, not a profile's data.
    private func keptActive(_ rt: TabRuntime) -> Bool { store.settings.keepsActive(url: rt.browser.currentURL) }

    /// The tabs on screen now, then the ones hidden most recently, up to `protectedRecentTabs`.
    private var recentlyShown: Set<UUID> {
        TabSleepPolicy.recentlyShown(sleepPages, visible: onScreenTabIDs, count: protectedRecentTabs)
    }

    private func canSleep(_ rt: TabRuntime, before cutoff: Date) -> Bool { sleepHold(rt, before: cutoff) == nil }

    private func sleepHold(_ rt: TabRuntime, before cutoff: Date) -> TabSleepPolicy.Hold? {
        let b = rt.browser
        return TabSleepPolicy.hold(.init(discarded: rt.discarded, hiddenAt: rt.hiddenAt, audibleAt: rt.audibleAt,
                                         visible: onScreenTabIDs.contains(rt.tabID), created: b.isCreated, closed: b.isClosed,
                                         loading: b.isLoading, pictureInPicture: b.isInPictureInPicture,
                                         capturing: b.isCapturingMedia, audible: rt.isAudible, devTools: b.hasDevTools),
                                   before: cutoff)
    }

    /// In Cra's isolated world: "" when the page has nothing to lose, else why it must stay: text
    /// the user typed that is still there on the same URL (PageScript records trusted input;
    /// values a framework set, or text submitted by a navigation, don't count). Whether it plays
    /// is Chromium's to say, as in Chrome and Arc (`audible`, `audibleAt`): a video Chromium
    /// suspends in a hidden tab still reads `paused == false` here, and kept every YouTube tab
    /// awake all night (#275).
    private static let sleepProbe: String = {
        let js = """
        (() => {
          const edited = e => e.isContentEditable ? e.textContent.trim() !== ''
            : e.type === 'checkbox' || e.type === 'radio' ? e.checked !== e.defaultChecked
            : e.tagName === 'SELECT' ? [...e.options].some(o => o.selected !== o.defaultSelected)
            : (e.value ?? '') !== '';
          for (const entry of window.__cra?.typed ?? []) {
            const e = entry.ref.deref();
            if (!e || entry.href !== location.href) { window.__cra.typed.delete(entry); continue; }
            if (!e.isConnected) continue;
            if (edited(e)) return 'typed';
          }
          return '';
        })()
        """
        return evaluateParams(js, userGesture: false)
    }()

    /// In the page's world (leaves nothing behind): the page's own onbeforeunload. Listeners a
    /// framework adds with addEventListener don't count: nearly every app registers one, and the
    /// user never sees most of them fire.
    private static let beforeUnloadProbe = evaluateParams("typeof window.onbeforeunload === 'function' ? 'beforeunload' : ''", userGesture: false)

    /// The probe's answer; anything but a clean "" (an exception, no reply) refuses.
    private static func sleepRefusal(_ result: String?) -> String {
        guard let data = result?.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "no reply" }
        guard json["exceptionDetails"] == nil else { return "probe failed" }
        guard let value = (json["result"] as? [String: Any])?["value"] as? String else { return "no reply" }
        return value
    }

    /// Drop runtimes whose tabs no longer exist (archived, deleted). A page can't change
    /// its Chromium profile: one whose tab moved to a space with another profile, or whose
    /// space switched profiles, closes and loads its URL again there when shown.
    func pruneMissingTabs() {
        for id in runtimes.keys where store.item(id)?.isTab != true {
            unload(id)
        }
        PageEngines.overrides.forgetMissingTabs { store.item($0)?.isTab == true }
        PageEngines.videoPages.forgetMissingTabs { store.item($0)?.isTab == true }
        sleptTabs = sleptTabs.filter { store.item($0)?.isTab == true }
        for id in Array(redirectStates.keys) where store.item(id)?.isTab != true {
            redirectStates[id] = nil
        }
        for (id, rt) in runtimes where store.item(id)?.isTab == true && !inRightProfile(rt) {
            unload(id)
        }
    }

    private func inRightProfile(_ rt: TabRuntime) -> Bool {
        rt.browser.isIncognito || rt.browser.profilePath == store.profilePath(item: rt.tabID)
    }

    func closeAll() {
        for id in Array(runtimes.keys) { unload(id) }
        redirectStates.removeAll()
    }

    func layoutVisible() {
        for id in visibleTabIDs {
            guard let rt = runtimes[id] else { continue }
            let v = rt.browser.containerView
            v.frame = v.superview?.bounds ?? container.bounds
            fitPageView(rt)
        }
    }

    /// The page's own view fills its container again (CraCore PageViewFit). On the Chromium engine it follows the
    /// container as it resizes, keeping any offset Chromium gave it, so a page left higher than its card's page
    /// area stayed under the toolbar through resizes and tab switches until Cra quit (GitHub #1037). Said in cra.log,
    /// with where it was, when it had to move.
    func fitPageView(_ rt: TabRuntime) {
        guard rt.hostWindow == nil else { return }
        let container = rt.browser.containerView
        for page in container.subviews where NSStringFromClass(type(of: page)) == "WebContentsViewCocoa" {
            guard let misfit = PageViewFit.misfit(frame: page.frame, container: container.bounds) else { continue }
            log(rt.tabID, "page view \(misfit), fitted to its card again")
            page.frame = container.bounds
        }
    }

    /// cra://debug?pageViewOffset=<x>,<y>: the front page's own view moved that far in its container (y up), as
    /// Chromium can leave it, for the scenario that checks Cra puts it back (#1037). nil: where it is now, as
    /// "page view in its container: …" ("fills" or PageViewFit's misfit).
    func debugPageView(_ id: UUID, offset: CGPoint?) -> String {
        guard let rt = runtimes[id] else { return "page view: no page" }
        let container = rt.browser.containerView
        guard let page = container.subviews.first(where: { NSStringFromClass(type(of: $0)) == "WebContentsViewCocoa" }) else {
            return "page view: none in its container"
        }
        if let offset { page.frame = container.bounds.offsetBy(dx: offset.x, dy: offset.y) }
        return "page view in its container: \(PageViewFit.misfit(frame: page.frame, container: container.bounds) ?? "fills \(Int(container.bounds.width))x\(Int(container.bounds.height))")"
    }

    func tabID(of browser: CraBrowser) -> UUID? {
        guard let id = byBrowser[ObjectIdentifier(browser)], runtimes[id]?.browser === browser else { return nil }
        return id
    }

    /// The tab on screen whose page `view` (Chromium's page view or one inside it) belongs to:
    /// in its pane's card (EmbeddedPages), in its own Chrome window, or in its embedded container view.
    func visibleTabID(ofPageView view: NSView) -> UUID? {
        visibleTabIDs.first { id in
            guard let rt = runtimes[id] else { return false }
            if view.isDescendant(of: rt.browser.containerView) { return true }
            guard let host = rt.hostWindow else { return false }
            return view.window === host || (EmbeddedPages.pageViews(of: host)?.contains { view.isDescendant(of: $0) } ?? false)
        }
    }

    // MARK: Delete browsing data

    /// Chrome's Settings page (its Delete browsing data dialog) runs in Chromium; the command
    /// bar's history is Cra's. Hear the dialog's "Delete data" and clear the same history here.
    /// One wait per page (a second load finds the first); the page answers once, then it waits
    /// again.
    private func watchClearBrowsingData(_ browser: CraBrowser, item id: UUID) {
        let js = """
        (() => {
          if (typeof chrome === 'undefined' || typeof chrome.send !== 'function') return null;
          return window.__craClearBrowsingData ??= new Promise(resolve => {
            const send = chrome.send;
            chrome.send = function (name, args) {
              if (name === 'clearBrowsingData') {
                chrome.send = send;
                window.__craClearBrowsingData = null;
                resolve(JSON.stringify((args ?? []).slice(1)));
              }
              return send.apply(this, arguments);
            };
          });
        })()
        """
        let params: [String: Any] = ["expression": js, "returnByValue": true, "awaitPromise": true]
        let json = String(data: try! JSONSerialization.data(withJSONObject: params), encoding: .utf8)!
        browser.sendDevToolsMethod("Runtime.evaluate", params: json, completion: Self.replyOnMain { [weak self, weak browser] result, _ in
            guard let self, let browser, let message = Self.stringResult(result) else { return }
            // In a container's tab (Settings ▸ Containers ▸ Clear Data…, #1535) it deletes the container's own history only.
            if let range = BrowsingDataClear.historyRange(messageJSON: message, now: self.clock.now),
               TabContainerRule.clearsCommandBarHistory(inContainer: self.store.container(ofItem: id)) { self.store.clearHistory(range) }
            // And from the same folder's WebKit store, where the sites that open in Safari's engine keep theirs (#1753).
            if !browser.isIncognito, let clear = BrowsingDataClear.webKitClear(messageJSON: message, now: self.clock.now) {
                WebKitStores.clear(clear, profilePath: browser.profilePath)
            }
            if browser.currentURL.hasPrefix("chrome://settings") { self.watchClearBrowsingData(browser, item: id) }
        })
    }

    // MARK: Pages deleted in History

    /// chrome://history deletes pages in Chromium's history; the command bar's is Cra's. Hear which ones, in a tab or
    /// a Little Window, once Chromium has deleted them: the list says it when its removeVisits is done, and the groups
    /// ("By group") when they tell the page. The page keeps what it deletes until Cra asks again. An extension's
    /// chrome.history.deleteUrl isn't heard: only the engine could tell.
    static func watchDeletedPages(_ browser: CraBrowser, store: SidebarStore) {
        guard browser.currentURL.hasPrefix("chrome://history") else { return }
        let js = """
        (async () => {
          const s = window.__craDeletedPages ??= { urls: [], tell: null, hears: false };
          if (!s.hears) {
            s.hears = true;
            const page = await import('chrome://history/history.js');
            const deleted = urls => { s.urls.push(...urls); s.tell?.(); };
            const list = page.BrowserProxyImpl.getInstance().handler, remove = list.removeVisits;
            list.removeVisits = function (visits) {
              const done = remove.apply(this, arguments);
              done.then(() => deleted(visits.map(v => v.url)), () => {});
              return done;
            };
            page.historyClustersBrowserProxyFactory?.getInstance().callbackRouter.onVisitsRemoved.addListener(visits =>
              deleted(visits.flatMap(v => [v.rawVisitData, ...v.duplicates].map(r => r.url))));
          }
          if (!s.urls.length) await new Promise(tell => { s.tell = tell; });
          return JSON.stringify(s.urls.splice(0));
        })()
        """
        let params: [String: Any] = ["expression": js, "returnByValue": true, "awaitPromise": true]
        let json = String(data: try! JSONSerialization.data(withJSONObject: params), encoding: .utf8)!
        browser.sendDevToolsMethod("Runtime.evaluate", params: json, completion: replyOnMain { [weak browser, weak store] result, _ in
            guard let browser, let store, let answer = stringResult(result),
                  let urls = try? JSONDecoder().decode([String].self, from: Data(answer.utf8)) else { return }
            store.forgetPagesDeletedInHistory(urls, profilePath: browser.profilePath)
            watchDeletedPages(browser, store: store)
        })
    }

    // MARK: Picture in Picture

    /// Arc: "Enable Picture in Picture when you leave a video tab". The request
    /// goes out as the page is hidden, so the video keeps playing in the
    /// floating window; the page answers through didChangePictureInPicture.
    /// It goes through the protocol's user gesture like the player's button:
    /// the key press that lends the page activation raced the page going
    /// hidden, and PiP sometimes never opened.
    ///
    /// A call goes first through Chrome's own automatic Picture in Picture
    /// (AutoPictureInPictureTabHelper, which Arc uses for Google Meet), driven by Cra's tab switch
    /// as a tab strip drives it in Chrome (`Cra.autoPictureInPicture`). A page that uses
    /// the camera or microphone and registered an `enterpictureinpicture` media session handler
    /// has it run, and Chromium lets it open its Picture in Picture window without a gesture:
    /// Meet's "Automatic picture-in-picture" opens a Document Picture in Picture window of the
    /// call, which no `<video>` request can (GitHub #198). Chrome's per-site permission for
    /// automatic picture-in-picture applies. Any other page gets the video request; `video: false`
    /// skips that (a silent page when the window goes out of sight). The Site Control Center turns
    /// it off or on for one site (#326).
    private func leaveTab(_ tabID: UUID, video: Bool = true, switchingTabs: Bool = true) {
        if let rt = runtimes[tabID] { forgetLostPictureInPicture(rt) }
        guard let rt = runtimes[tabID], !store.isLocked(item: tabID), store.settings.allowsAutoPictureInPicture(url: rt.browser.currentURL),
              !rt.browser.isInPictureInPicture else { return }
        rt.pendingAutoPictureInPicture = true
        guard rt.browser.isCapturingMedia, !(rt.browser is WebKitBrowser) else {
            if video { requestPictureInPicture(tabID, automatic: true) }
            return
        }
        let browser = rt.browser
        let request = UUID()
        browser.agentFocus.latestCallRequest = request
        if switchingTabs { browser.setCallLeftForPictureInPicture(true) }
        let asked = clock.now
        browser.sendDevToolsMethod("Cra.autoPictureInPicture", params: #"{"tab":"hidden"}"#, completion: Self.replyOnMain { [weak self, weak rt, weak browser] result, _ in
            guard let browser else { return }
            let isLatestRequest = browser.agentFocus.latestCallRequest == request
            let answer = Self.jsonObject(result) ?? [:]
            let askedForCall = answer["asked"] as? Bool == true
            // A window opened by an older request still comes home when its tab is shown.
            guard askedForCall || isLatestRequest else { return }
            let alreadyInPictureInPicture = answer["pictureInPicture"] as? Bool == true
            if switchingTabs, !askedForCall, !alreadyInPictureInPicture { browser.setCallLeftForPictureInPicture(false) }
            guard let self, let rt, self.runtimes[tabID] === rt else { return }
            if askedForCall {
                // Chrome's own setting for the site: allow, so its overlay doesn't ask again over the window (#943).
                self.log(tabID, "asks the page for Picture in Picture (Chrome's setting: \(answer["chromeSetting"] as? String ?? "-"))")
                rt.sessionPictureInPictureAt = max(rt.sessionPictureInPictureAt ?? asked, asked)
                // What became of the call's window, for Export Diagnostics: Chrome doesn't say, and a window that
                // never opened, closed again or opened out of sight all read the same to the user (#1044). Looked
                // at every 50 ms, so a window Chrome closed within the second reads apart from one never opened.
                var watch = CallWindowWatch()
                for step in 1...19 {
                    self.clock.after(Double(step) * 0.05) {
                        watch.look(at: step * 50, windows: DocumentPictureInPictureSpring.windows().count)
                    }
                }
                self.clock.after(1) { [weak self, weak rt] in
                    guard let self, let rt, self.runtimes[tabID] === rt, rt.sessionPictureInPictureAt == asked else { return }
                    watch.look(at: 1000, windows: DocumentPictureInPictureSpring.windows().count)
                    self.log(tabID, "its Picture in Picture a second on: \(DocumentPictureInPictureSpring.shared.readout()); \(watch.summary)")
                }
                // Back on the tab before Chromium answered.
                if self.visibleTabIDs.contains(tabID), !self.windowCovered { self.returnToTab(rt) }
                if isLatestRequest { rt.pendingAutoPictureInPicture = false }
            } else if alreadyInPictureInPicture {
                rt.pendingAutoPictureInPicture = false
            } else if video, rt.pendingAutoPictureInPicture {
                self.requestPictureInPicture(tabID, automatic: true)
            } else {
                rt.pendingAutoPictureInPicture = false
            }
        })
    }

    /// Calls left while a video coming on screen still had the Picture in Picture window (#1044).
    private var callsWaitingForPictureInPicture: Set<UUID> = []

    /// Chrome opens a call's window only while no Picture in Picture window is up (AutoPictureInPictureMoment
    /// .callWaitsForWindow): the call is asked once the video coming home has left its window, or after two seconds
    /// if Cra never hears it leave.
    private func waitForPictureInPictureWindow(_ tabID: UUID) {
        log(tabID, "waits for the Picture in Picture window of the page coming on screen")
        callsWaitingForPictureInPicture.insert(tabID)
        clock.after(2) { [weak self] in self?.askWaitingCalls() }
    }

    /// The calls still out of sight are asked for their Picture in Picture; one shown again in the meantime is not.
    private func askWaitingCalls() {
        let waiting = callsWaitingForPictureInPicture
        callsWaitingForPictureInPicture = []
        for id in waiting where !visibleTabIDs.contains(id) { leaveTab(id, video: false) }
    }

    /// A split pane that stands in for a pinned tab: the Today copy `createSplit` and
    /// `addToSplit` make of a pinned or favorite tab, which loads the page anew.
    private func isSplitCopy(_ paneID: UUID, of tabID: UUID) -> Bool {
        guard let split = store.splitContaining(paneID), !split.children.contains(tabID) else { return false }
        return store.paneID(for: tabID, in: split) == paneID
    }

    /// A split's copy of a pinned tab, coming on screen without a page of its own, takes over the pinned tab's live
    /// page (SplitCopyPage, GitHub #1113): its back/forward list, sessionStorage and a sign-in only the page holds go
    /// with it, and a video plays on, as in Arc. The pinned tab is left without a page, as a slept one that closed,
    /// and loads again when it is selected. Otherwise false, and the pinned tab's page sleeps or stays (`hibernate`).
    private func handOver(_ tabID: UUID, to copyID: UUID) -> Bool {
        let page = runtimes[tabID].map { rt in
            (live: !rt.discarded && rt.browser.isCreated && !rt.browser.isClosed, pictureInPicture: rt.browser.isInPictureInPicture)
        }
        guard SplitCopyPage.decide(copyHasPage: runtimes[copyID] != nil, pinnedPage: page) == .handOver,
              let rt = release(tabID) else { return false }
        redirectStates[tabID] = nil
        sleptTabs.insert(tabID)
        Perf.count(.tabSlept, TabSleepPolicy.Reason.splitCopy.rawValue)
        log(tabID, "hands its page to its split copy")
        adopt(rt.browser, for: copyID, from: "its pinned tab's")
        delegate?.browserManagerDidUpdate(tabID)
        return true
    }

    /// Moves a pinned tab's live page to the Today tab "Separate From Pinned Tab" just made
    /// (SeparatedPinnedPage, GitHub #2457): its DOM, scroll position, sessionStorage and back/forward
    /// list go with it instead of reloading, and the pinned tab opens its home page fresh.
    @discardableResult
    func separatePage(from pinnedID: UUID, to separatedID: UUID, source: BrowserManager? = nil) -> Bool {
        let owner = source ?? self
        let page = owner.runtimes[pinnedID].map { rt in
            (live: !rt.discarded && rt.browser.isCreated && !rt.browser.isClosed,
             askingBeforeClose: rt.closeQuestion != nil)
        }
        guard SeparatedPinnedPage.decide(pinnedPage: page) == .handOver,
              let rt = owner.release(pinnedID) else { return false }
        rt.browser.setFocused(false)
        owner.redirectStates[pinnedID] = nil
        owner.log(pinnedID, "hands its page to a separated Today tab")
        // A muted page stays muted, so its new tab has to say so: its row's speaker and Mute read the tab.
        if store.item(pinnedID)?.tab?.muted == true { store.setMuted(separatedID, true) }
        let adopted = adopt(rt.browser, for: separatedID, from: "a pinned tab's", style: rt.style)
        adopted.themeColor = rt.themeColor
        adopted.toolbarReadLoad = rt.toolbarReadLoad
        adopted.backgroundColor = rt.backgroundColor
        adopted.videoDocumentReady = rt.videoDocumentReady
        adopted.snapshot = rt.snapshot
        adopted.snapshotNavigation = rt.snapshotNavigation
        adopted.snapshotCapturedAt = rt.snapshotCapturedAt
        if rt.browser.isInPictureInPicture {
            adopted.pictureInPictureSince = rt.pictureInPictureSince
            adopted.pictureInPictureSpaceID = rt.pictureInPictureSpaceID
            nowPlaying?.pictureInPicture.insert(separatedID)
        }
        scheduleHistorySave(separatedID)
        owner.delegate?.browserManagerDidUpdate(pinnedID)
        delegate?.browserManagerDidUpdate(separatedID)
        return true
    }

    /// A pinned tab whose page the split's copy now shows (⌥Return in the command bar on a pinned
    /// YouTube tab): Arc puts the pinned tab to sleep rather than opening its video in Picture in
    /// Picture, so one video plays, in the split (reported on X, 4 Nov). The page is discarded in
    /// place like any sleeping tab, and loads again when the pinned tab is selected.
    private func hibernate(_ tabID: UUID) {
        guard let rt = runtimes[tabID], !rt.browser.isInPictureInPicture else { return }
        log(tabID, "sleeps: its split copy shows the page")
        discard(tabID, rt, rt.browser.currentURL, .splitCopy, SleepPass(reason: .splitCopy, done: sleepPassLogged))
    }

    /// The window is out of sight: covered by another app, on another desktop or in the Dock.
    private(set) var windowCovered = false

    /// Whether a page in the window makes sound or is in a call, its video in Picture in Picture or not.
    var hasSoundInSight: Bool {
        visibleTabIDs.contains { runtimes[$0].map { $0.isAudible || $0.browser.isCapturingMedia } ?? false }
    }

    /// Whether any visible tab could enter automatic Picture in Picture if this window became covered.
    var hasAutoPiPCandidate: Bool {
        visibleTabIDs.contains { id in
            guard !videoSpaces.contains(id), let rt = runtimes[id], !rt.browser.isInPictureInPicture else { return false }
            if rt.pendingAutoPictureInPicture { return true }
            guard rt.isAudible || rt.browser.isCapturingMedia, !PageEngines.isInOwnFullscreen(rt.browser) else { return false }
            return store.settings.allowsAutoPictureInPicture(url: rt.browser.currentURL)
        }
    }

    /// Arc's presentPipForOccludedWindow: a window out of sight and not key leaves its video tabs
    /// the way a tab switch does (a four-finger swipe to another desktop, another app on top), and
    /// the video comes back when the window is key again. Only pages playing sound get the video
    /// request: it wants an unmuted video playing, and a page without one in its main frame gets
    /// the activation nudge, which an app switch shouldn't send to every page. A call (camera or
    /// microphone in use) has its own `enterpictureinpicture` handler run (Meet, #198).
    func windowVisibilityChanged(covered: Bool) {
        guard covered != windowCovered else { return }
        windowCovered = covered
        // A page in its own Space is on screen there, whatever covers this window: its Space is often what does.
        for id in visibleTabIDs where !videoSpaces.contains(id) {
            guard let rt = runtimes[id] else { continue }
            if covered {
                // A WebKit page's own fullscreen window covers this one: that is the video on
                // screen, not out of sight. Asked then, WebKit's Picture in Picture got stuck in its
                // transition and never opened for that video again.
                if rt.isAudible || rt.browser.isCapturingMedia, !PageEngines.isInOwnFullscreen(rt.browser) {
                    leaveTab(id, video: rt.isAudible, switchingTabs: false)
                }
            } else if rt.autoPictureInPicture || rt.pendingAutoPictureInPicture || rt.askedPictureInPictureOnLeave
                        || rt.sessionPictureInPictureAt != nil {
                returnToTab(rt)
            }
        }
    }

    func browser(_ browser: CraBrowser, didChangePictureInPicturePlayback playing: Bool) {
        PictureInPictureChrome.shared.isPlaying = playing
    }

    func browser(_ browser: CraBrowser, didChangePictureInPictureTime position: Double, duration: Double) {
        guard browser.isInPictureInPicture else { return }
        PictureInPictureChrome.shared.time = (position, duration)
    }

    /// Picture in Picture's "back to tab": select the tab in the space the video came from,
    /// bring its window up and put the video back in the page (also when the tab was already selected).
    private func bringToFront(_ tabID: UUID) {
        store.selectTab(tabID, in: runtimes[tabID]?.pictureInPictureSpaceID, window: windowID)
        container.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        runtimes[tabID]?.browser.exitPictureInPicture()
    }

    /// A WebKit page's video is in the system's Picture in Picture window, whose ↖ button is its
    /// "back to tab": the tab comes to the front, in its window, as Back to Tab on Cra's own
    /// window does for a Chromium page. Until then the button did nothing: WebKit asks for the page
    /// to be shown before it moves the video, and with the tab still hidden the window stayed up
    /// (#585). WebKit puts the video back itself.
    func webKitPageReturnsFromPictureInPicture(_ browser: CraBrowser) {
        guard let id = tabID(of: browser) else { return }
        log(id, "Picture in Picture: back to tab")
        runtimes[id]?.pendingAutoPictureInPicture = false
        store.selectTab(id, in: runtimes[id]?.pictureInPictureSpaceID, window: windowID)
        container.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        pictureInPictureReturning?(true)
        pictureInPictureReturnGeneration += 1
        let generation = pictureInPictureReturnGeneration
        clock.after(PictureInPictureReturn.longest) { [weak self] in
            guard let self, self.pictureInPictureReturnGeneration == generation else { return }
            self.pictureInPictureReturning?(false)
        }
    }

    /// Back on the tab: the video Cra put in Picture in Picture on leaving comes home, as Chrome's automatic
    /// Picture in Picture does. One the user opened (the page's button, the sidebar player's) stays in its window
    /// until they close it or press Back to Tab, so a click on its tab, meant or not, doesn't undo it. Arc 1.168
    /// closed the window whenever the tab it came from was in front again, however it was opened.
    ///
    /// A video Cra asked for on leaving comes out even when Cra never heard its window open (#1061: after
    /// a few switches YouTube stayed on "Playing in picture-in-picture" with a black player, its window up
    /// and no "enters Picture in Picture" logged). The page is asked what it has in Picture in Picture,
    /// and cra.log says when that was a window Cra didn't know about.
    private func returnToTab(_ rt: TabRuntime) {
        rt.pendingAutoPictureInPicture = false
        let asked = rt.askedPictureInPictureOnLeave
        rt.askedPictureInPictureOnLeave = false
        if rt.browser.isInPictureInPicture {
            if rt.autoPictureInPicture { rt.browser.exitPictureInPicture() }
        } else if asked {
            takeBackUnheardPictureInPicture(rt)
        }
        if let asked = rt.sessionPictureInPictureAt {
            rt.sessionPictureInPictureAt = nil
            log(rt.tabID, "comes back from its Picture in Picture: \(DocumentPictureInPictureSpring.shared.readout())")
            closeAutomaticPictureInPicture(rt, again: clock.now.timeIntervalSince(asked) < 2)
        }
    }

    /// The page's own answer, for a tab Cra asked for its video on leaving but never heard enter Picture
    /// in Picture: the main frame says whether it has a video there (and lets it go), and every frame
    /// gets the exit, which does nothing in a frame without one. Only while the tab is still in front:
    /// out of sight again, the video belongs in its window.
    private func takeBackUnheardPictureInPicture(_ rt: TabRuntime) {
        let js = "(function(){if(!document.pictureInPictureElement)return 'none';document.exitPictureInPicture().catch(function(){});return 'out';})()"
        let inFront = { [weak self, weak rt] () -> Bool in
            MainActor.assumeIsolated {
                guard let self, let rt else { return false }
                return self.runtimes[rt.tabID] === rt && self.visibleTabIDs.contains(rt.tabID) && !self.windowCovered
                    && !rt.browser.isInPictureInPicture
            }
        }
        // After the switch that brought the tab back: it is in front once `show` has finished.
        DispatchQueue.main.async { [weak self, weak rt] in
            guard let rt else { return }
            rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(js, userGesture: false),
                                ifCurrent: inFront) { [weak self, weak rt] result, _ in
                DispatchQueue.main.async {
                    guard let self, let rt, inFront() else { return }
                    if Self.stringResult(result) == "out" {
                        self.log(rt.tabID, "takes its video back from a Picture in Picture window Cra never heard open")
                    }
                    rt.browser.exitPictureInPicture()
                }
            }
        }
    }

    /// A Chromium page that still says it's in Picture in Picture with no window up lost its window without Chromium
    /// saying so (AutoPictureInPictureMoment.lostWindow, #2210): it leaves Picture in Picture here, as it would have
    /// then, so leaving its tab asks for the window again.
    private func forgetLostPictureInPicture(_ rt: TabRuntime) {
        guard rt.browser.isInPictureInPicture, !(rt.browser is WebKitBrowser),
              AutoPictureInPictureMoment.lostWindow(inPictureInPictureSince: rt.pictureInPictureSince, now: clock.now,
                                                    windowUp: PictureInPictureChrome.shared.windowUp
                                                        || !DocumentPictureInPictureSpring.windows().isEmpty) else { return }
        log(rt.tabID, "lost its Picture in Picture window without Chromium saying so")
        // The engine's flag has no setter: Chromium alone moves it, and here it never did.
        rt.browser.setValue(false, forKey: "isInPictureInPicture")
        browser(rt.browser, didChangePictureInPicture: false)
    }

    /// `cra://debug?pipLoseWindow=1`: this window's Picture in Picture videos go back to their pages without Cra
    /// hearing it, and their tabs go on saying they are in Picture in Picture with no window up (the state #2210 was
    /// left in after Hotstar autoplayed the next episode).
    func debugLosePictureInPictureWindow() {
        for (id, rt) in runtimes where rt.browser.isInPictureInPicture && !(rt.browser is WebKitBrowser) {
            let browser = rt.browser
            browser.delegate = nil
            browser.exitPictureInPicture()
            clock.after(1) { [weak self, weak browser] in
                guard let self, let browser else { return }
                self.debugRelisten(id, browser, polls: 20)
            }
        }
    }

    /// Cra listens again once Chromium has dropped the video from Picture in Picture: on a slow Mac its leave can come
    /// after a second, and Cra must not hear it (it was heard on CI's runners). A tab whose flag still says so is waited
    /// for, a quarter second at a time for up to five more seconds, then given half a second for the leave to land.
    private func debugRelisten(_ id: UUID, _ browser: CraBrowser, polls: Int, waited: Bool = false) {
        if browser.isInPictureInPicture, polls > 0 {
            clock.after(0.25) { [weak self, weak browser] in
                guard let self, let browser else { return }
                self.debugRelisten(id, browser, polls: polls - 1, waited: true)
            }
            return
        }
        let relisten: @MainActor () -> Void = { [weak self, weak browser] in
            guard let self, let browser else { return }
            browser.setValue(true, forKey: "isInPictureInPicture")
            browser.delegate = self
            self.log(id, "loses its Picture in Picture window unheard (debug)")
        }
        if waited { clock.after(0.5, relisten) } else { relisten() }
    }

    /// `cra://debug?pipForget=1`: Cra forgets this window's Picture in Picture videos as if it never heard
    /// them open, while the windows stay up (the state #1061 was left in): the engine's flag, the
    /// automatic mark and the floating window's controls.
    func debugForgetPictureInPicture() {
        for (id, rt) in runtimes where rt.browser.isInPictureInPicture && !(rt.browser is WebKitBrowser) {
            (rt.browser as AnyObject as? NSObject)?.setValue(false, forKey: "isInPictureInPicture")
            rt.autoPictureInPicture = false
            nowPlaying?.pictureInPicture.remove(id)
            PictureInPictureChrome.shared.videoLeft()
            log(id, "forgets its Picture in Picture window (debug)")
        }
    }

    /// Chrome closes the window automatic Picture in Picture opened when its tab is in front
    /// again, and the page takes its content back as the window goes (Meet's call returns to the
    /// tab). A window the page was still opening (the user came straight back) is closed once it
    /// Arc's Minimize on the Picture in Picture window: the video leaves the window and plays on
    /// in its tab, without going to it, and the sidebar's player has the tab with its Picture in
    /// Picture button, which brings the video back out (#434). A tab without a card (the engine takes
    /// it away 2.5 s after the media session ends, #411; on a WebKit page the card follows sound, so a
    /// muted video has none) gets one here, or Minimize would leave it with no way back but its tab.
    func minimizePictureInPicture(_ id: UUID) {
        guard let rt = runtimes[id], rt.browser.isInPictureInPicture else { return }
        log(id, "minimizes Picture in Picture, keeps playing")
        if let np = nowPlaying {
            if np.entries.contains(where: { $0.id == id }) {
                np.update(id) { $0.hasVideo = true }
            } else {
                np.entries.append(.init(id: id, playing: rt.browser.isPictureInPicturePlaying, hasVideo: true))
            }
            np.earnCard(id)
        }
        rt.browser.exitPictureInPicture()
    }

    /// is up, a second later, if the tab is still in front.
    private func closeAutomaticPictureInPicture(_ rt: TabRuntime, again: Bool) {
        rt.browser.sendDevToolsMethod("Cra.autoPictureInPicture", params: #"{"tab":"shown"}"#) { _, _ in }
        guard again else { return }
        clock.after(1) { [weak self, weak rt] in
            guard let self, let rt, self.visibleTabIDs.contains(rt.tabID), !self.windowCovered else { return }
            rt.browser.sendDevToolsMethod("Cra.autoPictureInPicture", params: #"{"tab":"shown"}"#) { _, _ in }
        }
    }

    /// Its space locked (#929). A call goes on until it ends (didChangeMediaCapture): only its card is gone.
    func quietForLock(_ id: UUID) {
        guard let rt = runtimes[id], !rt.discarded, rt.browser.quietForLock() else { return }
        rt.mutedForLock = true
    }

    /// A space opened: its pages have the sound their tabs' Mute says again. What was paused stays paused.
    func endLockQuiet() {
        for (id, rt) in runtimes where rt.mutedForLock && !store.isLocked(item: id) {
            rt.mutedForLock = false
            rt.browser.setAudioMuted(store.item(id)?.tab?.muted ?? false)
        }
    }

    func browser(_ browser: CraBrowser, didChangePictureInPicture active: Bool) {
        guard let id = tabID(of: browser), let rt = runtimes[id] else { return }
        // Asked for before its space locked, and up only now.
        if active, store.isLocked(item: id) { browser.exitPictureInPicture() }
        if let np = nowPlaying, np.pictureInPicture.contains(id) != active {
            if active { np.pictureInPicture.insert(id) } else { np.pictureInPicture.remove(id) }
        }
        awaitPictureInPicture(id, false)
        log(id, active ? "enters Picture in Picture" : "leaves Picture in Picture")
        // WebKit's video goes to the system's own Picture in Picture window, with its own controls.
        if browser is WebKitBrowser {
            if !active {
                pictureInPictureReturnGeneration += 1
                pictureInPictureReturning?(false)
            }
        } else if active {
            // The floating window's hover controls act on this tab.
            PictureInPictureChrome.shared.actions = PictureInPictureActions(
                backToTab: { [weak self] in self?.bringToFront(id) },
                togglePlayback: { [weak browser] in browser?.togglePictureInPicturePlayback() },
                skip: { [weak browser] s in browser?.skipPictureInPicture(by: s) },
                seek: { [weak browser] s in browser?.seekPictureInPicture(to: s) },
                close: { [weak browser] in browser?.closePictureInPicture() },
                minimize: { [weak self] in self?.minimizePictureInPicture(id) },
                captions: { [weak browser] last, answer in
                    // Left waiting in the page until the video's subtitles differ from `last` (PictureInPictureCaptions).
                    guard let browser, browser.isInPictureInPicture else { return }
                    let params = Self.jsonObjectString(["expression": "window.__craCaptions?.next(\(Self.jsonString(last)))",
                                                        "returnByValue": true, "awaitPromise": true])
                    browser.evaluate(inIsolatedWorld: PageScript.world, params: params, completion: Self.replyOnMain { result, _ in
                        answer(Self.stringResult(result).flatMap { try? JSONDecoder().decode(String.self, from: Data($0.utf8)) })
                    })
                })
            PictureInPictureChrome.shared.isPlaying = browser.isPictureInPicturePlaying
            PictureInPictureChrome.shared.time = (0, 0)   // the page says where its video is right after
            PictureInPictureChrome.shared.address = PictureInPictureLayout.address(of: browser.currentURL)
            PictureInPictureChrome.shared.videoEntered()
        } else {
            PictureInPictureChrome.shared.videoLeft()
        }
        if active {
            NotificationCenter.default.post(name: Self.videoEnteredPictureInPicture, object: browser)
            let focused = store.focusedSpaceID(window: windowID)
            rt.pictureInPictureSpaceID = visibleTabIDs.contains(id) ? focused : (rt.lastShownSpaceID ?? focused)
            rt.autoPictureInPicture = rt.pendingAutoPictureInPicture
            rt.pendingAutoPictureInPicture = false
            rt.pictureInPictureSince = clock.now
            // The request from leaving the tab landed after the user came back.
            if rt.autoPictureInPicture, id == visibleTabID, !windowCovered { browser.exitPictureInPicture() }
        } else {
            rt.autoPictureInPicture = false
            rt.pictureInPictureSpaceID = nil
            rt.pictureInPictureSince = nil
            // The window a waiting call needs is free once no page here has it (#1044); Chrome lets go of it just after.
            if !callsWaitingForPictureInPicture.isEmpty, !runtimes.values.contains(where: { $0.browser.isInPictureInPicture }) {
                clock.after(0.1) { [weak self] in self?.askWaitingCalls() }
            }
        }
        delegate?.browserManagerDidUpdate(id)
    }

    // MARK: CraBrowserDelegate

    func browser(_ browser: CraBrowser, didChangeTitle title: String) {
        guard let id = tabID(of: browser) else { return }
        runtimes[id]?.titleSinceDocumentStarted = true
        // The error page's title is the failed page's host: the row shows it, and the tab keeps the last page's name,
        // as in Arc.
        store.updateTab(id, title: title, errorPage: runtimes[id]?.errorPageTitle.namesTab == false)
        // A title set while the page loads or just after (Linear's issue, put in by its script) goes in its visit.
        if !browser.isIncognito, let rt = runtimes[id], rt.historyTitle.takes(at: clock.now) {
            store.retitleVisit(url: rt.historyTitle.visit ?? browser.currentURL, title: title)
        }
        delegate?.browserManagerDidUpdate(id)
    }

    func browser(_ browser: CraBrowser, didChangeMediaCapture capturing: Bool) {
        guard let id = tabID(of: browser) else { return }
        log(id, capturing ? "uses the camera or microphone" : "stopped using the camera and microphone")
        if !capturing { browser.setCallLeftForPictureInPicture(false) }
        followCall(id, capturing: capturing)
        if !capturing, store.isLocked(item: id) { quietForLock(id) }
        delegate?.browserManagerDidUpdate(id)
    }

    /// A tab in a call has a card in the sidebar player with the call's buttons, as Arc's (#1054): made when it
    /// starts capturing (a call's sound never makes a music card), gone when the call it made it for ends.
    private func followCall(_ id: UUID, capturing: Bool) {
        guard let np = nowPlaying, let rt = runtimes[id] else { return }
        switch PlayerCall.cardChange(capturing: capturing, hasCard: np.entries.contains { $0.id == id }, madeByCall: rt.callCard) {
        case .make:
            rt.playerCardRemoval?.cancel()
            rt.playerCardRemoval = nil
            np.entries.append(.init(id: id, playing: true))
            rt.callCard = true
        case .remove:
            np.remove(id)
            rt.callCard = false
        case .none:
            break
        }
        if capturing {
            refreshMediaControls(id)
        } else {
            rt.callCard = false
            np.update(id) { $0.call = nil }
        }
    }

    func browserDidChangeTabSharing(_ browser: CraBrowser) {
        guard tabID(of: browser) != nil else { return }
        delegate?.browserManagerTabSharingChanged()
    }

    func browser(_ browser: CraBrowser, didChangeAudible audible: Bool) {
        guard let id = tabID(of: browser), let rt = runtimes[id] else { return }
        rt.audibleAt = clock.now
        holdAudible(rt, audible: audible)
        // The media session makes and plays the card where the engine reports it (#411).
        if let np = nowPlaying, !browser.reportsMediaSession {
            if np.entries.contains(where: { $0.id == id }) {
                np.update(id) { $0.playing = audible }
            } else if audible && !browser.hasUncontrollableSound {
                np.entries.append(.init(id: id, playing: true))
            }
            if audible { refreshMediaControls(id) }
        }
        delegate?.browserManagerDidUpdate(id)
        if audible { delegate?.browserManagerSoundStarted() }
    }

    /// Chrome's framework says a page's sound as it is (WebContentsObserver::OnAudioStateChanged; the 2 s a tab's
    /// speaker stays are Chrome's tab strip's own, its RecentlyAudibleHelper), so a video of someone talking
    /// blinked the speaker in its row on and off with every pause. Its 2 s are kept here: the tab goes quiet 2 s
    /// after its page did, unless the sound came back first. A WebKit page holds its own, and reports no media
    /// session.
    private func holdAudible(_ rt: TabRuntime, audible: Bool) {
        guard rt.browser.reportsMediaSession else { return }
        rt.audibleQuiet?.cancel()
        rt.audibleQuiet = nil
        guard rt.audibleHold.setPlaying(audible) == .holdThenQuiet else { return }
        waitOutQuiet(rt, for: AudibleHold.quiet)
    }

    /// The tab goes quiet once `delay` has passed, unless sound comes back first: 2 s as its page goes quiet, what
    /// is left of them where it arrives in a hold from another window (`add`), the one it left having stopped its
    /// wait (`release`).
    private func waitOutQuiet(_ rt: TabRuntime, for delay: TimeInterval) {
        rt.audibleQuiet?.cancel()
        let id = rt.tabID
        rt.audibleQuiet = clock.after(delay) { [weak self, weak rt] in
            guard let self, let rt, self.runtimes[id] === rt else { return }
            rt.audibleQuiet = nil
            if rt.audibleHold.quietEnded() { self.delegate?.browserManagerDidUpdate(id) }
        }
    }

    /// Music notes follow sound immediately; the speaker and player cards keep the audible hold.
    /// A card paused then resumed within that hold also needs the immediate start event.
    func browser(_ browser: CraBrowser, didChangeInfoBars infoBars: [[String: Any]]) {
        guard let id = tabID(of: browser), let rt = runtimes[id] else { return }
        let bars = infoBars.compactMap { PageInfoBar($0) }
        guard bars != rt.infoBars else { return }
        rt.infoBars = bars
        log(id, bars.isEmpty ? "info bars gone" : "info bars: \(bars.map { $0.message }.joined(separator: " | "))")
        delegate?.browserManagerPageWindowsChanged(focus: false)
    }

    func browser(_ browser: CraBrowser, didChangeSoundPlaying playing: Bool) {
        guard let id = tabID(of: browser), let rt = runtimes[id] else { return }
        let changed = rt.soundPlaying != playing
        rt.soundPlaying = playing
        let followsSound = !browser.reportsMediaSession
        let resumesCard = followsSound && playing && nowPlaying?.entries.contains(where: { $0.id == id && !$0.playing }) == true
        if resumesCard { nowPlaying?.update(id) { $0.playing = true } }
        // A ding made no card (#411); media starting within its hold has no audible edge of its own.
        let startsCard = followsSound && playing && rt.isAudible && !browser.hasUncontrollableSound
            && nowPlaying?.entries.contains(where: { $0.id == id }) == false
        if startsCard {
            nowPlaying?.entries.append(.init(id: id, playing: true))
            refreshMediaControls(id)
        }
        guard changed || resumesCard || startsCard else { return }
        delegate?.browserManagerDidUpdate(id)
    }

    /// Chromium's media session (#411): the card is made and plays while the session is controllable
    /// and active, shows paused while it is suspended, and leaves 2.5 s after it ends, as Chrome's
    /// media controls do. A ding or Web Audio leaves it as it is (PlayerCardSession).
    func browser(_ browser: CraBrowser, didChangeMediaSessionState state: CraMediaSessionState, controllable: Bool) {
        guard let id = tabID(of: browser), let rt = runtimes[id] else { return }
        let session: PlayerCardSession.State
        switch state {
        case .active: session = .active
        case .ducking: session = .ducking
        case .suspended: session = .suspended
        default: session = .inactive
        }
        let change = rt.playerCard.update(session, controllable: controllable)
        guard let np = nowPlaying else { return }
        switch change {
        case .none:
            return
        case .show(let playing):
            rt.playerCardRemoval?.cancel()
            rt.playerCardRemoval = nil
            rt.callCard = false
            if np.entries.contains(where: { $0.id == id }) {
                np.update(id) { $0.playing = playing }
            } else if playing {
                np.entries.append(.init(id: id, playing: true))
            } else {
                return
            }
            if playing { refreshMediaControls(id) }
        case .removeLater:
            // A call keeps its card while it lasts (#1054): it goes with the call (followCall).
            if rt.browser.isCapturingMedia, np.entries.contains(where: { $0.id == id }) {
                rt.callCard = true
                return
            }
            guard np.entries.contains(where: { $0.id == id }), rt.playerCardRemoval == nil else { return }
            np.update(id) { $0.playing = false }
            rt.playerCardRemoval = clock.after(PlayerCardSession.endedDelay) { [weak self, weak rt] in
                guard let self, let rt, self.runtimes[id] === rt else { return }
                rt.playerCardRemoval = nil
                self.nowPlaying?.remove(id)
                self.delegate?.browserManagerDidUpdate(id)
            }
        }
        delegate?.browserManagerDidUpdate(id)
    }

    // MARK: Now playing

    /// Play/pause, previous and next for the sidebar player. The page's own media session
    /// handlers go first (YouTube, Spotify and SoundCloud skip tracks that way), else the page's
    /// media elements.
    func performNowPlaying(_ id: UUID, _ action: NowPlaying.Action) {
        let op: String
        switch action {
        case .togglePlayback: op = "toggle"
        case .previous: op = "previoustrack"
        case .next: op = "nexttrack"
        case .dismiss: op = "pause"; nowPlaying?.remove(id)
        case .pictureInPicture:
            requestPictureInPicture(id, automatic: false)
            return
        case .setVolume(let v):
            nowPlaying?.update(id) { $0.volume = v }
            let js = "(v => { if (window.__cra) window.__cra.volume = v; document.querySelectorAll('video,audio').forEach(m => m.volume = v); })(\(max(0, min(1, v))))"
            runtimes[id]?.browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(js, userGesture: false)) { _, _ in }
            return
        case .skip(let seconds): return seekMedia(id, by: seconds, to: nil)
        case .seek(let seconds): return seekMedia(id, by: 0, to: seconds)
        case .refreshMedia: return refreshMediaInfo(id)
        case .call(let button):
            // The page's own handler (Meet's mute and camera), as Arc's call buttons run it; the card
            // follows what the page then tells its media session (browserDidChangeMediaSessionCall).
            guard let rt = runtimes[id], !(rt.browser is WebKitBrowser) else { return }
            rt.browser.sendDevToolsMethod("Cra.mediaSession", params: Self.jsonObjectString(["action": button.rawValue])) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshMediaControls(id) }
            }
            return
        case .toggleMute, .show: return
        }
        guard let rt = runtimes[id] else { nowPlaying?.remove(id); return }
        // Play/pause reads the page first, then decides with the card (PlayerToggle): Spotify and
        // SoundCloud play outside the document, so no element of theirs says they play (#1188).
        if op == "toggle" {
            let cardPlaying = nowPlaying?.entries.first { $0.id == id }?.playing ?? false
            rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(PlayerToggle.script, userGesture: false)) { [weak self, weak rt] result, _ in
                DispatchQueue.main.async {
                    guard let self, let rt, self.runtimes[id] === rt else { return }
                    let op = PlayerToggle.op(page: Self.stringResult(result), cardPlaying: cardPlaying).rawValue
                    if rt.browser is WebKitBrowser { self.performWebKitNowPlaying(id, rt, op) } else { self.performChromiumNowPlaying(id, rt, op) }
                }
            }
            return
        }
        if rt.browser is WebKitBrowser { return performWebKitNowPlaying(id, rt, op) }
        performChromiumNowPlaying(id, rt, op)
    }

    /// Play, pause, previous or next on a Chromium page.
    private func performChromiumNowPlaying(_ id: UUID, _ rt: TabRuntime, _ op: String) {
        // Chromium routes the page's own media session handlers (YouTube, Spotify and SoundCloud
        // skip tracks that way), as Arc does: `Cra.mediaSession` runs the handler the way
        // Chrome's media keys do, and a page without one has its media elements played or paused.
        rt.browser.sendDevToolsMethod("Cra.mediaSession", params: Self.jsonObjectString(["action": op])) { [weak self, weak rt] result, _ in
            DispatchQueue.main.async {
                guard let self, let rt else { return }
                if Self.jsonObject(result)?["handled"] as? Bool == true {
                    if op == "play" || op == "pause" { self.nowPlaying?.update(id) { $0.playing = op == "play" } }
                } else if op == "play" || op == "pause" {
                    self.mediaElements(id, rt, op)
                }
            }
        }
    }

    /// The page's media elements: "play" plays the one that played last (or the first), "pause"
    /// pauses them all. No user gesture: the page has been playing, so it already has its activation.
    private func mediaElements(_ id: UUID, _ rt: TabRuntime, _ op: String) {
        let js = """
        ((op) => {
          const media = [...document.querySelectorAll('video,audio')];
          if (op === 'pause') media.forEach(m => m.pause());
          else if (op === 'play') (media.find(m => m.currentTime > 0 && !m.ended) ?? media[0])?.play();
          return op === 'pause' ? 'paused' : 'playing';
        })(\(Self.jsonString(op)))
        """
        rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(js, userGesture: false)) { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let state = Self.stringResult(result) else { return }
                self?.nowPlaying?.update(id) { $0.playing = state == "playing" }
            }
        }
    }

    /// A WebKit page: its media session handlers through PageScript's wrapper. Play/pause comes
    /// here decided (PlayerToggle).
    private func performWebKitNowPlaying(_ id: UUID, _ rt: TabRuntime, _ op: String) {
        let js = """
        ((op) => {
          const cra = window.__cra, has = cra ? cra.query() : [];
          const media = [...document.querySelectorAll('video,audio')];
          const playing = media.some(m => !m.paused && !m.ended);
          if (has.includes(op)) cra.send(op);
          else if (op === 'pause') media.forEach(m => m.pause());
          else if (op === 'play') (media.find(m => m.currentTime > 0 && !m.ended) ?? media[0])?.play();
          return op === 'pause' ? 'paused' : op === 'play' ? 'playing' : playing ? 'playing' : 'paused';
        })(\(Self.jsonString(op)))
        """
        // No user gesture: the page has been playing, so it already has its activation, and the
        // page's own handlers shouldn't get a fresh one from Cra (PageScript).
        rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(js, userGesture: false)) { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let state = Self.stringResult(result) else { return }
                self?.nowPlaying?.update(id) { $0.playing = state == "playing" }
            }
        }
    }

    /// The player's Picture in Picture button, and leaving a video tab. The tab is (about to be) off
    /// screen, so the key press that lends a page user activation for the context menu's Picture in
    /// Picture doesn't reliably reach it; the protocol's user gesture does. Only a player in an
    /// iframe falls back to the page path. Leaving a tab takes only an audible, playing video of
    /// some size, as the page path does (muted ones are hover previews or GIF-like loops).
    ///
    /// The gesture goes only to a page that has such a video: a first look runs without one. A
    /// user gesture is a page's licence to open pop-ups for the next few seconds, and leaving any
    /// tab handed one out, so a page could open a window as it was left (#357).
    ///
    /// Which video, and what a page's `disablePictureInPicture` means to the ask, is
    /// `PictureInPictureRequest`'s: Netflix's player sets it, and on a WebKit page the video is taken
    /// all the same. An ask that opens nothing says why in the log.
    /// #1818: a tab whose automatic Picture in Picture is being asked for has no card in the sidebar player until the
    /// window opens, the page turns it down or SidebarPlayerCards.pictureInPictureWait has passed.
    private func awaitPictureInPicture(_ id: UUID, _ waiting: Bool) {
        guard let np = nowPlaying, np.awaitingPictureInPicture.contains(id) != waiting else { return }
        if waiting { np.awaitingPictureInPicture.insert(id) } else { np.awaitingPictureInPicture.remove(id) }
    }

    private func requestPictureInPicture(_ id: UUID, automatic: Bool) {
        guard let rt = runtimes[id] else { return }
        let browser = rt.browser
        let webKit = browser is WebKitBrowser
        if automatic, !webKit { rt.askedPictureInPictureOnLeave = true }
        // The user's own ask: the window it opens is theirs, even after a leave that found no video to take.
        if !automatic { rt.pendingAutoPictureInPicture = false }
        if automatic {
            awaitPictureInPicture(id, true)
            clock.after(SidebarPlayerCards.pictureInPictureWait) { [weak self] in self?.awaitPictureInPicture(id, false) }
        }
        func evaluate(_ request: Bool, then: @escaping (String?) -> Void) {
            let script = PictureInPictureRequest.script(engine: webKit ? .webKit : .chromium, automatic: automatic, request: request)
            let params: [String: Any] = ["expression": script, "returnByValue": true, "awaitPromise": true, "userGesture": request]
            let json = String(data: try! JSONSerialization.data(withJSONObject: params), encoding: .utf8)!
            browser.sendDevToolsMethod("Runtime.evaluate", params: json) { result, _ in
                DispatchQueue.main.async { then(Self.stringResult(result)) }
            }
        }
        // What follows a page that opened nothing: a Chromium page's frames get the engine's request
        // (a player in an iframe). A WebKit page has no such request, but asked for (the menu, the
        // player's button), WebKit's own toggle follows, as Safari's menu does it: the page's request
        // can be turned down there for want of a user gesture (#585). Leaving a tab takes only what
        // the page's request took. Only an ask that nothing follows is logged.
        let finish = { [weak self, weak browser] (raw: String?) in
            let answer = PictureInPictureRequest.Answer(raw)
            let follows = webKit ? WebKitPictureInPicture.followsPageAnswer(raw, automatic: automatic)
                                 : PictureInPictureRequest.step(after: answer) == .frames
            // The page's own video has answered, or there is none (a page of sound alone, #1818): the card shows now.
            // A player in an iframe, which the engine's request below may still open, keeps its card meanwhile.
            if automatic { self?.awaitPictureInPicture(id, false) }
            if follows { browser?.requestPictureInPicture(automatic: automatic); return }
            if let line = PictureInPictureRequest.logLine(answer, automatic: automatic) { self?.log(id, line) }
        }
        evaluate(false) { look in
            guard PictureInPictureRequest.step(after: .init(look)) == .request else { return finish(look) }
            evaluate(true, then: finish)
        }
    }

    /// The Mac woke (#275): Chromium's audio service can end in the night without telling a tab
    /// it went quiet, so every card reads its tab's sound again, and a playing one its buttons.
    func systemDidWake() {
        guard let np = nowPlaying else { return }
        for entry in np.entries {
            guard let rt = runtimes[entry.id], !rt.discarded else { np.remove(entry.id); continue }
            let audible = rt.isAudible
            np.update(entry.id) { $0.playing = audible }
            if audible { refreshMediaControls(entry.id) }
        }
    }

    /// Which track buttons the page answers (media session handlers), and whether it has a video.
    private func refreshMediaControls(_ id: UUID) {
        guard let browser = runtimes[id]?.browser else { return }
        refreshMediaInfo(id)
        let webKit = browser is WebKitBrowser
        let js = """
        (() => { const has = \(webKit ? "window.__cra?.query() ?? []" : "[]");
          return (has.includes('previoustrack') ? 'p' : '') + (has.includes('nexttrack') ? 'n' : '') + (document.querySelector('video') ? 'v' : ''); })()
        """
        browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(js, userGesture: false)) { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let has = Self.stringResult(result) else { return }
                self?.nowPlaying?.update(id) {
                    $0.hasVideo = has.contains("v")
                    if webKit { $0.hasPrevious = has.contains("p"); $0.hasNext = has.contains("n") }
                }
            }
        }
        guard !webKit else { return }
        browser.sendDevToolsMethod("Cra.mediaSession", params: "{}") { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let session = Self.jsonObject(result), let actions = session["actions"] as? [String] else { return }
                let capturing = self?.runtimes[id]?.browser.isCapturingMedia ?? false
                let call = PlayerCall.read(capturing: capturing, actions: actions, microphone: session["microphone"] as? String,
                                           camera: session["camera"] as? String)
                self?.nowPlaying?.update(id) {
                    $0.hasPrevious = actions.contains("previoustrack")
                    $0.hasNext = actions.contains("nexttrack")
                    $0.call = call
                }
            }
        }
    }

    /// The page's call changed (#1054): its microphone or camera, or the call actions it handles. Its card reads
    /// them again; a tab with no card has nothing to show (its card reads them when the capture makes it).
    func browserDidChangeMediaSessionCall(_ browser: CraBrowser) {
        guard let id = tabID(of: browser), nowPlaying?.entries.contains(where: { $0.id == id }) == true else { return }
        refreshMediaControls(id)
    }

    // MARK: Island player (Discussion #761)

    /// The island always reads the playback clock. Expanded compact cards only ask for artwork.
    func refreshMediaInfo(_ id: UUID) {
        guard let runtime = runtimes[id] else { return }
        let compact = store.settings.nowPlayingStyle == .arc
        let request: UUID?
        if compact {
            guard store.settings.nowPlayingArtworkGradient, let np = nowPlaying,
                  let token = np.compactArtwork.beginRead(id),
                  np.shown.contains(where: { $0.id == id && $0.call == nil }) else { return }
            request = token
        } else {
            request = nil
        }
        let script = compact ? NowPlayingMedia.artworkScript : NowPlayingMedia.script
        runtime.browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(script, userGesture: false)) { [weak self, weak runtime] result, _ in
            DispatchQueue.main.async {
                guard let self, let np = self.nowPlaying, let runtime, self.runtimes[id] === runtime,
                      np.entries.contains(where: { $0.id == id }) else { return }
                let read = Self.stringResult(result).flatMap(NowPlayingMedia.parse)
                if let request {
                    let url = read?.artworkURL(forPixels: NowPlayingArtwork.pixels)
                    guard self.store.settings.nowPlayingStyle == .arc, self.store.settings.nowPlayingArtworkGradient,
                          np.shown.contains(where: { $0.id == id && $0.call == nil }),
                          np.compactArtwork.receive(url, for: id, request: request), let url else { return }
                    NowPlayingArtwork.shared.load(url, through: runtime.browser, paletteOnly: true)
                    return
                }
                guard self.store.settings.nowPlayingStyle == .island else { return }
                let now = self.clock.now.timeIntervalSinceReferenceDate
                var media = read
                np.update(id) { e in
                    // A page that plays outside the document shows no element's time (#1188).
                    if let read { (media, e.playsOutsideDocument) = read.shown(cardPlaying: e.playing, outside: e.playsOutsideDocument) }
                    e.media = media
                    e.mediaReadAt = now
                }
                if let url = media?.artworkURL(forPixels: NowPlayingArtwork.pixels) {
                    NowPlayingArtwork.shared.load(url, through: runtime.browser)
                }
            }
        }
        scheduleMediaPoll()
    }

    /// Read again every 2 s for playlist changes and seeks. Only cards still requesting
    /// media will schedule another poll through refreshMediaInfo.
    private func scheduleMediaPoll() {
        guard mediaPoll == nil, !mediaPollPaused, nowPlaying?.shown.isEmpty == false else { return }
        mediaPoll = clock.after(2) { [weak self] in
            guard let self else { return }
            self.mediaPoll = nil
            guard !self.mediaPollPaused else { return }
            self.refreshShownMedia()
        }
    }

    /// The island's skips and progress bar: the time of the media element the island reads (no user gesture),
    /// `NowPlayingMedia.choose`'s pick in the page or, in Safari's engine, outside it (Spotify's track); else, on
    /// Chromium, the page's own seek handlers (a page playing audio it never added to the document).
    private func seekMedia(_ id: UUID, by delta: Double, to target: Double?) {
        guard let rt = runtimes[id], delta.isFinite, target?.isFinite ?? true else { return }
        let js = """
        ((by, to) => {
          const inPage = [...document.querySelectorAll('video,audio')];
          const outside = window.__cra && window.__cra.outside ? window.__cra.outside() : [];
          const i = \(NowPlayingMedia.choose)(inPage.concat(outside));
          if (i >= inPage.length) { window.__cra.seekOutside(i - inPage.length, by, to); return 'seeked'; }
          const m = inPage[i];
          if (!m) return 'none';
          const end = isFinite(m.duration) ? m.duration : Infinity;
          m.currentTime = Math.max(0, Math.min(end, to ?? m.currentTime + by));
          return 'seeked';
        })(\(delta), \(target.map { "\($0)" } ?? "null"))
        """
        rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluateParams(js, userGesture: false)) { [weak self, weak rt] result, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if Self.stringResult(result) == "none", delta != 0, let rt, !(rt.browser is WebKitBrowser) {
                    let action = delta < 0 ? "seekbackward" : "seekforward"
                    rt.browser.sendDevToolsMethod("Cra.mediaSession", params: Self.jsonObjectString(["action": action])) { [weak self] _, _ in
                        DispatchQueue.main.async { self?.refreshMediaInfo(id) }
                    }
                    return
                }
                self.refreshMediaInfo(id)
            }
        }
    }

    static func jsonObjectString(_ object: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
    }

    private static func evaluateParams(_ js: String, userGesture: Bool) -> String {
        let params: [String: Any] = ["expression": js, "returnByValue": true, "userGesture": userGesture]
        return String(data: try! JSONSerialization.data(withJSONObject: params), encoding: .utf8)!
    }

    static func jsonString(_ s: String) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)!.dropFirst().dropLast().description
    }

    static func stringResult(_ result: String?) -> String? {
        guard let data = result?.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["exceptionDetails"] == nil else { return nil }
        return (json["result"] as? [String: Any])?["value"] as? String
    }

    func browser(_ browser: CraBrowser, didChangeURL url: String) {
        guard let id = tabID(of: browser) else { return }
        SelectionTranslator.shared.dismiss(ifOwnedBy: browser.containerView)
        if statusOwner == id { clearLinkStatus() }
        if findOwner?.tabID == id { stopFinding(false); findAfterLoad.loadStopped(id) }
        runtimes[id]?.navigationRevision &+= 1
        invalidateAskOnPageDocument(for: id)
        // A quiet page that navigates leaves the player; a playlist moving on keeps its card.
        if runtimes[id]?.isAudible != true { nowPlaying?.remove(id) }
        // Our own error page is a data: URL; keep the real address in the model.
        if url.hasPrefix("data:text/html;base64,") { return }
        // A new address in the tab closes its find bar, an anchor on the page included; a reload doesn't (#2149).
        if FindAfterLoad.closesBar(leaving: store.item(id)?.tab?.url, for: url) { delegate?.browserManager(findPageLeft: id) }
        runtimes[id]?.style.addressChanged(to: url, in: browser, settings: styleSettings(id))
        // A restored page has no address yet when it is shown.
        if id == visibleTabID { Perf.visibleSite(browser.isIncognito ? nil : SiteNames.siteHost(of: url)) }
        if !url.isEmpty, url != "about:blank" { store.updateTab(id, url: url) }
        // A page's own address change (pushState) adds an entry without a load.
        scheduleHistorySave(id)
        if !browser.isIncognito { LiveFolderManager.shared.pageChanged(tab: id, to: url) }
        PageEngines.overrides.navigated(tab: id, to: url)
        protectedVideoPageChanged(id, browser, url: url)
        routeNewTab(id, browser: browser, url: url)
        delegate?.browserManagerDidUpdate(id)
    }

    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        guard let id = tabID(of: browser) else { return }
        let wasShowingLoad = browser.showsPageLoading
        // Another page in the bar's tab ends its search; a frame's load, which turns loading too, doesn't (FindAfterLoad).
        if findOwner?.tabID == id, FindAfterLoad.loadEndsSearch(navigationNow: browser.navigationStarts, searchedOn: findNavigation) {
            stopFinding(false)
            findAfterLoad.loadStopped(id)
        }
        // Any frame's load, as WebContents::IsLoading() reads it; the history title's window ends with it too.
        if loading { runtimes[id]?.historyTitle.started() } else { runtimes[id]?.historyTitle.stopped() }
        if loading, let rt = runtimes[id] {
            let before = rt.navigationRevision
            rt.navigationRevision &+= 1
            if askOnPageDocument?.context.tabID == id || askOnPageDocumentRead?.context.tabID == id { rt.askOnPageAwaitsLoad = true }
            invalidateAskOnPageDocument(for: id)
            // A load that left the bar's search above (a frame's, or a link's until its new address shows) leaves it the
            // bar's: the page's answers still count, and the new address ends it and has the new page searched once it
            // has loaded. Before, the new revision alone made the next answer end it unmarked, so the page wasn't searched.
            if let owner = findOwner, owner.tabID == id, owner.navigationRevision == before {
                findOwner = owner.at(navigationRevision: rt.navigationRevision)
            }
        }
        HitchMonitor.mark(loading ? "load-start" : "load-end")
        if loading { Perf.begin(.pageLoad, id.uuidString) } else {
            Perf.end(.pageLoad, id.uuidString)
            Perf.end(.tabWake, id.uuidString)
        }
        if !loading {
            // Restoring a document from the back-forward cache can end loading
            // without another main-frame DidFinishLoad.
            browser.mainDocumentFinished()
            runtimes[id]?.progress = 0
            // A new tab's grace for client-side redirects starts when its first web page has loaded.
            if browser.currentURL.hasPrefix("http") { redirectStates[id]?.noteLoadFinished(at: clock.now) }
            if findAfterLoad.loadEnded(id) { delegate?.browserManager(findPageLoaded: id) }
        }
        // A frame's load (an ad, a widget) ends loading too, every second or two on some sites, and each capture copies
        // the whole page off the GPU: only a new main-frame page is captured again.
        let newPage = runtimes[id].map { $0.readNavigation != browser.navigationStarts } ?? false
        let mainLoad = runtimes[id].map { $0.finishedNavigation != browser.navigationStarts } ?? false
        let navChanged = runtimes[id].map { $0.lastCanGoBack != canGoBack || $0.lastCanGoForward != canGoForward } ?? true
        if !loading, wasShowingLoad || mainLoad || navChanged { scheduleHistorySave(id) }
        let readyToCapture = !loading && browser.hasCommittedLoad
        if readyToCapture { runtimes[id]?.finishedNavigation = browser.navigationStarts }
        // Two seconds on, the page (a video player especially) has settled before it is captured. A tab without a preview
        // may leave the screen before then, so it is captured as soon as its content has painted too.
        if readyToCapture, newPage, visibleTabIDs.contains(id), let rt = runtimes[id] {
            if rt.snapshot == nil { scheduleSnapshot(id, after: 0, again: 2) } else { scheduleSnapshot(id, after: 2) }
        }
        if let rt = runtimes[id] { rt.toolbarSamplePending = readyToCapture && newPage }
        if readyToCapture { sampleToolbarColor(id) }
        if !loading, let rt = runtimes[id], rt.probeWork != nil { scheduleProbe(id, rt, after: 3) }
        if !loading, id == visibleTabID { Perf.phase("firstPageLoaded") }
        let showingLoadChanged = wasShowingLoad != browser.showsPageLoading
        var askOnPageReads = false
        if let rt = runtimes[id] {
            rt.lastCanGoBack = canGoBack
            rt.lastCanGoForward = canGoForward
            if !loading { (askOnPageReads, rt.askOnPageAwaitsLoad) = (rt.askOnPageAwaitsLoad, false) }
        }
        if showingLoadChanged || navChanged || mainLoad || askOnPageReads {
            delegate?.browserManagerDidUpdate(id)
        }
    }

    /// One pending answer per document, settled when a video starts or the last one stops. A
    /// new document or window takes over its own watch; ordinary browsing has no timer to run.
    private func watchVideoPlayback(_ rt: TabRuntime) {
        let browser = rt.browser
        rt.videoWatchRevision += 1
        guard visibleTabIDs.contains(rt.tabID), !(browser is NativePage),
              let scheme = URL(string: browser.currentURL)?.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme) else { return }
        let revision = rt.videoWatchRevision
        let previous = rt.videoPlaying ? "playing" : "idle"
        let params = Self.jsonObjectString(["expression": "window.__craVideo?.after?.('\(previous)')",
                                            "returnByValue": true, "awaitPromise": true])
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { [weak self, weak rt] result, _ in
            DispatchQueue.main.async {
                let state = Self.stringResult(result)
                guard let self, let rt, self.runtimes[rt.tabID] === rt, rt.videoWatchRevision == revision,
                      state == "playing" || state == "idle" else { return }
                let wasPlayingVideo = self.isShowingPlayingVideo
                rt.videoPlaying = state == "playing"
                self.reportVideoChange(since: wasPlayingVideo)
                self.watchVideoPlayback(rt)
            }
        }
    }

    /// The window's loading bar pulses until the page commits, then sweeps (LoadingIndicator).
    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) {
        if committed {
            browser.mainDocumentCommitted()
            MCPPage.didNavigateMainFrame(for: browser)
            AppLinkPrompt.pageLoaded(browser)
        }
        guard let id = tabID(of: browser) else { return }
        // Another page starts (not the page's own address moving): its titles wait for its own visit.
        if !committed {
            if statusOwner == id { clearLinkStatus() }
            browser.endCaptureFreeze()
            browser.mainDocumentStarted()
            // loadURL counts the navigation before Chromium ends the load it replaces: that end wasn't this page's.
            runtimes[id]?.finishedNavigation = nil
            runtimes[id]?.titleSinceDocumentStarted = false
            runtimes[id]?.historyTitle.leaves()
            runtimes[id]?.errorPageTitle.leaves()
            // A new document has the page's own words (#1201).
            runtimes[id]?.onDeviceTranslation = nil
            // Another page: Reader showed the one before (#1202).
            leaveReader(id)
        }
        // Start-up phases: firstPageShown, then the page's navigation committed, then loaded.
        if committed, id == visibleTabID { Perf.phase("firstPageCommitted") }
        if committed {
            if let runtime = runtimes[id] {
                // Another page committed: the error page is gone (ErrorPageTitle.committed).
                runtime.errorPageTitle.committed()
                runtime.addressLoad = false
                if runtime.errorPageTitle.namesTab { store.endErrorPage(id) }
                let wasPlayingVideo = isShowingPlayingVideo
                runtime.videoPlaying = false
                runtime.videoDocumentReady = true
                watchVideoPlayback(runtime)
                reportVideoChange(since: wasPlayingVideo)
            }
            (runtimes[id]?.style ?? PageStyle()).committed(browser, settings: styleSettings(id))
            if let runtime = runtimes[id], runtime.heldFocus.waits,
               runtime.heldFocus.committed(stillFocused: id == visibleTabID, keysElsewhere: delegate?.browserManagerKeysAreElsewhere(than: id) ?? true) {
                log(id, "focused again: its first page had waited for the ad filter")
                browser.setFocused(true)
            }
        } else {
            runtimes[id]?.style.loadStarted()
        }
        delegate?.browserManagerDidUpdate(id)
    }

    /// What the page's settings say, for its PageStyle.
    private func styleSettings(_ id: UUID) -> PageStyle.Settings {
        PageStyle.Settings(blockCookieBanners: store.settings.blockCookieBanners, removesAdblockWarnings: store.settings.removesAdblockWarnings,
                           keptLightCSS: { [store, engineHandlesAdaptiveDark] in engineHandlesAdaptiveDark ? "" : store.settings.keptLightCSS(url: $0) },
                           cookieBannerCSS: { [store] in store.cookieBannerCSS(item: id) },
                           themeCSS: { [store] in
                               // Arc's "Allow websites to get your theme data": the space's palette, in the scheme its pages see.
                               store.themeDataCSS(item: id, systemDark: NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
                           })
    }

    func refreshElementHiding() {
        for runtime in runtimes.values { runtime.style.applyElementHiding(to: runtime.browser, settings: styleSettings(runtime.tabID)) }
    }

    /// PageStyle.engineHandlesAdaptiveDark, settable for tests.
    var engineHandlesAdaptiveDark = PageStyle.engineHandlesAdaptiveDark

    /// The list or the switch changed: every open page as its site now stands.
    func refreshKeptLight() {
        for runtime in runtimes.values { runtime.style.applyKeptLight(to: runtime.browser, settings: styleSettings(runtime.tabID)) }
    }

    /// cra://debug?keptLight=state: the open pages that have the stylesheet, by host.
    var keptLightHosts: [String] {
        runtimes.values.filter(\.style.keptLight).compactMap { URL(string: $0.browser.currentURL)?.host }.sorted()
    }

    /// The address of every open page (cra://debug?keptLight=state on engine -30, #1529).
    var openPageURLs: [String] { runtimes.values.map(\.browser.currentURL) }

    /// Arc's Boosts: the site's boost for this page (set by the app; BoostStore), nil for none. `engineTints`:
    /// the page's engine draws the tint (`tint`, Boost.Colorize.engineString), so `css` leaves it out (#602).
    static var boostFor: ((_ url: String, _ engineTints: Bool) -> (css: String, js: String, tint: String?)?)?

    /// The Size of the site's boosts, which its zoom is set to (BoostZooms, #2320); nil for none.
    static var boostSizeFor: ((_ url: String) -> Double?)?

    /// Every page on `host` gets its boost again (the editor's changes, live).
    func reapplyBoosts(host: String, scripts: Bool = true) {
        for rt in runtimes.values { rt.style.reapplyBoost(to: rt.browser, host: host, scripts: scripts) }
    }

    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) {
        guard let id = tabID(of: browser) else { return }
        runtimes[id]?.progress = progress
        if browser.showsPageLoading { delegate?.browserManagerDidUpdate(id) }
    }

    func browser(_ browser: CraBrowser, didNavigateWithinPageToURL url: String, replaced: Bool) {
        guard let id = tabID(of: browser), !browser.isIncognito, let rt = runtimes[id], rt.discarded != true,
              rt.historyTitle.movedWithinPage(to: url, replaced: replaced, at: clock.now) else { return }
        // The document's title until the page sets the new page's, as Chromium's entry keeps it.
        store.recordVisit(url: url, title: browser.currentTitle, profile: store.profileID(item: id))
    }

    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {
        // Chromium ends the load of the page a discard just closed: nothing loaded, and nothing was visited (#214).
        guard let id = tabID(of: browser), runtimes[id]?.discarded != true else { return }
        let wasShowingLoad = browser.showsPageLoading
        browser.mainDocumentFinished()
        if wasShowingLoad != browser.showsPageLoading { delegate?.browserManagerDidUpdate(id) }
        log(id, "loaded \(site(url, id, browser)) (HTTP \(statusCode))")
        probeReader(id, browser)
        runtimes[id]?.historyTitle.finished(at: clock.now, visit: url)
        if statusCode != 0 {
            runtimes[id]?.extensionPageRetries = 0
            runtimes[id]?.heldPageRetries = 0
        }
        if let rt = runtimes[id] {
            rt.videoDocumentReady = true
            watchVideoPlayback(rt)
        }
        watchProtectedVideo(id, browser)
        watchWidevineFailure(id, browser)
        delegate?.browserManagerDidLoadFormPage(browser)
        askTitleAfterLoad(id, browser)
        guard !browser.isIncognito else { return }
        if let c = store.container(ofItem: id) {
            // A container's folder gets the profiles' extensions, with a profile's data (Macstein23, Discord 15 Dec 2026:
            // 1Password in a container). Imported copies go to the profile's own folder, not here.
            ExtensionStore.shared.reconcileContainer(c.directoryName, using: browser)
        } else {
            // The profile's extensions are up: imported Web Store copies become store installs (#203).
            ExtensionStore.shared.installFromWebStore(using: browser, profile: store.profileDirectoryName(item: id))
            // …and it gets the shared extensions it lacks, or loses one taken out of it (discussion #595).
            ExtensionStore.shared.reconcileShared(profile: store.profileDirectoryName(item: id), using: browser)
        }
        if url.hasPrefix("chrome://settings") { watchClearBrowsingData(browser, item: id) }
        Self.watchDeletedPages(browser, store: store)
        store.recordVisit(url: url, title: title.isEmpty ? (store.item(id)?.tab?.savedTitle ?? "") : title, profile: store.profileID(item: id))
    }

    /// A page that loaded without reporting a title names the tab by its own `document.title` (#1560): one without a
    /// title doesn't keep the page before's name. Chromium's pages only; WebKit reports every page's title.
    private func askTitleAfterLoad(_ id: UUID, _ browser: CraBrowser) {
        guard !(browser is WebKitBrowser), let rt = runtimes[id],
              PageTitleAfterLoad.asks(titleSinceDocumentStarted: rt.titleSinceDocumentStarted, errorPage: !rt.errorPageTitle.namesTab) else { return }
        rt.titleSinceDocumentStarted = true
        let url = browser.currentURL
        let params = #"{"expression":"document.title","returnByValue":true}"#
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { [weak self, weak browser] result, _ in
            let document = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                .flatMap { ($0["result"] as? [String: Any])?["value"] as? String }
            DispatchQueue.main.async {
                guard let self, let browser, browser.currentURL == url, self.tabID(of: browser) == id,
                      let title = PageTitleAfterLoad.title(document: document, saved: self.store.item(id)?.tab?.savedTitle ?? "") else { return }
                self.store.updateTab(id, title: title)
                self.delegate?.browserManagerDidUpdate(id)
            }
        }
    }

    /// A restored tab's extension page, asked for before --load-extension loaded the extension,
    /// loads again once it is up (ExtensionPageRetry).
    func browser(_ browser: CraBrowser, didFailLoadingURL url: String, errorCode: Int) {
        guard let id = tabID(of: browser), let rt = runtimes[id] else { return }
        if let wait = HeldPageRetry.delay(url: url, errorCode: errorCode, navigatingURL: browser.navigatingURL, attempt: rt.heldPageRetries) {
            rt.heldPageRetries += 1
            log(id, "\(site(url, id, browser)) still waits for the ad filter: asked for again")
            loadAgain(url, in: id, browser, after: wait)
            return
        }
        rt.errorPageTitle.failed()
        // The row shows the error page's title from now on, also when the error page sets none.
        store.updateTab(id, title: ErrorPageTitle.title(failedURL: url), errorPage: true)
        let profile = store.profileDirectoryName(item: id)
        // Which extension the request went through, if any: a slow or failed first page is then a
        // network wait or a proxy that is down, told apart from a render (#136).
        log(id, "\(site(url, id, browser)) failed to load: net error \(errorCode), proxy \(ExtensionStore.shared.proxyLine(inProfile: profile))")
        guard !browser.isIncognito else { return }
        guard let wait = ExtensionPageRetry.delay(url: url, errorCode: errorCode, attempt: rt.extensionPageRetries, isOn: { ext in
            ExtensionStore.shared.entries(inProfile: profile).contains { $0.extensionID == ext }
        }) else { return }
        rt.extensionPageRetries += 1
        log(id, "loads \(site(url, id, browser)) again in \(wait) s: the extension wasn't loaded yet")
        loadAgain(url, in: id, browser, after: wait)
    }

    private func loadAgain(_ url: String, in id: UUID, _ browser: CraBrowser, after wait: TimeInterval) {
        runtimes[id]?.pageRetry = clock.after(wait) { [weak self, weak browser] in
            // Still this tab's page, and nobody has gone elsewhere meanwhile.
            guard let self, let browser, self.runtimes[id]?.browser === browser, browser.currentURL == url else { return }
            browser.loadURL(url)
        }
    }

    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) {
        guard let id = tabID(of: browser), let tab = store.item(id)?.tab else { return }
        guard let site = FaviconKey.sectionKey(for: tab.url) ?? tab.faviconKey.map(FaviconKey.siteKey(of:)) else { return }
        let key = FaviconKey.key(site: site, tabID: id)
        let persist = !browser.isIncognito
        // The tab's own, its section's and its host's: a row elsewhere in the section borrows the
        // section's, and only a section never seen falls back to the host's (#909).
        favicons.store(image, forKeys: Array(FaviconKey.chain(of: key).reversed()), persist: persist)
        store.setFaviconKey(id, key)
    }

    /// The page can repaint for Light/Dark without loading. Keep the existing tint
    /// until the newly painted page can be sampled; don't substitute a guessed colour.
    func websiteAppearanceDidChangeForToolbar() {
        toolbarAppearanceRevision &+= 1
        let appearance = toolbarAppearanceRevision
        clock.after(Self.toolbarAppearancePaintDelay) { [weak self] in
            guard let self, self.toolbarAppearanceRevision == appearance else { return }
            for rt in self.runtimes.values where !rt.discarded {
                rt.readNavigation = nil
                rt.toolbarSamplePending = true
            }
            for id in self.visibleTabIDs {
                self.sampleToolbarColor(id, retryUnchanged: true)
            }
        }
    }

    /// The page's top-right corner after navigation or a live Light/Dark repaint, not its
    /// theme-color. A page behind paints nothing, so it waits until it is on screen (show).
    private func sampleToolbarColor(_ id: UUID, retryUnchanged: Bool = false) {
        guard let rt = runtimes[id], rt.toolbarSamplePending, !rt.discarded,
              visibleTabIDs.contains(id),
              PageCaptureReadiness.automaticProblem(isCreated: rt.browser.isCreated, isClosed: rt.browser.isClosed,
                                                    isLoading: rt.browser.showsPageLoading, hasCommittedLoad: rt.browser.hasCommittedLoad) == nil else { return }
        rt.toolbarSamplePending = false
        let revision = rt.navigationRevision, navigation = rt.browser.navigationStarts
        let appearance = toolbarAppearanceRevision
        let previous = rt.themeColor
        rt.readNavigation = navigation
        // Not before the page has drawn its content: the capture would put its empty document on screen (#2070).
        rt.browser.whenContentPainted { [weak self, weak rt] in
            guard let self, let rt, self.runtimes[id] === rt else { return }
            self.readToolbarColor(id, rt, navigation: navigation, revision: revision, appearance: appearance,
                                  previous: previous, retryUnchanged: retryUnchanged)
        }
    }

    private func readToolbarColor(_ id: UUID, _ rt: TabRuntime, navigation: Int, revision: UInt, appearance: Int,
                                  previous: String, retryUnchanged: Bool) {
        ToolbarSampler.sample(rt.browser, background: { [weak rt] in rt?.backgroundColor }) { [weak self, weak rt] hex in
            guard let self, let rt, self.runtimes[id] === rt,
                  self.toolbarAppearanceRevision == appearance else { return }
            // A reading that failed reads nothing, and one that lands after the page moved on isn't its colour. Frame
            // loads don't read a page whose reading started, so it is read again: now if it has settled, else at its
            // load's end, or when it next comes on screen.
            // A page's own address change (history.replaceState) leaves its reading standing: only another document
            // or a load does (ToolbarSample.readingHolds, #1704).
            guard let hex, ToolbarSample.readingHolds(navigationStartsWhenRead: navigation, navigationStartsNow: rt.browser.navigationStarts,
                                                      loading: rt.browser.showsPageLoading) else {
                guard rt.readNavigation == navigation else { return }
                rt.readNavigation = nil
                rt.toolbarSamplePending = true
                if hex != nil, !rt.browser.showsPageLoading { self.sampleToolbarColor(id) }
                return
            }
            self.browser(rt.browser, didReportThemeColor: hex)
            // Some pages repaint after a JS theme listener or a colour transition.
            // If we still see the previous colour, give that frame one more chance.
            if retryUnchanged, hex == previous {
                self.clock.after(Self.toolbarAppearanceRetryDelay) { [weak self, weak rt] in
                    guard let self, let rt, self.runtimes[id] === rt,
                          self.toolbarAppearanceRevision == appearance,
                          rt.navigationRevision == revision, rt.browser.navigationStarts == navigation else { return }
                    rt.toolbarSamplePending = true
                    self.sampleToolbarColor(id)
                }
            }
        }
    }

    /// The page's toolbar colour: ToolbarSampler's reading (engines no longer pass theme-color
    /// here), or an Easel's fixed bar.
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {
        // The blank document a discard leaves answers the load end's probe with white (#237).
        guard let id = tabID(of: browser), runtimes[id]?.discarded != true else { return }
        runtimes[id]?.themeColor = hex
        // A reading lands only on the page it started on (sampleToolbarColor), so the color is now that page's.
        if let rt = runtimes[id] { rt.toolbarReadLoad = rt.browser.navigationStarts }
        store.setThemeColor(id, hex)
        delegate?.browserManagerDidUpdate(id)
    }

    func browser(_ browser: CraBrowser, didReportBackgroundColor hex: String) {
        browser.pageReportedBackground(hex)
        guard let id = tabID(of: browser), let rt = runtimes[id], !rt.discarded, rt.backgroundColor != hex else { return }
        rt.backgroundColor = hex
        delegate?.browserManagerDidUpdate(id)
    }

    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {
        // A hidden or detached page may deliver a late hover callback. It must not
        // restore a link from the previous page or clear a different split pane's link.
        guard let id = tabID(of: browser), visibleTabIDs.contains(id) else { return }
        if message.isEmpty {
            if statusOwner == id { clearLinkStatus() }
        } else {
            statusOwner = id
            delegate?.browserManager(statusMessage: message, tabID: id)
        }
    }

    func clearLinkStatus() {
        guard let owner = statusOwner else { return }
        statusOwner = nil
        delegate?.browserManager(statusMessage: "", tabID: owner)
    }

    /// Runs synchronously at field/programmatic edits, before any deferred UI observation.
    @discardableResult
    func prepareFind(_ query: String, matchCase: Bool = false, purpose: AskOnPage.FindPurpose = .ordinary) -> AskOnPage.FindRequest? {
        guard let owner = findPageContext() else { stopFinding(false); return nil }
        if findOwner != owner { stopFinding(false); findOwner = owner }
        findAfterLoad.searched()
        findNavigation = runtimes[owner.tabID]?.browser.navigationStarts
        let previous = findState
        let request = findState.begin(query, matchCase: matchCase, purpose: purpose)
        if previous.request != request { retireAskOnPageQuote() }
        if previous != findState { delegate?.browserManager(findState: findState) }
        return request
    }

    func find(_ query: String, forward: Bool, matchCase: Bool = false, purpose: AskOnPage.FindPurpose = .ordinary) {
        guard !query.replacingOccurrences(of: "\r", with: "").isEmpty else { stopFinding(true); return }
        guard let request = prepareFind(query, matchCase: matchCase, purpose: purpose), let browser = visibleRuntime?.browser else { return }
        browser.findText(query, forward: forward, matchCase: matchCase, findNext: true,
                         generation: request.id, quote: purpose == .quote)
    }

    func stopFinding(_ clearSelection: Bool) {
        retireAskOnPageQuote()
        let browser = findOwner.flatMap { owner in
            runtimes[owner.tabID].flatMap { ObjectIdentifier($0) == owner.runtime ? $0.browser : nil }
        }
        findOwner = nil
        findState.clear()
        browser?.stopFinding(clearSelection)
        delegate?.browserManager(findState: findState)
    }

    func canAskFind(query: String, enabled: Bool, forward: Bool) -> Bool {
        guard findOwner != nil else { return false }
        guard findOwner == findPageContext() else { stopFinding(false); return false }
        return findState.canAsk(query: query, enabled: enabled, forward: forward)
    }

    func browser(_ browser: CraBrowser, didFindMatches count: Int, activeMatch: Int, generation: UUID, quote: Bool, identifier: Int, finalUpdate: Bool) {
        guard let id = tabID(of: browser), id == visibleTabID, findOwner != nil else { return }
        guard findOwner == findPageContext() else { stopFinding(false); return }
        guard findState.accept(generation, quote: quote, identifier: identifier, count: count, activeMatch: activeMatch, finalUpdate: finalUpdate) else { return }
        delegate?.browserManager(findState: findState)
    }

    func browser(_ browser: CraBrowser, requestsFindAction action: CraFindAction) {
        guard let id = tabID(of: browser), id == visibleTabID else { return }
        // OnChromeCommand is intercepted before Chromium's own FindBarController can search.
        delegate?.browserManager(findAction: action)
    }

    /// The tabs whose pages are in their own full screen (a video's): they leave it when they go (#636), and when
    /// they go out of sight (show).
    private var fullscreenTabs: Set<UUID> = []
    /// The tabs whose page is full screen in a window of its own (FullscreenVideoSpaces): out of sight here, on screen
    /// there.
    private(set) var videoSpaces = FullscreenVideoSpaces()
    /// The window is closing or going to the menu bar: a page going full screen then opens no Space of its own.
    var windowCloses: () -> Bool = { false }
    /// An agent works in the tab out of the user's sight, and its tabs stay behind (MCPServer.keepsPagesTabBehind).
    var agentKeepsTabsBehind: (_ tab: UUID, _ onScreen: Bool) -> Bool = { _, _ in false }

    /// The page of tab `source` (nil: none of this window's) opens another in front of the user's: Cra comes forward for it
    /// from behind another app (TabActivationRaise.newTabBringsCraForward).
    var pageOpensInFront: (_ source: UUID?) -> Void = { _ in }

    /// An agent's click in a hidden tab doesn't take the user to the tab it opens, nor to one already open there.
    private func agentKeepsBehind(tabsOf source: UUID?) -> Bool {
        source.map { agentKeepsTabsBehind($0, visibleTabIDs.contains($0)) } ?? false
    }

    /// The tabs whose pages are on screen: this window's shown tabs, and pages full screen in a Space of their own.
    private var onScreenTabIDs: [UUID] { visibleTabIDs + videoSpaces.tabs.filter { !visibleTabIDs.contains($0) }.sorted { $0.uuidString < $1.uuidString } }

    /// The page left its full screen: its Space's window closes, or this window comes back from the page's full screen.
    private func pageLeftFullscreen(_ id: UUID, pageStays: Bool) {
        if videoSpaces.page(id, fullscreen: false, setting: store.settings.fullscreenVideosOwnSpace, movable: true, closing: false) == .close {
            delegate?.browserManager(videoSpaceCloses: id, pageStays: pageStays)
        } else {
            delegate?.browserManager(fullscreen: false, tabID: id)
        }
    }

    /// Its Space's window left full screen another way (its green button, ⌃⌘F, Mission Control): the page leaves its
    /// full screen too, and comes home.
    func videoSpaceLeft(_ id: UUID) {
        guard videoSpaces.spaceLeft(id) else { return }
        fullscreenTabs.remove(id)
        runtimes[id]?.browser.exitFullscreen()
        bringPageHome(id)
    }

    /// The page of a tab whose Space closed goes back into its tab: into its pane when the tab is shown, else hidden
    /// with the window's other hidden pages, left as from a tab switch (Picture in Picture for a video playing aloud).
    func bringPageHome(_ id: UUID) {
        guard let rt = runtimes[id] else { return }
        let v = rt.browser.containerView
        v.removeFromSuperview()
        if visibleTabIDs.contains(id), let host = paneHost?(id) {
            host.addSubview(v)
            v.frame = host.bounds
            fitPageView(rt)
            pageViewShown?(v)
            v.isHidden = AppHiddenPages.viewHidden(appHidden: pagesHiddenWithApp, inOwnSpace: false)
            log(id, "page back in its tab from its own Space")
        } else {
            container.addSubview(v)
            v.isHidden = true
            rt.hiddenAt = clock.now
            log(id, "page back in its hidden tab from its own Space")
            leaveTab(id)
        }
        delegate?.browserManagerPageWindowsChanged(focus: false)
    }

    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {
        guard let id = tabID(of: browser) else { return }
        if fullscreen { fullscreenTabs.insert(id) } else { fullscreenTabs.remove(id) }
        guard fullscreen else { return pageLeftFullscreen(id, pageStays: true) }
        // Only a page whose view Cra holds can move: Chrome-style pages live in Chrome's windows, and a WebKit
        // page's full screen is WebKit's own window.
        let movable = browser.hostWindow == nil && !(browser is WebKitBrowser) && !(browser is NativePage)
        switch videoSpaces.page(id, fullscreen: true, setting: store.settings.fullscreenVideosOwnSpace, movable: movable, closing: windowCloses()) {
        case .open:
            log(id, "page full screen in its own Space")
            delegate?.browserManager(videoSpaceOpens: id, page: browser.containerView)
        case .stay: break
        case .window, .close: delegate?.browserManager(fullscreen: true, tabID: id)
        }
    }

    /// Each tab's notices from Chrome (full screen, pointer and keyboard locks): ExclusiveAccessNotices.
    private var exclusiveAccessNotices: [UUID: ExclusiveAccessNotices] = [:]

    func browser(_ browser: CraBrowser, exclusiveAccessNotice notice: CraExclusiveAccessNotice, force: Bool) {
        guard let id = tabID(of: browser), let notice = ExclusiveAccessNotice(rawValue: notice.rawValue) else { return }
        var notices = exclusiveAccessNotices[id] ?? ExclusiveAccessNotices()
        let toast = notices.update(notice, force: force, inLittleWindow: false)
        exclusiveAccessNotices[id] = notice == .none ? nil : notices
        if let toast { delegate?.browserManager(exclusiveAccessToast: toast, tabID: id) }
    }

    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {
        if background, middleClickAddsPane(url, in: browser) { return }
        let source = tabID(of: browser).flatMap { runtimes[$0] }
        openLinkTab(url, from: source?.tabID, inBackground: background)?.opener = source
    }

    /// A link a page on Safari's engine opens in a new tab (a ⌘-click, a middle click, a ⇧⌘- or ⇧-click, a target=_blank
    /// link) goes where a Chromium page's new tab goes (popupHostForURL): with "Open folders on cards" on, a ⌘-click from a
    /// tab in a group goes where new tabs go in that group. It went right below its source, as from the page menu.
    func webKitPage(_ browser: CraBrowser, opensLinkTabWithURL url: String, inBackground background: Bool) {
        if background, middleClickAddsPane(url, in: browser) { return }
        let source = tabID(of: browser).flatMap { runtimes[$0] }
        openLinkTab(url, from: source?.tabID, inBackground: background, pagesNewTab: true)?.opener = source
    }

    /// A link middle-clicked in a split's pane opens as a pane beside it, with Settings ▸ Links ▸
    /// "Middle-click a link in a split adds a pane" on (GitHub #498, not in Arc). Chromium asks for
    /// a tab behind the page, as for a ⌘-click; the page's last middle click tells them apart.
    private func middleClickAddsPane(_ url: String, in browser: CraBrowser) -> Bool {
        guard let id = tabID(of: browser), middleClickMakesPane(url, in: browser, tab: id) else { return false }
        // After Chromium's call returns: the pane makes a page of its own.
        DispatchQueue.main.async { [weak self] in self?.delegate?.browserManagerOpenLinkInSplit(url, fromTab: id) }
        return true
    }

    /// Whether the link `browser`'s page (tab `id`) asks to open behind it is a middle click that adds a
    /// pane (`LinkSplitClick.middleClickAddsPane`); the click is used up when it is.
    private func middleClickMakesPane(_ url: String, in browser: CraBrowser, tab id: UUID) -> Bool {
        let click = PageMiddleClick.last(in: browser.containerView)
        guard LinkSplitClick.middleClickAddsPane(url, enabled: store.settings.splitMiddleClickAddsPane,
                                                 panes: store.paneTabIDs(for: id).count, limit: store.splitPaneLimit,
                                                 clickAge: click.age, modifiers: click.modifiers) else { return false }
        PageMiddleClick.taken()
        CraLog.note("middle click: pane for a link in a split")
        return true
    }

    func browser(_ browser: CraBrowser, requestsCaptureOfImageAt point: NSPoint) {
        guard let id = tabID(of: browser) else { return }
        delegate?.browserManagerCaptureImage(at: point, tabID: id)
    }

    func browser(_ browser: CraBrowser, requestsWindowWithURL url: String, kind: CraLinkWindow) {
        guard let id = tabID(of: browser) else { return }
        delegate?.browserManagerOpenLink(url, in: kind, space: store.spaceID(ofItem: id), fromIncognito: browser.isIncognito)
    }

    func browser(_ browser: CraBrowser, requestsSplitPaneWithURL url: String) {
        guard let id = tabID(of: browser) else { return }
        delegate?.browserManagerOpenLinkInSplit(url, fromTab: id)
    }

    /// An Option-clicked link, which Chromium downloads, opens in Split View as in Arc (#298).
    func browser(_ browser: CraBrowser, opensSplitForDownloadURL url: String, clickModifiers: UInt, clickAge: TimeInterval) -> Bool {
        guard let id = tabID(of: browser),
              LinkSplitClick.opensSplit(downloadOf: url, clickModifiers: clickModifiers, clickAge: clickAge) else { return false }
        // After Chromium's call returns: the pane makes a page of its own.
        DispatchQueue.main.async { [weak self] in self?.delegate?.browserManagerOpenLinkInSplit(url, fromTab: id) }
        return true
    }

    /// A new tab that Air Traffic Control may still move while it redirects to its first page (#868): a
    /// page's link, a ⌘T address or another app's link that opened where no route sent it.
    func beginRedirectRouting(for tabID: UUID, space: UUID?) {
        guard let space, !store.isStandalone(window: windowID), !store.isStandalone(space: space),
              !store.isPinned(tabID) else { return }
        redirectStates[tabID] = LinkRedirectState()
    }

    /// An address the user typed for the tab (⌘L): it stays in the tab and its space (#868).
    func noteExplicitNavigation(_ tabID: UUID) {
        redirectStates[tabID] = nil
        runtimes[tabID]?.addressLoad = true
    }

    private func isRouteSpaceAvailable(_ sid: UUID) -> Bool {
        store.space(sid) != nil && !store.isStandalone(space: sid)
    }

    /// Air Traffic Control for a new tab whose address changed (#868): a redirect to a routed address moves
    /// it to the route's space. The window goes along only when the tab is still the one it shows; one the
    /// user has left (or opened behind) moves on its own and is marked unread, as a link opened behind is.
    private func routeNewTab(_ id: UUID, browser: CraBrowser, url: String) {
        guard var state = redirectStates[id] else { return }
        let currentSpace = store.spaceID(ofItem: id) ?? store.focusedSpaceID(window: windowID)
        let decision = LinkRedirectRouting.decision(
            for: url,
            currentSpaceID: currentSpace,
            isStandalone: browser.isIncognito || store.isStandalone(window: windowID) || store.isStandalone(space: currentSpace),
            isPinnedOrFavorite: store.isPinned(id) || store.isFavorite(id),
            inSplit: store.splitContaining(id) != nil,
            isInFront: store.selectedTabID(window: windowID) == id,
            state: &state,
            routes: store.settings.linkRoutes,
            spaceAvailable: { self.isRouteSpaceAvailable($0) },
            now: clock.now
        )
        redirectStates[id] = state.isTransient ? state : nil
        guard case .moveTab(let targetSpace, let follow) = decision else { return }
        let oldProfile = browser.profilePath
        if follow {
            store.rerouteTab(id, toSpace: targetSpace, window: windowID)
        } else {
            store.moveTab(id, toSpace: targetSpace)
            store.markUnread(id, true)
            // It left the space on screen without the window: the toast says where it went (#1184), as for a link
            // routed when its tab was made.
            delegate?.browserManagerOpenedInBackground(id)
        }
        let profileChanged = store.profilePath(item: id) != oldProfile
        guard profileChanged || follow else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.store.item(id)?.isTab == true else { return }
            // A route to a space on another profile reopens the page there.
            self.pruneMissingTabs()
            if follow {
                self.show(id, focus: true)
            } else if profileChanged {
                self.loadBehind(id)
            }
        }
    }

    /// The space Air Traffic Control sends a link from `source`'s page to (#868), nil where it opens in
    /// `source`'s own: no route, or a page in an incognito or Blank Window. `sourceSpace` is the space
    /// `source` is in; nil reads it now (`openLinkTab`'s `sourceSpace` says when that is too late).
    func linkRouteSpace(_ url: String, from source: UUID?, sourceSpace: UUID? = nil) -> UUID? {
        let space = sourceSpace ?? source.flatMap { store.spaceID(ofItem: $0) } ?? store.focusedSpaceID(window: windowID)
        let incognito = source.flatMap { runtimes[$0]?.browser.isIncognito ?? store.isIncognito(item: $0) } ?? false
        let standalone = incognito || store.isStandalone(window: windowID) || store.isStandalone(space: space)
        return store.settings.space(forLinkURL: url, currentSpaceID: space, isStandalone: standalone,
                                    spaceAvailable: { self.isRouteSpaceAvailable($0) })
    }

    /// A link that asks for a new tab, from `source`'s page or from a Peek over it (#202): a
    /// Today tab in `source`'s space, else the window's (or an ATC space route, #868).
    /// `afterEarlierLinks` places it below `source` after the tabs `source` opened before, as for
    /// the blocked pop-ups opened together (BlockedPopups.openings); nil does that for a tab behind
    /// the page with "Open background tabs below the current tab" on (#532). `sourceSpace` is the space
    /// `source` is in, read before tabs opened together with this one moved the window: a favorite shared
    /// by every space (#154) is in the window's space. Nil reads it now. `inGroup`: where new tabs go in `source`'s group, for a link
    /// ⌥⇧-clicked there (GroupLinkClick); it takes the place of the ⌘-click group and the slot below `source`. `pagesNewTab`: a
    /// link a page on Safari's engine opens in a new tab, placed as a Chromium page's new tab (LinkTabPlacement.linkTabSlots).
    @discardableResult
    func openLinkTab(_ url: String, from source: UUID?, inBackground background: Bool, afterEarlierLinks: Bool? = nil,
                     sourceSpace: UUID? = nil, inGroup: LinkTabPlacement.Slot? = nil, pagesNewTab: Bool = false) -> TabRuntime? {
        // cra:// is Cra's scripting scheme (DevTools Protocol, key presses); a page must not drive it.
        if url.lowercased().hasPrefix("cra:") { return nil }
        let agentsBehind = agentKeepsBehind(tabsOf: source)
        let background = background || agentsBehind
        let sourceSpace = sourceSpace ?? source.flatMap { store.spaceID(ofItem: $0) }
        let effectiveSourceSpace = sourceSpace ?? store.focusedSpaceID(window: windowID)
        let sourceIncognito = source.flatMap { runtimes[$0]?.browser.isIncognito ?? store.isIncognito(item: $0) } ?? false
        let standalone = sourceIncognito || store.isStandalone(window: windowID) || store.isStandalone(space: effectiveSourceSpace)
        let targetSpace = linkRouteSpace(url, from: source, sourceSpace: effectiveSourceSpace)
        if !standalone, let existing = store.reusableTab(for: url, in: targetSpace ?? effectiveSourceSpace,
                                                        referrer: source, window: windowID) {
            if agentsBehind { return nil }
            store.selectTab(existing, in: targetSpace ?? effectiveSourceSpace, window: windowID)
            show(existing, focus: true)
            // No new runtime: callers must not replace the reused page's opener.
            return nil
        }
        if let targetSpace {
            let tab = store.createTab(url: url, in: targetSpace, select: !background,
                                      parent: nil, index: nil, window: windowID, referrer: source)
            if background {
                store.markUnread(tab.id, true)
                loadBehind(tab.id)  // load it so the title and favicon fill in
                delegate?.browserManagerOpenedInBackground(tab.id)
            }
            return runtimes[tab.id]
        }
        // Links from a today tab open right below it (Arc), a split's below the split; otherwise at
        // the top. With "Open background tabs below the current tab" on, one behind the page goes
        // after the tabs `source` opened before (#532). Back on the new tab, with no page behind,
        // closes it and shows `source` again (#273).
        // With Settings ▸ Links ▸ "Group links you ⌘-click" on, a link opened behind the page goes into a group with
        // the tab it came from (LinkGroupFolder, after Dia). A page's new tab on Safari's engine goes where a Chromium page's
        // goes. The order is CraCore's (LinkTabPlacement.linkTabSlots).
        var slot = inGroup, grouped = inGroup
        if slot == nil, let source {
            (slot, grouped) = firstLinkTabSlot(from: source, space: effectiveSourceSpace, trying: LinkTabPlacement.linkTabSlots(
                pagesNewTab: pagesNewTab, background: background, backgroundTabsBelowCurrent: store.settings.backgroundTabsBelowCurrent,
                standalone: standalone, afterEarlierLinks: afterEarlierLinks, pinnedFolderLinks: store.settings.linksStayInPinnedFolders))
        }
        let tab = store.createTab(url: url, in: sourceSpace, select: !background,
                                  parent: slot?.parent, index: slot?.index, window: windowID, referrer: source)
        if background, !standalone, grouped == nil, let source { store.linkOpenedUngrouped(tab.id, from: source) }
        if !standalone {
            beginRedirectRouting(for: tab.id, space: effectiveSourceSpace)
        }
        if background {
            store.markUnread(tab.id, true)
            loadBehind(tab.id)  // load it so the title and favicon fill in
            delegate?.browserManagerOpenedInBackground(tab.id)
        }
        return runtimes[tab.id]
    }

    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? {
        if url.lowercased().hasPrefix("cra:") { return nil }
        // An ad the page opens in a new tab, often on a click anywhere on it, which Chromium's pop-up blocker lets
        // through: the lists' `$popup` rules stop it, as uBlock Origin's do (PopupFilters).
        if BlockLists.shared.blocks(on: PageEngines.engine(of: browser)), BlockLists.shared.blocksPopup(url: url, opener: browser.currentURL) {
            CraLog.note("pop-up to \(URL(string: url)?.host ?? "?") stopped by a $popup rule")
            return nil
        }
        let source = tabID(of: browser)
        let agentsBehind = agentKeepsBehind(tabsOf: source)
        let background = background || agentsBehind
        // The page opened a pop-up Chromium blocked before (a shared folder's next click): the
        // blocked pop-ups button no longer offers it (#357).
        let reopened = source.map { runtimes[$0]?.blockedPopups.markOpened(url: url) == true } ?? false
        if reopened, let source { delegate?.browserManagerDidUpdate(source) }
        // Chromium's hidden window doesn't bring Cra forward for the page it opened (#2714): a user's page still does.
        if !background { pageOpensInFront(source) }
        // A pinned tab's or favorite's pop-up (a sign-in window) opens in a Peek, as its links do; the Peek's page is the
        // pop-up, so it keeps its opener (#1371). Not the tab a ⇧⌘-click asked for (#1771).
        if !background, let source, !clickAsksForTab(in: browser),
           let host = delegate?.browserManagerPeekPopupHost(url: url, fromTab: source, pageURL: browser.currentURL,
                                                            reopenedFromBlocked: reopened, opener: browser) {
            return host
        }
        // A middle click in a split's pane with Split View's switch on: the page Chromium made is a new pane
        // beside it, the opened page keeping its opener as a tab's does (#498).
        if background, let source, middleClickMakesPane(url, in: browser, tab: source),
           let pane = store.openLinkInSplit(url, from: source, window: windowID) {
            let host = makePopupHost(for: pane.id, opener: browser)
            show(pane.id, focus: true)
            return host
        }
        let sourceSpace = source.flatMap { store.spaceID(ofItem: $0) }
        let effectiveSourceSpace = sourceSpace ?? store.focusedSpaceID(window: windowID)
        let standalone = browser.isIncognito || store.isStandalone(window: windowID) || store.isStandalone(space: effectiveSourceSpace)
        let targetSpace = store.settings.space(forLinkURL: url, currentSpaceID: effectiveSourceSpace,
                                               isStandalone: standalone, spaceAvailable: { self.isRouteSpaceAvailable($0) })
        if !standalone, let existing = store.reusableTab(for: url, in: targetSpace ?? effectiveSourceSpace,
                                                        referrer: source, window: windowID) {
            if agentsBehind { return nil }
            store.selectTab(existing, in: targetSpace ?? effectiveSourceSpace, window: windowID)
            show(existing, focus: true)
            // Do not adopt Chromium's new page into an existing tab: it would replace its live state.
            return nil
        }
        if let targetSpace {
            let tab = store.createTab(url: url, in: targetSpace, select: !background, parent: nil, index: nil,
                                      window: windowID, referrer: source)
            // The tab's own folder: its space's profile, or the container it took from `source` (#1535).
            if store.profilePath(item: tab.id) != browser.profilePath {
                // Returning nil lets PageHost::Adopt close the source-profile WebContents cleanly so
                // mismatched profiles are never paired (#868).
                if background {
                    store.markUnread(tab.id, true)
                    loadBehind(tab.id)
                    delegate?.browserManagerOpenedInBackground(tab.id)
                } else {
                    show(tab.id, focus: true)
                }
                return nil
            }
            if background { store.markUnread(tab.id, true) }
            let host = makePopupHost(for: tab.id, opener: browser)
            if background { delegate?.browserManagerOpenedInBackground(tab.id) } else { show(tab.id, focus: true) }
            return host
        }
        // A tab in front of the page goes right below `source`, as Arc puts a link's tab (#1106). A ⌘-click or middle
        // click goes where new tabs go, or with "Open background tabs below the current tab" on right below `source`,
        // after the tabs it opened before (#532), grouped with the tab it came from first with Settings ▸ Links ▸
        // "Group links you ⌘-click" on (LinkGroupFolder). From a tab in a Tidy Tabs group, where new tabs go is inside
        // that group (LinkTabPlacement.inTabGroup); with "Open folders on cards" on, from a tab in any group in Today,
        // where new tabs go in that group, its top or its end (LinkTabPlacement.inGroup). The order is CraCore's (LinkTabPlacement.popupSlots).
        var grouped: LinkTabPlacement.Slot?
        var slot: LinkTabPlacement.Slot?
        if let source {
            (slot, grouped) = firstLinkTabSlot(from: source, space: effectiveSourceSpace, trying: LinkTabPlacement.popupSlots(
                background: background, backgroundTabsBelowCurrent: store.settings.backgroundTabsBelowCurrent, standalone: standalone,
                pinnedFolderLinks: store.settings.linksStayInPinnedFolders))
        }
        let tab = store.createTab(url: url, in: sourceSpace, select: !background, parent: slot?.parent, index: slot?.index,
                                  window: windowID, referrer: source)
        if background, !standalone, grouped == nil, let source { store.linkOpenedUngrouped(tab.id, from: source) }
        if !standalone {
            beginRedirectRouting(for: tab.id, space: effectiveSourceSpace)
        }
        if background { store.markUnread(tab.id, true) }
        let host = makePopupHost(for: tab.id, opener: browser)
        if background { delegate?.browserManagerOpenedInBackground(tab.id) } else { show(tab.id, focus: true) }
        return host
    }

    /// The page in front a ⇧⌘-click asked for is that tab, never a Peek, from a pinned tab or a favorite too, as in Arc 1.178
    /// (PeekPage.clickAsksForTab, #1771). The keys are the click's own (PageLastClick), used up when they ask for it.
    private func clickAsksForTab(in browser: CraBrowser) -> Bool {
        let click = PageLastClick.last(in: browser.containerView)
        guard PeekPage.clickAsksForTab(clickModifiers: click.modifiers, clickAge: click.age) else { return false }
        PageLastClick.taken()
        return true
    }

    /// Where a Peek's Expand puts its new tab when the Peek came from `source` in `space`: right below `source`, after
    /// the tabs it opened before, as a page's tab in front goes (LinkTabPlacement.peekExpandSlots, #2201); nil where new tabs go.
    func peekExpandSlot(from source: UUID, space: UUID) -> LinkTabPlacement.Slot? {
        let standalone = store.isStandalone(window: windowID) || store.isStandalone(space: space)
        return firstLinkTabSlot(from: source, space: space, trying: LinkTabPlacement.peekExpandSlots(
            standalone: standalone, pinnedFolderLinks: store.settings.linksStayInPinnedFolders)).slot
    }

    /// The slot for a link's tab from `source`: the first of `kinds` that gives one, each asked once and in order (asking can
    /// note a link for its ⌘-click group), and that slot again as `grouped` when the ⌘-click group or the pinned folder gave it. `space` is
    /// `source`'s, whose Today a pinned tab's or a favorite's later links line up in.
    private func firstLinkTabSlot(from source: UUID, space: UUID, trying kinds: [LinkTabPlacement.PopupSlot])
        -> (slot: LinkTabPlacement.Slot?, grouped: LinkTabPlacement.Slot?) {
        var grouped: LinkTabPlacement.Slot?
        var slot: LinkTabPlacement.Slot?
        for kind in kinds where slot == nil {
            switch kind {
            case .linkGroup:
                grouped = store.linkGroupSlot(for: source)
                slot = grouped
            case .belowSource(let afterEarlierLinks):
                slot = store.linkTabSlot(below: source, afterEarlierLinks: afterEarlierLinks, space: space)
            case .sourcesTabGroup: slot = store.linkTabGroupSlot(for: source)
            case .pinnedFolder:
                // Kept in the folder, so the ⌘-click group doesn't wait to gather it as a pinned tab's first link (#999).
                grouped = store.pinnedFolderLinkSlot(for: source)
                slot = grouped
            }
        }
        return (slot, grouped)
    }

    /// A page about to navigate where the other engine has to show it (ProtectedMediaSites): the
    /// navigation stops here and the tab's page opens again in that engine, at that address.
    func browser(_ browser: CraBrowser, handsOffNavigationToURL url: String, method: String) -> Bool {
        guard let id = tabID(of: browser), let engine = PageEngines.handoffTarget(from: browser, to: url, method: method, tab: id) else { return false }
        log(id, "moves to \(engine == .webKit ? "WebKit" : "Chromium") for \(site(url, id, browser))")
        // Not from inside Chromium's navigation callback: the page closes a turn later.
        DispatchQueue.main.async { [weak self, weak browser] in
            guard let self, let browser else { return }
            self.reopen(id, at: url, replacing: browser)
        }
        return true
    }

    /// The Site Control Center's Safari's Engine switch: the tab's page opens again at its address
    /// in the engine it now gets (PageEngines.choose first), in its place on screen.
    func reopenInItsEngine(_ id: UUID) {
        guard let rt = runtimes[id] else { return }
        let url = rt.browser.currentURL
        guard PageEngines.engine(of: rt.browser) != PageEngines.engine(for: url, tab: id) else { return }
        log(id, "moves to \(PageEngines.engine(of: rt.browser) == .webKit ? "Chromium" : "WebKit") for \(site(url, id, rt.browser)), as chosen")
        reopen(id, at: url, replacing: rt.browser)
    }

    /// Unlike the site switch, this changes no saved rule and copies no cookies between engines.
    func choosePageEngine(_ engine: PageEngine, for id: UUID, at url: String) {
        guard let tab = store.item(id)?.tab, PageEngineOverrides.allows(url) else { return }
        // A menu may outlive its page. An unloaded tab takes the choice when it next wakes.
        if let rt = runtimes[id] {
            guard !rt.movingToWebKit, rt.browser.currentURL == url, !(rt.browser is NativePage),
                  PageEngines.engine(of: rt.browser) != engine else { return }
        } else {
            guard tab.url == url, PageEngines.engine(for: url, tab: id) != engine else { return }
        }
        PageEngines.videoPages.forget(tab: id)
        PageEngines.overrides.choose(engine, tab: id, url: url)
        reopenInItsEngine(id)
    }

    // MARK: Protected videos on mixed sites (docs/protected-media.md)

    /// A page's address changed. A page switched to WebKit for one video goes back to Chromium
    /// when it is no longer that video's (YouTube changes videos without a navigation, so the
    /// address is what tells). A Chromium page of a mixed site is asked to tell when it wants Widevine.
    private func protectedVideoPageChanged(_ id: UUID, _ browser: CraBrowser, url: String) {
        guard runtimes[id]?.browser === browser else { return }
        if PageEngines.engine(of: browser) == .webKit {
            guard PageEngines.videoPages.leaves(tab: id, to: url, sites: PageEngines.sites) else { return }
            log(id, "goes back to Chromium: \(site(url, id, browser)) is no longer the protected video's page")
            // Not from inside WebKit's own callback: the page closes a turn later.
            DispatchQueue.main.async { [weak self, weak browser] in
                guard let self, let browser else { return }
                self.reopen(id, at: url, replacing: browser)
            }
            return
        }
        PageEngines.videoPages.navigated(tab: id, to: url, sites: PageEngines.sites)
        delegate?.browserManagerProtectedVideoPromptChanged(id)
        watchProtectedVideo(id, browser)
        watchWidevineFailure(id, browser)
    }

    /// Asks a mixed site's Chromium page to answer when it next asks for Widevine
    /// (PageScript.protectedVideoRequest): an answer left waiting in the page, so nothing polls.
    /// Asked again whenever the page's address changes or it finishes loading; a newer ask takes
    /// an older one's place in the page, and a page that navigates away ends its own.
    private func watchProtectedVideo(_ id: UUID, _ browser: CraBrowser) {
        guard let rt = runtimes[id], rt.browser === browser, !(browser is NativePage), PageEngines.engine(of: browser) == .chromium,
              PageEngines.sites.mixedSite(for: browser.currentURL) != nil else { return }
        rt.protectedVideoWatch &+= 1
        let watch = rt.protectedVideoWatch
        let params = Self.jsonObjectString(["expression": PageScript.protectedVideoRequest, "returnByValue": true, "awaitPromise": true])
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params, completion: Self.replyOnMain { [weak self, weak browser] result, _ in
            let asked = Self.stringResult(result) ?? ""
            guard let self, let browser, let rt = self.runtimes[id], rt.browser === browser, rt.protectedVideoWatch == watch,
                  !asked.isEmpty else { return }
            self.protectedVideoRequested(id, browser, at: asked)
            self.watchProtectedVideo(id, browser)
        })
    }

    /// The page asked for Widevine while at `asked`: the prompt, or with Always the move.
    private func protectedVideoRequested(_ id: UUID, _ browser: CraBrowser, at asked: String) {
        let url = browser.currentURL, sites = PageEngines.sites
        // It moved on to another page since: that page asks for itself.
        guard sites.pageKey(for: asked) == sites.pageKey(for: url) else { return }
        switch PageEngines.videoPages.widevineRequested(tab: id, url: url, sites: sites, choices: PageEngines.choices) {
        case .nothing: break
        case .asks:
            log(id, "asked for Widevine on \(site(url, id, browser)): offers Safari's engine")
            delegate?.browserManagerProtectedVideoPromptChanged(id)
        case .switches:
            switchToSafariEngine(id, how: .always)
        }
    }

    /// The prompt's Once or Always, or the Site Control Center's row: this page moves to WebKit at
    /// its address, with the place in its video and the site's sign-in, in its split pane. Only
    /// this page: `PageEngines.videoPages` holds it to its video.
    func switchToSafariEngine(_ id: UUID, how: SwitchedPage.How) {
        guard let rt = runtimes[id], !rt.movingToWebKit, PageEngines.engine(of: rt.browser) == .chromium,
              let mixed = PageEngines.sites.mixedSite(for: rt.browser.currentURL) else { return }
        let browser = rt.browser, from = browser.currentURL
        rt.movingToWebKit = true
        var seconds: Double?, waiting = 2, moved = false
        let move = { [weak self, weak rt] in
            waiting -= 1
            guard waiting <= 0, !moved else { return }
            moved = true
            rt?.movingToWebKit = false
            let sites = PageEngines.sites
            // The page went elsewhere while its cookies were copied: it is another page now.
            guard let self, self.runtimes[id]?.browser === browser, sites.pageKey(for: browser.currentURL) == sites.pageKey(for: from) else { return }
            let target = ProtectedVideoHandoff.address(for: browser.currentURL, at: seconds, sites: sites)
            guard PageEngines.videoPages.switching(tab: id, url: target.url, how: how, resumeAt: target.seek, sites: sites) != nil else { return }
            PageEngines.overrides.clear(tab: id)
            self.log(id, "moves to WebKit for a protected video on \(self.site(from, id, browser)), \(how == .once ? "once" : "as always")")
            self.reopen(id, at: target.url, replacing: browser)
        }
        playbackTime(of: browser) { time in
            seconds = time
            move()
        }
        copySignIn(of: mixed, from: browser, tab: id, then: move)
        // A page that answers neither still moves: it starts over, and may ask to sign in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            waiting = 0
            move()
        }
    }

    /// The Site Control Center's row turned off on a switched page: back to Chromium at its
    /// address (and its time, where the address can carry one), and not asked about again.
    func returnToChromium(_ id: UUID) {
        guard let rt = runtimes[id], PageEngines.engine(of: rt.browser) == .webKit, let page = PageEngines.videoPages.switched[id] else { return }
        let browser = rt.browser
        var moved = false
        let move = { [weak self] (seconds: Double?) in
            guard let self, !moved else { return }
            moved = true
            guard self.runtimes[id]?.browser === browser, PageEngines.videoPages.switched[id] == page else { return }
            // The address while the switch still holds: a mixed site's, so its time can go along.
            let url = ProtectedVideoHandoff.address(for: browser.currentURL, at: seconds, sites: PageEngines.sites).url
            PageEngines.videoPages.returning(tab: id)
            self.log(id, "moves to Chromium for \(self.site(url, id, browser)), as chosen")
            self.reopen(id, at: url, replacing: browser)
        }
        playbackTime(of: browser, then: move)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { move(nil) }
    }

    /// Where the page's video is, in seconds (ProtectedVideoHandoff.playbackTimeScript), nil without one.
    private func playbackTime(of browser: CraBrowser, then: @escaping (Double?) -> Void) {
        let params = Self.jsonObjectString(["expression": ProtectedVideoHandoff.playbackTimeScript, "returnByValue": true])
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, _ in
            let value = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                .flatMap { $0["result"] as? [String: Any] }?["value"] as? Double
            DispatchQueue.main.async { then(value.flatMap { $0 >= 0 ? $0 : nil }) }
        }
    }

    /// The site's own cookies (YouTube: youtube.com's; Fandango at Home: its own and fandango.com's)
    /// go from the page's Chromium profile to the same profile's WebKit store, so the page opens
    /// signed in. Google's own (google.com) stay in Chromium (ProtectedVideoHandoff.cookieDomains).
    /// An incognito page's go to the incognito session's throwaway store and nowhere else. Which
    /// cookies: ProtectedVideoHandoff.cookies. A copy that fails moves the page all the same.
    private func copySignIn(of mixed: MixedMediaSite, from browser: CraBrowser, tab id: UUID, then: @escaping () -> Void) {
        copyCookies(named: mixed.host, from: browser, tab: id, then: then) { ProtectedVideoHandoff.cookies(fromProtocolAnswer: $0, for: mixed) }
    }

    /// The cookies `select` takes from the page's Chromium profile go to the same profile's WebKit
    /// store (an incognito page's to the incognito session's throwaway store), then `then`.
    private func copyCookies(named name: String, from browser: CraBrowser, tab id: UUID, then: @escaping () -> Void,
                             select: @escaping (String) -> [HTTPCookie]) {
        let incognito = browser.isIncognito
        let profilePath = incognito ? nil : store.profilePath(item: id)
        browser.sendDevToolsMethod("Network.getAllCookies", params: "{}") { [weak self] result, error in
            DispatchQueue.main.async {
                let cookies = select(result ?? "")
                self?.log(id, "copies \(cookies.count) cookies of \(incognito ? "(incognito)" : name) to WebKit\(error.map { " (\($0))" } ?? "")")
                WebKitStores.add(cookies, profilePath: profilePath, incognito: incognito, done: then)
            }
        }
    }

    // MARK: Widevine that fails (docs/protected-media.md)

    /// Asks a Chromium page whose site may move (ProtectedMediaSites.movesWhenWidevineFails) to
    /// answer when Widevine fails there (PageScript.widevineFailure): an answer left waiting in the
    /// page, so nothing polls. Asked again whenever the page's address changes or it finishes
    /// loading; a newer ask takes an older one's place, and a page that navigates away ends its own.
    private func watchWidevineFailure(_ id: UUID, _ browser: CraBrowser) {
        guard let rt = runtimes[id], rt.browser === browser, !(browser is NativePage), PageEngines.engine(of: browser) == .chromium,
              PageEngines.sites.movesWhenWidevineFails(at: browser.currentURL, choices: PageEngines.choices, incognito: browser.isIncognito)
        else { return }
        rt.widevineFailureWatch &+= 1
        let watch = rt.widevineFailureWatch
        let params = Self.jsonObjectString(["expression": PageScript.widevineFailure, "returnByValue": true, "awaitPromise": true])
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params, completion: Self.replyOnMain { [weak self, weak browser] result, _ in
            let failedAt = Self.stringResult(result) ?? ""
            guard let self, let browser, let rt = self.runtimes[id], rt.browser === browser, rt.widevineFailureWatch == watch,
                  !failedAt.isEmpty else { return }
            self.widevineFailed(id, browser, at: failedAt)
        })
    }

    /// Widevine failed on the page while it was at `failedAt`: the site plays in Safari's engine
    /// from now on, and the page moves there. The "plays with Safari's engine" toast tells the
    /// user when it shows; the Site Control Center's switch takes the site back for good.
    private func widevineFailed(_ id: UUID, _ browser: CraBrowser, at failedAt: String) {
        let url = browser.currentURL
        // It went to another site since, or the site was chosen meanwhile.
        guard PageEngines.overrides.engine(tab: id, url: url) != .chromium,
              URL(string: failedAt)?.host?.lowercased() == URL(string: url)?.host?.lowercased(),
              PageEngines.sites.movesWhenWidevineFails(at: url, choices: PageEngines.choices, incognito: browser.isIncognito) else { return }
        log(id, "Widevine failed on \(site(url, id, browser)): moves the site to Safari's engine")
        moveSiteToSafariEngine(id, url: url)
    }

    /// The Site Control Center's switch turned on, or Widevine that failed: `url`'s site plays in
    /// WebKit from now on (PageEngines.choose), and the tab's page opens there at its address,
    /// signed in. The cookies the page sends go to the profile's WebKit store first
    /// (ProtectedVideoHandoff.cookies(forPageAt:)); a copy that fails or takes over 2 seconds
    /// moves the page all the same.
    func moveSiteToSafariEngine(_ id: UUID, url: String) {
        PageEngines.overrides.clear(tab: id)
        PageEngines.choose(.webKit, for: url)
        guard let rt = runtimes[id], !rt.movingToWebKit, PageEngines.engine(of: rt.browser) == .chromium,
              PageEngines.engine(for: rt.browser.currentURL, tab: id) == .webKit else { return reopenInItsEngine(id) }
        let browser = rt.browser
        rt.movingToWebKit = true
        var moved = false
        let move = { [weak self, weak rt] in
            guard !moved else { return }
            moved = true
            rt?.movingToWebKit = false
            guard let self, self.runtimes[id]?.browser === browser else { return }
            self.reopenInItsEngine(id)
        }
        copyCookies(named: site(url, id, browser), from: browser, tab: id, then: move) { ProtectedVideoHandoff.cookies(fromProtocolAnswer: $0, forPageAt: url) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { move() }
    }

    /// The tab's page closes and opens again at `url`, in the engine the address gets, on screen
    /// where it was (its split pane, the focus).
    private func reopen(_ id: UUID, at url: String, replacing old: CraBrowser) {
        guard runtimes[id]?.browser === old, store.item(id)?.isTab == true else { return }
        let visible = visibleTabIDs
        let focused = visibleTabID
        let hadFocus = old.containerView.window?.firstResponder.map { r in (r as? NSView)?.isDescendant(of: old.containerView) ?? false } ?? false
        store.updateTab(id, url: url)
        unload(id)
        ensureRuntime(for: id)
        if visible.contains(id) { show(visible, focused: focused, focus: hadFocus || focused == id) }
    }

    /// A page this tab's page opened with window.open and holds on to (no features, no noopener) stays the page Chromium
    /// made, wherever it goes: a tab, or from a pinned tab a Peek (`popupHostForURL`, PeekTrigger.popUpPeeks, as a
    /// sign-in pop-up's, #1371). Opened afresh in a Peek, the opener's handle pointed at a page that was gone, so Lexware
    /// Office's print view, which sends the page it opened on to the PDF 1.5 s later, stayed on its placeholder (#1530).
    func browser(_ browser: CraBrowser, keepsOpenedPageForURL url: String) -> Bool { tabID(of: browser) != nil }

    func browser(_ browser: CraBrowser, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        // Incognito pages peek too, as in Arc; the Peek is on their off-the-record profile (#907).
        guard let id = tabID(of: browser) else { return false }
        if newTab || shiftClick, opensSplitForClick(url, in: browser, tab: id) { return true }
        if shiftClick, opensTabInGroup(url, in: browser, tab: id) { return true }
        // A target=_blank link's page is Chromium's, asked for with its referrer; popupHostForURL then puts it in the
        // Peek, if the link peeks (PeekPage.engineMakes, #1545).
        if PeekPage.engineMakes(newTab: newTab, shiftClick: shiftClick, webKit: browser is WebKitBrowser) { return false }
        return delegate?.browserManagerOpensPeek(url: url, fromTab: id, pageURL: browser.currentURL, shiftClick: shiftClick, newTab: newTab) ?? false
    }

    /// A ⌥⇧⌘-clicked link opens in Split View, as an Option-clicked one, as in Arc 1.178 (LinkSplitClick, #1771). When
    /// Chromium asks for that click as a tab or a window rather than its split view, the click's own keys tell
    /// (PageLastClick); its split view click comes to requestsSplitPaneWithURL.
    private func opensSplitForClick(_ url: String, in browser: CraBrowser, tab id: UUID) -> Bool {
        let click = PageLastClick.last(in: browser.containerView)
        guard LinkSplitClick.opensSplit(clickOf: url, clickModifiers: click.modifiers, clickAge: click.age) else { return false }
        PageLastClick.taken()
        log(id, "link clicked for Split View (click keys \(click.modifiers))")
        // After Chromium's call returns: the pane makes a page of its own.
        DispatchQueue.main.async { [weak self] in self?.delegate?.browserManagerOpenLinkInSplit(url, fromTab: id) }
        return true
    }

    /// Settings ▸ Links ▸ "⌥⇧-click opens tab in group" (GroupLinkClick, after Dia): a link ⌥⇧-clicked in a tab of a group,
    /// which every engine reports as a Shift-click, opens as a tab where new tabs go in that group (its top or its end, as
    /// "New tabs at the top" says), behind the page, as a ⌘-clicked
    /// link opens one. No Peek opens, and the page stays where it is, as for a Peek. The keys are the click's own
    /// (PageLastClick); the store decides (SidebarStore.groupLinkClickSlot).
    private func opensTabInGroup(_ url: String, in browser: CraBrowser, tab id: UUID) -> Bool {
        let click = PageLastClick.last(in: browser.containerView)
        guard let slot = store.groupLinkClickSlot(url, from: id, clickModifiers: click.modifiers, clickAge: click.age) else { return false }
        PageLastClick.taken()
        log(id, "link ⌥⇧-clicked: a tab in its group")
        openLinkTab(url, from: id, inBackground: true, inGroup: slot)
        return true
    }

    /// Arc's ⌥⌘-click (Settings ▸ Links, #373): a link clicked with ⌥⌘ opens in a Little Window when the switch is
    /// on. The keys are the click's (LittleWindowTrigger); otherwise the click stays Chromium's (Split View).
    func browser(_ browser: CraBrowser, opensLittleWindowForURL url: String, clickModifiers: UInt, clickAge: TimeInterval) -> Bool {
        guard let id = tabID(of: browser), !browser.isIncognito,
              LittleWindowTrigger.opens(url, clickModifiers: clickModifiers, clickAge: clickAge,
                                        enabled: store.settings.littleWindowOnOptionCommandClick)
        else { return false }
        log(id, String(format: "link opens a Little Window (click keys %lu, %.2f s ago)", clickModifiers, clickAge))
        return delegate?.browserManagerOpensLittleWindow(url: url, fromTab: id) ?? false
    }

    func devToolsHostView(for browser: CraBrowser) -> NSView? {
        guard let id = tabID(of: browser) else { return nil }
        return delegate?.browserManagerDevToolsHost(for: id)
    }

    private(set) var devToolsViews: [UUID: NSView] = [:]
    /// `window` holds a tab's DevTools and nothing else (undocked): docked, their views are in the browser window.
    func isDevToolsWindow(_ window: NSWindow) -> Bool {
        runtimes.values.contains { $0.browser.devToolsWindow === window }
    }
    var visibleTabHasDevTools: Bool { visibleTabID.flatMap { devToolsViews[$0] } != nil }

    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {
        guard let id = tabID(of: browser) else { return }
        devToolsViews[id] = view
        runtimes[id]?.devTools.didOpen()
        delegate?.browserManagerDevToolsChanged()
    }

    func browserDidCloseDevTools(_ browser: CraBrowser) {
        guard let id = tabID(of: browser) else { return }
        devToolsViews[id] = nil
        devToolsPlaceholders[id] = nil
        devToolsDockedState[id] = nil
        delegate?.browserManagerDevToolsChanged()
        if let rt = runtimes[id] { perform(rt.devTools.didClose(), on: rt) }
    }

    /// ⌥⌘I, ⌥⌘J, ⌥⌘C and the developer bar's Console, Network and Inspect on the focused page
    /// (DevToolsToggle.Command).
    func runDevTools(_ command: DevToolsToggle.Command) {
        guard let rt = visibleRuntime else { return }
        let open = rt.devTools.state == .open
        let (effect, frontend) = rt.devTools.run(command)
        // A press made while DevTools close is done when they reopen (DevToolsToggle.didClose),
        // one made while they open once the frontend is up.
        let (engineAction, now) = rt.devToolsCalls.command(frontend, shows: effect == .show || effect == .frontend, frontendUp: open)
        rt.browser.devToolsAction = engineAction
        perform(effect, on: rt)
        take(now, on: rt)
    }

    /// Runs a DevToolsFrontendCalls step in the page's frontend.
    private func take(_ step: DevToolsFrontendCalls.Step, on rt: TabRuntime) {
        if let script = step.script { rt.browser.executeJavaScript(script, inDevTools: true) }
        if step.takesKeys, let id = tabID(of: rt.browser) { delegate?.browserManagerDevToolsTakeKeys(id) }
    }

    private func perform(_ effect: DevToolsToggle.Effect, on rt: TabRuntime) {
        switch effect {
        case .show: rt.browser.showDevTools()
        case .close: rt.browser.closeDevTools()
        case .frontend: rt.browser.applyDevToolsAction()
        case .none: break
        }
    }

    /// Chrome's docked frontend reported where the page goes (CraCore DevToolsPlaceholder): `bounds`
    /// are points with a top-left origin inside a DevTools window whose content measured `frontendSize`.
    private(set) var devToolsPlaceholders: [UUID: DevToolsPlaceholder] = [:]
    /// False once the user undocked Chrome's frontend into its own window.
    private(set) var devToolsDockedState: [UUID: Bool] = [:]

    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {
        guard let id = tabID(of: browser) else { return }
        // Undocked frontends still report bounds (device mode); only setIsDocked changes the dock state.
        guard devToolsDockedState[id] != false else { return }
        // The frontend's size: its card's area when the engine's frontend is in one (EmbeddedDevTools), else its window's.
        let window = devToolsViews[id]?.window
        let embedded = EmbeddedDevTools.holder(of: window).flatMap { $0.superview != nil ? $0 : nil }
        let size = embedded?.bounds.size ?? window?.contentView?.bounds.size ?? NSSize(width: bounds.maxX, height: bounds.maxY)
        devToolsPlaceholders[id] = DevToolsPlaceholder(bounds: bounds, frontendSize: size)
        delegate?.browserManagerDevToolsPageBoundsChanged()
    }

    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {
        guard let id = tabID(of: browser) else { return }
        if !docked { devToolsPlaceholders[id] = nil }
        guard devToolsDockedState[id] != docked else { return }
        devToolsDockedState[id] = docked
        delegate?.browserManagerDevToolsChanged()
    }

    func browser(_ browser: CraBrowser, devToolsShowsPanel panel: String) {
        guard let id = tabID(of: browser), let rt = runtimes[id] else { return }
        let first = rt.devTools.panel == nil
        rt.devTools.didShowPanel(panel)
        // A closing frontend's report is dropped (DevToolsToggle.didShowPanel).
        guard rt.devTools.state == .open || rt.devTools.state == .opening else { return }
        take(rt.devToolsCalls.frontendShowsPanel(first: first), on: rt)
    }

    func browserDevToolsWantsKeys(_ browser: CraBrowser) {
        if let id = tabID(of: browser) { delegate?.browserManagerDevToolsTakeKeys(id) }
    }

    /// The window of the visible tab's DevTools view, if any.
    var visibleDevToolsWindow: NSWindow? { visibleTabID.flatMap { devToolsViews[$0]?.window } }

    /// DevTools windows on screen, by tab: every pane's Chrome-style or engine page's frontend
    /// (it docks inside its own pane, EmbeddedDevTools), and another embedded page's only for
    /// the focused tab (the shell has one dock).
    var visibleDevToolsWindows: [UUID: NSWindow] {
        var out: [UUID: NSWindow] = [:]
        for id in visibleTabIDs {
            guard let w = devToolsViews[id]?.window else { continue }
            if id == visibleTabID || runtimes[id]?.hostWindow != nil || EmbeddedDevTools.applies(to: runtimes[id]?.browser) { out[id] = w }
        }
        return out
    }

    private func syncDevToolsVisibility() {
        delegate?.browserManagerDevToolsChanged()
    }

    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool {
        delegate?.browserManagerHandleKey(pressedKey(event, beforePage: true)) ?? false
    }

    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool {
        delegate?.browserManagerHandleUnhandledKey(pressedKey(event, beforePage: false)) ?? false
    }

    /// The key the user pressed for a page's key (CommandPeriodKey, #1955): Chrome reports ⌘. as a plain Esc it made
    /// itself, before the page and after it, later than AppKit's own event, so the last key the app saw go down tells:
    /// a ⌘. a moment ago makes that Esc the ⌘., and a real Esc pressed since is itself.
    private func pressedKey(_ event: NSEvent, beforePage: Bool) -> NSEvent {
        func press(_ e: NSEvent) -> KeyChord.Press? {
            guard e.type == .keyDown, let chars = e.charactersIgnoringModifiers, !chars.isEmpty else { return nil }
            return KeyChord.Press(characters: chars, keyCode: e.keyCode, modifiers: e.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
        }
        guard let reported = press(event), let last = Self.lastKeyDown, last !== event,
              CommandPeriodKey.isItsEscape(fromPage: reported, pressed: press(last),
                                           pressedAgo: ProcessInfo.processInfo.systemUptime - last.timestamp) else { return event }
        if beforePage { CraLog.note("page key: ⌘. reported as Esc, kept as ⌘.") }
        return last
    }

    /// The last key a Cra window saw go down, before the page had it (CraWindow.sendEvent, #1955).
    static var lastKeyDown: NSEvent?

    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) {
        // The delegate reads it during the call: Tidy Downloads names the file from that tab.
        downloadSourceTab = tabID(of: browser)
        delegate?.browserManager(download: download)
        downloadSourceTab = nil
    }

    /// A page asks for the camera, microphone, notifications… Chrome asks in the tab that wants
    /// it while that tab is in front, so a request from a tab behind waits until its tab is
    /// shown, and cards come one at a time (PermissionAsk, #286, #371).
    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) {
        guard let id = tabID(of: browser) else {
            // A page Cra already closed: Chromium drops the request with it.
            CraLog.note(PermissionAsk.outcomeLine(origin: browser.isIncognito ? "(incognito)" : origin, kinds: kinds, outcome: .tabGone))
            return
        }
        let logName = site(origin, id, browser)
        let shown = visibleTabIDs.contains(id)
        let waits = PermissionAsk.waits(tabShown: shown, sheetUp: permissionSheet != nil)
        CraLog.note(PermissionAsk.requestLine(origin: logName, kinds: kinds, tab: String(id.uuidString.prefix(8)), shown: shown, waits: waits,
                                              camera: CaptureAccess.camera, microphone: CaptureAccess.microphone))
        let blockerToken = MCPPage.noteBlocker(
            MCPBlocker(kind: .permission, state: .waiting,
                       origin: browser.isIncognito ? nil : PermissionPrompt.host(origin),
                       detail: MCPBlocker.permissionDetail(kinds: kinds)),
            for: browser
        )
        let request = PermissionRequest(tabID: id, browser: browser, origin: origin, logName: logName, kinds: kinds, blockerToken: blockerToken, completion: completion)
        if waits { waitingPermissions.append(request) } else { askPermission(request) }
    }

    /// Chromium dropped the page's request (it navigated, or a newer request replaced it): its
    /// sheet goes, or it no longer waits. Nothing is answered.
    func browserWithdrewPermissionRequest(_ browser: CraBrowser) {
        dropPermissions(.withdrawn) { $0.browser === browser }
    }

    /// Chromium's extension install prompt for one of this window's pages (#998): the window asks it in Cra's sheet, or
    /// leaves it to Chromium (nil).
    func browser(_ browser: CraBrowser, asksExtensionInstall prompt: [String: Any], icon: NSImage?, acceptDelay: TimeInterval,
                 completion: @escaping (Bool) -> Void) -> (() -> Void)? {
        guard tabID(of: browser) != nil else { return nil }
        return delegate?.browserManagerAsksExtensionInstall(prompt, icon: icon, acceptDelay: acceptDelay, answer: completion)
    }

    /// Chromium's "Save password?" for one of this window's pages (#1513): the window asks it in Arc's sheet, or leaves
    /// it to Chromium (nil). The engine reads the answer's raw value.
    func browser(_ browser: CraBrowser, asksPasswordSave prompt: [String: Any],
                 completion: @escaping (Int) -> Void) -> (() -> Void)? {
        guard let id = tabID(of: browser) else { return nil }
        // A locked space's page asks nothing over another space (#929): as Not Now.
        guard !store.isLocked(item: id) else { DispatchQueue.main.async { completion(PasswordSavePrompt.Answer.notNow.rawValue) }; return {} }
        return delegate?.browserManagerAsksPasswordSave(prompt) { completion($0.rawValue) }
    }

    /// Arc 1.174's prompt hanging from the address field's site controls (#943), or where they don't show, Arc's
    /// card (#371) in the top left corner of the tab's page: both leave the page and the window usable, where Cra's
    /// sheet blocked the whole window until it was answered.
    private func askPermission(_ request: PermissionRequest) {
        let alert = PermissionPopover(title: PermissionPrompt.message(origin: request.origin, kinds: request.kinds),
                                      actions: [DialogAction(L10n.tr("Allow")), DialogAction(L10n.tr("Not Now"), role: .cancel)],
                                      question: PermissionPrompt.question(origin: request.origin, kinds: request.kinds),
                                      symbol: PermissionPrompt.symbol(kinds: request.kinds))
        guard let window = container.window else { MCPPage.clearBlocker(for: request.browser, token: request.blockerToken); request.completion(false); return }
        permissionSheet = (request, alert)
        let page = paneHost?(request.tabID) ?? container
        let answered: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            // A card Cra took down (the request was withdrawn, its tab went behind) answers nothing.
            guard let self, self.permissionSheet?.dialog === alert else { return }
            self.permissionSheet = nil
            guard resp != .abort else {
                // Taken down unanswered by AppKit (the window closed): it waits again, and asks
                // again only while the window still shows. A closing window drops it with its tabs.
                self.waitingPermissions.insert(request, at: 0)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.container.window?.isVisible == true else { return }
                    self.askNextPermission()
                }
                return
            }
            let allowed = resp == .alertFirstButtonReturn
            let systemDenied = allowed && ((request.kinds & 1 != 0 && CaptureAccess.camera == .denied)
                                           || (request.kinds & 2 != 0 && CaptureAccess.microphone == .denied))
            if systemDenied {
                MCPPage.finishBlocker(for: request.browser, token: request.blockerToken, state: .denied)
            } else if allowed {
                MCPPage.clearBlocker(for: request.browser, token: request.blockerToken)
            } else {
                MCPPage.finishBlocker(for: request.browser, token: request.blockerToken, state: .denied)
            }
            CraLog.note(PermissionAsk.outcomeLine(origin: request.logName, kinds: request.kinds, outcome: allowed ? .allowed : .blocked))
            request.completion(allowed)
            self.askNextPermission()
        }
        if siteControlsAnchor?(request.tabID) != nil {
            holdSiteControls?(true)
            alert.onEnd = { [weak self] in self?.holdSiteControls?(false) }
            // Asked again once the field has its buttons out, so the arrow points at the sliders.
            container.window?.contentView?.layoutSubtreeIfNeeded()
            alert.present(from: siteControlsAnchor?(request.tabID) ?? .zero, in: window, completion: answered)
        } else {
            alert.present(relativeTo: page.bounds, of: page, completion: answered)
        }
    }

    /// The card's tab went behind (a tab switch, which the sheet never allowed): the card
    /// goes, unanswered, and its request waits first in line for its tab, as Chrome's does.
    private func stepAsideIfHidden() {
        guard let up = permissionSheet, PermissionAsk.stepsAside(tabShown: visibleTabIDs.contains(up.request.tabID)) else { return }
        permissionSheet = nil
        up.dialog.close()
        waitingPermissions.insert(up.request, at: 0)
        CraLog.note(PermissionAsk.asideLine(origin: up.request.logName, kinds: up.request.kinds))
    }

    /// The oldest waiting request whose tab is on screen asks, once no card is up.
    private func askNextPermission() {
        guard permissionSheet == nil,
              let i = waitingPermissions.firstIndex(where: { visibleTabIDs.contains($0.tabID) }) else { return }
        let request = waitingPermissions.remove(at: i)
        CraLog.note(PermissionAsk.shownLine(origin: request.logName, kinds: request.kinds))
        askPermission(request)
    }

    /// The tab's page left this manager: it closed or slept, or it moved to another window or a
    /// Little Window. Its requests go with the page to its new owner, once the move is done; a
    /// page that is closing drops them unanswered, as Chromium does.
    private func handOffPermissions(of tabID: UUID, browser: CraBrowser) {
        var moving = waitingPermissions.filter { $0.tabID == tabID }
        waitingPermissions.removeAll { $0.tabID == tabID }
        if let sheet = permissionSheet, sheet.request.tabID == tabID {
            permissionSheet = nil
            sheet.dialog.close()
            moving.insert(sheet.request, at: 0)
        }
        guard !moving.isEmpty else { return }
        askNextPermission()
        DispatchQueue.main.async { [weak self, weak browser] in
            for r in moving {
                MCPPage.clearBlocker(for: r.browser, token: r.blockerToken)
                guard let browser, let owner = browser.delegate, owner !== self || self?.tabID(of: browser) != nil else {
                    CraLog.note(PermissionAsk.outcomeLine(origin: r.logName, kinds: r.kinds, outcome: .tabGone))
                    continue
                }
                owner.browser(browser, requestsPermissionForOrigin: r.origin, kinds: r.kinds, completion: r.completion)
            }
        }
    }

    /// Requests that will never be answered: they leave the queue, and a sheet up for one goes.
    private func dropPermissions(_ outcome: PermissionAsk.Outcome, where matches: (PermissionRequest) -> Bool) {
        var dropped = waitingPermissions.filter(matches)
        waitingPermissions.removeAll(where: matches)
        if let sheet = permissionSheet, matches(sheet.request) {
            permissionSheet = nil
            sheet.dialog.close()
            dropped.append(sheet.request)
        }
        guard !dropped.isEmpty else { return }
        for r in dropped { MCPPage.clearBlocker(for: r.browser, token: r.blockerToken); CraLog.note(PermissionAsk.outcomeLine(origin: r.logName, kinds: r.kinds, outcome: outcome)) }
        askNextPermission()
    }

    func browserDidReceiveFocus(_ browser: CraBrowser) {
        guard let id = tabID(of: browser) else { return }
        delegate?.browserManagerFocusedBrowser(id)
    }

    func browserRequestsActivation(_ browser: CraBrowser, byPage: Bool) {
        guard let id = tabID(of: browser) else { return }
        delegate?.browserManagerActivationRequested(id, byPage: byPage)
    }

    func browserDidClose(_ browser: CraBrowser) {
        closingBrowsers[ObjectIdentifier(browser)] = nil
        SelectionTranslator.shared.dismiss(ifOwnedBy: browser.containerView)
        dropPermissions(.tabGone) { $0.browser === browser }
        MCPPage.removeBlocker(for: browser)
        guard let id = tabID(of: browser) else { return }
        let ask = runtimes[id]?.closeQuestion
        let released = release(id) != nil
        if released { clearClosedPageState(id) }
        delegate?.browserManagerDidUpdate(id)
        delegate?.browserManagerPageWindowsChanged(focus: false)
        // Its tab was being closed and the page let it (#944): whoever asked closes the tab. The page went here, not in
        // `unload` (which finds nothing left to release), so its line is said here: rename-waking-tab (#424) waits for it.
        if let ask {
            if released { log(id, "closes its page") }
            ask.pageClosed()
            return
        }
        // window.close() (a sign-in or payment popup finishing): the tab goes, like Chrome.
        if browser.closedByPage { log(id, "closed by its page"); delegate?.browserManagerPageClosedTab(id) }
    }
}

/// The last middle click (button 2's release) in any of Cra's windows: the view under it, the keys
/// held and when (GitHub #498). Chromium opens a middle-clicked link as a tab behind the page, as it
/// does a ⌘-click, and only a click on the left button is noted by the engine.
@MainActor
enum PageMiddleClick {
    private static weak var view: NSView?
    private static var time: TimeInterval = -1
    private static var modifiers: UInt = 0
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { event in
            guard event.buttonNumber == 2, let window = event.window else { return event }
            let root = window.contentView?.superview ?? window.contentView
            view = root?.hitTest(event.locationInWindow)
            modifiers = event.modifierFlags.rawValue
            time = event.timestamp
            return event
        }
    }

    /// Seconds since the last middle click and its keys, when it landed in `page` (a page's view);
    /// age -1 when it didn't. Split panes share a window, so the pane is the page under the click.
    static func last(in page: NSView) -> (age: TimeInterval, modifiers: UInt) {
        guard time >= 0, let view, view.isDescendant(of: page) else { return (-1, 0) }
        return (ProcessInfo.processInfo.systemUptime - time, modifiers)
    }

    /// One click, one pane.
    static func taken() { time = -1 }
}

/// The last left click (its release) or Return in any of Cra's windows: the view under it, the keys held and when. A
/// ⌥⇧-click reaches Cra as a Shift-click, with no keys: the engine notes the same press for its own hooks (a ⌥⌘-click's
/// Little Window, an Option-click's split) but doesn't hand it to the Peek's, so "⌥⇧-click opens tab in group" reads it
/// here (GroupLinkClick).
@MainActor
enum PageLastClick {
    private static weak var view: NSView?
    private static var time: TimeInterval = -1
    private static var modifiers: UInt = 0
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .keyDown]) { event in
            let click = event.type == .leftMouseUp
            // Return and the keypad's Enter open a focused link as a click does.
            guard click || event.keyCode == 36 || event.keyCode == 76, let window = event.window else { return event }
            if click {
                let root = window.contentView?.superview ?? window.contentView
                view = root?.hitTest(event.locationInWindow)
            } else {
                view = window.firstResponder as? NSView
            }
            modifiers = event.modifierFlags.rawValue
            time = event.timestamp
            return event
        }
    }

    /// Seconds since the last click or Return and its keys, when it landed in `page` (a page's view); age -1 when it
    /// didn't. Split panes share a window, so the pane is the page under the click.
    static func last(in page: NSView) -> (age: TimeInterval, modifiers: UInt) {
        guard time >= 0, let view, view.isDescendant(of: page) else { return (-1, 0) }
        return (ProcessInfo.processInfo.systemUptime - time, modifiers)
    }

    /// One click, one tab.
    static func taken() { time = -1 }
}

extension CraBrowser {
    /// The page's space locked (#929): its video comes home, and what plays pauses. Muted as well, because macOS's media
    /// controls keep a paused page's title and Chromium takes a muted page out of them. False for a call, which goes on.
    @discardableResult
    func quietForLock() -> Bool {
        if isInPictureInPicture { exitPictureInPicture() }
        guard !isCapturingMedia else { return false }
        sendDevToolsMethod("Cra.pauseMedia", params: "{}") { _, _ in }
        setAudioMuted(true)
        return true
    }
}
