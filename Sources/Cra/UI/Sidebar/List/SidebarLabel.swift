import AppKit

/// A row's name or subtitle. AppKit asks the view under the pointer whether it takes the click that brings Cra forward,
/// and that is often the label: it answers as the row it sits on does (#1015).
final class SidebarLabel: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        var view = superview
        while let v = view, !(v is SidebarRowView) { view = v.superview }
        return view?.acceptsFirstMouse(for: event) ?? super.acceptsFirstMouse(for: event)
    }

    // MARK: On whole pixels (#2374, CraCore LabelPixels)

    /// Tests: the scale to settle on as if macOS didn't, nil for this Mac's own.
    static var debugScale: CGFloat?
    private static let macOSMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

    /// Where its row put it, and where `settle` put it from there. The label settles from its row's place, never from
    /// where it settled before; moved by anyone else since, that is its row's place now.
    private var settled: (from: NSPoint, at: NSPoint)?

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        settled = nil
        super.setFrameOrigin(newOrigin)
        settle()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        settle()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        settle()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        settle()
    }

    private func settle() {
        guard let superview, let window else { return }
        let from = settled.flatMap { $0.at == frame.origin ? $0.from : nil } ?? frame.origin
        settled = nil
        let scale = Self.debugScale ?? window.backingScaleFactor
        var at = from
        if Self.debugScale != nil || LabelPixels.applies(scale: Double(scale), macOSMajor: Self.macOSMajor) {
            let bottom = superview.convert(NSRect(origin: from, size: frame.size), to: nil).minY
            let down = bottom - CGFloat(LabelPixels.whole(bottom: Double(bottom), scale: Double(scale)))
            at.y += superview.isFlipped ? down : -down
        }
        if at != frame.origin { super.setFrameOrigin(at) }
        if at != from { settled = (from, frame.origin) }
    }
}
