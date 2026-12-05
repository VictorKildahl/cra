import AppKit
import CraCEF
import SwiftUI

/// Arc's Little Arc, here a "Little Window": links from other apps (and ⌥⌘N)
/// open in a small, sidebar-less window with its own Chromium browser. The
/// page is not in the sidebar. Closing the window archives it to the Library
/// (Arc: archive source `littleArc`); "Open in <Space>" (⌘O) promotes it into a
/// space's Today list, moving the live browser into the main window.
///
/// Geometry and colours were measured from Arc 1.168's Little Arc on 24 Oct
/// 2026 (docs/arc-reverse-engineering.md, "Little Arc"): a 46pt strip with
/// muted traffic lights, one full-width search pill, and a split
/// "Open in <Space> ⌘O | ⌄" button; the page fills the rest, inside the window's rim.
/// Arc 1.172.1 (10 Nov 2026) changed the strip's colour, the pill's address and the "Open in"
/// menu's sizes; those come from its captures (#329, #330, #331).
@MainActor
@Observable
final class LittleWindowState {
    var url = ""
    var title = ""
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var progress: Double = 0
    var themeColor = ""
    /// The space ⌘O opens into: the focused space of the window in use last, as of when
    /// this window last took focus (Arc's Little Arc, see `refreshTarget`).
    var targetSpaceID: UUID
    /// The profile the page loads in (nil = Default). Arc's LittleBrowser.State.profile: set
    /// when the window opens and kept, whichever space "Open in" names later (#172).
    var profileID: UUID?
    var popupOpen = false
    /// Pointer hover, tracked by AppKit (SwiftUI's onHover sleeps while the
    /// Chrome page window, a child, is the key window).
    var hover: LittleHover = .none
    /// Width of the "Open in" button, reported by LittleToolbarView for hit-testing.
    var openButtonWidth: CGFloat = 160
    /// Width of the profile chip (0 = hidden), reported the same way.
    var profileChipWidth: CGFloat = 0
    /// The button has its ⌄ only while there is another space to pick (Arc 1.172.1, #331).
    var showsChevron = true
    /// The window waits for the page's first response: the address pill keeps its magnifier (#330).
    var awaitsFirstResponse = false
    /// The extensions the page's profile lists: the puzzle piece shows only while there is one (#1157).
    var extensionCount = 0
    /// The extensions menu is up (#1157).
    var extensionsOpen = false

    /// The browser's appearance (View ▸ Appearance included) as the window opened: Little Arc keeps it (#1178).
    let openedDark = SystemAppearance.shared.isDark
    init(targetSpaceID: UUID) { self.targetSpaceID = targetSpaceID }
}

enum LittleHover { case none, pill, profile, puzzle, link, open, chevron }

/// What the strip needs AppKit to do.
@MainActor
final class LittleWindowActions {
    var openCommandBar: () -> Void = {}
    var copyURL: () -> Void = {}
    var promote: (UUID?) -> Void = { _ in }
    var togglePopup: () -> Void = {}
    var closePopup: () -> Void = {}
    var showProfileMenu: (NSView) -> Void = { _ in }
    /// The puzzle piece pressed: Arc's extensions menu under it, or closed again (#1157).
    var toggleExtensions: () -> Void = {}
    /// A two-finger swipe over the address bar let go (#495).
    var swipe: (LittleBarSwipe.Direction) -> Void = { _ in }
}

/// Arc's Little Arc chrome, measured at 2x (window 1688×1010, profile "default").
enum LittleMetrics {
    static let barHeight: CGFloat = 46
    static let controlHeight: CGFloat = 30      // pill and button: y 8…38
    static let pillLeft: CGFloat = 83
    static let pillGap: CGFloat = 10            // pill → button
    static let rightMargin: CGFloat = 7
    static let chevronWidth: CGFloat = 29
    /// From the pill's left end to the profile chip's: the left slot the magnifier and the padlock's tile take
    /// (Arc's URLField.Accessory, #1157), 4 pt in as the padlock's tile.
    static let profileChipLeading: CGFloat = 4
    /// Arc's window corners; used when the system radius can't be read (see LittleWindow).
    static let cornerRadius: CGFloat = 10
    /// The light rim macOS draws along the window's edge. The page is a child window
    /// above the Little Window, so laid edge to edge it covered the rim on three sides.
    static let edgeInset: CGFloat = 1
    static let commandBarWidth: CGFloat = 500
    static let defaultSize = NSSize(width: 1400, height: 900)
    /// The old default, which every resize used to save (placement and the open
    /// animation included), so a stored copy of it was never the user's choice.
    static let legacyDefaultSize = NSSize(width: 1000, height: 700)
    static let minSize = NSSize(width: 480, height: 360)
    static let openDuration: TimeInterval = 0.12
}

/// The Little Window's fixed colours: its tips, toast and ⌥⌘N's card, and the padlock. The strip and the
/// "Open in" menu take theirs from the page and the Mac's appearance (CraCore LittleChromeTones).
enum LittlePalette {
    /// The open padlock for an http page (Arc's `hasInsecureContext`): orange on a pale orange wash.
    /// From the capture attached to #330: strokes about #E93700, and a tile that reads #4B3B45 over the
    /// pill's #3A3A4B, which is that orange at about 10 %.
    static let insecure = NSColor(srgbRed: 233 / 255, green: 55 / 255, blue: 0, alpha: 1)
    // Hover tips (measured): navy pill, lavender-white text, pale key caps with blue glyphs.
    static let tooltip = Color(red: 10 / 255, green: 13 / 255, blue: 75 / 255)
    static let tooltipText = Color(red: 222 / 255, green: 223 / 255, blue: 253 / 255)
    static let tooltipBorder = Color(red: 34 / 255, green: 37 / 255, blue: 93 / 255)
    static let tooltipCap = Color(red: 211 / 255, green: 212 / 255, blue: 253 / 255)
    static let tooltipCapGlyph = Color(red: 40 / 255, green: 46 / 255, blue: 252 / 255)
    /// Arc's toast in a Little Arc ("Copied Current URL", 1.171, 3 Nov 2026, sRGB): deeper than the
    /// default dark theme's in a browser window, the same in every space.
    static let toast: ShinyToast.Colors = (NSColor(srgbRed: 41 / 255, green: 18 / 255, blue: 77 / 255, alpha: 1),
                                           NSColor(srgbRed: 33 / 255, green: 16 / 255, blue: 61 / 255, alpha: 1),
                                           NSColor(srgbRed: 33 / 255, green: 14 / 255, blue: 66 / 255, alpha: 1), .white)
    /// ⌥⌘N's card (Arc 1.172.1, 10 Nov 2026, 2x captures attached to #337): the bar #14141C to #17141B
    /// with a #4B4A50 hairline round it, the divider #2C2B32, the ✕ a #28262D tile with a #9C9A9E glyph.
    /// Below a bar that shrank to its rows the window shows dark navy at the top left (about #0D0B1B)
    /// running to plum at the bottom right (about #1C0A20), with grain that isn't drawn here.
    static let cardBar = NSColor(srgbRed: 0x15 / 255, green: 0x14 / 255, blue: 0x1C / 255, alpha: 1)
    static let cardBarBorder = NSColor(srgbRed: 0x4B / 255, green: 0x4A / 255, blue: 0x50 / 255, alpha: 1)
    static let cardDivider = NSColor(srgbRed: 0x2C / 255, green: 0x2B / 255, blue: 0x32 / 255, alpha: 1)
    static let cardClose = NSColor(srgbRed: 0x28 / 255, green: 0x26 / 255, blue: 0x2D / 255, alpha: 1)
    static let cardCloseGlyph = NSColor(srgbRed: 0x9C / 255, green: 0x9A / 255, blue: 0x9E / 255, alpha: 1)
    static let cardTopLeft = NSColor(srgbRed: 0x0D / 255, green: 0x0B / 255, blue: 0x1B / 255, alpha: 1)
    static let cardBottomRight = NSColor(srgbRed: 0x1C / 255, green: 0x0A / 255, blue: 0x20 / 255, alpha: 1)
    /// Behind a Peek's bar and page, and a Little Window's until its strip has its colours.
    static let barNS = NSColor(LittleStripTones.stripLeft)

    /// The space name in "Open in Victor": the target theme's light foreground
    /// (Arc: semanticColorPalette.dark.foregroundPrimary; Victor → #FCEDBC).
    static func spaceName(_ theme: SpaceTheme) -> Color {
        Color(LittleStripTones(target: theme, systemDark: SystemAppearance.shared.isDark).spaceName)
    }
}

/// `NSColor` for a white or black wash over the strip.
private extension NSColor {
    convenience init(_ wash: LittleChromeTones.Wash) { self.init(white: wash.white, alpha: wash.alpha) }
}

extension LittleWindowState {
    /// The strip's and the "Open in" menu's colours now: Little Arc's own for the appearance the window opened in, as
    /// Arc keeps it (#1178), and the space "Open in" names.
    func chromeTones(store: SidebarStore) -> LittleChromeTones {
        let space = store.space(targetSpaceID) ?? store.focusedSpace
        return LittleChromeTones(openedDark: openedDark, target: space.theme)
    }
}

@MainActor
final class LittleWindowController: NSWindowController, NSWindowDelegate, @preconcurrency CraBrowserDelegate {
    unowned let app: AppDelegate
    let state: LittleWindowState
    let actions = LittleWindowActions()
    let commandBar: CommandBarController
    private(set) var browser: CraBrowser?
    /// The page (a video) is in element fullscreen; the shell drops the bar for it.
    private var pageFullscreen = false { didSet { shell.pageFullscreen = pageFullscreen } }
    /// Chrome's notices for this window's page (ExclusiveAccessNotice): Little Arc says only that the pointer is hidden.
    private var exclusiveAccessNotices = ExclusiveAccessNotices()
    /// Esc in the page's full screen while the page holds the keyboard (Arc: "[⎋] again to exit fullscreen").
    private var keyboardLockEscape = KeyboardLockEscape()
    private let shell: LittleShellView
    /// The page's permission cards up (#371); each asks until it is answered or the window closes.
    private var permissionCards: [PermissionPopover] = []
    private var favicon: NSImage?
    private var promoted = false
    /// The app the window was opened over (a link from it, the shortcut pressed in it), which gets
    /// the keyboard back as the window closes (#430). AppDelegate keeps it up to date.
    var focusReturn = LittleWindowReturn(app: nil)
    /// The page moved into a tab of the browser window (Open in): that's where the keyboard goes.
    private var movedToTab = false
    private var handedBack = false
    /// Hosts a page's window.open (a sign-in popup); its URL arrives after it shows.
    private let isPopupHost: Bool
    /// Arc's Peek: this Little Window sits over a browser window, which a dimming panel
    /// covers; a click on it, Escape or the close button ends the Peek.
    /// A Peek over an incognito window (#907): its page is on that window's off-the-record profile, and nothing it
    /// does is kept (history, typed addresses, icons on disk); its page goes to that window when it becomes a tab.
    private(set) var isIncognito = false
    let isPeek: Bool
    private(set) weak var peekParent: MainWindowController?
    /// The browser window currently hosting Capture for this window, if any (#835).
    weak var activeCaptureHost: MainWindowController?
    /// The normal browser window that hosts Capture for an ordinary Little Window (never an
    /// incognito or Blank Window, so "New Easel" and "Send To…" land in a normal space).
    var captureHost: MainWindowController? {
        let candidates = app.mainWindows.map { ContentCapture.HostWindow(id: $0.windowID, isStandalone: $0.isStandalone) }
        guard let id = ContentCapture.hostWindowID(from: candidates, lastNormalWindowID: store.lastNormalWindowID,
                                                   fallbackID: app.main?.windowID) else { return app.main }
        return app.mainWindows.first { $0.windowID == id } ?? app.main
    }
    /// This Peek to its window's veil (MainWindowController.showPeekVeil).
    let peekID = UUID()
    /// The tab the Peek came from: links that leave the Peek open as tabs placed from it, and
    /// the Peek waits on it while another tab is on screen (#242).
    let peekSourceTab: UUID?
    /// Names this window's page for Pause All Media (#438), as a tab's id names a tab's.
    let pageID = UUID()
    /// The page's sound as it starts or stops (the speaker's audible state holds 2 s), for Pause
    /// All Media's check that the page went quiet.
    private(set) var soundPlaying = false
    /// Another tab is on screen: the Peek is out of sight, its page alive, until its tab is back.
    private(set) var isParked = false { didSet { if isParked != oldValue { peekParent?.syncPeekAddress() } } }
    private var dim: PeekDimPanel?
    /// The Peek's Close is the red Confirm pill, waiting for a second close (#425).
    private var closeHold: PeekCloseHold?
    private var closeHoldReset: DispatchWorkItem?
    /// The Esc the page hasn't handed back yet (#520).
    private var escapes = PeekEscapePresses()
    /// The click catcher's frame (screen coordinates), for cra://debug?peekCatcher.
    var dimFrame: NSRect? { dim?.frame }
    private var controls: PeekControlsPanel?
    /// The Peek is on its way out (closePeekAnimated), or gone (endPeek).
    private(set) var closingPeek = false { didSet { if closingPeek != oldValue { peekParent?.syncPeekAddress() } } }
    /// The Peek is shrinking into place; a page window attaching now waits for the end.
    private var openingPeek = false
    /// #848: the look at the page after the window comes up, and how often this showing may bring it back.
    private var pageCheck: DispatchWorkItem?
    private var pageTries = LittlePageHealth.Tries()
    private var pageCheckedOnKey = Date.distantPast
    /// `cra://debug?littleBreakNextShow=hide|size`: the next Little Window to come up leaves its page hidden or laid
    /// out at its grow-in's start, as a white Little Window from another app was found (#848).
    static var debugBreakNextShow: String?
    /// The pictures moving while the Peek opens or closes.
    private var transition: PeekTransition?
    /// The link the Peek grew out of, which it closes back into (nil: the whole area).
    private var peekSource: PeekSource?
    /// Two fingers on the page around the card (#944).
    private var swipe = PeekSwipe()
    /// What the swipe shows: nothing yet, its picture being made, the picture following the fingers, or the
    /// picture on its way back to the card's place.
    private enum SwipeLook { case none, picturing, following(PeekTransition), settling }
    private var swipeLook = SwipeLook.none
    /// The Peek closed, and its page is asked whether it may go ("Leave site?", #944): Cancel brings it back.
    private var closeQuestion: PageCloseAsk?
    /// What ⇧⌘T offered before this close, given back when Cancel keeps the Peek.
    private var closedPeekBefore: (url: String, tabID: UUID?, at: Date)?
    /// The page as the close began (Chromium's screenshot), for the card growing back after Cancel.
    private var closingPicture: CGImage?
    private var commandPanel: CommandBarPanel!
    private var commandHost: CommandBarView!
    private var commandBarOpenedAt = Date.distantPast
    /// The window that took the keys from the bar and closed it (#429); nil when the bar closed itself.
    private var commandBarLostKeysTo: CommandBarClosing.KeyHolder?
    private var commandObserving = false
    private var popup: LittlePopupPanel?
    /// Arc's extensions menu under the puzzle piece (#1157).
    private var extensionsPanel: LittleExtensionsPanel?
    /// The "Open in" menu last closed because Cra lost the keyboard to another app (cra://debug?littleMenu).
    private var popupClosedByFocusLoss = false
    private var tooltip: LittleTooltipPanel?
    private var tooltipTimer: Timer?
    private let toast = ShinyToast()
    /// Find in page over this window's page (⌘F, #577); in a Peek, Ask on Page's card as in its browser
    /// window, in that window's space's colour (#1097).
    private(set) lazy var finder = LittleFindBar(window: { [weak self] in self?.window }, browser: { [weak self] in self?.browser },
                                                 page: { [weak self] in self?.findPage },
                                                 kind: isPeek ? .peek : .littleWindow, store: app.store, clock: app.composition.clock,
                                                 spaceID: { [weak self] in self?.peekParent?.focusedSpaceID },
                                                 tone: { [weak self] in
                                                     guard let theme = self?.peekParent?.focusedSpace.theme.shown else { return "#DDDDDD" }
                                                     return theme.accent ?? theme.colors.first ?? "#DDDDDD"
                                                 })
    /// The page's wait for its first response (GitHub #256), whether the toast shows it, and the
    /// check when it falls due.
    private var slowResponse = SlowResponseNotice()
    private var slowResponseShown = false
    private var slowResponseCheck: ScheduledWork?
    private var target: LittleWindowTarget
    /// The link the window opened, or the address typed into its empty card, before redirects: what a
    /// profile change loads again while the page is still on that entry (CraCore LittleProfileChange).
    /// Nil for a popup host and for an address typed over a page, which goes on from its entry.
    private var openedURL: String?
    /// ⌥⌘N's card (GitHub #337, CraCore LittleCard): an empty Little Window is only its command bar,
    /// 490 × 329 pt at the top right of the screen, with no strip, traffic lights or page. A row that
    /// opens a page turns it into the full window (`expandCard`); anything else that closes the bar
    /// fades it out (`dismissCard`).
    private(set) var isCard = false
    private var cardFading = false
    /// The size the window takes when the card opens a page: the one the user left it at, or the default.
    private let openSize: NSSize
    /// The page's DevTools, docked in the page area as the browser window docks them in a pane
    /// (#348). ⌥⌘I opens and closes them (DevToolsToggle).
    private var devTools = DevToolsToggle()
    /// What the frontend is asked once it is up, and when it takes the keys (CraCore DevToolsFrontendCalls).
    private var devToolsCalls = DevToolsFrontendCalls()
    /// Chromium's window for the DevTools frontend, while they are open.
    private var devToolsView: NSView?
    /// The frontend is docked, Chrome's default; false once "Undock into separate window" is picked.
    private var devToolsDocked = true
    /// The room the docked frontend left for the page.
    private var devToolsPlaceholder: DevToolsPlaceholder?
    private var devToolsClickMonitor: Any?

    var store: SidebarStore { app.store }
    var currentURL: String { browser?.currentURL ?? state.url }
    var hasPage: Bool { !currentURL.isEmpty && currentURL != "about:blank" }

    /// `url` nil makes a popup host: the browser adopts the next window.open
    /// CEF hands it (see `CraBrowserDelegate.browser:popupHostForURL:`).
    /// `opener` is the page a link or popup came from; `fromTab` the tab a Peek came from.
    /// `space` is the space a cra://open asked for (#168).
    init(app: AppDelegate, url: String?, peekOver parent: MainWindowController? = nil, opener: CraBrowser? = nil, fromTab: UUID? = nil,
         space: UUID? = nil) {
        self.app = app
        isPopupHost = url == nil
        isPeek = parent != nil
        // A Peek over an incognito window is incognito too (Arc peeks there as anywhere, #907).
        isIncognito = parent?.isIncognito == true
        peekParent = parent
        peekSourceTab = parent == nil ? nil : fromTab
        // Little Windows are normal browsing: they target the last normal window's space
        // (a Peek: the space of the window it covers; a cra://open: the space it names; a link to a
        // site whose profile was picked in a Little Window: a space on that profile).
        let lastUsed = app.store.focusedSpaceID(window: app.store.lastNormalWindowID)
        let rememberedSpace = parent == nil && space == nil && opener == nil && fromTab == nil
            ? url.flatMap { app.store.prefs.siteProfiles.space(for: $0, lastUsed: lastUsed, in: app.store.orderedSpaces) } : nil
        target = LittleWindowTarget(requested: parent == nil ? space : nil, remembered: rememberedSpace)
        state = LittleWindowState(targetSpaceID: parent?.focusedSpaceID ?? target.space(lastUsed: lastUsed))
        commandBar = CommandBarController(engine: app.engine, store: app.store)
        let size = app.store.prefs.littleWindowSize.map { NSSizeFromString($0) }
            .flatMap { $0 == LittleMetrics.legacyDefaultSize ? nil : $0 }
            .map { NSSize(width: max(LittleMetrics.minSize.width, $0.width), height: max(LittleMetrics.minSize.height, $0.height)) }
            ?? LittleMetrics.defaultSize
        openSize = size
        let window = LittleWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: parent != nil ? [.borderless]
                                      : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        shell = LittleShellView(frame: window.contentView!.bounds)
        super.init(window: window)
        window.delegate = self
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = LittleMetrics.minSize
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = "Little Window"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = LittlePalette.barNS
        window.contentView = shell
        // Tab (with Full Keyboard Access) reaches a Peek's bar buttons as they are now (ToolbarKeyboard).
        window.autorecalculatesKeyViewLoop = true
        if parent != nil {
            // Arc's Peek is a card: no title bar or traffic lights, 8 pt corners, a shadow.
            shell.isPeek = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            let bar = PeekBarView(state: state)
            bar.onBack = { [weak self] in self?.browser?.goBack() }
            bar.onForward = { [weak self] in self?.browser?.goForward() }
            bar.onReload = { [weak self] in
                guard let b = self?.browser else { return }
                if b.showsPageLoading { b.stopLoading() } else { b.reload() }
            }
            bar.onEditURL = { [weak self] in self?.openCommandBar() }
            bar.onCopy = { [weak self] in self?.copyURL() }
            shell.setPeekBar(bar)
        } else {
            let bar = LittleToolbarView(state: state, actions: actions, store: app.store)
            bar.onStrip = { [weak self] tones in
                guard let self, let window = self.window else { return }
                // The strip's colour runs on behind the page's rim.
                let color = NSColor(tones.left)
                window.backgroundColor = color
                self.shell.stripColor = color
                // The grey traffic lights are drawn for the strip: dark aqua's pale discs vanish on a light one.
                window.standardWindowButton(.closeButton)?.superview?.appearance = NSAppearance(named: tones.light ? .aqua : .darkAqua)
            }
            shell.setToolbar(bar)
        }
        shell.onHover = { [weak self] h in
            guard let self, self.state.hover != h else { return }
            self.state.hover = h
            self.scheduleTooltip(for: h)
        }
        shell.onPointer = { [weak self] p in self?.barPointerMoved(to: p) }
        shell.openButtonWidth = { [weak self] in self?.state.openButtonWidth ?? 160 }
        shell.profileChipWidth = { [weak self] in self?.state.profileChipWidth ?? 0 }
        shell.showsChevron = { [weak self] in self?.state.showsChevron ?? true }
        shell.showsPuzzle = { [weak self] in LittleExtensionsMenu.showsButton(extensions: self?.state.extensionCount ?? 0) }
        if parent != nil {
            // A Peek is part of its window: no minimizing or zooming it on its own.
            window.isMovableByWindowBackground = false
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        } else {
            // Little Arc is a non-activating panel (it answers AX as a standard window), so it opens over
            // the app in front even when that app is full screen (#186). An ordinary window can't
            // join another app's full-screen Space: macOS switched to the desktop to show it.
            // Auxiliary only: AppKit puts a full-screen-primary window shown while one of Cra's
            // windows is full screen into a full-screen Space of its own, a black screen with the
            // card in the middle and no traffic lights (#277). The page's own full screen adds
            // primary for as long as it lasts (browser(_:didChangeFullscreen:)).
            window.collectionBehavior = [.fullScreenAuxiliary]
            // ⌥⌘N (and anything else that opens one with nothing in it) shows Arc's card; a popup
            // host has no URL yet but is a page.
            if let url, url.isEmpty || url == "about:blank" { enterCard() } else { placeWindow() }
        }

        actions.openCommandBar = { [weak self] in self?.openCommandBar() }
        actions.copyURL = { [weak self] in self?.copyURL() }
        actions.promote = { [weak self] sid in self?.promote(to: sid) }
        actions.togglePopup = { [weak self] in self?.togglePopup() }
        actions.closePopup = { [weak self] in self?.closePopup() }
        actions.showProfileMenu = { [weak self] v in self?.showProfileMenu(from: v) }
        actions.toggleExtensions = { [weak self] in self?.toggleExtensions() }
        observeExtensions()
        // A swipe over the bar goes where Back (closing the window on its first page) and Forward go (#495).
        actions.swipe = { [weak self] direction in
            switch direction {
            case .back: self?.goBack()
            case .forward: self?.browser?.goForward()
            }
        }

        commandPanel = CommandBarPanel()
        commandHost = CommandBarView(controller: commandBar, favicons: app.favicons)
        commandPanel.contentView = commandHost
        commandPanel.delegate = self
        commandBar.onCommit = { [weak self] s, typed, mode in self?.handleCommit(s, typed: typed, mode: mode) }
        commandBar.onClose = { [weak self] in self?.hideCommandPanel() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settleActivation()
                self?.commandBarCraCameBack()
            }
        }
        commandBar.spaceName = { [weak self] id in self?.store.space(id)?.title ?? "" }
        commandBar.onNoticeSettings = { [weak self] in self?.app.showSettingsWindow(on: .profiles) }
        commandBar.onNoticeLearnMore = { [weak self] in self?.app.openInNormalWindow(MainWindowController.privacyPage) }

        // The page's sign-ins (#172). Arc's Little Arc takes the profile of the space it opens into
        // and keeps it; a Peek uses its tab's, so a shared favorite peeks in its list's profile. A
        // link from a Little Window stays in its page's profile, and a popup has to: Chromium
        // hosts a popup in its opener's profile. nil is the Default profile.
        if let opener {
            state.profileID = app.store.profileID(path: opener.profilePath)
        } else if let fromTab, app.store.item(fromTab) != nil {
            state.profileID = app.store.profileID(item: fromTab)
        } else {
            let sid = state.targetSpaceID
            state.profileID = app.store.isIncognito(space: sid) ? nil : app.store.profile(app.store.space(sid)?.profileID)?.id
        }
        if !isPeek {
            refreshTarget()
            NotificationCenter.default.addObserver(self, selector: #selector(videoPlaybackChanged(_:)),
                                                   name: BrowserManager.visibleVideoPlaybackDidChange, object: nil)
        }
        // Chromium, or WebKit for a DRM service; a popup host takes its opener's engine.
        // Incognito: the off-the-record profile of the tab's, as the incognito window's own pages (#907).
        let profilePath = isIncognito ? fromTab.flatMap { app.store.profilePath(item: $0) } : app.store.profilePath(profile: state.profileID)
        let b = PageEngines.makeBrowser(frame: shell.page.bounds, url: url.map { $0.isEmpty ? "about:blank" : $0 }, delegate: self,
                                        incognito: isIncognito, profilePath: profilePath, opener: opener)
        attach(b)
        openedURL = url
        state.url = (url == "about:blank" ? "" : url) ?? ""
        observeBarSetting()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func attach(_ b: CraBrowser) {
        browser = b
        // Embedded (Alloy) hosting: the Chromium view lives inside the page area.
        // Chrome-style hosting delivers a window later (-browser:didCreateHostWindow:).
        let v = b.containerView
        v.frame = shell.page.bounds
        v.autoresizingMask = [.width, .height]
        shell.page.addSubview(v)
        shell.onPageFrame = { [weak self] rect in
            self?.positionHostWindow(rect)
            self?.finder.refit()
        }
        finder.pageChanged()
        if let w = b.hostWindow { attachHostWindow(w) }
    }

    /// Chrome-style hosting: the page is a frameless Chrome window; attach it
    /// as a child window over the page area and round its bottom corners.
    private func attachHostWindow(_ w: NSWindow) {
        guard let window, w.parent !== window else { return }
        // Borderless like MainWindowController's pages: a titled window gets macOS's
        // rounded corners on all four sides and a resize zone past the page's edges.
        w.styleMask.remove([.titled, .resizable])
        w.styleMask.insert(.fullSizeContentView)
        ChromiumWindowCorners.setSquare(true, for: w)
        ChromiumChildHover.setDocked(true, for: w)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovable = false
        w.hasShadow = false
        w.isOpaque = false
        w.backgroundColor = .clear
        ChromiumChildFullscreen.attach(w)
        w.contentView?.isHidden = false   // a background tab's page (MainWindowController hides it)
        // CEF hands the page window over at its own small frame: shown during a Peek's open it
        // flashed as a black block in the corner.
        // A Peek waiting on its tab shows it when it is back (unparkPeek).
        if openingPeek || isParked || isCard { w.contentView?.isHidden = true }
        w.ignoresMouseEvents = isParked || isCard
        window.addChildWindow(w, ordered: .above)
        syncFloatingBar()
        ChromiumChildFocus.attach(w)
        layoutPageWindows()
        w.orderFront(nil)
        rejoinPage()
        // The command bar and the spaces popup stay above the page window.
        if commandPanel.parent === window { window.removeChildWindow(commandPanel); window.addChildWindow(commandPanel, ordered: .above) }
    }

    /// Chromium's windows hung on this one: the page's and, docked, its DevTools' under it. They
    /// hide, fade and let clicks through together.
    private var pageWindows: [NSWindow] {
        guard let window else { return [] }
        return [devToolsView?.window, browser?.hostWindow].compactMap { $0 }.filter { $0.parent === window }
    }

    private func layoutPageWindows() { positionHostWindow(shell.convert(shell.page.frame, to: nil)) }

    /// Lays Chromium's windows over the page area (`rectInWindow`): the page's own over all of it,
    /// or, with DevTools docked, their window over it and the page where their frontend left room.
    private func positionHostWindow(_ rectInWindow: NSRect) {
        guard let window, !rectInWindow.isEmpty else { return }
        let area = window.convertToScreen(rectInWindow)
        var page = area
        // The Chromium engine has no Chrome window per page: its docked frontend comes into the card under the page's
        // view, over the whole area, and the page's view goes where the frontend left room (EmbeddedDevTools).
        let besidePage = EmbeddedDevTools.applies(to: browser)
        if besidePage, devToolsDocked, let dev = devToolsView?.window, let v = browser?.containerView, let parent = v.superview,
           let holder = EmbeddedDevTools.embed(dev, in: parent, below: v) {
            let frame = parent.convert(window.convertFromScreen(area), from: nil)
            if holder.frame != frame { holder.frame = frame }
            if let hole = devToolsPlaceholder { page = hole.pageRect(in: area) }
        } else if let view = devToolsView, let dev = view.window, dev.parent === window {
            place(dev, at: area, corners: .bottom)
            if let hole = devToolsPlaceholder { page = hole.pageRect(in: area) }
            if let cv = dev.contentView, view.frame != cv.bounds { view.frame = cv.bounds }
        }
        if besidePage, let v = browser?.containerView, let parent = v.superview {
            let frame = parent.convert(window.convertFromScreen(page), from: nil)
            if v.frame != frame { v.frame = frame }
        }
        guard let w = browser?.hostWindow, w.parent === window else { return }
        // The window's bottom corners are the page's only where it reaches them: beside DevTools
        // its edge is straight.
        place(w, at: page, corners: AreaCorners.shared(by: page, with: area).intersection(.bottom))
    }

    private func place(_ w: NSWindow, at onScreen: NSRect, corners: AreaCorners) {
        if w.frame != onScreen { w.setFrame(onScreen, display: true) }
        // Chrome leaves its content view where the title bar ended (22 pt down), which
        // showed as a strip above the page and cut off its bottom.
        let full = NSRect(origin: .zero, size: onScreen.size)
        if let cv = w.contentView, cv.frame != full { cv.frame = full }
        // Chromium can restore its own style mask (fullscreen, display changes).
        if w.styleMask.contains(.titled) || w.styleMask.contains(.resizable) {
            w.styleMask.remove([.titled, .resizable])
            ChromiumWindowCorners.setSquare(true, for: w)
        }
        guard let cv = w.contentView else { return }
        cv.wantsLayer = true
        guard let layer = cv.layer else { return }
        if layer.cornerCurve != .continuous { layer.cornerCurve = .continuous }
        if !layer.masksToBounds { layer.masksToBounds = true }
        if layer.cornerRadius != shell.pageCornerRadius { layer.cornerRadius = shell.pageCornerRadius }
        // Chromium's content view is flipped, so its layer's MaxY edge is the bottom.
        var mask: CACornerMask = []
        if corners.contains(.bottomLeft) { mask.insert(cv.isFlipped ? .layerMinXMaxYCorner : .layerMinXMinYCorner) }
        if corners.contains(.bottomRight) { mask.insert(cv.isFlipped ? .layerMaxXMaxYCorner : .layerMaxXMinYCorner) }
        if layer.maskedCorners != mask { layer.maskedCorners = mask }
    }

    func focusPage() {
        guard let b = browser else { return }
        if let w = b.hostWindow, w.parent === window {
            w.makeKey()
            ChromiumPageFocus.focus(w)
        } else if b.hostWindow == nil, !(b is WebKitBrowser), let window, b.containerView.window === window {
            // The Chromium engine: the page's view is in this window, which takes the keys itself.
            window.makeKey()
            if let render = EmbeddedPages.renderView(in: b.containerView) { window.makeFirstResponder(render) }
        }
        b.setFocused(true)
        browsersBehind.putBack(clickedIfKey: true)
        // Focusing the page moves Chrome's hidden window over to this one (FollowWindow in the
        // engine's bridge.mm), and AppKit rebuilds the ordering group of the browser window it left:
        // the browser window rose over this one as it finished growing in (#500). It comes back on
        // top, with the page keeping the keys.
        if !isPeek, let window, window.isVisible { window.orderFront(nil) }
    }

    /// The browser windows another app's window covered before this window came up for a link (#607).
    var browsersBehind = BrowserWindowsBehind.none

    /// Cra coming forward for a link raises the browser window (its main window then), and focusing the page moves
    /// Chrome's hidden window out of it (#500): the browser window goes back as the window shows, as the page takes
    /// focus, once it has grown in and 300 ms later, then this window forgets it.
    private func putBrowserWindowsBackOnceShown() {
        browsersBehind.putBack(clickedIfKey: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.browsersBehind.putBack(clickedIfKey: true)
            self?.browsersBehind = .none
        }
    }

    /// Shows the window without making it key (a link opened in the background).
    func orderFrontInBackground() {
        window?.orderFront(nil)
        rejoinPage()
        cameUp()
    }

    /// The page window is an ordinary window, which can't join another app's full-screen
    /// Space: shown before this window, or by Chromium before it hands it over, it lands on the
    /// desktop, and making it key switched Spaces (#186). Ordered in again as this window's
    /// child, it joins this window's Space.
    private func rejoinPage() {
        guard let window, window.isVisible, window.isOnActiveSpace else { return }
        // DevTools first, so the page's window ends above them.
        let away = pageWindows.filter { !$0.isOnActiveSpace }
        guard !away.isEmpty else { return }
        for w in away {
            window.removeChildWindow(w)
            w.orderOut(nil)
            window.addChildWindow(w, ordered: .above)
            w.orderFront(nil)
        }
        // Only DevTools were away: the page's window goes back over them, without leaving the
        // screen (ordered out and back, Chromium scrolls the page to the top).
        if let host = browser?.hostWindow, host.parent === window, !away.contains(where: { $0 === host }) {
            window.removeChildWindow(host)
            window.addChildWindow(host, ordered: .above)
        }
        if commandPanel.parent === window { window.removeChildWindow(commandPanel); window.addChildWindow(commandPanel, ordered: .above) }
    }

    /// Where the window lands: centred on the screen under the pointer, cascaded
    /// off other little windows.
    private func placeWindow() {
        guard let window else { return }
        let vf = placementScreen.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, vf.width - 40)
        frame.size.height = min(frame.height, vf.height - 40)
        let n = CGFloat(app.littleWindows.count)
        frame.origin = NSPoint(x: vf.midX - frame.width / 2 + n * 24, y: vf.midY - frame.height / 2 - n * 24)
        frame.origin.x = min(max(vf.minX, frame.origin.x), vf.maxX - frame.width)
        frame.origin.y = min(max(vf.minY, frame.origin.y), vf.maxY - frame.height)
        window.setFrame(frame, display: false)
    }

    /// The screen a new Little Window opens on: the one under the pointer (in a test instance, its display).
    private var placementScreen: NSScreen {
        let mouse = NSEvent.mouseLocation
        return TestScreen.littleScreen ?? TestScreen.screen ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    // MARK: ⌥⌘N's card (#337)

    private func enterCard() {
        guard let window else { return }
        isCard = true
        shell.isCard = true
        shell.hidesBar = true
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(type)?.isHidden = true }
        // Arc's card isn't resized; its edges would offer it.
        window.styleMask.remove(.resizable)
        window.minSize = LittleCard.size
        window.setFrame(LittleCard.frame(in: placementScreen.visibleFrame), display: false)
    }

    /// A row opened a page: the same window takes its full size at once (Arc: in one frame, no
    /// animation), its top-right corner where the card's was, with the strip, the traffic lights and
    /// the page.
    private func expandCard() {
        guard isCard, let window else { return }
        isCard = false
        commandHost.card = nil
        commandPanel.appearance = nil
        shell.isCard = false
        shell.hidesBar = false
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(type)?.isHidden = false }
        window.styleMask.insert(.resizable)
        window.minSize = LittleMetrics.minSize
        let screen = window.screen ?? placementScreen
        window.setFrame(LittleCard.expanded(from: window.frame, to: openSize, in: screen.visibleFrame), display: true)
        for w in pageWindows {
            w.ignoresMouseEvents = false
            w.contentView?.isHidden = false
        }
        // A bar still open (the page navigated on its own) goes back to the browser window's look.
        if commandBar.isOpen { commandBar.close() }
        syncFloatingBar()
    }

    /// Esc, the ✕, focus elsewhere, or a row that opens no page (a tab in the browser window, a
    /// command): the card fades out in 190 ms and closes.
    private func dismissCard() {
        guard isCard, !cardFading, let window, window.isVisible else { return }
        cardFading = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = LittleCard.fadeDuration
            window.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self else { return }
            self.closeWindow()
        }
    }

    // MARK: Floating toolbar (GitHub #435, a Peek's #493)

    /// Out or away, from the pointer's samples (ToolbarAutoHide, as the browser window's bar).
    private var barTracker = ToolbarAutoHideTracker()
    /// The tracker's next look without the pointer moving: when the pointer's wait in the strip, or
    /// away from the bar, is over. Nothing else runs on a timer: the window's own pointer events are
    /// the samples.
    private var barLook: Timer?

    private func stopBarLook() {
        barLook?.invalidate()
        barLook = nil
    }

    /// Settings ▸ Links' switch for this kind of window, followed while the window is open: the Little
    /// Window's, or a Peek's own (#493).
    private func observeBarSetting() {
        let peek = isPeek
        observeChanges(of: { [weak self] in
            self.map { peek ? $0.store.settings.autoHidePeekToolbar : $0.store.settings.autoHideLittleWindowToolbar } ?? false
        }) { [weak self] _ in
            self?.syncPeekBar()
            self?.syncFloatingBar()
        }
        // Where the address is (#648): with it in the sidebar the card has no bar, and the field follows the Peek.
        guard peek else { return }
        observeChanges(of: { [weak self] in self?.store.settings.showToolbar ?? false }) { [weak self] _ in
            self?.syncPeekBar()
            self?.syncFloatingBar()
            self?.peekParent?.syncPeekAddress()
        }
    }

    /// A Peek's card has its own bar with the address in the toolbar, or with #493's switch on; with the
    /// address in the sidebar the sidebar's field stands for it (PeekAddress, #648). An easel never has one.
    private func syncPeekBar() {
        guard isPeek else { return }
        let hides = !PeekAddress.cardHasBar(showToolbar: store.settings.showToolbar, autoHidePeekToolbar: store.settings.autoHidePeekToolbar,
                                            easel: browser is EaselBrowser)
        if shell.hidesBar != hides { shell.hidesBar = hides }
    }

    /// Whether the bar floats over the page now: the switch is on and the page is this window's own view.
    func syncFloatingBar() {
        let devToolsOpen = devToolsView != nil, pageInOwnWindow = browser?.hostWindow != nil
        let floats = isPeek
            ? ToolbarAutoHide.peekFloats(enabled: store.settings.autoHidePeekToolbar, hasBar: !shell.hidesBar, pageFullscreen: pageFullscreen,
                                         devToolsOpen: devToolsOpen, pageInOwnWindow: pageInOwnWindow)
            : ToolbarAutoHide.littleWindowFloats(enabled: store.settings.autoHideLittleWindowToolbar, card: isCard, peek: false,
                                                 pageFullscreen: pageFullscreen, devToolsOpen: devToolsOpen, pageInOwnWindow: pageInOwnWindow)
        guard shell.floatsBar != floats else { return }
        barTracker.reset()
        stopBarLook()
        shell.floatsBar = floats
        syncTrafficLights(animated: false)
        syncBarFocusWatch()
    }

    /// The window's first responder, watched while the bar floats: Tab onto a Peek's bar button brings it out.
    private var barFocusWatch: NSKeyValueObservation?

    private func syncBarFocusWatch() {
        guard shell.floatsBar, let window else {
            barFocusWatch = nil
            return
        }
        if barFocusWatch == nil {
            barFocusWatch = window.observe(\.firstResponder) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.barFocusChanged() }
            }
        }
        barFocusChanged()
    }

    /// Whether one of the floating bar's buttons has the keyboard focus.
    private var barHasFocus: Bool {
        guard shell.floatsBar, let view = window?.firstResponder as? NSView else { return false }
        return view.isDescendant(of: shell.toolbarHost)
    }

    /// The focus came to the floating bar (out at once) or left it (the usual wait, then away). The window
    /// reports one change more than once: only a change of focus counts, or a report that changed nothing
    /// would call off the look the tracker asked for.
    private func barFocusChanged() {
        let inBar = barHasFocus
        guard shell.floatsBar, inBar != barTracker.focused else { return }
        apply(barTracker.focus(inBar, at: ProcessInfo.processInfo.systemUptime))
    }

    /// The shell saw the pointer move over the window (nil: it left). The page is a view in the
    /// window, so the shell's tracking area sees the pointer over the page too, whether Cra is active
    /// or not: a Little Window over another app brings its bar out as well. A Peek's window is its card.
    private func barPointerMoved(to p: NSPoint?) {
        guard shell.floatsBar else { return }
        sampleBar(at: p ?? pointerInShell)
    }

    /// Something that held the bar out closed (the "Open in" list, the command bar): one more look,
    /// since the pointer may be away by now without moving again.
    private func barHoldEnded() {
        guard shell.floatsBar, barTracker.shown else { return }
        sampleBar(at: pointerInShell)
    }

    private var pointerInShell: NSPoint {
        guard let window else { return .zero }
        return shell.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    }

    /// The bar's height: Little Arc's strip, or a Peek card's own 32 pt bar.
    private var floatingBarHeight: CGFloat { isPeek ? PeekLayout.barHeight : LittleMetrics.barHeight }

    private func sampleBar(at p: NSPoint) {
        let where_ = ToolbarAutoHide.classify(p, card: shell.page.frame, container: shell.bounds, barHeight: floatingBarHeight,
                                              shown: barTracker.shown)
        apply(barTracker.sample(where_, held: barHeld, at: ProcessInfo.processInfo.systemUptime))
    }

    /// A button held down (a drag begun on the bar), the "Open in" list or the command bar keeps the bar out.
    private var barHeld: Bool {
        barTracker.shown && (NSEvent.pressedMouseButtons != 0 || state.popupOpen || commandBar.isOpen)
    }

    /// The bar shows what the tracker says; `due` is when the tracker wants another look.
    private func apply(_ due: TimeInterval?, animated: Bool = true) {
        let wasOut = shell.barRevealed
        shell.setBarRevealed(barTracker.shown, animated: animated)
        if wasOut != shell.barRevealed {
            syncTrafficLights(animated: animated)
            finder.refit()
        }
        stopBarLook()
        guard let due else { return }
        barLook = Timer.scheduledTimer(withTimeInterval: max(0, due - ProcessInfo.processInfo.systemUptime), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.shell.floatsBar else { return }
                self.apply(self.barTracker.tick(held: self.barHeld, at: ProcessInfo.processInfo.systemUptime))
            }
        }
    }

    /// The traffic lights sit in the bar: they go with it and come back with it.
    private func syncTrafficLights(animated: Bool) {
        guard let window, !isPeek, !isCard else { return }
        let shown = !shell.barAway
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        guard animated else {
            for b in buttons { b.isHidden = !shown; b.alphaValue = 1 }
            return
        }
        if shown { for b in buttons { b.alphaValue = 0; b.isHidden = false } }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = shown ? ToolbarAutoHide.revealDuration : ToolbarAutoHide.hideDuration
            for b in buttons { b.animator().alphaValue = shown ? 1 : 0 }
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.shell.barAway == !shown else { return }
                for b in buttons { b.isHidden = !shown; b.alphaValue = 1 }
            }
        })
    }

    /// For `cra://debug?littleToolbar=…`: `out` and `in` put the floating bar there, `at:x,y` (from the
    /// window's top left) says what a pointer there is to the bar; anything else is a label. Each logs
    /// the command and where the bar and the page are.
    func debugToolbar(_ command: String) {
        switch command {
        case "out":
            barTracker.bringOut()
            apply(nil, animated: false)
        case "in":
            barTracker.reset()
            apply(nil, animated: false)
        // The keyboard focus on the bar's leftmost button that takes it, as Tab puts it there with Full
        // Keyboard Access (a Peek's bar), and away from the bar again.
        case "focus":
            func buttons(in v: NSView) -> [NSView] {
                v.subviews.flatMap { ($0 is ToolbarGlyphButton || $0 is ToolbarURLButton) ? [$0] : buttons(in: $0) }
            }
            let first = buttons(in: shell.toolbarHost).filter { !$0.isHiddenOrHasHiddenAncestor && $0.acceptsFirstResponder }
                .min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
            if let first { window?.makeFirstResponder(first) }
        case "blur": window?.makeFirstResponder(nil)
        // A click on "Open in <space>" (not its ⌄), through the bar's own mouseUp, as a pointer's would (#852).
        case "clickOpen":
            let clicked = (shell.toolbarHost as? LittleToolbarView)?.debugClickOpen() ?? false
            CraLog.note("littleToolbar clickOpen: \(clicked ? "clicked" : "no button")")
            return
        // One pointer sample from the page's bottom left, as when the pointer has left the bar: the real
        // pointer of a background copy can be anywhere, the bar included.
        case "away": sampleBar(at: NSPoint(x: shell.page.frame.minX + 1, y: shell.page.frame.minY + 1))
        default: break
        }
        shell.layoutSubtreeIfNeeded()
        let line: String
        if command.hasPrefix("at:"), let window {
            let g = command.dropFirst(3).split(separator: ",").compactMap { Double($0) }
            let p = g.count == 2 ? shell.convert(NSPoint(x: g[0], y: window.frame.height - g[1]), from: nil) : .zero
            let where_ = ToolbarAutoHide.classify(p, card: shell.page.frame, container: shell.bounds, barHeight: floatingBarHeight,
                                                  shown: barTracker.shown)
            line = "littleToolbar \(command): \(where_) out=\(barTracker.shown ? 1 : 0)"
        } else {
            let page = shell.page.frame
            line = "littleToolbar \(command): floats=\(shell.floatsBar ? 1 : 0) out=\(barTracker.shown ? 1 : 0) "
                + "pageTop=\(Int(shell.bounds.maxY - page.maxY)) page=\(Int(page.height))/\(Int(shell.bounds.height)) "
                + "barHidden=\(shell.barInSight ? 0 : 1) "
                + "lights=\(window?.standardWindowButton(.closeButton)?.isHidden == false ? 1 : 0) focus=\(barHasFocus ? 1 : 0)"
        }
        CraLog.note(line)
    }

    /// For cra://debug?littleShown: whether the window is the card, its size, and how far its
    /// top-right corner is from its screen's visible area's (#337).
    var debugCard: String {
        guard let window else { return "card=-" }
        let f = window.frame, vf = (window.screen ?? placementScreen).visibleFrame
        return String(format: "card=%d size=%.0fx%.0f corner=%.0f,%.0f strip=%d lights=%d", isCard ? 1 : 0, f.width, f.height,
                      vf.maxX - f.maxX, vf.maxY - f.maxY, shell.hidesBar ? 0 : 1,
                      window.standardWindowButton(.closeButton)?.isHidden == false ? 1 : 0)
    }

    /// For cra://debug?devToolsShown: the page's DevTools as they are on screen, read from Chromium's
    /// windows. `docked`: their window hangs on this one and covers the page area, with the page's
    /// own window inside it and smaller (the frontend's split). `pageFills`: the page has the whole
    /// area (#348).
    var debugDevTools: String {
        guard let window else { return "peek=\(isPeek ? 1 : 0) open=-" }
        let area = window.convertToScreen(shell.convert(shell.page.frame, to: nil))
        func same(_ a: NSRect, _ b: NSRect) -> Bool {
            abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
        }
        // The page's Chrome window (CEF), else its view in this window (the Chromium engine).
        let page: NSRect = {
            if let host = browser?.hostWindow { return host.parent === window ? host.frame : .zero }
            guard let view = browser?.containerView, view.window === window, !view.isHiddenOrHasHiddenAncestor else { return .zero }
            return window.convertToScreen(view.convert(view.bounds, to: nil))
        }()
        var out = "peek=\(isPeek ? 1 : 0) parked=\(isParked ? 1 : 0) open=\(browser?.hasDevTools == true ? 1 : 0)"
        if let dev = browser?.devToolsWindow {
            let split = area.insetBy(dx: -1, dy: -1).contains(page) && (page.width < area.width - 1 || page.height < area.height - 1)
            // Over the area with the page in its hole: Chrome's docked frontend in a window of its own (CEF), or in
            // this window's card under the page's view (the engine, EmbeddedDevTools).
            let holder = EmbeddedDevTools.holder(of: dev).flatMap { $0.window === window ? $0 : nil }
            let frame = holder.map { window.convertToScreen($0.convert($0.bounds, to: nil)) } ?? dev.frame
            let attached = holder != nil || dev.parent === window
            let shown = holder.map { !$0.isHiddenOrHasHiddenAncestor && window.isVisible && window.alphaValue > 0 }
                ?? (dev.isVisible && dev.alphaValue > 0 && dev.contentView?.isHidden == false)
            out += " docked=\(attached && same(frame, area) && split ? 1 : 0)"
                + " shown=\(shown ? 1 : 0)"
                + String(format: " size=%.0fx%.0f", frame.width, frame.height)
        }
        // focus=devtools: the docked frontend is this window's first responder; panel=: the panel it last said it shows.
        let responder = window.firstResponder as? NSView
        let holder = EmbeddedDevTools.holder(of: browser?.devToolsWindow).flatMap { $0.window === window ? $0 : nil }
        let focus = holder.flatMap { h in responder.map { $0.isDescendant(of: h) } } == true ? "devtools"
            : browser.flatMap { b in responder.map { $0.isDescendant(of: b.containerView) } } == true ? "page" : "other"
        return out + " pageFills=\(same(page, area) ? 1 : 0)" + String(format: " area=%.0fx%.0f", area.width, area.height)
            + " focus=\(focus) panel=\(devTools.panel ?? "-")"
    }

    /// cra://debug?littleCard=<step>: `go:<typed>` is Return on what was typed in the card's bar,
    /// `close` is Esc (#337).
    func debugCardStep(_ step: String) {
        if step == "close" { commandBar.close(); return }
        if step.hasPrefix("go:") { handleCommit(nil, typed: String(step.dropFirst(3)), mode: .newTab) }
    }

    /// Arc grows the window from a small rectangle under the pointer to its
    /// full frame in about 120 ms (content laid out at full size, no fade).
    func show() {
        guard let window else { return }
        browsersBehind.putBack(clickedIfKey: false)
        if isCard {
            // Arc's card is on screen at its size from its first frame (98 % of it, settling within
            // 100 ms), the bar already in it.
            window.makeKeyAndOrderFront(nil)
            rejoinPage()
            NSApp.activate(ignoringOtherApps: true)
            openCommandBar()
            putBrowserWindowsBackOnceShown()
            return
        }
        let final = window.frame
        let mouse = NSEvent.mouseLocation
        var start = NSRect(x: mouse.x - 24, y: mouse.y - 15, width: 48, height: 30)
        start.origin.x = min(max(final.minX, start.minX), final.maxX - start.width)
        start.origin.y = min(max(final.minY, start.minY), final.maxY - start.height)
        // Content stays laid out at the full size (Arc clips it); a Chrome page
        // window would stick out of the growing frame, so it waits until the end.
        shell.frozenSize = final.size
        let host = browser?.hostWindow
        if let host, host.parent === window { host.alphaValue = 0 }   // orderOut would detach the child
        window.setFrame(start, display: false)
        window.makeKeyAndOrderFront(nil)
        rejoinPage()
        NSApp.activate(ignoringOtherApps: true)
        // NSWindow frame animation (animationResizeTime is overridden to 120 ms).
        window.setFrame(final, display: true, animate: true)
        shell.frozenSize = nil
        shell.needsLayout = true
        shell.layoutSubtreeIfNeeded()
        if let host, host.parent === window { host.alphaValue = 1 }
        // A popup host has no URL until Chromium navigates it, but it is a page
        // all the same: the command bar would cover a sign-in popup.
        if hasPage || isPopupHost { focusPage() } else { openCommandBar() }
        putBrowserWindowsBackOnceShown()
        cameUp()
    }

    // MARK: Peek

    /// The click catcher, the Peek and its buttons, in their order above the parent's other children.
    var peekWindows: [NSWindow] { isParked ? [] : [dim, window, controls].compactMap { $0 } }

    /// Arc's Peek: the card grows out of the link clicked in `tabID`'s page (without one, from the
    /// whole area right of the sidebar) to its own frame, its buttons riding its corner, while the
    /// page behind fades to 28 % (GitHub #204). The motion is PeekTransition's pictures on Core
    /// Animation; the real card and buttons wait at their places, invisible, and take over when it
    /// lands.
    /// `reopenedAt`: ⇧⌘T brought it back with the pointer there (screen coordinates): it grows from the pointer and
    /// closes back into it, not from a link (#944).
    func showAsPeek(fromTab tabID: UUID?, reopenedAt pointer: NSPoint? = nil) {
        guard let window, let parent = peekParent, let pw = parent.window else { return }
        let dim = PeekDimPanel(covering: parent.peekDismissArea(), of: pw,
                               onClick: { [weak self] in self?.attemptPeekClose(.background) },
                               onScroll: { [weak self] in self?.peekScrolled($0) })
        self.dim = dim
        pw.addChildWindow(dim, ordered: .above)
        dim.orderFront(nil)
        // Arc's Peek of an easel (Library ▸ Easels, 8 Nov 2026): no toolbar, the canvas on #0B0B0B,
        // and only ✕ and ⤢ beside it.
        let easel = browser as? EaselBrowser
        easel?.usePeekLook()
        // The card's page under its own bar, or under one that floats (#493), or under none with the
        // address in the sidebar (#648).
        syncPeekBar()
        syncFloatingBar()
        var buttons: [PeekControlsPanel.Button] = [
            .init(control: .close, symbol: "xmark", help: "Close (⌘W)") { [weak self] in self?.attemptPeekClose(.closeButton) },
            .init(control: .expand, symbol: "arrow.up.left.and.arrow.down.right", help: "Expand (⌘O)") { [weak self] in
                self?.expandPeek(commandClick: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            },
        ]
        if easel == nil {
            buttons.append(.init(control: .addToSplit, symbol: "square.split.2x1", help: "Add To Split") { [weak self] in self?.promoteToSplit() })
        }
        let controls = PeekControlsPanel(buttons: buttons)
        self.controls = controls
        controls.place(parent.peekButtonFrames(), theme: parent.focusedSpace.theme)
        controls.alphaValue = 0
        window.alphaValue = 0
        window.setFrame(parent.peekFrame(), display: false)
        shell.layoutSubtreeIfNeeded()
        pw.addChildWindow(window, ordered: .above)
        pw.addChildWindow(controls, ordered: .above)
        parent.peekWindowsAttached()
        pw.makeMain()
        controls.orderFront(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        openingPeek = true
        // The sidebar's address field takes the Peek's page (#648).
        parent.syncPeekAddress()
        // Hidden, not transparent: Chromium sets its page window's alpha back to 1 as it shows it.
        for w in pageWindows { w.contentView?.isHidden = true }
        if hasPage || isPopupHost { focusPage() } else { openCommandBar() }
        // The card waits, invisible at its place, for the link it grows out of (at most
        // PeekSource.wait); a close meanwhile ends it unseen (closePeekAnimated).
        parent.peekSource(fromTab: tabID, reopenedAt: pointer) { [weak self] source in
            guard let self, let window = self.window, let controls = self.controls, self.openingPeek, !self.closingPeek else { return }
            self.peekSource = source
            let t = PeekTransition(over: pw, card: pw.convertFromScreen(window.frame), cardImage: PeekTransition.picture(of: self.shell),
                                   column: pw.convertFromScreen(controls.frame), columnImage: controls.contentView.flatMap { PeekTransition.picture(of: $0) },
                                   source: source?.rect ?? pw.convertFromScreen(parent.peekArea()), sourceImage: source?.image)
            self.transition = t
            // Next turn, with the panel on its way to the screen.
            DispatchQueue.main.async { [weak self, weak t] in
                guard let self, let t, self.transition === t, !self.closingPeek else { return }
                // A Peek gone by then (Expand, Add To Split, a close) never veils the page, nor
                // one waiting on its tab.
                let peek = self.peekID
                DispatchQueue.main.asyncAfter(deadline: .now() + PeekTransition.lead) { [weak self, weak parent] in
                    guard self?.isParked != true else { return }
                    parent?.showPeekVeil(for: peek)
                }
                self.landPeek(t)
            }
        }
    }

    private func landPeek(_ t: PeekTransition) {
        t.open { [weak self, weak t] in
            guard let self, let window = self.window, !self.closingPeek else { return }
            self.openingPeek = false
            window.alphaValue = 1
            for w in self.pageWindows { w.contentView?.isHidden = false }
            self.controls?.alphaValue = 1
            // The real card is on screen a frame later; the picture goes after it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                t?.remove()
                if self.transition === t { self.transition = nil }
            }
        }
    }

    /// Another tab came on screen in the window (#242): Arc keeps a Peek per tab
    /// (`modalByWindowContent`), so it waits out of sight, its page as it was, until its tab is
    /// back (PeekPresence). The page behind comes back at once, as the tab switch is.
    func parkPeek() {
        guard isPeek, !isParked, !closingPeek, let window, let parent = peekParent else { return }
        isParked = true
        closeCapture()
        openingPeek = false
        transition?.remove()
        transition = nil
        endSwipe()
        tooltipTimer?.invalidate(); hideTooltip()
        closePopup()
        closeExtensions()
        commandBar.close()
        finder.close()
        for w in [dim, controls].compactMap({ $0 }) {
            w.parent?.removeChildWindow(w)
            w.orderOut(nil)
        }
        // The card and its page window stay ordered in, invisible and letting clicks through to the
        // tab under them: ordered out and back, Chromium scrolled the page to the top, and the
        // reporter comes back for the next link where they left it. The page hidden, not
        // transparent: Chromium sets its window's alpha back.
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        (window as? LittleWindow)?.isParked = true
        for w in pageWindows {
            w.contentView?.isHidden = true
            w.ignoresMouseEvents = true
        }
        parent.parkPeekVeil(for: peekID)
        // The keyboard goes back to the window (also in the background, where actions follow the key window).
        if let pw = parent.window { if NSApp.isActive { pw.makeKeyAndOrderFront(nil) } else { pw.makeKey() } }
        parent.currentBrowser?.setFocused(true)
    }

    /// Its tab is on screen again: the Peek is back where it was, over the page faded behind it.
    func unparkPeek() {
        guard isParked, let window, let parent = peekParent, let pw = parent.window else { return }
        isParked = false
        // Parked while it was still opening: it lands now, without the motion.
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        (window as? LittleWindow)?.isParked = false
        for w in pageWindows {
            w.contentView?.isHidden = false
            w.alphaValue = 1
            w.ignoresMouseEvents = false
        }
        controls?.alphaValue = 1
        // The click catcher under the card, the buttons over it, all above the window's other children.
        window.parent?.removeChildWindow(window)
        for w in [dim, window, controls].compactMap({ $0 }) {
            pw.addChildWindow(w, ordered: .above)
            w.orderFront(nil)
        }
        parent.peekWindowsAttached()
        repositionPeek()
        rejoinPage()
        if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
        if hasPage || isPopupHost { focusPage() }
        parent.showPeekVeil(for: peekID, animated: false)
        parent.syncPeekAddress()
    }

    /// The tab the Peek waits on is gone (#242): the Peek goes with it, unseen and not offered
    /// back by ⇧⌘T, which reopens the tab.
    func dropPeek() {
        guard isPeek, let window, !closingPeek else { return }
        closingPeek = true
        closeCapture()
        transition?.remove()
        transition = nil
        guard windowShouldClose(window) else { return }
        window.close()
    }

    func repositionPeek() {
        guard let window, let parent = peekParent, let pw = parent.window, !closingPeek else { return }
        dim?.reposition(covering: parent.peekDismissArea(), of: pw)
        window.setFrame(parent.peekFrame(), display: true)
        controls?.place(parent.peekButtonFrames(), theme: parent.focusedSpace.theme)
    }

    /// Arc closes a Peek the way it opened, backwards: into the link it came from, where the page
    /// has it now (out to the whole area, fading, without one), as the page behind comes back. A
    /// picture of the card with its page (Chromium's own screenshot, waited for at most 80 ms)
    /// takes over from the real one. Expand and Add To Split don't animate.
    private func closePeekAnimated(then finish: @escaping () -> Void) {
        guard let window, let parent = peekParent, let pw = parent.window else { finish(); return }
        let neverShown = openingPeek && transition == nil
        closingPeek = true
        closeCapture()
        // A swipe let go far enough (#944): the card closes from where the swipe left it, its picture staying
        // there until the close's own is up.
        var swiped: (transition: PeekTransition, moment: PeekLayout.Moment)?
        if case .following(let t) = swipeLook, let m = t.swipeMoment { swiped = (t, m) } else { transition?.remove() }
        swipeLook = .none
        swipe = PeekSwipe()
        transition = nil
        // Closed while it was still finding its link: it goes without having been seen.
        if neverShown { finish(); return }
        var started = false
        // The card's screenshot and the link's place now, asked together; a swipe's picture is the card already.
        var shot: CGImage?? = swiped.map { s -> CGImage? in s.transition.cardPicture }
        // No link to look for again: the area, or the place the Peek was clicked open (#359).
        var linkNow: PeekLayout.SourceAnswer? = peekSource.map { $0.fromLink ? nil : .found($0.rect) } ?? .gone
        let start: (CGImage?) -> Void = { [weak self] page in
            guard let self, !started else { return }
            started = true
            self.closingPicture = page
            let card = pw.convertFromScreen(window.frame)
            let pageRect = self.shell.page.frame
            // Into the link where the page has it now; where it was when Chromium is late or its
            // script fails; out to the whole area, fading, only when it's gone (#682).
            let area = pw.convertFromScreen(parent.peekArea())
            let back: (rect: NSRect, image: CGImage?)
            switch PeekLayout.closeTarget(linkNow ?? .noAnswer, stored: self.peekSource?.rect ?? area, area: area) {
            case .link(let r): back = (r, self.peekSource?.image)
            case .area(let a): back = (a, nil)
            }
            let how: String = switch linkNow ?? .noAnswer {
            case _ where self.peekSource == nil: "out to the area (it opened from there)"
            case _ where self.peekSource?.fromLink == false: "back into the place it grew from"
            case .found: "into the link where it is now"
            case .noAnswer: "into the link where it was (no answer)"
            case .gone: "out to the area (the link is gone)"
            }
            CraLog.note("peek closes \(how)\(swiped == nil ? "" : " from the swipe")")
            let t = PeekTransition(over: pw, card: card,
                                   cardImage: swiped?.transition.cardPicture ?? PeekTransition.picture(of: self.shell, page: page, pageRect: pageRect),
                                   column: self.controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                                   columnImage: swiped?.transition.columnPicture ?? self.controls?.contentView.flatMap { PeekTransition.picture(of: $0) },
                                   source: back.rect, sourceImage: back.image)
            self.transition = t
            t.close(swiped: swiped?.moment) {
                finish()
                t.remove()
            }
            // The picture is on screen (the same pixels) before the real card goes, so nothing blinks.
            DispatchQueue.main.asyncAfter(deadline: .now() + PeekTransition.lead) {
                swiped?.transition.remove()
                window.alphaValue = 0
                for w in self.pageWindows { w.alphaValue = 0 }
                self.controls?.alphaValue = 0
                parent.hidePeekVeil(for: self.peekID)
            }
        }
        let ready: (Bool) -> Void = { timedOut in
            guard !started, timedOut || (shot != nil && linkNow != nil) else { return }
            start(shot ?? nil)
        }
        if let source = peekSource, source.fromLink {
            parent.peekSourceAgain(source) { answer in
                if linkNow == nil { linkNow = answer }
                ready(false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { ready(true) }
        if swiped != nil { ready(false); return }
        guard let b = browser, hasPage else { shot = .some(nil); ready(false); return }
        b.sendDevToolsMethod("Page.captureScreenshot", params: PeekLayout.screenshotParams) { result, _ in
            let image = PeekSource.image(fromScreenshot: result)
            DispatchQueue.main.async {
                if shot == nil { shot = .some(image) }
                ready(false)
            }
        }
    }

    // MARK: Swipe to dismiss (#944)

    /// Two fingers on the page around the card (PeekDimPanel). Arc tracks the swipe as AppKit's swipe tracking
    /// does, so only with System Settings' "Swipe between pages" on two fingers, as Chromium's history swipe.
    private func peekScrolled(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return }
        peekSwipe(event.phase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice)
    }

    private func peekSwipe(_ phase: NSEvent.Phase, dx: CGFloat, dy: CGFloat, inverted: Bool) {
        guard isPeek, !closingPeek, !openingPeek, !isParked else { return }
        if case .settling = swipeLook { return }
        switch phase {
        case .mayBegin:
            swipe.begin()
        case .began:
            swipe.begin()
            if swipe.move(dx: dx, dy: dy, inverted: inverted) { followSwipe() }
        case .changed:
            if swipe.move(dx: dx, dy: dy, inverted: inverted) { followSwipe() }
        case .ended, .cancelled:
            guard let outcome = swipe.end(cancelled: phase == .cancelled) else { return }
            CraLog.note("peek swipe let go at \(String(format: "%.2f", swipe.progress)): \(outcome == .close ? "closes" : "settles back")")
            switch outcome {
            case .close:
                attemptPeekClose(.swipe)
                // A Peek on a call asks first (#425): the card goes back meanwhile.
                if !closingPeek { settleSwipe(from: swipe.progress) }
            case .settle:
                settleSwipe(from: swipe.progress)
            }
        default:
            break
        }
    }

    /// The card's picture where the fingers have it. The first move makes the picture (the page's own
    /// screenshot, as a close does, at most 80 ms): it takes over from the real card, which can't scale.
    private func followSwipe() {
        switch swipeLook {
        case .following(let t):
            t.follow(swipeMoment(swipe.progress))
        case .picturing, .settling:
            break
        case .none:
            makeSwipePicture()
        }
    }

    /// The card and its buttons at `progress`, in the browser window's coordinates.
    private func swipeMoment(_ progress: Double) -> PeekLayout.Moment {
        guard let window, let pw = peekParent?.window else { return .init(frame: .zero, sourceOpacity: 0, buttonsOpacity: 1) }
        return PeekSwipe.moment(card: pw.convertFromScreen(window.frame), column: controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                                at: progress)
    }

    private func makeSwipePicture() {
        guard let window, let parent = peekParent, let pw = parent.window else { return }
        swipeLook = .picturing
        var made = false
        let make: (CGImage?) -> Void = { [weak self] page in
            guard let self, !made else { return }
            made = true
            guard case .picturing = self.swipeLook, !self.closingPeek, !self.isParked else { return }
            // Let go before the picture was ready, and not closing: nothing to show.
            guard self.swipe.state == .tracking else { self.swipeLook = .none; return }
            let card = pw.convertFromScreen(window.frame)
            let t = PeekTransition(over: pw, card: card,
                                   cardImage: PeekTransition.picture(of: self.shell, page: page, pageRect: self.shell.page.frame),
                                   column: self.controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                                   columnImage: self.controls?.contentView.flatMap { PeekTransition.picture(of: $0) },
                                   source: card, sourceImage: nil)
            self.transition = t
            self.swipeLook = .following(t)
            t.follow(self.swipeMoment(self.swipe.progress))
            // The picture is on screen before the real card goes, so nothing blinks.
            DispatchQueue.main.asyncAfter(deadline: .now() + PeekTransition.lead) { [weak self] in
                guard let self, case .following(let now) = self.swipeLook, now === t else { return }
                self.showRealCard(false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { make(nil) }
        guard let b = browser, hasPage else { make(nil); return }
        b.sendDevToolsMethod("Page.captureScreenshot", params: PeekLayout.screenshotParams) { result, _ in
            let image = PeekSource.image(fromScreenshot: result)
            DispatchQueue.main.async { make(image) }
        }
    }

    /// The real card, its page and its buttons, shown or left invisible under a swipe's picture.
    private func showRealCard(_ shown: Bool) {
        let alpha: CGFloat = shown ? 1 : 0
        window?.alphaValue = alpha
        for w in pageWindows { w.alphaValue = alpha }
        controls?.alphaValue = alpha
    }

    /// Back to its place from `progress` (Arc's 0.19 s ease-out), then the real card takes over again.
    private func settleSwipe(from progress: Double) {
        guard case .following(let t) = swipeLook else { endSwipe(); return }
        swipeLook = .settling
        t.settle(from: progress) { [weak self, weak t] in
            guard let self, case .settling = self.swipeLook else { return }
            self.showRealCard(true)
            self.swipeLook = .none
            // The real card is on screen a frame later; the picture goes after it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                t?.remove()
                if self.transition === t { self.transition = nil }
            }
        }
    }

    /// The swipe is over however it went (the Peek parked or closed under it).
    private func endSwipe() {
        swipe = PeekSwipe()
        swipeLook = .none
    }

    /// `cra://debug?peekSwipe=…`: a two-finger swipe over the page around the card, `points` sideways in 10 pt
    /// steps, made of the scroll events a trackpad sends and handed to the click catcher as the window server
    /// hands them (#944). `begin`: the fingers touch first; `lift`: they let go at the end.
    func debugSwipe(_ label: String, fingersRight: Bool, points: CGFloat, begin: Bool, lift: Bool) {
        guard let dim else { CraLog.note("peek swipe \(label): no Peek"); return }
        let at = NSPoint(x: dim.frame.minX + 30, y: dim.frame.midY)
        func event(_ phase: CGScrollPhase, dx: CGFloat) -> NSEvent? {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(dx), wheel3: 0) else { return nil }
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: Double(dx))
            cg.location = CGPoint(x: at.x, y: (NSScreen.screens.first?.frame.height ?? 0) - at.y)
            return NSEvent(cgEvent: cg)
        }
        // The fingers' direction: the deltas follow the device's scroll direction setting.
        let inverted = event(.began, dx: 0)?.isDirectionInvertedFromDevice ?? true
        let step: CGFloat = 10 * (fingersRight == inverted ? 1 : -1)
        let events = (begin ? [event(.began, dx: 0)] : []) + (0..<Int(points / 10)).map { _ in event(.changed, dx: step) }
            + (lift ? [event(.ended, dx: 0)] : [])
        for e in events.compactMap({ $0 }) { dim.scroll(e) }
        CraLog.note("peek swipe \(label): \(swipeReadout()) pages=\(NSEvent.isSwipeTrackingFromScrollEventsEnabled ? 1 : 0)")
    }

    /// The swipe as it is: whether the card follows the fingers, how far, and where the picture has the card and
    /// its buttons against their places (scale, centre and column moves in points, y up).
    func swipeReadout() -> String {
        let look: String
        switch swipeLook {
        case .none: look = "none"
        case .picturing: look = "picturing"
        case .settling: look = "settling"
        case .following(let t):
            if let m = t.swipeMoment, let window, let pw = peekParent?.window {
                let card = pw.convertFromScreen(window.frame)
                let column = controls.map { pw.convertFromScreen($0.frame) } ?? .zero
                look = String(format: "following scale=%.3f dx=%+.1f dy=%+.1f column=%+.1f,%+.1f", m.frame.width / max(card.width, 1),
                              m.frame.midX - card.midX, m.frame.midY - card.midY,
                              (m.column ?? column).minX - column.minX, (m.column ?? column).maxY - column.maxY)
            } else {
                look = "following"
            }
        }
        return "state=\(swipe.state) progress=\(String(format: "%.2f", swipe.progress)) look=\(look) card=\(window.map { $0.alphaValue > 0 ? "shown" : "hidden" } ?? "-") open=\(closingPeek ? 0 : 1)"
    }

    private func endPeek() {
        guard isPeek, let dim else { return }
        self.dim = nil
        finder.close()
        transition?.remove()
        transition = nil
        dim.parent?.removeChildWindow(dim)
        dim.orderOut(nil)
        if let controls {
            controls.parent?.removeChildWindow(controls)
            controls.orderOut(nil)
            self.controls = nil
        }
        if let window, let p = window.parent { p.removeChildWindow(window) }
        peekParent?.endPeekVeil(for: peekID)
        // On its way out however it goes: Expand, Add to Split, the page's window.close() end it here, in
        // windowWillClose, with its window still visible. Unmarked, it stayed the Peek in front, and the
        // sidebar's address field kept its page for every tab after (#706). The flag syncs the field.
        if closingPeek { peekParent?.syncPeekAddress() } else { closingPeek = true }
        if !promoted, let pw = peekParent?.window, NSApp.isActive { pw.makeKeyAndOrderFront(nil) }
    }

    /// The Expand button: the page becomes a new tab, or with ⌘ held and Settings ▸ Links ▸ "⌘-click
    /// Expand opens in the tab" on, loads in the tab the Peek came from (PeekExpand, GitHub #380).
    func expandPeek(commandClick: Bool) {
        let source = peekSourceTab.flatMap { store.item($0) != nil ? $0 : nil }
        switch PeekExpand.target(commandClick: commandClick, hasSourceTab: source != nil, settings: store.settings) {
        case .newTab: promote(to: nil)
        case .sourceTab: if let source { loadInSourceTab(source) }
        }
    }

    /// The tab under the Peek navigates to the peeked page and the Peek goes, without its closing
    /// motion (Expand's own way out). The tab's history stays, so Back returns to where it was.
    private func loadInSourceTab(_ tabID: UUID) {
        guard hasPage, let parent = peekParent, let window else { return }
        let url = currentURL
        promoted = true  // the page lives on in the tab: not a closed Peek to reopen
        guard windowShouldClose(window) else { return }
        window.close()
        parent.loadPeekPage(url, inTab: tabID)
    }

    /// Add To Split: the peeked page becomes a tab and joins the tab under the Peek as a split
    /// pane, live as it is (Arc's openInSplit).
    func promoteToSplit() {
        guard let b = browser, hasPage, let parent = peekParent, let source = parent.selectedTabID else { return }
        guard parent.canAddPane(to: source) else {
            parent.showToast("Cannot Add New Pane")
            return
        }
        closePopup()
        commandBar.close()
        let sid = store.spaceID(ofItem: source) ?? parent.focusedSpaceID
        // Arc leaves a pinned tab where it is: the split is a new one at the top of Today, a copy
        // of the pinned tab's page beside the peeked one.
        var partner = source
        if store.isPinned(source), store.splitContaining(source) == nil, let page = store.item(source)?.tab {
            partner = store.createTab(url: page.url, title: page.savedTitle, in: sid, select: false, window: parent.windowID).id
        }
        let tab = store.createTab(url: b.currentURL, title: b.currentTitle, in: sid, select: false, window: parent.windowID)
        if let favicon, let key = FaviconKey.key(for: b.currentURL) { app.favicons.store(favicon, forKey: key, persist: !isIncognito) }
        movePage(b, to: tab.id, in: parent)
        parent.joinSplit(tab.id, with: partner)
    }

    // MARK: Command bar (Arc: clicking the pill or ⌘L opens the command bar in the window)

    func openCommandBar() {
        guard let window else { return }
        tooltipTimer?.invalidate(); hideTooltip()
        closeCapture()
        closePopup()
        let prefill = hasPage ? currentURL : nil
        // Suggestions come from the normal profile even when an incognito window was in front.
        app.useNormalWindow()
        commandBar.theme = store.focusedSpace.theme.shown
        commandBar.focusedSpaceID = store.focusedSpaceID
        commandBar.spaceShown = isPeek ? nil : state.targetSpaceID
        commandBar.window = isPeek ? .peek : .littleWindow
        commandBar.open(mode: hasPage ? .editURL : .newTab, prefill: prefill)
        commandBar.attached = false
        commandBar.panelWidth = isCard ? window.frame.width - 2 * LittleMetrics.edgeInset
            : min(LittleMetrics.commandBarWidth, window.frame.width - 40)
        // Little Arc's palette is dark whatever macOS uses, the card's bar with it.
        commandPanel.appearance = isCard ? NSAppearance(named: .darkAqua) : nil
        positionCommandPanel()
        if commandPanel.parent == nil { window.addChildWindow(commandPanel, ordered: .above) }
        commandBarOpenedAt = Date()
        commandPanel.makeKeyAndOrderFront(nil)
        observeCommandBar()
    }

    private func observeCommandBar() {
        guard !commandObserving else { return }
        commandObserving = true
        withObservationTracking {
            _ = commandBar.rowPlaces
            _ = commandBar.isOpen
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.commandObserving = false
                guard let self, self.commandBar.isOpen else { return }
                self.positionCommandPanel()
                self.observeCommandBar()
            }
        }
    }

    /// Arc puts the bar's top a third of the way down the window; in the card it is the window, inside
    /// its rim, down to its rows.
    private func positionCommandPanel() {
        guard let window else { return }
        let h = CommandBarView.height(forRows: commandBar.rowPlaces)
        let w = commandBar.panelWidth
        let wf = window.frame
        if isCard {
            let inset = LittleMetrics.edgeInset
            let bar = LittleCard.barFrame(height: h, in: wf, inset: inset)
            let radius = max(0, (window as? LittleWindow)?.systemCornerRadius ?? LittleMetrics.cornerRadius) - inset
            let card = CommandBarCard(top: radius, bottom: bar.fills ? radius : LittleCard.barBottomRadius,
                                      closeTrailing: LittleCard.closeTrailing - inset, dividerInset: LittleCard.dividerInset - inset)
            if commandHost.card != card { commandHost.card = card }
            commandPanel.setFrame(bar.frame, display: true)
            return
        }
        commandPanel.setFrame(NSRect(x: wf.midX - w / 2, y: wf.maxY - wf.height / 3 - h, width: w, height: h), display: true)
    }

    private func hideCommandPanel() {
        if commandPanel.parent != nil { window?.removeChildWindow(commandPanel) }
        let panel = commandPanel!
        let bar = commandBar
        // Not tied to self: the window may be closing (promotion), and the panel must still go.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            if !bar.isOpen { panel.orderOut(nil); panel.level = .floating }
        }
        guard window?.isVisible == true else { return }
        // Once the bar has closed, the toolbar it held out may go (#435).
        DispatchQueue.main.async { [weak self] in self?.barHoldEnded() }
        if isCard {
            // The bar closes before its row runs: a row that opens a page expands the card by then.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCard, !self.commandBar.isOpen else { return }
                self.dismissCard()
            }
            return
        }
        // Lost to another window, the keys stay there (#429).
        let lostTo = commandBarLostKeysTo
        commandBarLostKeysTo = nil
        let closing: CommandBarClosing = lostTo.map { .lostKeys(to: $0) } ?? .byBar
        guard closing.barsWindowTakesKeys else { return }
        window?.makeKeyAndOrderFront(nil)
        focusPage()
    }

    /// Another app came to the front with the bar open: it stays with what was typed (#551, as in Arc),
    /// below the other app's windows rather than floating over them.
    private func commandBarWaitsForCra() {
        if NSApp.isActive { commandPanel.makeKeyAndOrderFront(nil); return }
        commandPanel.level = .normal
    }

    /// Cra is in front again: the bar that waited takes the keys back. A click that brought Cra back
    /// closes it, as any click outside the bar does (MainWindowController.commandBarCraCameBack).
    private func commandBarCraCameBack() {
        guard commandBar.isOpen, !isCard, window?.isVisible == true, let panel = commandPanel else { return }
        panel.level = .floating
        if let e = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(e.type), e.window !== panel {
            commandBarLostTheKeys()
            return
        }
        if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
    }

    /// The bar's panel lost the keys, or a click went past it: a click in Cra closes the bar, another
    /// app coming to the front doesn't (CommandBarClosing).
    private func commandBarLostTheKeys() {
        commandPanel.keysWent(owns: { [weak self] w in
            guard let self else { return false }
            return w === self.window || w === self.popup || self.peekWindows.contains { $0 === w }
        }, finish: { [weak self] holder in
            guard let self, self.commandBar.isOpen, !self.commandPanel.isKeyWindow else { return }
            guard CommandBarClosing.closesBar(lostKeysTo: holder) else { self.commandBarWaitsForCra(); return }
            self.commandBarLostKeysTo = holder
            self.commandBar.close()
        })
    }

    private func handleCommit(_ s: Suggestion?, typed: String, mode: CommandBarMode) {
        let query = commandBar.query
        // address: what opens is an address entered, not a search; counted for the completion (#667).
        func open(_ url: String, address: Bool = false) {
            var url = url, entered = address
            // Another app's address opens that app, with no page (#604).
            switch AppLinkPrompt.openTyped(url) {
            case .load: break
            case .openApp, .refuse: return
            case .search: url = commandBar.engine.searchURL(typed); entered = false
            }
            if !isIncognito {
                store.recordQuerySelection(query: query, url: url)
                if entered { store.recordTyped(url: url, profile: state.profileID) }
            }
            navigate(url)
        }
        guard let s else {
            if typed.isEmpty { return }
            let address = SuggestionEngine.looksLikeURL(typed)
            open(address ? SuggestionEngine.urlFromInput(typed) : commandBar.engine.searchURL(typed), address: address)
            return
        }
        switch s.kind {
        case .switchToTab(let id):
            if !isIncognito { store.recordQuerySelection(query: query, url: s.url ?? "") }
            app.useNormalWindow()
            store.selectTab(id)
            app.main.showWindow(nil)
        case .archived(let id):
            app.useNormalWindow()
            store.restoreArchived(id)
            app.main.showWindow(nil)
        case .navigate:
            let address = TypedURL.navigation(typed: typed, rowURL: s.url, rowIsForTyped: typed == query)
            open(address ?? commandBar.engine.searchURL(typed), address: address != nil)
        case .search:
            open(s.url ?? commandBar.engine.searchURL(typed))
        case .history, .topDomain:
            open(s.url ?? "", address: true)
        case .command(let id):
            app.perform(id)
        case .switchSpace(let id):
            // Switching spaces in a Little Window switches its own "Open in", not the browser
            // window's space (#316); the next Little Window follows the window used last again.
            // A Peek's follows the window it covers, and an incognito space switches the window
            // as before.
            if isPeek || store.isIncognito(space: id) {
                store.focusSpace(id)
            } else {
                target.pick(id)
            }
            refreshTarget()
            // The card is its bar: it stays open, now opening into the space picked.
            if isCard { openCommandBar() }
        case .moveToSpace(let id):
            promote(to: id)
        case .moveToFolder, .revealFolder:
            break
        }
    }

    /// `cra://debug?littleCommit=<typed>`: the bar's "Switch to" row for `typed`, committed as ↩
    /// on it does; logs the rows found (#316).
    /// For `cra://debug?littleShown`: the address pill's padlock and text (#330).
    var debugReadout: String { (shell.toolbarHost as? LittleToolbarView)?.debugReadout ?? "" }

    /// `cra://debug?littleBarSwipe=<label>&fingers=right|left[&points=n]`: a two-finger swipe of `n`
    /// points (default 120) made of the scroll events a trackpad sends, given to the address bar's
    /// own scrollWheel (#495). Logs what the bar made of them; the window acts as for a real swipe.
    func debugBarSwipe(_ label: String, fingersRight: Bool, points: CGFloat) {
        guard let bar = shell.toolbarHost as? LittleToolbarView, let window else {
            CraLog.note("little bar swipe \(label): no bar")
            return
        }
        let at = shell.toolbarHost.convert(NSPoint(x: shell.toolbarHost.bounds.midX, y: shell.toolbarHost.bounds.midY), to: nil)
        func event(_ phase: CGScrollPhase, dx: CGFloat) -> NSEvent? {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(dx), wheel3: 0) else { return nil }
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            cg.location = CGPoint(x: window.frame.minX + at.x, y: (NSScreen.screens.first?.frame.height ?? 0) - window.frame.minY - at.y)
            return NSEvent(cgEvent: cg)
        }
        // The fingers' direction: the deltas follow the device's scroll direction setting.
        let inverted = event(.began, dx: 0)?.isDirectionInvertedFromDevice ?? true
        let step: CGFloat = 10 * (fingersRight == inverted ? 1 : -1)
        let events = [event(.began, dx: 0)] + (0..<Int(points / 10)).map { _ in event(.changed, dx: step) } + [event(.ended, dx: 0)]
        var swiped: LittleBarSwipe.Direction?
        let before = actions.swipe
        actions.swipe = { direction in swiped = direction; before(direction) }
        for e in events.compactMap({ $0 }) { bar.scrollWheel(with: e) }
        actions.swipe = before
        CraLog.note("little bar swipe \(label): \(swiped.map { "\($0)" } ?? "none") pages=\(NSEvent.isSwipeTrackingFromScrollEventsEnabled ? 1 : 0)")
    }

    func debugCommit(_ typed: String) {
        let shown = isPeek ? nil : state.targetSpaceID
        let rows = commandBar.engine.suggestions(for: typed, mode: .newTab, currentTabID: nil, spaceShown: shown).items
        let row = rows.first { if case .switchSpace = $0.kind { true } else { false } }
        CraLog.note("little commit \(typed): \(row?.title ?? "no Switch to row")")
        if let row { handleCommit(row, typed: typed, mode: .newTab) }
    }

    /// `cra://debug?littleRow=<text in its address>&typed=<text>`: opens this window's ⌘L bar, types `typed`
    /// (nothing lists what the bar shows before typing), logs the row for that page as the bar lists it (its
    /// kind and the words at its end) and picks it, as ↩ on it does (#599).
    func debugPickRow(containing address: String, typed: String) {
        openCommandBar()
        commandBar.setQuery(typed)
        guard let row = commandBar.result.items.first(where: { $0.url?.contains(address) == true }) else {
            CraLog.note("little row \(address): none in \(commandBar.result.items.count) rows")
            commandBar.close()
            return
        }
        let kind: String
        switch row.kind {
        case .switchToTab: kind = "tab"
        case .archived: kind = "archived"
        case .history: kind = "history"
        default: kind = "other"
        }
        CraLog.note("little row \(address): kind=\(kind) trailing=\(row.trailing ?? "none")")
        commandBar.commit(row)
    }

    /// `cra://debug?littleKey=<n>`: this window picked as Mission Control or App Exposé picks one: brought
    /// forward, made key, and its page takes the keyboard (#581).
    func debugPick() {
        window?.orderFront(nil)
        window?.makeKey()
        browser?.setFocused(true)
    }

    /// cra://debug?littleMenu=<step>: drives the "Open in" menu (#331) and logs what it shows.
    /// open (as the ⌄ or ⇧⌘O), down<n> (↓ n times), type:<text> (the filter), close.
    /// A step after the open finds the menu as it was even when another app took the keyboard between
    /// steps (the scenario runs while the Mac is in use), which rightly closes the menu: then it opens again
    /// first, and every step it is driven by gives the same menu on a fresh one.
    func debugMenu(_ step: String) {
        if popup == nil, popupClosedByFocusLoss, step.hasPrefix("down") || step.hasPrefix("type:") {
            CraLog.note("little menu \(step): closed by another app taking the keyboard, opened again")
            openPopup()
        }
        popupClosedByFocusLoss = false
        switch step {
        case "open": if popup == nil { openPopup() }
        case "close": closePopup()
        case let s where s.hasPrefix("down"): popup?.spaces?.debugMove(down: Int(s.dropFirst(4)) ?? 1)
        case let s where s.hasPrefix("type:"): popup?.spaces?.debugType(String(s.dropFirst(5)))
        default: break
        }
        var line = "chevron=\(state.showsChevron ? 1 : 0)"
        if let panel = popup, let window, let menu = panel.spaces {
            let f = panel.menuFrame, w = window.frame
            line += String(format: " menu=%.0fx%.0f top=%.0f right=%.0f ", f.width, f.height, w.maxY - f.maxY, w.maxX - f.maxX) + menu.debugState
        } else {
            line += " menu=closed"
        }
        CraLog.note("little menu \(step): \(line)")
    }

    func navigate(_ url: String) {
        let empty = !hasPage && browser?.canGoBack == false
        expandCard()
        state.url = url
        openedURL = empty ? url : nil
        // An empty window's page is about:blank: loading over it left that entry behind the first
        // page, so Back and the swipe back went to a blank page instead of closing the window
        // (#495). A new page at the address starts its history there.
        if empty { replacePage(at: url) } else { browser?.loadURL(url) }
        focusPage()
    }

    // MARK: Tooltips (Arc: navy pill under the control after a short hover, key caps for shortcuts)

    private func scheduleTooltip(for h: LittleHover) {
        tooltipTimer?.invalidate()
        hideTooltip()
        let spec: (String, [String])? = switch h {
        case .puzzle: ("Extensions", [])
        case .link: ("Copy URL", ["⇧", "⌘", "C"])
        case .chevron: ("More Spaces", [])
        default: nil
        }
        guard let spec else { return }
        tooltipTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.showTooltip(spec.0, caps: spec.1, for: h) }
        }
    }

    private func showTooltip(_ text: String, caps: [String], for h: LittleHover) {
        guard let window, state.hover == h, popup == nil, !commandBar.isOpen else { return }
        let panel = LittleTooltipPanel()
        let tip = LittleTooltipView(text: text, caps: caps)
        let size = tip.frame.size
        panel.contentView = tip
        let w = window.frame.width
        // Centred under the control; the chevron tip hugs the right edge like Arc's.
        let cx: CGFloat = switch h {
        case .puzzle: w - LittleMetrics.rightMargin - state.openButtonWidth - LittleMetrics.pillGap - 46
        case .link: w - LittleMetrics.rightMargin - state.openButtonWidth - LittleMetrics.pillGap - 15
        default: w - LittleMetrics.rightMargin - LittleMetrics.chevronWidth / 2
        }
        var x = window.frame.minX + cx - size.width / 2
        x = min(x, window.frame.maxX - size.width - 4)
        let y = window.frame.maxY - LittleMetrics.barHeight - size.height + 4
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        tooltip = panel
    }

    private func hideTooltip() {
        guard let t = tooltip else { return }
        tooltip = nil
        window?.removeChildWindow(t)
        t.orderOut(nil)
    }

    // MARK: Spaces popup (Arc: LittleBrowserMoveMenu)

    func togglePopup() {
        if popup != nil { closePopup() } else { openPopup() }
    }

    private func openPopup() {
        guard let window, popup == nil, state.showsChevron else { return }
        tooltipTimer?.invalidate(); hideTooltip()
        commandBar.close()
        let panel = LittlePopupPanel()
        // The search field's caret: dark in Arc's light menu.
        panel.appearance = NSAppearance(named: state.chromeTones(store: store).light ? .aqua : .darkAqua)
        panel.spaces = LittleSpacesPopup(state: state, store: store,
                                              onPick: { [weak self] sid in self?.closePopup(); self?.promote(to: sid) },
                                              onClose: { [weak self] in self?.closePopup() })
        panel.delegate = self
        panel.menuFrame = LittleMoveMenu.frame(rows: store.orderedSpaces.count, in: window.frame)
        window.addChildWindow(panel, ordered: .above)
        popup = panel
        state.popupOpen = true
        panel.makeKeyAndOrderFront(nil)
    }

    func closePopup() {
        guard let panel = popup else { return }
        popup = nil
        state.popupOpen = false
        window?.removeChildWindow(panel)
        panel.orderOut(nil)
        window?.makeKeyAndOrderFront(nil)
        barHoldEnded()
    }

    // MARK: Extensions menu (Arc: LittleBrowser.State.MenuType.extensions, #1157)

    /// The Chromium profile folder the page loads in.
    private var pageProfileDirectory: String { store.profile(state.profileID)?.directoryName ?? "Default" }

    /// The extensions the menu lists: those turned on in the page's profile (in incognito, those allowed there), by name.
    private var pageExtensions: [ExtensionStore.Entry] {
        let profile = pageProfileDirectory, incognito = isIncognito
        return LittleExtensionsMenu.order(ExtensionStore.shared.entries.filter { $0.isEnabled(inProfile: profile, incognito: incognito) }) { $0.name }
    }

    /// Keeps the puzzle piece's count in step with the profile's extensions (installed, removed, turned off).
    private func observeExtensions() {
        observeChanges(of: { [weak self] in self?.pageExtensions.count ?? 0 }) { [weak self] count in
            if self?.state.extensionCount != count { self?.state.extensionCount = count }
        }
    }

    private var extensionMenuOpen = false
    /// When the menu last closed because it lost the keys: a press on the puzzle piece takes them, so its mouse up
    /// would open the menu again right after closing it.
    private var extensionsLostKeysAt: TimeInterval = 0
    /// When a mouse up last opened the menu: the first click on a Little Window can bring two mouse ups a few ms
    /// apart (seen with a real click, #1157), and the second closed the menu the first had just opened.
    private var extensionsOpenedByUpAt: TimeInterval = -1

    func toggleExtensions() {
        let up = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0.timestamp : nil }
        if extensionsPanel != nil {
            if let up, up - extensionsOpenedByUpAt < 0.25 { return }
            return closeExtensions()
        }
        if up != nil, ProcessInfo.processInfo.systemUptime - extensionsLostKeysAt < 0.5 { return }
        openExtensions()
        if extensionsPanel != nil { extensionsOpenedByUpAt = up ?? -1 }
    }

    private func openExtensions() {
        guard let window, extensionsPanel == nil else { return }
        ExtensionStore.shared.reload()
        let entries = pageExtensions
        guard LittleExtensionsMenu.showsButton(extensions: entries.count) else { return }
        tooltipTimer?.invalidate(); hideTooltip()
        closePopup()
        commandBar.close()
        let profile = pageProfileDirectory
        let rows = entries.map { LittleExtensionsPopup.Row(id: $0.extensionID, name: $0.name, icon: ExtensionStore.shared.liveIcon(for: $0, profile: profile, tab: nil)) }
        let w = window.frame.width
        let mid = puzzleMidX
        let f = LittleExtensionsMenu.frame(rows: rows.count, buttonMidX: mid, stripBottom: LittleMetrics.barHeight, windowWidth: w)
        let tones = state.chromeTones(store: store)
        let panel = LittleExtensionsPanel()
        panel.appearance = NSAppearance(named: tones.light ? .aqua : .darkAqua)
        panel.popover = LittleExtensionsPopup(
            rows: rows, arrowX: LittleExtensionsMenu.arrowX(buttonMidX: mid, popoverMinX: f.minX), tones: tones,
            onRun: { [weak self] id in self?.closeExtensions(); self?.runExtension(id) },
            onMenu: { [weak self] id, event, view in self?.showExtensionMenu(id, event: event, in: view) },
            onClose: { [weak self] in self?.closeExtensions() })
        panel.delegate = self
        panel.popoverFrame = NSRect(x: window.frame.minX + f.minX, y: window.frame.maxY - f.maxY, width: f.width, height: f.height)
        window.addChildWindow(panel, ordered: .above)
        extensionsPanel = panel
        state.extensionsOpen = true
        panel.makeKeyAndOrderFront(nil)
    }

    func closeExtensions(refocus: Bool = true) {
        guard let panel = extensionsPanel else { return }
        CraLog.note("little extensions menu closed\(refocus ? "" : " (lost the keys)")")
        extensionsPanel = nil
        state.extensionsOpen = false
        window?.removeChildWindow(panel)
        panel.orderOut(nil)
        if refocus { window?.makeKeyAndOrderFront(nil) }
        barHoldEnded()
    }

    /// The puzzle piece's centre on screen (AppKit's y-up), nil while it is hidden (cra://debug?littlePuzzle).
    var puzzlePointOnScreen: NSPoint? {
        guard let window, LittleExtensionsMenu.showsButton(extensions: state.extensionCount) else { return nil }
        return NSPoint(x: window.frame.minX + puzzleMidX, y: window.frame.maxY - 8 - LittleMetrics.controlHeight / 2)
    }

    /// The puzzle piece's centre across the window (LittleToolbarView: 46 pt in from the pill's right end).
    private var puzzleMidX: CGFloat {
        (window?.frame.width ?? 0) - LittleMetrics.rightMargin - state.openButtonWidth - LittleMetrics.pillGap - 46
    }

    /// Runs extension `id` on this window's page, as its row in a normal window's menu does; its popup hangs under
    /// the puzzle piece, right edges aligned.
    private func runExtension(_ id: String) {
        guard let window else { return }
        let profile = pageProfileDirectory, incognito = isIncognito
        let available = ExtensionStore.shared.entries.filter { $0.isInstalled(inProfile: profile) }.map {
            ExtensionLaunch.Extension(id: $0.extensionID, popupPath: $0.popupPath, optionsPath: $0.optionsPath,
                                      enabled: $0.isEnabled(inProfile: profile, incognito: incognito))
        }
        let anchor = NSPoint(x: window.frame.minX + puzzleMidX + 13, y: window.frame.maxY - LittleMetrics.barHeight)
        let onWebKitPage = browser.map { PageEngines.protectedMediaService(of: $0) != nil } ?? false
        CraLog.note("little extension \(id): run")
        func fallback(_ launch: ExtensionLaunch) {
            switch launch {
            case .nothing, .runAction: break
            case .popupWindow(let url):
                ExtensionPageWindow.open(url: url, anchor: anchor, app: app, profilePath: ExtensionStore.profilePath(profile))
            case .openTab(let url): app.openInNormalWindow(url)
            }
        }
        switch ExtensionLaunch.decide(id, available: available, hasPage: browser != nil, onWebKitPage: onWebKitPage) {
        case .nothing: return
        case .runAction:
            guard let browser else { return }
            Task {
                if await !ExtensionActions.shared.run(id, on: browser, anchor: anchor, inDefaultProfile: profile == "Default"),
                   let e = available.first(where: { $0.id == id }) {
                    fallback(ExtensionLaunch.fallback(e))
                }
            }
        case let launch: fallback(launch)
        }
    }

    /// A right-click on a row: the extension's own menu, as on its pinned button (Arc's didRightClickExtension).
    private func showExtensionMenu(_ id: String, event: NSEvent, in view: NSView) {
        guard let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) else { return }
        let menu = ExtensionsMenu.actionMenu(for: e, profile: pageProfileDirectory) { [weak self] url in
            self?.closeExtensions()
            self?.app.openInNormalWindow(url)
        }
        extensionMenuOpen = true
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        extensionMenuOpen = false
    }

    /// cra://debug?littleExtensions=<label>: the puzzle piece (shown or not), the menu's readout, its frame against
    /// the window's (x from the left, y down from the top), after `press` (the puzzle's click) or `run=<id>`.
    func debugExtensions(press: Bool, click: String?, run: String?) -> String {
        var did = ""
        if let click {
            did += "clicked=\((shell.toolbarHost as? LittleToolbarView)?.debugClick(click) == true ? 1 : 0) "
        }
        if press {
            (shell.toolbarHost as? LittleToolbarView)?.layoutSubtreeIfNeeded()
            toggleExtensions()
            did += "pressed=1 "
        }
        if let run { did += "run=\(extensionsPanel?.popover?.debugRun(run) == true ? 1 : 0) " }
        let puzzle = "puzzle=\(LittleExtensionsMenu.showsButton(extensions: state.extensionCount) ? "shown" : "hidden") "
            + ((shell.toolbarHost as? LittleToolbarView)?.debugAccessory ?? "-")
        guard let panel = extensionsPanel, let popover = panel.popover, let window else { return did + puzzle + " menu=closed" }
        let f = panel.popoverFrame
        return did + puzzle + " menu=" + popover.readout
            + String(format: " at=%.1f,%.1f puzzle=%.1f", f.minX - window.frame.minX, window.frame.maxY - f.maxY, puzzleMidX)
    }

    // MARK: Promote / close

    @objc private func videoPlaybackChanged(_ notification: Notification) {
        if window?.isVisible == true { refreshTarget() }
    }

    /// A picked space stays put (#316). An automatic link uses the site's remembered space or follows
    /// the last normal window (#92). If opening there would cover video, it can use an idle window on the page's profile.
    @discardableResult
    func refreshTarget() -> MainWindowController? {
        target.forget { store.space($0) != nil }
        let preferred = target.space(lastUsed: store.focusedSpaceID(window: store.lastNormalWindowID))
        let alternate = !isPeek && target.picked == nil ? alternativeWindow(for: preferred) : nil
        let id = peekParent?.focusedSpaceID ?? alternate?.focusedSpaceID ?? preferred
        if state.targetSpaceID != id { state.targetSpaceID = id }
        return alternate
    }

    private func alternativeWindow(for space: UUID) -> MainWindowController? {
        let windows = app.mainWindows.filter { !$0.isStandalone }
        guard windows.contains(where: { $0.browsers.isShowingPlayingVideo }) else { return nil }
        let ordered = NSApp.orderedWindows.compactMap { window in windows.first { $0.window === window } }
        let preferred = SpaceWindow.window(for: space, windows: ordered.map { ($0.windowID, $0.focusedSpaceID) },
                                           lastUsed: store.lastNormalWindowID)
        // A full-screen window can put other open normal windows on another macOS desktop.
        let ranked = ordered + windows.filter { window in !ordered.contains { $0 === window } }
        let candidates = ranked.map {
            (id: $0.windowID, profile: store.profileID(space: $0.focusedSpaceID), hasPlayingVideo: $0.browsers.isShowingPlayingVideo)
        }
        let alternate = LittleWindowTarget.alternativeWindow(lastUsed: preferred, profile: state.profileID, windows: candidates)
        return windows.first { $0.windowID == alternate }
    }

    /// The space the "Open in" button names, and Tabs ▸ "Open in <space>" with it (TabsMenu).
    var openInSpace: Space { store.space(state.targetSpaceID) ?? store.focusedSpace }

    /// Move the page into a space (nil = the window's target space) as a Today
    /// tab, in the window already showing that space if there is one (Arc). The
    /// live browser goes with it, so history, scroll position and logins stay.
    func promote(to spaceID: UUID?) {
        guard let b = browser, hasPage else { return }
        closeCapture()
        (b as? EaselBrowser)?.usePageLook()
        closePopup()
        commandBar.close()
        // An incognito Peek's page stays in its incognito window, as a tab of the space it shows (#907).
        if isIncognito, let parent = peekParent {
            let tab = store.createTab(url: b.currentURL, title: b.currentTitle, in: parent.focusedSpaceID, select: true,
                                      window: parent.windowID)
            if let favicon, let key = FaviconKey.key(for: b.currentURL) { app.favicons.store(favicon, forKey: key, persist: false) }
            movedToTab = true
            movePage(b, to: tab.id, in: parent)
            parent.showWindow(nil)
            parent.window?.makeKeyAndOrderFront(nil)
            return
        }
        app.useNormalWindow()
        let alternate = spaceID == nil ? refreshTarget() : nil
        let wanted = spaceID ?? state.targetSpaceID
        let sid = store.space(wanted) != nil && !store.isIncognito(space: wanted) ? wanted : store.focusedSpaceID
        // Held: closing this window can make another browser window key, which changes app.main.
        let target = alternate ?? app.useNormalWindow(forSpace: sid)
        store.activeWindowID = target.windowID
        let tab = store.createTab(url: b.currentURL, title: b.currentTitle, in: sid, select: true, window: target.windowID)
        if let favicon, let key = FaviconKey.key(for: b.currentURL) { app.favicons.store(favicon, forKey: key, persist: !isIncognito) }
        movedToTab = true
        movePage(b, to: tab.id, in: target)
        target.showWindow(nil)
        target.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func movePage(_ page: CraBrowser, to tab: UUID, in destination: MainWindowController) {
        promoted = true
        endDevTools(of: page)
        browser = nil
        destination.browsers.adopt(page, for: tab)
        ExtensionActions.shared.watchVideoFrames(in: page)
        window?.close()
    }

    // MARK: Profile

    /// Arc's Little Arc shows the page's profile in its address pill once there is more than one
    /// (LittleBrowser.State.shouldShowProfileIndicators).
    var showsProfile: Bool { !isIncognito && !store.profiles.isEmpty }

    var profileName: String { store.profileName(state.profileID) }

    /// The indicator's menu (LittleBrowserToolbarAction.showChangeProfileMenu): every profile,
    /// the page's ticked (ChangeProfileMenuOption.isCurrent).
    func showProfileMenu(from view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let options: [(UUID?, String)] = [(nil, store.profileName(nil))] + store.profiles.map { ($0.id, $0.name) }
        for (id, name) in options {
            MenuItems.add(menu, name, on: id == state.profileID) { [weak self] in self?.changeProfile(to: id) }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.maxY + 4), in: view)
    }

    static let bypassProfileDialogKey = "shouldBypassConfirmLittleWindowProfileDialog"

    /// Arc asks first (ProfileDialogUtils.MoveKind.changeProfileInLittleWindow), with a
    /// "Don't ask again" that sets shouldBypassConfirmLittleBrowserProfileDialog.
    func changeProfile(to id: UUID?) {
        guard id != state.profileID, let window else { return }
        if UserDefaults.standard.bool(forKey: Self.bypassProfileDialogKey) { reload(inProfile: id); return }
        let alert = AppDialog(title: "Open this page in \(store.profileName(id))?",
                              message: "Each Profile has different browser data, so this webpage might look a little different.",
                              actions: [DialogAction("Change Profile"), .cancel], suppressionTitle: "Don’t ask again")
        alert.present(over: window) { [weak self, weak alert] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            if alert?.isSuppressed == true { UserDefaults.standard.set(true, forKey: Self.bypassProfileDialogKey) }
            self.reload(inProfile: id)
        }
    }

    /// `cra://debug?littleProfile=<name>`: the page moved to that profile, past the confirm `changeProfile` asks.
    func debugChangeProfile(named name: String) {
        let id = store.profiles.first { $0.name == name }?.id
        guard id != nil || name == store.profileName(nil) else { return CraLog.note("little profile \(name): no such profile") }
        let address = reload(inProfile: id)
        CraLog.note("little profile \(name): \(store.profileName(state.profileID)) at \(address ?? "-")")
    }

    /// A page can't move between profiles: a new browser in the other one loads its address, which it returns. The
    /// profile is remembered for that address's site, as Arc's domainToProfilePreferences.
    @discardableResult
    private func reload(inProfile id: UUID?) -> String? {
        guard browser != nil else { return nil }
        state.profileID = id
        refreshTarget()
        let address = LittleProfileChange.address(opened: openedURL, shown: currentURL, wentOn: browser?.canGoBack == true)
        store.prefs.siteProfiles.remember(id, for: address)
        replacePage(at: address)
        return address
    }

    /// A new page at `url` in place of this window's, in the engine the address gets (a profile
    /// change, or a navigation the other engine has to show).
    private func replacePage(at url: String) {
        guard let old = browser else { return }
        closeCapture()
        endDevTools(of: old)
        old.delegate = nil
        if let w = old.hostWindow, w.parent === window { window?.removeChildWindow(w); w.orderOut(nil) }
        old.containerView.removeFromSuperview()
        let b = PageEngines.makeBrowser(frame: shell.page.bounds, url: url, delegate: self, incognito: false,
                                        profilePath: store.profilePath(profile: state.profileID))
        attach(b)
        old.close()
        if window?.isKeyWindow == true { focusPage() }
    }

    /// A navigation the other engine has to show (ProtectedMediaSites): this window's page opens
    /// again there, a turn later (not from inside Chromium's navigation callback).
    func browser(_ browser: CraBrowser, handsOffNavigationToURL url: String, method: String) -> Bool {
        guard browser === self.browser, PageEngines.handoffTarget(from: browser, to: url, method: method) != nil else { return false }
        DispatchQueue.main.async { [weak self, weak browser] in
            guard let self, let browser, browser === self.browser else { return }
            self.state.url = url
            self.replacePage(at: url)
        }
        return true
    }

    /// Archive the page to the Library (Arc keeps closed Little Arcs there too).
    func archivePage() {
        // A Peek is a look at a link, not a page to keep.
        guard hasPage, !promoted, !isPeek else { return }
        store.archiveLittleWindowPage(url: currentURL, title: browser?.currentTitle ?? state.title, profile: state.profileID)
        if let favicon, let key = FaviconKey.key(for: currentURL) { app.favicons.store(favicon, forKey: key) }
        promoted = true  // archived once; a later close must not archive again
    }

    /// Menu / key actions while this window is key. Returns false for actions
    /// that are not the little window's (the app handles those).
    func handle(action id: String) -> Bool {
        if handleCapture(action: id) { return true }
        // A shortcut for a Peek button presses it as a click would, and the action runs at once (#385).
        if isPeek, !closingPeek, let control = PeekControl.pressed(byAction: id) { controls?.pressFromKey(control) }
        // ⌃Tab in a Peek is its browser window's: Arc switches tabs and parks the Peek (#1026).
        if PeekBrowserWindowActions.goesToBrowserWindow(id, isPeek: isPeek) { return false }
        switch id {
        // ⌘W on the card fades it out, as Esc does (#337). With the bar open over the page, ⌘W closes
        // the bar as Esc does and the window stays (#497); ⇧⌘W still closes the window.
        case "closeTab", "closeWindow":
            if isCard, !cardFading, window?.isVisible == true { dismissCard() }
            else if id == "closeTab", commandBar.isOpen { commandBar.close() }
            else if isPeek { attemptPeekClose(.closeShortcut) } else { closeWindow() }
        case "newTab", "editURL":
            // ⌘T in a Peek is the browser window's New Tab bar, with its tabs; ⌘L edits the Peek (#379).
            let opening = CommandBarOpening.of(id == "newTab" ? .newTab : .editURL, in: isPeek ? .peek : .littleWindow, hasPage: hasPage)
            if opening.owner == .browserWindow, let parent = peekParent { parent.openCommandBar(opening.mode) } else { openCommandBar() }
        case "goBack": goBack()
        case "goForward": browser?.goForward()
        case "reload": browser?.reload()
        case "hardReload": browser?.reloadIgnoringCache()
        case "clearCache": browser?.clearSiteDataAndReload(.cache)
        case "clearCookies": browser?.clearSiteDataAndReload(.cookies)
        case "clearSiteData": browser?.clearSiteDataAndReload(.siteData)
        case "stop": browser?.stopLoading()
        case "zoomIn": if let label = browser?.zoomStep(in: true) { showToast(label) }
        case "zoomOut": if let label = browser?.zoomStep(in: false) { showToast(label) }
        case "resetZoom": if let label = browser?.resetZoomShowing() { showToast(label) }
        case "copyURL": copyURL()
        case "copyURLMarkdown":
            copy("[\(browser?.currentTitle ?? state.title)](\(currentURL))")
            showToast("Copied URL as Markdown")
        case "viewSource": browser?.viewSource()
        case "devTools": runDevTools(.toggle)
        case "jsConsole": runDevTools(.console)
        case "networkPanel": runDevTools(.network)
        case "inspectElement": runDevTools(.inspect)
        case "print": browser?.print()
        // The rest of the page's commands run on this page, not on the browser window's tab (#333).
        case "share": PageCommands.share(self)
        case "copyURLQuote": PageCommands.copyURLAsQuote(self)
        case "savePageAs": PageCommands.savePageAs(self)
        case "installApp": PageCommands.installApp(self)
        case "captureFullPage": PageCommands.captureFullPage(self)
        case "capturePortrait": PageCommands.capturePortrait(self)
        case "jumpToSelection": PageCommands.jumpToSelection(browser)
        case "pictureInPicture": browser?.requestPictureInPicture(automatic: false)
        case "cast": if browser?.runChromeCommand("IDC_ROUTE_MEDIA") != true { showToast("Nothing to Cast") }
        case "taskManager": if browser?.runChromeCommand("IDC_TASK_MANAGER") != true { showToast("Open a Page First") }
        case "toggleDeveloperMode": if hasPage { store.settings.toggleDeveloperMode(url: currentURL) }
        case "stayOnTop": toggleStayOnTop()
        case "promoteLittleWindow": promote(to: nil)
        // Arc's Show Little Arc "Open In" Menu (⇧⌘O): the ⌄ button's list of spaces.
        case "littleWindowOpenInMenu": if hasPage, !isPeek { togglePopup() }
        // Move Tab to Space N (⌃⌘N, #86) sends the page there, as the spaces popup does (#92).
        case let id where id.hasPrefix("moveTabToSpace"):
            if let n = Int(id.dropFirst(14)), n >= 1, n <= store.spaceOrder.count { promote(to: store.spaceOrder[n - 1]) }
        // Arc's Peek is a card in the browser window, so ⌘S and View ▸ Hide Sidebar reach that
        // window's sidebar; a Little Window has none (#402).
        case "toggleSidebar": peekParent?.toggleSidebar()
        // Find on this window's page, in its own bar (#577).
        case let id where FindCommand(action: id) != nil:
            if hasPage, let command = FindCommand(action: id) { finder.perform(command) }
        // Notify Me watches pages of the sidebar's tabs; a Little Window's page isn't one.
        case "notifyMe": break
        // No sidebar or split in little windows; keep them off the main window.
        case "pinTab", "favoriteTab", "renameTab",
             "duplicateTab", "resetTab", "muteTab", "unloadTab", "clearToday", "nextTab", "previousTab", "recentTab", "recentTabBackward",
             "recentTabAllSpaces", "recentTabAllSpacesBackward",
             "revealTab", "collapsePinned", "collapseAllFolders", "expandAllFolders", "resetSpaceTabs",
             "addSplitView", "closeSplitPane", "separateFromSplit", "expandSplitPane", "flipSplitOrientation", "nextSplitPane", "previousSplitPane":
            break
        case let id where id.hasPrefix("splitPane"): break
        default: return false
        }
        return true
    }

    /// Window ▸ Stay On Top floats this window over other apps' windows. A Peek rides on its
    /// browser window, so that one floats with it.
    var staysOnTop: Bool { isPeek ? peekParent?.staysOnTop ?? false : window?.level == .floating }
    func toggleStayOnTop() {
        if isPeek { peekParent?.toggleStayOnTop(); return }
        window?.level = staysOnTop ? .normal : .floating
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    /// ⇧⌘C and the link button: Arc's toast over the window's top-right corner, as in a browser window.
    func copyURL() {
        copy(currentURL)
        showToast("Copied Current URL", action: .share(currentURL))
    }

    /// The toast sits 8 pt under the window's top, over the toolbar (Arc's Little Arc).
    func showToast(_ text: String, keyCap: (keys: String, after: String)? = nil, action: ShinyToast.Action? = nil) {
        guard let window, let content = window.contentView else { return }
        slowResponseShown = false
        toast.show(text, keyCap: keyCap, action: action, page: content.convert(content.bounds, to: nil), in: window,
                   colors: LittlePalette.toast)
    }

    /// The Peek's user closes (its Close button, ⌘W, Esc, a click outside) go through here. A Peek on
    /// a call holds the first one: Close becomes Arc's red Confirm pill and the next close goes through
    /// (PeekCloseHold, GitHub #425). Everything else closes as before.
    func attemptPeekClose(_ attempt: PeekCloseAttempt) {
        guard isPeek, !closingPeek else { closeWindow(); return }
        let next = PeekCloseHold.after(attempt, holding: closeHold, capturingMedia: browser?.isCapturingMedia == true)
        closeHoldReset?.cancel()
        closeHoldReset = nil
        closeHold = next
        controls?.showHold(next)
        guard let next else { closeWindow(); return }
        // Arc gives up waiting after a while, and Close is round again.
        let reset = DispatchWorkItem { [weak self] in
            guard let self, self.closeHold != nil else { return }
            self.closeHold = nil
            self.controls?.showHold(nil)
        }
        closeHoldReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + next.timeout, execute: reset)
    }

    /// `cra://debug?peekClose`: open or closing, capturing, and the Close button's state.
    func peekCloseReadout() -> String {
        let hold = closeHold.map { "\($0)" } ?? "none"
        let capturing = browser?.isCapturingMedia == true ? 1 : 0
        return "open=\(closingPeek ? 0 : 1) capturing=\(capturing) hold=\(hold) close=\(controls?.closeReadout() ?? "-")"
    }

    /// Back (⌘[, the menu): the page's own history, else the window closes, as in Arc (#495).
    func goBack() {
        guard let b = browser else { return }
        switch LittleWindowBack.step(pageCanGoBack: b.canGoBack, hasPage: hasPage, peek: isPeek) {
        case .history: b.goBack()
        case .close: closeWindow()
        case .none: break
        }
    }

    /// The close a two-finger swipe back ends in when the page behind `view` is this window's and
    /// has nothing behind it (#495); nil otherwise (ChromiumHistorySwipe).
    func swipeBackClose(pageView view: NSView) -> (() -> Void)? {
        guard let b = browser, owns(pageView: view, of: b),
              LittleWindowBack.step(pageCanGoBack: false, hasPage: hasPage, peek: isPeek) == .close else { return nil }
        return { [weak self] in self?.closeWindow() }
    }

    private func owns(pageView view: NSView, of b: CraBrowser) -> Bool {
        if view.isDescendant(of: b.containerView) { return true }
        guard let host = b.hostWindow else { return false }
        return view.window === host || (EmbeddedPages.pageViews(of: host)?.contains { view.isDescendant(of: $0) } ?? false)
    }

    /// ⌘W / Close Window: the same path as the close button. (performClose is
    /// skipped: it refuses to act while the standard buttons are dimmed.)
    func closeWindow() {
        guard let window, window.isVisible || isParked else { return }
        // Its page is being asked: the answer closes it or brings it back (#944).
        guard closeQuestion == nil else { return }
        if isPeek, !closingPeek {
            if hasPage, !promoted, let parent = peekParent {
                closedPeekBefore = parent.closedPeek
                parent.closedPeek = (currentURL, peekSourceTab, store.clock.now)
            }
            // Out of sight (its window closing, ⌘Q to the menu bar): nothing to animate.
            if isParked {
                closingPeek = true
            } else {
                // As in Arc, the Peek closes first, and its page is asked once it's gone (#944).
                let asks = PeekCloseQuestion.asks(hasPage: hasPage, hasBrowser: browser != nil, parked: false)
                closePeekAnimated { [weak self] in
                    guard let self else { return }
                    if asks, self.askPageBeforeClosing() { return }
                    self.closeWindow()
                }
                return
            }
        }
        guard windowShouldClose(window) else { return }
        window.close()
    }

    /// The Peek is out of sight; its page's beforeunload runs, and "Leave site?" comes up when it wants to keep
    /// the user, as Arc's does (#944). Until it answers, nothing of the Peek takes a click or the keys.
    private func askPageBeforeClosing() -> Bool {
        guard let b = browser, let window else { return false }
        window.ignoresMouseEvents = true
        for w in pageWindows { w.ignoresMouseEvents = true }
        controls?.ignoresMouseEvents = true
        dim?.ignoresMouseEvents = true
        if let pw = peekParent?.window, NSApp.isActive, window.isKeyWindow { pw.makeKeyAndOrderFront(nil) }
        let ask = PageCloseAsk(browser: b) { [weak self] outcome in self?.pageAnswered(outcome) }
        closeQuestion = ask
        CraLog.note("peek close: asking the page")
        ask.start()
        return true
    }

    private func pageAnswered(_ outcome: PageCloseAsk.Outcome) {
        closeQuestion = nil
        if outcome != .stayed { closingPicture = nil }
        switch outcome {
        case .closed:
            // -browserDidClose: closes the window right after.
            CraLog.note("peek close: the page closed")
        case .forced:
            CraLog.note("peek close: the page never answered, closed without asking")
            closeWindow()
        case .stayed:
            CraLog.note("peek close: Cancel, the Peek comes back")
            peekComesBack()
        }
    }

    /// Cancel on "Leave site?": the Peek is back as if it never closed, its page as it was, growing out of the
    /// pointer as Arc's does (PeekCloseQuestion.returnSource), the page behind fading under it again.
    private func peekComesBack() {
        guard let window, let parent = peekParent, let pw = parent.window else { return }
        parent.closedPeek = closedPeekBefore
        closedPeekBefore = nil
        transition?.remove()
        transition = nil
        window.ignoresMouseEvents = false
        dim?.ignoresMouseEvents = false
        controls?.ignoresMouseEvents = false
        for w in pageWindows {
            w.ignoresMouseEvents = false
            w.alphaValue = 1
            // Hidden, not transparent, until the card lands (Chromium sets its page window's alpha back).
            w.contentView?.isHidden = true
        }
        window.alphaValue = 0
        controls?.alphaValue = 0
        window.setFrame(parent.peekFrame(), display: false)
        controls?.place(parent.peekButtonFrames(), theme: parent.focusedSpace.theme)
        shell.layoutSubtreeIfNeeded()
        closingPeek = false
        openingPeek = true
        if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
        if hasPage || isPopupHost { focusPage() }
        let pointer = pw.convertFromScreen(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
        let source = PeekCloseQuestion.returnSource(pointer: pointer, area: pw.convertFromScreen(parent.peekArea()))
        let t = PeekTransition(over: pw, card: pw.convertFromScreen(window.frame),
                               cardImage: PeekTransition.picture(of: shell, page: closingPicture, pageRect: shell.page.frame),
                               column: controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                               columnImage: controls?.contentView.flatMap { PeekTransition.picture(of: $0) },
                               source: source, sourceImage: nil)
        closingPicture = nil
        transition = t
        let peek = peekID
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekTransition.lead) { [weak self, weak parent] in
            guard self?.closingPeek == false, self?.isParked != true else { return }
            parent?.showPeekVeil(for: peek)
        }
        landPeek(t)
    }

    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        // Before the page and its windows go: one of them may have the keyboard.
        handBackFocus()
        tooltipTimer?.invalidate(); hideTooltip()
        closeCapture()
        closePopup()
        closeExtensions()
        commandBar.close()
        finder.close()
        archivePage()
        if let b = browser {
            b.containerView.isHidden = true
            // Its DevTools close with the page, an undocked window of theirs too.
            for w in pageWindows { sender.removeChildWindow(w); w.orderOut(nil) }
            b.close()  // -browserDidClose: drops the controller
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        handBackFocus()  // closes that skip windowShouldClose: the page's own window.close()
        closeCapture()
        stopBarLook()
        endPeek()
        if browser == nil { app.removeLittleWindow(self) }
    }

    /// Arc's Little Arc closes back to the app it was opened over (#430). Left to AppKit, the
    /// keyboard goes to Cra's next window, which brings the browser window (and its Space) forward.
    /// The app comes forward before the window goes, so Cra is no longer in front by then.
    private func handBackFocus() {
        guard !handedBack, let window else { return }
        handedBack = true
        var key = NSApp.keyWindow
        while let parent = key?.parent { key = parent }
        // key != nil: with no key window and no popup, `key === popup` was nil === nil.
        let keyIsThis = key != nil && (key === window || key === commandPanel || key === popup)
        // A click on its close button while another app is in front closes it before AppKit makes Cra active (#659).
        let event = NSApp.currentEvent
        let clicked = event.map { ($0.type == .leftMouseUp || $0.type == .leftMouseDown) && $0.window === window } ?? false
        let close = LittleWindowClose(keyIsThisWindow: keyIsThis, craActive: NSApp.isActive,
                                      craFrontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                                      clickedInWindow: clicked)
        // Other Little Windows still open (#646): the front one takes the keyboard, as in Arc, and the app
        // the window was opened over comes back only after the last.
        let next = isPeek ? nil : frontLittleWindow()
        if LittleWindowReturn.nextTakesKeyboard(closingKeyWindow: close.closingKeyWindow, craActive: close.craActive, movedToTab: movedToTab,
                                                littleWindowsLeft: next != nil), let next {
            CraLog.note("Little Window closed: the next one takes the keyboard (#646)")
            next.takeKeyboard()
            return
        }
        guard let pid = focusReturn.target(closingKeyWindow: close.closingKeyWindow, craActive: close.craActive, movedToTab: movedToTab,
                                           littleWindowsLeft: next != nil),
              let other = NSRunningApplication(processIdentifier: pid), !other.isTerminated else { return }
        CraLog.note("Little Window closed: the app it was opened over comes forward (#430)")
        // Cra is still the active app for a moment, or about to become it (the close button clicked while that app
        // was in front): with this window gone, AppKit gave the keyboard to the browser window then, which came
        // forward on its display over the app in use there (#659). The hold has it until Cra lets go of the front.
        KeyboardHoldPanel.take(at: window.frame)
        NSApp.yieldActivation(to: other)
        other.activate(from: .current, options: [])
    }

    /// The front one of the other Little Windows open on this Space (not a Peek, not minimized), in the
    /// window server's order, front to back. One on another desktop isn't: it would switch macOS there (#738).
    private func frontLittleWindow() -> LittleWindowController? {
        let others = app.littleWindows.filter { other in
            guard other !== self, let w = other.window else { return false }
            return LittleWindowReturn.canTakeKeyboard(isPeek: other.isPeek, visible: w.isVisible, miniaturized: w.isMiniaturized,
                                                      onActiveSpace: w.isOnActiveSpace && !other.debugOnOtherDesktop)
        }
        guard !others.isEmpty else { return nil }
        let order = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue)
        return others.min { a, b in
            (a.window.flatMap { order.firstIndex(of: $0.windowNumber) } ?? .max) < (b.window.flatMap { order.firstIndex(of: $0.windowNumber) } ?? .max)
        }
    }

    /// Scenarios (cra://debug?littleOtherDesktop=): this window counts as on another desktop, which a test copy
    /// can't make (#738).
    var debugOnOtherDesktop = false

    /// Another Little Window closed while this one was next in front (#646): it comes forward with the keys.
    func takeKeyboard() {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        if hasPage { focusPage() }
    }

    /// Left with the green button or ⌃⌘F while a video was fullscreen: the page leaves too.
    func windowDidExitFullScreen(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window else { return }
        if !isPeek { window.collectionBehavior.remove(.fullScreenPrimary) }
        guard pageFullscreen else { return }
        pageFullscreen = false
        syncFloatingBar()
        browser?.exitFullscreen()
    }

    func windowDidResize(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window, !window.styleMask.contains(.fullScreen) else { return }
        if commandBar.isOpen { positionCommandPanel() }
        if popup != nil { closePopup() }
        // A toast that stays (the slow-response notice) keeps to the top right.
        if let content = window.contentView { toast.follow(page: content.convert(content.bounds, to: nil), in: window) }
    }

    /// Only a drag by the user sets the remembered size, not placement clamping
    /// or the open animation.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window, !window.styleMask.contains(.fullScreen) else { return }
        store.prefs.littleWindowSize = NSStringFromSize(window.frame.size)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        browser?.probeBackgroundColor()
    }

    func windowDidMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        if commandBar.isOpen { positionCommandPanel() }
        if popup != nil { closePopup() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        // Back from another app or window: the page is looked at again, at most every 10 s (#848).
        if Date().timeIntervalSince(pageCheckedOnKey) > 10 {
            pageCheckedOnKey = Date()
            checkPageDraws("became key")
        }
        guard let host = browser?.hostWindow else { return }
        ChromiumPageFocus.focus(host)
    }

    /// Cra came forward: on a desktop the window stops being a non-activating panel (LittleWindowActivation, #581).
    /// Picked in Mission Control or App Exposé, Cra comes forward as the pick lands, a moment before Mission Control
    /// hands the screen back: the WindowServer then sees an ordinary window of Cra's on that desktop and leaves Cra in
    /// front, also with the browser window on another desktop. Over another app's full screen it stays one (#186).
    private func settleActivation() {
        guard let window, !isPeek, window.isVisible, window.styleMask.contains(.nonactivatingPanel),
              !window.styleMask.contains(.fullScreen) else { return }
        let space = WindowSpaces.space(of: window)
        guard !LittleWindowActivation.staysNonActivating(on: space) else { return }
        (window as? LittleWindow)?.becomeActivating()
        CraLog.note("little window: an ordinary panel on its \(space)")
    }

    func windowDidResignKey(_ notification: Notification) {
        let w = notification.object as? NSWindow
        if w === window, let host = browser?.hostWindow { ChromiumPageFocus.blur(host) }
        if let panel = extensionsPanel, w === panel {
            // A click elsewhere closes it; a right-click's menu over it keeps it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.extensionsPanel === panel, !panel.isKeyWindow, !self.extensionMenuOpen else { return }
                self.closeExtensions(refocus: false)
                self.extensionsLostKeysAt = ProcessInfo.processInfo.systemUptime
            }
            return
        }
        if w === popup {
            DispatchQueue.main.async { [weak self] in
                guard let self, let p = self.popup, !p.isKeyWindow else { return }
                let ours = NSApp.keyWindow.map { $0 === self.window || $0 === p || $0.parent === self.window } ?? false
                self.closePopup()
                self.popupClosedByFocusLoss = !ours
            }
            return
        }
        guard w === commandPanel, commandBar.isOpen else { return }
        if isCard {
            // A click on the card below a shrunk bar keeps it; another window or app closes it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.commandBar.isOpen else { return }
                if NSApp.isActive, NSApp.keyWindow === self.window { self.commandPanel.makeKeyAndOrderFront(nil); return }
                if NSApp.keyWindow === self.commandPanel { return }
                // A test copy runs behind other apps (CRA_TEST_BACKGROUND): it never has the focus to lose.
                if HitchMonitor.background || Date().timeIntervalSince(self.commandBarOpenedAt) < 0.6 {
                    self.commandPanel.makeKeyAndOrderFront(nil)
                    return
                }
                self.commandBar.close()
            }
            return
        }
        // While opening it takes the keys back, not from a click (#807): a click closes it.
        let click = NSApp.currentEvent.map { [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains($0.type) && $0.window !== commandPanel } ?? false
        if CommandBarClosing.takesKeysBack(secondsOpen: Date().timeIntervalSince(commandBarOpenedAt), byClick: click) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.commandBar.isOpen else { return }
                self.commandPanel.makeKeyAndOrderFront(nil)
            }
            return
        }
        commandBarLostTheKeys()
    }

    // MARK: CraBrowserDelegate

    func browser(_ browser: CraBrowser, didChangeTitle title: String) {
        state.title = title
        window?.title = title.isEmpty ? "Little Window" : title
    }

    func browser(_ browser: CraBrowser, didChangeSoundPlaying playing: Bool) {
        if browser === self.browser { soundPlaying = playing }
    }

    func browser(_ browser: CraBrowser, didChangeURL url: String) {
        if browser === self.browser { finder.addressChanged() }
        if url.hasPrefix("data:text/html;base64,") { return }
        state.url = url == "about:blank" ? "" : url
        peekParent?.syncPeekAddress()
        // The card's blank page went somewhere by itself: show it.
        if isCard, hasPage { expandCard() }
    }

    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        if !loading { browser.mainDocumentFinished() }
        let showsLoading = browser.showsPageLoading
        if showsLoading, !state.isLoading, browser === self.browser { finder.pageChanged() }
        state.isLoading = showsLoading
        state.canGoBack = canGoBack
        state.canGoForward = canGoForward
        if !loading { state.progress = 0 }
        // A loaded page can be asked about (Ask on Page in a Peek, #1097).
        if !loading, browser === self.browser { finder.pageUpdated() }
        peekParent?.syncPeekAddress()
        // Peek's bar takes the page's colour as the main window's does (#629): its top-right corner.
        if !loading, browser === self.browser {
            ToolbarSampler.sample(browser, background: { [weak self] in self?.pageBackground }) { [weak self, weak browser] hex in
                guard let self, let browser, browser === self.browser, !browser.isLoading else { return }
                self.stripColor.sampled(hex)
                self.state.themeColor = self.stripColor.hex
            }
        }
        syncSlowResponse(browser)
    }

    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) {
        if !committed {
            browser.mainDocumentStarted()
            state.isLoading = browser.showsPageLoading
            peekParent?.syncPeekAddress()
        }
        if committed, browser === self.browser { stripColor.committed() }
        if committed { AppLinkPrompt.pageLoaded(browser) }
        syncSlowResponse(browser)
    }

    /// As in a browser window (MainWindowController.syncSlowResponse): ten seconds without the
    /// page's first response puts it in the toast, with Stop Loading. `reporting`: the page whose
    /// event this is; its first one comes while it is still being made, before `browser` is set.
    private func syncSlowResponse(_ reporting: CraBrowser? = nil) {
        let browser = reporting ?? self.browser
        let clock = app.composition.clock
        let now = clock.now
        if let browser {
            slowResponse.update(LoadingIndicator.Phase(isLoading: browser.isLoading, committed: browser.hasCommittedLoad),
                                navigation: browser.navigationStarts, now: now)
        } else {
            slowResponse.update(.hidden, navigation: 0, now: now)
        }
        let waiting = slowResponse.waitingSince != nil
        if state.awaitsFirstResponse != waiting { state.awaitsFirstResponse = waiting }
        slowResponseCheck?.cancel()
        slowResponseCheck = nil
        if let due = slowResponse.showsAt, due > now {
            slowResponseCheck = clock.after(due.timeIntervalSince(now)) { [weak self] in self?.syncSlowResponse() }
        }
        if slowResponse.isShown(at: now) {
            guard !slowResponseShown, let window, let content = window.contentView, let browser else { return }
            slowResponseShown = true
            let host = browser.isIncognito ? "(incognito)" : CraLog.host(browser.navigatingURL ?? currentURL)
            toast.show(SlowResponseNotice.message(for: browser.navigatingURL ?? currentURL),
                       action: ShinyToast.Action(title: "Stop Loading") { [weak browser] in
                           CraLog.note("Little Window: page \(host) stopped from the notice")
                           browser?.stopLoading()
                       },
                       page: content.convert(content.bounds, to: nil), in: window, colors: LittlePalette.toast,
                       onClose: { [weak self] in
                           self?.slowResponse.close()
                           self?.slowResponseShown = false
                       })
            CraLog.note("Little Window: page \(host) still waiting for a response: notice shown (navigation \(browser.navigationStarts))")
        } else if slowResponseShown {
            slowResponseShown = false
            CraLog.note("Little Window: page no longer waiting: notice gone")
            toast.dismiss()
        }
    }

    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) { state.progress = progress }

    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {
        browser.mainDocumentFinished()
        state.isLoading = browser.showsPageLoading
        peekParent?.syncPeekAddress()
        guard !isIncognito else { return }
        store.recordVisit(url: url, title: title, profile: state.profileID)
    }

    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) {
        favicon = image
        // Its section's and its host's, as a tab's (#909): the badge on the tab it came from reads the section's.
        if let key = FaviconKey.sectionKey(for: browser.currentURL) {
            for k in FaviconKey.chain(of: key).reversed() { app.favicons.store(image, forKey: k, persist: !isIncognito) }
        }
    }

    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {
        stripColor.sampled(hex)
        state.themeColor = stripColor.hex
    }
    /// The strip's page colour: the page's background as soon as it is reported, then its corner's reading.
    private var stripColor = LittleStripColor()
    /// The page's own background as the engine last reported it ("" while a new page has none), for the bar's sample.
    private var pageBackground = ""
    /// The page window trails the shell during a fast resize; the gap shows the page's colour
    /// (Arc's canvas while a new page has none yet).
    func browser(_ browser: CraBrowser, didReportBackgroundColor hex: String) {
        if browser === self.browser {
            pageBackground = hex
            stripColor.background(hex)
            if state.themeColor != stripColor.hex { state.themeColor = stripColor.hex }
        }
        shell.page.layer?.backgroundColor = (hex.isEmpty ? CraBrowser.pageCanvasColor : NSColor(Color(hex: hex))).cgColor
    }
    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {}

    // MARK: Find in page (#577)

    func browser(_ browser: CraBrowser, didFindMatches count: Int, activeMatch: Int, generation: UUID, quote: Bool, identifier: Int, finalUpdate: Bool) {
        guard browser === self.browser else { return }
        finder.accept(count: count, activeMatch: activeMatch, generation: generation, quote: quote, identifier: identifier, finalUpdate: finalUpdate)
    }

    /// Chrome's own Find commands (its ⌘F reached the page first) open this window's bar.
    func browser(_ browser: CraBrowser, requestsFindAction action: CraFindAction) {
        guard browser === self.browser, hasPage else { return }
        switch action {
        case .show: finder.perform(.show)
        case .next: finder.perform(.step(forward: true))
        case .previous: finder.perform(.step(forward: false))
        @unknown default: break
        }
    }

    /// The page's area on screen, and how much of its top the floating bar covers while it is out:
    /// the find bar hangs under it then, as in a browser window (#405).
    private var findPage: (rect: NSRect, cover: CGFloat)? {
        guard let window, !shell.page.frame.isEmpty else { return nil }
        let page = shell.page.frame
        let bar = shell.toolbarHost
        let cover = !bar.isHidden && bar.frame.intersects(page) ? max(0, page.maxY - bar.frame.minY) : 0
        return (window.convertToScreen(shell.convert(page, to: nil)), cover)
    }

    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {
        guard let window else { return }
        pageFullscreen = fullscreen
        if !fullscreen { keyboardLockEscape.reset() }
        syncFloatingBar()
        // Only a full-screen-primary window gets a full-screen Space of its own (#277: not while it opens).
        if fullscreen, !isPeek { window.collectionBehavior.insert(.fullScreenPrimary) }
        if fullscreen != window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    /// Arc's toast for what the page took (Little Arc: only the pointer, "Your cursor is hidden…").
    func browser(_ browser: CraBrowser, exclusiveAccessNotice notice: CraExclusiveAccessNotice, force: Bool) {
        guard browser === self.browser, let notice = ExclusiveAccessNotice(rawValue: notice.rawValue),
              let toast = exclusiveAccessNotices.update(notice, force: force, inLittleWindow: true) else { return }
        CraLog.note("page notice: \(toast.text)")
        showToast(toast.text)
    }

    /// A Shift-clicked link opens in this window: Arc's Little Arc has no Peek of its own, so its
    /// Shift-click is a plain click (1.171, 3 Nov 2026). So does a target=_blank link in a Little
    /// Window, rather than one more Little Window each time (LittleWindowLinks, #599).
    /// In a Peek, a target=_blank link leaves it for a tab (PeekTrigger.leavesPeek, #202).
    func browser(_ browser: CraBrowser, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        if url.lowercased().hasPrefix("cra:") { return false }
        if isPeek, PeekTrigger.leavesPeek(url, shiftClick: shiftClick, newTab: newTab) {
            openTabFromPeek(url, inBackground: false)
            return true
        }
        guard isPeek ? shiftClick : LittleWindowLinks.loadsInWindow(url, shiftClick: shiftClick, newTab: newTab) else { return false }
        browser.loadURL(url)
        return true
    }

    /// Links that want a new tab open another little window (Arc does the same); a Peek's open
    /// as tabs in its window's space.
    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {
        // cra:// is Cra's scripting scheme; a page must not drive it.
        if url.lowercased().hasPrefix("cra:") { return }
        if isPeek { openTabFromPeek(url, inBackground: background); return }
        app.openLittleWindow(url: url, activate: !background, opener: browser)
        if background { window?.makeKeyAndOrderFront(nil) }
    }

    func browser(_ browser: CraBrowser, requestsWindowWithURL url: String, kind: CraLinkWindow) {
        app.openLink(url, in: kind, space: state.targetSpaceID, fromIncognito: browser.isIncognito)
    }

    func browser(_ browser: CraBrowser, requestsCaptureOfImageAt point: NSPoint) {
        guard browser === self.browser else { return }
        captureImage(at: point)
    }

    /// Arc 1.171 (#202): a link from a Peek that asks for a new tab is a Today tab in the space,
    /// placed as a link from the tab under the Peek would be, and selected. The Peek waits on its
    /// own tab, as it does for any other tab (parkPeek, #242), for the next link. A background
    /// one (⌘-click) leaves the Peek on screen.
    private func openTabFromPeek(_ url: String, inBackground background: Bool) {
        guard let parent = peekParent else { return }
        parent.browsers.openLinkTab(url, from: peekSourceTab, inBackground: background)
    }

    /// A popup that needs its opener (a sign-in window) stays a Little Window, over a Peek too:
    /// closing the Peek for a tab would close the page waiting on it.
    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? {
        if url.lowercased().hasPrefix("cra:") { return nil }
        if isPeek, background {
            openTabFromPeek(url, inBackground: true)
            return nil
        }
        let w = app.makeLittleWindow(url: nil, opener: browser)
        w.state.url = url
        w.show()
        if background { window?.makeKeyAndOrderFront(nil) }
        return w.browser
    }

    func browser(_ browser: CraBrowser, didCreateHostWindow window: NSWindow) {
        attachHostWindow(window)
        if hasPage || isPopupHost, self.window?.isKeyWindow == true || window.isKeyWindow { focusPage() }
    }

    // MARK: DevTools

    /// ⌥⌘I, ⌥⌘J, ⌥⌘C and their menu items on this window's page, as BrowserManager.runDevTools
    /// has them for a tab: ⌥⌘I closes DevTools that are open.
    private func runDevTools(_ command: DevToolsToggle.Command) {
        guard let b = browser else { return }
        // WebKit's inspector (a DRM service's page) reports nothing back: it is only ever asked to show.
        guard !(b is WebKitBrowser) else {
            b.showDevTools()
            return
        }
        let open = devTools.state == .open
        let (effect, frontend) = devTools.run(command)
        // A press made while DevTools close is done when they reopen (DevToolsToggle.didClose),
        // one made while they open once the frontend is up.
        let (engineAction, now) = devToolsCalls.command(frontend, shows: effect == .show || effect == .frontend, frontendUp: open)
        b.devToolsAction = engineAction
        perform(effect)
        take(now)
    }

    /// Runs a DevToolsFrontendCalls step in the page's frontend.
    private func take(_ step: DevToolsFrontendCalls.Step) {
        if let script = step.script { browser?.executeJavaScript(script, inDevTools: true) }
        if step.takesKeys, let window, let dev = devToolsView?.window { EmbeddedDevTools.giveKeys(to: dev, in: window) }
    }

    private func perform(_ effect: DevToolsToggle.Effect) {
        switch effect {
        case .show: browser?.showDevTools()
        case .close: browser?.closeDevTools()
        case .frontend: browser?.applyDevToolsAction()
        case .none: break
        }
    }

    /// Only an Alloy page asks; it gets CEF's own DevTools window.
    func devToolsHostView(for browser: CraBrowser) -> NSView? { nil }

    /// Chromium made the DevTools window: 10 pt square in the top left corner of the primary
    /// display, where it stayed for a Little Window and a Peek (#348). It docks over the page
    /// area, as in the browser window.
    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {
        guard browser === self.browser else { return }
        devToolsView = view
        devToolsDocked = true
        devToolsPlaceholder = nil
        devTools.didOpen()
        syncFloatingBar()
        syncDevToolsWindow()
    }

    func browserDidCloseDevTools(_ browser: CraBrowser) {
        guard browser === self.browser else { return }
        clearDevTools()
        layoutPageWindows()
        perform(devTools.didClose())
    }

    /// The docked frontend placed the page (also streamed while its splitter is dragged).
    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {
        // Undocked frontends still report bounds (device mode); only setIsDocked changes the dock state.
        guard browser === self.browser, devToolsDocked, let dev = devToolsView?.window else { return }
        // The frontend's size: the card area it fills on the engine (EmbeddedDevTools), else its window's.
        let embedded = EmbeddedDevTools.holder(of: dev).flatMap { $0.superview != nil ? $0 : nil }
        let size = embedded?.bounds.size ?? dev.contentView?.bounds.size ?? NSSize(width: bounds.maxX, height: bounds.maxY)
        devToolsPlaceholder = DevToolsPlaceholder(bounds: bounds, frontendSize: size)
        layoutPageWindows()
    }

    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {
        guard browser === self.browser else { return }
        if !docked { devToolsPlaceholder = nil }
        guard devToolsDocked != docked else { return }
        devToolsDocked = docked
        syncDevToolsWindow()
    }

    func browser(_ browser: CraBrowser, devToolsShowsPanel panel: String) {
        guard browser === self.browser else { return }
        let first = devTools.panel == nil
        devTools.didShowPanel(panel)
        // A closing frontend's report is dropped (DevToolsToggle.didShowPanel).
        guard devTools.state == .open || devTools.state == .opening else { return }
        take(devToolsCalls.frontendShowsPanel(first: first))
    }

    func browserDevToolsWantsKeys(_ browser: CraBrowser) {
        if browser === self.browser { take(.init(takesKeys: true)) }
    }

    /// Hangs the DevTools window on this one over the page area, under the page's own window, or,
    /// once the frontend's "Undock into separate window" is picked, lets it go as a window of its own.
    private func syncDevToolsWindow() {
        guard let window, let dev = devToolsView?.window else { layoutPageWindows(); return }
        if EmbeddedDevTools.applies(to: browser) {
            // Docked, layoutPageWindows takes the frontend into the card; undocked it goes back to its window.
            if devToolsDocked {
                layoutPageWindows()
            } else {
                EmbeddedDevTools.restore(dev)
                layoutPageWindows()
                if !dev.styleMask.contains(.titled) {
                    DevToolsWindowChrome.undock(dev, over: window, pageURL: currentURL)
                    dev.makeKeyAndOrderFront(nil)
                } else if !dev.isVisible {
                    dev.orderFront(nil)
                }
            }
            return
        }
        if !devToolsDocked {
            guard dev.parent === window else { return }
            window.removeChildWindow(dev)
            dev.contentView?.isHidden = false
            dev.alphaValue = 1
            dev.ignoresMouseEvents = false
            DevToolsWindowChrome.undock(dev, over: window, pageURL: currentURL)
            browser?.executeJavaScript(DevToolsWindowChrome.titleBarInsetScript(for: dev), inDevTools: true)
            layoutPageWindows()
            dev.makeKeyAndOrderFront(nil)
            return
        }
        if dev.parent !== window {
            DevToolsWindowChrome.dock(dev)
            // As the page's window: out of sight while a Peek opens or waits on its tab.
            if openingPeek || isParked || isCard { dev.contentView?.isHidden = true }
            dev.ignoresMouseEvents = isParked || isCard
            window.addChildWindow(dev, ordered: .above)
            browser?.executeJavaScript(DevToolsWindowChrome.titleBarInsetScript(for: nil), inDevTools: true)
            dev.orderFront(nil)
            // Child windows ignore orderWindow:relativeTo:; re-adding a child puts it above its
            // siblings. The page's window goes over DevTools, the command bar over both.
            if let host = browser?.hostWindow, host.parent === window {
                window.removeChildWindow(host)
                window.addChildWindow(host, ordered: .above)
                host.orderFront(nil)
            }
            if commandPanel.parent === window { window.removeChildWindow(commandPanel); window.addChildWindow(commandPanel, ordered: .above) }
            installDevToolsClickMonitor()
        }
        layoutPageWindows()
        rejoinPage()
    }

    /// The page leaves for a tab, or another takes its place: its DevTools close, as a tab's do
    /// when its page moves to another window (BrowserManager.release).
    private func endDevTools(of b: CraBrowser) {
        if let dev = devToolsView?.window, dev.parent === window {
            window?.removeChildWindow(dev)
            dev.orderOut(nil)
        }
        if b.hasDevTools { b.closeDevTools() }
        clearDevTools()
        devTools = DevToolsToggle()
        layoutPageWindows()
    }

    private func clearDevTools() {
        defer { syncFloatingBar() }
        if let dev = devToolsView?.window { EmbeddedDevTools.park(dev) }
        devToolsView = nil
        devToolsPlaceholder = nil
        devToolsDocked = true
        if let monitor = devToolsClickMonitor { NSEvent.removeMonitor(monitor) }
        devToolsClickMonitor = nil
    }

    /// The page and its DevTools are separate Chromium windows, and Chromium drops a click on a
    /// window that isn't key. In Chrome they share one window, so going from one to the other
    /// never costs a click: the one clicked becomes key first, while focus is already in this
    /// window (as MainWindowController.installChildClickMonitor does for a pane).
    private func installDevToolsClickMonitor() {
        guard devToolsClickMonitor == nil else { return }
        devToolsClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let window = self.window, let target = event.window,
                  self.pageWindows.contains(where: { $0 === target }),
                  !target.isKeyWindow, target.canBecomeKey, NSApp.isActive,
                  let key = NSApp.keyWindow, key === window || key.parent === window else { return event }
            target.makeKey()
            return event
        }
    }
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool {
        // Escape leaves the page's element fullscreen, as in the main window (not under the page's keyboard lock).
        if pageFullscreen, event.keyCode == 53, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
            guard browser.holdsEscapeKey else {
                browser.exitFullscreen()
                return true
            }
            // Under the page's keyboard lock (Arc): a press is the page's and offers the next; that one leaves.
            if event.isARepeat { return false }
            switch keyboardLockEscape.press(at: event.timestamp, offerTime: ShinyToast.visibleFor) {
            case .exitFullscreen:
                CraLog.note("page notice: Esc again leaves full screen")
                browser.exitFullscreen()
                return true
            case .offerAgain:
                CraLog.note("page notice: \(KeyboardLockEscape.againKeys) \(KeyboardLockEscape.againText)")
                showToast("", keyCap: (KeyboardLockEscape.againKeys, KeyboardLockEscape.againText))
                return false
            }
        }
        // Esc in a Peek goes to the page first; after one the page kept, the next is Cra's and closes (#520).
        if isPeek, !closingPeek, PeekEscapePresses.isEscape(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue) {
            if escapes.beforePage(at: event.timestamp, holding: closeHold, isRepeat: event.isARepeat) {
                CraLog.note("peek: Esc closes before the page (\(closeHold == nil ? "the page kept the last one" : "Close asked"))")
                attemptPeekClose(.escape(prefersConfirmation: false))
                return true
            }
            if !event.isARepeat { watchEscape(pressedAt: event.timestamp) }
        }
        return app.handleReservedKey(event)
    }

    /// An Esc the page keeps (Gmail cancels every one) turns Close into Arc's Confirm pill, so the
    /// next Esc closes the Peek however the page treats it (#520).
    private func watchEscape(pressedAt: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekEscapePresses.answerTime) { [weak self] in
            guard let self, !self.closingPeek, self.escapes.pageKept(pressedAt: pressedAt, holding: self.closeHold) else { return }
            CraLog.note("peek: the page kept Esc, Close asks")
            self.attemptPeekClose(.escape(prefersConfirmation: true))
        }
    }
    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool {
        // Arc's "Exit the current context": Escape the page didn't use closes a Peek.
        if isPeek, event.type == .keyDown, PeekEscapePresses.isEscape(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue) {
            escapes.pageLeft()
            // A second Esc may have closed it before the page handed this one back.
            if !closingPeek { attemptPeekClose(.escape(prefersConfirmation: false)) }
            return true
        }
        return app.handleUnhandledKey(event)
    }
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) { (peekParent ?? app.main).browserManager(download: download) }

    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) {
        // The main window's card, in the page's top left corner as in a Little Arc (#371). A quiet
        // notification deny here would save a block for the site that its tabs then hit too (#137).
        let card = PermissionPopover(title: PermissionPrompt.message(origin: origin, kinds: kinds),
                                     actions: [DialogAction("Allow"), DialogAction("Not Now", role: .cancel)])
        guard window != nil else { completion(false); return }
        let page = shell.page
        permissionCards.append(card)
        card.present(relativeTo: page.bounds, of: page) { [weak self, weak card] resp in
            self?.permissionCards.removeAll { $0 === card }
            completion(resp == .alertFirstButtonReturn)
        }
    }

    /// Chromium's extension install prompt for this window's page (#998): Cra's sheet over this window, as over a main one.
    func browser(_ browser: CraBrowser, asksExtensionInstall prompt: [String: Any], icon: NSImage?, acceptDelay: TimeInterval,
                 completion: @escaping (Bool) -> Void) -> (() -> Void)? {
        guard let window else { return nil }
        return app.askExtensionInstall(prompt, icon: icon, over: window, acceptDelay: acceptDelay, answer: completion)
    }

    func browserDidReceiveFocus(_ browser: CraBrowser) {
        guard self.browser === browser, !isParked, !isCard, window?.isVisible == true,
              let host = browser.hostWindow else { return }
        ChromiumPageFocus.focus(host)
    }

    func browserDidClose(_ browser: CraBrowser) {
        browser.containerView.removeFromSuperview()
        guard self.browser === browser else { return }
        // Leave on "Leave site?", or a page with nothing to ask (#944): the window goes with it below.
        closeQuestion?.pageClosed()
        self.browser = nil
        clearDevTools()
        if let window, window.isVisible {
            // The page closed itself (window.close()); the window goes with it.
            archivePage()
            window.close()
        }
        app.removeLittleWindow(self)
    }
}

/// The navy strip on top, the page edge to edge below.
// MARK: Page health (#848)

extension LittleWindowController {
    /// The window came up (shown, or shown behind the app in use): its page is looked at once the arrival settles.
    private func cameUp() {
        pageTries.reset()
        pageCheckedOnKey = Date()
        if let mode = Self.debugBreakNextShow {
            Self.debugBreakNextShow = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.debugBreakPage(mode) }
        }
        checkPageDraws("came up")
    }

    /// Looks at the page `delay` seconds from now (a newer call replaces a waiting one).
    func checkPageDraws(_ why: String, after delay: TimeInterval = 1.2) {
        pageCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.lookAtPage { [weak self] verdict, probe in
                guard let self else { return }
                switch verdict {
                case .drawing, .notJudged:
                    if why == "came up" { CraLog.note("little window page \(verdict == .drawing ? "drawing" : "not judged") (\(why)): \(probe)") }
                case .stuck(let reasons):
                    guard self.pageTries.take() else {
                        CraLog.note("little window page still not drawing, left alone (\(reasons.joined(separator: ", "))): \(probe)")
                        return
                    }
                    CraLog.note("little window page not drawing (\(why): \(reasons.joined(separator: ", "))): shown again")
                    self.bringPageBack()
                    self.checkPageDraws("after showing it again")
                }
                if why == "after showing it again", verdict == .drawing { CraLog.note("little window page drawing again: \(probe)") }
            }
        }
        pageCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The page's view in this window: Chromium's, or the container for a page that hasn't made one yet.
    private var pageView: NSView? {
        guard let browser else { return nil }
        return EmbeddedPages.webContentsView(in: browser.containerView) ?? browser.containerView
    }

    /// What LittlePageHealth judges, read from the window, the window server and the page (PageProbe).
    func lookAtPage(_ done: @escaping (LittlePageHealth.Verdict, String) -> Void) {
        // Chromium pages Cra hosts in the window itself; WebKit, easels and Chrome-hosted page windows draw otherwise.
        guard let window, let browser, let page = pageView, browser.hostWindow == nil,
              !(browser is WebKitBrowser), !(browser is EaselBrowser) else { done(.notJudged, "no Chromium page"); return }
        let shown = window.isVisible && window.isOnActiveSpace && !window.isMiniaturized && window.alphaValue > 0
            && !MainWindowController.coverage(of: window).covered
        let meantHidden = isCard || isParked || openingPeek || closingPeek
        let viewHidden = page.isHiddenOrHasHiddenAncestor
        let viewSize = browser.containerView.bounds.size
        let scale = window.backingScaleFactor
        let loading = browser.isLoading
        PageProbe.run(browser) { line in
            let fields = Dictionary(line.split(separator: " ").compactMap { pair -> (String, String)? in
                let kv = pair.split(separator: "=", maxSplits: 1)
                return kv.count == 2 ? (String(kv[0]), String(kv[1])) : nil
            }, uniquingKeysWith: { a, _ in a })
            let look = LittlePageHealth.Look(windowShown: shown, pageMeantHidden: meantHidden, viewHidden: viewHidden,
                                             visibility: fields["visibility"], frameRate: fields["frameRate"].flatMap { Int($0) },
                                             viewport: fields["viewport"].flatMap { LittlePageHealth.viewport($0, backingScale: scale) },
                                             viewSize: viewSize, loading: loading)
            let said = "window \(shown ? "in sight" : "out of sight")\(meantHidden ? ", page meant hidden" : "")\(viewHidden ? ", view hidden" : ""), view \(Int(viewSize.width))x\(Int(viewSize.height)), \(line)"
            done(LittlePageHealth.judge(look), said)
        }
    }

    /// What the reporter's resize did, and a little more: the page's view is shown again (Chromium shows a page
    /// whose view comes back), placed over the whole page area, and the area takes a one-point resize and back, so
    /// Chromium lays the page out for its size and draws a new frame.
    private func bringPageBack() {
        guard let browser, let window, let page = pageView else { return }
        let container = browser.containerView
        var v: NSView? = page
        while let view = v, view !== window.contentView {
            if view.isHidden { view.isHidden = false }
            v = view.superview
        }
        if page !== container {
            page.frame = container.bounds
            page.isHidden = true
            page.isHidden = false
        }
        let frame = container.frame
        container.setFrameSize(NSSize(width: frame.width, height: max(1, frame.height - 1)))
        DispatchQueue.main.async { container.frame = frame }
        // Chromium's own occlusion pass (WindowOcclusionCheckerMac) may be what hid it: an occlusion change of the window
        // makes it work out every window's state again, and this one is in sight.
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }

    /// `cra://debug?littleBreakNextShow=…`: leaves the page as #848's white Little Window was, hidden or laid out at
    /// the grow-in's 48 x 30 start.
    private func debugBreakPage(_ mode: String) {
        guard let page = pageView else { return }
        if mode == "hide" { page.isHidden = true }
        if mode == "size" { page.frame = NSRect(x: 0, y: 0, width: 48, height: 30) }
        CraLog.note("little window page broken for the test: \(mode)")
    }
}

final class LittleShellView: NSView {
    private(set) var toolbarHost = NSView()
    let page = NSView()
    /// Reports the page area (window coordinates) so a Chrome-style page window can follow it.
    var onPageFrame: ((NSRect) -> Void)?
    var onHover: ((LittleHover) -> Void)?
    /// Where the pointer moved over the window, or nil once it left (for the floating bar).
    var onPointer: ((NSPoint?) -> Void)?
    var openButtonWidth: () -> CGFloat = { 160 }
    /// The profile chip's width in the pill, 0 while it is hidden.
    var profileChipWidth: () -> CGFloat = { 0 }
    var showsChevron: () -> Bool = { true }
    /// The puzzle piece is shown: the page's profile has an extension (#1157).
    var showsPuzzle: () -> Bool = { false }
    /// While the window grows open, lay out for this (final) size anchored top-left.
    var frozenSize: NSSize? { didSet { needsLayout = true } }
    /// Arc's Peek card: its own 32 pt bar, the page edge to edge, 8 pt corners all round.
    var isPeek = false {
        didSet {
            layer?.cornerRadius = isPeek ? PeekLayout.cornerRadius : 0
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = isPeek
            needsLayout = true
        }
    }
    private var hasBar: Bool { ToolbarAutoHide.littleWindowHasBar(barless: hidesBar, pageFullscreen: pageFullscreen) }
    private var barHeight: CGFloat { hasBar ? (isPeek ? PeekLayout.barHeight : LittleMetrics.barHeight) : 0 }
    /// A page with no toolbar over it (an easel in Peek).
    var hidesBar = false { didSet { syncBarVisibility(); needsLayout = true } }
    /// The page (a video) is in full screen: it has the whole window, with no bar above or over it.
    var pageFullscreen = false {
        didSet {
            guard pageFullscreen != oldValue else { return }
            syncBarVisibility()
            needsLayout = true
        }
    }
    /// Settings ▸ Links ▸ "Hide the Little Window toolbar until you need it" (GitHub #435,
    /// `ToolbarAutoHide.littleWindowFloats`): the page takes the bar's room, inside the window's rim on
    /// every side, and the bar floats over its top, slid up out of the window until `barRevealed`. The
    /// page is a view in this one with the Chromium engine, so the bar can lie over it.
    var floatsBar = false {
        didSet {
            guard floatsBar != oldValue else { return }
            barRevealed = false
            // Over the page while it floats, under it otherwise (the window's open animation grows
            // the page from under the strip).
            addSubview(toolbarHost, positioned: floatsBar ? .above : .below, relativeTo: page)
            syncBarVisibility()
            needsLayout = true
        }
    }
    private(set) var barRevealed = false
    /// Whether the bar floats and is put away.
    var barAway: Bool { floatsBar && !barRevealed }

    /// A floating bar that is put away is up out of the window, where it can't be seen or clicked. It
    /// isn't hidden: Tab (with Full Keyboard Access) still reaches a Peek's buttons on it, and the
    /// controller brings it out for the one that gets the focus.
    /// A page in full screen has no bar at all (`ToolbarAutoHide.littleWindowHasBar`).
    private func syncBarVisibility() { toolbarHost.isHidden = !hasBar }
    /// Whether the bar can be seen: shown, and inside the window (not put away above it).
    var barInSight: Bool { !toolbarHost.isHidden && bounds.intersects(toolbarHost.frame) }

    /// Slides the floating bar down over the page's top, or back up out of the window.
    func setBarRevealed(_ revealed: Bool, animated: Bool) {
        guard floatsBar, barRevealed != revealed else { return }
        barRevealed = revealed
        guard animated, window != nil else { syncBarVisibility(); needsLayout = true; layoutSubtreeIfNeeded(); return }
        if revealed { toolbarHost.isHidden = false }
        let target = barFrame(in: layoutBounds)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = revealed ? ToolbarAutoHide.revealDuration : ToolbarAutoHide.hideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: revealed ? .easeOut : .easeIn)
            toolbarHost.animator().frame = target
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.syncBarVisibility()
                self?.needsLayout = true
            }
        })
    }
    /// ⌥⌘N's card (#337): no page, Little Arc's own background where the bar doesn't reach.
    var isCard = false {
        didSet {
            cardBackground.isHidden = !isCard
            page.isHidden = isCard
            needsLayout = true
        }
    }
    private let cardBackground = CAGradientLayer()
    private var trackingArea: NSTrackingArea?
    /// Behind the strip and around the page: the strip's left colour.
    var stripColor = LittlePalette.barNS { didSet { layer?.backgroundColor = stripColor.cgColor } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = stripColor.cgColor
        // Top left to bottom right (the layer's y runs up).
        cardBackground.colors = [LittlePalette.cardTopLeft.cgColor, LittlePalette.cardBottomRight.cgColor]
        cardBackground.startPoint = CGPoint(x: 0, y: 1)
        cardBackground.endPoint = CGPoint(x: 1, y: 0)
        cardBackground.isHidden = true
        layer?.addSublayer(cardBackground)
        addSubview(toolbarHost)
        page.wantsLayer = true
        page.layer?.cornerCurve = .continuous
        page.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        page.layer?.masksToBounds = true
        page.layer?.backgroundColor = CraBrowser.pageCanvasColor.cgColor
        page.autoresizesSubviews = true
        addSubview(page)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setPeekBar(_ bar: PeekBarView) {
        toolbarHost.removeFromSuperview()
        toolbarHost = bar
        addSubview(bar, positioned: .below, relativeTo: page)
        needsLayout = true
    }

    func setToolbar(_ toolbar: LittleToolbarView) {
        toolbar.isOverControl = { [weak self] p in
            guard let self else { return false }
            // p is in the strip's own coordinates (flipped: y from the top).
            return self.hoverTarget(x: p.x, y: p.y) != .none
        }
        toolbarHost.removeFromSuperview()
        toolbarHost = toolbar
        addSubview(toolbar, positioned: .below, relativeTo: page)
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        // activeAlways: the strip must react while the page window (a child) is key.
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let p = convert(event.locationInWindow, from: nil)
        // A Peek's bar shows its own hovers; the floating bar still wants the pointer (#493).
        guard !isPeek else { onPointer?(p); return }
        let inBar = !barAway && p.y > bounds.height - LittleMetrics.barHeight
        onHover?(inBar ? hoverTarget(x: p.x, y: bounds.height - p.y) : .none)
        onPointer?(p)
    }

    /// Mirrors LittleToolbarView's layout (pill from x 83, 10pt gap, button, 7pt margin).
    private func hoverTarget(x: CGFloat, y: CGFloat) -> LittleHover {
        guard y >= 8, y <= 8 + LittleMetrics.controlHeight else { return .none }
        let w = bounds.width
        let buttonLeft = w - LittleMetrics.rightMargin - openButtonWidth()
        let pillRight = buttonLeft - LittleMetrics.pillGap
        if x >= LittleMetrics.pillLeft, x < pillRight {
            if showsPuzzle(), abs(x - (pillRight - 46)) <= 13 { return .puzzle }
            if abs(x - (pillRight - 15)) <= 13 { return .link }
            // The profile indicator at the pill's left, where the magnifier would be (#1157).
            let chipW = profileChipWidth()
            let chipLeft = LittleMetrics.pillLeft + LittleMetrics.profileChipLeading
            if chipW > 0, x >= chipLeft, x < chipLeft + chipW { return .profile }
            return .pill
        }
        if x >= buttonLeft, x < w - LittleMetrics.rightMargin {
            return showsChevron() && x >= w - LittleMetrics.rightMargin - LittleMetrics.chevronWidth ? .chevron : .open
        }
        return .none
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover?(.none)
        onPointer?(nil)
    }

    /// The area laid out: the final size while the window grows open, anchored top left.
    private var layoutBounds: NSRect {
        let size = frozenSize ?? bounds.size
        return NSRect(x: 0, y: bounds.height - size.height, width: size.width, height: size.height)
    }

    /// The strip's frame: across the top, or just above the window while a floating bar is away.
    private func barFrame(in b: NSRect) -> NSRect {
        let barH = barHeight
        return NSRect(x: 0, y: barAway ? b.maxY + 1 : b.maxY - barH, width: b.width, height: barH)
    }

    override func layout() {
        super.layout()
        let b = layoutBounds
        let fullscreen = window?.styleMask.contains(.fullScreen) ?? false
        if isCard {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cardBackground.frame = bounds
            CATransaction.commit()
        }
        toolbarHost.frame = barFrame(in: b)
        let inset = fullscreen || isPeek ? 0 : LittleMetrics.edgeInset
        // A floating bar takes no room: the page reaches the rim at the top as on the other sides.
        let top = floatsBar ? inset : barHeight
        page.frame = NSRect(x: inset, y: b.minY + inset, width: max(0, b.width - 2 * inset), height: max(0, b.height - top - inset))
        page.layer?.cornerRadius = pageCornerRadius
        let corners: CACornerMask = floatsBar ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        if page.layer?.maskedCorners != corners { page.layer?.maskedCorners = corners }
        for sub in page.subviews where sub.frame != page.bounds { sub.frame = page.bounds }
        onPageFrame?(convert(page.frame, to: nil))
    }

    /// The page's bottom corners follow the window's, just inside its rim.
    var pageCornerRadius: CGFloat {
        if isPeek { return PeekLayout.cornerRadius }
        guard let window = window as? LittleWindow, !window.styleMask.contains(.fullScreen) else { return 0 }
        return max(0, window.systemCornerRadius - LittleMetrics.edgeInset)
    }
}

extension StackedWindow {
    /// The windows on screen now, front to back.
    static func onScreen() -> [StackedWindow] {
        stack(from: CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
    }
}

/// Browser windows another app's window covered before a Little Window came up for a link from that app, each with the
/// window just in front of it (#607): macOS raised the browser window over the app the link came from, on its own display.
/// Arc's main window rises too; Cra's stays behind on purpose (docs/arc-parity.md).
struct BrowserWindowsBehind {
    static let none = BrowserWindowsBehind(pairs: [])
    private let pairs: [(window: NSWindow, anchor: Int)]

    private init(pairs: [(window: NSWindow, anchor: Int)]) { self.pairs = pairs }

    /// From the window order before Cra came forward.
    init(_ windows: [NSWindow], stack: [StackedWindow]) {
        let pid = getpid()
        pairs = windows.compactMap { w in
            guard w.isVisible, let anchor = LittleWindowRaise.anchor(for: w.windowNumber, in: stack, pid: pid) else { return nil }
            return (w, anchor)
        }
    }

    /// Out of sight while Cra comes forward for Picture in Picture's window (#741): AppKit raised a browser window then,
    /// over the app the user was in, for a moment. Each is behind another window, so nothing shows going.
    func takeOut() {
        for (w, _) in pairs where w.isVisible { w.orderOut(nil) }
    }

    /// Back where `takeOut` found each: just behind the window that was in front of it.
    func bringBackIn() {
        for (w, anchor) in pairs where !w.isVisible { w.order(.below, relativeTo: anchor) }
    }

    /// Each goes back behind its window. `clickedIfKey`: the Little Window has had the keys, so a browser window that has
    /// them now was clicked meanwhile and stays in front (LittleWindowRaise.goesBack).
    func putBack(clickedIfKey: Bool) {
        guard !pairs.isEmpty else { return }
        let stack = StackedWindow.onScreen()
        for (w, anchor) in pairs where w.isVisible
            && LittleWindowRaise.goesBack(w.windowNumber, behind: anchor, in: stack, isKey: w.isKeyWindow, clickedIfKey: clickedIfKey) {
            w.order(.below, relativeTo: anchor)
        }
    }
}

/// Traffic lights at Arc's spots (x 17/39/61, centred on the strip), grey until the pointer is
/// over them.
/// A panel like Little Arc's, so it can open on another app's full-screen Space (#186), that
/// otherwise acts as the window it was: main when titled, Escape left to the page and the app.
final class LittleWindow: NSPanel {
    /// The traffic lights are grey until the pointer is over them (Arc 1.172.1, 10 Nov 2026: three grey
    /// discs at rest, red ×, yellow − and green over the group, even with the window in front). Reporting
    /// them inactive draws the grey; AppKit colours the group while the pointer is on it (#329). The
    /// browser window keeps its lights coloured (see CraWindow).
    @objc(_hasActiveAppearanceForStandardWindowButton:)
    func hasActiveAppearance(forStandardWindowButton type: UInt) -> Bool { false }
    /// Arc's open animation: ~120 ms from a small rectangle to the full frame.
    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { LittleMetrics.openDuration }
    /// A Peek is borderless (Arc's card has no title bar) but still takes the keyboard, unless it
    /// waits on its tab out of sight (#242).
    var isParked = false
    override var canBecomeKey: Bool { !isParked }
    /// A panel never becomes main; a titled window did, and the browser window's active look
    /// and the page's hover state follow the main window.
    override var canBecomeMain: Bool { styleMask.contains(.titled) }
    /// AppKit tells accessibility a non-activating panel is a system dialog, and window managers
    /// (Raycast, Rectangle, Magnet) leave those alone: their shortcuts did nothing to a Little
    /// Window (X, 17 Nov 2026). It is a window a person works in, so it answers as a standard one.
    /// A Peek (borderless) is part of the browser window and keeps AppKit's answer.
    /// Clients ask by attribute name, which NSWindow answers without its getter, so both answer.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        styleMask.contains(.titled) ? .standardWindow : super.accessibilitySubrole()
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute == .subrole, styleMask.contains(.titled) { return NSAccessibility.Subrole.standardWindow.rawValue }
        return super.accessibilityAttributeValue(attribute)
    }
    /// NSPanel closes itself on Escape; a window passes it on.
    override func cancelOperation(_ sender: Any?) {
        nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender)
    }
    /// A non-activating panel takes clicks without bringing Cra forward; a window brings it. Also once it is an ordinary
    /// panel on a desktop (#581): a click comes the same way as before then (#641).
    override func sendEvent(_ event: NSEvent) {
        if styleMask.contains(.nonactivatingPanel) || styleMask.contains(.titled), !NSApp.isActive,
           [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            NSApp.activate(ignoringOtherApps: true)
            // Cra comes forward on the click, but a non-activating panel isn't raised with it: the window
            // stayed behind the app it was clicked over (#641). It comes to the front of its level itself.
            orderFrontRegardless()
        }
        // The page is a Chromium child window. With it key, a press on the bar reached the button
        // but its release never came, so Back, Forward, Refresh, the address and "Open in" did
        // nothing (GitHub #195). The browser window makes the window under a click key first for
        // its own children (MainWindowController.installChildClickMonitor); this window does too.
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), !isKeyWindow, canBecomeKey,
           NSApp.isActive, NSApp.keyWindow?.parent === self {
            makeKey()
        }
        super.sendEvent(event)
    }

    /// No longer a non-activating panel (#581). The style mask alone leaves AppKit's own flag, which is what the
    /// WindowServer goes by: picked in Mission Control, the window still lost the front as Mission Control closed. A
    /// panel made without the style keeps Cra in front, and so does this one once the flag is off too.
    func becomeActivating() {
        styleMask.remove(.nonactivatingPanel)
        let set = NSSelectorFromString("_setPreventsActivation:")
        guard responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method(for: set), to: Setter.self)(self, set, false)
    }

    /// AppKit's own flag (`_preventsActivation`); nil if AppKit has none.
    var preventsActivation: Bool? {
        let get = NSSelectorFromString("_preventsActivation")
        guard responds(to: get) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method(for: get), to: Getter.self)(self, get)
    }

    /// macOS's corner radius for this window (16 pt on macOS 26, larger than Arc's
    /// 10), read from the frame view's private `_cornerRadius`.
    var systemCornerRadius: CGFloat { Self.cornerRadius(of: self) }

    static func cornerRadius(of window: NSWindow) -> CGFloat {
        typealias RadiusIMP = @convention(c) (AnyObject, Selector) -> CGFloat
        let sel = NSSelectorFromString("_cornerRadius")
        guard let frameView = window.contentView?.superview, let method = class_getInstanceMethod(type(of: frameView), sel) else { return LittleMetrics.cornerRadius }
        let radius = unsafeBitCast(method_getImplementation(method), to: RadiusIMP.self)(frameView, sel)
        return radius > 0 ? radius : LittleMetrics.cornerRadius
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        positionTrafficLights()
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        positionTrafficLights()
    }

    private func positionTrafficLights() {
        guard !styleMask.contains(.fullScreen) else { return }
        for (i, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = standardWindowButton(type), let sv = b.superview else { continue }
            let target = NSPoint(x: 17 + CGFloat(i) * 22 - b.frame.width / 2, y: sv.bounds.height - LittleMetrics.barHeight / 2 - b.frame.height / 2)
            if abs(b.frame.origin.x - target.x) > 0.5 || abs(b.frame.origin.y - target.y) > 0.5 { b.setFrameOrigin(target) }
        }
    }
}

/// Borderless, non-activating tooltip panel (never takes key status).
final class LittleTooltipPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 120, height: 28),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }
}

/// Arc's hover tip: 28pt navy pill, 14pt semibold text, 20pt key caps.
final class LittleTooltipView: NSView {
    init(text: String, caps: [String]) {
        super.init(frame: .zero)
        let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        let textW = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let capsW = caps.isEmpty ? 0 : 2 + CGFloat(caps.count) * 20 + CGFloat(caps.count - 1) * 4
        let pillW = 10 + textW + (caps.isEmpty ? 0 : 6 + capsW) + (caps.isEmpty ? 10 : 6)
        // .padding(2) around the 28 pt pill.
        setFrameSize(NSSize(width: pillW + 4, height: 32))
        let pill = NSView(frame: NSRect(x: 2, y: 2, width: pillW, height: 28))
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor(LittlePalette.tooltip).cgColor
        pill.layer?.cornerRadius = 10
        pill.layer?.cornerCurve = .continuous
        pill.layer?.borderWidth = 1
        pill.layer?.borderColor = NSColor(LittlePalette.tooltipBorder).cgColor
        addSubview(pill)
        let label = NSTextField.sidebarLabel(size: 14, weight: .semibold)
        label.stringValue = text
        label.textColor = NSColor(LittlePalette.tooltipText)
        label.frame = NSRect(x: 10 - SidebarText.inset, y: (28 - 17) / 2, width: textW + 2 * SidebarText.inset, height: 17)
        pill.addSubview(label)
        var x = 10 + textW + 6 + 2
        for c in caps {
            let cap = NSView(frame: NSRect(x: x, y: 4, width: 20, height: 20))
            cap.wantsLayer = true
            cap.layer?.backgroundColor = NSColor(LittlePalette.tooltipCap).cgColor
            cap.layer?.cornerRadius = 5
            cap.layer?.cornerCurve = .continuous
            let glyph = NSTextField.sidebarLabel(size: 12, weight: .semibold)
            glyph.stringValue = c
            glyph.textColor = NSColor(LittlePalette.tooltipCapGlyph)
            glyph.alignment = .center
            glyph.frame = NSRect(x: -SidebarText.inset, y: (20 - 15) / 2, width: 20 + 2 * SidebarText.inset, height: 15)
            cap.addSubview(glyph)
            pill.addSubview(cap)
            x += 24
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Borderless child panel for the spaces menu; takes the keyboard for filtering.
final class LittlePopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Room round the menu for its shadow. Arc draws the menu in a transparent window with a soft shadow and no
    /// rim; the window server's shadow drew a grey rim round Arc's light menu.
    static let shadowMargin: CGFloat = 12
    private let menuShadow = CALayer()
    /// The menu, inset by the shadow's margin.
    var spaces: LittleSpacesPopup? {
        didSet {
            oldValue?.removeFromSuperview()
            guard let spaces, let host = contentView else { return }
            spaces.frame = host.bounds.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin)
            spaces.autoresizingMask = [.width, .height]
            host.addSubview(spaces)
        }
    }
    /// The menu's own frame on screen (the window is larger by the shadow's margin).
    var menuFrame: NSRect {
        get { frame.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin) }
        set { setFrame(newValue.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin), display: true) }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: LittleMoveMenu.width, height: 150),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        let host = LittlePopupShadowView(shadowLayer: menuShadow)
        host.wantsLayer = true
        menuShadow.shadowColor = NSColor.black.cgColor
        menuShadow.shadowOpacity = 0.2
        menuShadow.shadowRadius = 5
        menuShadow.shadowOffset = CGSize(width: 0, height: -2)
        host.layer?.addSublayer(menuShadow)
        contentView = host
        hidesOnDeactivate = false
        // Arc's menu is whole in the first frame after the click (#331): no system fade.
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }
}

/// The menu's window behind it: transparent, with the menu's shadow, which follows its size.
private final class LittlePopupShadowView: NSView {
    private let shadowLayer: CALayer

    init(shadowLayer: CALayer) {
        self.shadowLayer = shadowLayer
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let menu = bounds.insetBy(dx: LittlePopupPanel.shadowMargin, dy: LittlePopupPanel.shadowMargin)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = CGPath(roundedRect: menu, cornerWidth: LittleMoveMenu.cornerRadius, cornerHeight: LittleMoveMenu.cornerRadius,
                                   transform: nil)
        CATransaction.commit()
    }

    /// Only the menu takes clicks; its shadow doesn't.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

// MARK: - Strip

/// The strip's controls, drawn by AppKit: the address pill (search glyph, centred URL, the
/// extensions and copy-link icons) and the "Open in <Space> ⌘O | ⌄" button. Hover comes from
/// the shell's tracking (`state.hover`); clicks land here. They work on the first click even
/// when the page window holds key status, and only the empty parts of the strip drag the
/// window (a press on the pill or the button must not start a window-move session).
@MainActor
final class LittleToolbarView: NSView {
    private let state: LittleWindowState
    private let actions: LittleWindowActions
    private let store: SidebarStore
    private let gradient = CAGradientLayer()
    private let pill = NSView()
    /// The magnifier, or the open padlock for a page that isn't served over https (#330).
    private let search = NSImageView()
    private var isInsecure = false
    /// The open padlock before the address, when the profile indicator holds the left slot (#1157).
    private let labelPadlock = NSImageView()
    private var showsProfile = false
    /// For `cra://debug?littleShown`: whether the strip is drawn as light, the traffic lights' appearance, the
    /// address's colour, the strip's gradient ends and the space name's colour as drawn (#549), the padlock and the
    /// pill's text.
    var debugReadout: String {
        func hex(_ c: Any?) -> String {
            guard let c, CFGetTypeID(c as CFTypeRef) == CGColor.typeID else { return "-" }
            return NSColor(cgColor: c as! CGColor).map { Color(nsColor: $0).hexString } ?? "-"
        }
        let label = openLabel.attributedStringValue
        let name = label.length > 0 ? label.attribute(.foregroundColor, at: label.length - 1, effectiveRange: nil) as? NSColor : nil
        let lights = window?.standardWindowButton(.closeButton)?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        return "light=\(tones?.light == true ? 1 : 0) buttons=\(lights == .aqua ? "light" : lights == .darkAqua ? "dark" : "-") "
            + "text=\(urlLabel.textColor.map { Color(nsColor: $0).hexString } ?? "-") "
            + "gradient=\(hex(gradient.colors?.first))-\(hex(gradient.colors?.last)) name=\(name.map { Color(nsColor: $0).hexString } ?? "-") "
            + "padlock=\(isInsecure ? 1 : 0) address=\(urlLabel.stringValue)"
    }
    /// For `cra://debug?littleExtensions`: the pill's left slot (#1157): the profile indicator's x and width in the
    /// pill (- when hidden), the magnifier or padlock there, the padlock before the address, and the puzzle piece's x.
    var debugAccessory: String {
        layoutSubtreeIfNeeded()
        let chip = profileChip.isHidden ? "-" : "\(Int(profileChip.frame.minX)),\(Int(profileChip.frame.width))"
        let address = urlLabel.frame.minX + SidebarText.inset
        return "chip=\(chip) slot=\(search.isHidden ? "none" : isInsecure ? "padlock" : "magnifier") "
            + "labelPadlock=\(labelPadlock.isHidden ? 0 : 1) chipLeftOfAddress=\(!profileChip.isHidden && profileChip.frame.maxX <= address ? 1 : 0) "
            + "puzzleX=\(puzzle.isHidden ? "-" : "\(Int(puzzle.frame.midX))")"
    }
    /// The colours the strip is drawn in, from the page's colour and the Mac's appearance.
    private var tones: LittleChromeTones?
    /// Told the strip's colours, for the window behind the page's rim and its traffic lights; at once when set.
    var onStrip: ((LittleChromeTones) -> Void)? { didSet { if let tones { onStrip?(tones) } } }
    private let urlLabel = NSTextField.sidebarLabel(size: 13)
    private let puzzle = LittleIconView(symbol: "puzzlepiece.extension", size: 15)
    private let link = LittleIconView(symbol: "link", size: 14)
    private let profileChip = LittleProfileChip()
    private let openButton = NSView()
    private let openPart = NSView()
    private let openLabel = NSTextField.sidebarLabel(size: 13, weight: .medium)
    private let badge = NSView()
    private let badgeLabel = NSTextField.sidebarLabel(size: 11, weight: .medium)
    private let divider = NSView()
    private let chevronPart = NSView()
    private let chevron = NSImageView()
    /// Asked by the shell: does a press here hit a control (else it moves the window)?
    var isOverControl: ((NSPoint) -> Bool)?

    init(state: LittleWindowState, actions: LittleWindowActions, store: SidebarStore) {
        self.state = state
        self.actions = actions
        self.store = store
        super.init(frame: .zero)
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.insertSublayer(gradient, at: 0)
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 8
        pill.layer?.cornerCurve = .continuous
        addSubview(pill)
        search.wantsLayer = true
        search.layer?.cornerRadius = 5
        search.layer?.cornerCurve = .continuous
        search.imageScaling = .scaleNone
        showSecurity(insecure: false)
        pill.addSubview(search)
        urlLabel.alignment = .center
        pill.addSubview(urlLabel)
        labelPadlock.imageScaling = .scaleNone
        labelPadlock.isHidden = true
        pill.addSubview(labelPadlock)
        pill.addSubview(puzzle)
        pill.addSubview(link)
        pill.addSubview(profileChip)
        openButton.wantsLayer = true
        openButton.layer?.cornerRadius = 7
        openButton.layer?.cornerCurve = .continuous
        openButton.layer?.masksToBounds = true
        openButton.layer?.borderWidth = 1
        addSubview(openButton)
        openPart.wantsLayer = true
        openButton.addSubview(openPart)
        openPart.addSubview(openLabel)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 4
        badge.layer?.cornerCurve = .continuous
        badgeLabel.stringValue = "⌘O"
        badge.addSubview(badgeLabel)
        openPart.addSubview(badge)
        divider.wantsLayer = true
        openButton.addSubview(divider)
        chevronPart.wantsLayer = true
        chevron.imageScaling = .scaleNone
        chevronPart.addSubview(chevron)
        openButton.addSubview(chevronPart)
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func observe() {
        let (url, hover, popupOpen, space, spaces, profile, waiting, tones, extensions, extensionsOpen) = withObservationTracking {
            (state.url, state.hover, state.popupOpen, store.space(state.targetSpaceID) ?? store.focusedSpace, store.spaceOrder.count,
             // Arc's shouldShowProfileIndicators: only once there is a profile besides Default.
             store.profiles.isEmpty ? nil : store.profileName(state.profileID), state.awaitsFirstResponse,
             state.chromeTones(store: store), state.extensionCount, state.extensionsOpen)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if tones != self.tones { paint(tones) }
        let chevronShown = LittleMoveMenu.showsChevron(spaces: spaces)
        if state.showsChevron != chevronShown { state.showsChevron = chevronShown }
        divider.isHidden = !chevronShown
        chevronPart.isHidden = !chevronShown
        // Arc shows the host alone; a page without one (an internal page, a file) keeps its address.
        urlLabel.stringValue = url.isEmpty ? "" : LittleAddress.host(of: url) ?? SuggestionEngine.humanURL(url)
        showsProfile = profile != nil
        // Arc keeps the magnifier while a first response is awaited.
        showSecurity(insecure: !waiting && LittleAddress.isInsecure(url))
        pill.toolTip = url
        pill.layer?.backgroundColor = NSColor(hover == .pill ? tones.pillHover : tones.pill).cgColor
        puzzle.hovered = hover == .puzzle || extensionsOpen
        puzzle.isHidden = !LittleExtensionsMenu.showsButton(extensions: extensions)
        link.hovered = hover == .link
        profileChip.isHidden = profile == nil
        profileChip.name = profile ?? ""
        profileChip.hovered = hover == .profile
        let openTitle = SpaceMenuTitle.named(space.title, prefix: "Open in ")
        let text = NSMutableAttributedString(string: "Open in ", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                                                             .foregroundColor: NSColor(tones.label)])
        text.append(NSAttributedString(string: openTitle.displayedName, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold),
                                                                         .foregroundColor: NSColor(tones.spaceName)]))
        openLabel.attributedStringValue = text
        openButton.toolTip = "Open this page in \(space.title) as a tab (⌘O)"
        openPart.layer?.backgroundColor = hover == .open ? NSColor(tones.buttonHover).cgColor : nil
        chevronPart.layer?.backgroundColor = hover == .chevron ? NSColor(tones.buttonHover).cgColor : nil
        chevron.image = SidebarSymbols.image(popupOpen ? "chevron.up" : "chevron.down", size: 10, weight: .bold)
        needsLayout = true
    }

    /// Draws the strip and its controls in `tones`: the page's colour, or Arc's strip for the Mac's
    /// appearance before the page has one.
    private func paint(_ tones: LittleChromeTones) {
        self.tones = tones
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [NSColor(tones.left).cgColor, NSColor(tones.right).cgColor]
        openButton.layer?.backgroundColor = NSColor(tones.button).cgColor
        openButton.layer?.borderColor = NSColor(tones.buttonBorder).cgColor
        badge.layer?.backgroundColor = NSColor(tones.badge).cgColor
        divider.layer?.backgroundColor = NSColor(tones.buttonBorder).cgColor
        CATransaction.commit()
        urlLabel.textColor = NSColor(tones.text)
        badgeLabel.textColor = NSColor(tones.badgeText)
        chevron.contentTintColor = NSColor(tones.label)
        showSecurity(insecure: isInsecure)
        puzzle.tones = tones
        link.tones = tones
        profileChip.tones = tones
        onStrip?(tones)
    }

    /// The pill starts with a magnifier; a page that isn't served over https gets Arc's open padlock
    /// instead, orange on a pale orange tile (#330).
    /// With the profile indicator in that slot (Arc's URLField.Accessory, #1157), neither shows there: the padlock
    /// goes before the address instead (URLField.shouldShowInsecureIconInLabel).
    private func showSecurity(insecure: Bool) {
        isInsecure = insecure
        let padlock = tones.map { NSColor($0.padlock) } ?? LittlePalette.insecure
        search.isHidden = LittleAddressAccessory.pick(showsProfile: showsProfile, insecure: insecure) == .profileIndicator
        search.layer?.backgroundColor = insecure ? padlock.withAlphaComponent(0.10).cgColor : nil
        search.image = SidebarSymbols.image(insecure ? "lock.open" : "magnifyingglass", size: 13, weight: .medium)
        search.contentTintColor = insecure ? padlock : tones.map { NSColor($0.icon) }
        labelPadlock.isHidden = !LittleAddressAccessory.padlockInLabel(showsProfile: showsProfile, insecure: insecure)
        labelPadlock.image = SidebarSymbols.image("lock.open", size: 12, weight: .medium)
        labelPadlock.contentTintColor = padlock
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
        let w = bounds.width, ch = LittleMetrics.controlHeight, y: CGFloat = 8
        // Open button: 10 + "Open in <space>" + 6 + ⌘O (5 + text + 5) + 8 | 1 | 29 (no ⌄ with one space).
        let tw = ceil(openLabel.attributedStringValue.size().width)
        let bw = ceil(badgeLabel.attributedStringValue.size().width) + 10
        let partW = 10 + tw + 6 + bw + 8
        let openW = partW + (state.showsChevron ? 1 + LittleMetrics.chevronWidth : 0)
        if state.openButtonWidth != openW { state.openButtonWidth = openW }
        openButton.frame = NSRect(x: w - LittleMetrics.rightMargin - openW, y: y, width: openW, height: ch)
        openPart.frame = NSRect(x: 0, y: 0, width: partW, height: ch)
        openLabel.frame = NSRect(x: 10 - SidebarText.inset, y: (ch - 16) / 2, width: tw + 2 * SidebarText.inset, height: 16)
        badge.frame = NSRect(x: 10 + tw + 6, y: (ch - 16) / 2, width: bw, height: 16)
        badgeLabel.frame = NSRect(x: 5 - SidebarText.inset, y: (16 - 14) / 2, width: bw - 10 + 2 * SidebarText.inset, height: 14)
        divider.frame = NSRect(x: partW, y: 0, width: 1, height: ch)
        chevronPart.frame = NSRect(x: partW + 1, y: 0, width: LittleMetrics.chevronWidth, height: ch)
        chevron.frame = chevronPart.bounds
        // The pill fills the rest from x 83.
        let pillW = max(0, openButton.frame.minX - LittleMetrics.pillGap - LittleMetrics.pillLeft)
        pill.frame = NSRect(x: LittleMetrics.pillLeft, y: y, width: pillW, height: ch)
        // The padlock's tile sits 4 pt in from the pill's left and top, 22 pt square.
        search.frame = isInsecure ? NSRect(x: 4, y: 4, width: 22, height: ch - 8) : NSRect(x: 0, y: 0, width: 34, height: ch)
        // The URL is centred over the whole pill, 80 pt clear of each end.
        link.frame = NSRect(x: pillW - 2 - 26, y: 2, width: 26, height: 26)
        puzzle.frame = NSRect(x: pillW - 2 - 26 - 5 - 26, y: 2, width: 26, height: 26)
        let chipW = profileChip.isHidden ? 0 : profileChip.fittingWidth
        profileChip.frame = NSRect(x: LittleMetrics.profileChipLeading, y: (ch - LittleProfileChip.height) / 2,
                                   width: chipW, height: LittleProfileChip.height)
        if state.profileChipWidth != chipW { state.profileChipWidth = chipW }
        // The URL stays centred, clear of the chip on both sides.
        let clear = max(80, chipW > 0 ? LittleMetrics.profileChipLeading + chipW + 8 : 80)
        urlLabel.frame = NSRect(x: clear - SidebarText.inset, y: (ch - 16) / 2, width: max(0, pillW - 2 * clear) + 2 * SidebarText.inset, height: 16)
        // The padlock before the centred address, 4 pt clear of it.
        let textW = min(ceil(urlLabel.attributedStringValue.size().width), max(0, pillW - 2 * clear))
        labelPadlock.frame = NSRect(x: pillW / 2 - textW / 2 - 4 - 14, y: (ch - 14) / 2, width: 14, height: 14)
    }

    // MARK: Swipes

    private var swipe = LittleBarSwipe()

    /// Two fingers across the bar go back or forward, as over the page, where Chromium's history
    /// swipe takes them (#495, bensk). It needs System Settings' "Swipe between pages" on two fingers,
    /// as Chromium's does.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled else {
            super.scrollWheel(with: event)
            return
        }
        switch event.phase {
        case .mayBegin, .began:
            swipe.begin()
            if event.phase == .began, swipe.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                                 inverted: event.isDirectionInvertedFromDevice) { return }
        case .changed:
            if swipe.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice) { return }
        case .ended, .cancelled:
            if let direction = swipe.end(cancelled: event.phase == .cancelled) {
                actions.swipe(direction)
                return
            }
        default: break
        }
        super.scrollWheel(with: event)
    }

    // MARK: Clicks

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var mouseDownCanMoveWindow: Bool {
        guard let window, let isOverControl else { return true }
        return !isOverControl(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    /// Presses on the empty strip move the window before they get here (mouseDownCanMoveWindow).
    override func mouseDown(with event: NSEvent) {}

    /// cra://debug?littleToolbar=clickOpen: a mouse up on the "Open in" button's name, left of its ⌄ (#852).
    func debugClickOpen() -> Bool {
        guard let window, !openButton.isHidden, openButton.frame.width > 0 else { return false }
        let at = convert(NSPoint(x: openButton.frame.minX + 12, y: openButton.frame.midY), to: nil)
        guard let up = NSEvent.mouseEvent(with: .leftMouseUp, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        else { return false }
        mouseUp(with: up)
        return true
    }

    /// cra://debug?littleExtensions=…&click=puzzle: a mouse up on the puzzle piece's centre, through the bar's own
    /// mouseUp, as a pointer's would (#1157).
    func debugClick(_ part: String) -> Bool {
        guard let window, part == "puzzle" else { return false }
        let target = puzzle
        guard !target.isHidden, target.frame.width > 0 else { return false }
        let at = convert(pill.convert(NSPoint(x: target.frame.midX, y: target.frame.midY), to: self), to: nil)
        guard let up = NSEvent.mouseEvent(with: .leftMouseUp, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        else { return false }
        mouseUp(with: up)
        return true
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if openButton.frame.contains(p) {
            if !chevronPart.isHidden, chevronPart.frame.contains(openButton.convert(p, from: self)) { actions.togglePopup() }
            else if !state.url.isEmpty { actions.promote(nil) }
        } else if pill.frame.contains(p) {
            let q = pill.convert(p, from: self)
            if link.frame.contains(q) { actions.copyURL() }
            else if !profileChip.isHidden, profileChip.frame.contains(q) { actions.showProfileMenu(profileChip) }
            else if !puzzle.isHidden, puzzle.frame.contains(q) { actions.toggleExtensions() }
            else { actions.openCommandBar() }
        }
    }
}

/// Arc's ProfileIndicatorView in the Little Arc's address field (URLField.Accessory.profileIndicator):
/// the profile smiley ("archie"), the profile's name and a chevron, as it opens the profile menu, on
/// ProfileIndicatorBackgroundColor (dark: white at 31/255). Sized like the profile pill in Arc's tips.
final class LittleProfileChip: NSView {
    static let height: CGFloat = 22
    private let face = ProfileAvatarView(frame: NSRect(x: 6, y: 4, width: 14, height: 14))
    private let label = NSTextField.sidebarLabel(size: 11, weight: .medium)
    private let chevron = NSImageView()
    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    var name = "" { didSet { if name != oldValue { label.stringValue = name; needsLayout = true } } }
    var hovered = false { didSet { paint() } }
    /// The strip's colours: white at 31/255 on a dark strip as Arc draws it, black on a light one.
    var tones: LittleChromeTones? { didSet { paint() } }

    private func paint() {
        guard let tones else { return }
        layer?.backgroundColor = NSColor(hovered ? tones.chipHover : tones.chip).cgColor
        let ink = NSColor(hovered ? tones.iconHot : tones.text)
        label.textColor = ink
        face.ink = ink
        chevron.contentTintColor = ink
    }

    var fittingWidth: CGFloat {
        let textW = ceil((name as NSString).size(withAttributes: [.font: Self.font]).width)
        return 6 + 14 + 3 + textW + 4 + 8 + 6
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 60, height: Self.height))
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        label.font = Self.font
        label.lineBreakMode = .byClipping
        chevron.image = SidebarSymbols.image("chevron.down", size: 8, weight: .bold)
        chevron.imageScaling = .scaleNone
        addSubview(face)
        addSubview(label)
        addSubview(chevron)
        hovered = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let textW = ceil((name as NSString).size(withAttributes: [.font: Self.font]).width)
        let th = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 6 + 14 + 3 - SidebarText.inset, y: (Self.height - th) / 2, width: textW + 2 * SidebarText.inset, height: th)
        chevron.frame = NSRect(x: 6 + 14 + 3 + textW + 4, y: 0, width: 8, height: Self.height)
    }
}

/// Icon in the pill: 26pt hover square, brighter glyph.
private final class LittleIconView: NSView {
    private let glyph = NSImageView()
    var hovered = false { didSet { paint() } }
    var tones: LittleChromeTones? { didSet { paint() } }

    private func paint() {
        guard let tones else { return }
        glyph.contentTintColor = NSColor(hovered ? tones.iconHot : tones.icon)
        layer?.backgroundColor = hovered ? NSColor(tones.iconHover).cgColor : nil
    }

    init(symbol: String, size: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        glyph.image = SidebarSymbols.image(symbol, size: size)
        glyph.imageScaling = .scaleNone
        glyph.frame = bounds
        glyph.autoresizingMask = [.width, .height]
        addSubview(glyph)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Arc's LittleBrowserMoveMenu (`LittleMoveMenu`): "Search Spaces…" with a chevron-up button, then
/// one 46 pt row per space (a 26 pt tile with the emoji on the space colour) in a list that
/// scrolls past 350 pt, or "No results". The space "Open in" names leads, highlighted.
@MainActor
final class LittleSpacesPopup: NSView, NSTextFieldDelegate {
    private let state: LittleWindowState
    private let store: SidebarStore
    private let onPick: (UUID) -> Void
    private let onClose: () -> Void
    private let field = NSTextField()
    private let close = NSView()
    private let divider = NSView()
    private let scroll = NSScrollView()
    private let listView = FlippedView()
    private let empty = NSTextField.sidebarLabel(size: 13)
    private var rows: [NSView] = []
    private var list: [Space] = []
    /// "<space>:<tile>/<icon>" for each row whose space has an icon, for the debug readout.
    private var iconColors: [String] = []
    private var selected = 0 { didSet { refreshSelection(); revealSelected() } }
    private var revealOnLayout = true
    /// The strip's colours as the menu opens: Arc's light menu under a light strip, its navy one under a
    /// dark strip.
    private let tones: LittleChromeTones

    init(state: LittleWindowState, store: SidebarStore, onPick: @escaping (UUID) -> Void, onClose: @escaping () -> Void) {
        self.state = state
        self.store = store
        self.onPick = onPick
        self.onClose = onClose
        tones = state.chromeTones(store: store)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(tones.button).cgColor
        layer?.cornerRadius = LittleMoveMenu.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = LittleMoveMenu.border
        layer?.borderColor = NSColor(tones.buttonBorder).cgColor
        let h = LittleMoveMenu.headerHeight
        let glass = NSImageView(frame: NSRect(x: 16, y: 0, width: 14, height: h))
        glass.image = SidebarSymbols.image("magnifyingglass", size: 13, weight: .medium)
        glass.contentTintColor = NSColor(tones.menuGlyph)
        glass.imageScaling = .scaleNone
        addSubview(glass)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = tones.light ? NSColor(tones.menuTitle) : NSColor.white.withAlphaComponent(0.9)
        field.placeholderAttributedString = NSAttributedString(string: "Search Spaces...", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(tones.menuPlaceholder)])
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        addSubview(field)
        // Arc 1.172.1: a plain ∧ after an 18 pt rule (1.168 had a filled 28 pt button).
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(tones.buttonBorder).cgColor
        addSubview(divider)
        let up = NSImageView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        up.image = SidebarSymbols.image("chevron.up", size: 11, weight: .semibold)
        up.contentTintColor = NSColor(tones.menuGlyph)
        up.imageScaling = .scaleNone
        close.addSubview(up)
        addSubview(close)
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .allowed
        scroll.documentView = listView
        addSubview(scroll)
        empty.stringValue = "No results"
        empty.alignment = .center
        empty.textColor = NSColor(tones.menuGlyph)
        addSubview(empty)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(field)
    }

    private func rebuild() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let spaces = LittleMoveMenu.order(store.orderedSpaces.map(\.id), target: state.targetSpaceID).compactMap(store.space)
        list = q.isEmpty ? spaces : spaces.filter { $0.title.lowercased().contains(q) }
        rows.forEach { $0.removeFromSuperview() }
        iconColors = []
        let rh = LittleMoveMenu.rowHeight, ts = LittleMoveMenu.tileSize
        rows = list.map { s in
            let row = FlippedView()
            row.wantsLayer = true
            let tile = NSView(frame: NSRect(x: LittleMoveMenu.tileX, y: (rh - ts) / 2, width: ts, height: ts))
            tile.wantsLayer = true
            tile.layer?.cornerRadius = LittleMoveMenu.tileRadius
            tile.layer?.cornerCurve = .continuous
            let fill = s.theme.shown.accent ?? s.theme.shown.colors.first ?? "#888888"
            tile.layer?.backgroundColor = NSColor(hex: fill).cgColor
            // Arc 1.172.1: a 12 pt emoji, centred (a 🍎 12.5 pt wide in the 26 pt tile).
            let emoji = NSTextField.sidebarLabel(size: 12)
            emoji.stringValue = s.emoji
            emoji.alignment = .center
            emoji.frame = NSRect(x: -SidebarText.inset, y: (ts - 15) / 2 + 1, width: ts + 2 * SidebarText.inset, height: 15)
            tile.addSubview(emoji)
            if let image = SpaceIconImage.glyph(for: s, points: 11) {
                let glyph = NSImageView(frame: NSRect(x: 0, y: 0, width: ts, height: ts))
                glyph.image = image
                glyph.imageScaling = .scaleNone
                let icon = LittleMoveMenu.iconColor(onTile: fill)
                glyph.contentTintColor = NSColor(icon)
                iconColors.append(String(format: "%@:%@/#%02X%02X%02X", s.title, fill, Int((icon.r * 255).rounded()),
                                         Int((icon.g * 255).rounded()), Int((icon.b * 255).rounded())))
                tile.addSubview(glyph)
            }
            row.addSubview(tile)
            let title = NSTextField.sidebarLabel(size: LittleMoveMenu.titleSize, weight: .semibold)
            title.stringValue = s.title
            title.textColor = NSColor(tones.menuTitle)
            let tx = LittleMoveMenu.textX
            title.frame = NSRect(x: tx - SidebarText.inset, y: (rh - 16) / 2,
                                 width: LittleMoveMenu.width - tx - 14 + 2 * SidebarText.inset, height: 16)
            row.addSubview(title)
            listView.addSubview(row)
            return row
        }
        empty.isHidden = !list.isEmpty
        // The menu grows and shrinks with the list, its top edge where it was.
        if let panel = window as? LittlePopupPanel {
            let f = panel.menuFrame, h = LittleMoveMenu.frame(rows: list.count, in: .zero).height
            if f.height != h { panel.menuFrame = NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h) }
        }
        needsLayout = true
        refreshSelection()
    }

    private func refreshSelection() {
        for (i, r) in rows.enumerated() {
            r.layer?.backgroundColor = i == selected ? NSColor(tones.buttonHover).cgColor : nil
        }
    }

    /// Scrolls the list so the selected row is whole (arrow keys past the visible rows).
    private func revealSelected() {
        guard rows.indices.contains(selected) else { return }
        let clip = scroll.contentView
        let y = LittleMoveMenu.scrollOffset(showing: selected, from: clip.bounds.minY, rows: rows.count)
        guard y != clip.bounds.minY else { return }
        clip.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    override func layout() {
        super.layout()
        let h = LittleMoveMenu.headerHeight, w = bounds.width
        // Measured from the menu's right edge: the ∧ centred 22 pt in, the rule 38 pt in.
        close.frame = NSRect(x: w - 22 - 8, y: (h - 16) / 2, width: 16, height: 16)
        divider.frame = NSRect(x: w - 38, y: (h - 18) / 2, width: 1, height: 18)
        let fx = LittleMoveMenu.textX
        let fh = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: fx - SidebarText.inset, y: (h - fh) / 2, width: divider.frame.minX - 8 - fx + 2 * SidebarText.inset, height: fh)
        let rh = LittleMoveMenu.rowHeight
        scroll.frame = NSRect(x: 0, y: h, width: w, height: max(0, bounds.height - h))
        listView.frame = NSRect(x: 0, y: 0, width: w, height: CGFloat(rows.count) * rh)
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 0, y: CGFloat(i) * rh, width: w, height: rh)
        }
        empty.frame = NSRect(x: -SidebarText.inset, y: h + (LittleMoveMenu.noResultsHeight - 16) / 2, width: w + 2 * SidebarText.inset, height: 16)
        if revealOnLayout { revealOnLayout = false; revealSelected() }
    }

    // MARK: Debug (cra://debug?littleMenu=…)

    /// rows, the first row, the highlighted one, how far the list is scrolled, whether the
    /// highlighted row is whole in view, and each space icon's tile and colour.
    var debugState: String {
        layoutSubtreeIfNeeded()
        let clip = scroll.contentView.bounds
        let shown = rows.indices.contains(selected) && clip.contains(rows[selected].frame)
        let name = { (i: Int) in self.list.indices.contains(i) ? self.list[i].title : "-" }
        return String(format: "rows=%d first=%@ selected=%@ scroll=%.0f inView=%d empty=%d", list.count, name(0), name(selected),
                      clip.minY, shown ? 1 : 0, empty.isHidden ? 0 : 1)
            + " fill=\(Color(tones.button).hexString) names=\(Color(tones.menuTitle).hexString)"
            + (iconColors.isEmpty ? "" : " icons=" + iconColors.joined(separator: ","))
    }

    func debugMove(down n: Int) {
        for _ in 0..<n where !list.isEmpty { selected = (selected + 1) % list.count }
    }

    func debugType(_ text: String) {
        field.stringValue = text
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    // MARK: Keys and pointer

    func controlTextDidChange(_ obj: Notification) {
        rebuild()
        layoutSubtreeIfNeeded()
        selected = 0
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if list.indices.contains(selected) { onPick(list[selected].id) }
        case #selector(NSResponder.cancelOperation(_:)):
            onClose()
        case #selector(NSResponder.moveDown(_:)):
            if !list.isEmpty { selected = (selected + 1) % list.count }
        case #selector(NSResponder.moveUp(_:)):
            if !list.isEmpty { selected = (selected - 1 + list.count) % list.count }
        default:
            return false
        }
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// The row under the pointer, if it is over the visible list.
    private func row(at event: NSEvent) -> Int? {
        guard scroll.frame.contains(convert(event.locationInWindow, from: nil)) else { return nil }
        let p = listView.convert(event.locationInWindow, from: nil)
        return rows.firstIndex { $0.frame.contains(p) }
    }

    override func mouseMoved(with event: NSEvent) {
        if let i = row(at: event), i != selected { selected = i }
    }

    /// Clicks on the list land here (the rows only draw); its scroller keeps its own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit, hit !== scroll, hit.isDescendant(of: scroll), !(hit is NSScroller) { return self }
        return hit
    }

    override func scrollWheel(with event: NSEvent) {
        if scroll.frame.contains(convert(event.locationInWindow, from: nil)) { scroll.scrollWheel(with: event) }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if close.frame.contains(convert(event.locationInWindow, from: nil)) { onClose(); return }
        if let i = row(at: event), list.indices.contains(i) { onPick(list[i].id) }
    }
}
