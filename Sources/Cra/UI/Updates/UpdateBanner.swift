import AppKit

/// Arc's software-update sidebar banners (SidebarBanner `updateAvailable` and `updateSummary`),
/// above the space dock. Built from TidBITS's screenshots of Arc's banners (May 2023, at 4 px per
/// point) and Arc 1.171's bundle (ARC_SidebarBanner's update-heart-animation timing, the state's
/// fields: title, release notes, referral and video rows):
///
/// - Ready ("An update is ready!" / "Click to restart", and "New Cra Version Available"): a
///   56 pt card, title 13 pt semibold and subtitle 11 pt at 10 pt in, a 40 × 37 pt heart with a
///   download arrow knocked out of it, 10 pt from the right edge. The arrow lifts, dips and springs
///   back while a heart-shaped ripple grows to 129 % and fades (Arc's 2 s timing); it plays when
///   the card appears and loops while it's hovered.
/// - Updated ("Cra updated!"): a 102 pt card, title 14 pt medium with twinkling sparkles, an ✕,
///   and rows 31.7 pt apart with an icon on a faint 21 pt tile, 13 pt text and a drawn arrow:
///   What's new, Sponsor Cra, Star on GitHub (until it's clicked, in Arc's referral row's place).
///   It pops in with a slight tilt that settles.
///
/// Cards are white at 82 % over light spaces (a faint white over dark ones); the heart, icons and
/// sparkles take the space's colour. The heart and arrow are Cra's own drawing.
/// After them, the card for old tabs (OldTabsCard), after Dia's: the Today tabs of the Space this sidebar shows that
/// nobody looked at for a day, with Clean Up Once, Clean Up Daily, Not Now and an ✕.
@MainActor
final class UpdateBannerView: NSView {
    private enum Kind: Equatable {
        case ready(title: String, subtitle: String)
        case updated(rows: [UpdatedCardRow])
        case sharing
        case oldTabs(OldTabsCard.Card)
    }

    /// The sidebar the banner sits in: the card for old tabs counts the Space its window shows, with its icons.
    struct Sidebar {
        let store: SidebarStore
        let ui: SidebarUIState
        let favicons: FaviconCache
    }

    /// Room the sidebar gives the banner at `width` (8 pt above the card).
    func preferredHeight(width: CGFloat) -> CGFloat {
        guard let card else { return 0 }
        return 8 + card.height(width: max(0, width - 16))
    }

    /// The update banners first, then the sharing card, then the card for old tabs, one at a time.
    private var kind: Kind? {
        let u = SoftwareUpdater.shared
        if let n = u.notice { return .ready(title: n.title, subtitle: n.subtitle) }
        if u.updatedTo != nil { return .updated(rows: u.updatedRows) }
        if let app = NSApp.delegate as? AppDelegate,
           SharingPrompt.shows(app.store.settings, mayReport: SharingService.shared.mayReport, onboarding: app.isOnboarding) {
            return .sharing
        }
        if let sidebar, let card = sidebar.store.oldTabsCard(window: sidebar.ui.windowID) { return .oldTabs(card) }
        return nil
    }

    var colors = SidebarColors() { didSet { if colors != oldValue { refresh() } } }
    /// The space's colour (its accent), for the heart, icons and sparkles.
    var themeColor: String? { didSet { if themeColor != oldValue { refresh() } } }
    /// Told when the card comes, goes or changes, so the sidebar makes room for it.
    var onChange: () -> Void = {}
    private let sidebar: Sidebar?
    private var shown: Kind?
    private var card: BannerCard?

    init(sidebar: Sidebar? = nil) {
        self.sidebar = sidebar
        super.init(frame: .zero)
        wantsLayer = true
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func observe() {
        // The card for old tabs' icons are read with it, so an icon that comes later (a page's favicon, a site's icon, a
        // picked icon) shows on the card as it does on the tab's row.
        let (kind, icons) = withObservationTracking { () -> (Kind?, [OldTabsCardView.Icon]) in
            let kind = self.kind
            guard case .oldTabs(let old)? = kind else { return (kind, []) }
            return (kind, self.oldTabIcons(old))
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        guard kind != shown else {
            (card as? OldTabsCardView)?.show(icons)
            return
        }
        let wasShown = shown != nil
        shown = kind
        card?.removeFromSuperview()
        card = nil
        defer { onChange() }
        guard let kind else { return }
        let c: BannerCard
        switch kind {
        case let .ready(title, subtitle): c = ReadyCard(title: title, subtitle: subtitle)
        case .updated(let rows): c = UpdatedCard(rows: rows)
        case .sharing: c = SharingCard()
        case .oldTabs(let old): c = oldTabsCard(old, icons: icons)
        }
        switch kind {
        case .sharing: c.onClose = { SharingCard.answer(share: false) }
        case .oldTabs(let old): c.onClose = { [weak self] in self?.answer(.notNow, old) }
        case .ready, .updated: c.onClose = { SoftwareUpdater.shared.dismissBanner() }
        }
        addSubview(c)
        card = c
        refresh()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if !wasShown { c.appear() }
        cameInWith = c.layer?.movingKeyPaths ?? []
    }

    private var cameInWith: [String] = []
    /// cra://debug?updateNotice=motion: what moved as the card came in and what moves in it now, the heart or the stars
    /// ("none" with Reduce Motion on).
    var debugMotion: String {
        let moves = Set(cameInWith + (card?.layer?.movingKeyPaths ?? [])).sorted()
        return moves.isEmpty ? "none" : moves.joined(separator: ",")
    }

    private func oldTabsCard(_ old: OldTabsCard.Card, icons: [OldTabsCardView.Icon]) -> OldTabsCardView {
        let v = OldTabsCardView(card: old, icons: icons)
        v.onAnswer = { [weak self] in self?.answer($0, old) }
        // The Space's name stays out of cra.log, which people attach to a report (#2362): the number of tabs is enough.
        CraLog.note("old tabs card: asks, \(old.tabs.count) tabs")
        return v
    }

    /// The card for old tabs' icons, the first 30, more than any sidebar is wide enough for (the card shows as many as fit
    /// and "+N"), each taken as a tab's row in this sidebar takes it (SpaceListView): the cache's picture for the tab's
    /// key, an easel's glyph, and for a tab with no icon of its own the site's icon asked for. Read while observed, so a
    /// picture that comes later is shown.
    private func oldTabIcons(_ old: OldTabsCard.Card) -> [OldTabsCardView.Icon] {
        guard let sidebar else { return [] }
        let incognito = sidebar.store.isIncognito(space: old.spaceID)
        return old.tabs.prefix(OldTabsCardView.iconLimit).map { id in
            guard let tab = sidebar.store.item(id)?.tab else { return OldTabsCardView.Icon(picture: nil, glyphDark: nil) }
            if Easel.id(fromURL: tab.url) != nil, tab.customIconKey == nil {
                return OldTabsCardView.Icon(picture: SpaceListView.easelGlyph, glyphDark: nil)
            }
            if !sidebar.favicons.hasOwnImage(forKey: tab.iconKey) {
                SiteIconLoader.shared.want(.init(url: tab.url, iconKey: tab.iconKey, visible: true, incognito: incognito),
                                           into: sidebar.favicons)
            }
            let picture = sidebar.favicons.image(forKey: tab.iconKey)
            return OldTabsCardView.Icon(picture: picture, glyphDark: picture == nil ? nil : sidebar.favicons.glyphIsDark(forKey: tab.iconKey))
        }
    }

    /// For cra://debug?oldTabsCardIcons: the icons the card for old tabs shows, each held against what a tab's row in a
    /// Space of this look draws for that tab now (SidebarFaviconView): the cache's picture for its key, or Arc's grey
    /// square when there is none (#2206), and a one-colour glyph flipped to suit the Space. "dark, 10 shown, 10 as their
    /// rows, 1 light": the Space is dark, 10 icons show, all 10 drawn as their rows draw them, one of them a glyph turned
    /// light. "none" when no such card shows.
    var debugOldTabsCardIcons: String {
        guard case .oldTabs(let old)? = shown, let v = card as? OldTabsCardView, let sidebar else { return "none" }
        let views = v.shownIcons
        var same = 0, light = 0
        for (id, f) in zip(old.tabs, views) {
            let tab = sidebar.store.item(id)?.tab
            let easel = tab.map { Easel.id(fromURL: $0.url) != nil && $0.customIconKey == nil } ?? false
            let want = easel ? SpaceListView.easelGlyph : sidebar.favicons.image(forKey: tab?.iconKey)
            let flip = !easel && want != nil && sidebar.favicons.glyphIsDark(forKey: tab?.iconKey) == colors.isDark
            // A flipped icon is drawn as a template in the row's one-colour tint; any other picture as it is, untinted; no
            // picture as the grey square, not a globe.
            let drawnFlip = f.drawnPicture != nil && f.image?.isTemplate == true && f.contentTintColor != nil
            if f.drawnPicture === want, want == nil ? f.showsBlankSquare : drawnFlip == flip { same += 1 }
            if drawnFlip, colors.isDark { light += 1 }
        }
        return "\(colors.isDark ? "dark" : "light"), \(views.count) shown, \(same) as their rows, \(light) light"
    }

    /// A button of the card for old tabs, or its ✕ (Not Now).
    private func answer(_ answer: OldTabsCard.Answer, _ old: OldTabsCard.Card) {
        guard let store = sidebar?.store else { return }
        let archived = store.answerOldTabsCard(answer, space: old.spaceID)
        CraLog.note("old tabs card: \(answer.rawValue), \(archived) tabs archived")
    }

    /// For cra://debug?oldTabsCard: the card for old tabs this banner shows, as "12 tabs, dontAskAgain=no, icons=10+2,
    /// text=whole", or "none" (also when another card stands in its place).
    var debugOldTabsCard: String {
        guard case .oldTabs(let old)? = shown, let v = card as? OldTabsCardView else { return "none" }
        return "\(old.tabs.count) tabs, dontAskAgain=\(old.offersDontAskAgain ? "yes" : "no"), \(v.debugIcons), \(v.debugText)"
    }

    /// For cra://debug?oldTabsCardPress: presses a button of the card for old tabs as a click does ("close" is its ✕).
    /// False when no such card or button shows.
    func debugPressOldTabsCard(_ button: String) -> Bool {
        guard let v = card as? OldTabsCardView else { return false }
        if button == "close" { v.onClose(); return true }
        guard let answer = OldTabsCard.Answer(rawValue: button) else { return false }
        return v.press(answer)
    }

    private func refresh() {
        card?.apply(BannerPalette(colors: colors, themeColor: themeColor))
    }

    /// cra://debug?updateNotice=hover|close: whether the card's ✕ shows with the pointer away and over the card,
    /// and with `press` a click on it while it shows, as the pointer gives it (#2002).
    func debugClose(press: Bool) -> String {
        guard let card else { return "no card" }
        let away = card.close.isHidden
        card.hovering = true
        let over = card.close.isHidden
        if press, !over { card.onClose() }
        card.hovering = false
        return "close away=\(away ? "hidden" : "shown") over=\(over ? "hidden" : "shown")" + (press ? (over ? " not pressed" : " pressed") : "")
    }

    override func layout() {
        super.layout()
        guard let card else { return }
        let w = max(0, bounds.width - 16)
        card.frame = NSRect(x: 8, y: 8, width: w, height: card.height(width: w))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let card, card.frame.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }
}

/// Colours a banner card takes from its space.
struct BannerPalette {
    /// The card's fill at its top-left and bottom-right ends.
    let fill: (NSColor, NSColor)
    let hoverFill: (NSColor, NSColor)
    let title: NSColor
    let secondary: NSColor
    let tertiary: NSColor
    let accent: NSColor
    let icon: NSColor
    let hoverIcon: NSColor
    let heart: NSColor
    let tile: NSColor
    /// The card for old tabs' buttons: a plain one on a faint fill of the text's colour, and the main one in a pale tint of
    /// the space on a dark space (the approved mockup) or in the text's dark tint on a light one, with the other as its text.
    let buttonFill: NSColor
    let buttonHoverFill: NSColor
    let mainFill: NSColor
    let mainText: NSColor
    let dark: Bool
    /// The sidebar's colours, for the card for old tabs' site icons, drawn as the tab rows draw them.
    let colors: SidebarColors

    init(colors: SidebarColors, themeColor: String?) {
        dark = colors.isDark
        self.colors = colors
        let c = HexColor.components(themeColor ?? "") ?? (0.55, 0.45, 0.75)
        let (h, s, measured) = SpaceTheme.hsb(c.r, c.g, c.b)
        func hsb(_ s: Double, _ v: Double, _ a: CGFloat = 1) -> NSColor {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s)), v: max(0, min(1, v)))
            return NSColor(srgbRed: o.0, green: o.1, blue: o.2, alpha: a)
        }
        // Arc's purple space (#9E6EC4): the card fades from white 94 % at its top-left to 58 %
        // toward the bottom right; text is a dark tint of the space (secondary 70 %, the ✕ 36 %);
        // the heart a paler space colour at 60 %; icons the space colour, darker on hover;
        // sparkles a lighter, greyer tone.
        // On a pale space (a light grey, a yellow) those tones would vanish into the white card, so
        // the brightness they're built from is capped where the icon reaches the purple space's
        // contrast (luminance 0.21, about 4:1 on white). Arc's purple is untouched.
        func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        func iconLuminance(_ v: Double) -> Double {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s * 0.89)), v: max(0, min(1, v * 0.913)))
            return 0.2126 * lin(o.0) + 0.7152 * lin(o.1) + 0.0722 * lin(o.2)
        }
        var v = measured
        if !dark, iconLuminance(v) > 0.21 {
            var lo = 0.0, hi = v
            for _ in 0..<20 {
                let m = (lo + hi) / 2
                if iconLuminance(m) > 0.21 { hi = m } else { lo = m }
            }
            v = lo
        }
        let white = NSColor.white
        fill = dark ? (white.withAlphaComponent(0.12), white.withAlphaComponent(0.07)) : (white.withAlphaComponent(0.94), white.withAlphaComponent(0.58))
        hoverFill = dark ? (white.withAlphaComponent(0.16), white.withAlphaComponent(0.11)) : (white.withAlphaComponent(0.96), white.withAlphaComponent(0.66))
        let ink = hsb(s * 1.2, 0.216)
        title = dark ? colors.textPrimary : ink
        secondary = dark ? colors.textSecondary : ink.withAlphaComponent(0.7)
        tertiary = dark ? colors.textTertiary : ink.withAlphaComponent(0.36)
        accent = dark ? hsb(s * 0.55, 0.95) : hsb(s * 0.9, min(1, max(v, 0.55) * 1.04))
        icon = dark ? accent : hsb(s * 0.89, v * 0.913)
        hoverIcon = dark ? hsb(s * 0.4, 1) : hsb(s * 1.28, v * 0.78)
        heart = dark ? hsb(s * 0.5, 0.95, 0.45) : hsb(s * 0.735, v, 0.6)
        tile = dark ? NSColor.white.withAlphaComponent(0.03) : NSColor.black.withAlphaComponent(0.015)
        // The card for old tabs' own fills, from its mockup: Arc has no such card, so they are not a Design token.
        buttonFill = (dark ? white : ink).withAlphaComponent(OldTabsCard.plainButtonFill(dark: dark, hovering: false))
        buttonHoverFill = (dark ? white : ink).withAlphaComponent(OldTabsCard.plainButtonFill(dark: dark, hovering: true))
        mainFill = dark ? hsb(s * 0.3, 0.93) : ink
        mainText = dark ? ink : white
    }
}

/// A banner card: hover, the ✕, and its entrance.
@MainActor
class BannerCard: NSView {
    var onClose: () -> Void = {}
    fileprivate var palette: BannerPalette?
    var hovering = false { didSet { if hovering != oldValue { hoverChanged() } } }
    let close = NSImageView()
    private let backdrop = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        backdrop.actions = ["colors": NSNull(), "bounds": NSNull(), "position": NSNull(), "startPoint": NSNull(), "endPoint": NSNull()]
        layer?.addSublayer(backdrop)
        close.image = SidebarSymbols.image("xmark", size: 10, weight: .medium)
        close.imageScaling = .scaleNone
        _ = ArcTooltipAnchorView.attach(to: close, help: L10n.tr("Dismiss"))
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The card's height at `width`.
    func height(width: CGFloat) -> CGFloat { 0 }

    func apply(_ p: BannerPalette) {
        palette = p
        let f = hovering ? p.hoverFill : p.fill
        backdrop.colors = [f.0.cgColor, f.1.cgColor]
        close.contentTintColor = p.tertiary
    }

    override func layout() {
        super.layout()
        // Arc's fill falls 0.15 % per point across and 0.05 % per point down from the top-left
        // corner. The layer grades along its end point in unit space, so the slopes are scaled
        // into that space first.
        backdrop.frame = bounds
        let span: CGFloat = 0.94 - 0.58
        let a = 0.0015 * bounds.width / span, b = 0.0005 * bounds.height / span
        let n = max(0.0001, a * a + b * b)
        backdrop.startPoint = CGPoint(x: 0, y: 0)
        backdrop.endPoint = CGPoint(x: a / n, y: b / n)
    }

    func hoverChanged() { if let palette { apply(palette) } }

    /// Slides up from under the dock and fades in (the ready card); the updated card overrides. With Reduce Motion on it
    /// only fades.
    func appear() {
        guard let layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = 14
        move.toValue = 0
        let group = CAAnimationGroup()
        group.animations = ReduceMotion.isOn ? [fade] : [fade, move]
        group.duration = 0.35
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(group, forKey: "appear")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    /// After an automatic update Cra restarts in the background; the banner acts on the click
    /// that brings the window forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}

    /// True when the click was on the ✕ (and was handled).
    func handleClose(_ event: NSEvent) -> Bool {
        guard !close.isHidden, close.frame.insetBy(dx: -5, dy: -5).contains(convert(event.locationInWindow, from: nil)) else { return false }
        onClose()
        return true
    }
}

// MARK: - Ready to update

@MainActor
final class ReadyCard: BannerCard {
    static let height: CGFloat = 56
    private let title = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let subtitle = NSTextField.sidebarLabel(size: 11)
    private let heart = UpdateHeartView()

    init(title: String, subtitle: String) {
        super.init(frame: .zero)
        self.title.stringValue = title
        self.subtitle.stringValue = subtitle
        for v in [self.title, self.subtitle, heart] as [NSView] { addSubview(v) }
        close.isHidden = true
        addSubview(close, positioned: .above, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func height(width: CGFloat) -> CGFloat { Self.height }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        title.textColor = p.title
        subtitle.textColor = p.secondary
        heart.color = p.heart
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        heart.frame = NSRect(x: w - 10 - 40, y: (Self.height - 37) / 2, width: 40, height: 37)
        let tw = max(0, heart.frame.minX - 6 - 10)
        title.frame = NSRect(x: 10 - SidebarText.inset, y: 11.5, width: tw + 2 * SidebarText.inset, height: 17)
        subtitle.frame = NSRect(x: 10 - SidebarText.inset, y: 30.5, width: tw + 2 * SidebarText.inset, height: 15)
        close.frame = NSRect(x: w - 18, y: 4, width: 14, height: 14)
    }

    override func appear() {
        super.appear()
        heart.play(after: 0.25)
    }

    override func hoverChanged() {
        super.hoverChanged()
        close.isHidden = !hovering
        heart.loops = hovering
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)), !handleClose(event) else { return }
        if let notice = SoftwareUpdater.shared.notice { SoftwareUpdater.shared.act(on: notice) }
    }
}

/// A heart with a download arrow knocked out of it, and a heart-shaped ripple. Drawn in Arc's
/// 247 × 229 design box; the motion is Arc's update-heart-animation (60 fps, 120 frames): the arrow
/// lifts 10 units by frame 15, dips 17.5 below rest by frame 45 and is home by 80; the ripple grows
/// from 100 % to 129 % and fades from 80 % to 0 between frames 26 and 107.
@MainActor
final class UpdateHeartView: NSView {
    private let heart = CAShapeLayer()
    private let ripple = CAShapeLayer()
    private static let box = CGSize(width: 247, height: 229)
    private static let cycle: CFTimeInterval = 2
    private var looping = false
    var color = NSColor.systemPurple { didSet { heart.fillColor = color.cgColor; ripple.fillColor = color.cgColor } }
    var loops = false {
        didSet {
            guard loops != oldValue else { return }
            if loops, !looping { play(after: 0) }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for l in [ripple, heart] {
            l.fillRule = .evenOdd
            l.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(l)
        }
        ripple.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The heart, top cleft at (123.5, 38), point at (123.5, 229).
    private static func heartPath() -> CGMutablePath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 123.5, y: 229))
        p.addCurve(to: CGPoint(x: 0, y: 72), control1: CGPoint(x: 62, y: 184), control2: CGPoint(x: 0, y: 136))
        p.addCurve(to: CGPoint(x: 66, y: 0), control1: CGPoint(x: 0, y: 30), control2: CGPoint(x: 28, y: 0))
        p.addCurve(to: CGPoint(x: 123.5, y: 36), control1: CGPoint(x: 94, y: 0), control2: CGPoint(x: 114, y: 16))
        p.addCurve(to: CGPoint(x: 181, y: 0), control1: CGPoint(x: 133, y: 16), control2: CGPoint(x: 153, y: 0))
        p.addCurve(to: CGPoint(x: 247, y: 72), control1: CGPoint(x: 219, y: 0), control2: CGPoint(x: 247, y: 30))
        p.addCurve(to: CGPoint(x: 123.5, y: 229), control1: CGPoint(x: 247, y: 136), control2: CGPoint(x: 185, y: 184))
        p.closeSubpath()
        return p
    }

    /// A rounded down arrow, `dy` units below its resting place, stem and head merged into one
    /// shape. Measured from Arc's banner at 4 px per point: a 2.75 pt stroke, the stem's cap at
    /// 10.5 pt and the tip at 26.5 pt down a 36.75 pt heart, arms ending 6.2 pt either side.
    private static func arrowPath(dy: CGFloat) -> CGPath {
        let stem = CGMutablePath(), head = CGMutablePath()
        stem.move(to: CGPoint(x: 123.5, y: 73 + dy))
        stem.addLine(to: CGPoint(x: 123.5, y: 150 + dy))
        head.move(to: CGPoint(x: 85, y: 123.5 + dy))
        head.addLine(to: CGPoint(x: 123.5, y: 155 + dy))
        head.addLine(to: CGPoint(x: 162, y: 123.5 + dy))
        let w: CGFloat = 17
        return stem.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 4)
            .union(head.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 4))
    }

    private func transform() -> CGAffineTransform {
        let s = min(bounds.width / Self.box.width, bounds.height / Self.box.height)
        let x = (bounds.width - Self.box.width * s) / 2, y = (bounds.height - Self.box.height * s) / 2
        return CGAffineTransform(translationX: x, y: y).scaledBy(x: s, y: s)
    }

    private func heartWithArrow(_ dy: CGFloat) -> CGPath {
        let p = Self.heartPath().subtracting(Self.arrowPath(dy: dy))
        var t = transform()
        return p.copy(using: &t) ?? p
    }

    /// The ripple: a band along the heart's edge (the heart minus a 75 % heart).
    private func ripplePath() -> CGPath {
        let p = Self.heartPath()
        var inner = CGAffineTransform(translationX: 123.5, y: 114.5).scaledBy(x: 0.75, y: 0.75).translatedBy(x: -123.5, y: -114.5)
        if let i = Self.heartPath().copy(using: &inner) { p.addPath(i) }
        var t = transform()
        return p.copy(using: &t) ?? p
    }

    override func layout() {
        super.layout()
        for l in [heart, ripple] { l.frame = bounds }
        heart.path = heartWithArrow(0)
        ripple.path = ripplePath()
        let t = transform()
        ripple.anchorPoint = CGPoint(x: (123.5 * t.a + t.tx) / max(1, bounds.width), y: (114.5 * t.d + t.ty) / max(1, bounds.height))
        ripple.frame = bounds
    }

    /// One 2 s cycle; while `loops` is set it starts the next when this one ends. The heart stands still with Reduce
    /// Motion on.
    func play(after delay: CFTimeInterval) {
        guard !ReduceMotion.isOn else { return }
        looping = true
        layoutSubtreeIfNeeded()
        let begin = CACurrentMediaTime() + delay
        let frame: (Double) -> NSNumber = { NSNumber(value: $0 / 120) }

        let arrow = CAKeyframeAnimation(keyPath: "path")
        arrow.values = [heartWithArrow(0), heartWithArrow(-10), heartWithArrow(17.5), heartWithArrow(0), heartWithArrow(0)]
        arrow.keyTimes = [frame(0), frame(15), frame(45), frame(80), frame(120)]
        arrow.timingFunctions = [CAMediaTimingFunction(controlPoints: 0.333, 0, 0.288, 1),
                                 CAMediaTimingFunction(controlPoints: 0.522, 0, 0.29, 1),
                                 CAMediaTimingFunction(controlPoints: 0.333, 0, 0.066, 1),
                                 CAMediaTimingFunction(name: .linear)]
        arrow.duration = Self.cycle
        arrow.beginTime = begin
        heart.add(arrow, forKey: "arrow")

        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [1, 1, 1.29, 1.29]
        scale.keyTimes = [frame(0), frame(26), frame(107), frame(120)]
        scale.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(controlPoints: 0.245, 0, 0.671, 1),
                                 CAMediaTimingFunction(name: .linear)]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.8, 0.8, 0, 0]
        fade.keyTimes = scale.keyTimes
        fade.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(controlPoints: 0.167, 0, 0.357, 1),
                                CAMediaTimingFunction(name: .linear)]
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = Self.cycle
        group.beginTime = begin
        ripple.add(group, forKey: "ripple")

        DispatchQueue.main.asyncAfter(deadline: .now() + delay + Self.cycle) { [weak self] in
            guard let self else { return }
            self.looping = false
            if self.loops, self.window != nil { self.play(after: 0) }
        }
    }
}

// MARK: - Updated

@MainActor
final class UpdatedCard: BannerCard {
    static func height(rows: Int) -> CGFloat { CGFloat(UpdatedCardRow.cardHeight(rows: rows)) }
    var height: CGFloat { Self.height(rows: rows.count) }
    private let title = NSTextField.sidebarLabel(size: 14, weight: .medium)
    private let sparkles = SparklesView()
    private let rows: [BannerRow]

    init(rows kinds: [UpdatedCardRow]) {
        rows = kinds.map { kind in
            BannerRow(symbol: kind.symbol, text: kind.title) {
                let u = SoftwareUpdater.shared
                switch kind {
                case .whatsNew: u.openReleaseNotes()
                case .star: u.openRepository()
                case .sponsor: u.openSponsors()
                }
            }
        }
        super.init(frame: .zero)
        title.stringValue = L10n.tr("Cra updated!")
        // Arc's ✕ here is larger and lighter than the ready card's hover one.
        close.image = SidebarSymbols.image("xmark", size: 12, weight: .regular)
        addSubview(title)
        addSubview(sparkles)
        for r in rows { addSubview(r) }
        addSubview(close, positioned: .above, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func height(width: CGFloat) -> CGFloat { height }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        title.textColor = p.title
        sparkles.color = p.accent
        for r in rows { r.apply(p) }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let text = ceil(title.attributedStringValue.size().width)
        let tw = min(text, max(0, w - 12 - 34))
        title.frame = NSRect(x: 12 - SidebarText.inset, y: 18.5 - 9, width: tw + 2 * SidebarText.inset, height: 18)
        // The big sparkle's centre sits 6.4 pt past the title's last glyph, the small ones around it.
        let ink = min(tw, title.attributedStringValue.boundingRect(with: .zero, options: .usesDeviceMetrics).maxX)
        sparkles.frame = NSRect(x: 4, y: 2, width: min(w - 36, ink + 18.4), height: 36)
        close.frame = NSRect(x: w - 17 - 7, y: 19 - 7, width: 14, height: 14)
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 4, y: 49.4 + CGFloat(i) * 31.7 - 15, width: w - 8, height: 30)
        }
    }

    /// Pops in with a slight tilt that settles (Arc's banner is caught tilted mid-entrance). With Reduce Motion on it only
    /// fades.
    override func appear() {
        guard let layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.2
        layer.add(fade, forKey: "fade")
        guard !ReduceMotion.isOn else { return }
        let pop = CASpringAnimation(keyPath: "transform")
        var from = CATransform3DMakeScale(0.9, 0.9, 1)
        from = CATransform3DRotate(from, -0.05, 0, 0, 1)
        pop.fromValue = NSValue(caTransform3D: from)
        pop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        pop.mass = 1
        pop.stiffness = 220
        pop.damping = 16
        pop.duration = pop.settlingDuration
        // Scale and turn about the card's centre.
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: frame.midX, y: frame.midY)
        layer.add(pop, forKey: "pop")
        sparkles.start()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { sparkles.start() } else { sparkles.stop() }
    }

    override func mouseUp(with event: NSEvent) { _ = handleClose(event) }
}

// MARK: - Help improve Cra

/// Asks a Mac that never answered onboarding's "Help improve Cra" row (one updated from before
/// 0.1.39) to share usage stats, in the updated card's style: a title, a line on what it means,
/// a row that turns stats on and one to the privacy page. Share or the ✕ answers it for good
/// (SharingPrompt); it waits behind the update banners.
@MainActor
final class SharingCard: BannerCard {
    static let height: CGFloat = 116
    private let title = NSTextField.sidebarLabel(size: 14, weight: .medium)
    private let subtitle = NSTextField.sidebarLabel(size: 11)
    private let rows: [BannerRow]

    /// The card's Share row (true) or ✕ (false); also cra://debug?sharing=card-share|card-close.
    static func answer(share: Bool) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.store.settings.answerSharingPrompt(share: share)
        CraLog.note("sharing: the sidebar card was answered, \(share ? "share" : "not now")")
        if share { app.main.showToast(L10n.tr("Thanks! Usage stats are on")) }
    }

    init() {
        rows = [BannerRow(symbol: "chart.bar", text: L10n.tr("Share usage stats")) { SharingCard.answer(share: true) },
                BannerRow(symbol: "lock", text: L10n.tr("What’s sent")) {
                    guard let app = NSApp.delegate as? AppDelegate else { return }
                    app.store.createTab(url: SiteLinks.tagged("https://crabrowser.app/privacy", from: .sharingCard), select: true)
                    app.main.showWindow(nil)
                }]
        super.init(frame: .zero)
        title.stringValue = L10n.tr("Help improve Cra")
        subtitle.stringValue = L10n.tr("Anonymous, never the sites you visit")
        subtitle.lineBreakMode = .byTruncatingTail
        close.image = SidebarSymbols.image("xmark", size: 12, weight: .regular)
        addSubview(title)
        addSubview(subtitle)
        for r in rows { addSubview(r) }
        addSubview(close, positioned: .above, relativeTo: nil)
        CraLog.note("sharing: the sidebar card asks")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func height(width: CGFloat) -> CGFloat { Self.height }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        title.textColor = p.title
        subtitle.textColor = p.secondary
        for r in rows { r.apply(p) }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let tw = max(0, w - 12 - 34)
        title.frame = NSRect(x: 12 - SidebarText.inset, y: 18.5 - 9, width: tw + 2 * SidebarText.inset, height: 18)
        subtitle.frame = NSRect(x: 12 - SidebarText.inset, y: 29, width: tw + 2 * SidebarText.inset, height: 15)
        close.frame = NSRect(x: w - 17 - 7, y: 19 - 7, width: 14, height: 14)
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 4, y: 63.4 + CGFloat(i) * 31.7 - 15, width: w - 8, height: 30)
        }
    }

    override func mouseUp(with event: NSEvent) { _ = handleClose(event) }
}

// MARK: - Old tabs

/// The card for old tabs (OldTabsCard), after Dia's: "24 tabs haven't been touched in a while", the icons of their sites
/// with "+N" for the rest, a line on what Clean Up does, Clean Up Once beside Clean Up Daily (the main one), and Not Now
/// under them, with Don't Ask Again beside it on a card that came back. A row whose text does not fit side by side stands
/// one above the other instead, and the card's height counts that (#2362). The ✕ is Not Now. No Esc or Return: the keys
/// stay with the page. Measured from the approved mockup: 10 pt in, a 13 pt semibold title, 16 pt icons 5 pt
/// apart, an 11 pt line, 28 pt buttons 6 pt apart, and the links 11.5 pt under them. The icons are drawn as the tab rows
/// draw them, and follow the favicon cache: the same picture as the tab's row, a one-colour glyph turned light on a dark
/// Space, Arc's grey square while there is none (#2206).
@MainActor
final class OldTabsCardView: BannerCard {
    var onAnswer: (OldTabsCard.Answer) -> Void = { _ in }
    private let card: OldTabsCard.Card
    private let title = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let message = NSTextField.sidebarLabel(size: 11)
    /// The icons as the tab rows draw them (SidebarFaviconView), one per entry of `looks`.
    private let icons: [SidebarFaviconView]
    private var looks: [Icon]
    private let more = NSTextField.sidebarLabel(size: 11, weight: .semibold)
    private let once = BannerButton(title: L10n.tr("Clean Up Once"), style: .plain)
    private let daily = BannerButton(title: L10n.tr("Clean Up Daily"), style: .main)
    private let notNow = BannerButton(title: L10n.tr("Not Now"), style: .link)
    private let dontAsk: BannerButton?
    private var iconsShown = 0

    private static let pad: CGFloat = 10, iconSide: CGFloat = 16, iconGap: CGFloat = 5
    private static let buttonHeight: CGFloat = 28, buttonGap: CGFloat = 6, linkHeight: CGFloat = 16
    /// Between two links side by side, and between two stacked under each other.
    private static let linkGapAcross: CGFloat = 8, linkGap: CGFloat = 2
    /// The most icons the card takes, more than any sidebar is wide enough for.
    static let iconLimit = 30

    /// A tab's icon: the cache's picture for its key, nil for the grey square, and whether that picture is a one-colour glyph
    /// that is dark (true), light (false) or neither (nil), which flips it on a Space of its own tone, as on a tab's row.
    struct Icon: Equatable {
        let picture: NSImage?
        let glyphDark: Bool?
    }

    init(card: OldTabsCard.Card, icons looks: [Icon]) {
        self.card = card
        self.looks = looks
        icons = looks.map { _ in
            let v = SidebarFaviconView(size: Self.iconSide)
            v.blank = .square
            return v
        }
        dontAsk = card.offersDontAskAgain ? BannerButton(title: L10n.tr("Don’t Ask Again"), style: .link) : nil
        super.init(frame: .zero)
        title.stringValue = card.title
        message.stringValue = OldTabsCard.Card.message
        // At the narrowest sidebar, 164 pt, the title needs three lines and the line under the icons four (#2362).
        for (label, lines) in [(title, 3), (message, 4)] {
            label.usesSingleLineMode = false
            label.maximumNumberOfLines = lines
            label.lineBreakMode = .byWordWrapping
            label.cell?.wraps = true
        }
        once.action = { [weak self] in self?.onAnswer(.cleanUpOnce) }
        daily.action = { [weak self] in self?.onAnswer(.cleanUpDaily) }
        notNow.action = { [weak self] in self?.onAnswer(.notNow) }
        dontAsk?.action = { [weak self] in self?.onAnswer(.dontAskAgain) }
        for v in [title, message, more, once, daily, notNow] as [NSView] + icons + (dontAsk.map { [$0] } ?? []) { addSubview(v) }
        addSubview(close, positioned: .above, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A button as its click presses it; false when the card has no such button (Don't Ask Again on a first card).
    func press(_ answer: OldTabsCard.Answer) -> Bool {
        switch answer {
        case .notNow: notNow.action()
        case .cleanUpOnce: once.action()
        case .cleanUpDaily: daily.action()
        case .dontAskAgain:
            guard let dontAsk else { return false }
            dontAsk.action()
        }
        return true
    }

    /// "icons=10+14": the icons shown and the "+N" after them.
    var debugIcons: String { "icons=\(iconsShown)+\(card.tabs.count - iconsShown)" }

    /// The icon views that show, in the card's order (UpdateBannerView.debugOldTabsCardIcons).
    var shownIcons: [SidebarFaviconView] { Array(icons.prefix(iconsShown)) }

    /// The tabs' icons again, when one came or changed after the card was made.
    func show(_ new: [Icon]) {
        guard new.count == icons.count, new != looks else { return }
        looks = new
        if let palette { drawIcons(palette) }
    }

    /// Each icon as a tab's row draws it on this Space (SpaceListView's tab rows): a one-colour glyph of the Space's own
    /// tone flipped to the row's light or dark tint, Arc's grey square while there is no picture.
    private func drawIcons(_ p: BannerPalette) {
        for (v, look) in zip(icons, looks) {
            v.show(look.picture, flip: look.glyphDark == p.colors.isDark, colors: p.colors)
        }
    }

    override func height(width: CGFloat) -> CGFloat { place(width: width, setting: false) }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        title.textColor = p.title
        message.textColor = p.secondary
        more.textColor = p.secondary
        drawIcons(p)
        for b in [once, daily, notNow] + (dontAsk.map { [$0] } ?? []) { b.apply(p) }
    }

    override func layout() {
        super.layout()
        place(width: bounds.width, setting: true)
    }

    /// The frames top down at `width`, set when `setting`; returns the card's height.
    @discardableResult
    private func place(width w: CGFloat, setting: Bool) -> CGFloat {
        let pad = Self.pad, inset = SidebarText.inset
        // The title leaves room for the ✕ at its right.
        let tw = max(0, w - 2 * pad - 14)
        let th = Self.textHeight(title, width: tw)
        var y: CGFloat = 11
        if setting {
            title.frame = NSRect(x: pad - inset, y: y, width: tw + 2 * inset, height: th)
            close.frame = NSRect(x: w - 21, y: 5, width: 14, height: 14)
        }
        y += th + 9
        if setting { placeIcons(y: y, width: max(0, w - 2 * pad)) }
        y += Self.iconSide + 8
        let mw = max(0, w - 2 * pad)
        let mh = Self.textHeight(message, width: mw)
        if setting { message.frame = NSRect(x: pad - inset, y: y, width: mw + 2 * inset, height: mh) }
        y += mh + 10
        // Clean Up Once beside Clean Up Daily while both titles fit half the row, otherwise one above the other, each as
        // wide as the row; the links the same way (OldTabsCard.stacks). A translation is longer than the English, and at
        // 164 pt nothing fits beside anything.
        let row = max(0, w - 2 * pad), stacked = stacking(width: w)
        if setting {
            if stacked.buttons {
                for (i, b) in [once, daily].enumerated() {
                    b.frame = NSRect(x: pad, y: y + CGFloat(i) * (Self.buttonHeight + Self.buttonGap), width: row, height: Self.buttonHeight)
                }
            } else {
                let bw = max(0, (row - Self.buttonGap) / 2)
                once.frame = NSRect(x: pad, y: y, width: bw, height: Self.buttonHeight)
                daily.frame = NSRect(x: w - pad - bw, y: y, width: bw, height: Self.buttonHeight)
            }
        }
        y += Self.buttonHeight * (stacked.buttons ? 2 : 1) + (stacked.buttons ? Self.buttonGap : 0) + 7
        let links = [notNow] + (dontAsk.map { [$0] } ?? [])
        if setting {
            // Not Now centred under the buttons, with Don't Ask Again beside it on a card that came back, or under it.
            if stacked.links {
                for (i, l) in links.enumerated() {
                    l.frame = NSRect(x: (w - l.fittingWidth) / 2, y: y + CGFloat(i) * (Self.linkHeight + Self.linkGap),
                                     width: l.fittingWidth, height: Self.linkHeight)
                }
            } else {
                var x = (w - links.map(\.fittingWidth).reduce(0, +) - Self.linkGapAcross * CGFloat(links.count - 1)) / 2
                for l in links {
                    l.frame = NSRect(x: x, y: y, width: l.fittingWidth, height: Self.linkHeight)
                    x += l.fittingWidth + Self.linkGapAcross
                }
            }
        }
        let rows = stacked.links ? CGFloat(links.count) : 1
        return y + rows * Self.linkHeight + (rows - 1) * Self.linkGap + 10
    }

    /// Whether the buttons, and the links, stand one above the other on a card `width` wide (OldTabsCard.stacks): what
    /// each of them asks for is its own text, so a longer translation stacks where the English fits.
    private func stacking(width w: CGFloat) -> (buttons: Bool, links: Bool) {
        let links = [notNow] + (dontAsk.map { [$0] } ?? [])
        return (OldTabsCard.stacks(needs: [once, daily].map { Double($0.fittingWidth) }, width: Double(max(0, w - 2 * Self.pad)),
                                   gap: Double(Self.buttonGap), even: true),
                OldTabsCard.stacks(needs: links.map { Double($0.fittingWidth) }, width: Double(w),
                                   gap: Double(Self.linkGapAcross), even: false))
    }

    /// As many icons as fit beside "+N" (OldTabsCard.iconsShown), 3 pt before the label.
    private func placeIcons(y: CGFloat, width: CGFloat) {
        let step = Self.iconSide + Self.iconGap
        more.stringValue = "+\(card.tabs.count)"
        let moreWidth = 3 + ceil(more.attributedStringValue.size().width)
        iconsShown = min(icons.count, OldTabsCard.iconsShown(of: card.tabs.count, width: Double(width), step: Double(step),
                                                             gap: Double(Self.iconGap), moreWidth: Double(moreWidth)))
        for (i, v) in icons.enumerated() {
            v.isHidden = i >= iconsShown
            v.frame = NSRect(x: Self.pad + CGFloat(i) * step, y: y, width: Self.iconSide, height: Self.iconSide)
        }
        let rest = card.tabs.count - iconsShown
        more.isHidden = rest == 0
        more.stringValue = "+\(rest)"
        let mh = more.intrinsicContentSize.height
        more.frame = NSRect(x: Self.pad + CGFloat(iconsShown) * step + 3 - SidebarText.inset, y: y + (Self.iconSide - mh) / 2,
                            width: ceil(more.attributedStringValue.size().width) + 2 * SidebarText.inset, height: mh)
    }

    /// A wrapping label's height for text `width` wide (its frame is SidebarText.inset wider on each side), at most its
    /// line limit: what its cell asks for to draw every line. The text's own height is 2 pt short of that, and a field one
    /// point short draws only its first line, with an ellipsis (the window batch of 2026-12-20).
    private static func textHeight(_ label: NSTextField, width: CGFloat) -> CGFloat {
        guard let cell = label.cell else { return 0 }
        return ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: max(1, width + 2 * SidebarText.inset), height: 10_000)).height)
    }

    /// "text=whole" when the title and the line under the icons each have the height their cell needs to draw every line,
    /// "text=cut" when one would lose a line; then what the row of buttons and the row of links do at this width,
    /// "buttons=stacked, links=side", so a scenario can read the narrow sidebar's layout (#2362).
    var debugText: String {
        let whole = [title, message].allSatisfy { label in
            label.frame.height >= ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: 10_000)).height ?? 0)
        }
        let stacked = stacking(width: bounds.width)
        return "text=\(whole ? "whole" : "cut"), buttons=\(stacked.buttons ? "stacked" : "side"), links=\(stacked.links ? "stacked" : "side")"
    }

    override func mouseUp(with event: NSEvent) { _ = handleClose(event) }
}

/// A button of a banner card: a plain one on a faint fill, the main one filled, or a text link.
@MainActor
final class BannerButton: NSView {
    enum Style { case plain, main, link }
    var action: () -> Void = {}
    private let style: Style
    private let label: NSTextField
    private var palette: BannerPalette?
    private var hovering = false { didSet { if hovering != oldValue, let palette { apply(palette) } } }

    init(title: String, style: Style) {
        self.style = style
        label = NSTextField.sidebarLabel(size: style == .link ? 11.5 : 12.5, weight: style == .link ? .medium : .semibold)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = OldTabsCard.buttonCorner
        layer?.cornerCurve = .continuous
        label.stringValue = title
        label.alignment = .center
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The width the whole title takes: its text, the inset the field keeps and the room either side — 4 pt for a link,
    /// as before, and 6 for a button, so a title that fills its half of a row to the point stacks instead of touching
    /// the button's edges (#2362). The card asks for it before it lays the row out (OldTabsCardView.stacking).
    var fittingWidth: CGFloat { ceil(label.attributedStringValue.size().width) + 2 * (SidebarText.inset + (style == .link ? 4 : 6)) }

    func apply(_ p: BannerPalette) {
        palette = p
        switch style {
        case .plain:
            layer?.backgroundColor = (hovering ? p.buttonHoverFill : p.buttonFill).cgColor
            label.textColor = p.title
        case .main:
            layer?.backgroundColor = p.mainFill.withAlphaComponent(hovering ? 0.88 : 1).cgColor
            label.textColor = p.mainText
        case .link:
            label.textColor = hovering ? p.title : p.secondary
        }
    }

    override func layout() {
        super.layout()
        let lh = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: (bounds.height - lh) / 2, width: bounds.width, height: lh)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// The label is part of the button: the click is the button's.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func accessibilityPerformPress() -> Bool { action(); return true }
}

/// A row: an icon on a faint tile and a label with an arrow; the whole row is the link.
@MainActor
final class BannerRow: NSView {
    private let tile = NSView()
    private let icon = NSImageView()
    private let label = NSTextField.sidebarLabel(size: 13, weight: .medium)
    private let arrow = CAShapeLayer()
    private let action: () -> Void
    private var palette: BannerPalette?
    private var hovering = false { didSet { if hovering != oldValue, let palette { apply(palette) } } }

    init(symbol: String, text: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 5
        tile.layer?.cornerCurve = .continuous
        icon.image = SidebarSymbols.image(symbol, size: 12.75, weight: .semibold)
        icon.imageScaling = .scaleNone
        label.stringValue = text
        // Arc's arrow is larger than the font's →: 12 × 10.25 pt with a 1.5 pt stroke.
        wantsLayer = true
        arrow.fillColor = nil
        arrow.lineWidth = 1.5
        arrow.lineCap = .round
        arrow.lineJoin = .round
        arrow.actions = ["position": NSNull(), "bounds": NSNull(), "strokeColor": NSNull()]
        let a = CGMutablePath(), c: CGFloat = 5.125, r: CGFloat = 4.375
        a.move(to: CGPoint(x: 0.75, y: c))
        a.addLine(to: CGPoint(x: 11.25, y: c))
        a.move(to: CGPoint(x: 11.25 - r, y: c - r))
        a.addLine(to: CGPoint(x: 11.25, y: c))
        a.addLine(to: CGPoint(x: 11.25 - r, y: c + r))
        arrow.path = a
        arrow.bounds = CGRect(x: 0, y: 0, width: 12, height: 10.25)
        addSubview(tile)
        addSubview(icon)
        addSubview(label)
        layer?.addSublayer(arrow)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(_ p: BannerPalette) {
        palette = p
        tile.layer?.backgroundColor = p.tile.cgColor
        icon.contentTintColor = hovering ? p.hoverIcon : p.icon
        label.textColor = hovering ? p.title : p.secondary
        arrow.strokeColor = label.textColor?.cgColor
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        // A 21 pt tile 8.6 pt in, the symbol centred on it (its image draws a little left of centre).
        tile.frame = NSRect(x: 8.6, y: (h - 21) / 2, width: 21, height: 21)
        icon.frame = tile.frame.offsetBy(dx: 0.25, dy: 0)
        let lh = label.intrinsicContentSize.height
        let ink = label.attributedStringValue.boundingRect(with: .zero, options: .usesDeviceMetrics).maxX
        let lw = min(ceil(label.attributedStringValue.size().width), max(0, bounds.width - 38 - 18))
        label.frame = NSRect(x: 38 - SidebarText.inset, y: (h - lh) / 2, width: lw + 2 * SidebarText.inset, height: lh)
        // 5.5 pt after the last glyph, centred 0.2 pt below the row's middle.
        arrow.position = CGPoint(x: 38 + min(ink, lw) + 5.5 + 6, y: h / 2 + 0.2)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}

/// Four-point stars around the updated title that twinkle in turn (Arc's SparklesView: stars of
/// a few sizes, each pulsing scale and opacity on its own delay).
@MainActor
final class SparklesView: NSView {
    /// Position as a fraction of the view, size in points, delay in seconds.
    private static let stars: [(x: CGFloat, y: CGFloat, size: CGFloat, delay: CFTimeInterval)] = [
        (1.0, 0.2333, 8, 0), (0.06, 0.88, 2.5, 0.5), (0.42, 0.12, 2, 0.9), (0.62, 0.84, 1.8, 1.3), (0.24, 0.1, 1.6, 0.25)]
    /// About half a minute; they start again when the card comes back on screen.
    private static let twinkles: Float = 20
    private var layers: [CAShapeLayer] = []
    var color = NSColor.systemPurple { didSet { for l in layers { l.fillColor = color.cgColor } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for _ in Self.stars {
            let l = CAShapeLayer()
            l.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()]
            layer?.addSublayer(l)
            layers.append(l)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A four-point star with concave sides.
    private static func star(_ s: CGFloat) -> CGPath {
        let p = CGMutablePath(), r = s / 2, k = r * 0.1
        p.move(to: CGPoint(x: r, y: 0))
        p.addQuadCurve(to: CGPoint(x: 2 * r, y: r), control: CGPoint(x: r + k, y: r - k))
        p.addQuadCurve(to: CGPoint(x: r, y: 2 * r), control: CGPoint(x: r + k, y: r + k))
        p.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: r - k, y: r + k))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: r - k, y: r - k))
        p.closeSubpath()
        return p
    }

    override func layout() {
        super.layout()
        for (l, s) in zip(layers, Self.stars) {
            l.bounds = CGRect(x: 0, y: 0, width: s.size, height: s.size)
            l.path = Self.star(s.size)
            l.fillColor = color.cgColor
            l.position = CGPoint(x: bounds.width * s.x - s.size / 2, y: bounds.height * s.y)
        }
    }

    /// With Reduce Motion on the stars stand still.
    func start() {
        guard !ReduceMotion.isOn else { return }
        layoutSubtreeIfNeeded()
        let now = CACurrentMediaTime()
        for (l, s) in zip(layers, Self.stars) where l.animation(forKey: "twinkle") == nil {
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.75, 1, 0.75]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.55, 1, 0.55]
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = 1.6
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // The card stays until it's closed, for hours on a Mac nobody touches: the stars come to rest.
            group.repeatCount = Self.twinkles
            group.preferredFrameRateRange = AmbientMotion.frameRate
            group.beginTime = now + s.delay
            group.fillMode = .backwards
            l.add(group, forKey: "twinkle")
        }
    }

    func stop() { for l in layers { l.removeAnimation(forKey: "twinkle") } }
}
