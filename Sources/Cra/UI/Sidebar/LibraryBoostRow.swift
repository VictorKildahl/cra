import AppKit

/// A boost on Library ▸ Boosts, as Arc 1.172.1 draws it (Victor's Arc, 8 Nov 2026, 2x stills):
/// the site's icon on a 44 pt light tile with a white rim, the boost's name (14 pt) over its site;
/// under the pointer a rounded card and a 36 × 24 pt switch 10 pt from the right (on: the theme's
/// dark shade with a light knob). A boost that's off keeps its row but its tile dims under a
/// diagonal stroke. A click opens its site in a Peek with the Boost's editor beside the card, as Arc 1.178 does
/// (Boost.libraryOpen). Right-click: Rename, Delete; on a Boost built into Cra, Turn Off or Turn On.
final class BoostRowCell: NSView, NSTextFieldDelegate {
    private static let tileCorner: CGFloat = 10
    private let card = FlippedView()
    private let tile = NSView()
    private let icon = NSImageView()
    private let strike = CAShapeLayer()
    private let strikeHalo = CAShapeLayer()
    private let title = NSTextField.sidebarLabel(size: 14)
    private let detail = NSTextField.sidebarLabel(size: 12)
    private let toggle = BoostSwitch()
    private var editor: NSTextField?
    private var boost: Boost?
    /// Scenarios (cra://debug?libraryBoostSwitch): how many times a row's switch slid to its new state rather than
    /// jumping there.
    static var debugSwitchSlides = 0
    private var ink = NSColor.black
    private var hoverFill = NSColor.clear
    private var hovering = false { didSet { if hovering != oldValue { refresh() } } }
    private var downAt: NSPoint?
    var open: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.cornerCurve = .continuous
        addSubview(card)
        tile.wantsLayer = true
        tile.layer?.cornerRadius = Self.tileCorner
        tile.layer?.cornerCurve = .continuous
        tile.layer?.borderWidth = 3
        tile.layer?.borderColor = NSColor.white.cgColor
        tile.layer?.backgroundColor = NSColor(white: 0.93, alpha: 1).cgColor
        tile.layer?.shadowColor = NSColor.black.cgColor
        tile.layer?.shadowOpacity = 0.12
        tile.layer?.shadowRadius = 2
        tile.layer?.shadowOffset = CGSize(width: 0, height: -1)
        icon.imageScaling = .scaleProportionallyUpOrDown
        tile.addSubview(icon)
        strikeHalo.lineCap = .round
        strikeHalo.lineWidth = 6.5
        strikeHalo.strokeColor = NSColor.white.withAlphaComponent(0.55).cgColor
        strike.lineCap = .round
        strike.lineWidth = 3.5
        card.addSubview(tile)
        card.addSubview(title)
        card.addSubview(detail)
        card.addSubview(toggle)
        tile.layer?.addSublayer(strikeHalo)
        tile.layer?.addSublayer(strike)
        toggle.onFlip = { [weak self] in self?.flip() }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ b: Boost, icon image: NSImage?, ink: NSColor, hoverFill: NSColor, tint: NSColor, knob: NSColor) {
        let sameBoost = boost?.id == b.id
        boost = b
        self.ink = ink
        self.hoverFill = hoverFill
        icon.image = image ?? NSImage(systemSymbolName: "paintbrush.pointed", accessibilityDescription: nil)
        icon.contentTintColor = image == nil ? NSColor.black.withAlphaComponent(0.5) : nil
        title.stringValue = b.name
        title.lineBreakMode = .byTruncatingTail
        title.textColor = ink.withAlphaComponent(0.85)
        detail.stringValue = b.host
        detail.textColor = ink.withAlphaComponent(0.5)
        toggle.set(on: b.enabled, tint: tint, knob: knob, ink: ink, sameBoost: sameBoost)
        setAccessibilityLabel("\(b.name), \(b.host)\(b.enabled ? "" : ", off")")
        refresh()
        needsLayout = true
    }

    private func refresh() {
        guard let b = boost else { return }
        card.layer?.backgroundColor = (hovering || editor != nil ? hoverFill : .clear).cgColor
        toggle.isHidden = !(hovering || editor != nil)
        tile.alphaValue = 1
        icon.alphaValue = b.enabled ? 1 : 0.5
        strike.isHidden = b.enabled
        strikeHalo.isHidden = b.enabled
        strike.strokeColor = NSColor.black.withAlphaComponent(0.5).cgColor
    }

    private func flip() {
        guard let b = boost else { return }
        BoostStore.shared.setEnabled(b.id, !b.enabled)
    }

    // MARK: Rename (Arc: in place)

    func beginRename() {
        guard let b = boost, editor == nil else { return }
        let f = NSTextField(string: b.name)
        f.font = title.font
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.textColor = title.textColor
        f.delegate = self
        f.frame = title.frame
        card.addSubview(f)
        editor = f
        title.isHidden = true
        window?.makeFirstResponder(f)
        f.currentEditor()?.selectAll(nil)
        refresh()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let f = editor, var b = boost else { return }
        let name = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        editor = nil
        f.removeFromSuperview()
        title.isHidden = false
        if !name.isEmpty, name != b.name {
            b.name = name
            BoostStore.shared.update(b)
        }
        refresh()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)), let f = editor {
            f.stringValue = boost?.name ?? ""
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    // MARK: Layout and pointer

    override func layout() {
        super.layout()
        // Match the horizontal margins of Downloads and Archived Tabs.
        card.frame = bounds.insetBy(dx: 8, dy: 0).offsetBy(dx: -1, dy: 0)
        let h = card.bounds.height, t: CGFloat = 44
        tile.frame = NSRect(x: 6, y: ((h - t) / 2).rounded(), width: t, height: t)
        icon.frame = NSRect(x: (t - 22) / 2, y: (t - 22) / 2, width: 22, height: 22)
        let line = CGMutablePath()
        line.move(to: CGPoint(x: 9, y: t - 9))
        line.addLine(to: CGPoint(x: t - 9, y: 9))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strike.frame = tile.bounds
        strike.path = line
        strikeHalo.frame = tile.bounds
        strikeHalo.path = line
        tile.layer?.shadowPath = CGPath(roundedRect: tile.bounds, cornerWidth: Self.tileCorner,
                                       cornerHeight: Self.tileCorner, transform: nil)
        CATransaction.commit()
        toggle.frame = NSRect(x: card.bounds.width - 10 - 36, y: ((h - 24) / 2).rounded(), width: 36, height: 24)
        let x = tile.frame.maxX + 8
        let right = toggle.isHidden ? card.bounds.width - 8 : toggle.frame.minX - 8
        let top = (h - 34) / 2
        title.frame = NSRect(x: x - SidebarText.inset, y: top, width: max(0, right - x) + 2 * SidebarText.inset, height: 17)
        detail.frame = NSRect(x: x - SidebarText.inset, y: top + 19, width: max(0, right - x) + 2 * SidebarText.inset, height: 15)
        editor?.frame = title.frame
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer(options: [.activeInActiveApp, .inVisibleRect])
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsLayout = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsLayout = true }
    /// A scenario's click reaches the row in a window behind others, as the switch's does.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { event.map(TestGesture.posted) == true }
    /// The card, tile and labels only draw: a press on them is the row's (and so is its first-mouse question), the switch
    /// and the rename field keep theirs.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit.isDescendant(of: toggle) || editor.map(hit.isDescendant(of:)) == true { return hit }
        return self
    }
    override func mouseDown(with event: NSEvent) { downAt = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        defer { downAt = nil }
        guard downAt != nil, editor == nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        open()
    }
}

/// Arc's switch on a boost row: a 36 × 24 pt capsule, the knob 18 pt, 3 pt in.
private final class BoostSwitch: NSView {
    var onFlip: () -> Void = {}
    private let knob = CALayer()
    private var on = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(knob)
        knob.shadowColor = NSColor.black.cgColor
        knob.shadowOpacity = 0.2
        knob.shadowRadius = 1
        knob.shadowOffset = CGSize(width: 0, height: -0.5)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(L10n.tr("Boost on"))
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(on: Bool, tint: NSColor, knob color: NSColor, ink: NSColor, sameBoost: Bool) {
        let changed = self.on != on
        let animate = changed && sameBoost && window != nil && !isHiddenOrHasHiddenAncestor && !ReduceMotion.isOn
        let oldX = knob.presentation()?.position.x ?? knob.position.x
        let oldFill = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
        self.on = on
        let fill = (on ? tint : ink.withAlphaComponent(0.16)).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = fill
        knob.backgroundColor = color.cgColor
        CATransaction.commit()
        needsLayout = true
        if !bounds.isEmpty { layoutSubtreeIfNeeded() }
        if changed || !sameBoost {
            knob.removeAnimation(forKey: "position.x")
            layer?.removeAnimation(forKey: "backgroundColor")
        }
        if animate {
            BoostRowCell.debugSwitchSlides += 1
            animateChange(on: knob, key: "position.x", from: oldX, to: knob.position.x)
            if let layer, let oldFill {
                animateChange(on: layer, key: "backgroundColor", from: oldFill, to: fill)
            }
        }
        setAccessibilityValue(on)
    }

    private func animateChange(on layer: CALayer, key: String, from: Any, to: Any) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 0.15
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: key)
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer?.cornerRadius = bounds.height / 2
        let d = bounds.height - 6
        knob.cornerRadius = d / 2
        knob.frame = NSRect(x: on ? bounds.width - 3 - d : 3, y: 3, width: d, height: d)
    }

    /// A press a test posted (`TestGesture.posted`) is taken, as on Today's Clear: a test copy behind other apps lost
    /// the click to AppKit's first mouse and the switch never flipped. A real click is unchanged.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { event.map(TestGesture.posted) == true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onFlip() }
    }
    override func accessibilityPerformPress() -> Bool { onFlip(); return true }
}

extension BoostRowCell: PointerHovering {
    var pointerHovered: Bool { hovering }
    var pointerHoverNeedsActiveApp: Bool { true }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        needsLayout = true
    }
}
