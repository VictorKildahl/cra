import AppKit
import QuartzCore

/// The soft glow from the edges of the page an agent controls (MCPAgentPresence.PageGlow, Settings ▸ AI ▸ Agents, off by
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

    /// The corners as laid out, as seen on screen.
    private(set) var radii = WindowCorners(uniform: 0)

    /// The page's size and its corners' radii, each its own: one on the window's rounded corner rounds with it (#1719).
    func layout(size: CGSize, radii: WindowCorners) {
        let depth = MCPAgentPresence.PageGlow.depth
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bounds = CGRect(origin: .zero, size: size)
        self.radii = radii
        LayerCorners.apply(self, radii: radii, flipped: false)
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

/// The glow round the agent's pane (its toolbar too, when the window shows one), in a click-through panel above it,
/// as AgentCursor draws the cursor: the page's scripts can't see it, page_screenshot never captures it, and every
/// click goes through to the page. It comes in with the pill over a tab in front that an agent works in
/// (MCPAgentPresence.PageGlow.tab), brightens a little at each step there and stays still between steps, and goes
/// with the pill, at once on Take Over, and as soon as no agent works in a tab in front.
@MainActor
final class AgentGlow {
    private let panel: NSPanel
    private let glow = AgentGlowLayer()
    /// Where it goes on screen and its corners' radii, asked at every look: the pane it marks can change between
    /// steps (another agent's tab in front, a split, the toolbar shown or hidden).
    private var spot: () -> (frame: NSRect, radii: WindowCorners)? = { nil }
    /// Asked again while the glow is up (MCPAgentPresence.PageGlow.shows); it goes when the answer is no.
    private var stillShows: () -> Bool = { false }
    /// How often to look again now, nil while it can't be seen (MCPAgentPresence.PageGlow.lookInterval).
    private var lookInterval: () -> TimeInterval? = { nil }
    private var watch: Timer?
    private var resize: NSObjectProtocol?

    private static let showing = NSHashTable<NSPanel>.weakObjects()

    /// With the sidebar and the overlays in the browser window (CRA_FLAGS=sidebar=window, the default), the glow is drawn
    /// there too, under the sidebar slid out over the page (#1719): a window over the browser window drew over it. The
    /// panel stays for its frame and is never ordered in.
    private(set) var inWindowHost: PeekInWindowHost?
    private weak var drawnIn: NSWindow?
    /// The browser window it is in now: drawn in it, or its child.
    private var attached: NSWindow? { inWindowHost?.superview != nil ? drawnIn : panel.parent }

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

    var isShown: Bool { attached != nil && glow.opacity > 0 }
    /// Where it is on screen while it is in the window.
    var frame: NSRect? { attached != nil ? panel.frame : nil }
    /// Its corners as laid out.
    var radii: WindowCorners { glow.radii }

    private var reduceMotion: Bool { ReduceMotion.isOn }

    /// Over `spot()` (on screen, with its corners' radii) in `window`. `step`: the agent just acted there, so a glow
    /// already up brightens a little and settles back (not with Reduce Motion on).
    func show(spot: @escaping () -> (frame: NSRect, radii: WindowCorners)?, step: Bool, stillShows: @escaping () -> Bool,
              lookInterval: @escaping () -> TimeInterval?, in window: NSWindow) {
        self.spot = spot
        self.stillShows = stillShows
        self.lookInterval = lookInterval
        guard place(in: window) else {
            // Out for now, and back when the page is: the pill is still up.
            out(why: "the agent's page is not on screen", atOnce: true)
            return keepUp(in: window)
        }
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
        guard let (frame, radii) = spot(), frame.width > 0, frame.height > 0 else { return false }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if glow.bounds.size != frame.size || glow.radii != radii { glow.layout(size: frame.size, radii: radii) }
        if PeekInWindowHost.isOn {
            if inWindowHost == nil, let content = panel.contentView {
                panel.contentView = NSView()
                inWindowHost = PeekInWindowHost(content, level: .glow, panel: panel)
            }
            if let h = inWindowHost {
                drawnIn = window
                h.attach(to: window)
            }
            return true
        }
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
            Self.showing.add(panel)
            // On top of the window's children now: back under the floating sidebar (#1719).
            (window.windowController as? MainWindowController)?.raiseOverlayPanels()
        }
        return true
    }

    /// The browser window the glow belongs to while the pill is up, also while the glow is out for another tab in front.
    private weak var host: NSWindow?

    /// Follows the page as the window resizes, and looks again five times a second while the glow could be seen, as the
    /// agent's cursor does. The looks rest while the agent's tab is behind or the window can't be seen (covered,
    /// minimised); the window has it look when that changes. The pill going, Take Over or the window closing ends it (`stop`).
    private func keepUp(in window: NSWindow) {
        host = window
        if resize == nil {
            resize = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.attached else { return }
                    self.place(in: window)
                }
            }
        }
        syncWatch()
    }

    private func syncWatch() {
        let interval = host == nil ? nil : lookInterval()
        guard interval != watch?.timeInterval else { return }
        watch?.invalidate()
        watch = nil
        guard let interval else { return }
        watch = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    /// One look: out at once when the page can't be seen, back when it can, and the next looks start or rest with it.
    func look() {
        guard let window = host else { return stop() }
        if stillShows() {
            if !isShown { show(spot: spot, step: false, stillShows: stillShows, lookInterval: lookInterval, in: window) }
            else if !place(in: window) { out(why: "the agent's page is not on screen", atOnce: true) }
        } else if attached != nil {
            out(why: "the agent's tab is not in front", atOnce: true)
        }
        syncWatch()
    }

    /// Out at once while the pill stays up, for the agent's tab leaving the front: it comes back with the tab.
    func away(why: String) {
        out(why: why, atOnce: true)
        syncWatch()
    }

    /// Out for good while the pill lasts: at once on Take Over, else fading as the pill goes. `why` is for the log.
    func hide(why: String, tookOver: Bool) {
        stop()
        out(why: why, atOnce: tookOver)
    }

    /// No more looks: the pill went, or the window closes (MainWindowController.tearDown).
    func stop() {
        watch?.invalidate()
        watch = nil
        if let resize { NotificationCenter.default.removeObserver(resize) }
        resize = nil
        host = nil
    }

    /// Out of the window: `atOnce` for a page the agent no longer has in front (another tab, Take Over), which a glow
    /// fading over it would mark for the fade's length; else with the pill's own pace. A fade-out already running is cut.
    private func out(why: String, atOnce: Bool) {
        guard attached != nil else { return }
        let duration = atOnce ? 0 : MCPAgentPresence.PageGlow.fadeOut(tookOver: false)
        guard atOnce || glow.opacity > 0 else { return }
        CraLog.note("mcp glow: out, \(why)")
        let from = glow.presentation()?.opacity ?? glow.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if duration > 0 {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.glow.opacity == 0 else { return }
                    self.detach()
                }
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = 0
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            glow.add(fade, forKey: "opacity")
        } else {
            glow.removeAllAnimations()
        }
        glow.opacity = 0
        CATransaction.commit()
        if duration == 0 { detach() }
    }

    private func detach() {
        if let h = inWindowHost, h.superview != nil {
            h.removeFromSuperview()
            drawnIn = nil
            return
        }
        Self.showing.remove(panel)
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// For cra://debug?mcpGlow: "shown" with whether it covers the agent's pane (to half a point, as the window server may
    /// round a panel's frame), "fading" while a fade-out is still on screen, or "none".
    var state: String {
        guard attached != nil else { return "none" }
        guard glow.opacity > 0 else { return "fading" }
        // Typed step by step: as one expression this took the compiler over 4 s to type-check (docs/development.md).
        var fits = false
        if let page: NSRect = spot()?.frame {
            let mine: NSRect = panel.frame
            let gaps: [CGFloat] = [page.minX - mine.minX, page.minY - mine.minY, page.width - mine.width, page.height - mine.height]
            fits = gaps.allSatisfy { (gap: CGFloat) -> Bool in abs(gap) <= 0.5 }
        }
        return "shown fits=\(fits ? 1 : 0)"
    }
}
