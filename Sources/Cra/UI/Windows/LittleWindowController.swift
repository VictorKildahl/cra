import AppKit
import CraEngine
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
    /// The tab container the page loads in (#1535): its tab's, or its opener's; nil for none.
    var containerID: UUID?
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

enum LittleHover { case none, back, pill, profile, puzzle, link, open, chevron }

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
    /// The strip's Back arrow clicked (it shows only with a page behind): the page goes back.
    var goBack: () -> Void = {}
}

/// Arc's Little Arc chrome, measured at 2x (window 1688×1010, profile "default").
enum LittleMetrics {
    static let barHeight: CGFloat = 46
    static let controlHeight: CGFloat = 30      // pill and button: y 8…38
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
}

/// The Little Window's fixed colours: its tips, toast and dark ⌥⌘N card, and the padlock. The strip and the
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
    /// Not measured on Arc 1.177's toast (#1531): kept as a gradient of its own over no fill.
    static let toast: ShinyToast.Colors = (.clear, NSColor(srgbRed: 41 / 255, green: 18 / 255, blue: 77 / 255, alpha: 1),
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

extension LittleWindowState {
    /// The strip's and the "Open in" menu's colours now: Little Arc's own for the appearance the window opened in, as
    /// Arc keeps it (#1178), and the space "Open in" names.
    func chromeTones(store: SidebarStore) -> LittleChromeTones {
        let space = store.space(targetSpaceID) ?? store.focusedSpace
        return LittleChromeTones(openedDark: openedDark, target: space.theme)
    }
}

@MainActor
struct AgentHandoffSession {
    let tabID: UUID
    let handoffID: UUID
    let agentName: String
    let reason: String?
    var url: String
    var waiterState: MCPHandoffWaiterState
    let onReturn: (CraBrowser) -> Void
    let onCancel: () -> Void
    let onPromote: () -> Void
    let onTakeOver: () -> Void
    let onURLChange: (String) -> Void
}

@MainActor
final class LittleWindowController: NSWindowController, NSWindowDelegate, @preconcurrency CraBrowserDelegate {
    unowned let app: AppDelegate
    let state: LittleWindowState
    let actions = LittleWindowActions()
    let commandBar: CommandBarController
    var browser: CraBrowser?
    /// The window's notification observers, removed when it goes.
    let observers = ObserverBag()
    /// The page's view this window hid as Cra hid, shown again as Cra unhides (#1912).
    private weak var pageHiddenWithApp: NSView?

    /// Hides the page's view as Cra hides, so it stops drawing and its document is hidden, and shows it again as Cra
    /// unhides; a view something else hid in between stays as it is (AppHiddenPages, #1912).
    private func appHiddenChanged(_ hidden: Bool) {
        if hidden {
            guard let v = browser?.containerView, !v.isHidden,
                  AppHiddenPages.viewHidden(appHidden: true, inOwnSpace: false) else { return }
            v.isHidden = true
            pageHiddenWithApp = v
        } else if let v = pageHiddenWithApp {
            pageHiddenWithApp = nil
            if v === browser?.containerView { v.isHidden = false }
        }
    }
    var handoff: AgentHandoffSession?
    private(set) var isHandoff = false
    /// The page (a video) is in element fullscreen; the shell drops the bar for it.
    var pageFullscreen = false { didSet { shell.pageFullscreen = pageFullscreen } }
    /// The full-screen browser window this Little Window sat over when its page took full screen: leaving
    /// it brings the Little Window back over that window, not onto the desktop Space (#277).
    weak var fullScreenHost: NSWindow?
    /// Chrome's notices for this window's page (ExclusiveAccessNotice): Little Arc says only that the pointer is hidden.
    private var exclusiveAccessNotices = ExclusiveAccessNotices()
    /// Esc in the page's full screen while the page holds the keyboard (Arc: "[⎋] again to exit fullscreen").
    var keyboardLockEscape = KeyboardLockEscape()
    let shell: LittleShellView
    /// What the page asked for and nobody answered yet, the first one's card up while the page is in sight (#371).
    var permissionRequests: [PermissionRequest] = []
    var favicon: NSImage?
    var promoted = false
    /// The Peek goes because it expands into a tab: the page bounces in its card as it lands (#1827).
    var expandsIntoTab = false
    /// The app the window was opened over (a link from it, the shortcut pressed in it), which gets
    /// the keyboard back as the window closes (#430). AppDelegate keeps it up to date.
    var focusReturn = LittleWindowReturn(app: nil)
    /// The page moved into a tab of the browser window (Open in): that's where the keyboard goes.
    var movedToTab = false
    var handedBack = false
    /// Hosts a page's window.open (a sign-in popup); its URL arrives after it shows.
    let isPopupHost: Bool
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
    /// The space it was opened from (AppDelegate.originSpace): while that one is locked, the window is out of sight (#929).
    var originSpaceID: UUID?
    private(set) var hiddenWithSpace = false
    /// Names this window's page for Pause All Media (#438), as a tab's id names a tab's.
    let pageID = UUID()
    /// The page's sound as it starts or stops (the speaker's audible state holds 2 s), for Pause
    /// All Media's check that the page went quiet.
    var soundPlaying = false
    /// Another tab is on screen: the Peek is out of sight, its page alive, until its tab is back.
    var isParked = false { didSet { if isParked != oldValue { peekParent?.syncPeekAddress() } } }
    var dim: PeekDimPanel?
    /// The Peek's Close is the red Confirm pill, waiting for a second close (#425).
    var closeHold: PeekCloseHold?
    var closeHoldReset: DispatchWorkItem?
    /// The Esc the page hasn't handed back yet (#520).
    var escapes = PeekEscapePresses()
    /// The click catcher's frame (screen coordinates), for cra://debug?peekCatcher.
    var dimFrame: NSRect? { dim?.frame }
    var controls: PeekControlsPanel?
    /// The Peek is on its way out (closePeekAnimated), or gone (endPeek).
    var closingPeek = false { didSet { if closingPeek != oldValue { peekParent?.syncPeekAddress(); syncPermissionCard() } } }
    /// The Peek is shrinking into place; a page window attaching now waits for the end.
    var openingPeek = false
    /// #848: the look at the page after the window comes up, and how often this showing may bring it back.
    var pageCheck: DispatchWorkItem?
    var pageTries = LittlePageHealth.Tries()
    var pageCheckedOnKey = Date.distantPast
    /// `cra://debug?littleBreakNextShow=hide|size`: the next Little Window to come up leaves its page hidden or laid
    /// out at its grow-in's start, as a white Little Window from another app was found (#848).
    static var debugBreakNextShow: String?
    /// The pictures moving while the Peek opens or closes.
    var transition: PeekTransition?
    /// The link the Peek grew out of, which it closes back into (nil: the whole area).
    var peekSource: PeekSource?
    /// Two fingers on the page around the card (#944).
    var swipe = PeekSwipe()
    /// cra://debug?peekSwipe=: the time its made-up scroll events carry, which AppKit's own can't (#1826).
    var debugSwipeClock: TimeInterval?
    var debugSwipeLast: TimeInterval = 0
    /// What the swipe shows: nothing yet, its picture being made, the picture following the fingers, or the
    /// picture on its way back to the card's place.
    enum SwipeLook { case none, picturing(UUID), following(PeekTransition), settling }
    var swipeLook = SwipeLook.none
    var swipeCloseAnswer: PeekLayout.SourceAnswer?
    /// The Peek closed, and its page is asked whether it may go ("Leave site?", #944): Cancel brings it back.
    var closeQuestion: PageCloseAsk?
    /// What ⇧⌘T offered before this close, given back when Cancel keeps the Peek.
    var closedPeekBefore: ReopenClosedTab.ClosedPeek?
    /// The Peek closed because its link only downloaded (#1756): ⇧⌘T doesn't bring it back, which would download again.
    var closedForDownload = false
    /// The page as the close began (Chromium's screenshot), for the card growing back after Cancel.
    var closingPicture: CGImage?
    var commandPanel: CommandBarPanel!
    var commandHost: CommandBarView!
    var commandBarOpenedAt = Date.distantPast
    /// The window that took the keys from the bar and closed it (#429); nil when the bar closed itself.
    var commandBarLostKeysTo: CommandBarClosing.KeyHolder?
    /// MainWindowController's: the open bar waits on another desktop until this window has the keys (#1930).
    var commandBarWaitsOnItsDesktop = false
    var commandObserving = false
    var popup: LittlePopupPanel?
    /// Arc's extensions menu under the puzzle piece (#1157).
    var extensionsPanel: LittleExtensionsPanel?
    /// The "Open in" menu last closed because Cra lost the keyboard to another app (cra://debug?littleMenu).
    var popupClosedByFocusLoss = false
    private var tooltip: LittleTooltipPanel?
    var tooltipTimer: Timer?
    let toast = ShinyToast()
    /// Little Arc's download card over the page's bottom left corner (#1928).
    private(set) lazy var downloadCard = LittleDownloadCardPanel(window: { [weak self] in self?.window }, page: { [weak self] in self?.findPage?.rect })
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
    /// The link under the pointer, over this window's page's bottom left as in a browser window, in the colour of the
    /// space it opens into (a Peek: its window's), naming what a click does here (#1771). Made for the first link.
    var linkPreview: LittleLinkPreview {
        if let madeLinkPreview { return madeLinkPreview }
        let preview = LittleLinkPreview(window: { [weak self] in self?.window }, pageWindows: { [weak self] in self?.pageWindows ?? [] },
                                        page: { [weak self] in self?.findPage?.rect })
        let surface: LinkPreview.Surface = isPeek ? .peek : .littleWindow
        preview.view.surface = { surface }
        preview.view.optionCommandOpensLittleWindow = { [weak self] in self?.littleWindowSwitch == true }
        preview.view.themeColor = { [weak self] in
            guard let self else { return nil }
            return self.store.space(self.peekParent?.focusedSpaceID ?? self.state.targetSpaceID)?
                .theme.resolved(systemDark: SystemAppearance.shared.isDark).paletteSource
        }
        madeLinkPreview = preview
        return preview
    }
    /// The link preview once a link made it: what hides, moves or closes one, which a window that never showed a link has
    /// no need to make.
    private(set) var madeLinkPreview: LittleLinkPreview?
    /// The page's wait for its first response (GitHub #256), whether the toast shows it, and the
    /// check when it falls due.
    var target: LittleWindowTarget
    /// The link the window opened, or the address typed into its empty card, before redirects: what a
    /// profile change loads again while the page is still on that entry (CraCore LittleProfileChange).
    /// Nil for a popup host and for an address typed over a page, which goes on from its entry.
    var openedURL: String?
    /// ⌥⌘N's card (GitHub #337, CraCore LittleCard): an empty Little Window is only its command bar,
    /// 490 × 329 pt at the top right of the screen, with no strip, traffic lights or page. A row that
    /// opens a page turns it into the full window (`expandCard`); anything else that closes the bar
    /// fades it out (`dismissCard`).
    var isCard: Bool { shell.isCard }
    var cardFading = false

    /// The card and the page it opens keep the strip's opening appearance (#1178).
    private var pageAppearance: NSAppearance? {
        NSAppearance(named: state.openedDark ? .darkAqua : .aqua)
    }

    /// The size the window takes when the card opens a page: the one the user left it at, or the default.
    private let openSize: NSSize
    /// The size Cra last gave the window, or the last one remembered, and the displays then (LittleWindowPlacement.remembers).
    var placedSize: NSSize?
    var placedDisplays: [NSRect] = []
    var sizeSettles: DispatchWorkItem?
    /// The page's DevTools, docked in the page area as the browser window docks them in a pane
    /// (#348). ⌥⌘I opens and closes them (DevToolsToggle).
    var devTools = DevToolsToggle()
    lazy var boostTools = makeBoostTools()
    /// Arc gives a Library Peek's card only ✕ and ⤢, no Add To Split.
    var fromLibrary = false
    /// What the frontend is asked once it is up, and when it takes the keys (CraCore DevToolsFrontendCalls).
    var devToolsCalls = DevToolsFrontendCalls()
    /// Chromium's window for the DevTools frontend, while they are open.
    var devToolsView: NSView?
    /// The frontend is docked, Chrome's default; false once "Undock into separate window" is picked.
    var devToolsDocked = true
    /// The room the docked frontend left for the page.
    var devToolsPlaceholder: DevToolsPlaceholder?
    var devToolsClickMonitor: Any?

    var store: SidebarStore { app.store }
    var currentURL: String { browser?.currentURL ?? state.url }
    var hasPage: Bool { !currentURL.isEmpty && currentURL != "about:blank" }

    /// `url` nil makes a popup host: the browser adopts the next window.open
    /// Chromium hands it (see `CraBrowserDelegate.browser:popupHostForURL:`).
    /// `opener` is the page a link or popup came from; `fromTab` the tab a Peek came from, or a container's tab whose
    /// ⌥⌘-clicked link the window opens (#1751): it takes that tab's profile and container.
    /// `space` is the space a cra://open asked for (#168).
    /// `session` is the page whose sessionStorage a Peek's page starts with a copy of (PeekPage.startsWithTheTabsSession).
    /// `history` is the back and forward list a Peek had when it closed (⇧⌘T, #2320).
    init(app: AppDelegate, url: String?, peekOver parent: MainWindowController? = nil, opener: CraBrowser? = nil, fromTab: UUID? = nil,
         space: UUID? = nil, adopting adoptedBrowser: CraBrowser? = nil, handoff: AgentHandoffSession? = nil, session: CraBrowser? = nil,
         history: PageHistory? = nil) {
        self.app = app
        self.handoff = handoff
        self.isHandoff = handoff != nil
        isPopupHost = url == nil && adoptedBrowser == nil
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
        // Give Chromium the final Peek viewport on its first layout.
        let frame = parent?.peekFrame() ?? NSRect(origin: .zero, size: size)
        let window = LittleWindow(contentRect: frame,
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
        window.title = L10n.tr("Little Window")
        window.backgroundColor = LittlePalette.barNS
        window.contentView = shell
        // Tab (with Full Keyboard Access) reaches a Peek's bar buttons as they are now (ToolbarKeyboard).
        window.autorecalculatesKeyViewLoop = true
        if parent != nil {
            // Arc's Peek is a card: no title bar or traffic lights, 8 pt corners, a soft shadow with no line round it.
            // The window server's shadow drew a black line round the card (and a white one inside it over a dark
            // page), so the dim panel behind the card casts Arc's instead (PeekDimPanel.castShadow, #2005).
            shell.isPeek = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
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
                let stripAppearance = NSAppearance(named: tones.light ? .aqua : .darkAqua)
                window.standardWindowButton(.closeButton)?.superview?.appearance = stripAppearance
                self.shell.handoffBanner?.appearance = stripAppearance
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
        shell.showsBack = { [weak self] in LittleNavButtons.showsBack(canGoBack: self?.state.canGoBack ?? false) }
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
            if let url, url.isEmpty || url == "about:blank", adoptedBrowser == nil { enterCard() } else { placeWindow() }
        }
        window.appearance = isPeek ? NSAppearance(named: .darkAqua) : pageAppearance
        if let handoff {
            let presentation = MCPHandoffBanner.presentation(
                agentName: handoff.agentName,
                url: handoff.url,
                reason: handoff.reason,
                waiterState: handoff.waiterState
            )
            let banner = LittleHandoffBannerView(presentation: presentation)
            banner.appearance = pageAppearance
            banner.onReturn = { [weak self] in self?.returnHandoffToAgent() }
            shell.handoffBanner = banner
        }

        actions.openCommandBar = { [weak self] in self?.openCommandBar() }
        actions.copyURL = { [weak self] in self?.copyURL() }
        actions.promote = { [weak self] sid in self?.promote(to: sid) }
        actions.togglePopup = { [weak self] in self?.togglePopup() }
        actions.closePopup = { [weak self] in self?.closePopup() }
        actions.showProfileMenu = { [weak self] v in self?.showProfileMenu(from: v) }
        actions.toggleExtensions = { [weak self] in self?.toggleExtensions() }
        observeExtensions()
        // A swipe over the bar goes where the swipe over the page goes: back, closing the window on its first page, and forward (#495).
        actions.swipe = { [weak self] direction in
            switch direction {
            case .back: self?.swipeBack()
            case .forward: self?.browser?.goForward()
            }
        }
        // The strip's Back shows only with a page behind (LittleNavButtons), so it never closes the window.
        actions.goBack = { [weak self] in self?.browser?.goBack() }

        commandPanel = CommandBarPanel()
        commandHost = CommandBarView(controller: commandBar, favicons: app.favicons)
        commandPanel.contentView = commandHost
        commandHost.closable = LittleCard.barHasClose(card: false, littleWindow: true, peek: isPeek)
        commandPanel.delegate = self
        commandBar.onCommit = { [weak self] s, typed, mode in self?.handleCommit(s, typed: typed, mode: mode) }
        commandBar.currentPageURL = { [weak self] in self?.currentURL }
        commandBar.onClose = { [weak self] in self?.hideCommandPanel() }
        observers.observe(NSApplication.didBecomeActiveNotification) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settleActivation()
                self?.commandBarCraCameBack()
            }
        }
        observers.observe(NSApplication.didResignActiveNotification) { [weak self] _ in
            MainActor.assumeIsolated { self?.commandBarCraLeft() }
        }
        // Cra hidden (⌘H): the page stops drawing, as a browser window's do (AppHiddenPages, #1912).
        for (name, hidden) in [(NSApplication.didHideNotification, true), (NSApplication.willUnhideNotification, false)] {
            observers.observe(name, object: NSApp, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.appHiddenChanged(hidden) }
            }
        }
        commandBar.onNoticeSettings = { [weak self] in self?.app.showSettingsWindow(on: SettingsPlace(.profiles)) }
        commandBar.onNoticeLearnMore = { [weak self] in self?.app.openInNormalWindow(MainWindowController.privacyPage) }

        // The page's sign-ins (#172). Arc's Little Arc takes the profile of the space it opens into
        // and keeps it; a Peek uses its tab's, so a shared favorite peeks in its list's profile. A
        // link from a Little Window stays in its page's profile, and a popup has to: Chromium
        // hosts a popup in its opener's profile. nil is the Default profile.
        if let adoptedBrowser {
            state.profileID = app.store.profileID(path: adoptedBrowser.profilePath)
            refreshTarget()
            NotificationCenter.default.addObserver(self, selector: #selector(videoPlaybackChanged(_:)),
                                                   name: BrowserManager.visibleVideoPlaybackDidChange, object: nil)
            adoptedBrowser.containerView.removeFromSuperview()
            adoptedBrowser.containerView.isHidden = false
            adoptedBrowser.delegate = self
            attach(adoptedBrowser)
            let initialURL = adoptedBrowser.currentURL
            openedURL = initialURL
            state.url = initialURL == "about:blank" ? "" : initialURL
            state.title = adoptedBrowser.currentTitle
            if !state.title.isEmpty { window.title = state.title }
        } else {
            if let opener {
                state.profileID = app.store.profileID(path: opener.profilePath)
                // A container tab's pop-up is in its folder (#1535); the chip names the tab's profile.
                if let c = app.store.tabContainers.first(where: { app.store.containerPath($0) == opener.profilePath }) {
                    state.containerID = c.id
                    state.profileID = fromTab.flatMap { app.store.profileID(item: $0) }
                }
            } else if let fromTab, app.store.item(fromTab) != nil {
                state.profileID = app.store.profileID(item: fromTab)
                state.containerID = app.store.container(ofItem: fromTab)?.id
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
            let profilePath = isIncognito ? fromTab.flatMap { app.store.profilePath(item: $0) }
                : app.store.container(state.containerID).map(app.store.containerPath) ?? app.store.profilePath(profile: state.profileID)
            if isPeek { shell.layoutSubtreeIfNeeded() }
            let b = PageEngines.makeBrowser(frame: shell.page.bounds, url: url.map { $0.isEmpty ? "about:blank" : $0 }, delegate: self,
                                            incognito: isIncognito, profilePath: profilePath, opener: opener, history: history,
                                            duplicating: session?.currentURL == url ? nil : session)
            attach(b)
            openedURL = url
            state.url = (url == "about:blank" ? "" : url) ?? ""
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(headerOverridesChanged),
            name: BrowserHeadersService.didChangeNotification,
            object: nil
        )
        headerOverridesChanged()
        observeBarSetting()
    }

    required init?(coder: NSCoder) { fatalError() }

    func attach(_ b: CraBrowser) {
        browser = b
        // Embedded hosting: the page's view lives inside the page area.
        // Chrome-style hosting delivers a window later (-browser:didCreateHostWindow:).
        let v = b.containerView
        v.frame = shell.page.bounds
        v.autoresizingMask = [.width, .height]
        shell.page.addSubview(v)
        shell.onPageFrame = { [weak self] rect in
            self?.positionHostWindow(rect)
            self?.finder.refit()
            self?.downloadCard.refit()
            self?.madeLinkPreview?.refit()
        }
        finder.pageChanged()
        if let w = b.hostWindow { attachHostWindow(w) }
        headerOverridesChanged()
    }

    /// Chrome-style hosting: the page is a frameless Chrome window; attach it
    /// as a child window over the page area and round its bottom corners.
    private func attachHostWindow(_ w: NSWindow) {
        guard let window, !w.hangs(on: window) else { return }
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
        // CEF handed the page window over at its own small frame: shown during a Peek's open it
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
        if commandPanel.hangs(on: window) { window.removeChildWindow(commandPanel); window.addChildWindow(commandPanel, ordered: .above) }
    }

    /// Chromium's windows hung on this one: the page's and, docked, its DevTools' under it. They
    /// hide, fade and let clicks through together.
    var pageWindows: [NSWindow] {
        guard let window else { return [] }
        return [devToolsView?.window, browser?.hostWindow].compactMap { $0 }.filter { $0.hangs(on: window) }
    }

    func layoutPageWindows() { positionHostWindow(shell.convert(shell.page.frame, to: nil)) }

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
           let holder = EmbeddedDevTools.embed(dev, in: parent, below: v, browser: browser) {
            let frame = parent.convert(window.convertFromScreen(area), from: nil)
            if holder.frame != frame { holder.frame = frame }
            if let hole = devToolsPlaceholder { page = hole.pageRect(in: area) }
        } else if let view = devToolsView, let dev = view.window, dev.hangs(on: window) {
            place(dev, at: area, corners: .bottom)
            if let hole = devToolsPlaceholder { page = hole.pageRect(in: area) }
            if let cv = dev.contentView, view.frame != cv.bounds { view.frame = cv.bounds }
        }
        if besidePage, let v = browser?.containerView, let parent = v.superview {
            var frame = parent.convert(window.convertFromScreen(page), from: nil)
            // Arc's handle between the page and its docked DevTools (#1762), as in the main window's cards.
            let holder = EmbeddedDevTools.holder(in: parent)
            let split = devToolsDocked && devToolsPlaceholder != nil ? holder.flatMap { DevToolsHandle.split(room: frame, frontend: $0.frame) } : nil
            if let split { frame = split.page }
            EmbeddedDevTools.placeHandle(split, in: parent)
            if v.frame != frame { v.frame = frame }
        }
        guard let w = browser?.hostWindow, w.hangs(on: window) else { return }
        // The window's bottom corners are the page's only where it reaches them: beside DevTools
        // its edge is straight.
        // Nor above Zap's shelf, which has the window's corners.
        place(w, at: page, corners: shell.bottomBarHeight > 0 ? [] : AreaCorners.shared(by: page, with: area).intersection(.bottom))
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
        if let w = b.hostWindow, w.hangs(on: window) {
            w.makeKey()
            ChromiumPageFocus.focus(w)
        } else if b.hostWindow == nil, !(b is WebKitBrowser), let window, window.holds(b.containerView) {
            // The Chromium engine: the page's view is in this window, which takes the keys itself.
            window.makeKey()
            if let render = EmbeddedPages.renderView(in: b.containerView) { window.makeFirstResponder(render) }
        }
        if !(b is WebKitBrowser) { heldFocus.focused(loading: b.isLoading, committed: b.hasCommittedLoad) }
        b.setFocused(true)
        browsersBehind.putBack(clickedIfKey: true)
        // Focusing the page moves Chrome's hidden window over to this one (FollowWindow in the
        // engine's bridge.mm), and AppKit rebuilds the ordering group of the browser window it left:
        // the browser window rose over this one as it finished growing in (#500). It comes back on
        // top, with the page keeping the keys.
        if !isPeek, let window, window.isVisible { window.orderFront(nil) }
    }

    /// Focuses the Chromium page before AppKit delivers a context-menu press (`PageContextMenuActivation`, #1979).
    func activatePageForContextMenu(_ event: NSEvent) {
        guard PageContextMenuFocus.isContextMenuEvent(event),
              !isParked, !isCard, let browser, browser.isMember(of: CraBrowser.self), let window else { return }
        if window.isKeyWindow, let render = EmbeddedPages.renderView(in: browser.containerView),
           window.firstResponder === render { return }
        let broughtForward = !TestGesture.posted(event) && PageFirstClickPatch.bringsCraForward(event)
        guard PageContextMenuFocus.targetPage(for: event, in: window, broughtCraForward: broughtForward,
                                              pages: [(id: pageID, view: browser.containerView)]) != nil else { return }
        focusPage()
    }

    /// The browser windows another app's window covered before this window came up for a link (#607).
    var browsersBehind = BrowserWindowsBehind.none
    /// The window's size as `show` ordered it in and the scale the window server drew it at then, for
    /// cra://debug?littleShown: its final size, at the spring's first frame.
    var opened: (size: NSSize, scale: CGFloat)?

    /// Cra coming forward for a link raises the browser window (its main window then), and focusing the page moves
    /// Chrome's hidden window out of it (#500): the browser window goes back as the window shows, as the page takes
    /// focus, once it has grown in and 300 ms later, then this window forgets it.
    func putBrowserWindowsBackOnceShown() {
        browsersBehind.putBack(clickedIfKey: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.browsersBehind.putBack(clickedIfKey: true)
            self?.browsersBehind = .none
        }
    }

    /// Shows the window without making it key (a link opened in the background).
    /// Its space locked, or opened again: the window goes and comes back with its page as it was. A Peek waits with its
    /// tab instead (MainWindowController.syncPeeks).
    func hideWithSpace(_ hidden: Bool) {
        guard hidden != hiddenWithSpace, let window else { return }
        hiddenWithSpace = hidden
        if hidden { browser?.quietForLock() } else { browser?.setAudioMuted(false) }
        guard !isPeek else { return }
        if hidden {
            commandBar.close()
            finder.close()
            closePopup()
            window.orderOut(nil)
        } else {
            window.orderFront(nil)
            rejoinPage()
        }
    }

    func orderFrontInBackground() {
        window?.orderFront(nil)
        rejoinPage()
        cameUp()
    }

    /// The page window is an ordinary window, which can't join another app's full-screen
    /// Space: shown before this window, or by Chromium before it hands it over, it lands on the
    /// desktop, and making it key switched Spaces (#186). Ordered in again as this window's
    /// child, it joins this window's Space.
    func rejoinPage() {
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
        if let host = browser?.hostWindow, host.hangs(on: window), !away.contains(where: { $0 === host }) {
            window.removeChildWindow(host)
            window.addChildWindow(host, ordered: .above)
        }
        if commandPanel.hangs(on: window) { window.removeChildWindow(commandPanel); window.addChildWindow(commandPanel, ordered: .above) }
    }

    /// Where the window lands: centred on the screen under the pointer, cascaded
    /// off other little windows.
    private func placeWindow() {
        guard let window else { return }
        // Peeks and windows out of sight don't push it off the middle (#1871).
        let others = app.littleWindows.filter { $0 !== self }
            .map { LittleWindowPlacement.Other(isPeek: $0.isPeek, isShown: $0.window?.isVisible == true) }
        window.setFrame(LittleWindowPlacement.frame(size: window.frame.size, screen: placementScreen.visibleFrame,
                                                    cascade: LittleWindowPlacement.cascade(others)), display: false)
        notePlacedSize()
    }

    /// The screen a new Little Window opens on: the one under the pointer (in a test instance, its display).
    var placementScreen: NSScreen {
        let mouse = NSEvent.mouseLocation
        return TestScreen.littleScreen ?? TestScreen.screen ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Scenarios (cra://debug?littleOtherDesktop=): this window counts as on another desktop, which a test copy
    /// can't make (#738).
    var debugOnOtherDesktop = false

    /// Out or away, from the pointer's samples (ToolbarAutoHide, as the browser window's bar).
    var barTracker = ToolbarAutoHideTracker()

    /// The tracker's next look without the pointer moving: when the pointer's wait in the strip, or
    /// away from the bar, is over. Nothing else runs on a timer: the window's own pointer events are
    /// the samples.
    var barLook: Timer?

    /// The window's first responder, watched while the bar floats: Tab onto a Peek's bar button brings it out.
    var barFocusWatch: NSKeyValueObservation?
    /// The window `barFocusWatch` follows.
    weak var barFocusWindow: NSWindow?

    var extensionMenuOpen = false

    /// When the menu last closed because it lost the keys: a press on the puzzle piece takes them, so its mouse up
    /// would open the menu again right after closing it.
    var extensionsLostKeysAt: TimeInterval = 0

    /// When a mouse up last opened the menu: the first click on a Little Window can bring two mouse ups a few ms
    /// apart (seen with a real click, #1157), and the second closed the menu the first had just opened.
    var extensionsOpenedByUpAt: TimeInterval = -1

    /// The strip's page colour: the page's background as soon as it is reported, then its corner's reading.
    var stripColor = LittleStripColor()
    /// What Cra puts on the page, as on a tab's (Arc styles and blocks Little Arc's page as a tab's); it goes with
    /// the page into a tab.
    let pageStyle = PageStyle()
    /// Focus the page was given while the engine held its first load for the ad filter (HeldPageFocus).
    var heldFocus = HeldPageFocus()


    /// What the page's settings say, for its PageStyle: a Peek's page takes the theme of the space its tab is in
    /// (the window's if the tab is gone), a Little Window's the space "Open in" names.
    var pageStyleSettings: PageStyle.Settings {
        let store = app.store, incognito = isIncognito
        let space = isPeek ? peekSourceTab.flatMap { store.spaceID(ofItem: $0) } ?? peekParent?.focusedSpaceID : state.targetSpaceID
        return PageStyle.Settings(blockCookieBanners: store.settings.blockCookieBanners, removesAdblockWarnings: store.settings.removesAdblockWarnings,
                                  keptLightCSS: { PageStyle.engineHandlesAdaptiveDark ? "" : store.settings.keptLightCSS(url: $0) },
                                  cookieBannerCSS: { store.cookieBannerCSS },
                                  themeCSS: {
                                      incognito ? nil : store.themeDataCSS(space: space, systemDark: NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
                                  })
    }

    /// The lists, Dark websites' sites or a boost changed: the page as they now stand.
    func refreshElementHiding() { if let browser { pageStyle.applyElementHiding(to: browser, settings: pageStyleSettings) } }
    func refreshKeptLight() { if let browser { pageStyle.applyKeptLight(to: browser, settings: pageStyleSettings) } }
    func reapplyBoost(host: String, scripts: Bool) {
        if let browser { pageStyle.reapplyBoost(to: browser, host: host, scripts: scripts) }
    }

    // MARK: Boosts

    /// Beside a Peek, the editor hangs from the browser window, as the card may be drawn in it.
    func openBoostEditor(_ id: UUID) {
        guard let window, let boost = BoostStore.shared.boost(id) else { return }
        guard let parent = peekParent, let pw = parent.window else {
            return BoostEditorController.shared.open(boost, over: window, owner: window, tools: boostTools)
        }
        BoostEditorController.shared.open(boost, over: pw, beside: parent.peekFrame(), owner: window, tools: boostTools)
    }

    func makeBoostTools() -> BoostPageTools {
        BoostPageTools(
            page: { [weak self] in self?.browser },
            shelf: { [weak self] model in
                guard let self else { return false }
                self.shell.bottomBar = nil
                guard let model else { return false }
                let space = self.store.space(self.state.targetSpaceID) ?? self.store.focusedSpace
                let strip = self.state.themeColor.isEmpty ? nil : self.state.themeColor
                self.shell.bottomBar = ZapShelfHostingView(rootView: ZapShelfView(model: model, colors: .current(theme: space.theme, toolbarHex: strip)))
                return true
            },
            toggleDevTools: { [weak self] in self?.runDevTools(.toggle) },
            devToolsOpen: { [weak self] in self?.devTools.state == .open },
            toast: { [weak self] in self?.showToast($0) },
            shelfMetrics: { [weak self] in (self?.shell.bottomBarHeight ?? 0, self?.shell.page.frame.height ?? 0) })
    }

    /// The page's own background as the engine last reported it ("" while a new page has none), for the bar's sample.
    var pageBackground = ""

    // MARK: ⌥⌘N's card (#337)

    private func enterCard() {
        guard let window else { return }
        shell.showCard(dark: state.openedDark)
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
    func expandCard() {
        guard isCard, let window else { return }
        commandHost.card = nil
        commandPanel.appearance = nil
        shell.isCard = false
        shell.hidesBar = false
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(type)?.isHidden = false }
        window.styleMask.insert(.resizable)
        window.minSize = LittleMetrics.minSize
        let screen = window.screen ?? placementScreen
        window.setFrame(LittleCard.expanded(from: window.frame, to: openSize, in: screen.visibleFrame), display: true)
        notePlacedSize()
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
    func dismissCard() {
        guard isCard, !cardFading, let window, window.isVisible else { return }
        cardFading = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = LittleCard.fadeDuration
            window.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.closeWindow() }
        }
    }

    // MARK: Tooltips (Arc: navy pill under the control after a short hover, key caps for shortcuts)

    private func scheduleTooltip(for h: LittleHover) {
        tooltipTimer?.invalidate()
        hideTooltip()
        let spec: (String, [String])? = switch h {
        case .back: (L10n.tr("Go Back"), ["⌘", "["])
        case .puzzle: (L10n.tr("Extensions"), [])
        case .link: (L10n.tr("Copy URL"), ["⇧", "⌘", "C"])
        case .chevron: (L10n.tr("More Spaces"), [])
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
        case .back: LittleNavButtons.backLeft + LittleNavButtons.size / 2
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

    func hideTooltip() {
        guard let t = tooltip else { return }
        tooltip = nil
        window?.removeChildWindow(t)
        t.orderOut(nil)
    }

    // MARK: Spaces popup (Arc: LittleBrowserMoveMenu)

    func togglePopup() {
        if popup != nil { closePopup() } else { openPopup() }
    }

    func openPopup() {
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

    // MARK: Promote / close

    @objc private func headerOverridesChanged() {
        let svc = BrowserHeadersService.shared
        let summary = isIncognito ? nil : browser.flatMap { svc.bannerSummary(forBrowser: $0) }
        let dismissed = summary.map { svc.isBannerDismissed(for: $0.ownerIDs) } ?? false
        if let owners = summary?.ownerIDs {
            shell.headerBannerView.onDismiss = { BrowserHeadersService.shared.dismissBanner(owners: owners) }
            shell.headerBannerView.onTogglePause = { BrowserHeadersService.shared.togglePause(owners: owners) }
            shell.headerBannerView.onAbort = { BrowserHeadersService.shared.abortFromBanner(owners: owners) }
            shell.headerStripView.onExpand = { BrowserHeadersService.shared.expandBanner(owners: owners) }
        } else {
            shell.headerBannerView.onDismiss = nil
            shell.headerBannerView.onTogglePause = nil
            shell.headerBannerView.onAbort = nil
            shell.headerStripView.onExpand = nil
        }
        shell.updateHeaderOverrideBanner(summary: summary, dismissed: dismissed)
    }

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
        downloadCard.close()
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
            if fromLibrary { parent.leaveLibrary() }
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
        // A Peek's page lands right below the tab the Peek came from when that tab is in the space it opens in, as Arc's
        // Expand puts it (#2201); a Little Window's, or one sent to another space, goes where new tabs go.
        let source = spaceID == nil && peekParent != nil ? peekSourceTab.flatMap { store.item($0) != nil ? $0 : nil } : nil
        let slot = source.flatMap { src -> LinkTabPlacement.Slot? in
            let at = store.spaceID(ofItem: src)
            return at == nil || at == sid ? target.browsers.peekExpandSlot(from: src, space: sid) : nil
        }
        let tab = store.createTab(url: b.currentURL, title: b.currentTitle, in: sid, select: true, parent: slot?.parent,
                                  index: slot?.index, window: target.windowID, container: state.containerID)
        if let favicon, let key = FaviconKey.key(for: b.currentURL) { app.favicons.store(favicon, forKey: key, persist: !isIncognito) }
        movedToTab = true
        if let pendingHandoff = handoff {
            handoff = nil
            pendingHandoff.onPromote()
        }
        shell.handoffBanner = nil
        movePage(b, to: tab.id, in: target)
        // Expanded from the Library, the page goes to the space on screen, which the Library covered (#2320).
        if fromLibrary { target.leaveLibrary() }
        target.showWindow(nil)
        if !HitchMonitor.background {
            target.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func movePage(_ page: CraBrowser, to tab: UUID, in destination: MainWindowController) {
        promoted = true
        page.endCaptureFreeze()
        endDevTools(of: page)
        // An agent's page handed over and taken with ⌘O is the user's tab now: Chromium stops muting it, and its
        // downloads, permission prompts and app links are the user's (#1709). The agent let go of it first (onPromote).
        page.handToUser()
        let asked = takePermissionRequests()
        browser = nil
        let fullscreen = pageFullscreen
        // The page arrives styled: the tab keeps what was put on it rather than running its boost's script again.
        destination.browsers.adopt(page, for: tab, style: pageStyle)
        // What it asked for and nobody answered, its tab asks, once the move is done (as BrowserManager.handOffPermissions).
        if !asked.isEmpty {
            DispatchQueue.main.async {
                for r in asked { page.delegate?.browser(page, requestsPermissionForOrigin: r.origin, kinds: r.kinds, completion: r.completion) }
            }
        }
        window?.close()
        // Chromium says only when the page's full screen changes, so a page that comes full screen is the new
        // window's to take full screen, once it shows the tab; or Esc had nothing to leave (#1642).
        if fullscreen {
            DispatchQueue.main.async { [weak destination] in destination?.browsers.browser(page, didChangeFullscreen: true) }
        }
    }

    func showHandoffWindow() {
        guard let window else { return }
        if HitchMonitor.background {
            orderFrontInBackground()
            return
        }
        if window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            focusPage()
            return
        }
        let behind = BrowserWindowsBehind(app.mainWindows.compactMap(\.window), stack: StackedWindow.onScreen())
        behind.putBack(clickedIfKey: false)
        browsersBehind = behind
        show()
    }

    func returnHandoffToAgent() {
        guard let b = browser, let pendingHandoff = handoff else { return }
        promoted = true
        handoff = nil
        // An agent's page has nobody to ask: no, as this window closing always answered.
        takePermissionRequests().forEach { $0.completion(false) }
        tooltipTimer?.invalidate(); hideTooltip()
        closeCapture()
        closePopup()
        closeExtensions()
        commandBar.close()
        finder.close()
        endDevTools(of: b)
        b.delegate = nil
        b.containerView.removeFromSuperview()
        b.containerView.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
        b.containerView.isHidden = false
        shell.handoffBanner = nil
        browser = nil
        pendingHandoff.onReturn(b)
        window?.close()
        app.removeLittleWindow(self)
    }

    func cancelHandoffFromAgentOrRevoke() {
        promoted = true
        handoff = nil
        takePermissionRequests().forEach { $0.completion(false) }
        tooltipTimer?.invalidate(); hideTooltip()
        closeCapture()
        closePopup()
        closeExtensions()
        commandBar.close()
        finder.close()
        if let b = browser {
            endDevTools(of: b)
            b.delegate = nil
            b.containerView.removeFromSuperview()
            browser = nil
        }
        shell.handoffBanner = nil
        window?.close()
        app.removeLittleWindow(self)
    }

    func updateHandoffWaiterState(_ waiterState: MCPHandoffWaiterState) {
        guard var current = handoff, current.waiterState != waiterState else { return }
        current.waiterState = waiterState
        handoff = current
        let presentation = MCPHandoffBanner.presentation(
            agentName: current.agentName,
            url: current.url,
            reason: current.reason,
            waiterState: current.waiterState
        )
        shell.handoffBanner?.configure(with: presentation)
    }

    func updateHandoffURL(_ url: String) {
        guard var current = handoff, current.url != url else { return }
        current.url = url
        handoff = current
        let presentation = MCPHandoffBanner.presentation(
            agentName: current.agentName,
            url: current.url,
            reason: current.reason,
            waiterState: current.waiterState
        )
        shell.handoffBanner?.configure(with: presentation)
        current.onURLChange(url)
    }

    var debugHandoffBannerSummary: String {
        guard let banner = shell.handoffBanner else { return "none" }
        let origin = MCPHandoffBanner.originDisplay(for: handoff?.url)
        let waiter = handoff.map { String(describing: $0.waiterState) } ?? "none"
        return "origin=\(origin) waiter=\(waiter) buttonVisible=\(banner.isButtonVisible) button=\(banner.buttonTitle) text=\(banner.displayedText)"
    }

    func takeOverHandoff() -> Bool {
        guard let pendingHandoff = handoff else { return false }
        handoff = nil
        pendingHandoff.onTakeOver()
        return true
    }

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
    /// The page's area on screen, for scenarios (#1928).
    var debugPageOnScreen: NSRect? { findPage?.rect }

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
        // A Peek is a card over its browser window and can't be full screen itself: the page leaves it for a Today
        // tab, as Expand does, and the window takes it full screen as any tab's (#1642: it was held in the card).
        // After Chromium's call returns: the page moves to another window.
        if isPeek {
            if fullscreen { DispatchQueue.main.async { [weak self] in self?.promote(to: nil) } }
            return
        }
        syncFloatingBar()
        // Only a full-screen-primary window gets a full-screen Space of its own (#277: not while it opens).
        if fullscreen, !isPeek {
            fullScreenHost = app.mainWindows.lazy.compactMap(\.window).first {
                $0.styleMask.contains(.fullScreen) && $0.isOnActiveSpace && $0.screen == window.screen
            }
            window.collectionBehavior.insert(.fullScreenPrimary)
        }
        if fullscreen != window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    /// Arc's toast for what the page took (Little Arc: only the pointer, "Your cursor is hidden…").
    func browser(_ browser: CraBrowser, exclusiveAccessNotice notice: CraExclusiveAccessNotice, force: Bool) {
        guard browser === self.browser, let notice = ExclusiveAccessNotice(rawValue: notice.rawValue),
              let toast = exclusiveAccessNotices.update(notice, force: force, inLittleWindow: true) else { return }
        CraLog.note("page notice: \(toast.text)")
        showToast(toast.text)
    }

    /// A target=_blank link in a Little Window loads in it, rather than one more Little Window each time
    /// (LittleWindowLinks, #599). In a Peek, it leaves the Peek for a tab (PeekTrigger.leavesPeek, #202). A Shift-clicked
    /// link opens in a new window from either, as in Arc 1.178 (WindowLinkClick, #1771); it loaded in the window.
    func browser(_ browser: CraBrowser, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        if url.lowercased().hasPrefix("cra:") { return false }
        let click = PageLastClick.last(in: browser.containerView)
        if let outcome = WindowLinkClick.newTabOrWindow(url, shiftClick: shiftClick, newTab: newTab, clickModifiers: click.modifiers,
                                                        clickAge: click.age, in: linkPlace, littleWindowSwitch: littleWindowSwitch) {
            follow(outcome, to: url, from: browser)
            return true
        }
        if isPeek, PeekTrigger.leavesPeek(url, shiftClick: shiftClick, newTab: newTab) {
            openTabFromPeek(url, inBackground: false)
            return true
        }
        guard isPeek ? shiftClick : LittleWindowLinks.loadsInWindow(url, shiftClick: shiftClick, newTab: newTab) else { return false }
        browser.loadURL(url)
        return true
    }

    /// A page this window's page opened with window.open and holds on to stays a window of its own
    /// (LittleWindowLinks, #1335). A Peek's goes as before: a tab (PeekTrigger.leavesPeek, #202).
    func browser(_ browser: CraBrowser, keepsOpenedPageForURL url: String) -> Bool {
        !isPeek && !LittleWindowLinks.loadsInWindow(url, shiftClick: false, newTab: true, keepsOpener: true)
    }

    /// Links that want a new tab (the page menu's) open another little window; one a WebKit page opens loads in it first
    /// (WindowLinkClick.tabBehind and tabInFront, #1771). A Peek's open as tabs in its window's space.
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

    func browser(_ browser: CraBrowser, requestsTranslationOfText text: String, at rect: NSRect) {
        guard browser === self.browser else { return }
        SelectionTranslator.shared.present(text: text, atPageRect: rect, in: browser.containerView)
    }

    /// A click the engine may make a Little Window or a split view of (Chromium's split view click and ⌘-click, every link
    /// click on WebKit, before its own way): where its keys ask in a Peek or a Little Window (WindowLinkClick, #1771).
    func browser(_ browser: CraBrowser, opensLittleWindowForURL url: String, clickModifiers: UInt, clickAge: TimeInterval) -> Bool {
        guard let outcome = WindowLinkClick.outcome(of: url, clickModifiers: clickModifiers, clickAge: clickAge, in: linkPlace,
                                                    littleWindowSwitch: littleWindowSwitch)
        else { return false }
        follow(outcome, to: url, from: browser)
        return true
    }

    /// An Option-clicked link, which Chromium downloads: where its keys ask in a Peek or a Little Window
    /// (WindowLinkClick, #1771). A page's own download stays one (LinkSplitClick.opensSplit(downloadOf:)).
    func browser(_ browser: CraBrowser, opensSplitForDownloadURL url: String, clickModifiers: UInt, clickAge: TimeInterval) -> Bool {
        guard LinkSplitClick.opensSplit(downloadOf: url, clickModifiers: clickModifiers, clickAge: clickAge),
              let outcome = WindowLinkClick.outcome(of: url, clickModifiers: clickModifiers, clickAge: clickAge, in: linkPlace,
                                                    littleWindowSwitch: littleWindowSwitch)
        else { return false }
        follow(outcome, to: url, from: browser)
        return true
    }

    /// Where this window's links are, for WindowLinkClick.
    private var linkPlace: WindowLinkClick.Place { isPeek ? .peek : .littleWindow }

    /// Settings ▸ Links ▸ "⌥⌘-click opens a Little Window" takes a ⌥⌘-click here: not in an incognito window, as from its
    /// tabs (BrowserManager).
    var littleWindowSwitch: Bool { store.settings.littleWindowOnOptionCommandClick && !isIncognito }

    /// Opens a link where its click's keys asked (WindowLinkClick, #1771), after the engine's call returns: the new
    /// window makes a page of its own, a Little Window in its opener's container (#1751). The click is used up.
    private func follow(_ outcome: WindowLinkClick.Outcome, to url: String, from browser: CraBrowser) {
        PageLastClick.taken()
        CraLog.note("little window link: \(outcome) (\(isPeek ? "peek" : "little window"))")
        let incognito = browser.isIncognito, space = state.targetSpaceID
        DispatchQueue.main.async { [weak self, weak browser] in
            guard let self, let browser else { return }
            switch outcome {
            case .loadsHere: browser.loadURL(url)
            case .newWindow: self.app.openLink(url, in: .new, space: space, fromIncognito: incognito)
            case .splitWithTab: self.closeIntoSplit(url)
            case .littleWindow: _ = self.app.openLittleWindow(url: url, opener: browser, space: space)
            }
        }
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
    /// closing the Peek for a tab would close the page waiting on it. A link a Little Window's page opens behind it (a
    /// ⌘-click, a middle click) loads in it, as in Arc 1.178 (WindowLinkClick.tabBehind, #1771); the page Chromium made
    /// for it goes.
    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? {
        if url.lowercased().hasPrefix("cra:") { return nil }
        if background, let outcome = WindowLinkClick.tabBehind(url, in: linkPlace) {
            follow(outcome, to: url, from: browser)
            return nil
        }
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
}

/// What only a WebKit page asks: a link it opens in a tab, behind it or in front (⇧⌘, ⌥⇧⌘), loads in a Little Window,
/// as Chromium's does (WindowLinkClick.tabBehind and tabInFront, #1771); any other tab goes where it went
/// (requestsNewTabWithURL).
extension LittleWindowController: WebKitPageDelegate {
    func webKitPage(_ browser: CraBrowser, opensLinkTabWithURL url: String, inBackground background: Bool) {
        if let outcome = background ? WindowLinkClick.tabBehind(url, in: linkPlace) : WindowLinkClick.tabInFront(url, in: linkPlace) {
            follow(outcome, to: url, from: browser)
            return
        }
        self.browser(browser, requestsNewTabWithURL: url, inBackground: background)
    }

    /// The system Picture in Picture window's back-to-tab button: a Little Window has no tab to go back to.
    func webKitPageReturnsFromPictureInPicture(_ browser: CraBrowser) {}
}
