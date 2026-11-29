import AppKit

/// Arc 1.174's permission prompt in a browser window (#943): a popover hanging from the address field's site
/// controls, measured at 1x from giladgd's screenshot of Meet asking for the camera and microphone. 236 pt wide;
/// a 30 pt round badge with the request's symbol 13 pt in; the question in 13 pt from 53 pt in, its first line
/// level with the badge's top; Not Now and Allow, 104 × 32 pt each, 8 pt apart, 12 pt under the question and
/// 12 pt above the bottom. The popover's own glass, arrow and appearance are AppKit's, as Arc's are.
final class PermissionPromptView: NSView {
    static let width: CGFloat = 236
    static let inset: CGFloat = 13
    static let badgeSize: CGFloat = 30
    static let textLeading: CGFloat = 53
    static let buttonSize = NSSize(width: 104, height: 32)
    static let buttonGap: CGFloat = 8
    static let gap: CGFloat = 12

    private let badge = NSView()
    private let glyph = NSImageView()
    private let question = NSTextField(wrappingLabelWithString: "")
    private(set) var buttons: [PromptButton] = []

    /// `actions` in Arc's order: Not Now first, then Allow; `press` gets the index into `actions`.
    init(question text: String, symbol: String, actions: [DialogAction], press: @escaping (Int) -> Void) {
        super.init(frame: .zero)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = Self.badgeSize / 2
        addSubview(badge)
        glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        glyph.contentTintColor = .secondaryLabelColor
        glyph.imageAlignment = .alignCenter
        badge.addSubview(glyph)
        question.stringValue = text
        question.font = .systemFont(ofSize: 13)
        question.textColor = .labelColor
        question.maximumNumberOfLines = 0
        question.preferredMaxLayoutWidth = Self.width - Self.textLeading - Self.inset
        addSubview(question)
        for (i, action) in actions.enumerated() {
            let button = PromptButton(title: action.title, prominent: action.role != .cancel)
            button.action = { press(i) }
            buttons.append(button)
            addSubview(button)
        }
        // Not Now on the left, Allow on the right.
        buttons.sort { a, _ in !a.prominent }
        setFrameSize(fittingSize)
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var textHeight: CGFloat { ceil(question.fittingSize.height) }

    override var fittingSize: NSSize {
        NSSize(width: Self.width, height: Self.inset + max(textHeight, Self.badgeSize) + Self.gap + Self.buttonSize.height + Self.gap)
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        badge.frame = NSRect(x: Self.inset, y: Self.inset, width: Self.badgeSize, height: Self.badgeSize)
        glyph.frame = badge.bounds
        let width = Self.width - Self.textLeading - Self.inset
        question.frame = NSRect(x: Self.textLeading, y: Self.inset - 1, width: width, height: textHeight)
        let top = Self.inset + max(textHeight, Self.badgeSize) + Self.gap
        for (i, b) in buttons.enumerated() {
            b.frame = NSRect(x: Self.inset + CGFloat(i) * (Self.buttonSize.width + Self.buttonGap), y: top,
                             width: Self.buttonSize.width, height: Self.buttonSize.height)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            badge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
        buttons.forEach { $0.needsDisplay = true }
    }

    /// The popover's two buttons: rounded fills over the glass, Allow a shade lighter with a hairline edge.
    final class PromptButton: NSView {
        var action: () -> Void = {}
        let title: String
        let prominent: Bool
        private let label = NSTextField(labelWithString: "")
        private var pressed = false { didSet { needsDisplay = true } }

        init(title: String, prominent: Bool) {
            self.title = title
            self.prominent = prominent
            super.init(frame: .zero)
            label.stringValue = title
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            label.textColor = .labelColor
            label.alignment = .center
            addSubview(label)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel(title)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func layout() {
            super.layout()
            let h = ceil(label.fittingSize.height)
            label.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
        }

        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            let base: CGFloat = prominent ? 0.14 : 0.07
            NSColor.labelColor.withAlphaComponent(base + (pressed ? 0.08 : 0)).setFill()
            path.fill()
            if prominent {
                NSColor.labelColor.withAlphaComponent(0.18).setStroke()
                path.lineWidth = 1
                path.stroke()
            }
        }

        override func mouseDown(with event: NSEvent) { pressed = true }

        override func mouseUp(with event: NSEvent) {
            pressed = false
            if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
        }

        override func accessibilityPerformPress() -> Bool { action(); return true }
    }
}
