import AppKit

/// The picker the ring after Dia's 8 swatches opens beside a group (Open folders on cards; CRA-81's mockups, Victor on
/// Discussion #915): a Back button that opens the group's menu again, a saturation and brightness square over a hue
/// strip, the color's dot and its Display P3 hex, which takes a hex typed, "More Colors…" for the macOS color panel, and
/// under Recent the last custom colors picked (GroupColor.recents), the group's own first and ringed. A color is picked
/// when the square or the strip is let go, a hex is entered, the panel's control is let go, or a recent color is
/// clicked; a second click on the group's own color under Recent removes it, as on Dia's swatches. Every color is held
/// and drawn in Display P3, as the group draws it.
final class GroupColorPicker: NSView, NSTextFieldDelegate {
    static let width: CGFloat = 272
    static let pad: CGFloat = 12
    static let squareHeight: CGFloat = 132
    static let stripHeight: CGFloat = 12
    static let handle: CGFloat = 14
    /// The height without the Recent row, and what the row adds.
    static let baseHeight: CGFloat = 244
    static let recentHeight: CGFloat = 40

    /// The color shown, as hue, saturation and brightness of its Display P3 numbers.
    private var hue = 0.0, saturation = 0.0, brightness = 0.0
    private let state: () -> (own: GroupColor?, recents: [GroupColor])
    private let pick: (GroupColor?) -> Void
    private let resized: (NSSize) -> Void

    private let backButton: ClosureButton
    private let more: ClosureButton
    private let square = GroupColorSquare()
    private let strip = GroupColorHueStrip()
    private let dot = CALayer()
    private let hex = NSTextField()
    private let separator = CALayer()
    private let recentLabel = NSTextField(labelWithString: L10n.tr("Recent"))
    private var recentSwatches: [GroupColorSwatch] = []

    override var isFlipped: Bool { true }

    /// `start` is the color the picker opens on. `state` reads the group's own color and the recent colors after each
    /// pick; `pick` gets the color picked, or nil for a second click on the group's own color under Recent; `back` is the
    /// Back button; `resized` gets the picker's new size when the Recent row comes or goes.
    init(start: RGB, state: @escaping () -> (own: GroupColor?, recents: [GroupColor]), pick: @escaping (GroupColor?) -> Void,
         back: @escaping () -> Void, resized: @escaping (NSSize) -> Void) {
        self.state = state
        self.pick = pick
        self.resized = resized
        backButton = ClosureButton(symbol: "chevron.left", size: 13, weight: .semibold, tint: .secondaryLabelColor, onPress: back)
        more = ClosureButton(title: L10n.tr("More Colors…"), onPress: {})
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.baseHeight))
        wantsLayer = true
        let pad = Self.pad, inner = Self.width - 2 * pad

        backButton.frame = NSRect(x: 6, y: 8, width: 24, height: 24)
        backButton.setAccessibilityLabel(L10n.tr("Back"))
        backButton.toolTip = L10n.tr("Back")
        addSubview(backButton)

        let title = NSTextField(labelWithString: L10n.tr("Custom Color"))
        title.font = .systemFont(ofSize: 13, weight: .bold)
        title.alignment = .center
        title.frame = NSRect(x: 40, y: 11, width: Self.width - 80, height: 18)
        addSubview(title)

        square.frame = NSRect(x: pad, y: 40, width: inner, height: Self.squareHeight)
        square.changed = { [weak self] s, b, done in self?.moved(saturation: s, brightness: b, done: done) }
        addSubview(square)
        strip.frame = NSRect(x: pad, y: 40 + Self.squareHeight + 12, width: inner, height: Self.stripHeight)
        strip.changed = { [weak self] h, done in self?.moved(hue: h, done: done) }
        addSubview(strip)

        let rowY = strip.frame.maxY + 12
        dot.frame = NSRect(x: pad, y: rowY + 2, width: 20, height: 20)
        dot.cornerRadius = 10
        dot.borderWidth = 1
        layer?.addSublayer(dot)
        hex.frame = NSRect(x: pad + 28, y: rowY + 2, width: 84, height: 20)
        hex.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        hex.isBordered = false
        hex.drawsBackground = false
        hex.focusRingType = .none
        hex.textColor = .secondaryLabelColor
        hex.delegate = self
        hex.setAccessibilityLabel(L10n.tr("Hex value, Display P3"))
        addSubview(hex)
        more.onPress = { [weak self] in self?.openColorPanel() }
        more.frame.origin = NSPoint(x: Self.width - pad - more.frame.width, y: rowY + (24 - more.frame.height) / 2)
        addSubview(more)

        separator.frame = NSRect(x: pad, y: Self.baseHeight - 0.5, width: inner, height: 0.5)
        layer?.addSublayer(separator)
        recentLabel.font = .systemFont(ofSize: 13)
        recentLabel.textColor = .secondaryLabelColor
        recentLabel.sizeToFit()
        recentLabel.frame.origin = NSPoint(x: pad, y: Self.baseHeight + (Self.recentHeight - recentLabel.frame.height) / 2)
        addSubview(recentLabel)

        show(start)
        refreshRecents()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The color shown: its dot, its hex, the square at its hue and the handles where it lies.
    private var color: RGB {
        let c = SpaceTheme.rgb(h: hue, s: saturation, v: brightness)
        return RGB(c.0, c.1, c.2)
    }

    private func show(_ c: RGB) {
        let hsb = SpaceTheme.hsb(c.r, c.g, c.b)
        // A grey has no hue of its own: the strip keeps the one it shows.
        if hsb.s > 0.0001 { hue = hsb.h }
        (saturation, brightness) = (hsb.s, hsb.v)
        refresh()
    }

    private func refresh() {
        let c = color
        square.show(hue: hue, saturation: saturation, brightness: brightness, color: c)
        strip.show(hue: hue)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.backgroundColor = NSColor(displayP3: c).cgColor
        CATransaction.commit()
        hex.stringValue = GroupColor(p3: c).rawValue
    }

    private func moved(saturation s: Double, brightness b: Double, done: Bool) {
        (saturation, brightness) = (s, b)
        refresh()
        if done { picked(GroupColor(p3: color)) }
    }

    private func moved(hue h: Double, done: Bool) {
        hue = h
        refresh()
        if done { picked(GroupColor(p3: color)) }
    }

    /// A custom color picked: the group's own, and first under Recent.
    private func picked(_ c: GroupColor) {
        pick(c)
        refreshRecents()
    }

    /// The Recent row as it is now: the group's own custom color first, then the recent ones, at most 3; the group's
    /// own ringed, with the × under the pointer, as a second click on it removes it. No row while there are none.
    private func refreshRecents() {
        let (own, recents) = state()
        let shown = own.map { GroupColor.recents(recents, adding: $0) } ?? recents
        recentSwatches.forEach { $0.removeFromSuperview() }
        recentSwatches = shown.enumerated().map { i, c in
            let s = GroupColorSwatch(c, removes: GroupColor.removes(c, own: own),
                                     origin: NSPoint(x: recentLabel.frame.maxX + 12 + CGFloat(i) * GroupColorSwatches.pitch,
                                                     y: Self.baseHeight + (Self.recentHeight - GroupColorSwatch.span) / 2))
            s.ringed(c == own)
            s.pick = { [weak self] picked in self?.recentClicked(picked) }
            addSubview(s)
            return s
        }
        recentLabel.isHidden = shown.isEmpty
        let size = NSSize(width: Self.width, height: Self.baseHeight + (shown.isEmpty ? 0 : Self.recentHeight))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        separator.isHidden = shown.isEmpty
        CATransaction.commit()
        if frame.size != size {
            setFrameSize(size)
            resized(size)
        }
    }

    /// A recent color clicked: it becomes the group's own and the one shown, or a second click on the group's own
    /// removes it (GroupColor.clicked).
    private func recentClicked(_ c: GroupColor) {
        let clicked = GroupColor.clicked(c, own: state().own)
        if let clicked { show(clicked.swatch(dark: true)) }
        pick(clicked)
        refreshRecents()
    }

    private func openColorPanel() {
        GroupColorPanel.shared.show(color) { [weak self] c in
            self?.show(c)
            self?.picked(GroupColor(p3: c))
        }
    }

    /// Return in the hex field enters what is typed (entered).
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        entered(textView.string)
        return true
    }

    /// Editing that ends without Return, as when the picker closes or a click lands elsewhere while the hex field has
    /// the focus, picks nothing and puts the shown color's hex back: the hex shown is not a pick, so a group the picker
    /// opened on keeps the color it had, and a color removed under Recent stays removed.
    func controlTextDidEndEditing(_ obj: Notification) { refresh() }

    /// A hex entered, with or without its #, is the color picked; anything else puts the shown color's hex back.
    private func entered(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard let c = GroupColor(rawValue: text.hasPrefix("#") ? text.uppercased() : "#" + text.uppercased()), c.isCustom else {
            refresh()
            return
        }
        show(c.swatch(dark: true))
        picked(c)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        paint()
    }

    private func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.dot.borderColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
            self.separator.backgroundColor = NSColor.separatorColor.cgColor
        }
        CATransaction.commit()
    }

    /// cra://debug?groupColorPicker=: "color=<hex> recent=<colors|none> ring=<color|none> x=<color|none>
    /// focus=<hex|none>", the color shown, the Recent row left to right, the one ringed, the one whose × shows under the
    /// pointer, and whether the hex field is being edited, its text selected or its caret showing.
    var debugReadout: String {
        let recent = recentSwatches.map(\.color.rawValue)
        return "color=\(GroupColor(p3: color).rawValue) recent=\(recent.isEmpty ? "none" : recent.joined(separator: ","))"
            + " ring=\(recentSwatches.first { !$0.ring.isHidden }?.color.rawValue ?? "none")"
            + " x=\(recentSwatches.first { $0.removes }?.color.rawValue ?? "none")"
            + " focus=\(hex.currentEditor() == nil ? "none" : "hex")"
    }

    /// Tests without the pointer: `text` entered in the hex field, as typed and Return.
    func debugEnter(_ text: String) {
        hex.stringValue = text
        entered(text)
    }

    /// Tests without the pointer: `text` typed in the hex field, and the editing ended without Return, as the picker
    /// closing or a click elsewhere ends it.
    func debugType(_ text: String) {
        hex.stringValue = text
        controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: hex))
    }

    /// A click on a color under Recent. Its swatch takes no click of its own (GroupColorSwatches handles the menu's), so
    /// the mouse down and up come here through the responder chain; elsewhere they go on as before.
    override func mouseDown(with event: NSEvent) {
        if recentSwatch(at: event) == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let s = recentSwatch(at: event) else { return super.mouseUp(with: event) }
        s.pick?(s.color)
    }

    private func recentSwatch(at event: NSEvent) -> GroupColorSwatch? {
        let point = convert(event.locationInWindow, from: nil)
        return recentSwatches.first { $0.frame.contains(point) }
    }

    /// Tests without the pointer: the n-th color under Recent clicked, as a mouse down and up at its middle that the
    /// window sends on to the view under them, as a real click goes; false for none there.
    func debugRecent(_ n: Int) -> Bool {
        guard recentSwatches.indices.contains(n - 1), let window else { return false }
        let s = recentSwatches[n - 1]
        let at = convert(NSPoint(x: s.frame.midX, y: s.frame.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                             pressure: type == .leftMouseDown ? 1 : 0) else { return false }
            window.sendEvent(e)
        }
        return true
    }
}

/// The square of the ring's picker: saturation left to right and brightness bottom to top at the strip's hue, in
/// Display P3, with a handle where the color lies. A drag moves the color; letting go picks it.
private final class GroupColorSquare: NSView {
    private let base = CALayer()
    private let white = CAGradientLayer()
    private let black = CAGradientLayer()
    private let handle = CALayer()
    var changed: ((Double, Double, Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        white.startPoint = CGPoint(x: 0, y: 0.5)
        white.endPoint = CGPoint(x: 1, y: 0.5)
        white.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        // Black at the bottom, none at the top: the view is not flipped, so its layers start at the bottom.
        black.startPoint = CGPoint(x: 0.5, y: 0)
        black.endPoint = CGPoint(x: 0.5, y: 1)
        black.colors = [NSColor.black.cgColor, NSColor.black.withAlphaComponent(0).cgColor]
        handle.borderWidth = 2
        handle.borderColor = NSColor.white.cgColor
        handle.shadowOpacity = 0.3
        handle.shadowRadius = 1
        handle.shadowOffset = .zero
        for l in [base, white, black] { layer?.addSublayer(l) }
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L10n.tr("Saturation and brightness"))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The handle may sit on the edge, half outside the square, so it is on the picker's layer, not clipped by this one.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        superview?.layer?.addSublayer(handle)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [base, white, black] { l.frame = bounds }
        CATransaction.commit()
    }

    /// The square at `hue`, and the handle in `color` where the saturation and brightness lie, placed in the picker,
    /// which is flipped: its top is the square's brightest row.
    func show(hue: Double, saturation: Double, brightness: Double, color: RGB) {
        let pure = SpaceTheme.rgb(h: hue, s: 1, v: 1)
        let d = GroupColorPicker.handle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.backgroundColor = NSColor(displayP3: RGB(pure.0, pure.1, pure.2)).cgColor
        handle.backgroundColor = NSColor(displayP3: color).cgColor
        handle.cornerRadius = d / 2
        handle.frame = NSRect(x: frame.minX + saturation * frame.width - d / 2, y: frame.minY + (1 - brightness) * frame.height - d / 2,
                              width: d, height: d)
        CATransaction.commit()
    }

    private func track(_ event: NSEvent, done: Bool) {
        let p = convert(event.locationInWindow, from: nil)
        let s = min(1, max(0, p.x / bounds.width)), b = min(1, max(0, p.y / bounds.height))
        changed?(s, b, done)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { track(event, done: false) }
    override func mouseDragged(with event: NSEvent) { track(event, done: false) }
    override func mouseUp(with event: NSEvent) { track(event, done: true) }
}

/// The hue strip of the ring's picker, in Display P3, with a handle at the hue shown. A drag moves the hue; letting go
/// picks the color.
private final class GroupColorHueStrip: NSView {
    private let gradient = CAGradientLayer()
    private let handle = CALayer()
    var changed: ((Double, Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.colors = stride(from: 0.0, through: 1.0, by: 1.0 / 6).map { h in
            let c = SpaceTheme.rgb(h: h.truncatingRemainder(dividingBy: 1), s: 1, v: 1)
            return NSColor(displayP3: RGB(c.0, c.1, c.2)).cgColor
        }
        gradient.cornerRadius = GroupColorPicker.stripHeight / 2
        handle.borderWidth = 2
        handle.borderColor = NSColor.white.cgColor
        handle.shadowOpacity = 0.3
        handle.shadowRadius = 1
        handle.shadowOffset = .zero
        layer?.addSublayer(gradient)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L10n.tr("Hue"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        superview?.layer?.addSublayer(handle)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }

    func show(hue: Double) {
        let pure = SpaceTheme.rgb(h: hue, s: 1, v: 1)
        let d = GroupColorPicker.handle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        handle.backgroundColor = NSColor(displayP3: RGB(pure.0, pure.1, pure.2)).cgColor
        handle.cornerRadius = d / 2
        handle.frame = NSRect(x: frame.minX + hue * frame.width - d / 2, y: frame.midY - d / 2, width: d, height: d)
        CATransaction.commit()
    }

    private func track(_ event: NSEvent, done: Bool) {
        let p = convert(event.locationInWindow, from: nil)
        changed?(min(1, max(0, p.x / bounds.width)), done)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { track(event, done: false) }
    override func mouseDragged(with event: NSEvent) { track(event, done: false) }
    override func mouseUp(with event: NSEvent) { track(event, done: true) }
}

/// Routes the shared color panel's picks to the ring's picker that opened it last (More Colors…).
@MainActor
private final class GroupColorPanel: NSObject {
    static let shared = GroupColorPanel()
    private var onPick: ((RGB) -> Void)?

    func show(_ c: RGB, onPick: @escaping (RGB) -> Void) {
        let panel = NSColorPanel.shared
        // Detach first, so the color put in the panel does not reach the last picker.
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = false
        // A color lands when the panel's control is let go, so a drag in its wheel does not fill Recent on the way.
        panel.isContinuous = false
        panel.color = NSColor(displayP3: c)
        self.onPick = onPick
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        panel.orderFront(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) {
        guard let c = panel.color.usingColorSpace(.displayP3) else { return }
        onPick?(RGB(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)))
    }
}
