import AppKit

extension GroupColor {
    /// The tone of a group's name and chevron over a dark or a light space; nil for neutral, which keeps the row's own.
    func titleColor(dark: Bool) -> NSColor? { tones(dark: dark).title.map { NSColor(displayP3: $0) } }

    /// The box's fill over a dark or a light space: an open group's card, and the box a closed one gets.
    func boxFill(dark: Bool) -> NSColor {
        let t = tones(dark: dark)
        return NSColor(displayP3: t.box, alpha: t.boxAlpha)
    }
}

/// Dia's row of 8 color swatches at the top of a group's menu, on Open folders on cards (GroupColor): each 18 pt
/// across, 27 pt from the next, the color the group draws ringed in the accent color with a gap, and no names. A click
/// on a swatch picks its color and closes the menu, in a group inside a group too, whose ring marks the color it
/// inherits until it has its own (GroupColor.drawn). A second click on the group's own color removes it, and under the
/// pointer that swatch shows a small × for it (GroupColor.removes), Cra's own. On whole points, so every edge lands on a
/// pixel. Dia's look of a swatch under the pointer waits for a measurement on a running Dia; until then only the ×
/// shows there.
final class GroupColorSwatches: NSView {
    static let diameter: CGFloat = 18
    static let pitch: CGFloat = 27
    /// The ring's gap to the swatch and its line.
    static let gap: CGFloat = 2
    static let line: CGFloat = 2
    /// The × on the swatch a click removes: its arms' span across and their line.
    static let cross: CGFloat = 7
    static let crossLine: CGFloat = 1.5
    /// The room left and right of the row, and above and below the rings.
    static let side: CGFloat = 12
    static let edge: CGFloat = 3

    private final class Swatch: NSView {
        let color: GroupColor
        let dot = CALayer()
        let ring = CALayer()
        /// The × shown under the pointer on the swatch whose click removes the group's own color.
        let cross = CAShapeLayer()
        let removes: Bool
        var pick: ((GroupColor) -> Void)?

        init(_ color: GroupColor, removes: Bool, frame: NSRect) {
            self.color = color
            self.removes = removes
            super.init(frame: frame)
            wantsLayer = true
            let d = GroupColorSwatches.diameter, out = GroupColorSwatches.gap + GroupColorSwatches.line
            dot.frame = NSRect(x: out, y: out, width: d, height: d)
            dot.cornerRadius = d / 2
            dot.borderWidth = 1
            ring.frame = bounds
            ring.cornerRadius = bounds.width / 2
            ring.borderWidth = GroupColorSwatches.line
            let arm = GroupColorSwatches.cross / 2, path = CGMutablePath()
            path.move(to: CGPoint(x: d / 2 - arm, y: d / 2 - arm)); path.addLine(to: CGPoint(x: d / 2 + arm, y: d / 2 + arm))
            path.move(to: CGPoint(x: d / 2 - arm, y: d / 2 + arm)); path.addLine(to: CGPoint(x: d / 2 + arm, y: d / 2 - arm))
            cross.frame = dot.frame
            cross.path = path
            cross.lineWidth = GroupColorSwatches.crossLine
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
            setAccessibilityLabel(color.rawValue.capitalized)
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

        /// The dot in Dia's swatch for a dark or a light menu, the hairline round it, so a dark swatch reads on a dark
        /// menu, and the ring, in this appearance's tones.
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

        override func accessibilityPerformPress() -> Bool {
            guard let pick else { return false }
            pick(color)
            return true
        }
    }

    private let swatches: [Swatch]

    /// `current`, the color the group draws, is ringed; `own`, the group's own color, is the one a click removes, so
    /// its swatch shows the × under the pointer. `pick` gets the color clicked.
    init(current: GroupColor, own: GroupColor?, pick: @escaping (GroupColor) -> Void) {
        let ring = Self.diameter + 2 * (Self.gap + Self.line)
        swatches = GroupColor.allCases.enumerated().map { i, color in
            Swatch(color, removes: GroupColor.removes(color, own: own),
                   frame: NSRect(x: Self.side + CGFloat(i) * Self.pitch, y: Self.edge, width: ring, height: ring))
        }
        let width = 2 * Self.side + CGFloat(swatches.count - 1) * Self.pitch + ring
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: ring + 2 * Self.edge))
        for s in swatches {
            s.ring.isHidden = s.color != current
            // VoiceOver hears which color the ring marks.
            s.setAccessibilitySelected(s.color == current)
            s.pick = { [weak self] color in
                pick(color)
                self?.enclosingMenuItem?.menu?.cancelTracking()
            }
            addSubview(s)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Color")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        swatches.forEach { $0.paint() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        swatches.forEach { $0.paint() }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let s = swatches.first(where: { $0.frame.contains(point) }) else { return }
        s.pick?(s.color)
    }

    /// The row a menu reads as: "Colors <count> ring=<color>", the color whose ring shows, then " x=<color>" for the
    /// swatch that shows the × under the pointer, as a click on it removes the group's own color.
    var debugReadout: String {
        "Colors \(swatches.count) ring=\(swatches.first { !$0.ring.isHidden }?.color.rawValue ?? "none")"
            + (swatches.first { $0.removes }.map { " x=\($0.color.rawValue)" } ?? "")
    }

    /// Tests without the pointer: the swatch named `name` picked, as a click on it does. False for no such swatch.
    func debugPick(_ name: String) -> Bool {
        guard let s = swatches.first(where: { $0.color.rawValue == name }) else { return false }
        s.pick?(s.color)
        return true
    }
}
