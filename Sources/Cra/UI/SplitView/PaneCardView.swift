import AppKit
import CraEngine
import SwiftUI

/// One content pane: Arc's rounded card with its toolbar strip on top and the
/// page below (ARCUI.SplitViewContentPaneView + Arc.WindowContentViewController).
/// A pane without a page (Arc's "Search or Enter URL…" pane) is a translucent
/// tinted card with nothing but the toolbar.
final class PaneCardView: NSView {
    private(set) var tabID: UUID
    /// The pane's toolbar (PaneToolbarView); it follows the card's tab itself.
    let toolbarHost: NSView
    /// Where the Chromium view lives (or where the page window is positioned).
    let webArea = PagePlace()
    let pageTopGrabber = WindowContentGrabber()
    /// Chrome's bars over the page, which Cra draws for the Chromium engine (PageInfoBar): above the page, which
    /// gets the rest of the web area.
    let infoBarStrip = InfoBarStrip()
    /// Per-pane MCP `browser_headers` override banner and collapsed 6 pt strip, built lazily on first override.
    private var _headerBannerView: HeaderOverrideBannerView?
    private var _headerStripView: HeaderOverrideStripView?
    var headerBannerViewIfLoaded: HeaderOverrideBannerView? { _headerBannerView }
    var headerStripViewIfLoaded: HeaderOverrideStripView? { _headerStripView }
    var headerBannerView: HeaderOverrideBannerView {
        if let v = _headerBannerView { return v }
        let v = HeaderOverrideBannerView()
        v.isHidden = true
        addSubview(v, positioned: .above, relativeTo: infoBarStrip)
        _headerBannerView = v
        return v
    }
    var headerStripView: HeaderOverrideStripView {
        if let v = _headerStripView { return v }
        let v = HeaderOverrideStripView()
        v.isHidden = true
        v.fillsEdgeToEdge = true
        addSubview(v, positioned: .above, relativeTo: _headerBannerView ?? infoBarStrip)
        _headerStripView = v
        return v
    }
    private(set) var headerBannerSummary: BrowserHeaders.BannerSummary?
    private(set) var headerBannerDismissed = false
    /// Hairline under the toolbar when the pane has no page (Arc draws it on the tinted card).
    private let hairline = NSView()
    /// The card behind the toolbar, in the toolbar's colour. A card with a page paints nothing else:
    /// under the page window's anti-aliased corners any fill of the card's shape shows as a light rim.
    private let toolbarBackground = NSView()
    /// The page's stand-in fill under the page window, inset from the card's rounded edges: the
    /// page window's corners are anti-aliased, so a fill reaching the card's edge showed through
    /// them as a light rim in every rounded corner.
    private let pageBackground = PagePlace()
    /// The same fill between the rounded corners, edge to edge like the toolbar above it: the page's straight
    /// edges have no anti-aliased pixels to show a rim through, and an inset there left a 1 pt strip of sidebar
    /// down both sides until the page painted (PageFill).
    private let pageSides = PagePlace()
    var showToolbar = true { didSet { needsLayout = true } }
    /// Settings ▸ Tabs ▸ "Hide the toolbar until the pointer reaches the top of the page"
    /// (ToolbarAutoHide): the bar takes no room above the page. It floats over the page's top
    /// edge, slid out of the card until `toolbarRevealed`. A card without a page keeps its bar,
    /// which is all it has.
    var floatsToolbar = false {
        didSet {
            guard floatsToolbar != oldValue else { return }
            if !floatsToolbar { toolbarRevealed = false }
            needsLayout = true
        }
    }
    private(set) var toolbarRevealed = false
    /// The no-wait setting keeps the slide in both directions but makes it quick.
    var toolbarQuickSlide = false
    /// Whether the bar floats right now: asked to, and there is a page to float over.
    var toolbarIsFloating: Bool { floatsToolbar && showToolbar && hasPage }
    /// What the bar takes from the top of the card: its height, or nothing while it floats or is hidden.
    var barInset: CGFloat { showToolbar && !toolbarIsFloating ? toolbarHeight : 0 }
    /// What this pane's header override banner (or collapsed strip) takes from the top of its card for a given size.
    func headerBannerHeight(forCardSize size: NSSize, topBarInset: CGFloat) -> CGFloat {
        guard headerBannerSummary != nil, hasPage, tabID != ShellView.noTabID else { return 0 }
        let available = max(0, size.height - topBarInset - bottomBarHeight)
        if !headerBannerDismissed, size.width >= 120, available >= HeaderOverrideBannerView.height + 40 {
            return HeaderOverrideBannerView.height
        }
        if headerBannerDismissed, size.width >= 120, available >= HeaderOverrideStripView.height + 40 {
            return HeaderOverrideStripView.height
        }
        return 0
    }
    var headerBannerInset: CGFloat { headerBannerHeight(forCardSize: bounds.size, topBarInset: barInset) }

    func updateHeaderOverrideBanner(summary: BrowserHeaders.BannerSummary?, dismissed: Bool) {
        let oldInset = headerBannerInset
        let changed = (headerBannerSummary != summary) || (headerBannerDismissed != dismissed)
        headerBannerSummary = summary
        headerBannerDismissed = dismissed
        if let summary {
            headerBannerView.configure(with: summary)
            headerStripView.configure(with: summary)
        }
        if changed || headerBannerInset != oldInset {
            needsLayout = true
            onToolbarHeightChange?()
            layoutSubtreeIfNeeded()
        }
    }
    /// A line under the floating bar, which has the page behind it instead of an edge of its own.
    private let floatingEdge = NSView()
    var toolbarHeight: CGFloat = CraMetrics.toolbarHeight {
        didSet { if toolbarHeight != oldValue { needsLayout = true; onToolbarHeightChange?() } }
    }
    /// The shell lays the page windows out again when the bar's height changes.
    var onToolbarHeightChange: (() -> Void)?
    /// Arc's Zap shelf (BoostZap): a bar under the page, which ends above it.
    var bottomBar: NSView? {
        didSet {
            guard bottomBar !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let bottomBar { addSubview(bottomBar) }
            needsLayout = true
            onToolbarHeightChange?()
        }
    }
    var bottomBarHeight: CGFloat { bottomBar == nil ? 0 : CGFloat(BoostZap.shelfHeight) }
    /// Reader over the page (#1202, ReaderOverlayView): the page area's frame, under the bar. The tab's, so a card that
    /// moves to another tab or a split leaves it to the card that shows that tab now.
    var reader: NSView? {
        didSet {
            guard reader !== oldValue else { return }
            if let oldValue, oldValue.superview === self { oldValue.removeFromSuperview() }
            if let reader { addSubview(reader, positioned: .above, relativeTo: infoBarStrip) }
            needsLayout = true
        }
    }
    /// Arc's developer bar (PaneToolbarView): its colour behind the bar, and its 40 pt height.
    var developerBar: NSColor? {
        didSet {
            guard developerBar != oldValue else { return }
            toolbarHeight = developerBar == nil ? CraMetrics.toolbarHeight : CraMetrics.developerToolbarHeight
            refreshBackground()
        }
    }
    var cornerRadius: CGFloat = CraMetrics.contentCornerRadius {
        didSet {
            layer?.cornerRadius = cornerRadius
            ring.layer?.cornerRadius = cornerRadius
            needsLayout = true
            syncShadow()
            applyCornerRadii()
        }
    }
    /// The card's corners one by one where the window's differ (macOS 27, a window by a rounded screen corner, #1819):
    /// the corner there stays concentric with the window's. nil up to macOS 26, where `cornerRadius` is every corner.
    var cornerRadii: WindowCorners? {
        didSet { if cornerRadii != oldValue { applyCornerRadii(); syncShadow() } }
    }
    /// The corners its shadow and glow follow: nil for one radius.
    private var shadowRadii: WindowCorners? { cornerRadii.flatMap { $0.isUniform ? nil : $0 } }

    private func applyCornerRadii() {
        guard let layer, cornerRadii != nil || LayerCorners.hasMask(layer) else { return }
        LayerCorners.apply(layer, radii: cornerRadii ?? WindowCorners(uniform: Double(cornerRadius)), flipped: isFlipped)
    }
    /// The page's fill as the window's blur sees it (#1402): its frame in this card, a corner radius at least the card's
    /// (the fill sits inside the card's round), and whether it hides what is behind it. A card without a page, a page of
    /// Cra's own that lets the backdrop through (an Easel), a hidden or fading fill: not opaque.
    var backdropCover: BackdropCutout.Fill {
        let fill = pageBackground.layer
        let opaque = hasPage && !pageBackground.isHidden && pageBackground.alphaValue == 1 && alphaValue == 1
            && (fill?.opacity ?? 0) == 1 && (fill?.backgroundColor?.alpha ?? 0) >= 1
        return .init(frame: pageBackground.frame, cornerRadius: Double(max(cornerRadius, fill?.cornerRadius ?? 0)), opaque: opaque)
    }
    /// Told when the fill's colour or frame changes, so the window's blur follows it at once.
    var onBackdropCoverChange: (() -> Void)?

    /// The home page in this card (a window with no tab, or a lone New Tab): the card takes the empty window's veil
    /// and the page lies over the page area, under the toolbar (CraCore HomePage).
    var homeView: NSView? {
        didSet {
            guard homeView !== oldValue else { return }
            if oldValue?.superview === self { oldValue?.removeFromSuperview() }
            if let homeView { addSubview(homeView, positioned: .above, relativeTo: webArea) }
            refreshBackground()
            needsLayout = true
        }
    }
    /// Whether a card with no page is drawn light: Arc's appearance (the space's Light or Dark, macOS on Auto), as
    /// the empty card's veil follows it (#669).
    var emptyCardIsLight: Bool {
        IncognitoLook.cardLight(ground.appearance, systemDark: SystemAppearance.shared.isDark,
                                forcedDark: SystemAppearance.shared.forcedDark, incognito: incognito)
    }
    /// A card in an Incognito window: with no page it stays dark under View ▸ Appearance ▸ Light, as Arc's (#1702).
    var incognito = false {
        didSet { if incognito != oldValue { refreshBackground() } }
    }
    /// The dark veil the home page's card takes with New Tab ▸ Home Page on a dark appearance (CraCore
    /// HomePage.dimsCard): how much #121212 lies over the space's colour. Nil keeps Arc's empty card.
    var homeDim: Double? { didSet { if homeDim != oldValue { refreshBackground() } } }
    private var dimsHome: Bool { homeView != nil && homeDim != nil }
    /// White page card, or Arc's tinted translucent empty pane.
    var hasPage = true { didSet { refreshBackground(); syncShadow(); if floatsToolbar, hasPage != oldValue { needsLayout = true } } }
    var isDark = false { didSet { refreshBackground() } }
    /// The space's Auto, Light or Dark and how light its colours are: what Arc's card with no tab follows (#669).
    var ground: (appearance: String, lightness: Double) = ("auto", 0.5) {
        didSet {
            guard ground != oldValue else { return }
            // A Space shown another way (a click, a shortcut, after a swipe that went on into the Library) owns
            // the card again: a held swipe's veil doesn't outlive it, and a running settle retargets to its tint.
            swipedNoTabVeil = nil
            refreshNoTabGround()
        }
    }
    private var swipedNoTabVeil: CGFloat?
    private static let veilSettleKey = "spaceVeilSettle"

    static func noTabVeil(for ground: (appearance: String, lightness: Double), incognito: Bool) -> CGFloat {
        CGFloat(CardVeil.noTabCard(light: IncognitoLook.cardLight(ground.appearance,
                                                                 systemDark: SystemAppearance.shared.isDark,
                                                                 forcedDark: SystemAppearance.shared.forcedDark,
                                                                 incognito: incognito),
                                  groundLightness: ground.lightness))
    }

    /// The empty card rides the same swipe as the gradient under it, not the queued store update.
    func trackNoTabVeil(_ alpha: CGFloat) {
        guard swipedNoTabVeil != alpha else { return }
        layer?.removeAnimation(forKey: Self.veilSettleKey)
        swipedNoTabVeil = alpha
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setCardVeil(alpha)
        CATransaction.commit()
    }

    func settleNoTabVeil(to ground: (appearance: String, lightness: Double), velocity: Double) {
        guard let last = swipedNoTabVeil else { return }
        let target = Self.noTabVeil(for: ground, incognito: incognito)
        // Update the ground while the swipe still owns the visible veil. The later window refresh
        // sees this same ground, so it cannot change the brightness a second time.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.ground = ground
        swipedNoTabVeil = nil
        setCardVeil(target)
        animateNoTabVeil(from: last, to: target, velocity: velocity)
        CATransaction.commit()
    }

    /// A keyboard or dock switch can land another Space before the swipe's spring has finished.
    /// Retarget from what's on screen, rather than finishing at the old tint and then jumping.
    private func refreshNoTabGround() {
        guard tabID == ShellView.noTabID, !hasPage, swipedNoTabVeil == nil,
              let layer, let spring = layer.animation(forKey: Self.veilSettleKey) as? CASpringAnimation,
              let oldTarget = Self.veilAlpha(spring.toValue),
              let start = Self.veilAlpha(spring.fromValue) else {
            refreshBackground()
            return
        }
        let target = Self.noTabVeil(for: ground, incognito: incognito)
        let shown = layer.presentation()?.backgroundColor?.alpha ?? start
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refreshBackground()
        if target != oldTarget { animateNoTabVeil(from: shown, to: target, velocity: 0) }
        CATransaction.commit()
    }

    private func animateNoTabVeil(from: CGFloat, to: CGFloat, velocity: Double) {
        layer?.removeAnimation(forKey: Self.veilSettleKey)
        // The dimmed home card keeps its own veil through a swipe: a white spring would flash over it.
        guard from != to, !dimsHome else { return }
        let spring = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
        spring.keyPath = "backgroundColor"
        spring.fromValue = NSColor(white: 1, alpha: from).cgColor
        spring.toValue = NSColor(white: 1, alpha: to).cgColor
        spring.initialVelocity = velocity
        spring.duration = spring.settlingDuration
        layer?.add(spring, forKey: Self.veilSettleKey)
    }

    private static func veilAlpha(_ value: Any?) -> CGFloat? {
        guard let value, CFGetTypeID(value as CFTypeRef) == CGColor.typeID else { return nil }
        return (value as! CGColor).alpha
    }

    var debugVeilSettle: String? {
        guard let spring = layer?.animation(forKey: Self.veilSettleKey) as? CASpringAnimation,
              let from = Self.veilAlpha(spring.fromValue), let to = Self.veilAlpha(spring.toValue) else { return nil }
        return String(format: "%.3f to %.3f", from, to)
    }

    private func setCardVeil(_ alpha: CGFloat) {
        if !hasPage, dimsHome, let homeDim {
            let ink = CGFloat(HomePage.dimmedCard.ink)
            layer?.backgroundColor = NSColor(srgbRed: ink, green: ink, blue: ink, alpha: CGFloat(homeDim)).cgColor
            return
        }
        layer?.backgroundColor = hasPage ? NSColor.clear.cgColor : NSColor(white: 1, alpha: alpha).cgColor
    }

    /// The page's own background ("#RRGGBB"; Arc's canvas until it reports one). The page window
    /// trails the card by a frame or more while the window is resized quickly, and a page that is
    /// loading has not painted yet; in those gaps the page area must look like the page, not
    /// like a white card.
    var pageColor: String? { didSet { refreshBackground() } }
    /// The canvas follows the appearance pages get (the app's), not the space theme's.
    private var appearanceObservation: NSKeyValueObservation?
    /// The toolbar's colour (ToolbarColor: the page's, else the tab's last, else white). A white backing
    /// under a dark bar shows through the bar's anti-aliased left edge as a 1px light line.
    var toolbarColor: String? { didSet { refreshBackground() } }
    /// While a pane is being dragged open/closed its page keeps its last size.
    var frozenWebBounds: NSRect? { didSet { if frozenWebBounds == nil { frozenPageInWindow = nil } } }
    /// The page's final frame in the window while the sidebar slides. Cleared with `frozenWebBounds`.
    var frozenPageInWindow: NSRect?
    /// Where the page goes inside its area while the engine's DevTools frontend fills it (EmbeddedDevTools).
    var devToolsPlaceholder: DevToolsPlaceholder? { didSet { if oldValue != devToolsPlaceholder { needsLayout = true } } }
    var pageBounds: NSRect {
        if let f = frozenPageInWindow, window != nil { return webArea.convert(f, from: nil) }
        return frozenWebBounds ?? webArea.bounds
    }
    /// The page is on screen in another window: Arc keeps the tab selected here and shows its
    /// snapshot dimmed over the window's backdrop (PageElsewhere.look, #2290) until this window is used again.
    var elsewhereSnapshot: NSImage? {
        didSet {
            guard elsewhereSnapshot !== oldValue else { return }
            refreshElsewhereLook()
        }
    }
    /// The page's whole viewport at full size, taken from the window that has it (BrowserManager.captureViewport):
    /// Arc's dimmed snapshot is sharp. Until it comes, the thumbnail stands in.
    var elsewhereViewport: NSImage? {
        didSet {
            guard elsewhereViewport !== oldValue else { return }
            refreshElsewhereLook()
        }
    }
    /// The window asked for `elsewhereViewport` while this card shows the page elsewhere.
    var elsewhereViewportRequested = false
    var showsElsewhere = false {
        didSet {
            elsewhereView.isHidden = !showsElsewhere && videoAway == nil
            guard showsElsewhere != oldValue else { return }
            if !showsElsewhere { elsewhereViewport = nil; elsewhereViewportRequested = false }
            refreshBackground()
        }
    }
    private let elsewhereView = PagePlace()
    /// The look the snapshot has now: Arc's dimmed one, or the blurred one under a full-screen video's card.
    private var elsewhereLook: PageElsewhere.Look { PageElsewhere.look(videoAway: videoAway != nil) }
    /// The window's backdrop shows through the dimmed snapshot: the page's fill and bar step aside.
    private var elsewhereShowsBackdrop: Bool { showsElsewhere && elsewhereLook.backdropShows }

    private func refreshElsewhereLook() {
        let look = elsewhereLook
        elsewhereView.layer?.contents = look.blurs ? elsewhereSnapshot.flatMap(Self.blurred)
            : (elsewhereViewport ?? elsewhereSnapshot).flatMap(Self.sharp)
        elsewhereView.layer?.opacity = Float(look.snapshotOpacity)
        refreshBackground()
    }

    /// Scenarios (#2290): how the snapshot of a page another window has is drawn, "-" while the page is here.
    var debugElsewhereLook: String {
        guard showsElsewhere, !elsewhereView.isHidden else { return "-" }
        let fill = pageBackground.layer?.backgroundColor?.alpha ?? 0
        return String(format: "opacity=%.2f blur=%d fill=%.2f bar=%.2f snapshot=%d full=%d", elsewhereView.layer?.opacity ?? 0,
                      elsewhereLook.blurs ? 1 : 0, fill, toolbarHost.alphaValue, elsewhereView.layer?.contents == nil ? 0 : 1,
                      elsewhereViewport == nil || elsewhereLook.blurs ? 0 : 1)
    }
    /// Settings ▸ Advanced ▸ "Full-screen videos in their own Space": the tab's page is full screen on a Space of its
    /// own. The card shows its blurred snapshot, as for a page in another window, and this over it (VideoSpaceStandIn).
    var videoAway: NSView? {
        didSet {
            guard videoAway !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let videoAway { addSubview(videoAway, positioned: .above, relativeTo: webArea) }
            elsewhereView.isHidden = !showsElsewhere && videoAway == nil
            refreshElsewhereLook()
            needsLayout = true
        }
    }
    /// Over the dimmed snapshot while another window has the page (ElsewhereStandIn): it says where the page is.
    var elsewhereCard: NSView? {
        didSet {
            guard elsewhereCard !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let elsewhereCard { addSubview(elsewhereCard, positioned: .above, relativeTo: webArea) }
            needsLayout = true
        }
    }
    /// Arc's ring around the focused split pane (its focusBorderLayer, GitHub #178): 2 pt in the
    /// space's shadedDark, along the card's rounded edge, over the bar and the page. nil = none.
    var focusRing: NSColor? {
        didSet {
            guard focusRing != oldValue else { return }
            ring.isHidden = focusRing == nil
            ring.layer?.borderColor = focusRing?.cgColor
        }
    }
    private let ring = FocusRingView()
    /// `cra://debug?tabSharing`: the card shows the yellow ring of a page a call shares.
    var showsSharedRing: Bool { focusRing == .systemYellow }
    /// Arc's shadow under a page card (GitHub #178): a sibling behind the card in its superview,
    /// on the card's frame and alpha. The window's card with no tab casts it too, as Arc's does (CraCore
    /// CardVeil). Off for an empty pane's card and square cards.
    private let shadowView = CardShadowView()
    var castsShadow = false { didSet { syncShadow() } }
    /// Arc's glow round the focused pane on a dark space (#1522, SplitPaneLook.glow), nil for none. Drawn under
    /// every card, so it lightens the window round this card and never the next pane's bar.
    var focusGlow: SplitPaneLook.Glow? {
        didSet {
            guard focusGlow != oldValue else { return }
            glowView?.removeFromSuperview()
            glowView = focusGlow.map { CardShadowView(look: .glow($0)) }
            if let glowView, let superview { superview.addSubview(glowView, positioned: .below, relativeTo: nil) }
            syncShadow()
        }
    }
    private var glowView: CardShadowView?
    /// `cra://debug?splitLook`: whether the card glows.
    var glows: Bool { glowView.map { !$0.isHidden && $0.superview != nil } ?? false }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let superview {
            if shadowView.superview !== superview { superview.addSubview(shadowView, positioned: .below, relativeTo: self) }
            if let glowView, glowView.superview !== superview { superview.addSubview(glowView, positioned: .below, relativeTo: nil) }
        } else {
            shadowView.removeFromSuperview()
            glowView?.removeFromSuperview()
            pageTopGrabber.removeFromSuperview()
        }
        syncShadow()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) { super.setFrameOrigin(newOrigin); syncShadow() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); syncShadow() }
    override var alphaValue: CGFloat { didSet { shadowView.alphaValue = alphaValue; glowView?.alphaValue = alphaValue } }
    override var isHidden: Bool { didSet { syncShadow() } }

    /// What the card draws behind its page, or in place of one: the white veil and its shadow.
    var backgroundReadout: String {
        let veil = layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.alphaComponent } ?? 0
        let corners = shadowView.isHidden ? nil : shadowView.cornerRadii
        return String(format: "veil=%.2f shadow=%d", veil, shadowView.isHidden ? 0 : 1)
            + (corners.map { String(format: " shadowCorners=%.0f,%.0f,%.0f,%.0f", $0.topLeft, $0.topRight, $0.bottomLeft, $0.bottomRight) } ?? "")
    }

    private func syncShadow() {
        if let glowView {
            glowView.isHidden = isHidden || superview == nil
            glowView.cornerRadius = cornerRadius
            glowView.cornerRadii = shadowRadii
            let g = frame.insetBy(dx: -glowView.look.pad, dy: -glowView.look.pad)
            if glowView.frame != g { glowView.frame = g }
        }
        let on = castsShadow && (hasPage || tabID == ShellView.noTabID) && cornerRadius > 0 && !isHidden && superview != nil
        shadowView.isHidden = !on
        guard on else { return }
        shadowView.cornerRadius = cornerRadius
        shadowView.cornerRadii = shadowRadii
        let f = frame.insetBy(dx: -CardShadowView.pad, dy: -CardShadowView.pad)
        if shadowView.frame != f { shadowView.frame = f }
    }

    /// The card shows another tab now (a tab switch with one pane before and after): the same
    /// card and toolbar follow it.
    func retarget(to id: UUID) {
        tabID = id
        PageCaptures.clearFreeze(in: webArea)
        (toolbarHost as? PaneToolbarView)?.paneTabID = id == ShellView.noTabID ? nil : id
        frozenWebBounds = nil
        videoAway = nil
        elsewhereCard = nil
        showsElsewhere = false
        elsewhereSnapshot = nil
        elsewhereViewport = nil
        needsLayout = true
    }

    init(tabID: UUID, toolbar: NSView) {
        self.tabID = tabID
        toolbarHost = toolbar
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        webArea.wantsLayer = true
        webArea.autoresizesSubviews = false
        pageBackground.wantsLayer = true
        pageBackground.layer?.cornerCurve = .continuous
        pageSides.wantsLayer = true
        toolbarBackground.wantsLayer = true
        hairline.wantsLayer = true
        hairline.isHidden = true
        floatingEdge.wantsLayer = true
        floatingEdge.isHidden = true
        elsewhereView.wantsLayer = true
        elsewhereView.layer?.contentsGravity = .resizeAspectFill
        elsewhereView.layer?.cornerCurve = .continuous
        elsewhereView.layer?.masksToBounds = true
        elsewhereView.isHidden = true
        addSubview(pageSides)
        addSubview(pageBackground)
        addSubview(elsewhereView)
        addSubview(webArea)
        addSubview(infoBarStrip)
        addSubview(toolbarBackground)
        addSubview(hairline)
        addSubview(floatingEdge)
        addSubview(toolbarHost)
        ring.isHidden = true
        ring.layer?.cornerRadius = cornerRadius
        addSubview(ring)
        refreshBackground()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refreshBackground() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The ring stays the topmost view: the shell docks DevTools into the focused card later.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if subview !== ring, ring.superview === self { addSubview(ring, positioned: .above, relativeTo: nil) }
    }

    private func refreshBackground() {
        let noTab = tabID == ShellView.noTabID || homeView != nil
        // With no tab Arc's card follows its appearance (the space's Light or Dark, macOS on Auto), not how dark the
        // theme reads: white on Light, faint on Dark, a light theme too (#669).
        let veil = noTab ? swipedNoTabVeil ?? Self.noTabVeil(for: ground, incognito: incognito)
            : CGFloat(CardVeil.white(noTab: false, dark: isDark))
        setCardVeil(veil)
        let bar = developerBar ?? toolbarColor.map { NSColor(Color(hex: $0)) } ?? .white
        // A page of Cra's own over the backdrop (an Easel) takes its veil under the toolbar too, as Arc's does.
        let veiled = pageColor == "clear" ? NSColor(white: 0, alpha: 0.5) : bar
        // A page another window has: its bar dims with the snapshot over the window's backdrop, as Arc's does (#2290).
        let dimmed = elsewhereShowsBackdrop ? veiled.withAlphaComponent(veiled.alphaComponent * CGFloat(elsewhereLook.snapshotOpacity)) : veiled
        toolbarBackground.layer?.backgroundColor = (hasPage ? dimmed : NSColor.clear).cgColor
        toolbarHost.alphaValue = elsewhereShowsBackdrop ? CGFloat(elsewhereLook.snapshotOpacity) : 1
        // "clear": a page of Cra's own that lets the window's backdrop through (an Easel, as in Arc), or the dimmed
        // snapshot of a page another window has.
        let page = pageColor == "clear" || elsewhereShowsBackdrop ? NSColor.clear
            : pageColor.map { NSColor(Color(hex: $0)) } ?? CraBrowser.pageCanvasColor
        pageBackground.layer?.backgroundColor = (hasPage ? page : NSColor.clear).cgColor
        pageSides.layer?.backgroundColor = pageBackground.layer?.backgroundColor
        refreshHairline()
        floatingEdge.layer?.backgroundColor = NSColor(white: 0, alpha: 0.14).cgColor
        onBackdropCoverChange?()
    }

    /// Slides the floating bar out over the page's top, or back out of the card.
    func setToolbarRevealed(_ revealed: Bool, animated: Bool) {
        guard toolbarRevealed != revealed else { return }
        toolbarRevealed = revealed
        guard toolbarIsFloating else { return }
        guard animated, window != nil else { needsLayout = true; layoutSubtreeIfNeeded(); return }
        let frames = barFrames()
        if revealed { toolbarHost.isHidden = false; toolbarBackground.isHidden = false; floatingEdge.isHidden = false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = revealed ? ToolbarAutoHide.revealDuration(atOnce: toolbarQuickSlide)
                                     : ToolbarAutoHide.hideDuration(atOnce: toolbarQuickSlide)
            ctx.timingFunction = CAMediaTimingFunction(name: revealed ? .easeOut : .easeIn)
            toolbarHost.animator().frame = frames.bar
            toolbarBackground.animator().frame = frames.bar
            floatingEdge.animator().frame = frames.edge
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.needsLayout = true }
        })
    }

    /// `cra://debug?paneBars`: the bar's height and how far below the card's top edge the page starts (#1829).
    var debugBarReadout: String {
        String(format: "bar=%.0f page=%.0f", toolbarInSight ? toolbarHost.frame.height : 0, bounds.height - webArea.frame.maxY)
    }

    /// Whether the bar can be seen: shown, and inside the card (not put away above it).
    var toolbarInSight: Bool { !toolbarHost.isHidden && bounds.intersects(toolbarHost.frame) }

    private func refreshHairline() {
        hairline.isHidden = developerBar != nil || tabID == ShellView.noTabID || homeView != nil || barInset == 0
        let light = hasPage ? ToolbarColor.isLight(hex: toolbarColor) : !isDark
        hairline.layer?.backgroundColor = NSColor(white: light ? 0 : 1, alpha: hasPage ? 0.05 : 0.08).cgColor
    }

    /// Where the bar and the line under it sit: at the card's top, or just above it while a
    /// floating bar is put away.
    private func barFrames() -> (bar: NSRect, edge: NSRect) {
        let b = bounds
        let th: CGFloat = showToolbar ? toolbarHeight : 0
        let away = toolbarIsFloating && !toolbarRevealed
        let y = away ? b.height + 1 : b.height - th
        return (NSRect(x: 0, y: y, width: b.width, height: th), NSRect(x: 0, y: y - 1, width: b.width, height: 1))
    }

    override func layout() {
        applyCornerRadii()
        super.layout()
        let b = bounds
        let floating = toolbarIsFloating
        // What the page gives up to the bar; a floating bar lies over the page instead.
        let th: CGFloat = barInset
        let frames = barFrames()
        // A floating bar that is put away is out of sight above the card, which clips it, and takes no
        // clicks there. It isn't hidden: Tab (with Full Keyboard Access) still reaches its buttons, and
        // the shell brings it out for the one that gets the focus (ToolbarAutoHideTracker.focus).
        toolbarHost.isHidden = !showToolbar
        toolbarHost.frame = frames.bar
        toolbarBackground.isHidden = floating && !toolbarRevealed
        toolbarBackground.frame = frames.bar
        floatingEdge.isHidden = !floating || !toolbarRevealed
        floatingEdge.frame = frames.edge
        hairline.frame = NSRect(x: 0, y: b.height - th - 1, width: b.width, height: 1)
        refreshHairline()
        let bh = bottomBarHeight
        let hh = headerBannerInset
        let bannerTop = b.height - th
        if hh > 0 && !headerBannerDismissed {
            headerBannerView.frame = NSRect(x: 0, y: bannerTop - hh, width: b.width, height: hh)
            headerBannerView.isHidden = false
            _headerStripView?.isHidden = true
        } else if hh > 0 && headerBannerDismissed {
            headerStripView.frame = NSRect(x: 0, y: bannerTop - hh, width: b.width, height: hh)
            _headerBannerView?.isHidden = true
            headerStripView.isHidden = false
        } else {
            _headerBannerView?.isHidden = true
            _headerStripView?.isHidden = true
        }
        let topInset = th + hh
        webArea.frame = NSRect(x: 0, y: bh, width: b.width, height: max(0, b.height - topInset - bh))
        homeView?.frame = webArea.frame
        bottomBar?.frame = NSRect(x: 0, y: 0, width: b.width, height: bh)
        // The page window rounds the card's corners itself. Its stand-in fill keeps 1 pt clear of
        // every rounded edge: the same radius on the inset rect stays at least 1 pt inside the
        // page's curve, so the page's edge pixels only ever blend with the gradient behind the card.
        // Between the corners it meets the card's edges (PageFill).
        let rounded = cornerRadius > 0
        let fills = PageFill.frames(page: webArea.frame, cornerRadius: cornerRadius, toolbar: topInset > 0)
        let fill = fills.round
        pageBackground.frame = fill
        pageSides.isHidden = fills.sides == nil
        pageSides.frame = fills.sides ?? .zero
        pageBackground.layer?.cornerRadius = rounded ? cornerRadius : 0
        pageBackground.layer?.maskedCorners = topInset == 0 ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                                                            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        elsewhereView.frame = fill
        videoAway?.frame = fill
        elsewhereCard?.frame = fill
        elsewhereView.layer?.cornerRadius = pageBackground.layer?.cornerRadius ?? 0
        elsewhereView.layer?.maskedCorners = pageBackground.layer?.maskedCorners ?? []
        onBackdropCoverChange?()
        let barHeight = min(infoBarStrip.height, webArea.frame.height)
        infoBarStrip.isHidden = barHeight == 0
        infoBarStrip.frame = NSRect(x: webArea.frame.minX, y: webArea.frame.maxY - barHeight, width: webArea.frame.width, height: barHeight)
        var page = pageBounds
        page.size.height = max(0, page.height - barHeight)  // the web area isn't flipped: the bars take its top
        EmbeddedDevTools.place(in: webArea, page: page, placeholder: devToolsPlaceholder)
        reader?.frame = webArea.frame
        ring.frame = b
    }

    private static let blurContext = CIContext(options: [.cacheIntermediates: false])

    /// The snapshot (the tab switcher's thumbnail of the top of the page), blurred hard enough
    /// that its low resolution doesn't show, cropped back to its own size so the edges stay opaque.
    private static func sharp(_ image: NSImage) -> CGImage? {
        image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func blurred(_ image: NSImage) -> CGImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        let radius = Double(cg.width) * 0.03
        guard let filter = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: input.clampedToExtent(), kCIInputRadiusKey: radius]),
              let output = filter.outputImage?.cropped(to: input.extent),
              let result = blurContext.createCGImage(output, from: input.extent) else { return nil }
        return result
    }
}

/// The card's page area and what stands in for its page. A press there is never a window drag, as in Arc,
/// where a card with no tab ("Search or Enter URL…") moves nothing and the window moves from the sidebar
/// and the bar (#800). A plain view says it may move the window, and the window is movable by its
/// background (#547), so the empty card dragged the window.
final class PagePlace: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
}

/// A stroke along its bounds' rounded edge (the layer's border), drawn over the card's other
/// views. One static layer: a focus change recolours or hides it, nothing redraws per frame.
final class FocusRingView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 2
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Clicks go to the bar and the page under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Arc's card shadow, fitted to its captures (Arc 1.171, light space, 2x, GitHub #178): a
/// Gaussian edge of 26 % black, 3.6 pt sigma, 0.8 pt low. Core Graphics' blur came out softer and
/// lighter than its nominal sigma (fitted on Cra's own capture), hence 31 % and a 6.5 pt blur. Drawn as a
/// stretchable image, made once per corner radius and scale, so it costs nothing per frame and
/// stretches with the card while its frame animates. The card's own area is cut out: a card
/// whose page has not painted yet shows the window behind it, not the shadow.
final class CardShadowView: NSView {
    /// A blurred edge round the card: grey `white` at `alpha` under a Core Graphics `blur`, `drop` low, reaching `pad`.
    struct Look: Hashable {
        var white: CGFloat, alpha: CGFloat, blur: CGFloat, drop: CGFloat, pad: CGFloat

        /// Arc's glow round the focused pane (SplitPaneLook.Glow). Core Graphics' blur is not a Gaussian of a fixed
        /// sigma: at the shadow's 3.6 pt it took 1.8× the sigma and 1.2× the strength (`card`), at the glow's 8 pt
        /// 2.6× and 1.6× (fitted on Cra's window capture against Arc 1.177's, dark space, 11 Dec 2026).
        static func glow(_ g: SplitPaneLook.Glow) -> Look {
            Look(white: CGFloat(g.white), alpha: CGFloat(g.alpha) * 1.82, blur: CGFloat(g.sigma) * 2.13, drop: 0,
                 pad: ceil(4 * CGFloat(g.sigma)))
        }

        /// Arc's card shadow.
        static let card = Look(white: 0, alpha: 0.31, blur: 6.5, drop: 0.8, pad: ceil(3 * 3.6 + 0.8))
    }

    /// How far the card shadow reaches past the card.
    static let pad: CGFloat = Look.card.pad
    let look: Look
    var cornerRadius: CGFloat = 0 { didSet { if cornerRadius != oldValue { refresh() } } }
    /// Its card's corners one by one (macOS 27, #1819), nil where `cornerRadius` is every corner. Without them the shadow
    /// kept the card's least corner where the card rounds more: a tight dark corner under a round one (#2275).
    var cornerRadii: WindowCorners? { didSet { if cornerRadii != oldValue { refresh() } } }
    private var corners: WindowCorners { cornerRadii ?? WindowCorners(uniform: Double(cornerRadius)) }

    init(look: Look = .card) {
        self.look = look
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resize
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refresh() }

    private func refresh() {
        let scale = window?.backingScaleFactor ?? 2
        let radii = corners
        guard let image = Self.image(look, radii: radii, scale: scale) else { layer?.contents = nil; return }
        layer?.contents = image
        layer?.contentsScale = scale
        // The middle stretches: one point between the corners on each axis.
        let side = CGFloat(image.width) / scale, mid = look.pad + Self.most(radii)
        layer?.contentsCenter = CGRect(x: mid / side, y: mid / side, width: 1 / side, height: 1 / side)
    }

    private static var cache: [String: CGImage] = [:]

    private static func most(_ r: WindowCorners) -> CGFloat {
        CGFloat(max(r.topLeft, r.topRight, r.bottomLeft, r.bottomRight, 0))
    }

    private static func image(_ look: Look, radii: WindowCorners, scale: CGFloat) -> CGImage? {
        let key = "\(look)/\(radii.topLeft),\(radii.topRight),\(radii.bottomLeft),\(radii.bottomRight)@\(scale)"
        let pad = look.pad
        if let hit = cache[key] { return hit }
        // The card is the middle (2·radius + 1 pt square, the roundest corner's), the shadow pad around it.
        let radius = most(radii)
        let card = 2 * radius + 1, side = card + 2 * pad
        let px = Int(ceil(side * scale))
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: pad, y: pad, width: card, height: card)
        let path = radii.isUniform ? CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            : LayerCorners.path(rect, radii: radii, flipped: false)
        // The blurred rect: Core Graphics' shadow of a shape drawn far off the canvas, so only its
        // shadow lands.
        let far: CGFloat = 10_000
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: far * scale, height: -look.drop * scale), blur: look.blur * scale,
                      color: NSColor(white: look.white, alpha: look.alpha).cgColor)
        ctx.translateBy(x: -far, y: 0)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        // Cut the card out.
        ctx.setBlendMode(.clear)
        ctx.addPath(path)
        ctx.fillPath()
        let image = ctx.makeImage()
        cache[key] = image
        return image
    }
}
