import AppKit

/// Arc's software-update sidebar banners, above the space dock, in Arc's newer design (#2002, UpdatePill, read from the
/// reporter's recordings of Arc):
///
/// - Ready: a "New Cra Version Available" pill that opens upward under the pointer into a black card with an
///   Automatic Updates checkbox and a Restart and Update button in the space's colours, where the pill was.
/// - Updated: a black "Update Complete!" card with an ✕ and rows 24 pt apart: See What's New, Sponsor Cra, Star on
///   GitHub (until it's clicked, in Arc's referral row's place).
///
/// They replaced Arc 1.171's white cards (a heart with a download arrow, "Cra updated!" with tiles and arrows). The
/// sharing card (Cra's own) keeps that white card's look.
@MainActor
final class UpdateBannerView: NSView {
    private enum Kind: Equatable {
        case ready(title: String, subtitle: String)
        case updated(rows: [UpdatedCardRow])
        case sharing
    }

    /// What the banner says, or nil when there is nothing to say.
    static var isShown: Bool { kind != nil }

    /// Room the sidebar gives the banner (8 pt above the card): for the update pill, only the pill's (#2002).
    static var preferredHeight: CGFloat {
        switch kind {
        case .ready?: return 8 + UpdatePill.pillHeight
        case .updated(let rows)?: return 8 + UpdatedCard.height(rows: rows.count)
        case .sharing?: return 8 + SharingCard.height
        case nil: return 0
        }
    }

    /// How far the banner reaches up over the list past its room: the open update card's rise over the pill (#2002).
    static var overhang: CGFloat {
        if case .ready? = kind { return UpdatePill.cardHeight - UpdatePill.pillHeight }
        return 0
    }

    private static var kind: Kind? {
        let u = SoftwareUpdater.shared
        if let n = u.notice { return .ready(title: n.title, subtitle: n.subtitle) }
        if u.updatedTo != nil { return .updated(rows: u.updatedRows) }
        if let app = NSApp.delegate as? AppDelegate,
           SharingPrompt.shows(app.store.settings, mayReport: SharingService.shared.mayReport, onboarding: app.isOnboarding) {
            return .sharing
        }
        return nil
    }

    var colors = SidebarColors() { didSet { if colors != oldValue { refresh() } } }
    /// The space's colour (its accent), for the heart, icons and sparkles.
    var themeColor: String? { didSet { if themeColor != oldValue { refresh() } } }
    /// The space's theme stops, for the update pill's button (#2002).
    var themeColors: [String] = [] { didSet { if themeColors != oldValue { refresh() } } }
    private var shown: Kind?
    private var card: BannerCard?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func observe() {
        let kind = withObservationTracking { Self.kind } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        guard kind != shown else { return }
        let wasShown = shown != nil
        shown = kind
        card?.removeFromSuperview()
        card = nil
        guard let kind else { return }
        let c: BannerCard
        switch kind {
        case .ready: c = ReadyCard()
        case .updated(let rows): c = UpdatedCard(rows: rows)
        case .sharing: c = SharingCard()
        }
        c.onClose = kind == .sharing ? { SharingCard.answer(share: false) } : { SoftwareUpdater.shared.dismissBanner() }
        addSubview(c)
        card = c
        refresh()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if !wasShown { c.appear() }
    }

    private func refresh() {
        card?.apply(BannerPalette(colors: colors, themeColor: themeColor, themeColors: themeColors))
    }

    override func layout() {
        super.layout()
        guard let card else { return }
        let h = (card as? UpdatedCard)?.height ?? (card is SharingCard ? SharingCard.height : ReadyCard.height)
        // On the banner's bottom edge: the update pill's view is as tall as its open card, over the list (#2002).
        card.frame = NSRect(x: 8, y: bounds.height - h, width: max(0, bounds.width - 16), height: h)
    }

    /// Only the card takes clicks; the update pill's view, only where the pill or the open card is (#2002).
    override func hitTest(_ point: NSPoint) -> NSView? {
        card?.hitTest(convert(point, from: superview))
    }

    /// For `cra://debug?updatePill`: the pill's state, or why there is none.
    var debugPill: String { (card as? ReadyCard)?.debugReadout ?? "none" }
    /// For `cra://debug?updatePill=open|close`: as the pointer coming onto it or leaving it would.
    func debugSetPill(open: Bool) { (card as? ReadyCard)?.setOpen(open, animated: true) }
    /// For `cra://debug?updatedCard`: each row's middle below the card's top.
    var debugUpdatedRows: String { (card as? UpdatedCard)?.debugRows ?? "none" }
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
    let dark: Bool
    /// The update pill's button: the space's theme stops at full strength (UpdatePill.buttonColors, #2002).
    let buttonColors: [NSColor]
    let buttonTextDark: Bool

    init(colors: SidebarColors, themeColor: String?, themeColors: [String] = []) {
        dark = colors.isDark
        let stops = UpdatePill.buttonColors(stops: themeColors.compactMap { HexColor.components($0) }.map { ($0.r, $0.g, $0.b) })
        buttonColors = stops.map { NSColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: 1) }
        buttonTextDark = UpdatePill.buttonTextIsDark(colors: stops)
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
    /// The white card's fill and clip (the sharing card's); the update pill and Arc's black card draw their own (#2002).
    var drawsBackdrop = true {
        didSet {
            backdrop.isHidden = !drawsBackdrop
            layer?.masksToBounds = drawsBackdrop
            layer?.cornerRadius = drawsBackdrop ? 11 : 0
        }
    }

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
        _ = ArcTooltipAnchorView.attach(to: close, help: "Dismiss")
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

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

    /// Slides up from under the dock and fades in (the ready card); the updated card overrides.
    func appear() {
        guard let layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = 14
        move.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [fade, move]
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

/// Arc's newer update pill (#2002, UpdatePill): "New Cra Version Available" in a pill above the space dock that opens
/// upward under the pointer into a black card, with the Automatic Updates checkbox and a Restart and Update button in
/// the space's own colours where the pill was, and closes into the pill when the pointer leaves it. The view is as
/// tall as the open card; the sidebar keeps only the pill's room, so the open card lies over the list's last rows,
/// and closed, the empty part above the pill takes no clicks and no hover.
@MainActor
final class ReadyCard: BannerCard {
    static var height: CGFloat { UpdatePill.cardHeight }
    private let shape = CALayer()
    private let title = NSTextField.sidebarLabel(size: 12, weight: .medium)
    private let divider = CALayer()
    let checkbox = UpdateCheckbox()
    let button = UpdateGradientButton()
    private(set) var isOpen = false
    private var dark = true
    /// The open and close (UpdatePill.springResponse): a curve that runs a little past the end and back.
    private static let curve = CAMediaTimingFunction(controlPoints: 0.3, 1.25, 0.45, 1)

    init() {
        super.init(frame: .zero)
        drawsBackdrop = false
        shape.cornerRadius = UpdatePill.cardRadius
        shape.cornerCurve = .continuous
        shape.borderWidth = 1
        layer?.addSublayer(shape)
        title.stringValue = UpdatePill.title
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        divider.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        addSubview(title)
        addSubview(checkbox)
        addSubview(button)
        layer?.addSublayer(divider)
        close.isHidden = true
        checkbox.onToggle = { on in
            SoftwareUpdater.shared.automaticallyUpdates = on
            CraLog.note("update pill: Automatic Updates \(on ? "on" : "off")")
        }
        button.title = UpdatePill.button
        button.onPress = {
            CraLog.note("update pill: Restart and Update")
            if let notice = SoftwareUpdater.shared.notice { SoftwareUpdater.shared.act(on: notice) }
        }
        setOpen(false, animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        dark = p.dark
        button.colors = p.buttonColors
        button.darkText = p.buttonTextDark
        paint()
    }

    /// The pill's look closed (a faint fill of the sidebar's text colour with a lighter rim), Arc's black card open.
    private func paint() {
        let pillFill = dark ? NSColor.white.withAlphaComponent(0.1) : NSColor.black.withAlphaComponent(0.06)
        let pillRim = dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)
        let card = NSColor(srgbRed: 0.016, green: 0.016, blue: 0.03, alpha: 0.98)
        shape.backgroundColor = (isOpen ? card : pillFill).cgColor
        shape.borderColor = (isOpen ? NSColor.white.withAlphaComponent(0.06) : pillRim).cgColor
        title.textColor = isOpen || dark ? NSColor.white.withAlphaComponent(0.92) : (palette?.title ?? .labelColor)
        checkbox.isOn = SoftwareUpdater.shared.automaticallyUpdates
    }

    private func place() {
        let w = bounds.width
        let r = isOpen ? UpdatePill.card(width: w) : UpdatePill.pill(width: w)
        shape.frame = r
        // The title rides the top of the shape: in the pill's middle closed, in the card's title band open.
        let lh = title.intrinsicContentSize.height
        let band = isOpen ? UpdatePill.titleBand : UpdatePill.pillHeight
        title.frame = NSRect(x: 10, y: r.minY + (band - lh) / 2, width: max(0, w - 20), height: lh)
        divider.frame = CGRect(x: 0, y: UpdatePill.titleBand, width: w, height: 1)
        let cs = checkbox.fittingSize
        checkbox.frame = NSRect(x: ((w - cs.width) / 2).rounded(), y: (UpdatePill.titleBand + UpdatePill.button(width: w).minY - cs.height) / 2,
                                width: cs.width, height: cs.height)
        button.frame = UpdatePill.button(width: w)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
    }

    /// Opens or closes, with the pill's spring, or at once.
    func setOpen(_ open: Bool, animated: Bool) {
        guard open != isOpen || !animated else { return }
        isOpen = open
        let duration = animated ? UpdatePill.springResponse : 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(Self.curve)
        CATransaction.setDisableActions(!animated)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = Self.curve
            ctx.allowsImplicitAnimation = animated
            place()
            paint()
            divider.opacity = open ? 1 : 0
            for v in [checkbox, button] as [NSView] { (animated ? v.animator() : v).alphaValue = open ? 1 : 0 }
        }
        CATransaction.commit()
        if !open { button.pressed = false }
        CraLog.note("update pill \(open ? "opens" : "closes")")
    }

    /// Closed, only the pill takes the pointer; open, the whole card.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard (isOpen ? UpdatePill.card(width: bounds.width) : UpdatePill.pill(width: bounds.width)).contains(p) else { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    private func follow(_ event: NSEvent?) {
        let p = event.map { convert($0.locationInWindow, from: nil) }
        let open = UpdatePill.open(pointer: p, width: bounds.width, isOpen: isOpen)
        if open != isOpen { setOpen(open, animated: true) }
    }

    override func mouseEntered(with event: NSEvent) { follow(event) }
    override func mouseMoved(with event: NSEvent) { follow(event) }
    override func mouseExited(with event: NSEvent) { follow(nil) }

    /// For `cra://debug?updatePill`: open or closed, the shape's size, the button's frame, the switch and its colours.
    var debugReadout: String {
        let s = shape.frame, b = button.frame
        return String(format: "%@ shape %.0fx%.0f button %.0f,%.0f %.0fx%.0f automatic %@ colours %@ text %@",
                      isOpen ? "open" : "closed", s.width, s.height, b.minX, b.minY, b.width, b.height,
                      checkbox.isOn ? "on" : "off", button.colors.map(Self.hex).joined(separator: ","), button.darkText ? "dark" : "white")
    }

    private static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int((s.redComponent * 255).rounded()), Int((s.greenComponent * 255).rounded()),
                      Int((s.blueComponent * 255).rounded()))
    }
}

/// Arc's "Automatic Updates" checkbox on the open update card: a 12 pt box and the label, grey until the pointer is on
/// it. A click toggles it.
@MainActor
final class UpdateCheckbox: NSView {
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true } } }
    var onToggle: (Bool) -> Void = { _ in }
    private let label = NSTextField.sidebarLabel(size: 12)
    private var hovering = false { didSet { if hovering != oldValue { refresh() } } }
    private static let box: CGFloat = 12, gap: CGFloat = 6

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.stringValue = UpdatePill.checkbox
        addSubview(label)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The label's own width: a sidebar label's frame reaches SidebarText.inset past its text on each side.
    private var labelWidth: CGFloat { ceil(label.attributedStringValue.size().width) + 2 * SidebarText.inset }

    override var fittingSize: NSSize {
        NSSize(width: Self.box + Self.gap + labelWidth - 2 * SidebarText.inset, height: max(Self.box, label.intrinsicContentSize.height))
    }

    private func refresh() {
        label.textColor = NSColor.white.withAlphaComponent(hovering ? 0.85 : 0.6)
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let lh = label.intrinsicContentSize.height
        label.frame = NSRect(x: Self.box + Self.gap - SidebarText.inset, y: (bounds.height - lh) / 2, width: labelWidth, height: lh)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = NSRect(x: 0.5, y: (bounds.height - Self.box) / 2 + 0.5, width: Self.box - 1, height: Self.box - 1)
        let box = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
        if isOn {
            NSColor.white.withAlphaComponent(0.9).setFill()
            box.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: r.minX + 2.6, y: r.midY + 0.2))
            tick.line(to: NSPoint(x: r.minX + 4.8, y: r.midY + 2.4))
            tick.line(to: NSPoint(x: r.maxX - 2.4, y: r.midY - 2.4))
            tick.lineWidth = 1.6
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.black.setStroke()
            tick.stroke()
        } else {
            NSColor.white.withAlphaComponent(hovering ? 0.7 : 0.5).setStroke()
            box.lineWidth = 1
            box.stroke()
        }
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
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        isOn.toggle()
        onToggle(isOn)
    }
}

/// Arc's Restart and Update button: the space's colours drifting slowly across it, white text, and a press that
/// shrinks it about its middle. Its label is drawn in the same layer as the colours, so the press shrinks both.
@MainActor
final class UpdateGradientButton: NSView {
    var title = "" { didSet { text.string = title } }
    var colors: [NSColor] = [] { didSet { if colors != oldValue { paint() } } }
    var darkText = false { didSet { if darkText != oldValue { paint() } } }
    var onPress: () -> Void = {}
    var pressed = false {
        didSet {
            guard pressed != oldValue else { return }
            let s = pressed ? UpdatePill.pressScale : 1
            CATransaction.begin()
            CATransaction.setAnimationDuration(pressed ? 0.1 : 0.2)
            body.transform = CATransform3DMakeScale(s, s, 1)
            CATransaction.commit()
        }
    }
    private let body = CALayer()
    private let gradient = CAGradientLayer()
    private let text = CATextLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        body.cornerRadius = UpdatePill.buttonRadius
        body.cornerCurve = .continuous
        body.masksToBounds = true
        gradient.startPoint = CGPoint(x: 0, y: 0.45)
        gradient.endPoint = CGPoint(x: 1, y: 0.55)
        gradient.actions = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull()]
        text.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        text.fontSize = 12
        text.alignmentMode = .center
        text.truncationMode = .end
        text.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "foregroundColor": NSNull()]
        body.addSublayer(gradient)
        body.addSublayer(text)
        layer?.addSublayer(body)
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func paint() {
        let c = colors.isEmpty ? [NSColor.systemPurple, NSColor.systemPink] : colors
        // Three widths of colour, so the drift always covers the button.
        gradient.colors = (c + c + [c[0]]).map(\.cgColor)
        text.foregroundColor = (darkText ? NSColor.black.withAlphaComponent(0.85) : NSColor.white).cgColor
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.bounds = CGRect(origin: .zero, size: bounds.size)
        body.position = CGPoint(x: bounds.midX, y: bounds.midY)
        gradient.frame = CGRect(x: -bounds.width, y: 0, width: bounds.width * 3, height: bounds.height)
        let lh: CGFloat = 15
        text.frame = CGRect(x: 6, y: (bounds.height - lh) / 2, width: max(0, bounds.width - 12), height: lh)
        text.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        drift()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        text.contentsScale = window?.backingScaleFactor ?? 2
        if window == nil { gradient.removeAnimation(forKey: "drift") } else { drift() }
    }

    /// The colours drift a width to one side and back, slowly, as Arc's do.
    private func drift() {
        guard window != nil, bounds.width > 0, gradient.animation(forKey: "drift") == nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CABasicAnimation(keyPath: "transform.translation.x")
        a.fromValue = -bounds.width * 0.8
        a.toValue = bounds.width * 0.8
        a.duration = 4
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        gradient.add(a, forKey: "drift")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onPress() }
    }
}

// MARK: - Updated

/// Arc's newer "Update Complete!" card (#2002): black, the title centred on a 24 pt band with an ✕ and a hairline under
/// it, and Cra's rows 24 pt apart (See What's New, Sponsor Cra, Star on GitHub until it's clicked), grey until the
/// pointer is on them. Faint sparkles twinkle round the title, as in the recording.
@MainActor
final class UpdatedCard: BannerCard {
    static func height(rows: Int) -> CGFloat { CGFloat(UpdatedCardRow.cardHeight(rows: rows)) }
    var height: CGFloat { Self.height(rows: rows.count) }
    private let title = NSTextField.sidebarLabel(size: 12, weight: .semibold)
    private let divider = CALayer()
    private let sparkles = SparklesView()
    private let rows: [UpdatedRowView]

    init(rows kinds: [UpdatedCardRow]) {
        rows = kinds.map { kind in
            UpdatedRowView(symbol: kind.symbol, text: kind.title) {
                let u = SoftwareUpdater.shared
                switch kind {
                case .whatsNew: u.openReleaseNotes()
                case .star: u.openRepository()
                case .sponsor: u.openSponsors()
                }
            }
        }
        super.init(frame: .zero)
        drawsBackdrop = false
        layer?.backgroundColor = NSColor(srgbRed: 0.008, green: 0.008, blue: 0.02, alpha: 0.98).cgColor
        layer?.cornerRadius = UpdatePill.cardRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        title.stringValue = UpdatedCardRow.cardTitle
        title.alignment = .center
        divider.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        close.image = SidebarSymbols.image("xmark", size: 10, weight: .medium)
        layer?.addSublayer(divider)
        addSubview(sparkles)
        addSubview(title)
        for r in rows { addSubview(r) }
        addSubview(close, positioned: .above, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        title.textColor = NSColor.white.withAlphaComponent(0.95)
        sparkles.color = NSColor.white.withAlphaComponent(0.7)
        close.contentTintColor = NSColor.white.withAlphaComponent(hovering ? 0.55 : 0.35)
    }

    override func hoverChanged() {
        super.hoverChanged()
        close.contentTintColor = NSColor.white.withAlphaComponent(hovering ? 0.55 : 0.35)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, band = CGFloat(UpdatedCardRow.titleBand)
        let lh = title.intrinsicContentSize.height
        title.frame = NSRect(x: 24, y: (band - lh) / 2, width: max(0, w - 48), height: lh)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        divider.frame = CGRect(x: 0, y: band, width: w, height: 1)
        CATransaction.commit()
        sparkles.frame = NSRect(x: w / 2 - 70, y: 0, width: 140, height: band)
        close.frame = NSRect(x: w - 8 - 14, y: (band - 14) / 2, width: 14, height: 14)
        for (i, r) in rows.enumerated() {
            let mid = CGFloat(UpdatedCardRow.firstRowMiddle + Double(i) * UpdatedCardRow.rowPitch)
            r.frame = NSRect(x: 0, y: mid - 12, width: w, height: 24)
        }
    }

    /// Fades in and settles from a touch smaller.
    override func appear() {
        guard let layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.96
        grow.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [fade, grow]
        group.duration = 0.3
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(group, forKey: "appear")
        sparkles.start()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { sparkles.start() } else { sparkles.stop() }
    }

    override func mouseUp(with event: NSEvent) { _ = handleClose(event) }

    /// For `cra://debug?updatedCard`: each row's middle below the card's top.
    var debugRows: String { rows.map { String(format: "%.1f", Double($0.frame.midY)) }.joined(separator: ",") }
}

/// A row of the "Update Complete!" card: an icon 9 pt in and its label 27 pt in, grey, white under the pointer with a
/// light sweeping across the label, as in Arc's recording. The whole row is the link.
@MainActor
final class UpdatedRowView: NSView {
    private let icon = NSImageView()
    private let label = NSTextField.sidebarLabel(size: 12)
    private let sweep = CAGradientLayer()
    private let action: () -> Void
    private(set) var hovering = false { didSet { if hovering != oldValue { refresh() } } }

    init(symbol: String, text: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        icon.image = SidebarSymbols.image(symbol, size: 12, weight: .medium)
        icon.imageScaling = .scaleNone
        label.stringValue = text
        label.wantsLayer = true
        addSubview(icon)
        addSubview(label)
        sweep.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        sweep.opacity = 0
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func refresh() {
        let c = NSColor.white.withAlphaComponent(hovering ? 0.95 : 0.55)
        icon.contentTintColor = c
        label.textColor = c
        guard hovering, let l = label.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // A band of light crosses the label once as the pointer comes onto it.
        if sweep.superlayer == nil { l.addSublayer(sweep) }
        sweep.compositingFilter = "overlayBlendMode"
        sweep.frame = CGRect(x: -l.bounds.width * 0.5, y: 0, width: l.bounds.width * 0.5, height: l.bounds.height)
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = -l.bounds.width * 0.25
        a.toValue = l.bounds.width * 1.25
        let o = CAKeyframeAnimation(keyPath: "opacity")
        o.values = [0, 0.7, 0.7, 0]
        o.keyTimes = [0, 0.2, 0.8, 1]
        let g = CAAnimationGroup()
        g.animations = [a, o]
        g.duration = 0.6
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        sweep.add(g, forKey: "sweep")
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        icon.frame = NSRect(x: 9 - 2, y: (h - 16) / 2, width: 16, height: 16)
        let lh = label.intrinsicContentSize.height
        let lw = min(ceil(label.attributedStringValue.size().width) + 2 * SidebarText.inset, max(0, bounds.width - 27 - 8))
        label.frame = NSRect(x: 27 - SidebarText.inset, y: (h - lh) / 2, width: lw, height: lh)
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
        if share { app.main.showToast("Thanks! Usage stats are on") }
    }

    init() {
        rows = [BannerRow(symbol: "chart.bar", text: "Share usage stats") { SharingCard.answer(share: true) },
                BannerRow(symbol: "lock", text: "What’s sent") {
                    guard let app = NSApp.delegate as? AppDelegate else { return }
                    app.store.createTab(url: SiteLinks.tagged("https://crabrowser.app/privacy", from: .sharingCard), select: true)
                    app.main.showWindow(nil)
                }]
        super.init(frame: .zero)
        title.stringValue = "Help improve Cra"
        subtitle.stringValue = "Anonymous, never the sites you visit"
        subtitle.lineBreakMode = .byTruncatingTail
        close.image = SidebarSymbols.image("xmark", size: 12, weight: .regular)
        addSubview(title)
        addSubview(subtitle)
        for r in rows { addSubview(r) }
        addSubview(close, positioned: .above, relativeTo: nil)
        CraLog.note("sharing: the sidebar card asks")
    }

    required init?(coder: NSCoder) { fatalError() }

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

    func start() {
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
            group.repeatCount = .infinity
            group.beginTime = now + s.delay
            group.fillMode = .backwards
            l.add(group, forKey: "twinkle")
        }
    }

    func stop() { for l in layers { l.removeAnimation(forKey: "twinkle") } }
}
