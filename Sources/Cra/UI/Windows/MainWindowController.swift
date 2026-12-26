import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, BrowserManagerDelegate {
    unowned let app: AppDelegate
    /// Back and Forward's history menu (#416).
    let backForwardMenu = SidebarCreationMenuController()
    var store: SidebarStore { app.store }
    let sidebarUI = SidebarUIState()
    let sidebarActions = SidebarActions()
    let overlay = OverlayState()
    private var debugFindResults = false
    let commandBar: CommandBarController
    private(set) var browsers: BrowserManager!
    private(set) var shell: ShellView!
    private var _commandPanel: CommandBarPanel?
    private var _commandHost: CommandBarView?
    var commandPanelIfLoaded: CommandBarPanel? { _commandPanel }
    var commandPanel: CommandBarPanel! { ensureCommandBarPanel(); return _commandPanel }
    /// The ⌘T bar's panel while it is open: where a scripted key press goes (cra://debug?key=…).
    var openCommandPanel: NSWindow? { commandBar.isOpen ? _commandPanel : nil }
    var commandHost: CommandBarView! { ensureCommandBarPanel(); return _commandHost }
    let tabSwitcher = TabSwitcher()
    /// The tabs ⌘W in the switcher is closing, whose pages may still be on their way out: off its cards at once (#2473).
    var closingFromSwitcher: Set<UUID> = []
    private var _tabSwitcherPanel: TabSwitcherPanel?
    var tabSwitcherPanelIfLoaded: TabSwitcherPanel? { _tabSwitcherPanel }
    var tabSwitcherPanel: TabSwitcherPanel {
        if let panel = _tabSwitcherPanel { return panel }
        let panel = TabSwitcherPanel()
        panel.contentView = TabSwitcherView(switcher: tabSwitcher, favicons: app.favicons)
        _tabSwitcherPanel = panel
        return panel
    }

    private func ensureCommandBarPanel() {
        guard _commandPanel == nil else { return }
        let panel = CommandBarPanel()
        let host = CommandBarView(controller: commandBar, favicons: app.favicons)
        // An Incognito window's bar is dark on a light Mac or under View ▸ Appearance ▸ Light, as Arc's (#1702); a normal
        // window's keeps no appearance of its own and follows the app (#187).
        panel.appearance = IncognitoLook.commandBarDark(incognito: isIncognito).flatMap { NSAppearance(named: $0 ? .darkAqua : .aqua) }
        panel.contentView = host
        panel.delegate = self
        _commandPanel = panel
        _commandHost = host
    }
    private var spaceEditor: NSWindow?
    private var importWindow: ImportWindowController?
    var scrollMonitor: Any?
    var childClickMonitor: Any?
    var middleClickMonitor: Any?
    /// The middle button's last press only ended an interrupted space swipe (pressEndsSpaceSwipe).
    var middlePressDropped = false
    enum SwipeAxis { case undecided, horizontal, vertical }
    var swipeAxis = SwipeAxis.vertical
    /// A space or Library swipe is under the fingers: begun, its release not yet seen.
    var swipeTracking = false { didSet { sidebarUI.spaceSwipeTracking = swipeTracking } }
    var swipeX: CGFloat = 0
    var swipeY: CGFloat = 0
    /// Points travelled since the space swipe locked, and recent deltas for its release speed.
    var swipeTravel: CGFloat = 0
    var swipeSamples: [(time: TimeInterval, dx: CGFloat)] = []
    /// When the fingers lifted (the scroll's ended event), so a rest before the lift counts (LibrarySwipe.releaseSamples).
    var swipeLiftTime: TimeInterval?
    /// The trackpad ticks of the swipe: Arc's page detent, and one on release (issue #260).
    var swipeHaptics = PageDetentHaptics()
    /// Shift + wheel over the sidebar adding up toward a space change.
    var wheelSpaceSwitch = WheelSpaceSwitch()
    /// The Library's reveal a swipe started from: 0 on the first space, 1 in the Library; nil
    /// when the swipe can only page between spaces.
    var librarySwipeFrom: CGFloat?
    /// Where the Library was sliding when the swipe caught it (LibrarySwipe.reveal's `toward`).
    var librarySwipeToward: CGFloat?
    var librarySettleSpring: (clock: SettleClock, from: CGFloat, velocity: CGFloat, target: CGFloat)?
    /// The frames a Library settle has drawn so far.
    var librarySettleFrames = 0
    var librarySettleLink: CADisplayLink?
    /// The window's notification observers, removed when it goes.
    let observers = ObserverBag()
    /// Frames of the Library's slide on which the space pages' mask was still easing after the column (#717).
    var libraryMaskTrailFrames = 0
    /// Shows the lists' overlay knob again once a swipe's scroller flash has faded.
    var swipeKnobReveal: DispatchWorkItem?
    /// Whether a touch over the sidebar hides the lists' knob (#77), or leaves it showing (#544).
    var listKnob = ListKnobGate()
    /// Whether the window is full screen for a page's own (a video's), and leaves it with the page (#636).
    var pageFullscreenWindow = PageFullscreenWindow()
    /// Settings ▸ Advanced ▸ "Full-screen videos in their own Space": the tabs whose page is full screen in a window of
    /// its own (MainWindowController+VideoSpaces).
    var videoSpaceWindows: [UUID: VideoSpaceWindow] = [:]
    /// Whether the sidebar and the shell lay out for full screen, from AppKit's calls and the window's style mask.
    var fullscreenLayout = WindowFullscreenLayout()
    /// The tab whose page (a video) is in element fullscreen.
    var contentFullscreenTab: UUID? { didSet { shell?.contentFullscreenTabID = contentFullscreenTab } }
    /// Esc in a page's full screen while the page holds the keyboard (Arc: "[⎋] again to exit fullscreen").
    var keyboardLockEscape = KeyboardLockEscape()
    /// Esc in the window the user made full screen: a press offers the next, which leaves (#1398).
    var windowFullscreenEscape = WindowFullscreenEscape()
    /// Between AppKit's will- and did-callbacks of entering or leaving full screen: Esc does nothing then (#1398).
    var fullScreenTransitioning = false
    /// Between AppKit's will- and did-callbacks of entering full screen, and whether a way out asked for meanwhile waits
    /// for the end of it (holdsFullScreenToggle).
    var enteringFullScreen = false
    var leavesFullScreenOnceIn = false
    /// From the window starting for the Dock until it has landed again: its shadow is the system's (refreshShadow, #2673).
    var dockTrip = WindowDockTrip()
    /// Cra is putting the window back into full screen (enterSavedFullScreen: a launch, a return from the menu bar, a
    /// new window from a full-screen one, #426): the user didn't just ask, so no toast (#1398).
    var restoringFullScreen = false
    /// A page's notice that came while the window was still going full screen: shown once it is there.
    var pendingNoticeToast: ExclusiveAccessNotice.Toast?
    var lastSidebarVisible = true
    /// The theme the window's root views were made with.
    var shownTheme: SpaceTheme?
    /// Settings ▸ Tabs ▸ "Translucent sidebar" as the window last drew it (#366).
    var shownGlass: Bool?
    var shownLightMaterial: Bool?
    /// macOS's own Dark, which picks an inactive window's grey under the sidebar (#876).
    var shownMacOSDark: Bool?
    /// Settings ▸ General ▸ "Floating sidebar outline" as the panel last drew it (#1277).
    var shownFloatingSidebarOutline: Bool?
    var lastSidebarWidth: CGFloat = 0
    var commandBarOpenedAt = Date.distantPast
    /// What the window shows under the open command bar, as last looked at (closeCommandBarOverAnotherTab).
    var shownUnderCommandBar: CommandBarClosing.Shown?
    /// The extension whose popup was open as the command bar came up over it, taking its focus (#1654).
    var popupUnderCommandBar: String?
    /// The sidebar address the open bar hangs from (#663), nil while it is the centred bar.
    var commandBarAnchor: NSRect?
    /// ⌘L opened Arc's panel over the focused page's developer bar (#663 follow-up).
    var commandBarOverDeveloperBar = false
    /// The empty split pane the open bar is filling (Add Split View): it closes with the bar when nothing is picked (#1226).
    var commandBarEmptyPane: UUID?
    /// The Library button over the page while a download lands with the sidebar hidden (#2320).
    var downloadLanding: DownloadLandingPanel?
    /// The home page (CraCore HomePage), made the first time a card shows it.
    lazy var homePage: HomePageView = makeHomePage()
    /// True once `homePage` has been instantiated, so guards avoid triggering the lazy getter.
    var hasHomePage = false
    /// Whether a card shows the home page now.
    var homeShown = false
    /// In the card while the space in front is locked (syncLockedPage, #929).
    var lockedPage: LockedSpaceView?
    /// The New Tab ⌘T made for the home page, until it gets a page or closes.
    var homeTabID: UUID?
    /// The bar is open in the home page, its field and rows drawn there, not in the middle of the window.
    var commandBarOnHome = false
    /// What the home page's sites were worked out for (space, history size, hidden sites).
    var homeSitesKey = ""
    /// The home page's extras between showings: Today's Tabs' line and how often the page showed (the tip).
    let homeExtrasState = HomeExtrasState()
    /// The tabs (and "none") the home page has played in for: it plays in once each.
    var homeIntroSeen: Set<String> = []
    /// Set while the home page's own box or a key opens its search (not ⌘T).
    var homeSearchFromPage = false
    /// The home page just came in (Cra's first window, a window whose last tab closed): its search opens on the box, caret
    /// blinking, once the window is the one in use (startHomeSearch).
    var homeSearchWaits = false
    /// The home page's extras as last gathered: the space and choices they were for (they gather again on a change).
    var homeExtrasKey = ""
    var commandBarClosingClick = DismissingClick()
    /// The window that took the keys from the bar and closed it (#429); nil when the bar closed itself.
    var commandBarLostKeysTo: CommandBarClosing.KeyHolder?
    /// Cra came forward on another desktop than the open bar's: it takes the keys once its window has them (#1930).
    var commandBarWaitsOnItsDesktop = false
    let toast = ShinyToast()
    /// The page whose protected-video prompt this window last showed (its tab and page key), and
    /// whether the toast still shows it (false once another toast took its place or it was answered).
    private var protectedVideoPrompt: (tab: UUID, key: String)?
    var protectedVideoPromptUp = false
    /// Each live tab's load clock for the loading bar (LoadingIndicator.Clock, #942) and the check when the shown pill
    /// is due to widen.
    var loadingClocks: [UUID: LoadingIndicator.Clock] = [:]
    var loadingBarCheck: ScheduledWork?
    /// releaseHiddenFrames, HiddenFrameRelease.afterPageChange after the last page change.
    var frameReleaseAfterChange: ScheduledWork?
    var commandObserving = false
    /// Closed for good (another window stayed open): it no longer follows the store.
    var isTornDown = false

    var currentBrowser: CraBrowser? { browsers.visibleRuntime?.browser }

    /// The window's extension side panel (chrome.sidePanel; Chrome's, which Arc lacks).
    private(set) lazy var sidePanel = ExtensionSidePanelController(app: app, shell: shell, owner: self)

    /// The side panel's page window joined this window's children: the overlay panels stay above it.
    func sidePanelPageAttached() { raiseOverlayPanels() }

    /// Scenario readout (#2350): whether the extension side panel, the visible tab's page, or another view holds focus.
    var debugSidePanelFocusHolder: String {
        if sidePanel.hasKeyboardFocus { return "side-panel" }
        if let responder = window?.firstResponder as? NSView,
           browsers.visibleRuntime?.pageViews.contains(where: { responder.isDescendant(of: $0) }) == true {
            return "page"
        }
        return "other"
    }

    /// This window's entry in the store (WindowSession): its space, open tabs, frame.
    let windowID: UUID
    /// Pages load in the off-the-record profile; nothing is saved (WindowSession.isIncognito).
    let isIncognito: Bool
    /// The link preview over the page's bottom left (#689).
    private(set) var statusBubble: StatusBubbleView?
    /// The tab whose page reported the link under the pointer: the preview sits over that pane, which in a split need not
    /// be the focused one, and speaks for that tab (#1771).
    private(set) var linkPreviewTabID: UUID?
    /// Arc's Blank Window (#220): a sidebar of its own, "This Window", in the normal profile.
    var isBlank: Bool { store.isBlank(window: windowID) }
    /// Shows only a space of its own (incognito or Blank): no other spaces, no space switching.
    var isStandalone: Bool { isIncognito || isBlank }
    var focusedSpaceID: UUID { store.focusedSpaceID(window: windowID) }
    var focusedSpace: Space { store.focusedSpace(window: windowID) }
    var selectedTabID: UUID? { store.selectedTabID(window: windowID) }
    /// A sidebar tab or a link dragged over the panes (#419).
    private(set) lazy var splitDrop = PageSplitDrop(owner: self)
    private(set) lazy var paneMoveDrag = PaneMoveDrag(owner: self)
    /// The sidebar holds the content area's edge on its side: shown and docked, not floating over the page.
    var sidebarDocked: Bool { sidebarVisible && !shell.floatingSidebar }
    /// How this window presents its sidebar now, from what it shows (CraCore SidebarPresentation).
    var sidebarPresentation: SidebarPresentation {
        SidebarPresentation(sidebarVisible: sidebarVisible, hasSelectedTab: selectedTabID != nil,
                            folderPreviewOpen: FolderPreviewController.shared.isOpen, pageFullscreen: shell.contentFullscreen,
                            homePageFillsWindow: HomePage.fillsEmptyWindow(opens: store.settings.newTabOpens)
                                && !store.isLocked(space: focusedSpaceID),
                            hiddenByToggle: sidebarHiddenInEmptySpace == focusedSpaceID && selectedTabID == nil)
    }
    /// The space whose empty window Toggle Sidebar last hid the sidebar in, until a tab or another space comes to the
    /// front (`refresh` ends it). Never saved: a relaunch holds it open again (#2297).
    var sidebarHiddenInEmptySpace: UUID?
    var selectedTab: SidebarItem? { store.selectedTab(window: windowID) }
    var sidebarVisible: Bool {
        get { store.window(windowID).sidebarVisible }
        set { store.updateWindow(windowID) { $0.sidebarVisible = newValue } }
    }

    /// A new window's size with nothing to go by.
    static let defaultSize = CGSize(width: 1400, height: 880)

    /// `restoring`: a window brought back by a launch, which goes into full screen before anything of it shows if it was
    /// quit there (#1467).
    init(app: AppDelegate, session: WindowSession, restoring: Bool = false) {
        self.app = app
        windowID = session.id
        isIncognito = session.isIncognito
        commandBar = CommandBarController(engine: app.engine, store: app.store)
        let frame = session.frame.map { NSRectFromString($0) } ?? NSRect(origin: .zero, size: Self.defaultSize)
        let window = CraWindow(contentRect: frame,
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
        super.init(window: window)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 640, height: 420)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = "Cra"
        // The initializer can shift a saved global frame onto the current screen.
        // Apply it after construction so a window on another display stays there.
        // A test instance (CRA_TEST_SCREEN) keeps every window on its display.
        if TestScreen.screen != nil {
            if session.frame == nil { window.centerOnTestScreen() } else { window.setFrame(TestScreen.place(frame), display: false) }
        } else if session.frame != nil, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
            window.setFrame(frame, display: false)
        } else {
            window.center()
        }
        window.delegate = self
        sidebarUI.windowID = session.id
        sidebarUI.isIncognito = session.isIncognito

        let store = app.store
        SidebarGlassSetting.shared.isOn = store.settings.translucentSidebar
        SidebarDensitySetting.current = store.settings.tabSize
        let palette = focusedSpace.theme.palette
        let statusBubble = StatusBubbleView(overlay: overlay)
        self.statusBubble = statusBubble
        shell = ShellView(frame: window.contentView!.bounds,
                          background: SpaceBackgroundView(store: store, ui: sidebarUI),
                          sidebar: SidebarView(store: store, ui: sidebarUI, actions: sidebarActions, favicons: app.favicons),
                          toolbar: PaneToolbarView(paneTabID: nil, store: store, ui: sidebarUI, actions: sidebarActions),
                          status: statusBubble,
                          // In a conversation Ask on Page's field only asks: typing doesn't find.
                          find: FindBarView(overlay: overlay, onFind: { [weak self] q, fwd in
                                                guard let self, self.askOnPage.findsWhileTyping else { return }
                                                self.find(q, forward: fwd)
                                            },
                                            onClose: { [weak self] in self?.hideFindBar() }))
        sidebarUI.observeSpaceSwipe { [weak self] in self?.updateSpaceSwipeBackdrop() }
        // ⇧ over a link says "in Peek" only where a Shift-click peeks (browserManagerOpensPeek, #689).
        statusBubble.onScreenChanged = { [weak self] onScreen in
            guard let self, self.shell.statusVisible != onScreen else { return }
            self.shell.statusVisible = onScreen
            self.shell.statusExpanded = self.overlay.statusExpanded
            self.shell.layoutContentChildren()
        }
        statusBubble.peekOnShiftClick = { [weak self] in
            guard let self else { return false }
            return self.app.store.settings.peekOnShiftClick
        }
        // ⌥⇧ says "in a new tab" where "⌥⇧-click opens tab in group" takes the click (BrowserManager, GroupLinkClick).
        statusBubble.optionShiftOpensTab = { [weak self] in
            guard let self, self.app.store.settings.optionShiftClickOpensTabInGroup,
                  let id = self.linkPreviewTabID ?? self.browsers.visibleTabID else { return false }
            return GroupLinkClick.groupSlot(of: id, atTop: self.app.store.settings.newTabsAtTop, item: { self.app.store.item($0) }) != nil
        }
        // The capsule is a dark shade of the focused space's colour, as Arc's (#1771).
        statusBubble.themeColor = { [weak self] in
            guard let self else { return nil }
            return self.app.store.space(self.focusedSpaceID)?.theme.resolved(systemDark: SystemAppearance.shared.isDark).paletteSource
        }
        // A plain click in a frame of a WebKit page loads in the frame (LinkPreview.surface, #1771).
        statusBubble.surface = { [weak self] in
            guard let self, let id = self.linkPreviewTabID ?? self.browsers.visibleTabID else { return .tab }
            let webKit = self.browsers.runtime(for: id)?.browser as? WebKitBrowser
            return LinkPreview.surface(webKit: webKit != nil, inFrame: webKit?.linkInFrame == true)
        }
        // ⌘⌥ says "in a Little Window" where the switch takes that click, as BrowserManager decides (not incognito, #1771).
        statusBubble.optionCommandOpensLittleWindow = { [weak self] in
            guard let self else { return false }
            return self.app.store.settings.littleWindowOnOptionCommandClick && !self.isIncognito
        }
        shell.isIncognito = isIncognito
        shell.sidebarWidth = CGFloat(store.prefs.sidebarWidth)
        shell.sidebarVisible = sidebarVisible
        shell.showToolbar = store.settings.showsBar(above: selectedTabID.flatMap { store.item($0)?.tab?.url })
        shell.autoHideToolbar = store.settings.hidesToolbar(above: selectedTabID.flatMap { store.item($0)?.tab?.url })
        shell.revealToolbarAtOnce = store.settings.revealToolbarAtOnce
        shell.edgeToEdge = store.settings.edgeToEdgeContent
        shell.edgeToEdgeRoundedCorners = store.settings.edgeToEdgeRoundedCorners
        shell.pageMargin = store.settings.pageMargin
        shell.sidebarSide = store.settings.sidebarSide
        lastSidebarVisible = sidebarVisible
        window.trafficLightsHidden = !sidebarVisible
        lastSidebarWidth = CGFloat(store.prefs.sidebarWidth)
        window.contentView = shell
        // Tab (with Full Keyboard Access) goes through the views there are now: toolbars come and go with
        // the cards, and their buttons with the page (ToolbarKeyboard).
        window.autorecalculatesKeyViewLoop = true
        window.backgroundColor = NSColor(palette.gradientColors.first ?? .gray)

        browsers = BrowserManager(store: store, favicons: app.favicons, container: shell.parkingView, clock: app.composition.clock)
        // What extensions set for a tab (chrome.action.setIcon with tabId) went with its page.
        browsers.pageClosed = { ExtensionStore.shared.forgetActionTab($0) }
        browsers.delegate = self
        // A split pane's thumbnail is taken in its place's shape on the split's switcher card (#554).
        browsers.snapshotAspect = { [weak self] id in
            guard let self, let split = self.store.item(id)?.parentID.flatMap(self.store.item), split.isSplit,
                  let pane = split.children.firstIndex(of: id) else { return nil }
            let factors = SplitPaneLayout.normalizedFactors(ids: split.children, stored: split.split?.widthFactors ?? [:])
            return SwitcherSplitLayout.paneAspect(in: TabSwitcherMetrics.thumbnail, widths: split.children.map { factors[$0] ?? 0 }, pane: pane)
        }
        // The pointer stayed on a link: the preview's strip widens to show the whole address.
        overlay.onStatusExpand = { [weak self] in
            guard let self else { return }
            self.shell.statusExpanded = self.overlay.statusExpanded
            self.shell.layoutContentChildren()
            // Over the page of the link, or with no page named the focused one, as positionPageWindows places it.
            if self.linkPreviewTabID == nil { self.positionPageWindows(self.lastPaneFrames) } else { self.placeLinkPreviewPanel() }
        }
        overlay.onFindQueryChange = { [weak self] query in
            guard let self else { return }
            if self.overlay.findVisible, self.askOnPage.findsWhileTyping { self.find(query, forward: true) }
            else { self.browsers.prepareFind(query) }
        }
        browsers.windowID = session.id
        browsers.pageAdopted = { [weak self] tab, previousWindow in
            guard let self, !self.isTornDown else { return }
            let downloads = TidyDownloadsService.shared.transferSources(tab: tab, from: previousWindow, to: self.windowID)
            guard !downloads.isEmpty else { return }
            let previous = self.app.mainWindows.first { $0.windowID == previousWindow }
            self.downloadWatchdog.adopt(downloads, from: previous?.downloadWatchdog)
        }
        browsers.takeRuntimeFromOtherWindow = { [weak self] id in
            guard let self else { return nil }
            for other in self.app.mainWindows where other !== self {
                if let rt = other.browsers.release(id) {
                    // The window it came from keeps the tab selected behind a blurred stand-in.
                    DispatchQueue.main.async { [weak other] in other?.refresh() }
                    return rt
                }
            }
            return nil
        }
        // AppKit asks the view under a press whether it may move the window. In the
        // sidebar's list that is SwiftUI's scroll container, which always says yes,
        // so the window's own flag is what keeps a row press for the row's drag.
        sidebarUI.onPointerOverDraggableChange = { [weak window] over in window?.isMovableByWindowBackground = !over }
        browsers.paneHost = { [weak self] id in self?.shell.card(for: id)?.webArea }
        browsers.pictureInPictureReturning = { [weak self] returning in self?.floatingSidebar?.liftOverPictureInPicture(returning) }
        browsers.windowCloses = { [weak self] in self.map { $0.isTornDown || $0.isPutAway } ?? true }
        browsers.agentKeepsTabsBehind = { MCPServer.shared.keepsPagesTabBehind($0, onScreen: $1) }
        browsers.pageOpensInFront = { [weak app] source in
            guard TabActivationRaise.newTabBringsCraForward(behind: false, appActive: NSApp.isActive,
                                                            openedByAgent: source.map { MCPServer.shared.works(in: $0) } ?? false,
                                                            headless: app?.isHeadless ?? false) else { return }
            NSApp.activate(ignoringOtherApps: true)
        }
        // A drop on a page from another app leaves Cra behind (#1332).
        browsers.pageViewShown = { container in
            guard !PageDropActivation.patched, let page = EmbeddedPages.webContentsView(in: container) else { return }
            PageDropActivation.install(on: page)
        }
        browsers.siteControlsAnchor = { [weak self] id in self?.siteControlsAnchor(for: id) }
        browsers.holdSiteControls = { [weak self] on in (self?.shell.sidebarHost as? SidebarView)?.holdURLFieldAccessories(on) }
        siteControlCenter.onShown = { [weak self] on in (self?.shell.sidebarHost as? SidebarView)?.holdURLFieldAccessoriesForSiteControls(on) }
        shell.dropTarget = splitDrop
        shell.registerForSplitDrops()
        shell.makeToolbar = { [weak self] id in
            guard let self else { return NSView() }
            return PaneToolbarView(paneTabID: id, store: self.store, ui: self.sidebarUI, actions: self.sidebarActions)
        }
        shell.onSidebarShown = { [weak self] in self?.downloadLanding?.close() }
        shell.onPaneResizeBegan = { [weak self] in self?.pageWindowsFollowLive = true }
        // The divider's 50/50 snap (#1417) ticks like a tab reorder does, with the same setting.
        shell.onDividerSnap = { [weak self] in
            guard self?.store.settings.hapticFeedbackOnReorder == true else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        shell.onPaneResizeEnded = { [weak self] factors in
            guard let self else { return }
            self.pageWindowsFollowLive = false
            if let sel = self.selectedTabID, let split = self.store.splitContaining(sel) {
                self.store.setSplitWidthFactors(split.id, factors.mapValues { Double($0) })
            }
        }
        shell.onStacksResizeEnded = { [weak self] stacks in
            guard let self else { return }
            self.pageWindowsFollowLive = false
            if let sel = self.selectedTabID, let split = self.store.splitContaining(sel) {
                self.store.setSplitStacks(split.id, stacks)
            }
        }
        shell.onGridResizeEnded = { [weak self] factors in
            guard let self else { return }
            self.pageWindowsFollowLive = false
            if let sel = self.selectedTabID, let split = self.store.splitContaining(sel) {
                self.store.setSplitGridFactors(split.id, factors)
            }
        }

        // Made once the window is up, so the first ⌘T doesn't wait for it.
        DispatchQueue.main.async { [weak self] in self?.ensureCommandBarPanel() }
        tabSwitcher.onShow = { [weak self] in self?.showTabSwitcherPanel() }
        tabSwitcher.onHide = { [weak self] in self?.hideTabSwitcherPanel() }
        tabSwitcher.onCommit = { [weak self] id in
            guard let self, id != self.selectedTabID else { return }
            let space = self.focusedSpaceID
            self.store.selectTab(id, window: self.windowID)
            // Arc 1.177 shows a switcher pick from another space only as selected (#1526); the setting brings back
            // the keyboard ring Cra drew on it before (issue #12's ring).
            if TabSwitcherRing.rings(changedSpace: self.focusedSpaceID != space,
                                     ringsAcrossSpaces: self.store.settings.tabSwitcherRingsAcrossSpaces) { self.sidebarUI.keyboardFocusID = id }
        }
        tabSwitcher.direction = { [weak app] event in
            guard let app, let press = Shortcut.press(event) else { return nil }
            return TabSwitcherKeys.direction(of: press, shortcuts: { app.bindings.action($0)?.shortcuts ?? [] },
                                             typable: KeyboardLayoutCharacters.types)
        }
        tabSwitcher.closes = { [weak app] event, hold in
            guard let app, let press = Shortcut.press(event) else { return false }
            return TabSwitcherKeys.closes(press, hold: hold.rawValue, chords: app.bindings.action("closeTab")?.shortcuts ?? [],
                                          typable: KeyboardLayoutCharacters.types)
        }
        tabSwitcher.onClose = { [weak self] in self?.closeSwitcherCard($0) }

        wireActions()
        // Arc's drag of the sidebar's edge (#287, SidebarResize): the edge stays under the pointer,
        // a slow drag snaps to 228 pt with a haptic tick, and the sidebar hides under 82 pt and
        // comes back at 164 if the drag returns before letting go.
        shell.resizeHandle.onBegin = { [weak self] in
            guard let self else { return }
            sidebarResize = SidebarResize(startWidth: Double(shell.sidebarWidth))
            hiddenByResize = false
            // Responsive tab titles hold in this window until the drag ends, then each of its rows changes once
            // (ResponsiveTitleBoard).
            ResponsiveTitles.sharedIfInitialized?.resizeBegan(window)
        }
        shell.resizeHandle.onResize = { [weak self] translation, speed in
            guard let self, var resize = sidebarResize else { return }
            let wasSnapped = resize.isSnapped
            let outcome = resize.update(translation: Double(translation), speed: Double(speed))
            sidebarResize = resize
            switch outcome {
            case .hidden where !shell.floatingSidebar:
                // Hidden this way, it keeps the width the drag started from (Arc: ⌘S brings back
                // a 200 pt sidebar dragged shut from 200).
                shell.sidebarWidth = CGFloat(resize.startWidth)
                if sidebarVisible {
                    store.chooseSidebar(visible: false, window: windowID)
                    hiddenByResize = true
                }
            case .hidden:
                shell.sidebarWidth = CGFloat(SidebarWidth.minimum)
            case .width(let w):
                shell.sidebarWidth = CGFloat(w)
                if hiddenByResize {
                    hiddenByResize = false
                    store.chooseSidebar(visible: true, window: windowID)
                }
            }
            shell.layoutSubtreeIfNeeded()
            if resize.isSnapped, !wasSnapped {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        shell.resizeHandle.onEnd = { [weak self] in
            guard let self else { return }
            sidebarResize = nil
            // The first time a drag hides the sidebar, Arc's tip says how to get it back
            // (hasHiddenSidebarWithGesture: once, never again).
            if hiddenByResize, !UserDefaults.standard.bool(forKey: Self.hiddenSidebarByDragKey) {
                UserDefaults.standard.set(true, forKey: Self.hiddenSidebarByDragKey)
                let keys = KeyBindingRegistry.shared.action("toggleSidebar")?.primary?.display ?? "⌘S"
                showToast(L10n.tr("You can use"), keyCap: (keys, L10n.tr("to easily show and hide your Sidebar!")))
            }
            hiddenByResize = false
            store.prefs.sidebarWidth = Double(shell.sidebarWidth)
            lastSidebarWidth = shell.sidebarWidth
            ResponsiveTitles.sharedIfInitialized?.resizeEnded(window)
        }
        // Arc: a double click on the edge gives the sidebar its default width, 228 pt (#819).
        shell.resizeHandle.onDoubleClick = { [weak self] in
            guard let self, sidebarResize == nil else { return }
            let width = CGFloat(SidebarResize.doubleClickWidth)
            ResponsiveTitles.sharedIfInitialized?.resizeBegan(window)
            shell.sidebarWidth = width
            shell.layoutSubtreeIfNeeded()
            ResponsiveTitles.sharedIfInitialized?.resizeEnded(window)
            store.prefs.sidebarWidth = Double(width)
            lastSidebarWidth = width
            CraLog.note("sidebar edge double click: \(Int(width)) pt")
        }
        shell.onEdgeHover = { [weak self] inStrip in
            if inStrip { self?.floatingSidebar?.edgeHovered() } else { self?.floatingSidebar?.edgeLeft() }
        }

        installSwipeMonitor()
        installChildClickMonitor()
        observePressesThatClose()
        installFloatingSidebar()
        observeStore()
        // Before the first refresh: the open tab's page window, ordered in as a child of this one, takes it on screen with
        // it, windowed, ahead of the launch's showWindow (#1467).
        if restoring { _ = enterFullScreenBeforeShowing() }
        refresh()
        shell.onDevToolsFrame = { [weak self] rect in
            guard let self, let id = self.browsers.visibleTabID else { return }
            self.positionDevToolsWindow(rect, tab: id)
        }
        shell.onPaneFrames = { [weak self] frames in self?.positionPageWindows(frames) }
        // The find bar hangs under the floating toolbar and keeps it while the pointer is on it.
        shell.onFloatingToolbarChange = { [weak self] animated in self?.refitFindPanel(followingToolbar: animated) }
        shell.toolbarFollowers = { [weak self] in
            guard let self, let find = findPanel, overlay.findVisible else { return [] }
            return [find]
        }
        shell.libraryOpenedFromHidden = { [weak self] in self?.sidebarUI.libraryOpenedFromHidden == true }
        // Only an embedded page is cut off by the window; one in its own window would show past it.
        shell.pageBesideLibrary = { [weak self] in
            guard let self, EmbeddedPages.isEnabled, sidebarUI.libraryPage != nil || sidebarUI.libraryReveal != nil else { return nil }
            let width = CGFloat(store.prefs.sidebarWidth), swiping = sidebarUI.libraryReveal != nil
            if let pin = libraryPinStart {
                let progress = 1 - pin.remaining(at: sidebarUI.libraryReveal ?? pin.reveal)
                let inset = shell.cardInset
                return .init(tabSidebar: inset + (width - inset) * progress, swiping: swiping)
            }
            return .init(tabSidebar: sidebarUI.libraryOpenedFromHidden ? nil : width, swiping: swiping)
        }
        shell.onAnimatePaneFrames = { [weak self] frames, d, timing in self?.animatePageWindows(to: frames, duration: d, timing: timing) }
        // A Peek keeps to the page area while the sidebar slides in or out under it (#402).
        shell.onSidebarSlideFrame = { [weak self] in self?.peeks.filter { !$0.isParked }.forEach { $0.repositionPeek() } }
        observers.observe(NSApplication.didBecomeActiveNotification) { [weak self] _ in
            MainActor.assumeIsolated { self?.commandBarCraCameBack() }
            Task { @MainActor in self?.refreshMaterialActive(); self?.sidebarUI.appActive = true }
        }
        observers.observe(NSApplication.didResignActiveNotification) { [weak self] _ in
            MainActor.assumeIsolated { self?.commandBarCraLeft() }
            Task { @MainActor in
                self?.refreshMaterialActive()
                self?.sidebarUI.appActive = false
                if let self { LinkSummaryPreviewController.shared.stop(windowID: self.windowID) }
            }
        }
        shell.activeAppearance.onChange = { [weak self] in self?.refreshMaterialActive() }
        shell.onWindowActiveChange = { [weak self] in
            guard let self else { return }
            self.sidebarUI.windowActive = self.shell.windowActive
            self.floatingSidebar?.refreshBackdrop()
            // The system's shadow is smaller round a window not in use; so is the drawn one.
            self.refreshShadow()
        }
        shell.onOpacityChange = { [weak self] in self?.refreshShadow() }
        // However the window is ordered (in front, out, put away, AppleScript's visible), its drawn shadow goes with it,
        // as it is no longer attached to it (#1693).
        (window as? CraWindow)?.onOrdered = { [weak self] in self?.drawnShadow?.place() }
        observers.observe(DownloadHistory.hidRow) { [weak self] note in
            guard let row = note.object as? DownloadHistory.Listed else { return }
            MainActor.assumeIsolated { self?.takeBinIfHidden(row) }
        }
        // Any window: key and main move between this window, its page windows and other windows.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didBecomeMainNotification,
                     NSWindow.didResignMainNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                     ExtensionPopupWindow.shownChanged] {
            observers.observe(name) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMaterialActive() }
            }
        }
    }

    /// The sidebar's material follows this window's active state, as AppKit's does for Arc's sidebar
    /// (SidebarBackdrop.windowActive, GitHub #156). Going inactive waits one turn of the run loop: key
    /// moving between this window and one of its page windows resigns one before the other takes it,
    /// and the sidebar must not flash its flat fill in between.
    func refreshMaterialActive() {
        if materialActiveNow() { shell.windowActive = true; return }
        guard shell.windowActive else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.materialActiveNow() else { return }
            self.shell.windowActive = false
        }
    }

    private func materialActiveNow() -> Bool {
        guard let window, !isTornDown else { return false }
        func holds(_ w: NSWindow?) -> Bool {
            var w = w
            while let x = w { if x === window { return true }; w = x.parent }
            return false
        }
        return SidebarBackdrop.windowActive(appActive: NSApp.isActive, miniaturized: window.isMiniaturized,
                                            holdsKeyOrMain: holds(NSApp.keyWindow) || holds(NSApp.mainWindow),
                                            activeAppearance: shell.activeAppearance.isActive ?? false,
                                            extensionPopupHoldsKeys: ExtensionPopupWindow.holdsKeys(over: window))
    }

    required init?(coder: NSCoder) { fatalError() }

    var offScreenTimer: Timer?
    /// A see-through window's shadow, drawn once under it (refreshShadow).
    var drawnShadow: DrawnWindowShadow?
    /// The light line inside the window's edge while the system's shadow is off (refreshShadow, #1881).
    var windowRim: WindowRimLayer?

    var offScreenWait = WindowCoverage.OffScreenWait()

    /// The looks after the window lost key (#1043).
    var coverageRecheck = WindowCoverage.Recheck()

    var coverageRecheckWork: DispatchWorkItem?

    /// The windows over this one that it was used through (WindowCoverage.Snapshot.usedThrough), by number: they are clear.
    var clearWindowsOver: Set<Int> = []
    var usedThroughWork: DispatchWorkItem?

    var debugCover: NSWindow?
    /// `cra://debug?coverWindow=clear`.
    var debugClearCover: NSWindow?

    /// Scenarios (cra://debug?mainOtherSpace=1): this window counts as on a Space that isn't in front, as a full-screen
    /// window is from another desktop; a test copy can't switch Spaces (#1459).
    var debugOffActiveSpace = false
    /// Scenarios (cra://debug?mainOtherSpace=unlisted): the window server's list of windows on screen leaves this one out.
    var debugUnlisted = false

    /// On screen on a desktop (Mission Control Space) some display is showing, not one the user has left (#1930).
    var isOnShowingDesktop: Bool { window.map { $0.isVisible && $0.isOnActiveSpace } == true && !debugOffActiveSpace }

    /// Where `cra://debug?coverWindow=park` took the window from.
    var debugParkedFrame: NSRect?

    /// How the window last went out of sight, for what brings its video home (WindowCoverage.Leaving).
    var leaving: WindowCoverage.Leaving?

    var frameSaveWork: DispatchWorkItem?

    /// Asked to close in full screen, the window is on its way out of it (#1238).
    var leavingFullScreenToClose = false

    /// ⌘Q put Cra in the menu bar (#231): the window is out of sight and its pages are closed, as
    /// on a quit; the tabs stay. No page opens until `bringBack`.
    var isPutAway = false

    var fullScreenExit: NSObjectProtocol?

    var afterFullScreen: (() -> Void)?

    /// Cra's own way into full screen, one at a time (#1289).
    var fullScreenEntry = FullScreenEntry()

    /// Arc's floating sidebar lives in its own panel above the page windows (see FloatingSidebarController).
    var floatingSidebar: FloatingSidebarController?

    /// Arc fades the page under a Peek to 28 % over the window's background, its sidebar as it is;
    /// Cra also draws it back a little unless it fills the window edge to edge (PR #221).
    /// `PeekVeil` says which Peek it is veiled for, so a Peek that ended early never veils it and
    /// one whose close already fades it back doesn't snap that fade.
    var peekVeil = PeekVeil()

    /// The pills of the tabs an agent works in here (AgentPill, Discussion #1123): its face, what it does there, Take
    /// Over (⌘.), drawn over that tab's page only while the tab is on screen. Made at the agent's first step in a tab, and
    /// gone when its time is up, Take Over or its ×.
    var agentPills: [UUID: AgentPill] = [:]

    /// The soft glow at the edges of the page an agent controls (Settings ▸ AI ▸ Agents, off by default), made the first
    /// time it shows, so with its switch off nothing is added to the window.
    var agentGlow: AgentGlow?

    /// The background-tab toasts this window showed, for cra.log (scenario background-tab-toast).
    var backgroundTabToasts = 0

    /// The tabs the toast up now announced, oldest first: a click opens the newest (BackgroundTabToast.clickOpens).
    var announcedBackgroundTabs: [UUID] = []

    /// The Safari engine notice of this window (SafariEngineNotice): its words hang under the compass in the address
    /// field on the first visit to a service, then fold into it. A toast of its own, so the window's other toasts at the
    /// page's top right neither replace it nor go with it.
    let engineNotice = ShinyToast()
    var engineNoticeState = SafariEngineNotice()
    /// The notice's wait before it shows, then its fold.
    var engineNoticeWork: ScheduledWork?

    /// The link status bubble's panel, over the focused page's bottom left and always
    /// click-through: a click on a link under the bubble goes to the page. Anything clickable over
    /// the page gets its own panel just its size (the find bar). Only the bubble's strip, not
    /// the page: screenshot apps take the front window under the pointer, and a page-sized clear
    /// panel made every shot of the page blank white (#346).
    var overlayPanel: NSPanel?

    var findPanel: FindBarPanel?

    /// The tab selected when the find bar opened.
    var findTabID: UUID?

    /// The find bar went away because that tab was switched away from, and comes back with it.
    var findParked = false
    /// ChildWindowRaise (#1774): the panels wait to go back on top until the window is on the Space in front again.
    var overlayRaiseWaits = false

    /// ⌘F waiting for the page's selection (FindCommand.selectionWait); a newer ⌘F replaces it.
    var findSelectionWait: ScheduledWork?
    var findScheduler: Scheduler = LiveScheduler.shared

    /// The space whose pages the last refresh put on screen: a refresh for another space is a space switch (#703).
    var pagesShownForSpace: UUID?

    /// The focused page's screen rect the find panel was last placed on.
    var lastFindPage: NSRect?

    /// Arc Max's Ask on Page: with the setting on, the find bar's panel shows this card instead (#393).
    private(set) lazy var askOnPage: AskOnPageController = {
        let service = AskOnPageService(browsers: browsers, settingsStore: store, enabled: { [weak self] in self?.store.settings.askOnPage == true },
                                       clock: app.composition.clock)
        let c = AskOnPageController(overlay: overlay, service: service)
        c.onFind = { [weak self] q, forward in self?.find(q, forward: forward) }
        c.onClose = { [weak self] in self?.hideFindBar() }
        c.canAskFromFind = { [weak self] query, forward in
            self?.browsers.canAskFind(query: query, enabled: true, forward: forward) ?? false
        }
        c.onResize = { [weak self] in self?.refitFindPanel() }
        return c
    }()

    /// The focused pane's ring while its page is in a window of its own (DevTools docked in it):
    /// that window covers the card, and the card's ring with it (GitHub #178).
    var ringPanel: NSPanel?

    /// Page area per visible tab, window coordinates (one entry per pane).
    var lastPaneFrames: [UUID: NSRect] = [:]

    /// While a divider is dragged the page windows follow every mouse move.
    var pageWindowsFollowLive = false

    /// Page windows drawing once, hidden, so their last frame lets go of an evicted page (#195).
    var releasingFrames: Set<UUID> = []

    var pageInsetsReadouts = 0

    /// The tab whose embedded page should take keyboard focus once it is in its card.
    var embedFocusTab: UUID?

    var devToolsTreeDumps = 0

    /// The Peek closed last over this window and the tab it came from: Arc's ⇧⌘T brings it back
    /// when nothing was archived after it.
    var closedPeek: ReopenClosedTab.ClosedPeek?

    var libraryPinStart: LibrarySwipe.PinStart?

    /// The drag of the sidebar's edge in progress (#287), and whether it has hidden the sidebar.
    private var sidebarResize: SidebarResize?

    private var hiddenByResize = false

    /// The press that left the Library from beside it, kept from the page with its drags and release (LibraryClickBeside).
    var libraryClickKept = LibraryClickBeside.Kept()

    /// The time of the latest press that closed another window or a popover. A panel that closes on a press outside it
    /// (Edit Theme Color… over the page beside the Library's Spaces page) does so in an event monitor, and AppKit runs
    /// every monitor before the window gets the press, so the panel is gone by the time `keepsClickBesideLibrary` asks.
    var pressClosedOverlayAt: TimeInterval?

    /// Until when the floating sidebar stays out for an extension's popup it asked for: Chrome shows the
    /// popup a moment after the click (up to the 3 s ExtensionActions waits), and the pointer, over the
    /// Site Control Center that just closed, would send the sidebar away meanwhile (#531).
    var floatingSidebarPopupHold: Date?

    /// The Library on its way in under a floating sidebar: a view of its own in the window until it
    /// lands, when the sidebar takes it over, docked.
    var hiddenLibrary: (view: LibraryView, page: LibraryPage, width: CGFloat, reveal: CGFloat)?

    /// A swipe out of the Library that ended on a hidden sidebar, or one a drag sent the Library back from: the rest
    /// of it pages nothing.
    var swipeSpent = false
    /// Whether the swipe may go on past the spaces.
    var swipeEnds = SidebarSwipeEnds()

    /// When the "+"'s ring became full, while it is.
    var newSpaceFullSince: CFTimeInterval?

    /// The space the page was opened on: it wears the draft's theme while the page is up, the way a
    /// space wears the theme its editor is trying, so the sidebar, the window and the page show it.
    var creationOrigin: UUID?

    var creationDone: ((UUID) -> Void)?

    /// The Create Space pressed on the page that is up, while its animation plays: only the end of that
    /// press's animation makes the space, and leaving the page makes it at once.
    var creationCommit: UUID?

    // A swipe back on the page (SpaceCreationSwipe).
    var creationSwiping = false

    /// When ⌃Space slid the hidden sidebar out, while that reveal still holds it (#1094).
    var floatingRevealedAt: Date?

    /// ⌃Space slid the hidden sidebar out and it hasn't gone back since: Esc or a click outside it sends it back (#1094).
    var floatingOpenedByKey = false

    /// What had the keys when ⌃Space's ring took them (SidebarKeyRing, #1387): Esc gives them back.
    weak var keyRingResponder: NSResponder?

    /// An MCP agent's pill at the bottom of the page (AgentPill): its face, what it does, Take Over (⌘.).
    lazy var windowAgentPill: AgentPill = {
        let pill = AgentPill()
        pill.onGone = { [weak self] tookOver in
            self?.agentGlow?.hide(why: tookOver ? "at once on Take Over" : "the pill went", tookOver: tookOver)
        }
        return pill
    }()

    /// The agents' steps in this window's tabs and the one the pill shows (MCPAgentPresence.PillTabs), and the tabs
    /// in front at the pill's last look (followAgentPill); nil until an agent first acts here, so a window no agent
    /// used never makes its pill.
    var agentPillTabs = MCPAgentPresence.PillTabs<AgentPillWords>()

    var agentPillShown: [UUID]?

    /// An agent's call is about to change the tabs in front (MCPServer: tab_close, tab_show, tab_open with select): the
    /// next refresh's change is the agent's own, not the user's, and the pill's new words wait for its hold.
    var agentMovesTheFront = false

    /// The order the agent tabs got their pills, for readouts.
    var agentPillOrder: [UUID] = []

    /// The tab the agent acted in last (a pill's `tab`): one pill per window, first in line for the glow
    /// (agentGlowTarget()); a pill per page, a step there brightens the glow.
    var agentGlowTab: UUID?

    /// A pill per page: the agent tab whose page the glow is on now.
    var agentGlowShownTab: UUID?

    /// The agent's cursor over each tab it acts in (AgentCursor), made on its first move.
    var agentCursors: [UUID: AgentCursor] = [:]

    var captureOverlay: CaptureOverlay?

    var captureRequest: (id: UUID, window: NSWindow)?

    /// ⌘E slid the hidden sidebar out and the Site Control Center opens from it once it is there (#995).
    var siteControlsComing = false

    let siteControlCenter = SiteControlCenterPopover()

    let developerExtensions = DeveloperExtensionsPopover()

    let translatePopover = TranslatePopover()

    let notifyMePopover = NotifyMePopover()

    /// The space and tab the Site Control Center was opened on.
    var siteControlCenterOrigin: SiteControlCenterOrigin?

    /// The card with Zap's shelf under it.
    weak var zapCard: PaneCardView?

    lazy var boostTools = makeBoostTools()

    // MARK: Wiring

    private func anotherWindowOwnsPage(_ id: UUID) -> Bool {
        app.mainWindows.contains { $0 !== self && $0.browsers?.runtime(for: id) != nil }
    }

    private func wireActions() {
        sidebarActions.titleBarDoubleClick = { [weak self] in (self?.window as? CraWindow)?.performTitleDoubleClickAction() }
        sidebarActions.openCommandBar = { [weak self] mode in
            // A click on the address field while it shows a Peek edits the Peek's address, as ⌘L there does (#648).
            if mode == .editURL, let peek = self?.sidebarPeek { peek.openCommandBar() } else { self?.openCommandBar(mode) }
        }
        sidebarActions.newTabInGroup = { [weak self] group in self?.openCommandBar(.newTab, group: group) }
        sidebarActions.openAddressPanel = { [weak self] mode in
            if mode == .editURL, let peek = self?.sidebarPeek { peek.openCommandBar() } else { self?.openCommandBar(mode, fromSidebarAddress: true) }
        }
        sidebarActions.closeTab = { [weak self] id in self?.closeTab(id, asking: true) }
        sidebarActions.closeTabAsCommandW = { [weak self] id in self?.closeTab(id, asking: true, commandW: true) }
        sidebarActions.closeTabFromItsMenu = { [weak self] id in self?.closeTab(id, fromItsMenu: true, asking: true) }
        sidebarActions.archiveTab = { [weak self] id in self?.archiveTabAsking(id) }
        sidebarActions.clearToday = { [weak self] space in self?.clearToday(space, fromSidebar: true) }
        sidebarActions.closeGroup = { [weak self] id, closing in self?.closeGroupAsking(id, closing: closing) }
        sidebarActions.moveBlankWindow = { [weak self] space in
            guard let self else { return }
            let tabs = self.store.space(self.focusedSpaceID).map { self.store.children(of: $0.todayContainerID).map(\.id) } ?? []
            ProfileMoveDialog.ask(tabs, toSpace: space, in: self.store, over: self.window) {
                self.app.moveBlankWindow(self, toSpace: space)
            }
        }
        sidebarActions.tearOffTab = { [weak self] id, point in
            guard let self else { return }
            self.app.tearOffTab(id, at: point, from: self)
        }
        // The sidebar's ← → ↻ act on the Peek its address field shows (#648), else on the tab.
        // The click made this window key: the keys go back to the Peek, so ⌘[ and ⌘R carry on there.
        // ⌘-click opens the page that way in a new tab instead (#797).
        sidebarActions.goBack = { [weak self] in
            guard let self else { return }
            guard let peek = self.sidebarPeek else { self.commandClicked ? self.openHistoryInNewTab(.back) : self.goBack(); return }
            peek.goBack()
            peek.focusPage()
        }
        sidebarActions.goForward = { [weak self] in
            guard let self else { return }
            guard let peek = self.sidebarPeek else {
                if self.commandClicked { self.openHistoryInNewTab(.forward) } else { self.currentBrowser?.goForward() }
                return
            }
            peek.browser?.goForward()
            peek.focusPage()
        }
        sidebarActions.showBackForwardMenu = { [weak self] tab, direction, anchor in
            self?.showBackForwardMenu(tab: tab, direction: direction, anchor: anchor)
        }
        sidebarActions.reload = { [weak self] in
            let peek = self?.sidebarPeek
            // A ⌘-click or a middle click duplicates the tab instead (#1149); not a Peek's page, which has no tab of its own.
            if peek == nil, let self, self.currentBrowser?.showsPageLoading == false,
               self.duplicateIfReloadClickAsks(self.browsers.visibleTabID) { return }
            guard let b = peek?.browser ?? self?.currentBrowser else { return }
            b.showsPageLoading ? b.stopLoading() : b.reload()
            peek?.focusPage()
        }
        // A new space is made in the sidebar (Arc's Create a Space page).
        sidebarActions.newSpace = { [weak self] in self?.beginSpaceCreation() }
        sidebarActions.cancelSpaceCreation = { [weak self] in self?.cancelSpaceCreation() }
        sidebarActions.leaveSpaceCreation = { [weak self] in self?.leaveSpaceCreation() }
        sidebarActions.commitSpaceCreation = { [weak self] in self?.commitSpaceCreation() }
        sidebarActions.chooseCreationTheme = { [weak self] row in self?.showCreationThemeEditor(beside: row) }
        sidebarActions.newProfileForCreation = { [weak self] in
            guard let self, let window = self.window else { return }
            self.showNewProfileDialog(over: window)
        }
        sidebarActions.closeCreationPanels = { [weak self] in self?.closeCreationPanels() }
        sidebarActions.newSpaceWith = { [weak self] ids in
            self?.beginSpaceCreation { space in
                guard let self else { return }
                ProfileMoveDialog.ask(ids, toSpace: space, in: self.store, over: self.window) {
                    for id in PickedTabsMenu.moveOrder(ids.map { ($0, self.store.isPinned($0)) }) {
                        self.store.moveTab(id, toSpace: space, window: self.windowID)
                    }
                    self.sidebarUI.clearPicks()
                }
            }
        }
        sidebarActions.changeSpaceIcon = { [weak self] s, anchor in self?.showSpaceIconPicker(space: s, anchor: anchor) }
        sidebarActions.renameSpace = { [weak self] s in self?.showRenameSpaceDialog(space: s) }
        sidebarActions.editSpaceTheme = { [weak self] s in self?.showSpaceStyleEditor(space: s) }
        sidebarActions.editSpaceThemeBeside = { [weak self] s, card, brush in self?.showSpaceStyleEditor(space: s, beside: card, opener: brush) }
        sidebarActions.pageEngine = { [weak self] id in
            guard let self, let tab = store.item(id)?.tab else { return nil }
            let runtime = browsers.runtime(for: id)
            let url = runtime?.browser.currentURL ?? tab.url
            guard PageEngineOverrides.allows(url), runtime?.movingToWebKit != true,
                  !(runtime?.browser is NativePage), !anotherWindowOwnsPage(id) else { return nil }
            let current = runtime.map { PageEngines.engine(of: $0.browser) } ?? PageEngines.engine(for: url, tab: id)
            return (current, { [weak self] engine in
                guard let self, !self.anotherWindowOwnsPage(id) else { return }
                self.browsers.choosePageEngine(engine, for: id, at: url)
            })
        }
        sidebarActions.newProfile = { [weak self] id in self?.showNewProfileDialog(forSpace: id) }
        sidebarActions.manageSpaces = { [weak self] in self?.showManageSpaces() }
        sidebarActions.lockSpace = { [weak self] s in self?.app.lockSpace(s, over: self?.window) }
        sidebarActions.unlockSpace = { [weak self] id in self?.app.unlockSpace(id) }
        sidebarActions.removeSpaceLock = { [weak self] id in self?.app.removeSpaceLock(id) }
        sidebarActions.deleteSpace = { [weak self] s in self?.app.confirmDeleteSpace(s, in: self?.window) }
        sidebarActions.toggleSidebar = { [weak self] in self?.toggleSidebar() }
        sidebarActions.toggleLibrary = { [weak self] in
            guard let self else { return }
            // The Library button with a download over it opens Downloads, as Arc's indicator does (#1172).
            if self.sidebarUI.libraryPage == nil {
                self.sidebarUI.lastLibraryPage = DownloadBin.page(binShown: self.sidebarUI.recentDownload != nil, last: self.sidebarUI.lastLibraryPage)
            }
            self.toggleLibrary()
        }
        sidebarActions.showLibrary = { [weak self] page in self?.showLibrary(page) }
        sidebarActions.closeLibrary = { [weak self] in self?.leaveLibrary() }
        sidebarActions.openBoost = { [weak self] boost in self?.openBoostInPeek(boost) }
        sidebarActions.shareCra = { [weak self] in self?.showShareCra() }
        // Library ▸ Archived Tabs' row: its page over the Library, the tab still archived, as in Arc (#2320).
        sidebarActions.previewArchived = { [weak self] archived in
            guard let self else { return }
            if let url = archived.previewURL { self.app.openPeek(url: url, over: self, fromLibrary: true) } else { self.sidebarActions.restoreArchived(archived.id) }
        }
        // Library ▸ Archived Tabs' Restore (the row's arrow and its menu): Arc 1.176 leaves the Library up, and its toast says
        // where the tab went and shows it when clicked.
        sidebarActions.restoreArchived = { [weak self] id in
            guard let self else { return }
            // Air Traffic Control names the place first, as in Arc (#2320).
            let route = self.app.routeArchived(id)
            guard !route.opened, let tab = self.store.restoreArchived(id, select: false, into: route.space) else { return }
            self.toastRestoredTab(tab.id)
        }
        sidebarActions.resetPinnedTab = { [weak self] id in self?.resetPinnedTab(id) }
        sidebarActions.dropPeeks = { [weak self] id in self?.dropPeeks(from: id) }
        sidebarActions.shareTabInstead = { [weak self] id in self?.shareTabInstead(id) }
        sidebarActions.separatePinnedTab = { [weak self] id in self?.separatePinnedTab(id) }
        sidebarActions.separateFavorite = { [weak self] id in self?.separateFavorite(id) }
        sidebarActions.editPinnedURL = { [weak self] id in self?.editPinnedURL(id) }
        sidebarActions.showToast = { [weak self] text in self?.showToast(text) }
        sidebarActions.openURL = { [weak self] url in
            guard let self else { return }
            self.store.createTab(url: url, window: self.windowID)
        }
        sidebarActions.loadTyped = { [weak self] typed in
            guard let self else { return }
            let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            self.loadInSelectedTab(self.isAddress(t) ? SuggestionEngine.urlFromInput(t) : self.commandBar.engine.searchURL(t))
        }
        sidebarActions.commitAddress = { [weak self] typed in
            guard let self else { return }
            // Edited in place while the field shows a Peek: the Peek loads it (#648).
            if let peek = self.sidebarPeek {
                if case .load(let url) = SidebarAddressEdit.commit(typed: typed, currentURL: peek.currentURL, pinned: false,
                                                                   typedHosts: self.store.typedHosts(profile: self.typingProfile),
                                                                   searchURL: self.commandBar.engine.searchURL) {
                    peek.navigate(url)
                }
                return
            }
            guard let id = self.selectedTabID else { return }
            self.commitAddress(typed, in: id)
        }
        sidebarActions.commitTabAddress = { [weak self] id, typed in self?.commitAddress(typed, in: id) }
        sidebarActions.openTyped = { [weak self] typed in
            guard let self else { return }
            let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            self.store.createTab(url: self.isAddress(t) ? SuggestionEngine.urlFromInput(t) : self.commandBar.engine.searchURL(t), window: self.windowID,
                                 fresh: true)
        }
        sidebarActions.focusPane = { [weak self] id in
            guard let self, self.selectedTabID != id else { return }
            self.store.selectTab(id, window: windowID)
        }
        sidebarActions.toggleReader = { [weak self] id in self?.toggleReader(id) }
        sidebarActions.closePane = { [weak self] id in self?.closeSplitPane(id) }
        sidebarActions.separatePane = { [weak self] id in self?.separatePane(id) }
        sidebarActions.applySplitLayout = { [weak self] preset, id in self?.applySplitLayout(preset, main: id) }
        sidebarActions.swapPanes = { [weak self] a, b in self?.swapSplitPanes(a, b) }
        sidebarActions.movePane = { [weak self] id, point in self?.paneMoveDrag.move(id, toScreen: point) }
        sidebarActions.beginPaneMove = { [weak self] in self?.paneMoveDrag.begin() }
        sidebarActions.endPaneMove = { [weak self] in self?.paneMoveDrag.end() }
        sidebarActions.refreshIgnoresCache = { [weak self] in
            guard let self, let url = self.selectedTabID.flatMap({ self.store.item($0)?.tab?.url }) else { return false }
            return self.store.settings.refreshesIgnoringCache(url: url)
        }
        sidebarActions.setRefreshIgnoresCache = { [weak self] on in
            guard let self, let url = self.selectedTabID.flatMap({ self.store.item($0)?.tab?.url }) else { return }
            self.store.settings.setRefreshIgnoresCache(on, url: url)
        }
        sidebarActions.paneNavigate = { [weak self] id, what in
            guard let self else { return }
            if self.selectedTabID != id { self.store.selectTab(id, window: windowID) }
            guard let b = self.browsers.runtime(for: id)?.browser else { return }
            switch what {
            case "goBack": self.commandClicked ? self.openHistoryInNewTab(.back, from: id) : self.goBack(id)
            case "goForward": self.commandClicked ? self.openHistoryInNewTab(.forward, from: id) : b.goForward()
            case "reload":
                if b.showsPageLoading { b.stopLoading() } else if self.duplicateIfReloadClickAsks(id) {} else if self.store.settings.refreshesIgnoringCache(url: b.currentURL) { b.reloadIgnoringCache() } else { b.reload() }
            default: break
            }
        }
        sidebarActions.editDeveloperAddress = { [weak self] text, caret in
            guard let self else { return }
            self.openCommandBar(.editURL)
            guard self.commandBar.isOpen, self.commandBarOverDeveloperBar else { return }
            self.commandBar.typeIn(text, caret: caret)
        }
        sidebarActions.editPaneURL = { [weak self] id in
            guard let self else { return }
            if self.selectedTabID != id { self.store.selectTab(id, window: windowID) }
            self.openCommandBar(.editURL)
        }
        // Toolbar buttons are ~34 pt wide and the click lands near the middle: the popup's
        // right edge lines up with the button's (Chrome anchors popups that way).
        sidebarActions.runExtension = { [weak self] id in
            guard let self else { return }
            let button = Self.extensionButtonUnderPointer()
            // A pin in the sidebar's grid (toolbar hidden) hangs its popup under its own button; one in
            // a bar above the page (the toolbar, a split pane's, the developer bar) under that bar.
            let inBar = button.map { self.isInPaneBar($0) } ?? false
            // A pin in the address field while it shows a Peek runs on the Peek's page, its popup under the pin (#1891).
            if !inBar, let peek = self.sidebarPeek {
                return peek.runExtension(id, hangingFrom: NSPoint(x: button?.maxX ?? NSEvent.mouseLocation.x + 17,
                                                                 y: button?.minY ?? NSEvent.mouseLocation.y - 14))
            }
            self.runExtensionAction(id, buttonRightX: button?.maxX ?? NSEvent.mouseLocation.x + 17,
                                    buttonBottomY: inBar ? self.toolbarBottomOnScreen()?.y
                                        : self.store.settings.showToolbar == false ? button?.minY : nil,
                                    triggerFrame: button)
        }
        sidebarActions.showExtensionsMenu = { [weak self] in self?.showToolbarExtensionsMenu() }
        sidebarActions.showTranslate = { [weak self] id, anchor in self?.showTranslate(id, from: anchor) }
        sidebarActions.showBlockedPopups = { [weak self] id, anchor in self?.showBlockedPopups(id, from: anchor) }
        // A press on the sidebar's empty space closes the Site Control Center itself (#1514): reported as staying open
        // on macOS 27, where only a click on the page closed it; AppKit's transient close did it on 26.
        sidebarActions.pressEmptySpace = { [weak self] in
            guard let self, self.siteControlCenter.isShown else { return }
            CraLog.note("site controls closed by a press on the sidebar's empty space")
            self.siteControlCenter.close()
        }
        sidebarActions.paneRunExtension = { [weak self] pane, id in
            guard let self else { return }
            self.focusPaneNow(pane)
            self.sidebarActions.runExtension(id)
        }
        sidebarActions.showDeveloperExtensions = { [weak self] pane, anchor in
            if let pane { self?.focusPaneNow(pane) }
            self?.showDeveloperExtensions(from: anchor)
        }
        sidebarActions.paneExtensionsMenu = { [weak self] pane in
            self?.focusPaneNow(pane)
            self?.showToolbarExtensionsMenu()
        }
        sidebarActions.showSafariEngine = { [weak self] pane, anchor in
            if let pane { self?.focusPaneNow(pane) }
            if let anchor { self?.showSafariEnginePanel(from: anchor) }
        }
        // Popups from an extension's shortcut or chrome.action.openPopup() hang where the
        // menu bar's do: under the extension's toolbar button, else at the card's right end.
        // Arc puts every popup in one place, whatever opened it.
        // Arc's titled window, or a popover on the button (Settings ▸ Extensions ▸ Popups, #1379), read as each opens.
        ExtensionPopupWindow.style = { [weak app] in
            ExtensionPopupStyle(attachedToIcon: app?.store.settings.extensionPopupsAttachedToIcon == true)
        }
        ExtensionPopupWindow.onDismiss = { [weak app] host, cause in
            app?.extensionPopupDismissed(over: host, cause: cause)
        }
        ExtensionActions.shared.watchPopups { [weak app] id in
            // The window in use is Cra's main window or one of its children at any depth: a popup Chrome opens
            // (chrome.action.openPopup()) is key itself, a child of the page's host strip, a child of the window.
            guard let main = app?.main, let window = main.window, var key = NSApp.keyWindow else { return nil }
            while key !== window {
                guard let parent = key.parent else { return nil }
                key = parent
            }
            return main.extensionPopupAnchor(id)
        }
        // Chromium's install and removal prompts come without a parent window (#349): they hang
        // over the browser window in use, where a sheet does.
        // Chrome's toolbar bubbles (a device chooser, "Save password?") go centred on the page in use, as Arc's (#1513).
        ChromiumDialogs.start(owner: { [weak app] in app?.main?.window }, page: { [weak app] window in
            guard let app else { return nil }
            let view = app.mainWindows.first { $0.window === window }?.currentBrowser?.containerView
                ?? app.littleWindows.first { $0.window === window }?.browser?.containerView
            return view.flatMap { v in v.window.map { $0.convertToScreen(v.convert(v.bounds, to: nil)) } }
        }, browser: { [weak app] host, window in
            guard let app else { return nil }
            let candidates: [(owner: CraBrowser, hostID: ObjectIdentifier?)]
            if let main = app.mainWindows.first(where: { $0.window === window }) {
                candidates = main.browsers.runtimes.values.map { ($0.browser, $0.browser.hostWindow.map(ObjectIdentifier.init)) }
            } else if let little = app.littleWindows.first(where: { $0.window === window }), let browser = little.browser {
                candidates = [(browser, browser.hostWindow.map(ObjectIdentifier.init))]
            } else {
                candidates = []
            }
            return MCPBlocker.resolveUniqueHostOwner(hostID: ObjectIdentifier(host), candidates: candidates)
        })
        ExtensionActions.shared.watchActions { [weak app] in
            app?.mainWindows.flatMap { $0.browsers.runtimes.values.map { (tab: $0.tabID, browser: $0.browser) } } ?? []
        }
        ExtensionActions.shared.sidePanelHandler = { [weak app] request, tab in
            guard let app else { return }
            ExtensionSidePanelController.route(request, tab: tab, app: app)
        }
        browsers.nowPlaying = sidebarUI.nowPlaying
        sidebarUI.nowPlaying.perform = { [weak self] id, action in
            guard let self else { return }
            switch action {
            case .show:
                store.selectTab(id, window: windowID)
                window?.makeKeyAndOrderFront(nil)
            case .toggleMute:
                let muted = !(store.item(id)?.tab?.muted ?? false)
                store.setMuted(id, muted)
                app.runtime(for: id)?.browser.setAudioMuted(muted)
            default:
                browsers.performNowPlaying(id, action)
            }
        }
        sidebarActions.performAction = { [weak self] id in
            if id.hasPrefix("openInSplit:"), let uuid = UUID(uuidString: String(id.dropFirst(12))) {
                self?.openTabInSplit(uuid)
            } else if id.hasPrefix("addSplitView:"), let uuid = UUID(uuidString: String(id.dropFirst(13))) {
                self?.addSplitPane(beside: uuid)
            } else if id.hasPrefix("find:"), let uuid = UUID(uuidString: String(id.dropFirst(5))) {
                self?.showFindBar(on: uuid)
            } else if id.hasPrefix("renameFavorite:"), let uuid = UUID(uuidString: String(id.dropFirst(15))) {
                self?.showRenameTabDialog(uuid)
            } else if id.hasPrefix("castTab:"), let uuid = UUID(uuidString: String(id.dropFirst(8))) {
                self?.castTab(uuid)
            } else if id.hasPrefix("notifyMe:"), let uuid = UUID(uuidString: String(id.dropFirst(9))) {
                self?.showNotifyMe(for: uuid)
            } else if id.hasPrefix("unloadTab:"), let uuid = UUID(uuidString: String(id.dropFirst(10))) {
                self?.unloadTab(uuid)
            } else if id.hasPrefix("muteTab:"), let uuid = UUID(uuidString: String(id.dropFirst(8))) {
                let muted = self?.store.item(uuid)?.tab?.muted ?? false
                self?.app.runtime(for: uuid)?.browser.setAudioMuted(muted)
            } else if id == "copyURL", let peek = self?.sidebarPeek {
                // The address field's link button while the field shows a Peek copies the Peek's (#648).
                peek.copyURL()
            } else {
                self?.app.perform(id)
            }
        }
        commandBar.onCommit = { [weak self] s, typed, mode in self?.handleCommit(s, typed: typed, mode: mode) }
        commandBar.currentPageURL = { [weak self] in self?.currentBrowser?.currentURL }
        commandBar.onOpenInBackground = { [weak self] s, typed in self?.openInBackground(s, typed: typed) ?? false }
        commandBar.onOpenInSplit = { [weak self] s, typed in self?.openInSplit(s, typed: typed) ?? false }
        commandBar.onInstantLinks = { [weak self] phrase, engine in self?.runInstantLinks(phrase, engine: engine) }
        commandBar.onClose = { [weak self] in self?.hideCommandPanel() }
        commandBar.onNoticeSettings = { [weak self] in self?.app.showSettingsWindow(on: SettingsPlace(.profiles)) }
        commandBar.onNoticeLearnMore = { [weak self] in self?.openTab(Self.privacyPage) }
    }

    // MARK: Protected videos on mixed sites (docs/protected-media.md)

    func browserManagerProtectedVideoPromptChanged(_ tabID: UUID) { syncProtectedVideoPrompt() }
    func browserManagerDidLoadFormPage(_ browser: CraBrowser) { app.watchVerificationFields(in: browser) }

    /// Chromium's extension install prompt for a page of this window (#998): Cra's sheet over it.
    func browserManagerAsksExtensionInstall(_ prompt: [String: Any], icon: NSImage?, acceptDelay: TimeInterval,
                                            answer: @escaping (Bool) -> Void) -> (() -> Void)? {
        guard let window else { return nil }
        return app.askExtensionInstall(prompt, icon: icon, over: window, acceptDelay: acceptDelay, answer: answer)
    }

    /// Chromium's "Save password?" for a page of this window (#1513): Arc's sheet over it.
    func browserManagerAsksPasswordSave(_ prompt: [String: Any],
                                        answer: @escaping (PasswordSavePrompt.Answer) -> Void) -> (() -> Void)? {
        guard let window else { return nil }
        return app.askPasswordSave(prompt, over: window, answer: answer)
    }

    /// A Chromium page of a mixed site (YouTube) asked for Widevine: while that page is in front
    /// the toast offers Safari's engine, Once or Always, and its ✕ leaves the page in Chromium.
    /// It goes with the page (another tab in front, another video) and comes back with it until
    /// it is answered. Another toast may take its place; the Site Control Center's row still offers it.
    func syncProtectedVideoPrompt() {
        let sites = PageEngines.sites
        var wanted: (tab: UUID, key: String)?, prompt: ProtectedVideoPrompt?
        if let id = browsers.visibleTabID, let browser = browsers.runtime(for: id)?.browser, PageEngines.engine(of: browser) == .chromium,
           let key = sites.pageKey(for: browser.currentURL),
           let p = PageEngines.videoPages.prompt(tab: id, url: browser.currentURL, incognito: browser.isIncognito, sites: sites) {
            wanted = (id, key)
            prompt = p
        }
        guard wanted?.tab != protectedVideoPrompt?.tab || wanted?.key != protectedVideoPrompt?.key else { return }
        if protectedVideoPromptUp {
            protectedVideoPromptUp = false
            toast.dismiss()
        }
        protectedVideoPrompt = wanted
        guard let wanted, let prompt, let window, window.isVisible else { return protectedVideoPrompt = nil }
        let answer = { [weak self] (choice: ProtectedVideoPrompt.Choice?) in
            ShinyToast.Action(title: choice?.title ?? "", run: { self?.answerProtectedVideo(wanted.tab, choice) }, answers: true)
        }
        toast.show(ProtectedVideoPrompt.text, action: prompt.choices.first.map(answer),
                   second: prompt.choices.count > 1 ? answer(prompt.choices[1]) : nil,
                   page: shell.webContainer.convert(shell.webContainer.bounds, to: nil), in: window, theme: focusedSpace.theme,
                   onClose: { [weak self] in self?.answerProtectedVideo(wanted.tab, nil) })
        protectedVideoPromptUp = true
        CraLog.note("protected video prompt shown: \(toast.debugButtons)")
    }

    /// Once: this page moves. Always: the site's protected videos move from now on, this one
    /// first. nil is the ✕: this page stays in Chromium and isn't asked about again.
    private func answerProtectedVideo(_ id: UUID, _ choice: ProtectedVideoPrompt.Choice?) {
        protectedVideoPromptUp = false
        guard let browser = browsers.runtime(for: id)?.browser else { return }
        let url = browser.currentURL
        CraLog.note("protected video prompt answered: \(choice?.rawValue ?? "✕")")
        switch choice {
        case nil:
            PageEngines.videoPages.declining(tab: id, url: url, sites: PageEngines.sites)
        case .once?:
            browsers.switchToSafariEngine(id, how: .once)
        case .always?:
            if let site = PageEngines.sites.mixedSite(for: url) { PageEngines.switchProtectedVideos(true, on: site) }
            browsers.switchToSafariEngine(id, how: .always)
        }
    }

    /// The Safari's Engine row of the focused page as the Site Control Center shows it: any web page
    /// has one (#1203).
    func safariEngineRow() -> SafariEngineRow? {
        guard let id = browsers.visibleTabID, let browser = browsers.runtime(for: id)?.browser, !(browser is NativePage) else { return nil }
        return PageEngines.videoPages.row(tab: id, url: browser.currentURL, engine: PageEngines.engine(of: browser),
                                          sites: PageEngines.sites, choices: PageEngines.choices)
    }

    /// The command bar's "Open in Safari's Engine" / "Open in Chromium" for the focused page, nil
    /// where it has nothing to do (#1203).
    var safariEngineCommandTitle: String? {
        guard let browser = currentBrowser else { return nil }
        return SafariEngineCommand.title(row: safariEngineRow(), engine: PageEngines.engine(of: browser))
    }

    /// The command: the Site Control Center's switch pressed for the focused page.
    func runSafariEngineCommand() {
        guard safariEngineCommandTitle != nil, let row = safariEngineRow(), let url = currentBrowser?.currentURL else { return }
        CraLog.note("safari engine command: \(row.state)")
        pressSafariEngine(row, for: url)
    }

    /// The row's click. On and Off are the whole site's, as before; the others are a mixed site's.
    func pressSafariEngine(_ row: SafariEngineRow, for url: String) {
        guard let id = browsers.visibleTabID, let browser = browsers.runtime(for: id)?.browser else { return }
        let sites = PageEngines.sites
        switch row {
        case .on: chooseSafariEngine(false, for: url)
        case .off: chooseSafariEngine(true, for: url)
        case .protectedVideos:
            // The switched page's site (the page may be signing in elsewhere), else the address's.
            let site = PageEngines.videoPages.switched[id].flatMap { page in sites.mixedSites.first { $0.host == page.site } }
                ?? sites.mixedSite(for: browser.currentURL)
            if let site { PageEngines.switchProtectedVideos(false, on: site) }
            browsers.returnToChromium(id)
        case .thisVideo:
            browsers.returnToChromium(id)
        case .videosOff:
            // An incognito page moves without the site being written down.
            let how = ProtectedVideoPages.rowSwitch(incognito: browser.isIncognito)
            if how == .always, let site = sites.mixedSite(for: browser.currentURL) { PageEngines.switchProtectedVideos(true, on: site) }
            browsers.switchToSafariEngine(id, how: how)
        }
    }

    /// Scenario hook: `cra://debug?protectedVideo=state&step=<label>` logs "protected video state
    /// <label>: prompt Once|Always|✕, engine chromium, row Off, always 127.0.0.1"; `=Once`,
    /// `=Always` and `=close` press the prompt's buttons as a click would, and `=row` presses the
    /// row as the Site Control Center does.
    func debugProtectedVideo(_ step: String, label: String) {
        if step == "row" {
            guard let row = safariEngineRow() else { return CraLog.note("protected video row: none") }
            CraLog.note("protected video row pressed: \(row.state)")
            return pressSafariEngine(row, for: currentBrowser?.currentURL ?? "")
        }
        if step != "state" {
            let pressed = protectedVideoPromptUp && toast.debugPress(step == "close" ? "✕" : step)
            return CraLog.note("protected video \(step): pressed \(pressed)")
        }
        let engine = currentBrowser.map { PageEngines.engine(of: $0) == .webKit ? "webkit" : "chromium" } ?? "none"
        CraLog.note("protected video state \(label): prompt \(protectedVideoPromptUp && toast.isShown ? toast.debugButtons : "none"), engine \(engine), "
            + "row \(safariEngineRow()?.state ?? "none"), always \(PageEngines.choices.protectedVideos.joined(separator: ","))")
    }

    // MARK: Split view

    /// Arc's "Add Split View" (⌃⇧=): a new empty pane opens after the focused
    /// one, with the command bar ready to fill it.
    func addSplitPane() {
        guard let current = selectedTabID else { openCommandBar(.newTab); return }
        if store.paneTabIDs(for: current).count >= store.splitPaneLimit {
            showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        // At the end of the split, whichever pane has focus, as in Arc (#1112). The new pane is this window's open one,
        // also while another window is in use (a sidebar tab's card, addSplitPane(beside:)).
        guard store.addEmptyPane(nextTo: current, placement: .end, window: windowID) != nil else { return }
        refresh()
        openCommandBar(.editURL)
    }

    /// Add Right Split and Add Bottom Split (⇧⌘↑, ⇧⌘↓): a new empty pane beside the focused one, where a page dropped on
    /// that edge of it would go, with the command bar ready to fill it.
    func addSplitPane(on side: SplitDropProposal.Side) {
        guard let current = selectedTabID else { openCommandBar(.newTab); return }
        let panes = store.paneTabIDs(for: current)
        let orientation = store.splitContaining(current)?.split?.orientation ?? .horizontal
        guard let index = panes.firstIndex(of: current),
              let target = SplitDropProposal.beside(index, on: side, ids: panes, orientation: orientation, paneLimit: store.splitPaneLimit,
                                                    stacking: PageSplitDrop.stacking(store: store, shell: shell), lines: shell.shownStackLines),
              PageSplitDrop.drop(.link(.init(url: "", title: "")), at: target, panes: panes, splitOrientation: orientation,
                                 store: store, window: windowID) != nil else {
            showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        refresh()
        openCommandBar(.editURL)
    }

    /// A sidebar tab card's Add Split View (TabHoverCardController): the pane joins that tab in this window, as Open in
    /// Split View acts in its own, also while the window is behind the one in use.
    func addSplitPane(beside id: UUID) {
        if selectedTabID != id { store.selectTab(id, window: windowID) }
        addSplitPane()
    }

    /// A sidebar tab card's Ask on Page (TabHoverCardController): the tab shows in this window with ⌘F's bar over it, which
    /// asks while the setting is on, also while the window is behind the one in use. Kept out of the find bar's own methods,
    /// which scripts/test-ask-on-page-service.sh compiles on their own.
    func showFindBar(on id: UUID) {
        store.selectTab(id, window: windowID)
        showFindBar()
    }

    /// A sidebar tab's Cast… (Cra's row, not Arc's): the tab shows, then Chrome's Cast dialog opens for its
    /// page, as View ▸ Cast… does for the tab in front. A sleeping tab's page is made by the refresh.
    func castTab(_ id: UUID) {
        if selectedTabID != id {
            store.selectTab(id, window: windowID)
            refresh()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let browser = app.runtime(for: id)?.browser ?? currentBrowser
            if browser?.runChromeCommand("IDC_ROUTE_MEDIA") != true { showToast(L10n.tr("Nothing to Cast")) }
        }
    }

    /// Arc's "Open in Split View" on a sidebar tab: that tab joins the open one in a split, as the
    /// command bar's split row does with a tab it lists.
    func openTabInSplit(_ id: UUID) {
        guard let current = selectedTabID, current != id, store.item(current)?.isEmptyTab == false else { return }
        if store.paneTabIDs(for: current).contains(id) { store.selectTab(id, window: windowID); return }
        guard store.paneTabIDs(for: current).count < store.splitPaneLimit else { showToast(L10n.tr("Cannot Add New Pane")); return }
        let split = store.splitContaining(current).map { sp in store.addToSplit(sp.id, tabID: id, at: nil); return store.item(sp.id) }
            ?? store.createSplit(with: [current, id], at: current)
        store.selectTab(split.flatMap { store.paneID(for: id, in: $0) } ?? id, window: windowID)
    }

    /// An open tab picked for Add Split View's empty pane (#645): it takes that pane's place, as a tab
    /// dropped on a pane does, and is the open pane. A pinned tab stays where it is and a copy joins.
    func fillEmptyPane(_ empty: UUID, with id: UUID) {
        guard let split = store.splitContaining(empty), let index = store.item(split.id)?.children.firstIndex(of: empty) else {
            store.selectTab(id, window: windowID)
            return
        }
        let stacks = split.split?.stacks
        store.addToSplit(split.id, tabID: id, at: index, replacing: empty)
        guard let joined = store.splitContaining(empty), let pane = store.paneID(for: id, in: joined) else {
            store.selectTab(id, window: windowID)
            return
        }
        store.selectTab(pane, window: windowID)
        closeSplitPane(empty)
        // In a stack it takes the empty pane's place there, with its size; a pane no stack lists gets a line at the end.
        if let stacks { store.setSplitStacks(split.id, stacks.replacing(empty, with: pane)) }
    }

    /// Arc's "Close this Split Pane" (⌃⇧-): the pane's tab closes like any tab;
    /// the split keeps the other panes. A pinned split's pane leaves it (closing it
    /// would only unload the whole split).
    func closeSplitPane(_ id: UUID) {
        guard store.splitContaining(id) != nil else { closeTab(id); return }
        if store.item(id)?.isEmptyTab == true || store.isPinned(id) {
            store.archiveTab(id, reason: .manual)
        } else {
            closeTab(id)
        }
    }

    /// Arc's "Separate Page from Split View": the pane becomes a normal tab again.
    func separatePane(_ id: UUID) {
        guard store.splitContaining(id) != nil else { return }
        store.separateFromSplit(id)
        store.selectTab(id, window: windowID)
    }

    /// A layout from a pane's split menu (Links ▸ "Stack panes in a split", not in Arc): the split turns to the layout's
    /// orientation, its panes go in its lines with `main` the big one, and every line and pane starts with an equal share.
    func applySplitLayout(_ preset: SplitLayoutPreset, main: UUID) {
        guard let split = store.splitContaining(main) else { return }
        if split.split?.orientation != preset.orientation { store.flipSplitOrientation(split.id) }
        store.setSplitWidthFactors(split.id, [:])
        store.setSplitGridFactors(split.id, nil)
        store.setSplitStacks(split.id, preset.stacks(split.children, main: main))
        CraLog.note("splitLayout: \(preset.rawValue)")
    }

    /// Two panes trade places (#1417); the focused pane stays focused, now in the other place.
    func swapSplitPanes(_ a: UUID, _ b: UUID) {
        guard store.swapSplitPanes(a, b) else { return }
        CraLog.note("swap panes: \(store.item(a)?.displayTitle ?? "?") <> \(store.item(b)?.displayTitle ?? "?")")
    }

    /// Arc's View ▸ Expand Current Split: the pane takes the window and the other panes keep the
    /// minimum width, stored as the split's width factors like a divider drag (SplitPaneLayout.expanding).
    /// Arc lays it out in one frame; a double-click on a divider or a drag brings the panes back.
    func expandSplitPane(_ id: UUID) {
        guard let split = store.splitContaining(id) else { return }
        let factors = SplitPaneLayout.expanding(id, in: store.paneTabIDs(for: id))
        store.setSplitWidthFactors(split.id, factors.mapValues { Double($0) })
    }

    func cycleSplitPane(_ delta: Int) {
        guard let current = selectedTabID else { return }
        let panes = store.paneTabIDs(for: current)
        guard panes.count > 1, let idx = panes.firstIndex(of: current) else { return }
        let n = panes.count
        store.selectTab(panes[((idx + delta) % n + n) % n])
    }

    /// ⌃⌘ and an arrow: the pane on that side of the focused one, as the split shows now (SplitPaneFocus). At the
    /// split's edge, or with one pane in full screen over the others, the focus stays.
    func focusSplitPane(_ direction: SplitPaneFocus.Direction) {
        guard let current = selectedTabID, store.paneTabIDs(for: current).count > 1, !shell.contentFullscreen,
              let next = SplitPaneFocus.neighbor(of: current, direction, frames: shell.dropBaseFrames,
                                                 recent: store.recentlyShownTabs(window: windowID)) else { return }
        store.selectTab(next, window: windowID)
    }

    // MARK: BrowserManagerDelegate

    func browserManagerDidUpdate(_ tabID: UUID) {
        EngineTabGroups.shared.pageUpdated(tabID)
        LinkSummaryPreviewController.shared.validate(windowID: windowID)
        syncSidebarUI()
        let colors = browsers.runtimes.compactMapValues { $0.backgroundColor.isEmpty ? nil : $0.backgroundColor }
        if colors != shell.pageColors { shell.pageColors = colors }
        syncReaders()
        let bars = toolbarColors(panes: shell.paneIDs)
        if bars != shell.toolbarColors { shell.toolbarColors = bars }
        if tabID == browsers.visibleTabID { window?.title = store.item(tabID)?.displayTitle ?? "Cra" }
        if overlay.findVisible, tabID == browsers.visibleTabID { syncAskOnPage() }
    }

    /// Each live page's and each pane's bar colour, by PaneToolbarView's rule (ToolbarColor):
    /// a pane shows before browsers.show creates its page, so it falls back to what the tab remembers.
    func toolbarColors(panes: [UUID]) -> [UUID: String] {
        var bars: [UUID: String] = [:]
        for id in Set(browsers.runtimes.keys).union(panes) {
            bars[id] = ToolbarColor.hex(reported: browsers.runtime(for: id)?.themeColor, remembered: store.item(id)?.tab?.themeColor,
                                        canvas: ToolbarSampler.canvasHex)
        }
        return bars
    }

    func browserManager(statusMessage: String, tabID: UUID?) {
        // Over the pane of the link, not the focused one (#1771); kept as the preview goes, so it goes where it was.
        if !statusMessage.isEmpty { linkPreviewTabID = tabID }
        overlay.status = statusMessage
        shell.statusPaneID = linkPreviewTabID
        // The preview's strip comes and goes with the preview, which waits and fades (statusBubble.onScreenChanged, #1811).
        shell.statusExpanded = overlay.statusExpanded
        shell.layoutContentChildren()
        placeLinkPreviewPanel()
        linkHovered(statusMessage, tabID: tabID)
    }

    /// 5-Second Previews: the hovered link, with the page it is on and the profile that would load
    /// it. Incognito spaces get no previews: their pages load in no profile a fetch could use.
    private func linkHovered(_ link: String, tabID: UUID?) {
        let previews = LinkSummaryPreviewController.shared
        previews.validate(windowID: windowID)
        guard store.settings.fiveSecondPreviews, LinkSummaryService.shared.isAvailable else {
            previews.stop(windowID: windowID)
            return
        }
        guard let tabID, let rt = browsers.runtime(for: tabID), browsers.visibleTabIDs.contains(tabID) else { return }
        let space = store.spaceID(ofItem: tabID) ?? focusedSpaceID
        guard !store.isIncognito(space: space) else { previews.stop(windowID: windowID); return }
        let pageAddress = rt.browser.currentURL
        let page = SerializedURL.parse(pageAddress)
        guard let url = SerializedURL.parse(link), LinkSummaryPolicy.canPreview(link: url, page: page) else {
            previews.pointerLeftLink(windowID: windowID, tabID: tabID)
            return
        }
        let request = LinkSummaryService.request(link: url, profilePath: store.profilePath(item: tabID),
                                                 httpsOnly: store.settings.httpsOnly, searchQuery: LinkSummaryPolicy.searchQuery(page: page))
        let revision = rt.navigationRevision
        let focused = selectedTabID
        let focusedSpace = focusedSpaceID
        let isCurrent = { [weak self, weak rt] in
            guard let self, let rt, !self.isTornDown, !self.isPutAway, self.window?.isVisible == true,
                  self.store.settings.fiveSecondPreviews, LinkSummaryService.shared.isAvailable,
                  self.selectedTabID == focused, self.focusedSpaceID == focusedSpace,
                  self.browsers.runtime(for: tabID) === rt, self.browsers.visibleTabIDs.contains(tabID),
                  rt.navigationRevision == revision, rt.browser.currentURL == pageAddress,
                  !self.store.isIncognito(space: self.store.spaceID(ofItem: tabID) ?? self.focusedSpaceID) else { return false }
            return LinkSummaryService.request(link: url, profilePath: self.store.profilePath(item: tabID),
                                              httpsOnly: self.store.settings.httpsOnly,
                                              searchQuery: LinkSummaryPolicy.searchQuery(page: page)) == request
        }
        let pointerInPage = { (f: NSRect) -> CGPoint? in
            let m = NSEvent.mouseLocation
            return f.contains(m) ? CGPoint(x: (m.x - f.minX) / f.width, y: (f.maxY - m.y) / f.height) : nil
        }
        let site = LinkSummaryPolicy.autoSite(page: page)
        previews.linkHoverChanged(.init(
            context: .init(request: request, page: page, windowID: windowID, tabID: tabID,
                           runtimeID: ObjectIdentifier(rt), navigationRevision: revision), window: window,
            theme: store.spaces[space]?.theme ?? self.focusedSpace.theme,
            shiftHeld: NSEvent.modifierFlags.contains(.shift),
            favicon: app.favicons.image(for: url.absoluteString)
                ?? FaviconKey.key(for: url.absoluteString).flatMap { app.favicons.image(forKey: FaviconKey.siteKey(of: $0)) },
            isCurrent: isCurrent,
            inspect: { [weak rt] done in
                // The link under the pointer, its frame, and whether it is one of Arc's (LinkSummaryPolicy.hoverScript).
                guard isCurrent(), let rt, let frame = rt.pageScreenFrame, let pointer = pointerInPage(frame) else { done(nil); return }
                let params = (try? JSONSerialization.data(withJSONObject: [
                    "expression": LinkSummaryPolicy.hoverScript(pointer: pointer, site: site), "returnByValue": true]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { [weak rt] result, _ in
                    let value = PeekSource.value(result)
                    DispatchQueue.main.async {
                        guard isCurrent(), let frame = rt?.pageScreenFrame, let value, let href = value["href"] as? String,
                              let foundURL = SerializedURL.parse(href) else { done(nil); return }
                        let rect = PeekLayout.fraction(fromScript: value).flatMap { PeekLayout.source(fraction: $0, in: frame) }
                        done(.init(rect: rect, arcLink: value["arc"] as? Bool ?? false, link: foundURL))
                    }
                }
            }))
    }

    func browserManager(findState state: AskOnPage.FindState) {
        if debugFindResults { logFindState() }
        guard overlay.findVisible else { return }
        overlay.findMatchCount = state.count
        overlay.findActiveMatch = state.activeMatch
    }

    /// A link loaded another page under the open find bar: the bar searches it for its words, as typing them would.
    func browserManager(findPageLoaded tabID: UUID) {
        guard FindAfterLoad.searchesAgain(loaded: tabID, barShown: overlay.findVisible, barTab: findTabID,
                                          shownTab: browsers.visibleTabID, query: overlay.findQuery,
                                          findsWhileTyping: askOnPage.findsWhileTyping) else { return }
        find(overlay.findQuery, forward: true)
    }

    /// The bar's tab changed address (another page, or an anchor on it): the bar closes, as Arc's does, and one waiting for
    /// the tab to come back goes too (#2149). A reload keeps it.
    func browserManager(findPageLeft tabID: UUID) {
        guard tabID == findTabID else { return }
        if overlay.findVisible { hideFindBar() } else { findParked = false }
    }

    func browserManager(findAction action: CraFindAction) {
        if debugFindResults { CraLog.note("find nativeAction=\(action.rawValue)") }
        switch action {
        case .show: showFindBarForCommand()
        case .next: findNext(forward: true)
        case .previous: findNext(forward: false)
        @unknown default: break
        }
    }

    /// `cra://debug?downloadFinishLate=<seconds>`: Chromium's report that a download finished reaches the window that much
    /// later, as under an engine build's load, so the watchdog ends the download from its file first (#1948).
    static var debugFinishLate: TimeInterval = 0
    /// A report Cra makes (the watchdog's) or hands on late itself, not one straight from Chromium.
    private var reportFromCra = false

    func browserManager(download: CraDownloadInfo) {
        guard !isTornDown else { return }
        if Self.debugFinishLate > 0, download.state == .complete, !reportFromCra {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.debugFinishLate) { [weak self] in
                guard let self else { return }
                self.reportFromCra = true
                self.browserManager(download: download)
                self.reportFromCra = false
            }
            return
        }
        let sourceTab = browsers.downloadSourceTab
        let sourceBrowser = sourceTab.flatMap { browsers.runtime(for: $0)?.browser }
        if download.state == .removed {
            // Chrome dropped it from its own list: an extension took it over (Free Download Manager cancels and erases
            // each download it takes) or chrome://downloads removed it. Its row goes, and so does the bin over the
            // Library button unless it holds a file that finished (#1382). Ids only, never the file.
            if !isIncognito, let sourceTab, let sourceBrowser, !sourceBrowser.isIncognito, !sourceBrowser.isAgent {
                MCPServer.shared.noteDownload(id: download.identifier, state: .removed, firstReport: false, tabID: sourceTab, browser: sourceBrowser)
            }
            agentDownloadTabs[download.identifier] = nil
            CraLog.note("Download \(download.identifier) removed from Chrome's list")
            DownloadHistory.shared.removedByChrome(id: download.identifier)
            downloadWatchdog.refresh()
            TidyDownloadsService.shared.cancel(download.identifier, window: windowID)
            if sidebarUI.recentDownload?.id == download.identifier, !finishedDownloads.contains(download.identifier) {
                DownloadHistory.shared.cancelBin(window: windowID)
                withAnimation(.easeOut(duration: 0.15)) { sidebarUI.recentDownload = nil }
            }
            return
        }
        let name = (download.fullPath as NSString).lastPathComponent.isEmpty ? download.suggestedName : (download.fullPath as NSString).lastPathComponent
        if download.state == .inProgress, !finishedDownloads.contains(download.identifier),
           let tab = sourceTab, let item = store.item(tab), let t = item.tab {
            TidyDownloadsService.shared.noteSource(download.identifier, window: windowID, tabID: tab, tab: t,
                referrer: t.referrerID.flatMap { store.item($0)?.tab })
        }
        let known = DownloadHistory.shared.live.first { $0.id == download.identifier }
        let inserted = !downloadWatchdog.ids.contains(download.identifier)
        if download.state == .inProgress, inserted || (known?.path.isEmpty != false && !download.fullPath.isEmpty) {
            // Each step once, for a diagnostics report (#491). Ids and sizes only, never the file.
            CraLog.note("Download \(download.identifier) \(inserted ? "started" : "got its file name"): "
                + "\(download.fullPath.isEmpty ? "no file name yet" : "has its file name"), \(download.receivedBytes) of \(download.totalBytes) bytes")
        } else if download.state == .cancelled || download.state == .interrupted, known?.running == true {
            CraLog.note("Download \(download.identifier) \(download.state == .cancelled ? "cancelled" : "failed"): \(download.receivedBytes) of \(download.totalBytes) bytes")
        }
        if inserted { ChromeDownloadAnimation.suppress() }
        // A download asking where to save flies, and is listed, once the panel has given it a place, never on Cancel
        // (#1645). Chrome's own list doesn't show a download without one either. Save Image As… always asks (#2321).
        let saveAs = download.responds(to: #selector(getter: CraDownloadInfo.saveAs)) && download.saveAs
        let asks = sourceBrowser.map { DownloadDestinations.location(profileID: DownloadDestinations.profileID(
            profilePath: $0.isIncognito ? nil : $0.profilePath)).asksWhereToSave(saveAs: saveAs) } ?? saveAs
        let placed = DownloadBin.flies(asksWhereToSave: asks, hasFileName: !download.fullPath.isEmpty)
        if placed, flownDownloads.insert(download.identifier).inserted {
            showDownloadInSidebar(download, name: name)
        }
        if !isIncognito, let sourceTab, let sourceBrowser, !sourceBrowser.isIncognito, !sourceBrowser.isAgent, !sourceBrowser.isClosed {
            let state: MCPDownloadObservation.State = switch download.state {
            case .inProgress: .inProgress
            case .complete: download.fullPath.isEmpty ? .interrupted : .complete
            case .cancelled: .cancelled
            case .interrupted: .interrupted
            case .removed: .removed
            @unknown default: .interrupted
            }
            let firstReport = inserted && known == nil
            // A resumed download is in progress again; the rest of its progress is no news to an agent.
            let resumed = state == .inProgress && known?.running == false
            if firstReport || resumed || state != .inProgress {
                MCPServer.shared.noteDownload(id: download.identifier, state: state, firstReport: firstReport, tabID: sourceTab, browser: sourceBrowser)
            }
            agentDownloadTabs[download.identifier] = state == .inProgress ? sourceTab : nil
        } else if reportFromCra, let tab = agentDownloadTabs.removeValue(forKey: download.identifier),
                  let browser = browsers.runtime(for: tab)?.browser {
            // The watchdog's report comes from no tab; an agent waiting for this download is told all the same.
            MCPServer.shared.noteDownload(id: download.identifier, state: download.state == .complete ? .complete : .cancelled, firstReport: false,
                                             tabID: tab, browser: browser)
        }
        // Progress and failures show in the downloads list, as in Arc (it has no download toast).
        if placed {
            DownloadHistory.shared.report(id: download.identifier, name: name, path: download.fullPath, received: download.receivedBytes,
                                          total: download.totalBytes, percent: download.percent, complete: download.state == .complete,
                                          cancelled: download.state == .cancelled, failed: download.state == .interrupted,
                                          paused: download.paused, incognito: isIncognito, url: download.url)
        }
        updateRecentDownload(download)
        if download.state == .cancelled || download.state == .interrupted || (download.state == .complete && download.fullPath.isEmpty) {
            TidyDownloadsService.shared.cancel(download.identifier, window: windowID)
        }
        if download.state == .complete, !download.fullPath.isEmpty, finishedDownloads.insert(download.identifier).inserted {
            DownloadHistory.shared.add(path: download.fullPath, profile: browsers.downloadSourceTab.map(store.profileDirectoryName(item:)) ?? profileDirectoryName,
                                       incognito: isIncognito)
            // The address's scheme only, never the file: scenarios wait for this line.
            CraLog.note("Download finished from a \(URL(string: download.url)?.scheme ?? "unknown"): address")
            let id = download.identifier
            TidyDownloadsService.shared.finished(id, path: download.fullPath, downloadURL: download.url, window: windowID, store: store,
                ownerEligible: { [weak self] in self?.window != nil && self?.isPutAway == false }) { [weak self] path in
                guard let self, var recent = self.sidebarUI.recentDownload, recent.id == id, recent.path == download.fullPath else { return }
                recent.path = path
                self.sidebarUI.recentDownload = recent
            }
        }
        downloadWatchdog.report(download.identifier, active: placed && download.state == .inProgress && !download.paused)
    }

    lazy var downloadWatchdog = DownloadWatchdog(history: .shared) { [weak self] t, ending, size in
        guard let self else { return }
        let state: CraDownloadState = ending == .complete ? .complete : .cancelled
        let info = CraDownloadInfo()
        info.identifier = t.id
        // Its address too: under load Chromium's own "finished" came after this one, which had none (#1948).
        info.url = t.url
        info.fullPath = t.path
        info.suggestedName = t.name
        info.totalBytes = t.total
        info.receivedBytes = size
        info.percent = state == .complete ? 100 : t.percent
        info.state = state
        self.reportFromCra = true
        self.browserManager(download: info)
        self.reportFromCra = false
    }

    /// Arc's download animation: the file drops onto the Library button and a download
    /// glyph is thrown at it from the pointer (DownloadFlight), unless an address started it. The file
    /// stays 30 s from the start, then turns into the Library glyph (DownloadTuck, #1747).
    private func showDownloadInSidebar(_ download: CraDownloadInfo, name: String) {
        let type = UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
        sidebarUI.recentDownload = RecentDownload(id: download.identifier, path: download.fullPath,
                                                  image: NSWorkspace.shared.icon(for: type))
        let anchor = sidebarUI.libraryAnchor, host = anchor?.window
        let onSpace = window?.isOnActiveSpace == true && !debugOffActiveSpace
        let shown = host?.isVisible == true && anchor?.isHiddenOrHasHiddenAncestor == false
        let byAddress = browsers.takeDownloadOpenedByAddress()
        if landDownloadOnPage(download.identifier, onSpace: onSpace, thrown: !byAddress) {
            DownloadHistory.shared.cancelBin(window: windowID)
            putAwayBin(download.identifier, after: DownloadTuck.after)
            return
        }
        // Never at a window on a Space that isn't in front: the flight's panel brought it into view (#1459).
        if let window, let anchor, let host,
           DownloadBin.flies(windowVisible: window.isVisible, onActiveSpace: onSpace, libraryShown: shown, openedByAddress: byAddress) {
            // Aim at the bin's centre (screen coordinates are y-up, the offset is SwiftUI's y-down).
            let glyph = host.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let bin = NSPoint(x: glyph.midX + LibraryButtonView.binOffset.width, y: glyph.midY - LibraryButtonView.binOffset.height)
            DownloadFlight.launch(over: window, from: NSEvent.mouseLocation, to: bin)
            CraLog.note("Download \(download.identifier) flight: thrown")
        } else {
            CraLog.note("Download \(download.identifier) flight: none (visible=\(window?.isVisible == true ? 1 : 0) onSpace=\(onSpace ? 1 : 0) library=\(shown ? 1 : 0)\(byAddress ? " address=1" : ""))")
        }
        DownloadHistory.shared.cancelBin(window: windowID)
        putAwayBin(download.identifier, after: DownloadTuck.after)
    }

    /// With the sidebar hidden, its Library button comes in over the page's corner for the download to land on, as in Arc
    /// (#2320). False when the sidebar's own button is on screen.
    private func landDownloadOnPage(_ id: UInt32, onSpace: Bool, thrown: Bool) -> Bool {
        let target = DownloadLandingButton.target(sidebarOnScreen: shell.sidebarVisible || shell.floatingSidebar,
                                                  pageFullScreen: shell.contentFullscreen)
        guard let window, target != .sidebar else { return false }
        guard target == .page, window.isVisible, onSpace else {
            CraLog.note("Download \(id) flight: none (sidebar hidden, page full screen=\(shell.contentFullscreen ? 1 : 0) onSpace=\(onSpace ? 1 : 0))")
            return true
        }
        let landing = downloadLanding ?? DownloadLandingPanel(
            over: window, page: window.convertToScreen(shell.convert(shell.contentContainer.frame, to: nil)),
            sidebarOnRight: shell.sidebarSide == .right) { [weak self] in
                self?.downloadLanding?.close()
                self?.showLibrary(.downloads)
            }
        landing.onClose = { [weak self] in self?.downloadLanding = nil }
        downloadLanding = landing
        landing.land(after: thrown ? DownloadFlight.launch(over: window, from: NSEvent.mouseLocation, to: landing.badgeCentre,
                                                           landed: DownloadLandingButton.badge) : DownloadLandingButton.slide)
        CraLog.note("Download \(id) flight: \(thrown ? "thrown at" : "lands on") the page's Library button")
        return true
    }

    /// The bin leaves 30 s after its download starts, but not while a download runs: its badge is how a
    /// running download shows without hovering (#272). It goes 30 s after the last one ends, or
    /// once the ones left have stopped receiving (DownloadList.holdsBin, #491).
    private func putAwayBin(_ id: UInt32, after delay: TimeInterval) {
        app.composition.clock.after(delay) { [weak self] in
            guard let self, !self.isTornDown, self.sidebarUI.recentDownload?.id == id else { return }
            DownloadHistory.shared.whenBinCanHide(window: self.windowID) { [weak self] in
                guard let self, self.sidebarUI.recentDownload?.id == id else { return }
                withAnimation(.easeOut(duration: 0.15)) { self.sidebarUI.recentDownload = nil }
            }
        }
    }

    /// Hide from Arc on the bin's download takes the bin away now, not 30 s after it ended (#1172).
    private func takeBinIfHidden(_ row: DownloadHistory.Listed) {
        guard let recent = sidebarUI.recentDownload,
              DownloadBin.hidingTakesBin(row, binID: recent.id, binPath: recent.path) else { return }
        DownloadHistory.shared.cancelBin(window: windowID)
        withAnimation(.easeOut(duration: 0.15)) { sidebarUI.recentDownload = nil }
    }

    private var finishedDownloads: Set<UInt32> = []
    /// For `cra://debug?downloadState`: downloads this window was told finished, in this launch.
    var finishedDownloadCount: Int { finishedDownloads.count }
    /// Downloads whose file flew to the bin: once each, after a save panel's answer when it asks (#1645).
    private var flownDownloads: Set<UInt32> = []
    /// The tab each running download came from, for the watchdog's report. None from an incognito window.
    private var agentDownloadTabs: [UInt32: UUID] = [:]

    /// Keeps the Library button's file current: its path once known, its Quick Look
    /// thumbnail once the download is complete (Arc showed a text file's page).
    private func updateRecentDownload(_ download: CraDownloadInfo) {
        // Only the first complete update counts; Chromium sends more after it.
        guard var recent = sidebarUI.recentDownload, recent.id == download.identifier,
              !finishedDownloads.contains(download.identifier) else { return }
        if !download.fullPath.isEmpty, recent.path != download.fullPath {
            recent.path = download.fullPath
            sidebarUI.recentDownload = recent
        }
        guard download.state == .complete, !download.fullPath.isEmpty else { return }
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: download.fullPath), size: CGSize(width: 32, height: 32),
                                                   scale: window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        let id = download.identifier
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            let image = thumbnail?.nsImage
            DispatchQueue.main.async {
                guard let self, var recent = self.sidebarUI.recentDownload, recent.id == id else { return }
                // The first progress update can lack a filename. Use the finished file's Finder
                // icon if Quick Look has no preview, including after Tidy Downloads renamed it.
                recent.image = image ?? NSWorkspace.shared.icon(forFile: recent.path)
                self.sidebarUI.recentDownload = recent
            }
        }
    }

    func browserManager(fullscreen: Bool, tabID: UUID) {
        guard let window else { return }
        // A sidebar that came out over the page's full screen goes home when the shown one comes back (#315).
        if !fullscreen, sidebarVisible { floatingSidebar?.hide(animated: false) }
        shell.contentFullscreen = fullscreen
        updateTitleBarFill()
        floatingSidebar?.sidebarVisibilityChanged()
        contentFullscreenTab = fullscreen ? tabID : nil
        if !fullscreen {
            keyboardLockEscape.reset()
            pendingNoticeToast = nil
        }
        let step = pageFullscreenWindow.page(fullscreen: fullscreen, windowFullscreen: window.styleMask.contains(.fullScreen),
                                             closing: isTornDown || isPutAway)
        // Arc's "To exit full screen, press ⎋.", only when the page takes the window full screen with it: none in a
        // window the user had made full screen (#1373). Cra takes a page full screen itself (cra-fullscreen-status.patch),
        // so Chrome's own notice for it never comes; it shows once the window is full screen.
        if let toast = ExclusiveAccessNotice.pageFullscreenToast(step) { pendingNoticeToast = toast }
        switch step {
        case .enter, .leave: window.toggleFullScreen(nil)
        case .stay: break
        }
    }

    /// Arc's toast for what the page took: "To exit full screen, press ⎋." or "Your cursor is hidden…", over
    /// the page it is about (docs/web-features.md). In the middle of going full screen it waits for the window.
    func browserManager(exclusiveAccessToast toast: ExclusiveAccessNotice.Toast, tabID: UUID) {
        // A page full screen in its own Space: the toast is over it there.
        if let space = videoSpaceWindows[tabID] {
            CraLog.note("page notice: \(toast.text)")
            space.toast.show(toast.text, page: space.window.contentView?.bounds ?? .zero, in: space.window, theme: focusedSpace.theme)
            return
        }
        guard let window, browsers.visibleTabIDs.contains(tabID) || contentFullscreenTab == tabID else { return }
        if contentFullscreenTab == tabID, !window.styleMask.contains(.fullScreen) {
            pendingNoticeToast = toast
            return
        }
        showNoticeToast(toast)
    }

    func showNoticeToast(_ toast: ExclusiveAccessNotice.Toast) {
        CraLog.note("page notice: \(toast.text)")
        showToast(toast.text)
    }

    /// On CEF, Chromium owned the DevTools window (embedding in our NSView tripped a Chromium CHECK
    /// on macOS). DevTools docks inside the content card (Chrome's default), to the right of the page.
    func browserManagerDevToolsHost(for tabID: UUID) -> NSView? {
        // The engine's frontend docks in the card itself (EmbeddedDevTools): no room is made beside the page.
        if EmbeddedDevTools.applies(to: browsers.runtime(for: tabID)?.browser) { return nil }
        shell.devToolsVisible = true
        shell.needsLayout = true
        shell.layoutSubtreeIfNeeded()
        return shell.devToolsHost
    }

    // MARK: Sidebar

    func toggleSidebar() {
        if let page = sidebarUI.libraryPage {
            if sidebarUI.libraryOpenedFromHidden {
                pinSidebarFromLibrary(page)
                return
            }
            closeLibrary()
        }
        switch sidebarToggle {
        case .slideOver(let out):
            // Over a page in full screen the docked sidebar is out of sight: it comes out over the page, as in
            // Arc, and the saved choice stays (#1171).
            guard let floating = floatingSidebar else { return }
            if out { slideFloatingSidebarOutByKey(floating, why: "Toggle Sidebar over a full-screen page") } else { floating.hide(animated: true) }
        case .choose(let visible):
            // Before the store changes: hidden in a window with no tab, it goes in instead of being held open (#2297).
            sidebarHiddenInEmptySpace = !visible && selectedTabID == nil ? focusedSpaceID : nil
            // New windows open with it as it is now, as in Arc (#644).
            store.chooseSidebar(visible: visible, window: windowID)
            if !sidebarVisible { floatingSidebar?.hide(animated: true) }
        }
    }

    /// What Toggle Sidebar does now (CraCore SidebarToggle): dock or hide, or over a full-screen page slide out or back.
    var sidebarToggle: SidebarToggle {
        SidebarToggle(sidebarVisible: sidebarVisible && !sidebarUI.libraryOpenedFromHidden, pageFullscreen: shell.contentFullscreen, floatingOut: floatingSidebar?.isShown == true)
    }

    // MARK: Find

    /// Privileged scenario seam: exercise the production query/native-command paths without
    /// global keyboard input. Result diagnostics contain identity/counts only, never query text.
    func debugFind(query: String?, step: String?, quote: Bool) {
        debugFindResults = true
        if let query {
            if quote { browsers.find(query, forward: true, purpose: .quote) }
            else {
                let restoring = overlay.findVisible && overlay.findQuery == query && browsers.findState.request?.purpose == .quote
                overlay.findQuery = query
                showFindBar()
                if restoring { find(query, forward: true) }
            }
        }
        switch step {
        case "show": showFindBar()
        case "close": hideFindBar()
        case "next": findNext(forward: true)
        case "previous": findNext(forward: false)
        default: break
        }
        logFindState()
    }

    private func logFindState() {
        let state = browsers.findState
        CraLog.note("find generation=\(state.request?.id.uuidString ?? "none") identifier=\(state.identifier.map(String.init) ?? "none") "
                    + "count=\(state.count.map(String.init) ?? "pending") ordinal=\(state.activeMatch) final=\(state.finalUpdate) "
                    + "purpose=\(state.request?.purpose == .quote ? "quote" : "ordinary")")
    }

    func showFindBar(focus: Bool = true) {
        let opening = !overlay.findVisible
        if opening { browsers.stopFinding(false) }
        syncAskOnPage()
        overlay.findVisible = true
        findTabID = selectedTabID
        findParked = false
        // Opening finds the text again on the page in front: a fresh search, so it starts at the first match.
        if opening, !overlay.findQuery.isEmpty { find(overlay.findQuery, forward: true) }
        if focus { overlay.findFocusToken += 1 }
        shell.findVisible = true
        shell.layoutContentChildren()
        if let window, let find = findPanel {
            find.attach(to: window)
            refitFindPanel()
            if focus { find.makeKeyAndOrderFront(nil) } else { find.orderFront(nil) }
        }
    }

    func hideFindBar() {
        findParked = false
        overlay.findVisible = false
        overlay.findMatchCount = nil
        askOnPage.reset()
        shell.findVisible = false
        browsers.stopFinding(true)
        shell.layoutContentChildren()
        if let find = findPanel, let window {
            // Typing goes back to the page, unless focus already moved elsewhere.
            let hadKeys = find.holdsFirstResponder, drawnHere = find.inWindowHost != nil
            if find.isKeyWindow, let rt = browsers.visibleRuntime {
                // The page's Chrome window (Chrome-style), else the page's view in this window (the Chromium engine).
                if let host = rt.hostWindow { host.makeKey() } else {
                    window.makeKey()
                    if let render = rt.pageViews.last.flatMap(EmbeddedPages.renderView(in:)) { window.makeFirstResponder(render) }
                }
            }
            find.detach()
            // Drawn in this window, its field had the keys the page kept beside a panel: they go back, in front or not.
            if hadKeys, drawnHere { takeKeysBack() }
            // It may have gone from under a pointer that kept the floating toolbar out.
            shell.sampleToolbarPointer()
        }
        currentBrowser?.setFocused(true)
    }

    /// Arc's (and Chrome's) Edit ▸ Find ▸ Use Selection to Find: the page's selection becomes the
    /// search, on the find pasteboard too as macOS apps share it, and the bar finds it.
    func useSelectionForFind() {
        readPageSelection { [weak self] selection in
            let text = (selection ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self, !text.isEmpty else { return }
            let pb = NSPasteboard(name: .find)
            pb.clearContents()
            pb.setString(text, forType: .string)
            self.showFindBar(searching: text)
        }
    }

    /// Find… (⌘F). With text selected on the page (a double-clicked word) the bar opens searching it,
    /// as Chrome's does; with none, or the page silent for FindCommand.selectionWait, it opens with the
    /// last search. The find pasteboard keeps what it had: only Use Selection to Find writes it.
    func showFindBarForCommand() {
        findSelectionWait?.cancel()
        findSelectionWait = nil
        guard FindCommand.show.showsBarWithSelection(barHasKeys: findPanel?.isKeyWindow == true) else { showFindBar(); return }
        let wait = findScheduler.after(FindCommand.selectionWait) { [weak self] in
            self?.findSelectionWait = nil
            self?.showFindBar()
        }
        findSelectionWait = wait
        // The page's selection, collapsed to its start as it is read: its find then starts at the selected word.
        let asked = readPageSelection(params: FindCommand.selectionParams) { [weak self] selection in
            // Too late (the bar opened without it) or a newer ⌘F asked again: that one decides.
            guard let self, self.findSelectionWait === wait else { return }
            wait.cancel()
            self.findSelectionWait = nil
            if let query = selection.flatMap(FindCommand.query(fromSelection:)) { self.showFindBar(searching: query) }
            else { self.showFindBar() }
        }
        if !asked {
            wait.cancel()
            findSelectionWait = nil
            showFindBar()
        }
    }

    /// The bar, searching the page's selection.
    private func showFindBar(searching text: String) {
        // Typing does not search in a conversation; this explicit Find command still must.
        let needsSearch = overlay.findVisible && (overlay.findQuery == text || !askOnPage.findsWhileTyping)
        overlay.findQuery = text
        showFindBar()
        if needsSearch { find(text, forward: true) }
    }

    /// Reads the selected text of the page in front, then calls `done` with it, or with nil when another
    /// page came to the front meanwhile. False when there is no page to ask; `done` is not called then.
    @discardableResult
    private func readPageSelection(params: String = #"{"expression":"getSelection().toString()","returnByValue":true}"#,
                                   _ done: @escaping (String?) -> Void) -> Bool {
        guard let b = currentBrowser, let owner = browsers.findPageContext() else { return false }
        b.sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self] result, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.currentBrowser === b, self.browsers.findPageContext() == owner else { done(nil); return }
                let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                done((o?["result"] as? [String: Any])?["value"] as? String ?? "")
            }
        }
        return true
    }

    /// Arc's (and Chrome's) Edit ▸ Find ▸ Jump to Selection (⌘J): the page scrolls its selection into view.
    func jumpToSelection() { PageCommands.jumpToSelection(currentBrowser) }

    func findNext(forward: Bool) {
        if !overlay.findVisible { showFindBar(); return }
        find(overlay.findQuery, forward: forward)
    }

    /// Always a follow-up find: Chromium restarts the search when the text changes, and
    /// unlike a first request that selects a match (Chrome's find bar does this while
    /// typing), so the bar shows "1/3" rather than "0/3".
    func find(_ q: String, forward: Bool) {
        browsers.find(q, forward: forward)
    }

    /// Ask on Page or the plain find bar, by the setting and the model; the card follows the page in
    /// front and the space's colour.
    func syncAskOnPage() {
        let enabled = AskOnPagePolicy.offered(in: .browser, setting: store.settings.askOnPage,
                                              modelAvailable: AskOnPageLocalModel.isAvailable && TidyTabsService.shared.currentModelAvailable)
        let state = askOnPage.state
        if state.enabled != enabled {
            state.enabled = enabled
            if !enabled { askOnPage.reset() }
        }
        shell.findHost.isHidden = enabled
        askOnPage.view.isHidden = !enabled
        let theme = focusedSpace.theme.shown
        // Not theme.isDark: the card follows macOS, so it makes a question for each appearance (#408).
        askOnPage.setTone(themeHex: theme.accent ?? theme.colors.first ?? "#DDDDDD")
        if enabled { browsers.refreshAskOnPageDocument() }
        askOnPage.pageChanged(canAsk: browsers.askOnPageContext() != nil)
        refitFindPanel()
    }

    /// The find panel takes the card's size, its top trailing corner where it was.
    /// `followingToolbar`: the floating toolbar slides out or away, and the panel moves with it.
    private func refitFindPanel(followingToolbar: Bool = false) {
        guard let window, let find = findPanel, overlay.findVisible, let page = lastFindPage else { return }
        let frame = findPanelFrame(page: page)
        guard find.parent === window, find.frame != frame else { return }
        guard followingToolbar else { find.setFrame(frame, display: true); return }
        let out = shell.floatingToolbarCover > 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = out ? ToolbarAutoHide.revealDuration : ToolbarAutoHide.hideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: out ? .easeOut : .easeIn)
            find.slide(to: frame)
        }
    }

    /// For `cra://debug?findBar=<label>`: whether the find bar shows, and how far its panel is
    /// from the focused page's top and trailing edges.
    func debugFindBar(_ label: String) -> String {
        guard let find = findPanel, overlay.findVisible, let page = lastFindPage else { return "findBar \(label): visible=0" }
        // `focused`: the bar's field is its panel's first responder, so it has the keys whenever the panel is key
        // (a background copy never has a key window); `selected`: all of its text is selected, so typing replaces it.
        let editor = find.firstResponder as? NSTextView
        let focused = editor?.delegate is NSTextField
        let selected = editor.map { !$0.string.isEmpty && $0.selectedRange() == NSRange(location: 0, length: ($0.string as NSString).length) } ?? false
        return "findBar \(label): visible=1 top=\(Int(page.maxY - find.frame.maxY)) trailing=\(Int(page.maxX - find.frame.maxX)) "
            + "size=\(Int(find.frame.width))x\(Int(find.frame.height)) \((shell.findHost as? FindBarView)?.closeReadout ?? "close=none") "
            + "focused=\(focused ? 1 : 0) selected=\(selected ? 1 : 0) query=\(overlay.findQuery)"
    }

    /// For `cra://debug?findBarHit=<label>&dx=&dy=[&press=1]`: what a click that far from the ✕'s centre lands on.
    func debugFindBarHit(_ label: String, dx: CGFloat, dy: CGFloat, press: Bool) -> String {
        guard overlay.findVisible, let bar = shell.findHost as? FindBarView else { return "findBarHit \(label): no bar" }
        return "findBarHit \(label): \(bar.hit(dx: dx, dy: dy, press: press))"
    }

    /// For `cra://debug?findBarParts=<label>`: FindBarView.partsReadout.
    func debugFindBarParts(_ label: String) -> String {
        guard overlay.findVisible, let bar = shell.findHost as? FindBarView else { return "findBarParts \(label): no bar" }
        return "findBarParts \(label): \(bar.partsReadout)"
    }

    /// For `cra://debug?findBarLook=<label>`: FindBarView.lookReadout (#1812).
    func debugFindBarLook(_ label: String) -> String {
        guard overlay.findVisible, let bar = shell.findHost as? FindBarView else { return "findBarLook \(label): no bar" }
        let corner = bar.window.flatMap { WindowColourProbe.ownPixel($0, x: 1, y: -2) } ?? "-"
        return "findBarLook \(label): \(bar.lookReadout(corner: corner))"
    }

    /// For `cra://debug?findBarHover=<previous|next|close|none>`: the pointer over that button, as its tracking area says.
    func debugFindBarHover(_ name: String) {
        (shell.findHost as? FindBarView)?.debugHover(["previous", "next", "close"].firstIndex(of: name))
    }

    /// For `cra://debug?key=…&target=find`: the find bar's panel, which has the keys while the bar is up.
    var debugFindPanel: NSWindow? { findPanel?.drawnIn }

    // MARK: Sheets

    /// The New Space sheet, for a window with no spaces of its own to put Arc's Create a Space page in (an
    /// incognito or Blank Window). An existing space is edited from its menu, as in Arc. `created` runs with the
    /// new space's id once Create Space made it (Move to ▸ New Space…, #356).
    func showSpaceEditor(created: ((UUID) -> Void)? = nil) {
        guard let window else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 651, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        // Arc's New Space starts on the profile of the space it was opened from.
        let initialProfile = !isStandalone ? SpaceProfiles.forNewSpace(from: store.focusedSpace, profiles: store.profiles) : nil
        let store = self.store
        let profilePath = store.profilePath(profile: initialProfile)
        let defaultEngine = SearchEngines.shared.defaultEngine(profilePath: profilePath, legacy: store.settings.searchEngine)
        let engines = ChromiumSearchEngine.spaceChoices(among: SearchEngines.shared.keywords(profilePath: profilePath, custom: store.settings.customSearchEngines))
        let view = SpaceEditorView(profiles: store.profiles, defaultProfileName: store.profileName(nil), initialProfile: initialProfile, searchEngines: engines,
                                   defaultEngineName: defaultEngine.name, onSave: { [weak panel] title, icon, theme, profile, newName, searchEngine in
            let id = store.createSpace(title: title, emoji: icon.emoji, symbol: icon.symbol, iconImage: icon.image,
                                       tintsIconImage: icon.image.map(SpaceIconImage.tintsByDefault) ?? false, theme: theme).id
            switch profile {
            case .existing(let p): store.setProfile(p, forSpace: id)
            case .new: store.setProfile(store.createProfile(name: newName).id, forSpace: id)
            }
            store.setSearchEngine(searchEngine, forSpace: id)
            if let panel { window.endSheet(panel) }
            created?(id)
        }, onCancel: { [weak panel] in if let panel { window.endSheet(panel) } })
        panel.contentView = NSHostingView(rootView: view)
        spaceEditor = panel
        CraLog.note("space editor opens: a new space")
        window.beginSheet(panel) { [weak self] _ in self?.spaceEditor = nil }
    }

    /// Dia-style import window (UI/Onboarding): browser, spaces, extensions, progress.
    /// `firstRun` makes it the onboarding: shown instead of this window, not closable.
    func showImport(firstRun: Bool = false) {
        if let existing = importWindow { existing.window?.makeKeyAndOrderFront(nil); return }
        let controller = ImportWindowController(store: store, favicons: app.favicons, firstRun: firstRun,
                                                onFinish: { [weak self] outcome in self?.app.importFinished(outcome, firstRun: firstRun) },
                                                onClosed: { [weak self] in self?.importWindow = nil })
        importWindow = controller
        controller.show(over: firstRun ? nil : window)
    }

    /// Brings the import window forward if one is open (Dock clicks during onboarding).
    func raiseImport() -> Bool {
        guard let w = importWindow?.window else { return false }
        w.makeKeyAndOrderFront(nil)
        return true
    }

    var isImportVisible: Bool { importWindow?.window?.isVisible == true }
    /// For scenarios (#1917): the import window, and its browser step's cards in order.
    var debugImportWindow: NSWindow? { importWindow?.window }
    func debugImportList() -> String { importWindow?.debugShowSources() ?? "no import window" }
    func debugImportPreview(_ action: String) -> String { importWindow?.debugPreview(action) ?? "no import window" }
    func debugImportPrivacy() -> String { importWindow?.debugShowPrivacy() ?? "no import window" }
    func debugImportPrivacyTick(_ row: String) -> String { importWindow?.debugTickPrivacy(row) ?? "no import window" }
    func debugImportDefaultBrowserStep(_ action: String) -> String { importWindow?.debugDefaultBrowserStep(action) ?? "no import window" }

    /// The first launch's intro over the onboarding cover, while it plays (#1877).
    var importIntro: FirstLaunchIntroPlayer? { importWindow?.intro }

    /// Close whatever transient UI is up (used by cra://dismiss for scripting).
    func dismissTransientUI() {
        if let window { ExtensionPageWindow.dismiss(owner: window) }
        LinkSummaryPreviewController.shared.stop(windowID: windowID)
        cancelSpaceCreation()
        if let sheet = window?.attachedSheet { window?.endSheet(sheet) }
        importWindow?.close()
        commandBar.close()
        if overlay.findVisible { hideFindBar() }
    }

}
