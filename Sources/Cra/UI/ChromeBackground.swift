import AppKit

/// A chrome panel's background as CraCore's SurfaceLook says (Settings ▸ Design ▸ Sidebar ▸ "Panels too", not in Arc,
/// Ideas #290), under the panel's content and taking no clicks. `.arc` hides it and the panel draws what it always drew.
/// `.backdrop` is the translucent sidebar's glass: the window's behind-window capture (ShellView.makeBehindWindowCapture,
/// in the same capture group, so it adds no blur pass of its own), SidebarGlass's black dim and white lift, and the
/// space's colour; flat under Reduce transparency; a behind-window NSVisualEffectView where the capture can't be made
/// (CRA_FLAGS=backdrop=material, no CABackdropLayer). `.liquidGlass` is an NSGlassEffectView on macOS 26.
///
/// Its views are made once, the first time a look needs them, and kept: a glass rebuilt mid-swipe
/// flickers. The glass views are only changed on a turn of their own when the host asks from an appearance or
/// layout callback (`showSoon`): AppKit can crash in a layout loop changing them there.
@MainActor
final class ChromeBackground: NSView {
    /// What it draws now.
    private(set) var look: SurfaceLook = .arc
    /// The capture, dim, lift and colour, as layers of their own in a view with no subviews.
    private let ground = NSView()
    private var capture: CALayer?
    private var captureUnavailable = false
    private let dim = CALayer()
    private let lift = CALayer()
    private let tint = CALayer()
    /// The blur where the capture can't be made.
    private var material: NSVisualEffectView?
    /// The NSGlassEffectView, made the first time a look is Liquid Glass.
    private var glass: NSView?
    private var pending: (look: SurfaceLook, cornerRadius: CGFloat)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ground.wantsLayer = true
        ground.isHidden = true
        addSubview(ground)
        dim.backgroundColor = NSColor.black.cgColor
        for l in [dim, lift, tint] {
            l.actions = ["opacity": NSNull(), "backgroundColor": NSNull(), "bounds": NSNull(), "position": NSNull()]
            ground.layer?.addSublayer(l)
        }
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The background takes no clicks: the panel over it does.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Draws `look` now. Not from an appearance or layout callback: use `showSoon` there.
    func show(_ look: SurfaceLook, cornerRadius: CGFloat = 0) {
        pending = nil
        apply(look, cornerRadius: cornerRadius)
    }

    /// Draws `look` on the next turn of the run loop, the last one asked for winning.
    func showSoon(_ look: SurfaceLook, cornerRadius: CGFloat = 0) {
        let queued = pending != nil
        pending = (look, cornerRadius)
        guard !queued else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let next = self.pending else { return }
            self.pending = nil
            self.apply(next.look, cornerRadius: next.cornerRadius)
        }
    }

    private func apply(_ look: SurfaceLook, cornerRadius: CGFloat) {
        guard look != self.look || glassRadius != cornerRadius else { return }
        self.look = look
        glassRadius = cornerRadius
        isHidden = look == .arc
        switch look {
        case .arc:
            break
        case .backdrop(let b):
            glass?.isHidden = true
            drawBackdrop(b)
        case .liquidGlass(let g):
            ground.isHidden = true
            material?.isHidden = true
            drawGlass(g, cornerRadius: cornerRadius)
        }
    }

    private var glassRadius: CGFloat = 0

    private func drawBackdrop(_ b: SurfaceLook.Backdrop) {
        let live = b.ground.source != .none
        if live { makeCapture() }
        // Without the capture the blur is a material's, whose own tint the dim and lift were not fitted over: the space's
        // colour alone goes over it.
        let fallback = live && capture == nil
        if fallback {
            let m = makeMaterial()
            m.material = b.dark ? .hudWindow : .popover
            m.appearance = NSAppearance(named: b.dark ? .darkAqua : .aqua)
            m.isHidden = false
        } else {
            material?.isHidden = true
        }
        ground.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capture?.isHidden = !live
        dim.isHidden = fallback
        lift.isHidden = fallback
        dim.opacity = Float(b.ground.dim)
        lift.backgroundColor = NSColor(white: 1, alpha: b.ground.liftTop).cgColor
        tint.backgroundColor = NSColor(srgbRed: b.tint.rgb.r, green: b.tint.rgb.g, blue: b.tint.rgb.b, alpha: b.tint.alpha).cgColor
        CATransaction.commit()
    }

    /// The capture, as a sublayer (made a view's backing layer, AppKit's settings undo its blur, NowPlayingFillView).
    private func makeCapture() {
        guard capture == nil, !captureUnavailable else { return }
        guard let c = ShellView.makeBehindWindowCapture() else {
            captureUnavailable = true
            return
        }
        c.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        c.frame = ground.bounds
        ground.layer?.insertSublayer(c, at: 0)
        capture = c
    }

    private func makeMaterial() -> NSVisualEffectView {
        if let material { return material }
        let m = NSVisualEffectView(frame: bounds)
        m.blendingMode = .behindWindow
        m.state = .active
        m.autoresizingMask = [.width, .height]
        addSubview(m, positioned: .below, relativeTo: ground)
        material = m
        return m
    }

    private func drawGlass(_ g: SurfaceLook.LiquidGlass, cornerRadius: CGFloat) {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let view: NSGlassEffectView
            if let existing = glass as? NSGlassEffectView {
                view = existing
            } else {
                view = NSGlassEffectView(frame: bounds)
                view.autoresizingMask = [.width, .height]
                view.setAccessibilityElement(false)
                addSubview(view)
                glass = view
            }
            view.isHidden = false
            // An early macOS 26 build lacked some of the setters: each is asked for first.
            let style: NSGlassEffectView.Style = g.style == .clear ? .clear : .regular
            if view.responds(to: #selector(setter: NSGlassEffectView.style)), view.style != style { view.style = style }
            if view.responds(to: #selector(setter: NSGlassEffectView.cornerRadius)), view.cornerRadius != cornerRadius {
                view.cornerRadius = cornerRadius
            }
            let tint = NSColor(srgbRed: g.tint.rgb.r, green: g.tint.rgb.g, blue: g.tint.rgb.b, alpha: g.tint.alpha)
            if view.responds(to: #selector(setter: NSGlassEffectView.tintColor)), view.tintColor != tint { view.tintColor = tint }
            // Pinned to the panel's light or dark, not left to follow whatever its window resolves to.
            let appearance: NSAppearance.Name = g.dark ? .darkAqua : .aqua
            if view.appearance?.name != appearance { view.appearance = NSAppearance(named: appearance) }
            if view.alphaValue != CGFloat(g.opacity) { view.alphaValue = CGFloat(g.opacity) }
        }
        #endif
    }

    /// cra://debug readouts and logs: "arc", "backdrop dark|light blur|flat|material", "liquid glass dark|light <opacity>".
    var readout: String {
        switch look {
        case .arc: return "arc"
        case .backdrop(let b):
            let source = b.isFlat ? "flat" : capture == nil ? "material" : "blur"
            return "backdrop \(b.dark ? "dark" : "light") \(source)"
        case .liquidGlass(let g):
            return "liquid glass \(g.dark ? "dark" : "light") \(String(format: "%.2f", g.opacity))"
        }
    }

    override func layout() {
        super.layout()
        ground.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [capture, dim, lift, tint].compactMap({ $0 }) { l.frame = ground.bounds }
        CATransaction.commit()
    }
}
