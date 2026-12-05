import AppKit

extension GroupColor {
    /// The tone of a group's name and chevron over a dark or a light space; nil for neutral, which keeps the row's own.
    func titleColor(dark: Bool) -> NSColor? { tones(dark: dark).title.map { NSColor(displayP3: $0) } }

    /// The box's fill over a dark or a light space: an open group's card, and the box a closed one gets.
    func boxFill(dark: Bool) -> NSColor {
        let t = tones(dark: dark)
        return NSColor(displayP3: t.box, alpha: t.boxAlpha)
    }

    /// What VoiceOver reads for its swatch: Dia's color by name, a custom one as its hex.
    var accessibilityName: String { isCustom ? "Custom color \(rawValue)" : rawValue.capitalized }
}

/// One color's swatch: Dia's at the top of a group's menu (GroupColorSwatches), or a custom color's under Recent in the
/// ring's picker (GroupColorPicker). An 18 pt dot with a hairline round it, so a dark swatch reads on a dark menu, the
/// ring in the accent color with a gap when the group draws this color, and a small × under the pointer when a click
/// removes the group's own color (GroupColor.removes).
final class GroupColorSwatch: NSView {
    static let diameter: CGFloat = 18
    /// The ring's gap to the swatch and its line.
    static let gap: CGFloat = 2
    static let line: CGFloat = 2
    /// The × on the swatch a click removes: its arms' span across and their line.
    static let cross: CGFloat = 7
    static let crossLine: CGFloat = 1.5
    /// The swatch with its ring and gap, across.
    static let span = diameter + 2 * (gap + line)

    let color: GroupColor
    let dot = CALayer()
    let ring = CALayer()
    /// The × shown under the pointer on the swatch whose click removes the group's own color.
    let cross = CAShapeLayer()
    let removes: Bool
    var pick: ((GroupColor) -> Void)?

    init(_ color: GroupColor, removes: Bool, origin: NSPoint) {
        self.color = color
        self.removes = removes
        super.init(frame: NSRect(origin: origin, size: NSSize(width: Self.span, height: Self.span)))
        wantsLayer = true
        let d = Self.diameter, out = Self.gap + Self.line
        dot.frame = NSRect(x: out, y: out, width: d, height: d)
        dot.cornerRadius = d / 2
        dot.borderWidth = 1
        ring.frame = bounds
        ring.cornerRadius = bounds.width / 2
        ring.borderWidth = Self.line
        let arm = Self.cross / 2, path = CGMutablePath()
        path.move(to: CGPoint(x: d / 2 - arm, y: d / 2 - arm)); path.addLine(to: CGPoint(x: d / 2 + arm, y: d / 2 + arm))
        path.move(to: CGPoint(x: d / 2 - arm, y: d / 2 + arm)); path.addLine(to: CGPoint(x: d / 2 + arm, y: d / 2 - arm))
        cross.frame = dot.frame
        cross.path = path
        cross.lineWidth = Self.crossLine
        cross.lineCap = .round
        cross.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
        cross.isHidden = true
        layer?.addSublayer(dot)
        layer?.addSublayer(ring)
        layer?.addSublayer(cross)
        if removes {
            // A menu tracks the pointer while it is open, whether Cra is active or not.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(color.accessibilityName)
        if removes { setAccessibilityHelp("Removes the group's color") }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { showCross(true) }
    override func mouseExited(with event: NSEvent) { showCross(false) }

    private func showCross(_ shown: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cross.isHidden = !shown
        CATransaction.commit()
    }

    /// The ring shows on the color the group draws, and VoiceOver hears it.
    func ringed(_ on: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = !on
        CATransaction.commit()
        setAccessibilitySelected(on)
    }

    /// The dot in its swatch for a dark or a light menu, the hairline round it and the ring, in this appearance's tones.
    func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        dot.backgroundColor = NSColor(displayP3: color.swatch(dark: dark)).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.dot.borderColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
            self.ring.borderColor = NSColor.controlAccentColor.cgColor
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        paint()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    /// A click in the ring's picker counts while its window is not key yet, as on the picker's square and strip.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        guard let pick else { return false }
        pick(color)
        return true
    }

    /// Tests without the pointer: a left press and release at this swatch's middle, as the pointer's arrive. In a window,
    /// the ring's picker, they go through the window's sendEvent: its hit test, its first-click rule, and the release to
    /// the view that took the press. A menu that is built and not open has no window, so there they go to the view a hit
    /// test from the top of the row finds. Either way the swatch takes no click of its own, so the click picks a color
    /// only when the view that holds the swatch handles it.
    func debugClick() {
        let at = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        var root: NSView = self
        while let up = root.superview { root = up }
        let hit = window == nil ? root.hitTest(at) : nil
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                                             pressure: type == .leftMouseDown ? 1 : 0) else { return }
            if let window {
                window.sendEvent(e)
            } else if type == .leftMouseDown {
                hit?.mouseDown(with: e)
            } else {
                hit?.mouseUp(with: e)
            }
        }
    }
}

/// The ring after Dia's 8 swatches (CRA-81's mockups, Victor on Discussion #915): a multicolor ring the size of a swatch
/// that opens the picker for a color of the group's own (GroupColorPicker). When the group draws a custom color, its
/// middle holds that color and the accent ring marks it, as a swatch's does. It never removes a color: the picker's
/// Recent row does that.
final class GroupColorRingButton: NSView {
    /// The colored ring's line, and the gap between it and the custom color in its middle.
    static let wheelLine: CGFloat = 3
    static let middleGap: CGFloat = 1.5

    private let wheel = CAGradientLayer()
    private let middle = CALayer()
    let ring = CALayer()
    /// The custom color the group draws, shown in the middle; nil for none.
    let custom: GroupColor?
    var press: (() -> Void)?

    init(custom: GroupColor?, origin: NSPoint) {
        self.custom = custom
        let span = GroupColorSwatch.span
        super.init(frame: NSRect(origin: origin, size: NSSize(width: span, height: span)))
        wantsLayer = true
        let d = GroupColorSwatch.diameter, out = GroupColorSwatch.gap + GroupColorSwatch.line
        let disc = NSRect(x: out, y: out, width: d, height: d)
        wheel.frame = disc
        wheel.type = .conic
        wheel.startPoint = CGPoint(x: 0.5, y: 0.5)
        wheel.endPoint = CGPoint(x: 0.5, y: 0)
        let band = CAShapeLayer()
        band.frame = wheel.bounds
        band.path = CGPath(ellipseIn: wheel.bounds.insetBy(dx: Self.wheelLine / 2, dy: Self.wheelLine / 2), transform: nil)
        band.fillColor = nil
        band.strokeColor = NSColor.black.cgColor
        band.lineWidth = Self.wheelLine
        wheel.mask = band
        let inset = Self.wheelLine + Self.middleGap
        middle.frame = disc.insetBy(dx: inset, dy: inset)
        middle.cornerRadius = middle.frame.width / 2
        middle.isHidden = custom == nil
        ring.frame = bounds
        ring.cornerRadius = bounds.width / 2
        ring.borderWidth = GroupColorSwatch.line
        ring.isHidden = custom == nil
        layer?.addSublayer(wheel)
        layer?.addSublayer(middle)
        layer?.addSublayer(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Custom Color…")
        setAccessibilitySelected(custom != nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The hue wheel in Display P3, the custom color in the middle and the accent ring.
    func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wheel.colors = stride(from: 0.0, through: 1.0, by: 1.0 / 6).map { h in
            let c = SpaceTheme.rgb(h: h.truncatingRemainder(dividingBy: 1), s: 1, v: 1)
            return NSColor(displayP3: RGB(c.0, c.1, c.2)).cgColor
        }
        if let custom { middle.backgroundColor = NSColor(displayP3: custom.swatch(dark: true)).cgColor }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.ring.borderColor = NSColor.controlAccentColor.cgColor
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        paint()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let press else { return false }
        press()
        return true
    }
}

/// Dia's row of 8 color swatches at the top of a group's menu, on Open folders on cards (GroupColor), then the ring that
/// opens the picker for a color of the group's own (GroupColorRingButton): each 18 pt across, 27 pt from the next, the
/// color the group draws ringed in the accent color with a gap, and no names. A click on a swatch picks its color and
/// closes the menu, in a group inside a group too, whose ring marks the color it inherits until it has its own
/// (GroupColor.drawn). A second click on the group's own color removes it, and under the pointer that swatch shows a
/// small × for it (GroupColor.removes), Cra's own. A click on the ring closes the menu and opens the picker. On whole
/// points, so every edge lands on a pixel. Dia's look of a swatch under the pointer waits for a measurement on a running
/// Dia; until then only the × shows there.
final class GroupColorSwatches: NSView {
    static let pitch: CGFloat = 27
    /// The room left and right of the row, and above and below the rings.
    static let side: CGFloat = 12
    static let edge: CGFloat = 3

    private let swatches: [GroupColorSwatch]
    private let ringButton: GroupColorRingButton

    /// `current`, the color the group draws, is ringed, on the ring button when it is a custom color; `own`, the group's
    /// own color, is the one a click removes, so its swatch shows the × under the pointer. `pick` gets the color clicked,
    /// and `custom` is called once the menu has closed after a click on the ring.
    init(current: GroupColor, own: GroupColor?, pick: @escaping (GroupColor) -> Void, custom: @escaping () -> Void) {
        let span = GroupColorSwatch.span
        swatches = GroupColor.dias.enumerated().map { i, color in
            GroupColorSwatch(color, removes: GroupColor.removes(color, own: own),
                             origin: NSPoint(x: Self.side + CGFloat(i) * Self.pitch, y: Self.edge))
        }
        ringButton = GroupColorRingButton(custom: current.isCustom ? current : nil,
                                          origin: NSPoint(x: Self.side + CGFloat(swatches.count) * Self.pitch, y: Self.edge))
        let width = 2 * Self.side + CGFloat(swatches.count) * Self.pitch + span
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: span + 2 * Self.edge))
        for s in swatches {
            s.ringed(s.color == current)
            s.pick = { [weak self] color in
                pick(color)
                self?.enclosingMenuItem?.menu?.cancelTracking()
            }
            addSubview(s)
        }
        ringButton.press = { [weak self] in
            self?.enclosingMenuItem?.menu?.cancelTracking()
            // The picker opens once the menu has closed, so it does not open under a menu still tracking.
            DispatchQueue.main.async(execute: custom)
        }
        addSubview(ringButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Color")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if ringButton.frame.contains(point) { ringButton.press?(); return }
        guard let s = swatches.first(where: { $0.frame.contains(point) }) else { return }
        s.pick?(s.color)
    }

    /// The row a menu reads as: "Colors 8+custom ring=<color>", the color whose ring shows, a custom one as its hex on the
    /// ring button, then " x=<color>" for the swatch that shows the × under the pointer, as a click on it removes the
    /// group's own color.
    var debugReadout: String {
        let ringed = swatches.first { !$0.ring.isHidden }?.color ?? ringButton.custom
        return "Colors \(swatches.count)+custom ring=\(ringed?.rawValue ?? "none")"
            + (swatches.first { $0.removes }.map { " x=\($0.color.rawValue)" } ?? "")
    }

    /// Tests without the pointer: the swatch named `name` clicked, a left press and release at its middle
    /// (GroupColorSwatch.debugClick), or the ring pressed for "custom". False for no such swatch.
    func debugPick(_ name: String) -> Bool {
        if name == "custom" {
            ringButton.press?()
            return true
        }
        guard let s = swatches.first(where: { $0.color.rawValue == name }) else { return false }
        s.debugClick()
        return true
    }
}
