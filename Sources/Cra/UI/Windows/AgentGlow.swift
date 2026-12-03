import AppKit
import QuartzCore

/// The soft glow from the edges of the page an agent controls (MCPAgentPresence.PageGlow, Settings ▸ Agents, off by
/// default): Dia's gradient round the page, strongest at its edge and gone `depth` in. One conic gradient masked by
/// four edge strips, laid out once per size; only the layer's opacity moves.
@MainActor
final class AgentGlowLayer: CALayer {
    private let gradient = CAGradientLayer()
    private let edges = CALayer()
    private let strips = (0..<4).map { _ in CAGradientLayer() }

    override init() {
        super.init()
        masksToBounds = true
        cornerCurve = .continuous
        gradient.type = .conic
        // CSS runs a conic gradient clockwise; an unflipped layer's runs the other way, so the colours go in reverse.
        let colours = MCPAgentPresence.PageGlow.colours.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1).cgColor }
        gradient.colors = [colours[0]] + colours.dropFirst().reversed() + [colours[0]]
        let falloff = MCPAgentPresence.PageGlow.falloff
        for strip in strips {
            strip.colors = falloff.map { NSColor.black.withAlphaComponent($0.alpha).cgColor }
            strip.locations = falloff.map { NSNumber(value: Double($0.inset / MCPAgentPresence.PageGlow.depth)) }
            edges.addSublayer(strip)
        }
        // Where two strips meet at a corner they add up, as Dia's mask does.
        gradient.mask = edges
        addSublayer(gradient)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// The page's size and its corners' radius.
    func layout(size: CGSize, radius: CGFloat) {
        let depth = MCPAgentPresence.PageGlow.depth
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bounds = CGRect(origin: .zero, size: size)
        cornerRadius = radius
        gradient.frame = bounds
        edges.frame = bounds
        // The start, in the layer's unit square, so that it points `startAngle` clockwise from the top on the page.
        let angle = MCPAgentPresence.PageGlow.startAngle * .pi / 180
        let reach = min(size.width, size.height) / 2
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5 + sin(angle) * reach / max(size.width, 1), y: 0.5 + cos(angle) * reach / max(size.height, 1))
        // Left, right, bottom, top: each strip from its edge inwards.
        let frames = [CGRect(x: 0, y: 0, width: depth, height: size.height), CGRect(x: size.width - depth, y: 0, width: depth, height: size.height),
                      CGRect(x: 0, y: 0, width: size.width, height: depth), CGRect(x: 0, y: size.height - depth, width: size.width, height: depth)]
        let ways = [(CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)), (CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5)),
                    (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)), (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0))]
        for (strip, (frame, way)) in zip(strips, zip(frames, ways)) {
            strip.frame = frame
            strip.startPoint = way.0
            strip.endPoint = way.1
        }
        CATransaction.commit()
    }
}

/// The glow over the agent's page, in a click-through panel above it, as AgentCursor draws the cursor: the page's
/// scripts can't see it, page_screenshot never captures it, and every click goes through to the page. It comes in
/// with the pill over the agent's tab, brightens a little at each step and stays still between steps, and goes with
/// the pill, at once on Take Over, and as soon as another tab comes to the front.
@MainActor
final class AgentGlow {
    private let panel: NSPanel
    private let glow = AgentGlowLayer()
    private var pageFrame: () -> NSRect? = { nil }
    /// Asked again while the glow is up (MCPAgentPresence.PageGlow.shows); it goes when the answer is no.
    private var stillShows: () -> Bool = { false }
    private var radius: CGFloat = 0
    private var watch: Timer?
    private var resize: NSObjectProtocol?

    private static let showing = NSHashTable<NSPanel>.weakObjects()

    /// The glows' panels over `window`, for the window's ordering of its child panels.
    static func panels(over window: NSWindow) -> [NSPanel] {
        showing.allObjects.filter { $0.parent === window && $0.isVisible }
    }

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let view = NSView()
        view.wantsLayer = true
        panel.contentView = view
        glow.anchorPoint = .zero
        glow.opacity = 0
        view.layer?.addSublayer(glow)
    }

    var isShown: Bool { panel.parent != nil && glow.opacity > 0 }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Over `pageFrame()` (on screen) in `window`, its corners `radius` round. `step`: the agent just acted, so a
    /// glow already up brightens a little and settles back (not with Reduce Motion on).
    func show(pageFrame: @escaping () -> NSRect?, radius: CGFloat, step: Bool, stillShows: @escaping () -> Bool, in window: NSWindow) {
        self.pageFrame = pageFrame
        self.stillShows = stillShows
        self.radius = radius
        guard place(in: window) else { return hide(why: "the agent's page is not on screen", tookOver: false) }
        let strength = MCPAgentPresence.PageGlow.strength(reduceMotion: reduceMotion)
        let from = glow.presentation()?.opacity ?? glow.opacity
        if glow.opacity == 0 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            glow.opacity = Float(strength.rest)
            CATransaction.commit()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = strength.rest
            fade.duration = MCPAgentPresence.PageGlow.fadeIn
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            glow.add(fade, forKey: "opacity")
            CraLog.note("mcp glow: in over the agent's page")
        } else if step && strength.step != strength.rest {
            let rise = MCPAgentPresence.PageGlow.rise, settle = MCPAgentPresence.PageGlow.settle
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [from, strength.step, strength.rest]
            pulse.keyTimes = [0, NSNumber(value: rise / (rise + settle)), 1]
            pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            pulse.duration = rise + settle
            glow.add(pulse, forKey: "opacity")
            CraLog.note("mcp glow: brighter at a step")
        } else if step {
            CraLog.note("mcp glow: still at a step (Reduce Motion)")
        }
        keepUp(in: window)
    }

    /// Over the page now (it may have moved with the sidebar, a split or the window), or false when it can't be.
    @discardableResult
    private func place(in window: NSWindow) -> Bool {
        guard let frame = pageFrame(), frame.width > 0, frame.height > 0 else { return false }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if glow.bounds.size != frame.size || glow.cornerRadius != radius { glow.layout(size: frame.size, radius: radius) }
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
            Self.showing.add(panel)
        }
        return true
    }

    /// Follows the page as the window resizes, and looks again five times a second while up, as the agent's cursor does.
    private func keepUp(in window: NSWindow) {
        if resize == nil {
            resize = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.panel.parent else { return }
                    self.place(in: window)
                }
            }
        }
        if watch == nil {
            watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.panel.parent else { return }
                    if !self.stillShows() || !self.place(in: window) { self.hide(why: "the agent's tab is not in front", tookOver: false) }
                }
            }
        }
    }

    /// Out: at once on Take Over, else fading as the pill goes. `why` is for the log.
    func hide(why: String, tookOver: Bool) {
        watch?.invalidate()
        watch = nil
        if let resize { NotificationCenter.default.removeObserver(resize) }
        resize = nil
        guard isShown else { return }
        CraLog.note("mcp glow: out, \(why)")
        let duration = MCPAgentPresence.PageGlow.fadeOut(tookOver: tookOver)
        let from = glow.presentation()?.opacity ?? glow.opacity
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.glow.opacity == 0 else { return }
                Self.showing.remove(self.panel)
                self.panel.parent?.removeChildWindow(self.panel)
                self.panel.orderOut(nil)
            }
        }
        if duration > 0 {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = 0
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            glow.add(fade, forKey: "opacity")
        } else {
            glow.removeAnimation(forKey: "opacity")
        }
        CATransaction.setDisableActions(true)
        glow.opacity = 0
        CATransaction.commit()
    }

    /// For cra://debug?mcpGlow: "shown" with whether it covers the agent's page (to half a point, as the window server may
    /// round a panel's frame), or "none".
    var state: String {
        guard isShown else { return "none" }
        let fits = pageFrame().map { page in
            [page.minX - panel.frame.minX, page.minY - panel.frame.minY, page.width - panel.frame.width, page.height - panel.frame.height]
                .allSatisfy { abs($0) <= 0.5 }
        } ?? false
        return "shown fits=\(fits ? 1 : 0)"
    }
}
