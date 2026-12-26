import AppKit

/// What stands in place of a locked space's tabs, in the sidebar, on its Spaces page card and on the page (Discussion #929,
/// not in Arc): a lock, on the page the space's name too, and the button that asks for Touch ID or the Mac's password.
@MainActor
final class LockedSpaceView: NSView {
    enum Place { case sidebar, page }

    private let place: Place
    private let glyph = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let button = SpaceUnlockButton()

    init(_ place: Place, unlock: @escaping () -> Void) {
        self.place = place
        super.init(frame: .zero)
        glyph.image = SidebarSymbols.image("lock.fill", size: place == .page ? 28 : 18, weight: .medium)
        glyph.imageScaling = .scaleNone
        glyph.setAccessibilityElement(false)
        title.font = .systemFont(ofSize: Design.TypeSize.dialogTitle, weight: .semibold)
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        title.isHidden = place == .sidebar
        button.onClick = unlock
        for v in [glyph, title, button] as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(space name: String, light: Bool) {
        title.stringValue = L10n.tr("“\(name)” is locked")
        button.setAccessibilityLabel(L10n.tr("Unlock “\(name)”"))
        title.textColor = SpaceUnlockButton.color(Design.Ink.text(.primary, light: light))
        glyph.contentTintColor = SpaceUnlockButton.color(Design.Ink.text(.secondary, light: light))
        button.light = light
        needsLayout = true
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// On the page Return and Space press the button, as on a dialog.
    override var acceptsFirstResponder: Bool { place == .page }
    override func keyDown(with event: NSEvent) {
        if ["\r", " ", "\u{3}"].contains(event.charactersIgnoringModifiers) { button.onClick() } else { super.keyDown(with: event) }
    }

    override func layout() {
        super.layout()
        let w = bounds.width, side: CGFloat = place == .page ? 40 : 28
        let titleHeight = place == .page ? ceil(title.fittingSize.height) + 16 : 0
        let gap: CGFloat = place == .page ? 10 : 8
        let height = side + gap + titleHeight + SpaceUnlockButton.height
        // The page's stack stands in the middle, the sidebar's a third down its list.
        var y = max(0, floor((bounds.height - height) * (place == .page ? 0.5 : 0.33)))
        glyph.frame = NSRect(x: floor((w - side) / 2), y: y, width: side, height: side)
        y += side + gap
        if place == .page {
            title.frame = NSRect(x: 16, y: y, width: max(0, w - 32), height: titleHeight - 16)
            y += titleHeight
        }
        let bw = min(button.fittingWidth, max(0, w - 16))
        button.frame = NSRect(x: floor((w - bw) / 2), y: y, width: bw, height: SpaceUnlockButton.height)
    }

    /// Scenarios: whether the text is dark, for a light ground.
    var debugDrawsLight: Bool { button.light }

    /// Scenarios: the button pressed as VoiceOver does.
    func debugPress() { _ = button.accessibilityPerformPress() }
}

/// "Unlock": a grey pill on the space's colour or the empty card.
@MainActor
final class SpaceUnlockButton: NSView {
    static let height: CGFloat = 30
    var onClick: () -> Void = {}
    var light = true { didSet { refresh() } }
    private let label = NSTextField(labelWithString: L10n.tr("Unlock"))
    private var hovering = false { didSet { if hovering != oldValue { refresh(fade: .button) } } }
    private var pressed = false
    private var area: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.dialogButton
        layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: Design.TypeSize.body, weight: .medium)
        label.alignment = .center
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    var fittingWidth: CGFloat { max(96, ceil(label.fittingSize.width) + 32) }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The faint fill the sidebar's other plain buttons have on a space's colour (OldTabsCard, UpdateBanner).
    private func refresh(fade: SidebarHoverFade? = nil) {
        let ink = Self.color(Design.Ink.text(.primary, light: light))
        let fill = ink.withAlphaComponent(OldTabsCard.plainButtonFill(dark: !light, hovering: hovering))
        SidebarHoverFade.fill(fill.cgColor, on: layer, fade: fade)
        label.textColor = ink
    }

    static func color(_ fill: Design.Ink.Fill) -> NSColor { NSColor(white: fill.white, alpha: fill.alpha) }

    override func layout() {
        super.layout()
        let h = ceil(label.fittingSize.height)
        label.frame = NSRect(x: 0, y: floor((bounds.height - h) / 2), width: bounds.width, height: h)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    private func press(_ inside: Bool) {
        guard let layer, pressed != inside else { return }
        pressed = inside
        SidebarPressFill.scaleButton(layer, pressed: inside, animated: window != nil)
    }
    override func mouseDown(with event: NSEvent) { press(true) }
    override func mouseDragged(with event: NSEvent) { press(bounds.contains(convert(event.locationInWindow, from: nil))) }
    override func mouseUp(with event: NSEvent) {
        press(false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }

    override func accessibilityPerformPress() -> Bool { onClick(); return true }
}
