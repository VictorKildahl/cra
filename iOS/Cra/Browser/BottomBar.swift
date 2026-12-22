import CraCore
import UIKit

/// The bar under a page: the tab stack, the pill that opens search, and the menu button.
/// Frames come from `MobileBottomBar`; this view covers the whole screen width and is as tall
/// as the bar plus the bottom safe area.
final class BottomBar: UIView {
    let tabsButton = TabStackButton()
    /// The plus keeps one size in the page's bar and the tab row's: only the row's Spaces and
    /// Settings shrink, so the new tab button does not grow as the row opens.
    let pill = BarButton(symbol: "plus", pointSize: 20, weight: .semibold)
    let menuButton = BarButton(symbol: "chevron.up", pointSize: 16, weight: .semibold)
    /// In the tab switcher the tab stack gives way to Spaces, and the menu to Settings.
    // Over the tab row (IMG_1896): the monitor 19 pt wide, the plus 16.3 pt (drawn 4 pt larger
    // since), and the gear is the spoked one, 18 pt across.
    let spacesButton = BarButton(symbol: "desktopcomputer", pointSize: 16, weight: .semibold)
    let settingsButton = BarButton(symbol: "gear", pointSize: 17, weight: .medium)

    enum Mode { case page, tabs }
    /// How far the side buttons keep in from the edges (`MobileBottomBar.sideInsets`): the closed
    /// Duo's camera column, on its side.
    var sides: (left: CGFloat, right: CGFloat) = (0, 0) {
        didSet { if sides != oldValue { setNeedsLayout() } }
    }
    /// On the iPhone Duo the bar is a rail beside the status column (`MobileSideRail`, #1682): these are its frames in
    /// its superview, the rail's own being this view's. The buttons stand upright in it, the pill on its end.
    var railFrames: MobileSideRail.Frames? {
        didSet { if railFrames != oldValue { setNeedsLayout() } }
    }
    var mode: Mode = .page { didSet { if mode != oldValue { applyMode() } } }
    /// Over the empty home screen's dots: no slab, the buttons float as they do over the tab row.
    var overBackdrop = false {
        didSet { if overBackdrop != oldValue { applyMode() } }
    }
    /// The bar's material (`MobileBottomBar.material`). Its hairline and incognito's black lie in
    /// it, so they take its frame, its rounded top and its opacity: where the bar has no slab (the
    /// home, the tab row), neither do they.
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private var material = MobileBottomBar.Material.page
    private let hairline = UIView()
    /// Near-black over the material in incognito, as no material is that dark.
    private let incognitoTint = UIView()
    /// The drawer's haze over the material (`MobileNewTabDrawer.haze`, `Palette.drawerHaze`).
    private let drawerHaze = UIView()
    /// The drawer's hairline edge (`Palette.drawerEdge`).
    private let drawerEdge = UIView()
    /// The white ring Arc Search draws round the menu button while its blocker tip points at it.
    private let menuRing = UIView()
    /// Whether the slab was last hidden for the tab row or the home screen, rather than faded by
    /// the search sheet: coming back from those, it has to appear whole.
    private var wasFloating = false
    var ringsMenu = false {
        didSet { applyFade() }
    }

    /// How far the new tab drawer's top edge has risen above the bar, in points. The tabs and menu
    /// buttons ride that edge and leave; the material and its colour carry it up too.
    var drawerRise: CGFloat = 0 {
        didSet {
            guard drawerRise != oldValue else { return }
            setNeedsLayout()
            applyFade()
        }
    }

    /// A finger holds what has grown out of the bar (the page menu dragged down): the tabs and menu
    /// buttons stay away however low it comes, and come back only once it is let go (asked for on
    /// 30 Nov 2026).
    var drawerHeld = false {
        didSet { if drawerHeld != oldValue { applyFade() } }
    }

    /// 1 with the drawer's material and edge in, 0 with the bar's own.
    var drawerAppearance: CGFloat = 0 {
        didSet { if drawerAppearance != oldValue { applyDrawer() } }
    }

    /// 0 at the bar, 1 with the drawer fully open. Its top corners reach the sheet's radius only at 1.
    var drawerOpenness: CGFloat = 0 {
        didSet {
            guard drawerOpenness != oldValue else { return }
            setNeedsLayout()
            // Set inside the close's own animation, so a let-go drawer's material goes down with it.
            if drawerLetGo { blur.alpha = slabAlpha }
        }
    }

    /// The drawer has been let go and is on its way back into the bar: over the home or the tab
    /// row it takes the bar's material down with it (`MobileNewTabDrawer.materialOpacity`).
    var drawerLetGo = false {
        didSet { if drawerLetGo != oldValue { applyDrawer() } }
    }

    /// The drawer is on screen, from the first touch until it has sunk back. The bar's own hairline
    /// stays hidden the whole time: the material's top edge is the drawer's, not the bar's.
    var drawerActive = false {
        didSet {
            guard drawerActive != oldValue else { return }
            applyAppearance()
            applyFade()
            // Gone, the drawer hands the material back to the bar. A let-go drawer has already taken
            // it down over the home or the tab row; this only catches a close that never let go.
            guard !drawerActive else { return }
            // A drawer that kept its own colour on the way down over the tab row
            // (`MobileNewTabDrawer.keepsDrawerMaterial`) hands the bar's back, with nothing left
            // showing; the slab's own opacity fades below.
            UIView.performWithoutAnimation { applyDrawerColour() }
            UIView.animate(withDuration: MobileNewTabDrawer.materialFade, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.blur.alpha = self.slabAlpha
            }
        }
    }

    /// The bar carries an incognito tab or search: its slab and drawer are dark.
    var isIncognito = false {
        didSet {
            guard isIncognito != oldValue else { return }
            applyPageChrome()
            // Incognito's black is opaque: the look under it changes only while it covers the bar, so the bar and its
            // drawer fade between their own colour and the black rather than jumping (asked for on 30 Nov 2026).
            if isIncognito {
                fadeIncognitoTint { [weak self] in
                    if let self, isIncognito { applyIncognitoLook() }
                }
            } else {
                applyIncognitoLook()
                fadeIncognitoTint()
            }
        }
    }
    /// The bar's material, haze and appearance are incognito's: they follow `isIncognito` once its black covers them.
    private var looksIncognito = false
    /// How much of incognito's black covered the bar when its look last swapped under it, for the drawer's trace.
    private(set) var incognitoSwapCover: CGFloat = -1
    /// Called when the look has swapped, so the drawer's trace can follow.
    var onIncognitoLookSwap: (() -> Void)?

    /// Swaps the material only when the bar's state calls for another one. Inside an animation
    /// block the swap crossfades.
    private func applyMaterial() {
        let drawerShowing = drawerAppearance > 0 || keepsDrawerMaterial
        let wanted = MobileBottomBar.material(drawerShowing: drawerShowing, pageIsLight: pageIsLight,
                                              incognito: looksIncognito, darkMode: traitCollection.userInterfaceStyle == .dark)
        guard wanted != material else { return }
        material = wanted
        blur.effect = UIBlurEffect(style: wanted.style)
    }

    /// Over the home or the tab row, the drawer's material and colour leave with it
    /// (`MobileNewTabDrawer.keepsDrawerMaterial`).
    private var keepsDrawerMaterial: Bool {
        MobileNewTabDrawer.keepsDrawerMaterial(floats: mode == .tabs || overBackdrop, active: drawerActive)
    }

    /// The next return from floating leaves the slab out, for `fadeSlabIn` to bring in, rather
    /// than bringing it back whole: a card picked in the tab row growing into its page.
    var slabFadesIn = false

    /// Fades the slab in over `duration`, eased in, on its own clock rather than the grow's spring
    /// (`MobileTabCarousel.slabFade`).
    func fadeSlabIn(over duration: TimeInterval) {
        slabFadesIn = false
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseIn, .allowUserInteraction]) {
            self.blur.alpha = self.slabAlpha
        }
    }

    /// For the new tab drawer's UI test: the bar material's own opacity behind the drawer.
    var materialAlpha: CGFloat { blur.alpha }

    /// For the tab row's UI test: whether the last light or dark swap crossfaded.
    private(set) var materialFaded = false

    /// For the tab row's UI test: whether the slab's opacity is animating in.
    var slabFading: Bool { blur.layer.animation(forKey: "opacity") != nil }

    /// Whether the page's status bar text is dark, meaning a light page: the bar takes a light
    /// material then, crossfaded so switching tabs is smooth.
    var pageIsLight = false {
        didSet {
            guard pageIsLight != oldValue else { return }
            // With no slab showing (over the tab row or the home) there is nothing to crossfade:
            // the slab comes back already in the page's material.
            materialFaded = !wasFloating
            if wasFloating {
                UIView.performWithoutAnimation { applyMaterial() }
            } else {
                UIView.animate(withDuration: MobileBottomBar.materialFade, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
                    self.applyMaterial()
                }
            }
            applyPageChrome()
        }
    }

    /// The material's own visibility: the bar's slab, or the drawer's while it is out.
    private var slabAlpha: CGFloat {
        let floats = mode == .tabs || overBackdrop
        guard drawerActive else { return floats ? 0 : controlsVisibility }
        return MobileNewTabDrawer.materialOpacity(floats: floats, letGo: drawerLetGo, openness: drawerOpenness)
    }

    /// 1 with every control showing; 0 while the search sheet is open and only the pill's place
    /// is kept (the sheet's field stands in for it).
    var controlsVisibility: CGFloat = 1 {
        didSet { if controlsVisibility != oldValue { applyMode() } }
    }

    /// 0 with the bar open, 1 with it closed away along the safe area. Its controls fade out with
    /// it and stop taking touches, so the strip it leaves is only the way back.
    var collapseProgress: CGFloat = 0 {
        didSet {
            guard collapseProgress != oldValue else { return }
            // Set on every frame of the bar's slide: only the fade changes.
            applyFade()
        }
    }

    /// 1 while the pill is the page's, 0 while the search sheet's field stands in for it.
    var pillVisibility: CGFloat = 1 {
        didSet {
            if pillVisibility <= 0.001 { pillRevealing = false }
            applyFade()
        }
    }

    /// The pill is fading in as the sheet leaves; `applyFade` must leave its alpha to that animation.
    private var pillRevealing = false

    /// Fades the plus back in as the address field closes, instead of letting it appear at full once
    /// the sheet is gone.
    func revealPill(over duration: TimeInterval) {
        pillRevealing = true
        pillVisibility = 1
        pill.alpha = 0
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.pill.alpha = 1
        } completion: { _ in
            self.pillRevealing = false
        }
    }

    /// Under the rail's material (#1682): the page's colour, as the bar has the page under it (`MobileSideRail.baseFill`).
    private let railBase = UIView()
    var railBaseColour: UIColor? {
        didSet { railBase.backgroundColor = railBaseColour }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        railBase.isUserInteractionEnabled = false
        railBase.isHidden = true
        addSubview(railBase)
        addSubview(blur)
        // The material rounds its top corners as the drawer rises; the strip along the bottom
        // stays square, as the bar always has.
        configureDrawerSurface(blur)
        hairline.backgroundColor = Palette.barEdge
        // The drawer's haze, the bar's hairline, then incognito's black, inside the material.
        for (tint, colour) in [(drawerHaze, Palette.drawerHaze), (incognitoTint, Palette.incognitoBar)] {
            tint.backgroundColor = colour
            tint.alpha = 0
            tint.frame = blur.contentView.bounds
            tint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        [drawerHaze, hairline, incognitoTint].forEach(blur.contentView.addSubview)
        // The drawer's own hairline (`applyEdgeColour`).
        drawerEdge.isUserInteractionEnabled = false
        drawerEdge.backgroundColor = .clear
        drawerEdge.alpha = 0
        applyEdgeColour()
        addSubview(drawerEdge)
        configureDrawerSurface(drawerEdge)
        tabsButton.accessibilityIdentifier = "bar-tabs"
        tabsButton.accessibilityLabel = L10n.tr("Tabs")
        pill.accessibilityIdentifier = "bar-search"
        pill.accessibilityLabel = L10n.tr("New tab")
        menuButton.accessibilityIdentifier = "bar-menu"
        menuButton.accessibilityLabel = L10n.tr("Menu")
        spacesButton.accessibilityIdentifier = "bar-spaces"
        spacesButton.accessibilityLabel = L10n.tr("Spaces")
        settingsButton.accessibilityIdentifier = "bar-settings"
        settingsButton.accessibilityLabel = L10n.tr("Settings")
        // The buttons keep one centre; the right side button's glyph reads a point high in its
        // circle, and its blocker ring stays on the button.
        menuButton.glyphRise = 1
        settingsButton.glyphRise = 1
        spacesButton.chrome = .switcherRound
        settingsButton.chrome = .switcherRound
        [tabsButton, spacesButton, pill, menuButton, settingsButton].forEach(addSubview)
        menuRing.isUserInteractionEnabled = false
        menuRing.layer.borderColor = UIColor.white.cgColor
        menuRing.layer.borderWidth = 3
        menuRing.alpha = 0
        menuRing.accessibilityIdentifier = "bar-menu-ring"
        addSubview(menuRing)
        applyMode()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (bar: BottomBar, _) in
            bar.applyPageChrome()
            bar.applyDrawer()
            bar.applyEdgeColour()
        }
    }

    /// The drawer edge's border is a layer colour, resolved for the bar's appearance; one pixel, as in jefvel's
    /// screenshots (30 Nov 2026).
    private func applyEdgeColour() {
        drawerEdge.layer.borderColor = Palette.drawerEdge.resolvedColor(with: traitCollection).cgColor
        drawerEdge.layer.borderWidth = 1 / max(1, traitCollection.displayScale)
    }

    /// The controls' opacity, faded as the bar slides away, and whether they take touches. The
    /// only part of the bar's look that its slide changes.
    private func applyFade() {
        let visible = controlsVisibility
        let fade = 1 - collapseProgress
        // The drawer's own fade is the whole story while it is out; `visible` covers the address
        // editor, where the sheet is not the bar and the bar's controls still leave with it.
        let sideVisible = drawerActive ? (drawerHeld ? 0 : MobileNewTabDrawer.controlsOpacity(reach: drawerRise)) : visible
        let tabs = mode == .tabs
        tabsButton.alpha = (tabs ? 0 : sideVisible) * fade
        menuButton.alpha = (tabs ? 0 : sideVisible) * fade
        spacesButton.alpha = (tabs ? sideVisible : 0) * fade
        settingsButton.alpha = (tabs ? sideVisible : 0) * fade
        // The pill has its own visibility: it is the search field's starting point, and the field
        // stands in for it while the sheet is open. While it fades back in, leave the animation to it.
        if !pillRevealing { pill.alpha = pillVisibility * fade }
        menuRing.alpha = (ringsMenu ? 1 : 0) * fade * (drawerActive ? sideVisible : 1)
        // The hairline belongs to the bar's own slab: under the drawer there is no edge to draw.
        hairline.alpha = drawerActive ? 0 : 1
        // Faded or away, the controls take no touches: the strip along the safe area is the way
        // back, not a half-faded button. The side buttons also let go as soon as the drawer starts
        // to rise: they are on their way out, and the drag owns the finger.
        let live = visible > 0.01 && collapseProgress < 0.01
        let sideLive = live && drawerRise <= 0.01 && !drawerHeld
        [tabsButton, menuButton, spacesButton, settingsButton].forEach { $0.isUserInteractionEnabled = sideLive }
        pill.isUserInteractionEnabled = live
    }

    /// The drawer's material and edge once it shows. Over the home or the switcher the bar has no
    /// slab of its own; the drawer brings the material back with it.
    private func applyDrawer() {
        applyAppearance()
        applyDrawerColour()
        drawerEdge.alpha = drawerAppearance
        blur.alpha = slabAlpha
        setNeedsLayout()
    }

    /// The drawer's colour is its haze over a thin material: kept whole while a let-go drawer
    /// takes the material down over the tab row, or the card behind shows through it light.
    private func applyDrawerColour() {
        applyMaterial()
        drawerHaze.alpha = (keepsDrawerMaterial ? 1 : drawerAppearance) * MobileNewTabDrawer.haze(
            darkMode: traitCollection.userInterfaceStyle == .dark, incognito: looksIncognito, overTabRow: mode == .tabs)
    }

    /// Incognito's black fades in and out over the material; `then` runs once it is in.
    private func fadeIncognitoTint(then: (() -> Void)? = nil) {
        let alpha: CGFloat = isIncognito ? 1 : 0
        UIView.animate(withDuration: MobileSearchMotion.incognitoCloseFade, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
            self.incognitoTint.alpha = alpha
        } completion: { finished in
            if finished { then?() }
        }
    }

    /// Swaps the material, haze and appearance under incognito's black for `isIncognito`'s.
    private func applyIncognitoLook() {
        incognitoSwapCover = CGFloat(incognitoTint.layer.presentation()?.opacity ?? Float(incognitoTint.alpha))
        looksIncognito = isIncognito
        applyAppearance()
        applyDrawer()
        onIncognitoLookSwap?()
    }

    private func applyAppearance() {
        let dark = MobileBottomBar.darkAppearance(incognito: looksIncognito, floats: mode == .tabs,
                                                  drawerShowing: drawerAppearance > 0 || keepsDrawerMaterial)
        overrideUserInterfaceStyle = dark ? .dark : .unspecified
    }

    /// The pill's ink and glass follow the page's bar: dark grey over a light page, the app's own
    /// pair over a dark one; incognito's dark bar takes the latter too.
    private func applyPageChrome() {
        let tabs = mode == .tabs
        // The bar's own pill and menu button keep the bar's chrome while they ride the drawer out;
        // the sheet's plus is the one that turns with the drawer's colour.
        let light = MobileBottomBar.lightChrome(darkMode: traitCollection.userInterfaceStyle == .dark,
                                                pageIsLight: pageIsLight, incognito: isIncognito,
                                                floats: tabs || overBackdrop, overDrawer: false)
        let onBar: BarButton.Chrome = overBackdrop ? .home : light ? .lightBar : .bar
        pill.chrome = tabs ? .switcherPill : onBar
        // The menu button sits on the same bar and follows it.
        menuButton.chrome = onBar
    }

    /// Shows the page's controls or the tab switcher's, faded as the bar slides away. Animates
    /// inside an animation block.
    private func applyMode() {
        applyAppearance()
        applyFade()
        let tabs = mode == .tabs
        // Over the switcher the bar has no slab of its own: the buttons float on the backdrop,
        // tinted with its lavender (Arc Search: pill #dfddf2, circles #f0effd on #fcfafd). The
        // empty home screen's bar floats the same way. The blur goes with the bar, not the fade:
        // its strip is all that is left of the bar when it is closed.
        let floats = tabs || overBackdrop
        // The drawer brings the bar's material with it and keeps it for as long as it is out, even
        // over the home's dots or the switcher, and while its colour fades back on the way down.
        let slabAlpha = self.slabAlpha
        if wasFloating, !floats {
            // The slab comes back with the page, whole: animating its opacity up from the row's
            // no-slab state with the close's spring leaves the material see-through for its
            // length. A card picked in the tab row fades it in on its own instead (`fadeSlabIn`).
            blur.layer.removeAnimation(forKey: "opacity")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            blur.layer.opacity = slabFadesIn ? 0 : Float(slabAlpha)
            CATransaction.commit()
        } else {
            blur.alpha = slabAlpha
        }
        wasFloating = floats
        applyPageChrome()
        let small = CGAffineTransform(scaleX: 0.6, y: 0.6)
        tabsButton.transform = tabs ? small : .identity
        menuButton.transform = tabs ? small : .identity
        spacesButton.transform = tabs ? .identity : small
        settingsButton.transform = tabs ? .identity : small
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The pill's frame in this view, for the search field to grow out of.
    var pillFrame: CGRect { pill.frame }

    /// The layers that carry the bar and its drawer: they all reach the drawer's top edge and
    /// round its two top corners with it, leaving the bottom strip square.
    private func configureDrawerSurface(_ surface: UIView) {
        surface.clipsToBounds = true
        surface.layer.cornerCurve = .continuous
        surface.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        railBase.isHidden = railFrames == nil
        if let railFrames { return layOutRail(railFrames) }
        // The bar's material and colour reach as far up as the new tab drawer has. The strip at
        // the screen's bottom stays where it was; only the top edge moves.
        let rise = max(0, drawerRise)
        let radius = MobileNewTabDrawer.cornerRadius(openness: drawerOpenness)
        let drawer = CGRect(x: 0, y: -rise, width: bounds.width, height: bounds.height + rise)
        for surface in [blur, drawerEdge] as [UIView] {
            surface.frame = drawer
            surface.layer.cornerRadius = radius
        }
        // The hairline stays on the bar's own top edge, not the drawer's, and fades out under the
        // drawer's colour.
        hairline.frame = CGRect(x: 0, y: rise, width: bounds.width, height: 1 / UIScreen.main.scale)
        // The bar's frames are worked out for a view that ends at the screen's bottom edge.
        // On the open iPhone Duo the side buttons keep within 540 pt in the middle, not at its far edges (#866).
        let screen = MobileScreenClass.of(size: window?.bounds.size ?? bounds.size, isPad: traitCollection.userInterfaceIdiom == .pad)
        let frames = MobileBottomBar.frames(in: bounds.size, safeBottom: bounds.height - MobileBottomBar.height, band: screen.barBand, sides: sides)
        let transforms = [tabsButton, menuButton, spacesButton, settingsButton].map(\.transform)
        [tabsButton, menuButton, spacesButton, settingsButton].forEach { $0.transform = .identity }
        tabsButton.frame = frames.tabs.insetBy(dx: -6, dy: -6)
        // By bounds and centre, which its scale leaves alone: the bar is laid out again during a press, and a frame set
        // while the pill was pressed in (BarButton) grew its bounds to make up for the scale, so it swelled back under
        // the finger and puffed up past its size on a tap.
        pill.bounds = CGRect(origin: .zero, size: frames.pill.size)
        pill.center = CGPoint(x: frames.pill.midX, y: frames.pill.midY)
        menuButton.frame = frames.menu
        // The switcher's round buttons are 33.5 pt (IMG_1896), a little smaller than the page's
        // menu button.
        spacesButton.frame = frames.tabs.insetBy(dx: 0.75, dy: 0.75)
        settingsButton.frame = frames.menu.insetBy(dx: 0.75, dy: 0.75)
        zip([tabsButton, menuButton, spacesButton, settingsButton], transforms).forEach { $0.transform = $1 }
        // The tabs and menu buttons ride the drawer's top edge, keeping their inset from it; the
        // new tab pill is drawn by the sheet at the same edge, so the three stay in line.
        [tabsButton, menuButton, spacesButton, settingsButton].forEach { $0.center.y -= rise }
        menuRing.frame = frames.menu.insetBy(dx: -4, dy: -4).offsetBy(dx: 0, dy: -rise)
        menuRing.layer.cornerRadius = menuRing.bounds.width / 2
    }

    /// The rail: its material the whole of it, square, nothing rising out of it (what grows from the bar elsewhere
    /// comes in as a sheet of its own), its hairline down the page's side, and the buttons where `MobileSideRail` says.
    private func layOutRail(_ frames: MobileSideRail.Frames) {
        railBase.frame = bounds
        for surface in [blur, drawerEdge] as [UIView] {
            surface.frame = bounds
            surface.layer.cornerRadius = 0
        }
        let hairlineWidth = 1 / UIScreen.main.scale
        hairline.frame = CGRect(x: frames.rail.minX < frames.page.minX ? bounds.width - hairlineWidth : 0, y: 0,
                                width: hairlineWidth, height: bounds.height)
        let origin = frame.origin
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }
        let tabs = local(frames.tabs), pill = local(frames.pill), menu = local(frames.menu)
        let buttons = [tabsButton, menuButton, spacesButton, settingsButton]
        let transforms = buttons.map(\.transform)
        buttons.forEach { $0.transform = .identity }
        tabsButton.frame = tabs.insetBy(dx: -6, dy: -6)
        self.pill.bounds = CGRect(origin: .zero, size: pill.size)
        self.pill.center = CGPoint(x: pill.midX, y: pill.midY)
        menuButton.frame = menu
        spacesButton.frame = tabs.insetBy(dx: 0.75, dy: 0.75)
        settingsButton.frame = menu.insetBy(dx: 0.75, dy: 0.75)
        zip(buttons, transforms).forEach { $0.transform = $1 }
        menuRing.frame = menu.insetBy(dx: -4, dy: -4)
        menuRing.layer.cornerRadius = menuRing.bounds.width / 2
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Leaves touches to the page while the bar is faded out for the search sheet.
        controlsVisibility > 0.01 && super.point(inside: point, with: event)
    }
}

/// A capsule or circle with one glyph: the pill and the menu button.
final class BarButton: UIControl {
    private let glyph = UIImageView()

    init(symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight) {
        super.init(frame: .zero)
        layer.cornerCurve = .circular
        layer.borderWidth = 1 / UIScreen.main.scale
        glyph.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
        glyph.contentMode = .center
        addSubview(glyph)
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: BarButton, _) in view.applyColors() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setSymbol(_ symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight) {
        glyph.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    /// What the button sits on, which sets its glass, glyph ink and rim.
    enum Chrome: Equatable {
        /// A dark page's bar, or incognito's black one: white ink on a faint white glass.
        case bar
        /// A light page's bar: dark grey ink and rim on a darker glass.
        case lightBar
        /// Floating over the empty home's dots.
        case home
        /// The tab row's pill and round buttons, tinted with its backdrop's lavender.
        case switcherPill, switcherRound
    }

    var chrome: Chrome = .bar {
        didSet { if chrome != oldValue { applyColors() } }
    }

    /// The glyph and its ink as drawn now, for something that turns into this button.
    var glyphImage: UIImage? { glyph.image }
    var glyphInk: UIColor? { glyph.tintColor }

    var glyphAlpha: CGFloat {
        get { glyph.alpha }
        set { glyph.alpha = newValue }
    }

    /// The glyph's own lift inside the button, leaving the button and its ring where they are.
    var glyphRise: CGFloat = 0 { didSet { if glyphRise != oldValue { setNeedsLayout() } } }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A capsule either way: the rail's pill stands on its end (#1682).
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
        glyph.frame = bounds.offsetBy(dx: 0, dy: -glyphRise)
    }

    override var isHighlighted: Bool {
        didSet {
            PressHaptics.highlightChanged(for: self, from: oldValue, to: isHighlighted)
            UIView.animate(withDuration: isHighlighted ? 0.08 : 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
            }
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // A 32 pt circle with a 44 pt target.
        bounds.insetBy(dx: min(0, (bounds.width - 44) / 2), dy: min(0, (bounds.height - 44) / 2)).contains(point)
    }

    private func applyColors() {
        let fill: UIColor, ink: UIColor, rim: UIColor
        switch chrome {
        case .bar: (fill, ink, rim) = (Palette.darkBarControlFill, Palette.darkBarGlyph, Palette.darkBarBorder)
        case .lightBar: (fill, ink, rim) = (Palette.lightBarControlFill, Palette.lightBarGlyph, Palette.lightBarBorder)
        case .home: (fill, ink, rim) = (Palette.homeButtonFill, Palette.glyph, Palette.barControlBorder)
        case .switcherPill: (fill, ink, rim) = (Palette.switcherPillFill, Palette.switcherGlyph, Palette.barControlBorder)
        case .switcherRound: (fill, ink, rim) = (Palette.switcherButtonFill, Palette.switcherGlyph, Palette.barControlBorder)
        }
        backgroundColor = fill
        glyph.tintColor = ink
        layer.borderColor = rim.resolvedColor(with: traitCollection).cgColor
    }
}

/// The tabs button: the last two tabs as small leaning cards, the newest in front. Empty grey
/// cards when there is nothing to show.
final class TabStackButton: UIControl {
    private let back = UIImageView()
    private let front = UIImageView()
    private var frontImage: UIImage?
    /// The tabs the cards show, front first, for the next preview to move from (`MobileTabStackFlight.arrival`).
    private var previewed: [UUID] = []
    private var out: Slot?
    /// A page card that flew into the button, standing in for the front card until a snapshot
    /// takes its place.
    private var keptFront: UIView?
    /// Both cards are in flight to or from the tab row (`MobileTabStackFlight`): neither shows
    /// until they are back.
    var cardsAway = false { didSet { showCards() } }
    /// Making way for a page coming into the front card (`MobilePageSwipe.leavesIntoTabButton`): how far the front
    /// card has gone over to the back card's place and the back card off to the left, out of sight (0 not at all).
    var room: CGFloat = 0 {
        didSet {
            guard room != oldValue else { return }
            setNeedsLayout()
            layoutIfNeeded()
        }
    }
    /// The front card is empty: while the page that will be its picture flies into it, and while a swipe closes a
    /// tab, until it is done.
    var frontAway = false { didSet { showCards() } }
    /// The private tabs among those previewed: their cards are blurred.
    var frosted: Set<UUID> = [] { didSet { showCards() } }
    /// A card with no picture, and its corners.
    static let cardFill = Palette.dynamic(light: Palette.rgb(0xd9d9dc), dark: Palette.rgb(0x48484c))
    static let cardCorner: CGFloat = 5

    override init(frame: CGRect) {
        super.init(frame: frame)
        for card in [back, front] {
            card.backgroundColor = Self.cardFill
            card.contentMode = .scaleAspectFill
            card.clipsToBounds = true
            card.layer.cornerRadius = Self.cardCorner
            card.layer.cornerCurve = .continuous
            card.layer.borderWidth = 1 / UIScreen.main.scale
            card.layer.borderColor = UIColor(white: 0, alpha: 0.12).cgColor
            // The card follows its holder as that moves between the slots' shapes.
            card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            let holder = UIView()
            holder.isUserInteractionEnabled = false
            holder.layer.shadowColor = UIColor.black.cgColor
            holder.layer.shadowOpacity = 0.12
            holder.layer.shadowRadius = 2
            holder.layer.shadowOffset = CGSize(width: 0, height: 1)
            holder.addSubview(card)
            addSubview(holder)
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The tabs the button previews: the tab to the page's left in front, the one before it
    /// behind (`MobileTabsDocument.buttonPreview`). With the button on screen, a tab that changes
    /// cards moves from its old one, and one coming into the back card from out of sight comes in
    /// from the left (`MobileTabStackFlight.arrival`); `animated` false, they are just there.
    /// Returns how each card's tab came to it when one moved or came in from the left, for the trace.
    @discardableResult
    func setSnapshots(front: (id: UUID, image: UIImage?)?, back: (id: UUID, image: UIImage?)?,
                      animated: Bool = true) -> [MobileTabStackFlight.Arrival] {
        let before = previewed
        previewed = [front?.id, back?.id].compactMap { $0 }
        frontImage = front?.image
        self.back.image = back?.image
        var arrivals: [MobileTabStackFlight.Arrival] = []
        if animated, window != nil, alpha > 0.01, !cardsAway {
            for (slot, tab) in zip(Slot.allCases, previewed) {
                let arrival = MobileTabStackFlight.arrival(of: tab, at: slot.index, before: before)
                arrive(slot, as: arrival)
                arrivals.append(arrival)
            }
        }
        // A picture of its own takes the slot back from a card that landed there.
        if front != nil {
            keptFront?.removeFromSuperview()
            keptFront = nil
        }
        showCards()
        return arrivals.contains(where: \.isAnimated) ? arrivals : []
    }

    /// Keeps the page card that flew into the button as the front picture, until a snapshot
    /// takes its place. The card is already the size and shape of the slot.
    func keepFrontCard(_ card: UIView) {
        guard let holder = front.superview else { return }
        keptFront?.removeFromSuperview()
        card.transform = .identity
        card.frame = holder.bounds
        card.layer.cornerRadius = Self.cardCorner
        holder.addSubview(card)
        keptFront = card
        showCards()
    }

    /// The button's two cards, front first as `MobileTabsDocument.buttonPreview` lists their tabs, each leaning its
    /// own way: a card landing in one, or leaving it, lies as it does.
    enum Slot: CaseIterable {
        case front, back

        /// Its place in the preview: 0 in front, 1 behind.
        var index: Int { self == .front ? 0 : 1 }
        var tilt: CGFloat { self == .front ? MobileMotion.frontCardTilt : MobileMotion.backCardTilt }

        init(index: Int) { self = index == 0 ? .front : .back }
    }

    /// The card whose tab a flick or a swipe has in hand, out of the button: its frame goes
    /// too, until the tab comes back to it (nil). New pictures meanwhile leave it out.
    func setOut(_ slot: Slot?) {
        out = slot
        if slot == .front {
            keptFront?.removeFromSuperview()
            keptFront = nil
        }
        showCards()
    }

    /// What each card shows: its picture, or the card that landed in front; nothing for a card
    /// whose tab is out, and with the front out, a card behind with no tab of its own goes too,
    /// so no empty frame is left. Both go while they fly to or from the tab row.
    private func showCards() {
        let frontOut = out == .front
        front.image = frontOut ? nil : frontImage
        front.isHidden = frontOut || keptFront != nil
        // A private tab's card is the blur over a clear card, as the card that flies in ends: nothing changes as it lands.
        let frostedCards = (front: previewed.first.map(frosted.contains) == true,
                            back: previewed.dropFirst().first.map(frosted.contains) == true)
        UIView.performWithoutAnimation {
            front.frostAmount = frostedCards.front ? 1 : 0
            back.frostAmount = frostedCards.back ? 1 : 0
            front.backgroundColor = frostedCards.front ? .clear : Self.cardFill
            back.backgroundColor = frostedCards.back ? .clear : Self.cardFill
        }
        front.superview?.isHidden = cardsAway || frontAway
        back.superview?.isHidden = cardsAway || out == .back || (frontOut && back.image == nil)
    }

    /// Moves the `slot` card's holder in from where `arrival` says its tab was, to its place.
    private func arrive(_ slot: Slot, as arrival: MobileTabStackFlight.Arrival) {
        guard let holder = holder(slot) else { return }
        layoutIfNeeded()
        let start: (pose: MobileTabStackFlight.Pose, alpha: CGFloat)
        switch arrival {
        case .stays, .appears: return
        case let .moves(from): start = (place(Slot(index: from)), 1)
        case .fromLeft: start = (place(slot).offset(dx: -MobileTabStackFlight.fromLeftOffset), 0)
        }
        holder.layer.removeAllAnimations()
        UIView.performWithoutAnimation {
            holder.setPose(start.pose)
            holder.alpha = start.alpha
        }
        UIView.animate(spring: MobileTabStackFlight.shuffleSpring) {
            holder.setPose(self.place(slot))
            holder.alpha = 1
        }
    }

    private func holder(_ slot: Slot) -> UIView? { (slot == .front ? front : back).superview }

    /// Where a slot's card rests in the button. Arc Search's stack, relative to the button's
    /// centre: a 26 pt card leaning left behind, a 26.5 × 30 pt card leaning right in front, up
    /// and to the right of it.
    private func place(_ slot: Slot) -> MobileTabStackFlight.Pose {
        let (size, offset) = slot == .front ? (CGSize(width: 26.5, height: 30), CGPoint(x: 15.5, y: -4.5))
                                            : (CGSize(width: 26, height: 26), CGPoint(x: 1, y: 5.5))
        let center = CGPoint(x: bounds.midX + offset.x, y: bounds.midY + offset.y)
        return MobileTabStackFlight.Pose(frame: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                                       width: size.width, height: size.height),
                                         angle: slot.tilt, cornerRadius: Self.cardCorner)
    }

    /// Where a slot's card is with `room` made: the front on its way to the back card's place, the
    /// back off to the left.
    private func madeRoom(_ slot: Slot) -> MobileTabStackFlight.Pose {
        slot == .front ? place(.front).mixed(with: place(.back), by: room)
                       : place(.back).offset(dx: -MobileTabStackFlight.fromLeftOffset * room)
    }

    /// Where a slot's card rests, in `view`'s coordinates, wherever the card is on its way: a card
    /// flying in lands where it will stay.
    func pose(_ slot: Slot, in view: UIView) -> MobileTabStackFlight.Pose {
        var pose = place(slot)
        pose.frame = convert(pose.frame, to: view)
        return pose
    }

    /// A card, unturned and in `view`'s coordinates (`pose`): the front one is where a flick up
    /// starts and where the page left behind lands.
    func card(_ slot: Slot, in view: UIView) -> CGRect { pose(slot, in: view).frame }

    override func layoutSubviews() {
        super.layoutSubviews()
        for slot in Slot.allCases {
            guard let holder = holder(slot) else { continue }
            // Mid-move, the holder is on its way there already.
            if holder.layer.animationKeys()?.isEmpty ?? true {
                holder.setPose(madeRoom(slot))
                holder.alpha = slot == .back ? 1 - room : 1
            }
        }
    }

    override var isHighlighted: Bool {
        didSet {
            PressHaptics.highlightChanged(for: self, from: oldValue, to: isHighlighted)
            alpha = isHighlighted ? 0.6 : 1
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -6, dy: -6).contains(point)
    }
}

private extension MobileBottomBar.Material {
    var style: UIBlurEffect.Style {
        switch self {
        // Dark in either appearance: a dark page's bar is dark (jefvel's screenshots, 30 Nov 2026).
        case .page: .systemUltraThinMaterialDark
        case .lightPage: .systemThickMaterialLight
        case .drawer: .systemThinMaterial
        case .darkDrawer: .systemUltraThinMaterialDark
        }
    }
}
