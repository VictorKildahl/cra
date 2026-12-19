import AppKit
import SwiftUI

/// The sidebar leaves room above the Space dock for one notice at a time.
@MainActor
final class UpdateBannerView: NSView {
    private enum Kind: Equatable {
        case update(UpdateCard.Content)
        case sharing
    }

    static var isShown: Bool { kind != nil }

    /// The 8 pt gap above the card and its resting height.
    static var preferredHeight: CGFloat {
        switch kind {
        case .update(.offer)?: return 8 + UpdateNotice.pillHeight
        case .update(.summary(let rows))?: return 8 + UpdatedCardRow.cardHeight(rows: rows.count)
        case .sharing?: return 8 + SharingCard.height
        case nil: return 0
        }
    }

    private static var kind: Kind? {
        let u = SoftwareUpdater.shared
        if let n = u.notice { return .update(.offer(n)) }
        if u.updatedTo != nil { return .update(.summary(u.updatedRows)) }
        if let app = NSApp.delegate as? AppDelegate,
           SharingPrompt.shows(app.store.settings, mayReport: SharingService.shared.mayReport, onboarding: app.isOnboarding) {
            return .sharing
        }
        return nil
    }

    var colors = SidebarColors() { didSet { if colors != oldValue { refresh() } } }
    var themeColor: String? { didSet { if themeColor != oldValue { refresh() } } }
    private var shown: Kind?
    private var card: SharingCard?
    private var update: NSHostingView<UpdateCard>?

    var overhang: CGFloat {
        guard case .update(.offer)? = Self.kind else { return 0 }
        return UpdateNotice.expandedHeight - UpdateNotice.pillHeight
    }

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
        update?.removeFromSuperview()
        update = nil
        card?.removeFromSuperview()
        card = nil
        switch kind {
        case .update(let content):
            let host = NSHostingView(rootView: UpdateCard(content: content, dark: colors.isDark, accent: palette.updateButton))
            host.sizingOptions = []
            update = host
            addSubview(host)
        case .sharing:
            let c = SharingCard()
            c.onClose = { SharingCard.answer(share: false) }
            addSubview(c)
            card = c
            c.apply(palette)
            if !wasShown { c.appear() }
        case nil: break
        }
        needsLayout = true
    }

    private var palette: BannerPalette { BannerPalette(colors: colors, themeColor: themeColor) }

    private func refresh() {
        if let update {
            var view = update.rootView
            view.dark = colors.isDark
            view.accent = palette.updateButton
            update.rootView = view
        }
        card?.apply(palette)
    }

    override func layout() {
        super.layout()
        let frame = NSRect(x: 8, y: 8, width: max(0, bounds.width - 16), height: max(0, bounds.height - 8))
        update?.frame = frame
        card?.frame = frame
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The clear space above the pill belongs to the tabs or player until it opens.
        guard var area = update?.frame ?? card?.frame else { return nil }
        if update?.rootView.expansion.isOpen == false {
            area.origin.y += overhang
            area.size.height -= overhang
        }
        guard area.contains(convert(point, from: superview)) else { return nil }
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
    let updateButton: NSColor
    let icon: NSColor
    let hoverIcon: NSColor
    let tile: NSColor
    let dark: Bool

    init(colors: SidebarColors, themeColor: String?) {
        dark = colors.isDark
        let c = HexColor.components(themeColor ?? "") ?? (0.55, 0.45, 0.75)
        let (h, s, measured) = SpaceTheme.hsb(c.r, c.g, c.b)
        func hsb(_ s: Double, _ v: Double, _ a: CGFloat = 1) -> NSColor {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s)), v: max(0, min(1, v)))
            return NSColor(srgbRed: o.0, green: o.1, blue: o.2, alpha: a)
        }
        // Arc's purple space (#9E6EC4): the card fades from white 94 % at its top-left to 58 %
        // toward the bottom right; text is a dark tint of the space (secondary 70 %, the ✕ 36 %);
        // icons the space colour, darker on hover.
        // On a pale space (a light grey, a yellow) those tones would vanish into the white card, so
        // the brightness they're built from is capped where the icon reaches the purple space's
        // contrast (luminance 0.21, about 4:1 on white). Arc's purple is untouched.
        func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        func iconLuminance(_ v: Double) -> Double {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s * 0.89)), v: max(0, min(1, v * 0.913)))
            return 0.2126 * lin(o.0) + 0.7152 * lin(o.1) + 0.0722 * lin(o.2)
        }
        var v = measured
        if iconLuminance(v) > 0.21 {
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
        // White type on the update button needs the same contrast in either appearance.
        updateButton = hsb(s, v * 0.86)
        icon = dark ? hsb(s * 0.55, 0.95) : hsb(s * 0.89, v * 0.913)
        hoverIcon = dark ? hsb(s * 0.4, 1) : hsb(s * 1.28, v * 0.78)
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

    /// Slides up from under the dock and fades in.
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
