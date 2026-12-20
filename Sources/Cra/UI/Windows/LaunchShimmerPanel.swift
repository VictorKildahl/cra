import AppKit

/// The shimmer that rises up a browser window as Cra starts, as Arc's does (#2207, CraCore LaunchShimmer): a soft white
/// band in a click-through panel over the whole window, its pages and sidebar too, cut to the window's corners. It
/// goes when the band has left the window's top, 0.4 s after the window came up.
@MainActor
final class LaunchShimmerPanel {
    private let panel: NSPanel
    private let band = CAGradientLayer()
    private let name: String

    private static var playing: [LaunchShimmerPanel] = []

    /// The shimmers' panels over `window`, for the window's ordering of its child panels: on top of everything in it.
    static func panels(over window: NSWindow) -> [NSPanel] {
        playing.map(\.panel).filter { $0.parent === window && $0.isVisible }
    }

    /// Over `window` now, named `name` in the log. False when it can't be seen (not on screen, on another Space).
    @discardableResult
    static func play(over window: NSWindow, name: String) -> Bool {
        guard window.isVisible, window.isOnActiveSpace, !window.isMiniaturized else {
            CraLog.note("launch shimmer: \(name) not on screen, none")
            return false
        }
        let shimmer = LaunchShimmerPanel(over: window, name: name)
        playing.append(shimmer)
        shimmer.start(in: window)
        return true
    }

    private init(over window: NSWindow, name: String) {
        self.name = name
        panel = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        let view = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.cornerRadius = window.styleMask.contains(.fullScreen) ? 0 : LittleWindow.cornerRadius(of: window)
        panel.contentView = view
        let white = NSColor.white
        band.colors = [white.withAlphaComponent(0).cgColor, white.withAlphaComponent(LaunchShimmer.peakWhite).cgColor,
                       white.withAlphaComponent(0).cgColor]
        band.locations = [0, 0.5, 1]
        band.startPoint = CGPoint(x: 0.5, y: 0)
        band.endPoint = CGPoint(x: 0.5, y: 1)
        view.layer?.addSublayer(band)
    }

    private func start(in window: NSWindow) {
        let size = window.frame.size
        let height = size.height * LaunchShimmer.bandHeight
        // The view's layer counts up from the window's bottom; LaunchShimmer counts down from its top.
        let ys = LaunchShimmer.middles(count: 25).map { size.height * (1 - $0) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.bounds = CGRect(x: 0, y: 0, width: size.width, height: height)
        band.position = CGPoint(x: size.width / 2, y: ys.last ?? 0)
        CATransaction.commit()
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        let top = window.childWindows?.last === panel
        CraLog.note("launch shimmer: \(name) plays over \(Int(size.width))x\(Int(size.height)), "
            + "\(String(format: "%.2f", LaunchShimmer.duration)) s, top=\(top ? 1 : 0)")
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.finish() }
        }
        let rise = CAKeyframeAnimation(keyPath: "position.y")
        rise.values = ys
        rise.calculationMode = .linear
        rise.duration = LaunchShimmer.duration
        band.add(rise, forKey: "rise")
        CATransaction.commit()
    }

    private func finish() {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        Self.playing.removeAll { $0 === self }
        CraLog.note("launch shimmer: \(name) done")
    }
}
