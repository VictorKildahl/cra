import AppKit
import SwiftUI

/// The window's content view: gradient background, sidebar (anchored,
/// hidden, or floating over the content on hover), a resize handle, and the
/// content area: one rounded card per pane (Arc's toolbar strip on top, the
/// Chromium view below) with dragger handles in the gaps between panes. With
/// no tab selected a card with no page keeps the toolbar over the gradient.
final class ShellView: NSView {
    /// Behind-window blur for vibrant (Arc-style) themes.
    let vibrancy = NSVisualEffectView()
    /// Light vibrant themes: an untinted behind-window blur (CABackdropLayer) under a
    /// black dim and a white lift gradient. The system materials all tint and cap the
    /// backdrop pass-through, so Arc's measured intercept and slope were unreachable with
    /// them (docs, 25 Oct 2026). Falls back to `vibrancy` when the layer class is missing.
    let backdropHost = NSView()
    private var backdropLayer: CALayer?
    /// In fullscreen there is nothing behind the window to capture (the backdrop read black),
    /// so NSVisualEffectView, and with it Arc's sidebar, swaps its capture for the desktop
    /// tint (CAChameleonLayer). We do the same (GitHub #83).
    private var desktopTintLayer: CALayer?
    var windowFullscreen = false { didSet { if windowFullscreen != oldValue { invalidateSpaceBackdrop(); needsLayout = true } } }
    /// AppKit's answer to whether the window draws its active look (MainWindowController.materialActiveNow).
    let activeAppearance = ActiveAppearanceProbe()
    private var loggedBackdrop: String?
    private let dimLayer = CALayer()
    private let liftLayer = CAGradientLayer()
    /// Light theme that wants the blur path (setTheme).
    private(set) var vibrantLight = false
    /// Arc's one-colour themes, light or dark: the blur under SpacePalette.solidAlpha's material.
    private(set) var solidBackdrop = false
    /// Arc's light material under a solid theme, for a space on Light (or Auto while macOS is light, #455).
    private(set) var solidLightMaterial = false
    /// The material under a gradient whose colours read dark (SidebarBackdrop.solidActiveDarkGradient, #643).
    private(set) var solidDarkGradient = false
    /// Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366): SidebarGlass's material in place of Arc's.
    private(set) var glass = false
    /// A one-colour theme, and macOS's own Dark: an inactive window lays both on Arc's dark grey (#876).
    private(set) var solidOneColour = false
    private(set) var macOSDark = false
    /// What the backdrop layer draws now (cra://debug?themeShown prints its grey).
    private(set) var drawnBackdrop: SidebarBackdrop?
    /// System Settings ▸ Accessibility ▸ Display ▸ Reduce transparency (or Increase contrast):
    /// AppKit's materials, and Arc's sidebar, go opaque. The backdrop layer path follows (GitHub #156).
    private var reduceTransparency = ReduceTransparency.shared.isOn
    var usesBackdropLayer: Bool { (solidBackdrop || vibrantLight || vibrantDark) && backdropLayer != nil }
    /// Lifts the dark blur toward Arc's mid-grey base before the gradient goes on.
    let vibrancyLift = NSView()
    let backgroundHost: NSView
    let sidebarHost: NSView
    let resizeHandle = ResizeHandleView()
    /// The content area (card minus nothing): holds the pane cards and handles.
    let contentContainer = NSView()
    /// Pane cards in pane order (one card, `noTabID`, when nothing is selected).
    private(set) var paneCards: [PaneCardView] = []
    private var handles: [SplitDraggerHandleView] = []
    /// The split's dividers, for scenarios.
    var dividerHandles: [SplitDraggerHandleView] { handles }
    /// Keeps embedded page views that no pane shows right now.
    let parkingView = NSView()
    /// DevTools dock on the right of the focused page, like Chrome's default.
    let devToolsHost = NSView()
    let devToolsDivider = NSView()
    let devToolsHandle = DevToolsResizeHandle()
    var devToolsVisible = false { didSet { needsLayout = true } }
    var devToolsWidth: CGFloat = 460 { didSet { needsLayout = true } }
    /// Chrome-style DevTools: the frontend draws the dock split itself (can_dock), so its
    /// window covers the whole card body and the page is laid over its placeholder.
    var devToolsFrontendDocked = false { didSet { needsLayout = true } }
    /// The page rect (window coordinates) the frontend-docked layout produced; overlays follow it.
    var frontendPageRect: NSRect? { didSet { if oldValue != frontendPageRect { needsLayout = true } } }
    /// An extension's side panel (chrome.sidePanel) right of the panes, Chrome's place for it.
    let sidePanel = ExtensionSidePanelCard()
    let sidePanelHandle = DevToolsResizeHandle()
    /// The panel's width; 0 = no panel.
    var sidePanelWidth: CGFloat = 0 { didSet { if sidePanelWidth != oldValue { needsLayout = true } } }
    /// Settings ▸ Extensions ▸ Side panels: the header in the card, or above it as in Dia. The page's area moves with it.
    var sidePanelLook = ExtensionSidePanelLook.headerInCard {
        didSet { if sidePanelLook != oldValue { sidePanel.look = sidePanelLook; needsLayout = true } }
    }
    /// The panel page's area (window coordinates), nil while no panel shows.
    var onSidePanelFrame: ((NSRect?) -> Void)?
    /// Reports the dock area (window coordinates) so the DevTools child window follows it.
    var onDevToolsFrame: ((NSRect) -> Void)?
    /// Reports each pane's page area (window coordinates) so Chrome-style page windows follow it.
    var onPaneFrames: (([UUID: NSRect]) -> Void)?
    /// Animated transitions (sidebar, pane add/remove): target page areas + duration, so page windows animate alongside.
    var onAnimatePaneFrames: (([UUID: NSRect], TimeInterval, CAMediaTimingFunction) -> Void)?
    /// The user dragged a divider and let go: new width factors per pane.
    var onPaneResizeEnded: (([UUID: CGFloat]) -> Void)?
    /// The same for a grid split: its new column and row sizes, nil for equal ones (Discussion #1050).
    var onGridResizeEnded: ((SplitGridFactors?) -> Void)?
    /// The same for a stacked split: its stacks with their new sizes.
    var onStacksResizeEnded: ((SplitStacks) -> Void)?
    var onPaneResizeBegan: (() -> Void)?
    /// A divider drag just snapped its two sides equal (#1417): the window plays the haptic tick.
    var onDividerSnap: (() -> Void)?
    /// Builds a pane's toolbar (the window controller owns the environment).
    var makeToolbar: ((UUID?) -> NSView)?
    /// Where the status bubble and find bar live (the content container, or an
    /// overlay panel's content view when pages are separate windows).
    private(set) var overlayParent: NSView
    /// Set while the sidebar/card frames are being animated; layout() then leaves them alone.
    private var animatingFrames = false
    /// Set while panes animate open/closed; layout() keeps their frames.
    private var animatingPanes = false
    /// Arc's loading bar at the window's top middle (in the margin above the card, or on the card's
    /// top), for the front tab.
    let loadingIndicator = LoadingIndicatorView()
    private var loadingTabID: UUID?
    let statusHost: NSView
    let findHost: NSView

    /// Stand-in pane id for the no-tab state (a card with no page).
    static let noTabID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    private(set) var paneIDs: [UUID] = []
    private(set) var paneFactors: [UUID: CGFloat] = [:]
    private(set) var splitOrientation: SplitOrientation = .horizontal
    /// Links ▸ "Show four panes as a grid" (Discussion #1050, not in Arc): four or more panes lay out
    /// as a grid (`SplitGridLayout`) with these sizes.
    var splitGrid = false { didSet { if splitGrid != oldValue { needsLayout = true } } }
    private(set) var gridFactors = SplitGridFactors()
    /// Whether the panes on screen are in a grid.
    var showsGrid: Bool { !showsStacks && SplitGridLayout.applies(panes: paneCards.count, enabled: splitGrid) }
    /// Links ▸ "Stack panes in a split" (not in Arc): the split's stacks while the setting is on, nil otherwise.
    private(set) var splitStacks: SplitStacks?
    /// Whether the panes on screen sit in stacks (`SplitStackLayout`); they take the grid's place.
    var showsStacks: Bool { SplitStacks.applies(splitStacks, ids: paneCards.map(\.tabID), enabled: true) }
    /// The stacks as they show, their panes in their lines, for a drop's proposal; nil for a row or column.
    var shownStackLines: [[UUID]]? { showsStacks ? splitStacks?.pruned(to: paneCards.map(\.tabID)).lines : nil }
    private(set) var focusedPaneID: UUID?
    /// A tab or link dragged over the panes (PageSplitDrop): Arc opens an empty pane where it
    /// would land, and the others make room for it, until the drag leaves or ends.
    /// It is an `.insert`, or a `.stack` (Links ▸ "Stack panes in a split"), never a `.replace`.
    private(set) var dropPreview: SplitDropProposal.Target?
    static let dropRegionID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    let dropRegion = SplitDropRegionView()
    /// The pane a drop would replace: Arc rings it as it rings the focused pane.
    var dropReplaceID: UUID? { didSet { if dropReplaceID != oldValue { updateFocusRings() } } }
    /// Panes without a page (Arc's tinted "Search or Enter URL…" pane).
    private(set) var emptyPaneIDs: Set<UUID> = []
    /// The space is dark for the focused pane's glow (SplitPaneLook.glowSpaceIsDark), which the translucent
    /// sidebar's dark glass doesn't decide.
    var glowSpaceDark = false {
        didSet { if glowSpaceDark != oldValue { updateFocusRings() } }
    }

    var isDarkTheme = false {
        didSet {
            for c in paneCards { c.isDark = isDarkTheme }
            for h in handles { h.darkSpace = isDarkTheme }
            refreshLoadingInk()
        }
    }
    /// The space's Auto, Light or Dark and how light its colours are, for a card with no tab (CardVeil.noTabCard, #669).
    var cardGround: (appearance: String, lightness: Double) = ("auto", 0.5) {
        didSet { for c in paneCards { c.ground = cardGround } }
    }
    /// An Incognito window: its card with no tab stays dark whatever View ▸ Appearance says (CraCore IncognitoLook, #1702).
    var isIncognito = false {
        didSet { for c in paneCards { c.incognito = isIncognito } }
    }
    func followEmptyCard(from: SpaceTheme, to: SpaceTheme, progress: Double, tracking: Bool, settling: Bool, velocity: Double) {
        guard let card = paneCards.first(where: { $0.tabID == Self.noTabID }) else { return }
        if tracking {
            let a = PaneCardView.noTabVeil(for: from.emptyCardGround, incognito: isIncognito)
            let b = PaneCardView.noTabVeil(for: to.emptyCardGround, incognito: isIncognito)
            card.trackNoTabVeil(a + (b - a) * CGFloat(progress))
        } else if settling {
            card.settleNoTabVeil(to: from.emptyCardGround, velocity: velocity)
        }
    }

    /// The release updates the card before the store observer runs. A rapid round trip can put
    /// the original theme back before that observer ever sees a different theme.
    func syncEmptyCardAfterSwipe(to theme: SpaceTheme) {
        guard let card = paneCards.first(where: { $0.tabID == Self.noTabID }), card.ground != cardGround else { return }
        cardGround = theme.emptyCardGround
    }

    var debugEmptyCardVeilSettle: String? {
        paneCards.first(where: { $0.tabID == Self.noTabID })?.debugVeilSettle
    }

    /// The ring around the focused split pane: the space's shadedDark (PaneCardView.focusRing).
    var focusRingColor: NSColor? { didSet { if focusRingColor != oldValue { updateFocusRings() } } }
    /// Each tab's page background ("#RRGGBB"), painted under its page window (PaneCardView.pageColor).
    var pageColors: [UUID: String] = [:] {
        didSet {
            for c in paneCards where c.pageColor != pageColors[c.tabID] { c.pageColor = pageColors[c.tabID] }
            refreshLoadingInk()
        }
    }
    /// Each tab's Reader (#1202), laid over its page in the card that shows the tab (PaneCardView.reader).
    var readers: [UUID: NSView] = [:] {
        didSet {
            for c in paneCards where c.reader !== readers[c.tabID] { c.reader = readers[c.tabID] }
        }
    }
    /// Each tab's toolbar colour ("#RRGGBB"), painted behind its toolbar (PaneCardView.toolbarColor).
    var toolbarColors: [UUID: String] = [:] {
        didSet {
            for c in paneCards where c.toolbarColor != toolbarColors[c.tabID] { c.toolbarColor = toolbarColors[c.tabID] }
            refreshLoadingInk()
        }
    }

    var sidebarWidth: CGFloat = CraMetrics.sidebarDefaultWidth { didSet { needsLayout = true } }
    /// While the Library is in the sidebar, or a swipe is bringing it in: the tab sidebar the page
    /// keeps its width from (nil inside when the Library brought out a hidden sidebar). The page
    /// moves with the Library's edge and past the window's instead of narrowing (LibraryWidth.page, #340).
    var pageBesideLibrary: () -> PageBesideLibrary? = { nil }
    struct PageBesideLibrary { var tabSidebar: CGFloat? }
    /// The Library can dock temporarily after coming out over a page with the tab sidebar hidden.
    var libraryOpenedFromHidden: () -> Bool = { false }
    /// The Library on its way in from a hidden sidebar (LibrarySwipe, "From a hidden sidebar"): the
    /// page card rides the Library's edge from where it rests. nil at rest.
    var libraryRevealFromHidden: (reveal: CGFloat, library: CGFloat)? { didSet { needsLayout = true } }
    /// Off while the Library has the sidebar: its width is not the user's to drag.
    var sidebarResizable = true { didSet { needsLayout = true } }
    var sidebarVisible = true { didSet { needsLayout = true } }
    var floatingSidebar = false { didSet { needsLayout = true } }
    var contentFullscreen = false { didSet { needsLayout = true } }
    /// The tab whose page is in full screen: in a split it takes the whole content area and the other panes are out of
    /// sight until it leaves (SplitPaneLayout.fullscreenPane, #1111).
    var contentFullscreenTabID: UUID? { didSet { if oldValue != contentFullscreenTabID { needsLayout = true } } }
    /// Settings ▸ "Pages fill the window edge to edge" (GitHub #24): no margin, square cards.
    var edgeToEdge = false { didSet { needsLayout = true } }
    /// Settings ▸ Tabs ▸ "Rounded corners" (Ideas #582): edge to edge, the cards keep their round.
    var edgeToEdgeRoundedCorners = false { didSet { if edgeToEdgeRoundedCorners != oldValue { needsLayout = true } } }
    /// Settings ▸ General ▸ Pages ▸ Margin (Ideas #366): the room round the card, Arc's 10 pt by default (PageMargin).
    var pageMargin = PageMargin.arc { didSet { if pageMargin != oldValue { needsLayout = true } } }
    /// Settings ▸ Design ▸ Sidebar ▸ Tab size ▸ Corners (CornerRoundness): the card's corner as a share of Arc's.
    var cornerRoundness = CornerRoundness.arc { didSet { if cornerRoundness != oldValue { needsLayout = true } } }
    /// The card's inset from the window's edges as it stands: 0 where it fills the window.
    var cardInset: CGFloat { CGFloat(PageMargin.inset(margin: pageMargin, fillsWindow: fillsWindow)) }
    /// The gap between split panes: Arc's 10 pt at Arc's margin, thinner with the margin (#1521).
    var splitGap: CGFloat { CGFloat(PageMargin.splitGap(margin: pageMargin, fillsWindow: fillsWindow)) }
    /// Settings ▸ Sidebar on the right (GitHub #464): the window's layout in a mirror (SidebarSide).
    var sidebarSide: SidebarSide = .left {
        didSet {
            guard sidebarSide != oldValue else { return }
            resizeHandle.side = sidebarSide
            needsLayout = true
        }
    }
    /// How far right of their spot in a left-hand sidebar the window's traffic lights sit. They
    /// stay in the sidebar's top row, so on the right they go with the sidebar (#464).
    var trafficLightsOffset: CGFloat {
        guard sidebarSide == .right else { return 0 }
        return max(0, frames(sidebarVisible: true, floating: false, fullscreen: false, width: sidebarWidth).sidebar.minX)
    }
    /// The card fills the window: edge to edge, or full screen with the sidebar hidden, as in Arc
    /// (CraCore CardFill, #315), or a page in full screen.
    var fillsWindow: Bool { contentFullscreen || fills(sidebarVisible: sidebarVisible) }
    private func fills(sidebarVisible: Bool) -> Bool {
        CardFill.fillsWindow(edgeToEdge: edgeToEdge, fullScreen: windowFullscreen, sidebarShown: cardHasDockedSidebar(sidebarVisible))
    }

    private func cardHasDockedSidebar(_ visible: Bool) -> Bool { visible && !libraryOpenedFromHidden() }
    /// For `cra://debug?windowState`: how far the card sits from the window's left, bottom, right and
    /// top edges, its corner radius and whether it fills the window, e.g. `0,0,0,0 r0 fills=1`.
    var cardReadout: String {
        let f = contentContainer.frame
        return String(format: "%.0f,%.0f,%.0f,%.0f r%.0f fills=%d", f.minX, f.minY, bounds.maxX - f.maxX, bounds.maxY - f.maxY,
                      cardCornerRadius, fillsWindow ? 1 : 0)
    }
    /// For `cra://debug?emptyCard`: the window's card while no tab is selected, its white veil and
    /// whether it casts its shadow, e.g. `veil=0.65 shadow=1` (CraCore CardVeil); `none` with a tab.
    var emptyCardReadout: String {
        guard !hasTab, let card = paneCards.first(where: { $0.tabID == ShellView.noTabID }) else { return "none" }
        return card.backgroundReadout
    }
    /// For `cra://debug?windowState`: the sidebar's side, the window edge it stands on ("none" while it
    /// is hidden, "floating" while it is out over the page), its width, and how far the window's close
    /// button sits inside it, e.g. `right edge=right w=264 lights=+13` (#464).
    var sidebarReadout: String {
        let f = sidebarHost.frame
        let edge = sidebarDetached ? "floating" : abs(f.minX - bounds.minX) < 0.5 ? "left" : abs(f.maxX - bounds.maxX) < 0.5 ? "right" : "none"
        let lights = window?.standardWindowButton(.closeButton).map { "\(Int(($0.frame.minX - f.minX).rounded()))" } ?? "-"
        return "\(sidebarSide.rawValue) edge=\(edge) w=\(Int(f.width)) lights=+\(lights)"
    }
    /// Whether a lone page has a bar: the toolbar, or the developer bar on a Developer Mode site
    /// (AppSettings.showsBar(above:), #185).
    var showToolbar = true { didSet { needsLayout = true } }
    /// Whether the cards carry their bars. Arc keeps every pane's bar in a split even with the
    /// toolbar hidden (View ▸ Show Toolbar is disabled while a split is open, GitHub #178).
    var panesShowBars: Bool { barsShown(panes: paneCards.count, fullscreen: contentFullscreen) }
    private func barsShown(panes: Int, fullscreen: Bool) -> Bool { !fullscreen && (showToolbar || panes > 1) }
    /// Settings ▸ Design ▸ Pages ▸ "Hide the toolbar until you need it", for the page on screen
    /// (AppSettings.hidesToolbar(above:)): a lone card's bar floats over its page and the pointer at
    /// the card's top brings it out (ToolbarAutoHide).
    var autoHideToolbar = false {
        didSet {
            guard autoHideToolbar != oldValue else { return }
            if !autoHideToolbar { stopToolbarTracking() }
            needsLayout = true
        }
    }
    /// Settings ▸ Design ▸ Pages ▸ "Show the toolbar without waiting": the floating bar comes out on
    /// the first pointer sample in the strip and goes on the first one away, with no waits at all;
    /// only the quick slide still plays in both directions.
    var revealToolbarAtOnce = false {
        didSet {
            toolbarTracker.revealWait = ToolbarAutoHide.revealWait(atOnce: revealToolbarAtOnce)
            toolbarTracker.hideDelay = ToolbarAutoHide.hideDelay(atOnce: revealToolbarAtOnce)
        }
    }
    /// Whether the card's bar floats over its page instead of sitting above it.
    var toolbarFloats: Bool { floats(panes: paneCards.count, fullscreen: contentFullscreen) }
    private func floats(panes: Int, fullscreen: Bool) -> Bool {
        // With pages in their own windows (embedPages off) the page is a window over the card,
        // as with DevTools open, and a bar in the card can't float over it.
        ToolbarAutoHide.floats(enabled: autoHideToolbar, toolbarShown: barsShown(panes: panes, fullscreen: fullscreen), panes: panes,
                               developerBar: paneCards.first?.developerBar != nil,
                               devToolsOpen: devToolsVisible || !EmbeddedPages.isEnabled, pageFullscreen: fullscreen)
    }
    /// Whether the bars take room above their pages: shown, and not floating over them.
    var barsTakeRoom: Bool { panesShowBars && !toolbarFloats }
    /// What a card's bar takes from the top of its page with that many panes on screen.
    private func barInset(_ c: PaneCardView, panes: Int, fullscreen: Bool) -> CGFloat {
        guard barsShown(panes: panes, fullscreen: fullscreen) else { return 0 }
        return floats(panes: panes, fullscreen: fullscreen) && c.hasPage ? 0 : c.toolbarHeight
    }
    /// Whether the floating toolbar is out, from where the pointer is and how long it has been there.
    private var toolbarTracker = ToolbarAutoHideTracker()
    /// Mouse events find the strip. A timer covers missed moves, the strip's wait and dismissal.
    private var toolbarPoll: Timer?
    private var toolbarMoves: [Any] = []
    private var toolbarActivation: [NSObjectProtocol] = []
    /// The window's first responder, watched while a bar floats: Tab onto one of its buttons brings it out.
    private var toolbarFocusWatch: NSKeyValueObservation?
    private weak var toolbarFocusWindow: NSWindow?
    /// The clock the toolbar's waits run on, and where the pointer is in the shell's coordinates
    /// (nil: nowhere that counts); the tests stand both in.
    var toolbarNow: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    lazy var toolbarPointer: () -> NSPoint? = { [unowned self] in
        guard let window, toolbarReceivesPointer else { return nil }
        return self.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    }
    private var toolbarReceivesPointer: Bool {
        guard let window, NSApp.isActive, window.isVisible else { return false }
        return window.isKeyWindow || window.isMainWindow
    }
    var hasTab = false { didSet { needsLayout = true } }
    var onEdgeHover: ((Bool) -> Void)?
    /// Set again each time the window becomes key; only a change rebuilds the backdrop.
    var windowActive = true {
        didSet { if windowActive != oldValue { invalidateSpaceBackdrop(); onWindowActiveChange?() } }
    }
    /// The floating sidebar's ground follows the window's active look as the docked sidebar's does (#1304).
    var onWindowActiveChange: (() -> Void)?

    /// Dark imported themes use the under-window material calibration.
    private(set) var vibrantDark = false

    /// Update the material flags and window backing together. A Space swipe can stage the new
    /// theme before resolving its last frame, without drawing either theme in the wrong window.
    func setSpaceTheme(_ palette: SpacePalette, redraw: Bool = true) {
        vibrantDark = palette.vibrant && palette.isDark
        vibrantLight = palette.vibrant && !palette.isDark
        solidBackdrop = palette.solid
        solidLightMaterial = palette.lightMaterial
        solidDarkGradient = palette.dockedDarkGradient
        glass = palette.glass
        solidOneColour = palette.dockedOneColour
        macOSDark = palette.macOSDark
        spaceWindowBackground = palette.vibrant ? nil : NSColor(palette.gradientColors.first ?? .gray)
        if redraw {
            refreshLift()
        }
    }

    /// Core Animation's gaussian blur (the filter NSVisualEffectView uses), built
    /// through its private class; nil when the runtime does not provide it.
    static func makeBackdropBlur(radius: Double) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel), let filter = cls.perform(sel, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return nil }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        return filter
    }

    /// The hudWindow material's capture, as AppKit builds it (probe dump, 5 Nov 2026): an eighth-scale
    /// capture under SDR normalize, a 30 pt blur and saturate 1.6. Cra's own full-scale 40 pt blur was
    /// blurrier and greyer than Arc's over a colourful backdrop, and 64 times the pixels for the window
    /// server to rebuild whenever the capture comes back (the dropout out of Stage Manager, GitHub #156).
    /// Over the plain white and black backdrops the dim and lift were fitted on, it draws the same.
    static let backdropScale = 0.125
    static func makeBackdropFilters() -> [NSObject] {
        guard let blur = makeBackdropBlur(radius: 30) else { return [] }
        let tint = makeTintFilters()
        return tint.count == 2 ? [tint[0], blur, tint[1]] : [blur]
    }

    /// The blurred capture of what is behind the window, as the sidebar's backdrop draws it; nil without
    /// CABackdropLayer or CAFilter (or with CRA_FLAGS asking for the material). The now-playing cards under the
    /// translucent sidebar make their own (NowPlayingFillView).
    static func makeBehindWindowCapture() -> CALayer? {
        guard FeatureFlags.current.backdrop == .layer,
              let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              case let filters = makeBackdropFilters(), !filters.isEmpty else { return nil }
        let b = cls.init()
        b.filters = filters
        b.setValue(backdropScale, forKey: "scale")
        b.setValue(true, forKey: "windowServerAware")
        b.setValue("NSCGSWindowBehindWindowCaptureBackdropGroup", forKey: "groupName")
        // While the window server rebuilds the capture (activation, a Space switch) the
        // layer showed the stale, unblurred backdrop: the window behind, sharp (GitHub
        // #83). NSVisualEffectView's own layer allows a substitute colour for that time.
        if b.responds(to: NSSelectorFromString("setAllowsSubstituteColor:")) { b.setValue(true, forKey: "allowsSubstituteColor") }
        return b
    }

    /// The desktop's tint (CAChameleonLayer) with the material's colour filters, the full-screen sidebar's backdrop
    /// and the glass now-playing card's there (NowPlayingFillView); nil without the class.
    static func makeDesktopTint() -> CALayer? {
        guard let tintClass = NSClassFromString("CAChameleonLayer") as? CALayer.Type else { return nil }
        let t = tintClass.init()
        t.filters = makeTintFilters()
        return t
    }

    /// The hudWindow material's filters on its desktop tint: SDR normalize, saturate 1.6.
    static func makeTintFilters() -> [NSObject] {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return [] }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel) else { return [] }
        let make = { (type: String) in cls.perform(sel, with: type)?.takeUnretainedValue() as? NSObject }
        guard let normalize = make("sdrNormalize"), let saturate = make("colorSaturate") else { return [] }
        saturate.setValue(1.6, forKey: "inputAmount")
        return [normalize, saturate]
    }

    /// Which blur path this run takes, once: scenarios run both (CRA_FLAGS) and the
    /// log says which one a crash or a stall happened on.
    private static var loggedBackdropPath = false
    private static func logBackdropPath(layer: Bool) {
        guard !loggedBackdropPath else { return }
        loggedBackdropPath = true
        let why = FeatureFlags.current.backdrop == .material ? "CRA_FLAGS" : "no CABackdropLayer or CAFilter"
        CraLog.note("sidebar backdrop: " + (layer ? "layer" : "material (\(why))"))
    }

    private func resolvedBackdrop(for palette: SpacePalette? = nil) -> SidebarBackdrop {
        let t = CraTuning.shared
        let light = palette?.lightMaterial ?? solidLightMaterial
        if palette?.glass ?? glass {
            // An inactive window goes flat under the glass too (#2132).
            return SidebarGlass.backdrop(dark: !light, active: windowActive || t.forceActiveBlur, fullscreen: windowFullscreen,
                                         reduceTransparency: reduceTransparency, tintAvailable: desktopTintLayer != nil)
        }
        let darkImport = palette.map { $0.vibrant && $0.isDark && !$0.solid } ?? (vibrantDark && !solidBackdrop)
        if darkImport {
            // Match the measured dark underWindowBackground response (41–83 over black–white)
            // with its 15% white lift. Share the capture with other translucent Spaces.
            let active = windowActive || t.forceActiveBlur
            if !active { return .init(source: .none, dim: 1, liftTop: 0.936, liftBottom: 0.936) }
            if reduceTransparency { return .init(source: .none, dim: 1, liftTop: 0.337, liftBottom: 0.337) }
            let source: SidebarBackdrop.Source = windowFullscreen && desktopTintLayer != nil ? .desktopTint : .blur
            return .init(source: source, dim: 0.804, liftTop: 0.287, liftBottom: 0.287)
        }
        return SidebarBackdrop.resolve(
            solid: palette?.solid ?? solidBackdrop, active: windowActive, fullscreen: windowFullscreen,
            reduceTransparency: reduceTransparency, tintAvailable: desktopTintLayer != nil,
            vibrant: .init(dim: t.blurDim, liftTop: t.liftActive, liftBottom: t.liftActiveBottom,
                           dimInactive: t.blurDimInactive, liftInactive: t.liftInactive),
            lightMaterial: light, darkGradient: palette?.dockedDarkGradient ?? solidDarkGradient,
            oneColour: palette?.dockedOneColour ?? solidOneColour, macOSDark: palette?.macOSDark ?? macOSDark)
    }

    private var swipedBackdrop: SidebarBackdrop?
    private var backdropSettle: DispatchWorkItem?
    private var spaceWindowBackground: NSColor?
    private static let backdropSettleKey = "spaceBackdropSettle"

    var debugMaterialSettle: String? {
        guard let spring = dimLayer.animation(forKey: Self.backdropSettleKey) as? CASpringAnimation,
              let from = spring.fromValue as? NSNumber, let to = spring.toValue as? NSNumber else { return nil }
        return String(format: "%.3f to %.3f", from.doubleValue, to.doubleValue)
    }

    /// The window is opaque where nothing behind it shows through (WindowOpacity), so macOS stops compositing what's
    /// behind it. Runs once the backdrop is drawn: an inactive or Reduce transparency window draws a flat fill, and a
    /// full-screen one has nothing behind it.
    private func refreshSpaceWindowBackground() {
        let swiping = swipedBackdrop != nil
        let opaque = WindowOpacity.opaque(backdrop: drawnBackdrop, swiping: swiping,
                                          hasSolidBackground: spaceWindowBackground != nil, fullScreen: windowFullscreen)
        // The flat fill is the black dim under the lift, so without a theme colour the window is backed in black.
        let color = swiping ? nil : spaceWindowBackground ?? (opaque ? .black : nil)
        if window?.isOpaque != opaque {
            window?.isOpaque = opaque
            onOpacityChange?()
        }
        if window?.backgroundColor != (color ?? .clear) { window?.backgroundColor = color ?? .clear }
    }
    /// The window's shadow follows its opacity (WindowShadow).
    var onOpacityChange: (() -> Void)?

    private func spaceBackdrop(for palette: SpacePalette) -> SidebarBackdrop? {
        guard palette.solid || palette.vibrant else { return nil }
        return resolvedBackdrop(for: palette)
    }

    func followSpaceBackdrop(from: SpacePalette, to: SpacePalette, progress: Double, settling: Bool, velocity: Double) {
        let previous = swipedBackdrop
        let dim = dimLayer.opacity
        let lift = liftLayer.colors as? [CGColor]
        backdropSettle?.cancel()
        backdropSettle = nil
        swipedBackdrop = nil
        guard backdropLayer != nil else { return }
        // On lift, the focus already points at the winning Space, but the store's window
        // refresh is queued. Retiring the swipe layer with the old theme here briefly made
        // an opaque window (and dropped the capture) even when landing on a material Space.
        let handingOff = progress == 0 && settling && previous != nil
        if handingOff { setSpaceTheme(from, redraw: false) }
        let start = spaceBackdrop(for: from), end = spaceBackdrop(for: to)
        if progress != 0, let a = start ?? end, let b = end ?? start, a.source == b.source {
            // An opaque gradient hides the material entirely. Keep the translucent Space's
            // material below the two gradients so it is uncovered at the pace of the swipe.
            if a != b || start == nil || end == nil {
                func mix(_ start: Double, _ end: Double) -> Double { start + (end - start) * progress }
                swipedBackdrop = progress == 1 ? b : .init(source: a.source, dim: mix(a.dim, b.dim),
                                        liftTop: mix(a.liftTop, b.liftTop), liftBottom: mix(a.liftBottom, b.liftBottom))
            }
        }
        if progress == 0, settling, let previous, !from.vibrant {
            swipedBackdrop = previous
            let spring = spaceBackdropSpring(velocity: velocity)
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.backdropSettle = nil
                self.swipedBackdrop = nil
                self.refreshLift()
            }
            backdropSettle = work
            DispatchQueue.main.asyncAfter(deadline: .now() + spring.settlingDuration, execute: work)
        }
        if handingOff || previous?.source != swipedBackdrop?.source {
            refreshLift()
        }
        guard let backdrop = swipedBackdrop ?? (previous == nil ? nil : start) else { return }
        dimLayer.removeAnimation(forKey: Self.backdropSettleKey)
        liftLayer.removeAnimation(forKey: Self.backdropSettleKey)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawBackdropShade(backdrop)
        if settling, let lift {
            func animate(_ layer: CALayer, key: String, from: Any, to: Any) {
                let spring = spaceBackdropSpring(velocity: velocity)
                spring.keyPath = key
                spring.fromValue = from
                spring.toValue = to
                layer.add(spring, forKey: Self.backdropSettleKey)
            }
            // At the detent the shade may already be the destination's. Replacing it with
            // an identical animation still hands the live material to the render server.
            if dim != dimLayer.opacity { animate(dimLayer, key: "opacity", from: dim, to: dimLayer.opacity) }
            if let target = liftLayer.colors as? [CGColor], lift != target {
                animate(liftLayer, key: "colors", from: lift, to: target)
            }
        }
        CATransaction.commit()
    }

    /// The cached swipe shade was resolved against the previous window and accessibility state.
    private func invalidateSpaceBackdrop() {
        backdropSettle?.cancel()
        backdropSettle = nil
        swipedBackdrop = nil
        dimLayer.removeAnimation(forKey: Self.backdropSettleKey)
        liftLayer.removeAnimation(forKey: Self.backdropSettleKey)
        refreshLift()
    }

    private func spaceBackdropSpring(velocity: Double) -> CASpringAnimation {
        let spring = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
        spring.initialVelocity = velocity
        spring.duration = spring.settlingDuration
        return spring
    }

    private func drawBackdropShade(_ backdrop: SidebarBackdrop) {
        drawnBackdrop = backdrop
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.opacity = Float(backdrop.dim)
        liftLayer.colors = [NSColor(white: 1, alpha: backdrop.liftTop).cgColor,
                            NSColor(white: 1, alpha: backdrop.liftBottom).cgColor]
        CATransaction.commit()
    }

    func refreshLift() {
        let t = CraTuning.shared
        let lift = vibrantDark ? (windowActive ? 0.15 : 0.93) : (windowActive ? t.liftActive : t.liftInactive)
        vibrancyLift.layer?.backgroundColor = NSColor(white: 1, alpha: lift).cgColor
        if usesBackdropLayer || swipedBackdrop != nil {
            vibrancy.isHidden = true
            vibrancyLift.isHidden = true
            backdropHost.isHidden = false
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let backdrop = swipedBackdrop ?? resolvedBackdrop()
            drawBackdropShade(backdrop)
            // The desktop tint stays in the tree, as in AppKit's material: at 0.05 windowed, active or not,
            // and in place of the blur in full screen. Only Reduce transparency takes it out. Inserted
            // fresh, it drew nothing until the window server had resolved it (GitHub #156). It sits under
            // the capture and the fill, so at 0.05 it doesn't change the calibrated colours.
            if let tint = desktopTintLayer {
                if reduceTransparency { tint.removeFromSuperlayer() } else if tint.superlayer == nil { backdropHost.layer?.insertSublayer(tint, at: 0) }
                tint.opacity = backdrop.source == .desktopTint ? 1 : 0.05
            }
            // A capture added back on activation draws the substitute colour until it is live, where
            // one kept under the fill showed the window behind sharp for a frame (GitHub #132).
            if let b = backdropLayer, (backdrop.source == .blur) != (b.superlayer != nil) {
                if backdrop.source == .blur { backdropHost.layer?.insertSublayer(b, at: desktopTintLayer?.superlayer == nil ? 0 : 1) } else { b.removeFromSuperlayer() }
            }
            CATransaction.commit()
            let state = (glass ? "glass, " : "") + backdrop.logLine(active: windowActive, reduceTransparency: reduceTransparency)
            if state != loggedBackdrop {
                loggedBackdrop = state
                CraLog.note("sidebar backdrop: " + state)
            }
        } else {
            drawnBackdrop = nil
            backdropHost.isHidden = true
            vibrancyLift.isHidden = false
            vibrancy.isHidden = !(vibrantLight || vibrantDark)
        }
        refreshSpaceWindowBackground()
        vibrancy.material = vibrantDark ? .underWindowBackground : t.material
        vibrancy.state = (t.forceActiveBlur || windowActive) ? .active : .inactive
        vibrancy.appearance = NSAppearance(named: t.darkBlur ? .darkAqua : .aqua)
    }
    var statusVisible = false
    /// The link preview shows the whole address: its strip runs the page's width (StatusBubbleStrip, `expanded`).
    var statusExpanded = false
    /// The pane whose page has the link under the pointer: the link preview sits over it, not over the focused one (#1771).
    var statusPaneID: UUID?
    var findVisible = false
    private var trackingArea: NSTrackingArea?

    init(frame: NSRect, background: NSView, sidebar: NSView, toolbar: NSView, status: NSView, find: NSView) {
        backgroundHost = background
        sidebarHost = sidebar
        statusHost = status
        findHost = find
        overlayParent = contentContainer
        super.init(frame: frame)
        wantsLayer = true

        vibrancy.blendingMode = .behindWindow
        vibrancy.material = .underWindowBackground
        vibrancy.state = .active
        vibrancy.isHidden = true
        addSubview(vibrancy)
        if #available(macOS 27.0, *) {
            let probe = WindowCornerProbe()
            probe.onChange = { [weak self] in self?.needsLayout = true; self?.onWindowCornersChange?() }
            addSubview(probe, positioned: .below, relativeTo: nil)
            cornerProbe = probe
        }
        addSubview(activeAppearance)
        backdropHost.wantsLayer = true
        // A CABackdropLayer only blurs what is behind the window through Core
        // Animation's own filters (private CAFilter "gaussianBlur"); a CIFilter in
        // `filters` is ignored for the backdrop capture, which left the sidebar fully
        // see-through (25 Oct 2026). Without the filter class we keep the NSVisualEffectView path.
        // The window server only keeps a behind-window capture live for a layer that is
        // window-server aware in AppKit's capture group (NSVisualEffectView's own settings);
        // without them the blur showed only while the window was redrawing (GitHub #37).
        if let b = ShellView.makeBehindWindowCapture() {
            // The captures sit in a container, which comes and goes as the capture did: one capture over the whole
            // window, or one per strip the page cards leave uncovered (#1402).
            let host = CALayer()
            host.addSublayer(b)
            captures = [b]
            backdropHost.layer?.addSublayer(host)
            backdropLayer = host
            // AppKit's tint carries the material's colour filters, not the blur (hudWindow). Bare,
            // it skipped the SDR normalize and the saturate: the fullscreen sidebar came out greyer
            // than Arc's, and dark on the display in GitHub #132.
            desktopTintLayer = ShellView.makeDesktopTint()
        }
        dimLayer.backgroundColor = NSColor.black.cgColor
        backdropHost.layer?.addSublayer(dimLayer)
        liftLayer.startPoint = CGPoint(x: 0.5, y: 1)
        liftLayer.endPoint = CGPoint(x: 0.5, y: 0)
        backdropHost.layer?.addSublayer(liftLayer)
        backdropHost.isHidden = true
        addSubview(backdropHost)
        Self.logBackdropPath(layer: backdropLayer != nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(accessibilityDisplayOptionsChanged), name: ReduceTransparency.changed, object: nil)
        vibrancyLift.wantsLayer = true
        vibrancyLift.layer?.backgroundColor = NSColor(white: 1, alpha: 0.15).cgColor
        vibrancyLift.isHidden = true
        addSubview(vibrancyLift)
        addSubview(backgroundHost)
        contentContainer.wantsLayer = true
        contentContainer.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(contentContainer)
        addSubview(loadingIndicator)
        parkingView.isHidden = true
        parkingView.autoresizesSubviews = false
        contentContainer.addSubview(parkingView)
        devToolsHost.wantsLayer = true
        devToolsHost.layer?.backgroundColor = NSColor.white.cgColor
        devToolsHost.isHidden = true
        devToolsDivider.wantsLayer = true
        devToolsDivider.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.12).cgColor
        devToolsDivider.isHidden = true
        devToolsHandle.isHidden = true
        devToolsHandle.onDrag = { [weak self] dx in
            guard let self else { return }
            self.devToolsWidth = min(max(320, self.devToolsWidth - dx), self.contentContainer.bounds.width * 0.7)
            self.layoutSubtreeIfNeeded()
        }
        sidePanel.isHidden = true
        sidePanelHandle.isHidden = true
        contentContainer.addSubview(sidePanel)
        contentContainer.addSubview(sidePanelHandle)
        for h in [statusHost, findHost] as [NSView] {
            h.isHidden = true
            contentContainer.addSubview(h)
        }
        // Start with the no-tab card so the toolbar exists from the first frame.
        let card = PaneCardView(tabID: ShellView.noTabID, toolbar: toolbar)
        card.hasPage = false
        contentContainer.addSubview(card, positioned: .below, relativeTo: sidePanel)
        paneCards = [card]
        paneIDs = []
        sidebarHost.wantsLayer = true
        sidebarHost.layer?.cornerCurve = .continuous
        addSubview(sidebarHost)
        addSubview(resizeHandle)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func accessibilityDisplayOptionsChanged() {
        let reduce = ReduceTransparency.shared.isOn
        guard reduce != reduceTransparency else { return }
        reduceTransparency = reduce
        invalidateSpaceBackdrop()
    }

    override var isFlipped: Bool { false }

    // MARK: Panes

    var focusedCard: PaneCardView? {
        if let id = focusedPaneID, let c = paneCards.first(where: { $0.tabID == id }) { return c }
        return paneCards.first
    }
    func card(for id: UUID) -> PaneCardView? { paneCards.first { $0.tabID == id } }
    /// The focused pane's page area; the parking view when there is none.
    var webContainer: NSView { (hasTab ? focusedCard?.webArea : nil) ?? parkingView }

    /// Show these panes (tab ids in pane order). Empty = the no-tab state.
    /// Adding or removing panes animates like Arc (collapsed ↔ expanded).
    func setPanes(_ ids: [UUID], factors: [UUID: CGFloat], orientation: SplitOrientation, grid: SplitGridFactors? = nil,
                  stacks: SplitStacks? = nil, focused: UUID?, empty: Set<UUID>, animated: Bool, moving: Bool = false) {
        let placesBefore = moving ? dropBaseFrames : [:]
        let shownIDs = ids.isEmpty ? [ShellView.noTabID] : ids
        let previous = paneCards.map(\.tabID)
        let structural = previous != shownIDs || orientation != splitOrientation
        if stacks != splitStacks { splitStacks = stacks; needsLayout = true }
        paneIDs = ids
        paneFactors = factors
        gridFactors = grid ?? SplitGridFactors()
        splitOrientation = orientation
        focusedPaneID = focused ?? ids.first
        emptyPaneIDs = empty
        hasTab = !ids.isEmpty
        // A click into another pane changes only the focus; the ring moves in the same pass.
        defer { updateFocusRings() }

        guard structural else {
            for c in paneCards { c.hasPage = c.tabID != ShellView.noTabID && !empty.contains(c.tabID) }
            // A dragged pane's preview may change only the stacks. A slide on its way there already goes on.
            if moving, slidesPanes, placesBefore != dropBaseFrames { return startPaneSlide(from: cardFrames) }
            needsLayout = true
            return
        }

        // One pane before and after, a plain tab switch: the card follows the tab.
        if paneCards.count == 1, shownIDs.count == 1, let card = paneCards.first,
           (card.tabID == ShellView.noTabID) == (shownIDs[0] == ShellView.noTabID) {
            let id = shownIDs[0]
            card.retarget(to: id)
            card.reader = readers[id]
            card.pageColor = pageColors[id]
            card.toolbarColor = toolbarColors[id]
            card.hasPage = id != ShellView.noTabID && !empty.contains(id)
            needsLayout = true
            return
        }

        // Where the panes are on screen, halfway through a slide too.
        let oldFrames = cardFrames
        let rearranged = SplitPaneSlide.applies(from: previous, to: shownIDs) || (moving && previous == shownIDs)
        if !rearranged { finishPaneSlide() }
        var cards: [PaneCardView] = []
        for id in shownIDs {
            if let existing = paneCards.first(where: { $0.tabID == id }) {
                cards.append(existing)
            } else {
                let card = PaneCardView(tabID: id, toolbar: makeToolbar?(id == ShellView.noTabID ? nil : id) ?? NSView())
                card.isDark = isDarkTheme
                card.ground = cardGround
                card.incognito = isIncognito
                card.pageColor = pageColors[id]
                card.toolbarColor = toolbarColors[id]
                card.reader = readers[id]
                card.showToolbar = barsShown(panes: shownIDs.count, fullscreen: contentFullscreen)
                card.onToolbarHeightChange = { [weak self] in self?.needsLayout = true }
                card.onBackdropCoverChange = { [weak self] in self?.refreshBackdropCutout() }
                contentContainer.addSubview(card, positioned: .below, relativeTo: sidePanel)
                cards.append(card)
            }
        }
        let removed = paneCards.filter { c in !shownIDs.contains(c.tabID) }
        paneCards = cards
        for c in paneCards {
            c.hasPage = c.tabID != ShellView.noTabID && !empty.contains(c.tabID)
        }
        while handles.count < max(0, paneCards.count - 1) {
            let h = SplitDraggerHandleView(frame: .zero)
            h.darkSpace = isDarkTheme
            let index = handles.count
            h.onDragBegan = { [weak self] in self?.beginPaneDrag(index) }
            h.onDrag = { [weak self] d in self?.dragPane(index, delta: d) }
            h.onDragEnded = { [weak self] in self?.endPaneDrag() }
            h.onDoubleClick = { [weak self] in self?.resetPaneWidths() }
            contentContainer.addSubview(h, positioned: .below, relativeTo: sidePanel)
            handles.append(h)
        }
        while handles.count > max(0, paneCards.count - 1) { handles.removeLast().removeFromSuperview() }

        // The same panes in other places slide there. A page in a window of its own can't ride in its card.
        if rearranged, animated, slidesPanes { return startPaneSlide(from: oldFrames) }
        if rearranged { finishPaneSlide() }

        let target = paneLayout(in: contentContainer.bounds)
        // Observed on Arc 1.170 (per-window frames at 27 fps): a new pane
        // appears fully laid out within one frame; only the command bar fades in.
        guard animated, SplitPaneLayout.Constants.transitionDuration > 0, !oldFrames.isEmpty, window != nil else {
            for c in removed { c.removeFromSuperview() }
            needsLayout = true
            layoutSubtreeIfNeeded()
            return
        }

        // New panes grow from a collapsed sliver at their slot; closing panes shrink to one.
        let horizontal = orientation == .horizontal
        for c in paneCards where oldFrames[c.tabID] == nil {
            guard let f = target.frames[c.tabID] else { continue }
            c.frame = horizontal ? NSRect(x: f.minX, y: f.minY, width: 0, height: f.height) : NSRect(x: f.minX, y: f.maxY, width: f.width, height: 0)
            c.alphaValue = 0
            let th = barInset(c, panes: shownIDs.count, fullscreen: contentFullscreen)
            let hh = c.headerBannerHeight(forCardSize: f.size, topBarInset: th)
            c.frozenWebBounds = NSRect(x: 0, y: 0, width: f.width, height: max(0, f.height - th - hh - c.bottomBarHeight))
            c.layoutSubtreeIfNeeded()
        }
        for c in paneCards where oldFrames[c.tabID] != nil {
            guard let f = target.frames[c.tabID] else { continue }
            let th = barInset(c, panes: shownIDs.count, fullscreen: contentFullscreen)
            let hh = c.headerBannerHeight(forCardSize: f.size, topBarInset: th)
            c.frozenWebBounds = NSRect(x: 0, y: 0, width: f.width, height: max(0, f.height - th - hh - c.bottomBarHeight))
        }
        animatingPanes = true
        let webTargets = paneWebFrames(target)
        onAnimatePaneFrames?(webTargets, SplitPaneLayout.Constants.transitionDuration, SplitPaneLayout.Constants.transitionTiming)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = SplitPaneLayout.Constants.transitionDuration
            ctx.timingFunction = SplitPaneLayout.Constants.transitionTiming
            ctx.allowsImplicitAnimation = true
            for c in paneCards {
                if let f = target.frames[c.tabID] { c.animator().frame = f }
                c.animator().alphaValue = 1
            }
            for c in removed {
                let f = c.frame
                c.animator().frame = horizontal ? NSRect(x: f.minX, y: f.minY, width: 0, height: f.height) : NSRect(x: f.minX, y: f.maxY, width: f.width, height: 0)
                c.animator().alphaValue = 0
            }
            for (i, h) in handles.enumerated() where i < target.gaps.count {
                h.orientation = target.dividers[i].axis
                h.animator().frame = target.gaps[i]
            }
        } completionHandler: { [weak self] in
            guard let self else { return }
            for c in removed { c.removeFromSuperview() }
            self.animatingPanes = false
            for c in self.paneCards { c.frozenWebBounds = nil }
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
        }
    }

    // MARK: Rearranging

    /// The panes sliding to their new places (CraCore SplitPaneSlide). `layoutContentChildren` puts each card where the
    /// slide has it: real frames every display frame, as the sidebar's slide does, so a pane's bar, ring and shadow keep
    /// its size as two panes of different sizes trade places.
    private var paneSlide: SplitPaneSlide?
    private var paneSlideLink: CADisplayLink?
    /// For `cra://debug?paneDrag`: slides begun, those begun while another still ran, and the most steps one drew with
    /// its panes between places.
    private(set) var paneSlideReadout = (slides: 0, cut: 0, steps: 0)
    private var paneSlideSteps = 0
    var panesSliding: Bool { paneSlide != nil }
    private var slidesPanes: Bool { window != nil && EmbeddedPages.isEnabled && !contentFullscreen && !ReduceMotion.isOn }
    private var cardFrames: [UUID: NSRect] { Dictionary(uniqueKeysWithValues: paneCards.map { ($0.tabID, $0.frame) }) }

    /// The pane a drag has lifted out by its bar (PaneMoveDrag): its place shows empty, as the room a dragged tab opens
    /// does. Its card stays where it is laid out, clear: it holds the page, and the bar the drag's events go to.
    private(set) var liftedPaneID: UUID?

    func liftPane(_ id: UUID?) {
        guard id != liftedPaneID else { return }
        let landed = liftedPaneID.flatMap(card(for:))
        liftedPaneID = id
        if let id, let card = card(for: id) {
            dropRegion.isDark = isDarkTheme
            dropRegion.label = nil
            if dropRegion.superview !== contentContainer { contentContainer.addSubview(dropRegion, positioned: .below, relativeTo: sidePanel) }
            dropRegion.alphaValue = 1
            card.alphaValue = 0
        }
        if let landed {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = ReduceMotion.isOn ? 0 : 0.12
                // As an NSView: PaneCardView's own `alphaValue` is called directly, and the animator is not a card.
                (landed as NSView).animator().alphaValue = 1
            } completionHandler: { [weak self] in
                guard let self else { return }
                if self.liftedPaneID == nil, self.dropPreview == nil { self.dropRegion.removeFromSuperview() }
                self.refreshBackdropCutout()
            }
        }
        orderSlidingPanes()
        needsLayout = true
        refreshBackdropCutout()
    }

    /// The focused pane passes over the others as they slide, but a lifted one's empty place lies under them. The others
    /// go down rather than it up, so what lies over the panes (the find bar, the side panel) stays over it.
    private func orderSlidingPanes() {
        let level = { (id: UUID) -> CGFloat in id == self.liftedPaneID ? -2 : id == self.focusedPaneID ? 0 : -1 }
        for c in paneCards { c.layer?.zPosition = paneSlide == nil && liftedPaneID == nil ? 0 : level(c.tabID) }
        dropRegion.layer?.zPosition = liftedPaneID == nil ? 0 : -2
    }

    private func startPaneSlide(from frames: [UUID: NSRect]) {
        let slide = SplitPaneSlide(from: frames, started: CACurrentMediaTime())
        if paneSlide != nil { paneSlideReadout.cut += 1 }
        paneSlide = slide
        paneSlideReadout.slides += 1
        paneSlideSteps = 0
        orderSlidingPanes()
        onAnimatePaneFrames?(paneWebFrames(paneLayout(in: contentContainer.bounds)), slide.duration, SplitPaneLayout.Constants.dropSlotTiming)
        layoutContentChildren()
        refreshBackdropCutout()
        if paneSlideLink == nil {
            let link = displayLink(target: self, selector: #selector(stepPaneSlide))
            link.add(to: .main, forMode: .common)
            paneSlideLink = link
        }
        // A display link stops when the window leaves the screen; the slide still ends.
        let number = paneSlideReadout.slides
        DispatchQueue.main.asyncAfter(deadline: .now() + slide.duration + 0.25) { [weak self] in
            if self?.paneSlideReadout.slides == number { self?.finishPaneSlide() }
        }
    }

    @objc private func stepPaneSlide(_ link: CADisplayLink) {
        guard paneSlide?.advance(toFrame: link.targetTimestamp, interval: link.duration) == true else { return finishPaneSlide() }
        paneSlideSteps += 1
        paneSlideReadout.steps = max(paneSlideReadout.steps, paneSlideSteps)
        layoutContentChildren()
    }

    /// Puts the panes in their places at once, and the pages with them. Nothing to do when none slide.
    private func finishPaneSlide() {
        paneSlideLink?.invalidate()
        paneSlideLink = nil
        guard paneSlide != nil else { return }
        paneSlide = nil
        for c in paneCards {
            c.frozenWebBounds = nil
            c.needsLayout = true
        }
        orderSlidingPanes()
        needsLayout = true
        layoutSubtreeIfNeeded()
        refreshBackdropCutout()
        // A card that slid under a resting pointer, or out from under it, gets no mouseEntered or mouseExited (#1546).
        PointerHover.sweep(window: window)
    }

    /// Where `card` is on its way to `target`, its page at the size it ends up with.
    private func slideFrame(_ card: PaneCardView, to target: NSRect) -> NSRect {
        guard let slide = paneSlide else { return target }
        let now = slide.frame(of: card.tabID, to: target)
        let bar = barInset(card, panes: paneCards.count, fullscreen: contentFullscreen)
        let around = bar + card.headerBannerHeight(forCardSize: target.size, topBarInset: bar) + card.bottomBarHeight
        let page = SplitPaneSlide.pageBounds(final: CGSize(width: target.width, height: max(0, target.height - around)),
                                             areaHeight: max(0, now.height - around))
        if card.frozenWebBounds != page {
            card.frozenWebBounds = page
            card.needsLayout = true
        }
        return now
    }

    /// The tabs calls share (TabSharing): their cards are ringed in yellow.
    var sharedTabIDs: Set<UUID> = [] { didSet { if sharedTabIDs != oldValue { updateFocusRings() } } }

    /// Arc rings the focused pane while the window shows several; one pane fills the window
    /// unmarked, unless a call shares it (TabSharing.paneRing). A page in full screen has no card around it.
    private func updateFocusRings() {
        let ringID = dropReplaceID ?? focusedPaneID
        for c in paneCards {
            let ring: NSColor? = switch TabSharing.paneRing(panes: paneCards.count, focused: c.tabID == ringID,
                                                            shared: sharedTabIDs.contains(c.tabID), fullscreen: contentFullscreen) {
            case .none: nil
            case .focus: focusRingColor
            case .shared: .systemYellow
            }
            if c.focusRing != ring { c.focusRing = ring }
            c.focusGlow = SplitPaneLook.glow(panes: paneCards.count, focused: c.tabID == ringID, fullscreen: contentFullscreen,
                                             darkSpace: glowSpaceDark)
        }
    }

    /// The side panel's width in `bounds` (the content area), 0 when none shows: none open, a
    /// page in full screen, or no room beside the page.
    private func sidePanelShownWidth(in bounds: NSRect) -> CGFloat {
        let gap = Double(splitGap)
        let pages = sidePanelPageMinimum
        guard sidePanelWidth > 0, hasTab, !contentFullscreen,
              ExtensionSidePanelWidth.fits(container: Double(bounds.width), gap: gap, pages: pages) else { return 0 }
        return CGFloat(ExtensionSidePanelWidth.clamp(Double(sidePanelWidth), container: Double(bounds.width), gap: gap, pages: pages)).rounded()
    }

    /// What the panes need beside the side panel: each split pane keeps its minimum.
    var sidePanelPageMinimum: Double {
        // A grid needs room for its columns side by side.
        let grid = showsGrid ? SplitGridLayout.size(panes: paneCards.count, orientation: splitOrientation).columns
            : shownStackLines.map { lines in splitOrientation == .horizontal ? lines.count : lines.map(\.count).max() ?? 1 }
        return ExtensionSidePanelWidth.pageMinimum(panes: grid ?? paneCards.count, paneMinimum: Double(SplitPaneLayout.Constants.minimumPaneLength),
                                                   gap: Double(splitGap), sideBySide: grid != nil || splitOrientation == .horizontal)
    }

    /// The panes' share of `bounds`: all of it, less the side panel and its gap on the right, as wide as a split's: it
    /// follows Settings ▸ Design ▸ Pages ▸ Page edges too (#2275).
    private func paneArea(in bounds: NSRect) -> NSRect {
        let w = sidePanelShownWidth(in: bounds)
        guard w > 0 else { return bounds }
        return NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width - w - splitGap, height: bounds.height)
    }

    private func paneLayout(in bounds: NSRect) -> SplitPaneLayout.Result {
        paneLayout(in: bounds, preview: dropPreview)
    }

    private func paneLayout(in bounds: NSRect, preview: SplitDropProposal.Target?) -> SplitPaneLayout.Result {
        let ids = paneCards.map(\.tabID)
        var panes = ids.map { SplitPaneLayout.Pane(id: $0, factor: paneFactors[$0] ?? (1 / CGFloat(max(1, ids.count)))) }
        var orientation = splitOrientation
        let size = paneArea(in: bounds).size
        // Stacks, or a drop that stacks a page with a pane: lines of stacked panes.
        var stacks = showsStacks ? splitStacks?.pruned(to: ids) : nil
        switch preview {
        case .stack(let s)? where ids.indices.contains(s.index):
            let base = stacks ?? SplitStacks.lines(of: ids, widthFactors: paneFactors.mapValues(Double.init))
            stacks = base.stacking(Self.dropRegionID, with: ids[s.index], after: s.after)
        case .insert(let i)? where stacks != nil:
            stacks = stacks?.insertingLine(Self.dropRegionID, at: stacks?.line(startingAt: i.index) ?? 0)
        default: break
        }
        if let stacks, stacks.isStacked {
            var layout = SplitStackLayout(ids: stacks.order, stacks: stacks, orientation: orientation, containerSize: size)
            layout.gap = splitGap
            layout.backingScaleFactor = window?.backingScaleFactor ?? 2
            layout.fullscreenPane = contentFullscreen ? contentFullscreenTabID : nil
            return layout.compute()
        }
        if let preview = preview?.insert {
            panes = SplitDropProposal.panes(panes, inserting: Self.dropRegionID, at: preview)
            orientation = preview.orientation
        }
        if SplitGridLayout.applies(panes: panes.count, enabled: splitGrid) {
            return gridLayout(panes.map(\.id), orientation: orientation, size: size, factors: gridFactors).compute()
        }
        var layout = SplitPaneLayout(panes: panes, orientation: orientation, containerSize: size)
        layout.gap = splitGap
        layout.backingScaleFactor = window?.backingScaleFactor ?? 2
        layout.fullscreenPane = contentFullscreen ? contentFullscreenTabID : nil
        return layout.compute()
    }

    private func gridLayout(_ ids: [UUID], orientation: SplitOrientation, size: CGSize, factors: SplitGridFactors) -> SplitGridLayout {
        var layout = SplitGridLayout(ids: ids, orientation: orientation, containerSize: size, factors: factors)
        layout.gap = splitGap
        layout.backingScaleFactor = window?.backingScaleFactor ?? 2
        layout.fullscreenPane = contentFullscreen ? contentFullscreenTabID : nil
        return layout
    }

    /// Each pane's page area in window coordinates, for the given card frames.
    private func paneWebFrames(_ layout: SplitPaneLayout.Result) -> [UUID: NSRect] {
        var out: [UUID: NSRect] = [:]
        for c in paneCards where c.tabID != ShellView.noTabID {
            guard let f = layout.frames[c.tabID] else { continue }
            let th = barInset(c, panes: paneCards.count, fullscreen: contentFullscreen)
            let hh = c.headerBannerHeight(forCardSize: f.size, topBarInset: th)
            let bh = c.bottomBarHeight
            var web = NSRect(x: f.minX, y: f.minY + bh, width: f.width, height: max(0, f.height - th - hh - bh))
            if c.tabID == focusedPaneID, devToolsVisible, !devToolsFrontendDocked, f.width > 640 {
                web.size.width -= min(max(320, devToolsWidth), f.width * 0.7)
            }
            out[c.tabID] = contentContainer.convert(web, to: nil)
        }
        return out
    }

    // MARK: Drop region

    /// Shows the empty pane a dropped tab or link would become (nil takes it away), with the
    /// others making room as in Arc: the same move a pane being added makes.
    /// `cra://debug?dropSlot`: how long the last change of the drop room slid for (0: it jumped), #1828.
    private(set) var lastDropSlotMotion: TimeInterval = 0

    func setDropPreview(_ preview: SplitDropProposal.Target?, animated: Bool = true) {
        let preview = preview?.opensRegion == true ? preview : nil
        guard preview != dropPreview else { return }
        finishPaneSlide()
        let opening = dropPreview == nil
        dropPreview = preview
        if preview != nil, dropRegion.superview !== contentContainer {
            dropRegion.isDark = isDarkTheme
            contentContainer.addSubview(dropRegion, positioned: .below, relativeTo: sidePanel)
        }
        let target = paneLayout(in: contentContainer.bounds)
        if let f = target.frames[Self.dropRegionID], opening {
            // It grows from a sliver at its slot, as a new pane does; a stacked one across the split.
            let along = preview?.insert?.orientation ?? (splitOrientation == .horizontal ? .vertical : .horizontal)
            let horizontal = along != .vertical
            dropRegion.frame = horizontal ? NSRect(x: f.midX, y: f.minY, width: 0, height: f.height)
                                          : NSRect(x: f.minX, y: f.midY, width: f.width, height: 0)
            dropRegion.alphaValue = 0
        }
        let duration = SplitPaneLayout.Constants.dropSlotDuration, timing = SplitPaneLayout.Constants.dropSlotTiming
        guard animated, duration > 0, window != nil else {
            lastDropSlotMotion = 0
            if preview == nil { dropRegion.removeFromSuperview() }
            needsLayout = true
            return
        }
        lastDropSlotMotion = duration
        for c in paneCards {
            guard let f = target.frames[c.tabID] else { continue }
            let th = barInset(c, panes: paneCards.count, fullscreen: contentFullscreen)
            let hh = c.headerBannerHeight(forCardSize: f.size, topBarInset: th)
            c.frozenWebBounds = NSRect(x: 0, y: 0, width: f.width, height: max(0, f.height - th - hh - c.bottomBarHeight))
        }
        animatingPanes = true
        onAnimatePaneFrames?(paneWebFrames(target), duration, timing)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = timing
            ctx.allowsImplicitAnimation = true
            for c in paneCards { if let f = target.frames[c.tabID] { c.animator().frame = f } }
            if let f = target.frames[Self.dropRegionID] {
                dropRegion.animator().frame = f
                dropRegion.animator().alphaValue = 1
            } else {
                dropRegion.animator().alphaValue = 0
            }
        } completionHandler: { [weak self] in
            guard let self else { return }
            if self.dropPreview == nil { self.dropRegion.removeFromSuperview() }
            self.animatingPanes = false
            for c in self.paneCards { c.frozenWebBounds = nil }
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
        }
    }

    private func layoutDropRegion(_ layout: SplitPaneLayout.Result, animated: Bool) {
        guard !animatingPanes, let f = layout.frames[Self.dropRegionID] else { return }
        dropRegion.cornerRadius = paneCornerRadius
        if animated { dropRegion.animator().frame = f } else if dropRegion.frame != f { dropRegion.frame = f }
        dropRegion.alphaValue = 1
    }

    /// The panes' frames in the content area and the drop region's, as laid out now, for
    /// PageSplitDrop: the pane ids in order, without the region.
    var dropLayout: (ids: [UUID], frames: [UUID: CGRect], orientation: SplitOrientation, area: CGRect) {
        (paneCards.map(\.tabID).filter { $0 != ShellView.noTabID }, paneLayout(in: contentContainer.bounds).frames,
         dropPreview?.insert?.orientation ?? splitOrientation, paneArea(in: contentContainer.bounds))
    }

    /// The panes as they are without the drop region (where a drop is decided from).
    var paneMoveArea: CGRect { paneArea(in: contentContainer.bounds) }
    var dropBaseFrames: [UUID: CGRect] { paneLayout(in: contentContainer.bounds, preview: nil).frames }

    /// A drag over the shell itself (the drop region, the gaps, a pane's toolbar) goes where one
    /// over a page goes (PageDropRouter).
    weak var dropTarget: PageDropTarget?

    func registerForSplitDrops() {
        registerForDraggedTypes([.craSidebarItem, .URL, .string])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropTarget?.pageDragUpdated(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropTarget?.pageDragUpdated(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropTarget?.pageDragExited() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropTarget?.pageDragExited() }
        return dropTarget?.pageDragPerform(sender) ?? false
    }

    // MARK: Divider drags

    private var dragStartFactors: [UUID: CGFloat] = [:]
    private var dragStartGrid = SplitGridFactors()
    private var dragStartStacks: SplitStacks?

    private var snapTick = SplitSnapTick(startsSnapped: false)
    /// Snaps the drag gave, for scenarios (`debug?dividerCursor`).
    private(set) var dividerSnapTicks = 0

    private func beginPaneDrag(_ index: Int) {
        finishPaneSlide()
        dragStartFactors = paneFactors
        dragStartGrid = gridFactors
        dragStartStacks = showsStacks ? splitStacks : nil
        for c in paneCards { c.frozenWebBounds = nil }
        // Panes already equal tick only once the drag has left the snap and come back.
        snapTick = SplitSnapTick(startsSnapped: paneDrag(index, delta: 0)?.snapped ?? false)
        onPaneResizeBegan?()
    }

    private func dragPane(_ index: Int, delta: CGFloat) {
        guard let step = paneDrag(index, delta: delta) else { return }
        step.apply()
        layoutContentChildren()
        if snapTick.offer(snapped: step.snapped) {
            dividerSnapTicks += 1
            onDividerSnap?()
        }
    }

    /// What dragging divider `index` by `delta` from where the drag began gives: whether it snaps, and the change.
    private func paneDrag(_ index: Int, delta: CGFloat) -> (snapped: Bool, apply: () -> Void)? {
        let ids = paneCards.map(\.tabID)
        if let start = dragStartStacks {
            var layout = SplitStackLayout(ids: ids, stacks: start, orientation: splitOrientation, containerSize: paneArea(in: contentContainer.bounds).size)
            layout.gap = splitGap
            let dividers = layout.compute().dividers
            guard dividers.indices.contains(index) else { return nil }
            let moved = layout.draggingSnap(dividers[index], by: delta)
            return (moved.snapped, { [weak self] in self?.splitStacks = moved.stacks })
        }
        if showsGrid {
            let area = paneArea(in: contentContainer.bounds).size
            let start = gridLayout(ids, orientation: splitOrientation, size: area, factors: dragStartGrid)
            let dividers = start.compute().dividers
            guard dividers.indices.contains(index) else { return nil }
            let moved = start.draggingSnap(dividers[index], by: delta)
            return (moved.snapped, { [weak self] in self?.gridFactors = moved.factors })
        }
        let panes = ids.map { SplitPaneLayout.Pane(id: $0, factor: dragStartFactors[$0] ?? (1 / CGFloat(max(1, ids.count)))) }
        var layout = SplitPaneLayout(panes: panes, orientation: splitOrientation, containerSize: paneArea(in: contentContainer.bounds).size)
        layout.gap = splitGap
        let moved = layout.dragging(dividerAfter: index, by: delta)
        return (moved.snapped, { [weak self] in self?.paneFactors = moved.factors })
    }

    private func endPaneDrag() {
        if dragStartStacks != nil, let stacks = splitStacks { dragStartStacks = nil; onStacksResizeEnded?(stacks); return }
        if showsGrid { onGridResizeEnded?(gridFactors) } else { onPaneResizeEnded?(paneFactors) }
    }

    private func resetPaneWidths() {
        let n = CGFloat(max(1, paneCards.count))
        let grid = showsGrid, stacked = showsStacks
        if stacked, let s = splitStacks { splitStacks = SplitStackLayout.evened(s) }
        else if grid { gridFactors = SplitGridFactors() } else { for c in paneCards { paneFactors[c.tabID] = 1 / n } }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = SplitPaneLayout.Constants.transitionTiming
            ctx.allowsImplicitAnimation = true
            layoutContentChildren(animated: true)
        }
        if stacked, let s = splitStacks { onStacksResizeEnded?(s) } else if grid { onGridResizeEnded?(nil) } else { onPaneResizeEnded?(paneFactors) }
    }

    // MARK: Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        // activeAlways: the key window is usually a Chromium page window, and the
        // edge hover must still follow the pointer over the shell.
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let p = convert(event.locationInWindow, from: nil)
        guard FloatingSidebarGeometry.mayReveal(sidebarShown: sidebarVisible, pageFullscreen: contentFullscreen) else { return }
        if !floatingSidebar, FloatingSidebarGeometry.shouldReveal(at: p, in: bounds, edgeToEdge: fillsWindow, side: sidebarSide,
                                                                              pageMargin: pageMargin) {
            onEdgeHover?(true)
        } else if floatingSidebar, FloatingSidebarGeometry.shouldHide(at: p, in: bounds, sidebarWidth: sidebarWidth,
                                                                     pressedMouseButtons: NSEvent.pressedMouseButtons, edgeToEdge: fillsWindow,
                                                                     side: sidebarSide, pageMargin: pageMargin) {
            onEdgeHover?(false)
        }
    }

    /// Leaving the shell no longer hides the floating sidebar: the pointer moving onto
    /// the floating panel or a page window counts as an exit here, so the window
    /// controller's pointer monitor decides instead.
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
    }

    /// While the sidebar floats in its own panel (Chrome-style hosting puts page
    /// windows above the shell), the shell leaves `sidebarHost`'s frame alone.
    var sidebarDetached = false

    // MARK: Floating toolbar

    deinit {
        toolbarPoll?.invalidate()
        toolbarMoves.forEach(NSEvent.removeMonitor)
        toolbarActivation.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncFloatingToolbar()
    }

    /// The card whose bar floats, if one does.
    private var floatingCard: PaneCardView? {
        guard toolbarFloats, let card = paneCards.first, card.toolbarIsFloating else { return nil }
        return card
    }

    /// How much of the page's top the floating bar covers: its height while it is out, else nothing.
    /// The find bar's panel hangs under that (`FindBarPlacement`).
    var floatingToolbarCover: CGFloat {
        guard let card = floatingCard, card.toolbarRevealed else { return 0 }
        return card.toolbarHeight
    }

    /// The floating bar came out or went (`animated`: with the slide), so what hangs under it moves.
    var onFloatingToolbarChange: ((_ animated: Bool) -> Void)?

    /// Windows that follow the floating bar instead of hanging from it (the find bar's panel):
    /// the pointer on one keeps the bar, and being under the bar doesn't hold it there.
    var toolbarFollowers: () -> [NSWindow] = { [] }

    private func reveal(_ card: PaneCardView, _ shown: Bool, animated: Bool) {
        guard card.toolbarRevealed != shown else { return }
        card.toolbarQuickSlide = revealToolbarAtOnce
        card.setToolbarRevealed(shown, animated: animated)
        refreshLoadingInk()
        onFloatingToolbarChange?(animated)
    }

    /// After a layout: the card shows what the tracker says, a bar that stopped floating forgets
    /// its state, and the pointer is watched only while a bar floats.
    private func syncFloatingToolbar() {
        if let card = floatingCard {
            reveal(card, toolbarTracker.shown, animated: false)
        } else if toolbarTracker != ToolbarAutoHideTracker() {
            let wasOut = toolbarTracker.shown
            toolbarTracker.reset()
            if wasOut { onFloatingToolbarChange?(false) }
        }
        syncToolbarFocusWatch()
        syncToolbarPolling()
    }

    private func toolbarActivationChanged() {
        // Another app in front: the bar goes with the pointer's attention, as the floating sidebar does.
        if !NSApp.isActive {
            toolbarTracker.reset()
            if let card = floatingCard { reveal(card, false, animated: true) }
        } else {
            // Back in front with a button still focused: the bar comes back out for it.
            toolbarFocusChanged()
        }
        toolbarWindowChanged()
    }

    private func toolbarWindowChanged() {
        // The window can come under a resting pointer, or lose the keys during the strip's wait.
        if NSApp.isActive, !toolbarTracker.shown { sampleToolbarPointer() }
        syncToolbarPolling()
    }

    private func stopToolbarTracking() {
        toolbarFocusWatch = nil
        toolbarFocusWindow = nil
        toolbarActivation.forEach(NotificationCenter.default.removeObserver)
        toolbarActivation.removeAll()
        syncToolbarPolling()
    }

    /// The first responder is watched only while a bar floats, in the window the shell is in.
    private func syncToolbarFocusWatch() {
        if toolbarFocusWatch != nil, window == nil || window !== toolbarFocusWindow || floatingCard == nil {
            stopToolbarTracking()
        }
        guard let window, floatingCard != nil else { return }
        if toolbarFocusWatch == nil {
            toolbarFocusWindow = window
            toolbarActivation = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.toolbarActivationChanged() }
                }
            }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
                         NSWindow.didChangeOcclusionStateNotification] {
                toolbarActivation.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.toolbarWindowChanged() }
                })
            }
            toolbarFocusWatch = window.observe(\.firstResponder) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.toolbarFocusChanged() }
            }
        }
        toolbarFocusChanged()
    }

    /// Whether one of the floating bar's buttons has the keyboard focus (Tab with Full Keyboard Access).
    private var toolbarHasFocus: Bool {
        guard let card = floatingCard, let view = window?.firstResponder as? NSView else { return false }
        return view.isDescendant(of: card.toolbarHost)
    }

    /// The focus came to the floating bar or left it: out at once for a focused button, and the usual
    /// way back once the focus has gone (the pointer samples see to the wait).
    private func toolbarFocusChanged() {
        let inBar = toolbarHasFocus
        guard let card = floatingCard, inBar != toolbarTracker.focused else { return }
        toolbarTracker.focus(inBar, at: toolbarNow())
        reveal(card, toolbarTracker.shown, animated: true)
        syncToolbarPolling()
    }

    private func syncToolbarPolling() {
        let watch = toolbarFocusWatch != nil && floatingCard != nil && NSApp.isActive && window?.occlusionState.contains(.visible) == true
        let receivesPointer = watch && toolbarReceivesPointer
        if !receivesPointer, !toolbarMoves.isEmpty {
            toolbarMoves.forEach(NSEvent.removeMonitor)
            toolbarMoves.removeAll()
        } else if receivesPointer, toolbarMoves.isEmpty {
            // Chromium can cover the shell's tracking area. The strip also reaches 4 pt outside
            // the window, where another app can get the move.
            let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                                .leftMouseUp, .rightMouseUp, .otherMouseUp]
            let localMoves = moves.union([.mouseEntered, .mouseExited])
            if let local = NSEvent.addLocalMonitorForEvents(matching: localMoves, handler: { [weak self] event in
                MainActor.assumeIsolated { self?.toolbarPointerMoved() }
                return event
            }) { toolbarMoves.append(local) }
            if let global = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.toolbarPointerMoved() }
            }) { toolbarMoves.append(global) }
        }
        let interval = watch ? toolbarTracker.pollInterval(receivesPointer: receivesPointer) : nil
        guard interval != toolbarPoll?.timeInterval else { return }
        toolbarPoll?.invalidate()
        toolbarPoll = nil
        guard let interval else { return }
        toolbarPoll = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleToolbarPointer() }
        }
        toolbarPoll?.tolerance = interval >= 0.2 ? interval / 4 : 0.015
    }

    private func toolbarPointerMoved() {
        // While out the fast timer already checks the bar, its followers and its popovers.
        if !toolbarTracker.shown { sampleToolbarPointer() }
    }

    /// One look at the pointer.
    func sampleToolbarPointer() {
        guard let card = floatingCard else { return }
        let where_: ToolbarAutoHide.Pointer
        if let p = toolbarPointer() {
            where_ = ToolbarAutoHide.classify(p, card: convert(card.frame, from: card.superview), container: bounds,
                                              barHeight: card.toolbarHeight, shown: toolbarTracker.shown,
                                              followers: toolbarTracker.shown ? toolbarFollowerFrames() : [])
        } else {
            where_ = .away
        }
        // A button held down (a drag begun on the bar) or something hanging under the bar keeps it.
        let held = toolbarTracker.shown && (NSEvent.pressedMouseButtons != 0 || somethingHangsFromToolbar(card))
        toolbarTracker.sample(where_, held: held, at: toolbarNow())
        reveal(card, toolbarTracker.shown, animated: true)
        syncToolbarPolling()
    }

    /// Where the bar's followers are, in this view's coordinates.
    private func toolbarFollowerFrames() -> [NSRect] {
        guard let window else { return [] }
        return toolbarFollowers().filter { $0.isVisible }.map { convert(window.convertFromScreen($0.frame), from: nil) }
    }

    /// A popover or popup of Cra's hangs from the bar (the Site Control Center, an extension's
    /// popup, Translate): the bar stays out under it wherever the pointer goes.
    private func somethingHangsFromToolbar(_ card: PaneCardView) -> Bool {
        guard let window else { return false }
        let cardOnScreen = window.convertToScreen(card.convert(card.bounds, to: nil))
        let followers = toolbarFollowers()
        return (window.childWindows ?? []).contains { child in
            // The window's drawn shadow is round all of it, under the bar too, and hangs from nothing.
            !(child is DrawnShadowPanel) && child.isVisible && child.alphaValue > 0 && !followers.contains { $0 === child }
                && ToolbarAutoHide.hangsFromBar(child.frame, card: cardOnScreen, barHeight: card.toolbarHeight)
        }
    }

    /// Something is about to hang under the bar, or asked for it: out now, without the slide, so
    /// what hangs there finds the bar's buttons where they are.
    func bringFloatingToolbarOut() {
        guard let card = floatingCard, !toolbarTracker.shown else { return }
        toolbarTracker.bringOut()
        reveal(card, true, animated: false)
        syncToolbarPolling()
    }

    /// For `cra://debug?toolbar=…`: `out` and `in` put the floating bar there, `sample` looks at
    /// the pointer once, `at:x,y` says what a pointer there would be to the bar; anything else is
    /// a label. Every one answers with the command and where the bar is.
    /// toolbarColor=<label>: the colour behind the first pane's bar as RRGGBB ("#" starts a comment in a
    /// scenario), "white" when it has none (#629).
    func toolbarColorReadout(_ label: String) -> String {
        "toolbar colour \(label): bar=\(paneCards.first?.toolbarColor.map { $0.replacingOccurrences(of: "#", with: "") } ?? "white")"
    }

    /// Scenarios (#694): the first pane's bar colour and the fill its buttons and address show under the pointer.
    /// Scenarios (#1253): the first pane's right-hand toolbar buttons in order.
    func toolbarItemsReadout(_ label: String) -> String {
        layoutSubtreeIfNeeded()
        return "toolbar items \(label): " + ((paneCards.first?.toolbarHost as? PaneToolbarView)?.debugRightItems ?? "no bar")
    }

    /// Scenarios (#1742): the first pane's site controls button, "toolbar site controls <label>: cra.siteControls 18x18".
    func toolbarSiteControlsReadout(_ label: String) -> String {
        layoutSubtreeIfNeeded()
        return "toolbar site controls \(label): " + ((paneCards.first?.toolbarHost as? PaneToolbarView)?.debugSiteControlsGlyph ?? "no bar")
    }

    func toolbarHoverReadout(_ label: String) -> String {
        let bar = paneCards.first?.toolbarColor.map { $0.replacingOccurrences(of: "#", with: "") } ?? "white"
        return "toolbar hover \(label): bar=\(bar) " + ((paneCards.first?.toolbarHost as? PaneToolbarView)?.debugHover ?? "no bar")
    }

    func debugToolbar(_ command: String) -> String {
        switch command {
        case "splitEnter", "splitExit":
            let bar = focusedCard?.toolbarHost as? PaneToolbarView
            return "split hover: " + (bar?.debugSplitHover(command == "splitEnter") ?? "missing")
        case "out": bringFloatingToolbarOut()
        case "in":
            toolbarTracker.reset()
            if let card = floatingCard { reveal(card, false, animated: false) }
            syncToolbarPolling()
        case "sample": sampleToolbarPointer()
        // The keyboard focus on the bar's first button that takes it, as Tab puts it there with Full
        // Keyboard Access, and away from the bar again (to the window).
        case "focus":
            if let card = paneCards.first, let button = (card.toolbarHost as? PaneToolbarView)?.firstFocusableButton {
                window?.makeFirstResponder(button)
            }
        case "blur": window?.makeFirstResponder(nil)
        default: break
        }
        layoutSubtreeIfNeeded()
        let card = paneCards.first
        // at:x,y (from the window's top left, as clickAt takes them): what a pointer there is to the bar.
        if command.hasPrefix("at:"), let card, let window {
            let g = command.dropFirst(3).split(separator: ",").compactMap { Double($0) }
            guard g.count == 2 else { return "toolbar at: x,y" }
            let p = convert(NSPoint(x: g[0], y: window.frame.height - g[1]), from: nil)
            let where_ = ToolbarAutoHide.classify(p, card: convert(card.frame, from: card.superview), container: bounds,
                                                  barHeight: card.toolbarHeight, shown: toolbarTracker.shown,
                                                  followers: toolbarFollowerFrames())
            // A fresh sample, so a scenario sees whether the bar comes out at once at this point.
            toolbarTracker.arrive(where_, at: toolbarNow())
            reveal(card, toolbarTracker.shown, animated: true)
            syncToolbarPolling()
            return "toolbar \(command): \(where_) out=\(toolbarTracker.shown ? 1 : 0)"
        }
        return "toolbar \(command): floats=\(floatingCard != nil ? 1 : 0) out=\(toolbarTracker.shown ? 1 : 0) "
            + "inset=\(Int(card?.barInset ?? 0)) page=\(Int(card?.webArea.frame.height ?? 0))/\(Int(card?.bounds.height ?? 0)) "
            // How much of the card the page doesn't fill, whatever the window's size (a runner's screen gave 771, not 780).
            + "short=\(Int((card?.bounds.height ?? 0) - (card?.webArea.frame.height ?? 0))) "
            + "barHidden=\(card?.toolbarInSight == true ? 0 : 1) polling=\(toolbarPoll != nil ? 1 : 0) "
            + "hangs=\(card.map(somethingHangsFromToolbar) == true ? 1 : 0) focus=\(toolbarHasFocus ? 1 : 0) "
            + "pollMS=\(Int((toolbarPoll?.timeInterval ?? 0) * 1000)) monitors=\(toolbarMoves.count)"
    }

    // MARK: Layout

    struct Frames {
        var sidebar: NSRect
        var handle: NSRect
        var content: NSRect
        var cornerRadius: CGFloat
        var sidebarCorner: CGFloat
    }

    /// Where the sidebar, its resize edge and the page card go: laid out for Arc's left-hand
    /// sidebar, then mirrored when it docks on the right (#464).
    func frames(sidebarVisible: Bool, floating: Bool, fullscreen: Bool, width: CGFloat) -> Frames {
        var f = leftHandFrames(sidebarVisible: sidebarVisible, floating: floating, fullscreen: fullscreen, width: width)
        f.sidebar = sidebarSide.place(f.sidebar, in: bounds)
        f.handle = f.handle.isEmpty ? f.handle : sidebarSide.place(f.handle, in: bounds)
        f.content = sidebarSide.place(f.content, in: bounds)
        return f
    }

    private func leftHandFrames(sidebarVisible: Bool, floating: Bool, fullscreen: Bool, width: CGFloat) -> Frames {
        let b = bounds
        if fullscreen {
            return Frames(sidebar: NSRect(x: -width, y: 0, width: width, height: b.height),
                          handle: .zero, content: b, cornerRadius: 0, sidebarCorner: 0)
        }
        // Edge to edge the card fills what the sidebar leaves, square; the window's own
        // corners round it where they meet. Full screen with the sidebar hidden too (Arc, #315).
        let fill = fills(sidebarVisible: sidebarVisible)
        let inset = CGFloat(PageMargin.inset(margin: pageMargin, fillsWindow: fill))
        let radius = cardRadius(sidebarVisible: sidebarVisible)
        if sidebarVisible {
            var pageWidth = b.width - width - inset
            if let kept = pageBesideLibrary() {
                pageWidth = CGFloat(LibraryWidth.page(window: Double(b.width), library: Double(width),
                                                      tabSidebar: kept.tabSidebar.map(Double.init), inset: Double(inset)))
            }
            // Brought out of a hidden sidebar, the Library's page never comes nearer the window's edge
            // than where it rests with the sidebar hidden: a swipe out of it ends there.
            let hiddenRest = pageBesideLibrary().map { $0.tabSidebar == nil } ?? false
            let content = NSRect(x: hiddenRest ? max(width, inset) : width, y: inset, width: max(0, pageWidth), height: max(0, b.height - 2 * inset))
            return Frames(sidebar: NSRect(x: 0, y: 0, width: width, height: b.height),
                          handle: NSRect(x: width - 4, y: 0, width: 8, height: b.height),
                          content: content, cornerRadius: radius, sidebarCorner: 0)
        }
        var card = b.insetBy(dx: inset, dy: inset)
        if let coming = libraryRevealFromHidden {
            card.origin.x = LibrarySwipe.pageEdgeFromHidden(reveal: coming.reveal, library: coming.library, inset: inset)
        }
        if floating {
            // The floating sidebar hovers over the page; the card does not move (Arc), until a swipe
            // brings the Library in under it.
            // It rests Arc's 5 pt in, or on the card's edge at a narrower page margin with the card's
            // corners, its own never cut inside the card's (FloatingSidebarGeometry.rest, cornerRadius).
            let m = FloatingSidebarGeometry.rest(pageMargin: pageMargin, fillsWindow: fill)
            let corner = FloatingSidebarGeometry.cornerRadius(rest: m, cardInset: inset, cardRadius: radius)
            return Frames(sidebar: NSRect(x: m, y: m, width: width, height: b.height - 2 * m),
                          handle: .zero, content: card, cornerRadius: radius, sidebarCorner: corner)
        }
        // Sidebar hidden: Arc keeps the rounded card floating in its inset (measured 25 Oct:
        // card edge 10 pt from the window edge after ⌘S), with a sidebar toggle in the bar.
        return Frames(sidebar: NSRect(x: -width - 20, y: 0, width: width, height: b.height),
                      handle: .zero, content: card, cornerRadius: radius, sidebarCorner: 0)
    }

    private var cardCornerRadius: CGFloat = CraMetrics.contentCornerRadius

    /// A card's corner radius in the window (CraCore CardFill.cornerRadius): rounded in its inset,
    /// square where it fills the window, unless edge to edge keeps the round (#582). Edge to edge the
    /// round is the window's own: a page's corner that meets the window's corner can only take one
    /// radius (its window is a child, not clipped by this one), and the inner corners then match it.
    private func cardRadius(sidebarVisible: Bool, windowRound given: CGFloat? = nil) -> CGFloat {
        let windowRound = given ?? window.map(LittleWindow.cornerRadius(of:)) ?? CraMetrics.contentCornerRadius
        // In a margin the round follows the window's, concentric, so a page window's corner stays inside the
        // window's at a narrow margin (PageMargin.cardRadius, #366); Arc's 6 pt at Arc's 10.
        let round = edgeToEdge ? windowRound
            : CGFloat(PageMargin.cardRadius(margin: pageMargin, windowRadius: windowFullscreen ? 0 : Double(windowRound),
                                            base: Double(CraMetrics.contentCornerRadius), roundness: cornerRoundness))
        return CGFloat(CardFill.cornerRadius(edgeToEdge: edgeToEdge, roundedCorners: edgeToEdgeRoundedCorners, fullScreen: windowFullscreen,
                                             sidebarShown: cardHasDockedSidebar(sidebarVisible), radius: Double(round)))
    }
    /// The same for the window as it stands, 0 while a page is in full screen.
    var paneCornerRadius: CGFloat { contentFullscreen ? 0 : cardRadius(sidebarVisible: sidebarVisible) }

    /// The window's corners one by one on macOS 27, nil before it, where a window has one radius (#1819).
    var windowCorners: WindowCorners? {
        if let debugWindowCorners { return debugWindowCorners }
        if #available(macOS 27.0, *) { return (cornerProbe as? WindowCornerProbe)?.corners }
        return nil
    }
    /// cra://debug?windowCorners=<tl>,<tr>,<bl>,<br> (#2275): stands in for macOS 27's corners on any macOS, so a scenario
    /// sees a window by a rounded screen corner; `off` gives the window back its own.
    var debugWindowCorners: WindowCorners? {
        didSet { if debugWindowCorners != oldValue { needsLayout = true; onWindowCornersChange?() } }
    }
    /// Told when the window's corners change, for what follows them outside the shell's layout (the floating sidebar).
    var onWindowCornersChange: (() -> Void)?

    /// The floating sidebar at `rect` (this view's coordinates) corner by corner, where the window's corners differ
    /// (#2275, after #1819): its corner resting in a window corner that rounds more stays concentric with it (CraCore
    /// FloatingSidebarGeometry.corners). nil where all are `uniform`: up to macOS 26, a window with one radius on
    /// macOS 27, and full screen, so those draw exactly as before.
    func sidebarRadii(for rect: NSRect, uniform: CGFloat) -> WindowCorners? {
        guard uniform > 0, !windowFullscreen, let corners = windowCorners, !corners.isUniform else { return nil }
        let rest = FloatingSidebarGeometry.rest(pageMargin: pageMargin, fillsWindow: fills(sidebarVisible: false))
        let radii = FloatingSidebarGeometry.corners(radius: uniform, window: corners, sidebar: rect, in: bounds, rest: rest)
        return radii.isUniform ? nil : radii
    }
    private var cornerProbe: NSView?

    /// A card at `rect` (this view's coordinates) corner by corner, where the window's corners differ (#1819, not in
    /// Arc; Victor 18 Dec): on macOS 27 a window by a rounded screen corner rounds that corner more, and the card's
    /// corner in it stays concentric with it (CraCore WindowCorners.meeting), the rest as `uniform` has them. nil where
    /// that changes nothing: up to macOS 26, a window with one radius on macOS 27, square cards and full screen, so those
    /// draw exactly as before.
    func cardRadii(for rect: NSRect, uniform: CGFloat) -> WindowCorners? {
        guard uniform > 0, !contentFullscreen, !windowFullscreen, let corners = windowCorners, !corners.isUniform else { return nil }
        let reach = PageMargin.inset(margin: pageMargin, fillsWindow: fills(sidebarVisible: sidebarVisible))
        let radii = corners.meeting(rect, in: bounds, within: reach)
            .map { Double(cardRadius(sidebarVisible: sidebarVisible, windowRound: CGFloat($0))) }
        return radii == WindowCorners(uniform: Double(uniform)) ? nil : radii
    }
    /// Edge to edge with Rounded corners (#582): the cards fill the window but keep a round, so the
    /// pages are clipped to it rather than only at the window's corners.
    var roundsFilledCards: Bool { fillsWindow && paneCornerRadius > 0 }

    override func layout() {
        super.layout()
        vibrancy.frame = bounds
        if let cornerProbe, cornerProbe.frame != bounds { cornerProbe.frame = bounds }
        backdropHost.frame = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true)
        backdropLayer?.frame = backdropHost.bounds
        desktopTintLayer?.frame = backdropHost.bounds
        dimLayer.frame = backdropHost.bounds
        liftLayer.frame = backdropHost.bounds
        CATransaction.commit()
        vibrancyLift.frame = bounds
        backgroundHost.frame = bounds
        if animatingFrames { layoutContentChildren(); refreshBackdropCutout(); return }
        let f = frames(sidebarVisible: sidebarVisible, floating: floatingSidebar, fullscreen: contentFullscreen, width: sidebarWidth)
        apply(f)
        refreshBackdropCutout()
    }

    /// How the window's blur leaves out the page cards (#1402): not at all, through a mask, or as strips around them.
    /// cra://debug?backdropCutoutMode= switches it, to compare what each costs the window server.
    enum CutoutMode: String { case off, mask, strips }
    var cutoutMode = CutoutMode.strips { didSet { refreshBackdropCutout() } }
    /// The behind-window captures in `backdropLayer`: the first is made with the window, the rest as strips need them.
    private var captures: [CALayer] = []
    private(set) var backdropHoles: [CGRect] = []
    private var cutoutRecheck: DispatchWorkItem?

    /// While a card moves its hole would trail it, so the blur covers the window again until the next layout.
    private var cardsMoving: Bool {
        animatingFrames || paneSlide != nil || liftedPaneID != nil || contentContainer.layer?.animationKeys()?.isEmpty == false
            || paneCards.contains { $0.layer?.animationKeys()?.isEmpty == false }
    }

    /// Lays the captures out around the opaque page fills, so a page that redraws every frame (a video) no longer
    /// makes the window server rebuild the blur under it (#1402).
    func refreshBackdropCutout() {
        guard let host = backdropLayer, let first = captures.first else { return }
        let bounds = backdropHost.bounds
        let shown = !contentContainer.isHidden && contentContainer.alphaValue == 1
        let fills: [BackdropCutout.Fill] = cutoutMode == .off || !shown ? [] : paneCards.compactMap { card in
            guard card.superview === contentContainer, !card.isHidden else { return nil }
            var fill = card.backdropCover
            fill.frame = backdropHost.convert(fill.frame, from: card)
            return fill
        }
        let moving = cardsMoving
        let holes = BackdropCutout.holes(fills: fills, bounds: bounds, moving: moving)
        backdropHoles = holes
        // A card's own animation ends with no layout after it: look again once it has settled, so the holes come back.
        cutoutRecheck?.cancel()
        cutoutRecheck = nil
        if moving {
            let recheck = DispatchWorkItem { [weak self] in self?.refreshBackdropCutout() }
            cutoutRecheck = recheck
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: recheck)
        }
        let rects = cutoutMode == .strips ? BackdropCutout.strips(bounds: bounds, holes: holes) : [bounds]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A capture inserted fresh draws its substitute colour until the window server has resolved it (GitHub #156),
        // so the ones a split needed stay, hidden, for the next.
        while captures.count < rects.count, let c = Self.makeBehindWindowCapture() {
            host.insertSublayer(c, above: captures.last ?? first)
            captures.append(c)
        }
        for (i, c) in captures.enumerated() {
            c.isHidden = i >= rects.count
            if i < rects.count, c.frame != rects[i] { c.frame = rects[i] }
        }
        if cutoutMode == .mask, !holes.isEmpty {
            let mask = (host.mask as? CAShapeLayer) ?? CAShapeLayer()
            let path = CGMutablePath()
            path.addRect(bounds)
            for h in holes { path.addRect(h) }
            mask.fillRule = .evenOdd
            mask.frame = bounds
            mask.path = path
            host.mask = mask
        } else if host.mask != nil {
            host.mask = nil
        }
        CATransaction.commit()
    }

    var backdropCutoutReadout: String {
        func r(_ rect: CGRect) -> String { String(format: "%.0f,%.0f,%.0fx%.0f", rect.minX, rect.minY, rect.width, rect.height) }
        let live = captures.filter { !$0.isHidden }
        return "mode=\(cutoutMode.rawValue) window=\(r(backdropHost.bounds)) holes=\(backdropHoles.count)[\(backdropHoles.map(r).joined(separator: ";"))]"
            + " captures=\(live.count)[\(live.map { r($0.frame) }.joined(separator: ";"))] masked=\(backdropLayer?.mask != nil ? 1 : 0)"
    }

    func apply(_ f: Frames) {
        if !sidebarDetached { sidebarHost.frame = f.sidebar }
        if !resizeHandle.dragging {
            resizeHandle.frame = f.handle
            resizeHandle.isHidden = f.handle.isEmpty || !sidebarResizable
        }
        let contentFrame = f.content
        contentContainer.frame = contentFrame
        if sidebarSide == .right { (window as? CraWindow)?.positionTrafficLights() }
        placeLoadingIndicator(over: contentFrame)
        cardCornerRadius = f.cornerRadius
        sidebarHost.layer?.cornerRadius = f.sidebarCorner
        if f.sidebarCorner > 0 {
            sidebarHost.shadow = NSShadow()
            sidebarHost.shadow?.shadowBlurRadius = 24
            sidebarHost.shadow?.shadowOffset = NSSize(width: 0, height: -6)
            sidebarHost.shadow?.shadowColor = NSColor.black.withAlphaComponent(0.3)
        } else {
            sidebarHost.shadow = nil
        }
        layoutContentChildren()
    }

    /// At the window's top middle, centred over the card: in the margin above it, or over the
    /// card's top where it fills the window (edge to edge, full screen), as in Arc (#548). A page
    /// in full screen has none.
    private func placeLoadingIndicator(over content: NSRect) {
        loadingIndicator.isHidden = contentFullscreen
        loadingIndicator.frame = loadingIndicatorFrame(over: content)
        refreshLoadingInk()
    }

    private func loadingIndicatorFrame(over content: NSRect) -> NSRect {
        LoadingIndicator.frame(window: bounds, card: content)
    }

    /// What lies under the loading bar: the margin, or the top of the card under it (its toolbar,
    /// or its page while the bar is hidden or floated away).
    private var loadingGround: LoadingIndicator.Ground {
        guard LoadingIndicator.overCard(window: bounds, card: contentContainer.frame) else { return .margin }
        let x = contentContainer.convert(NSPoint(x: loadingIndicator.frame.midX, y: 0), from: self).x
        guard let card = paneCards.first(where: { !$0.isHidden && $0.frame.minX <= x && x < $0.frame.maxX }) ?? focusedCard,
              card.hasPage else { return .margin }
        let barOnTop = card.showToolbar && (!card.toolbarIsFloating || card.toolbarRevealed)
        guard barOnTop else { return LoadingIndicator.pageGround(page: card.pageColor, tab: card.toolbarColor) }
        return card.developerBar != nil ? .developerBar : .toolbar(card.toolbarColor)
    }

    private func refreshLoadingInk() {
        let canvasDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        loadingIndicator.isDark = LoadingIndicator.lightInk(on: loadingGround, themeDark: isDarkTheme, canvasDark: canvasDark)
    }

    /// For `cra://debug?windowState`: the loading bar's frame from the window's top middle and its
    /// ink, whether it can show and the front tab's phase, e.g. `loading=0,0,132x10 ink=light shown=1
    /// phase=waiting` (#548). x is its centre less the card's, y how far its top is below the window's.
    var loadingReadout: String {
        let f = loadingIndicator.frame
        return String(format: "loading=%.0f,%.0f,%.0fx%.0f ink=%@ shown=%d phase=%@", f.midX - contentContainer.frame.midX,
                      bounds.maxY - f.maxY, f.width, f.height, loadingIndicator.isDark ? "light" : "dark",
                      loadingIndicator.isHidden ? 0 : 1, String(describing: loadingIndicator.phase))
    }

    /// The front tab's loading state. Another tab coming to the front shows its state at once.
    func setLoading(_ phase: LoadingIndicator.Phase, tab: UUID?) {
        let sameTab = tab == loadingTabID
        loadingTabID = tab
        loadingIndicator.setPhase(phase, animated: sameTab)
    }

    func layoutContentChildren(animated: Bool = false) {
        let cb = contentContainer.bounds
        updateFocusRings()
        defer { refreshLoadingInk() }
        let toolbarVisible = panesShowBars
        let floating = toolbarFloats
        let layout = paneLayout(in: cb)
        for c in paneCards {
            c.showToolbar = toolbarVisible
            c.floatsToolbar = floating
            // Arc's cards cast a soft shadow on the window; edge to edge there is no margin for it.
            c.castsShadow = !fillsWindow && !contentFullscreen
            // Several panes: every card is rounded; a single card follows the window state (square in fullscreen).
            // Edge to edge every card is square, unless Rounded corners keeps the round (#582).
            let several = paneCards.count + (dropPreview == nil ? 0 : 1) > 1
            c.cornerRadius = several ? paneCornerRadius : cardCornerRadius
            if !animatingPanes, let place = layout.frames[c.tabID] {
                let f = slideFrame(c, to: place)
                if animated { c.animator().frame = f } else if c.frame != f { c.frame = f }
            }
            // On macOS 27 a corner by a rounded screen corner rounds more (#1819); nil up to macOS 26.
            c.cornerRadii = cardRadii(for: contentContainer.convert(layout.frames[c.tabID] ?? c.frame, to: self), uniform: c.cornerRadius)
            // Out of sight while another pane's page is in full screen (#1111).
            let hidden = layout.hidden.contains(c.tabID)
            if c.isHidden != hidden { c.isHidden = hidden }
            c.layoutSubtreeIfNeeded()
        }
        layoutDropRegion(layout, animated: animated)
        if let lifted = liftedPaneID.flatMap(card(for:)) {
            dropRegion.cover(lifted.frame, corner: paneCornerRadius)
        }
        for (i, h) in handles.enumerated() {
            // The drop region's gap has no handle; the others wait for the drop.
            h.isHidden = i >= layout.gaps.count || dropPreview != nil || liftedPaneID != nil
            if i < layout.dividers.count, h.orientation != layout.dividers[i].axis { h.orientation = layout.dividers[i].axis }
            if !animatingPanes, i < layout.gaps.count {
                if animated { h.animator().frame = layout.gaps[i] } else { h.frame = layout.gaps[i] }
            }
        }
        syncFloatingToolbar()
        layoutSidePanel(in: cb)
        parkingView.frame = cb

        // DevTools docks inside the focused card, right of its page.
        let focus = focusedCard
        let fb = focus?.bounds ?? .zero
        let th: CGFloat = toolbarVisible ? focus?.barInset ?? CraMetrics.toolbarHeight : 0
        let hh: CGFloat = focus?.headerBannerInset ?? 0
        let bh = focus?.bottomBarHeight ?? 0
        let bodyH = max(0, fb.height - th - hh - bh)
        let selfDock = devToolsFrontendDocked
        let showDev = devToolsVisible && hasTab && focus != nil && (selfDock || fb.width > 640)
        let devW: CGFloat = showDev && !selfDock ? min(max(320, devToolsWidth), fb.width * 0.7) : 0
        if let focus, showDev {
            for v in [devToolsHost, devToolsDivider, devToolsHandle] where v.superview !== focus { v.removeFromSuperview(); focus.addSubview(v) }
            focus.webArea.frame = NSRect(x: 0, y: bh, width: fb.width - devW, height: bodyH)
            EmbeddedDevTools.place(in: focus.webArea, page: focus.pageBounds, placeholder: focus.devToolsPlaceholder)
        }
        // A frontend-docked DevTools paints its own split; the shell's dock chrome stays hidden.
        devToolsHost.isHidden = !showDev || selfDock
        devToolsDivider.isHidden = !showDev || selfDock
        devToolsHandle.isHidden = !showDev || selfDock
        let devFrame = selfDock ? NSRect(x: 0, y: bh, width: fb.width, height: bodyH)
                                : NSRect(x: fb.width - devW, y: bh, width: devW, height: bodyH)
        devToolsHost.frame = devFrame
        devToolsDivider.frame = NSRect(x: fb.width - devW, y: bh, width: 1, height: bodyH)
        devToolsHandle.frame = NSRect(x: fb.width - devW - 3, y: bh, width: 7, height: bodyH)
        for sub in devToolsHost.subviews { sub.frame = devToolsHost.bounds }
        if showDev, let focus { onDevToolsFrame?(focus.convert(devFrame, to: nil)) }

        // Overlays sit over the focused page (in the container, or in the overlay panel).
        var webInContainer = focus.map { contentContainer.convert($0.webArea.frame, from: $0) } ?? cb
        if showDev, selfDock, let pr = frontendPageRect { webInContainer = contentContainer.convert(pr, from: nil) }
        let wb = overlayParent === contentContainer ? webInContainer : NSRect(origin: .zero, size: webInContainer.size)
        if overlayParent === contentContainer {
            // A find bar in its own panel (CRA_FLAGS=sidebar=window, moveFindBar) stays there.
            for h in [statusHost, findHost] where (h.superview == nil || h.superview === contentContainer) && contentContainer.subviews.last !== h {
                contentContainer.addSubview(h, positioned: .above, relativeTo: nil)
            }
        }
        statusHost.isHidden = !statusVisible
        // Over the page of the link, which in a split need not be the focused one (#1771).
        let statusCard = statusPaneID.flatMap(card(for:)).flatMap { $0 === focus ? nil : $0 }
        let statusInContainer = statusCard.map { contentContainer.convert($0.webArea.frame, from: $0) } ?? webInContainer
        let sb = overlayParent === contentContainer ? statusInContainer : NSRect(origin: .zero, size: statusInContainer.size)
        // In the overlay panel this fills it: the panel is just this strip of the page (#346).
        statusHost.frame = StatusBubbleStrip.frame(inPage: sb, expanded: statusExpanded)
        if findHost.superview === overlayParent {
            let size = CraMetrics.findBarSize, inset = CraMetrics.findBarInset
            findHost.isHidden = !findVisible
            findHost.frame = FindBarPlacement.frame(page: wb, size: size, inset: inset, toolbarOverPage: floatingToolbarCover)
        }
        if !animatingPanes, paneCards.allSatisfy({ $0.frozenWebBounds == nil }) { onPaneFrames?(paneWebFrames(layout)) }
    }

    private func layoutSidePanel(in cb: NSRect) {
        let w = sidePanelShownWidth(in: cb)
        // Notify before hiding the card: setting isHidden resigns firstResponder from the panel's view before
        // ExtensionSidePanelController.place(nil) can tell it had focus and return it to the page (#2350).
        if w == 0 { onSidePanelFrame?(nil) }
        sidePanel.isHidden = w == 0
        sidePanelHandle.isHidden = w == 0
        guard w > 0 else { return }
        let gap = splitGap
        let f = NSRect(x: cb.maxX - w, y: cb.minY, width: w, height: cb.height)
        if sidePanel.frame != f { sidePanel.frame = f }
        sidePanel.cornerRadius = paneCornerRadius
        sidePanel.castsShadow = !fillsWindow
        sidePanel.layoutSubtreeIfNeeded()
        // Its corner in a rounder window corner stays concentric with it, as the page's does (#2275, after #1819).
        sidePanel.cornerRadii = cardRadii(for: sidePanel.convert(sidePanel.cardFrame, to: self), uniform: paneCornerRadius)
        // The handle covers the gap and reaches a little into the cards on both sides.
        sidePanelHandle.frame = NSRect(x: f.minX - gap - 3, y: cb.minY, width: gap + 6, height: cb.height)
        onSidePanelFrame?(contentContainer.convert(sidePanel.convert(sidePanel.pageArea.frame, to: contentContainer), to: nil))
    }

    /// For `cra://debug?sidePanelLook=`: the side panel's look and where its header, card and page are in the content
    /// area, from its top left (`x,y wxh`), with the card's round and its gap to the panes, e.g. `look=headerAbove
    /// panel=870,0 360x780 header=870,0 360x40 card=870,40 360x740 page=870,40 360x740 round=6 gap=10`,
    /// then its corners one by one where they differ (ExtensionSidePanelCard.cornersReadout).
    var sidePanelReadout: String {
        guard !sidePanel.isHidden else { return "look=\(sidePanelLook.rawValue) shown=0" }
        let h = contentContainer.bounds.height
        func box(_ r: NSRect) -> String { String(format: "%.0f,%.0f %.0fx%.0f", r.minX, h - r.maxY, r.width, r.height) }
        let f = sidePanel.debugFrames(in: contentContainer)
        let panes = paneCards.filter { !$0.isHidden }.map(\.frame.maxX).max() ?? contentContainer.bounds.minX
        return "look=\(sidePanelLook.rawValue) panel=\(box(sidePanel.frame)) header=\(box(f.header)) card=\(box(f.card)) "
            + "page=\(box(f.page)) round=\(String(format: "%.0f", sidePanel.cornerRadius)) gap=\(String(format: "%.0f", sidePanel.frame.minX - panes))\(sidePanel.cornersReadout)"
    }

    /// Chrome-style hosting: the status bubble moves into a click-through panel above the
    /// page windows; the find bar, which takes clicks, into its own panel just its size, which
    /// the window controller places.
    func moveOverlays(to view: NSView, findBar: NSPanel) {
        overlayParent = view
        statusHost.removeFromSuperview()
        view.addSubview(statusHost)
        findHost.removeFromSuperview()
        findHost.isHidden = false
        findHost.autoresizingMask = [.width, .height]
        findHost.frame = findBar.contentView!.bounds
        findBar.contentView!.addSubview(findHost)
        needsLayout = true
    }

    /// In the window (FloatingSidebarController.inWindow): only the find bar goes into its panel. The link preview stays over the
    /// page in the window, where pages have lived since EmbeddedPages, so no strip of a window rides on the page for it.
    func moveFindBar(to findBar: NSPanel) {
        findHost.removeFromSuperview()
        findHost.isHidden = false
        findHost.autoresizingMask = [.width, .height]
        findHost.frame = findBar.contentView!.bounds
        findBar.contentView!.addSubview(findHost)
        needsLayout = true
    }

    /// Animate between sidebar states by interpolating frames.
    /// While the sidebar's width follows the fingers (a Library swipe) the pages keep their size
    /// and their cards move over them: resizing a page makes Chromium lay it out again, and once
    /// per event that stalled the swipe. `thawPages` gives them the size they end up with, once.
    func freezePages() {
        for c in paneCards where c.frozenWebBounds == nil { c.frozenWebBounds = NSRect(origin: .zero, size: c.webArea.bounds.size) }
    }

    func thawPages() {
        guard paneCards.contains(where: { $0.frozenWebBounds != nil }) else { return }
        for c in paneCards { c.frozenWebBounds = nil }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// `alongside` runs on every frame of the slide with its progress, and `completion` once at its end: a
    /// floating sidebar docking in place rides on this slide, so both move on one clock.
    func animateSidebar(visible: Bool, floating: Bool, fullscreen: Bool, width: CGFloat, duration: TimeInterval = SidebarMotion.duration,
                        alongside: ((Double) -> Void)? = nil, completion: (() -> Void)? = nil) {
        // A slide still running is replaced: what rode along with it finishes now, once, after its readout, so a
        // dock that ends this way still says how far the page moved (on a slow machine the next slide came first,
        // and sidebar-dock-floating's "page moved 0 pt" went missing).
        finishPaneSlide()
        if sidebarSlide != nil { endSlideReadout() }
        finishSlideCompanions()
        slideAlongside = alongside
        slideCompletion = completion
        let target = frames(sidebarVisible: visible, floating: floating, fullscreen: fullscreen, width: width)
        // Frozen (#317): size the pages for their destination once, up front; the cards then just slide over them.
        // Live (Arc's, #613): no freezing, so each frame's layout sizes the pages to their cards as the edge moves.
        let freeze = FeatureFlags.current.sidebarSlide.freezesPages
        let targetLayout = paneLayout(in: NSRect(origin: .zero, size: target.content.size))
        var webTargets: [UUID: NSRect] = [:]
        for c in paneCards where freeze && c.tabID != ShellView.noTabID {
            guard let f = targetLayout.frames[c.tabID] else { continue }
            var w = f.width
            if c.tabID == focusedPaneID, devToolsVisible, !devToolsFrontendDocked, f.width > 640 { w -= min(max(320, devToolsWidth), f.width * 0.7) }
            let toolbarH = barInset(c, panes: paneCards.count, fullscreen: fullscreen)
            let bannerH = c.headerBannerHeight(forCardSize: f.size, topBarInset: toolbarH)
            let page = convert(NSRect(x: target.content.minX + f.minX, y: target.content.minY + f.minY + c.bottomBarHeight, width: w, height: max(0, f.height - toolbarH - bannerH - c.bottomBarHeight)), to: nil)
            webTargets[c.tabID] = page
            c.frozenWebBounds = NSRect(x: 0, y: 0, width: w, height: page.height)
            c.frozenPageInWindow = page
        }
        cardCornerRadius = target.cornerRadius
        if paneCards.count == 1, let c = paneCards.first { c.cornerRadius = target.cornerRadius }
        layoutContentChildren()
        startSlideReadout()
        animatingFrames = true
        // CraCore SidebarMotion's curve: slower than Arc's 85 ms, so no frame moves more than about a
        // quarter of the way at 60 Hz (#2191).
        let c = SidebarMotion.curve
        let timing = CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
        if freeze { onAnimatePaneFrames?(webTargets, duration, timing) }
        // Real frames each display frame: a layer animation left the toolbar and page at their final size.
        // Timed from its first drawn frame (SidebarMotion.Slide / SettleClock, #1957) so a stall before the
        // display link's first tick doesn't skip past the slide and snap in a frame or two.
        sidebarSlide = SidebarSlide(fromSidebar: sidebarHost.frame, toSidebar: target.sidebar, fromContent: contentContainer.frame,
                                    toContent: target.content, motion: SidebarMotion.Slide(started: CACurrentMediaTime(), duration: duration),
                                    visible: visible, floating: floating, fullscreen: fullscreen)
        guard duration > 0, window != nil else { return finishSidebarSlide() }
        if sidebarSlideLink == nil {
            let link = displayLink(target: self, selector: #selector(stepSidebarSlide))
            link.add(to: .main, forMode: .common)
            sidebarSlideLink = link
        }
        // A display link stops when the window leaves the screen; the slide still ends.
        let id = sidebarSlide!.motion.clock.started
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.25) { [weak self] in
            if self?.sidebarSlide?.motion.clock.started == id { self?.finishSidebarSlide() }
        }
    }

    private struct SidebarSlide {
        let fromSidebar: NSRect, toSidebar: NSRect, fromContent: NSRect, toContent: NSRect
        var motion: SidebarMotion.Slide
        let visible: Bool, floating: Bool, fullscreen: Bool
    }

    private var sidebarSlide: SidebarSlide?
    private var sidebarSlideLink: CADisplayLink?
    private var slideAlongside: ((Double) -> Void)?
    private var slideCompletion: (() -> Void)?

    private func finishSlideCompanions() {
        let alongside = slideAlongside, completion = slideCompletion
        slideAlongside = nil
        slideCompletion = nil
        alongside?(1)
        completion?()
    }
    /// The sidebar is sliding in or out (⌘S): the page area's edge is where the slide has it.
    var slidingSidebar: Bool { sidebarSlide != nil }

    /// How far left (or right) of their docked spot the window's traffic lights sit while ⌘S slides the docked sidebar:
    /// as far as the sidebar is from where it docks, so they ride in its top row (CraCore
    /// TrafficLightLayout.windowButtonsRideSlide, GitHub #2022). 0 with no such slide.
    var trafficLightsSlideShift: CGFloat {
        guard let s = sidebarSlide, !sidebarDetached,
              TrafficLightLayout.windowButtonsRideSlide(sidebarFloats: s.floating, pageFullScreen: s.fullscreen) else { return 0 }
        let docked = s.visible ? s.toSidebar : s.fromSidebar
        return CGFloat(TrafficLightLayout.slideShift(sidebarX: Double(sidebarHost.frame.minX), dockedX: Double(docked.minX)))
    }

    /// For the sidebar-toggle-lights scenario: the most the shown close button was off its spot in the sliding
    /// sidebar's top row, over the frames it showed (#2022).
    private var slideLightsLag: (max: CGFloat, frames: Int)?
    /// For the sidebar-slide scenarios: how evenly the slide's frames came, and how long each one's work took.
    private var slidePacing = SlideFramePacing()
    private func sampleSlideLights() {
        guard Self.samplesSidebarSlide, let close = window?.standardWindowButton(.closeButton), !close.isHidden,
              close.alphaValue > 0.01 else { return }
        let lag = abs(close.frame.minX - (sidebarHost.frame.minX + CGFloat(TrafficLightLayout.leading)))
        let seen = slideLightsLag ?? (0, 0)
        slideLightsLag = (max(seen.max, lag), seen.frames + 1)
    }
    /// Each frame of the slide and its end, once the page area has moved (a Peek follows it, #402).
    var onSidebarSlideFrame: (() -> Void)?

    @objc private func stepSidebarSlide(_ link: CADisplayLink) {
        guard var s = sidebarSlide else { return finishSidebarSlide() }
        guard let p = s.motion.progress(atFrame: link.targetTimestamp, interval: link.duration) else {
            return finishSidebarSlide()
        }
        sidebarSlide = s
        let stepStarted = CACurrentMediaTime()
        defer {
            if Self.samplesSidebarSlide {
                slidePacing.record(frame: link.targetTimestamp, interval: link.duration, step: CACurrentMediaTime() - stepStarted)
            }
        }
        let content = SidebarSlidePage.frame(from: s.fromContent, to: s.toContent, progress: p)
        if !sidebarDetached { sidebarHost.frame = SidebarSlidePage.frame(from: s.fromSidebar, to: s.toSidebar, progress: p) }
        contentContainer.frame = content
        loadingIndicator.frame = loadingIndicatorFrame(over: content)
        layoutContentChildren()
        (window as? CraWindow)?.positionTrafficLights()
        sampleSlideLights()
        slideAlongside?(p)
        onSidebarSlideFrame?()
    }

    private func finishSidebarSlide() {
        sidebarSlideLink?.invalidate()
        sidebarSlideLink = nil
        guard let s = sidebarSlide else { return }
        sidebarSlide = nil
        animatingFrames = false
        for c in paneCards { c.frozenWebBounds = nil }
        sidebarVisible = s.visible
        floatingSidebar = s.floating
        contentFullscreen = s.fullscreen
        needsLayout = true
        layoutSubtreeIfNeeded()
        // Back at their docked spot (or, sliding out, hidden by the completion below in this same turn).
        (window as? CraWindow)?.positionTrafficLights()
        endSlideReadout()
        onSidebarSlideFrame?()
        finishSlideCompanions()
        // What slid out from under a resting pointer, or under it, gets no mouseExited or mouseEntered (#1546).
        PointerHover.sweep(window: window)
    }

    /// Logged as "sidebar slide: page moved N pt" for the sidebar-slide scenario.
    private var slidingPage: SidebarSlidePage?
    private var slideSampler: Timer?
    /// The completed slide's page drift, so a transition-specific readout can identify its own slide.
    private(set) var lastSidebarSlidePageDrift: Int?

    private static let samplesSidebarSlide: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["CRA_COMMAND_FILE"] != nil || env["CRA_SLIDE_LOG"] != nil
    }()

    private func startSlideReadout() {
        slideSampler?.invalidate()
        slideSampler = nil
        slideLightsLag = nil
        slidePacing = SlideFramePacing()
        lastSidebarSlidePageDrift = nil
        guard Self.samplesSidebarSlide else { slidingPage = nil; return }
        slidingPage = SidebarSlidePage()
        let timer = Timer(timeInterval: 1.0 / 240, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleSlidingPage() }
        }
        RunLoop.main.add(timer, forMode: .common)
        slideSampler = timer
    }

    private func sampleSlidingPage() {
        guard let layer = focusedCard?.webArea.subviews.first?.layer else { return }
        let drawn = layer.presentation() ?? layer
        slidingPage?.record(drawn.convert(drawn.bounds, to: nil), drawn: drawn.frame == layer.frame)
    }

    private func endSlideReadout() {
        sampleSlidingPage()
        slideSampler?.invalidate()
        slideSampler = nil
        if let slide = slidingPage, !slide.isEmpty {
            let drift = Int(slide.drift.rounded())
            lastSidebarSlidePageDrift = drift
            let onLeft = window?.sidebarSide != .right
            let near = Int(slide.nearEdgeDrift(sidebarOnLeft: onLeft).rounded()), far = Int(slide.farEdgeDrift(sidebarOnLeft: onLeft).rounded())
            CraLog.note("sidebar slide: page moved \(drift) pt over \(slide.samples) frames (near edge \(near) pt, far edge \(far) pt, \(FeatureFlags.current.sidebarSlide.rawValue))")
        }
        slidingPage = nil
        if let lights = slideLightsLag {
            CraLog.note("sidebar slide: lights off the sidebar's top row by \(Int(lights.max.rounded())) pt over \(lights.frames) frames")
        }
        slideLightsLag = nil
        if Self.samplesSidebarSlide, slidePacing.frames > 0 {
            let ms = { (t: TimeInterval) in Int((t * 1000).rounded()) }
            CraLog.note("sidebar slide timing: \(slidePacing.frames) frames, \(slidePacing.late) late, worst gap \(ms(slidePacing.worstGap)) ms, "
                        + "worst frame's work \(ms(slidePacing.worstStep)) ms (\(FeatureFlags.current.sidebarSlide.rawValue))")
        }
        slidePacing = SlideFramePacing()
    }
}

extension NSWindow {
    /// The side the sidebar docks on in this browser window, or in the one whose floating sidebar or
    /// preview this is (#464). Left (Arc's) for any other window.
    var sidebarSide: SidebarSide {
        var w: NSWindow? = self
        while let c = w {
            if let shell = c.contentView as? ShellView { return shell.sidebarSide }
            w = c.parent
        }
        return .left
    }
}


