import AppKit

/// An opaque view of Cra's own in the title bar macOS slides down in full screen, behind the traffic lights
/// (FullScreenTitleBar.backed). On macOS 27 the bar is see-through even with macOS's solid fill asked for, and a
/// full-screen video showed behind the lights (#1651). The backing lies right on macOS's fill (the bar's bottom view,
/// which on macOS 26 holds a scroll edge material over a solid colour), covering it: the fill's colour, opaque, under
/// the same material, which blends only with what is in the window, so it sees that colour and never the page. The bar
/// looks as it did on macOS 26 (dark 3C3A38 against macOS's 3A3836, light white), and nothing of macOS's under it shows.
@MainActor
enum FullScreenTitleBarBacking {
    static let identifier = NSUserInterfaceItemIdentifier("cra.fullScreenTitleBarBacking")

    /// Puts the backing in `window`'s title bar, or takes it out. In full screen the bar (the lights, the title and
    /// what macOS draws behind them) is in a window of its own that slides down; out of full screen it is the window's
    /// own top, which Cra draws, so the backing goes before the window leaves.
    static func update(_ window: NSWindow, backed: Bool) {
        let existing = backing(in: window)
        guard backed else { existing?.removeFromSuperview(); return }
        guard let bar = window.standardWindowButton(.closeButton)?.superview else { return }
        if let existing, onFill(existing) { return }
        existing?.removeFromSuperview()
        let view = BackingView(frame: bar.bounds)
        if let fill = macOSFill(in: bar) {
            bar.addSubview(view, positioned: .above, relativeTo: fill)
        } else {
            bar.addSubview(view, positioned: .below, relativeTo: nil)
        }
    }

    /// The backing in `window`'s title bar, if it has one.
    static func backing(in window: NSWindow) -> NSView? {
        window.standardWindowButton(.closeButton)?.superview?.subviews.first { $0.identifier == identifier }
    }

    /// Whether `window`'s bar has the backing, opaque, filling the bar, on macOS's fill: "opaque", "clear" (there but
    /// not so) or "none".
    static func readout(_ window: NSWindow) -> String {
        guard let view = backing(in: window) else { return "none" }
        let full = view.superview.map { view.frame.size == $0.bounds.size } ?? false
        return view.isOpaque && view.layer?.backgroundColor?.alpha == 1 && full && onFill(view) ? "opaque" : "clear"
    }

    /// macOS's fill: the bar's bottom view, unless that is one of its controls (then none: the backing goes under all).
    private static func macOSFill(in bar: NSView) -> NSView? {
        bar.subviews.first { $0.identifier != identifier }.flatMap { $0 is NSControl ? nil : $0 }
    }

    /// The backing lies right on macOS's fill (or at the bottom, where the bar has none).
    private static func onFill(_ view: NSView) -> Bool {
        guard let bar = view.superview, let index = bar.subviews.firstIndex(of: view) else { return false }
        guard let fill = macOSFill(in: bar), let fillIndex = bar.subviews.firstIndex(of: fill) else { return index == 0 }
        return index == fillIndex + 1
    }

    /// Opaque, filling its title bar, never taking a click (the lights and the bar's own drag stay macOS's).
    private final class BackingView: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            identifier = FullScreenTitleBarBacking.identifier
            wantsLayer = true
            autoresizingMask = [.width, .height]
            // The material macOS 26 lays over its fill, here over Cra's opaque one: in the window, so it only ever
            // sees this view's colour under it.
            let material = NSVisualEffectView(frame: bounds)
            material.material = .contentBackground
            material.blendingMode = .withinWindow
            material.state = .active
            material.autoresizingMask = [.width, .height]
            addSubview(material)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        /// macOS's own solid fill under the bar, in the bar's appearance, again whenever that changes.
        private func colourIn() {
            var colour = NSColor.windowBackgroundColor.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance { colour = NSColor.windowBackgroundColor.cgColor }
            layer?.backgroundColor = colour.copy(alpha: 1)
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            colourIn()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            colourIn()
        }

        override var isOpaque: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var mouseDownCanMoveWindow: Bool { true }
    }
}
