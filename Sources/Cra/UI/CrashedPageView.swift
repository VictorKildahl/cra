import AppKit
import CraCore
import CraEngine

/// Arc's crashed tab (CrashedPage, #2360), laid over the page's own view, so a tab, a split pane, a Little Window and a
/// Peek all show it. It goes as the page gets a process again: "reload", ⌘R or another address.
final class CrashedPageView: NSView {
    private weak var browser: CraBrowser?
    private let face = CrashedFaceView()
    private let line = CrashedPage.line
    private let before: NSTextField
    private let link = NSButton()
    private let after: NSTextField
    private let code: NSTextField

    /// From AppDelegate, once. An engine from before the callback leaves a crashed page as it was.
    static func install() {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setPageEndedHandler(_:))) else { return }
        CraEngineRuntime.setPageEndedHandler { browser, ended, code in
            MainActor.assumeIsolated { update(browser, ended: ended, code: code) }
        }
    }

    static func update(_ browser: CraBrowser, ended: String, code: Int) {
        shown(on: browser)?.removeFromSuperview()
        guard CrashedPage.shows(ended: ended) else { return }
        let view = CrashedPageView(browser: browser, code: code)
        view.frame = browser.containerView.bounds
        view.autoresizingMask = [.width, .height]
        browser.containerView.addSubview(view, positioned: .above, relativeTo: nil)
    }

    static func shown(on browser: CraBrowser) -> CrashedPageView? {
        browser.containerView.subviews.lazy.compactMap { $0 as? CrashedPageView }.first
    }

    private init(browser: CraBrowser, code: Int) {
        self.browser = browser
        self.code = Self.label(CrashedPage.codeText(code))
        before = Self.label(line.before)
        after = Self.label(line.after)
        super.init(frame: .zero)
        wantsLayer = true
        link.isBordered = false
        link.target = self
        link.action = #selector(reload)
        for v in [face, before, link, after, self.code] as [NSView] { addSubview(v) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(line.before + line.link + line.after)
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// The dead page under it takes no clicks.
    override func mouseDown(with event: NSEvent) {}

    private static func label(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: CrashedPage.fontSize)
        return l
    }

    private func refreshColors() {
        let ink = Self.grey(CrashedPage.ink)
        layer?.backgroundColor = Self.grey(CrashedPage.ground).cgColor
        for l in [before, after, code] { l.textColor = ink }
        link.attributedTitle = NSAttributedString(string: line.link, attributes: [
            .font: NSFont.systemFont(ofSize: CrashedPage.fontSize), .foregroundColor: ink,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        face.ink = ink
    }

    private static func grey(_ v: CGFloat) -> NSColor { NSColor(srgbRed: v, green: v, blue: v, alpha: 1) }

    override func layout() {
        super.layout()
        // The words as one line of text: each part's own width, without a label's 2 pt margins.
        let font = NSFont.systemFont(ofSize: CrashedPage.fontSize)
        let widths = [line.before, line.link, line.after].map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        let height = before.intrinsicContentSize.height
        let at = CrashedPage.layout(card: bounds.size, line: CGSize(width: widths.reduce(0, +), height: height),
                                    scale: window?.backingScaleFactor ?? 2)
        face.isHidden = at.face == nil
        face.frame = at.face ?? .zero
        var x = at.line.minX
        for (view, width) in zip([before, link, after] as [NSView], widths) {
            let margin = view === link ? 0 : CrashedPage.labelMargin
            view.frame = NSRect(x: x - margin, y: at.line.minY, width: width + 2 * margin, height: height)
            x += width
        }
        let codeWidth = (code.stringValue as NSString).size(withAttributes: [.font: font]).width
        code.frame = CrashedPage.codeFrame(card: bounds.size, text: CGSize(width: codeWidth, height: code.intrinsicContentSize.height))
    }

    override func resetCursorRects() { addCursorRect(link.frame, cursor: .pointingHand) }

    @objc private func reload() { browser?.reload() }

    /// `cra://debug?crashedPage=<label>`: what the card says and where, and with `&reload=1` its link pressed.
    func debugReadout(pressReload: Bool) -> String {
        layoutSubtreeIfNeeded()
        let said = "\"\(before.stringValue)\(link.title)\(after.stringValue)\" \"\(code.stringValue)\""
        let place = String(format: "covers=%d face=%d", frame == superview?.bounds && superview?.subviews.last === self ? 1 : 0, face.isHidden ? 0 : 1)
        if pressReload { link.performClick(nil) }
        return "\(said) \(place)"
    }
}

/// The face: two crossed-out eyes over a mouth turned down, drawn in one colour at Arc's size.
private final class CrashedFaceView: NSView {
    var ink: NSColor = .clear { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        path.lineWidth = 12
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        for x in [23, 73.5] as [CGFloat] {
            for d in [1, -1] as [CGFloat] {
                path.move(to: NSPoint(x: x - 13 * d, y: 8.75))
                path.line(to: NSPoint(x: x + 13 * d, y: 34.75))
            }
        }
        ink.setStroke()
        path.stroke()
        let mouth = NSBezierPath()
        mouth.lineWidth = 13
        mouth.lineCapStyle = .round
        mouth.move(to: NSPoint(x: 14.7, y: 91.3))
        mouth.curve(to: NSPoint(x: 84.3, y: 91.3), controlPoint1: NSPoint(x: 35, y: 78.2), controlPoint2: NSPoint(x: 64, y: 78.2))
        mouth.stroke()
    }
}
