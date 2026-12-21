import AppKit

/// A now-playing card's ground, under everything else in it. Usually the card's opaque fill
/// (NowPlayingColors.fill). Under Settings ▸ Tabs ▸ "Translucent sidebar", whatever the player's tint
/// (NowPlayingTint.glassOverlay, Ady on Discord, 30 Nov 2026), one colour that is the sidebar's layers and a little
/// white together, over what the sidebar's own backdrop draws (NowPlayingTint.glassGround): its own capture of what
/// is behind the window (ShellView.makeBehindWindowCapture), so the card is the translucent sidebar a shade lighter
/// and changes with whatever is behind the window; in full screen, where nothing is behind the window, the desktop's
/// tint as the sidebar's there (ShellView.makeDesktopTint); with Reduce transparency the colour alone, opaque then.
/// The capture never sees the tab rows or the cards behind this one.
/// The capture is a sublayer as in ShellView (made a view's own backing layer, AppKit's settings undid its blur
/// and the page behind the window showed through nearly sharp), kept far larger than the card, which clips it,
/// so the open and fold animations never uncover it; the colour is a view sized with the card. The tint stays in
/// the tree under the capture once made, as the sidebar's does: inserted fresh it drew nothing until the window
/// server had resolved it (GitHub #156).
/// In the auto-hiding sidebar's panel (FloatingSidebarPanel) the sidebar isn't that backdrop but the HUD material over
/// the page, so there the card stands on the same material and lays the panel's own layers over it
/// (`colors.floatingGlass`, GitHub #1114).
@MainActor
final class NowPlayingFillView: NSView {
    var colors: NowPlayingColors { didSet { refresh() } }
    /// What the card stands on now (cra://debug's card readout).
    private(set) var ground: NowPlayingTint.GlassGround = .fill
    var isGlass: Bool { ground != .fill }
    private let controlGlass = SidebarControlGlass()
    private var reflection: CAGradientLayer?
    private var reflectionDark: Bool?
    private var showsControlGlass = false
    private var controlOpacity: CGFloat?

    func setControlGlass(visible: Bool, opacity: CGFloat?) {
        guard showsControlGlass != visible || controlOpacity != opacity else { return }
        showsControlGlass = visible
        controlOpacity = opacity
        updateControlGlass()
    }

    private var capture: CALayer?
    private var tint: CALayer?
    private var captureUnavailable = false
    /// The window's full screen, from its will-enter and will-exit notifications as ShellView's windowFullscreen,
    /// so the card swaps its ground with the sidebar's rather than after the animation.
    private var fullScreen = false
    /// In the auto-hiding sidebar's panel, which draws its own material (#1114).
    private var floating = false
    /// True while the window is minimized or completely covered: pauses the behind-window capture.
    private var occluded = false
    private var material: NSVisualEffectView?
    private let overlay = NSView()

    init(colors: NowPlayingColors) {
        self.colors = colors
        super.init(frame: .zero)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.isHidden = true
        addSubview(overlay)
        NotificationCenter.default.addObserver(self, selector: #selector(reduceTransparencyChanged),
                                               name: ReduceTransparency.changed, object: nil)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The ground takes no clicks: the card under it does.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didChangeOcclusionStateNotification, NSWindow.willMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification] {
            center.removeObserver(self, name: name, object: nil)
        }
        if let window {
            center.addObserver(self, selector: #selector(willEnterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(willExitFullScreen), name: NSWindow.willExitFullScreenNotification, object: window)
            // A full screen the window gave up without the will-exit (a failed transition) still ends here.
            center.addObserver(self, selector: #selector(fullScreenSettled), name: NSWindow.didEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(fullScreenSettled), name: NSWindow.didExitFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            center.addObserver(self, selector: #selector(willMiniaturize), name: NSWindow.willMiniaturizeNotification, object: window)
            center.addObserver(self, selector: #selector(occlusionChanged), name: NSWindow.didDeminiaturizeNotification, object: window)
        }
        fullScreen = window?.styleMask.contains(.fullScreen) ?? false
        floating = floatingSidebarPanel != nil
        occluded = window.map { SidebarBackdrop.windowOccluded(miniaturized: $0.isMiniaturized, occlusionVisible: $0.occlusionState.contains(.visible)) } ?? false
        refresh()
    }

    @objc private func willEnterFullScreen() { fullScreen = true; refresh() }
    @objc private func willExitFullScreen() { fullScreen = false; refresh() }
    @objc private func fullScreenSettled() { fullScreen = window?.styleMask.contains(.fullScreen) ?? false; refresh() }
    @objc private func willMiniaturize() { occluded = true; refresh() }
    @objc private func occlusionChanged() {
        let now = window.map { SidebarBackdrop.windowOccluded(miniaturized: $0.isMiniaturized, occlusionVisible: $0.occlusionState.contains(.visible)) } ?? false
        if now != occluded { occluded = now; refresh() }
    }
    @objc private func reduceTransparencyChanged() { refresh() }

    /// The capture and the tint, made once the card is first glass. False where the capture can't be made.
    private func makeGround() -> Bool {
        if capture != nil { return true }
        guard !captureUnavailable, let layer else { return false }
        guard let c = ShellView.makeBehindWindowCapture() else {
            captureUnavailable = true
            return false
        }
        let still: [String: any CAAction] = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "opacity": NSNull()]
        c.actions = still
        layer.insertSublayer(c, at: 0)
        capture = c
        if let t = ShellView.makeDesktopTint() {
            t.actions = still
            layer.insertSublayer(t, at: 0)
            tint = t
        }
        placeGround()
        return true
    }

    /// Anchored at the card's bottom left and well past its top and right, which the card's corners clip.
    private var groundFrame: NSRect {
        NSRect(x: 0, y: 0, width: max(bounds.width, 1) + 400, height: max(bounds.height, 1) + 800)
    }

    private func placeGround() {
        let frame = groundFrame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if showsControlGlass { fitControlGlass() }
        for l in [capture, tint].compactMap({ $0 }) where l.frame != frame { l.frame = frame }
        CATransaction.commit()
        // The overlay and material move only once the card has outgrown them, never as it opens or folds.
        if !bounds.isEmpty, !overlay.frame.contains(bounds) { overlay.frame = frame }
        if let material, !material.frame.contains(bounds) { material.frame = frame }
    }

    /// The auto-hiding sidebar's material, made the first time the card is glass in its panel; under everything. Kept
    /// far larger than the card, which clips it, as the capture is (placeGround): sized with the card, it was resized on
    /// every frame of the open animation, and on macOS 27 an open card could keep a strip across its top without it,
    /// the tab rows behind showing through (GitHub #1276).
    private func makeMaterial() -> NSVisualEffectView {
        if let material { return material }
        let m = NSVisualEffectView(frame: groundFrame)
        m.blendingMode = .behindWindow
        m.state = .active
        addSubview(m, positioned: .below, relativeTo: overlay)
        material = m
        return m
    }

    // Keep the existing ground over the rows behind the player. The glass sits over that
    // ground and its tint, inside the click-through fill, below every button and label.
    private func updateControlGlass() {
        guard controlGlass.background != nil || (showsControlGlass && controlOpacity != nil) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let opacity = controlOpacity, !ReduceTransparency.shared.isOn else {
            reflection?.removeFromSuperlayer()
            reflection = nil
            reflectionDark = nil
            controlGlass.remove()
            return
        }
        guard showsControlGlass else {
            // Folding happens on every hover exit. Detach the material for reuse, as tab selections do.
            controlGlass.background?.removeFromSuperview()
            reflection?.removeFromSuperlayer()
            return
        }
        let radius = superview?.layer?.cornerRadius ?? 0
        controlGlass.show(in: self, opacity: opacity, dark: colors.isDark, cornerRadius: radius)
        guard let glass = controlGlass.background else { return }
        glass.layer?.zPosition = 1

        let wash = reflection ?? CAGradientLayer()
        if reflection == nil {
            wash.zPosition = 0.5
            wash.startPoint = CGPoint(x: 0, y: 1)
            wash.endPoint = CGPoint(x: 0.85, y: 0)
            wash.cornerCurve = .continuous
            wash.borderWidth = 0.75
            reflection = wash
        }
        if wash.superlayer == nil { layer?.addSublayer(wash) }
        wash.opacity = Float(opacity)
        if reflectionDark != colors.isDark {
            reflectionDark = colors.isDark
            let ink = colors.isDark ? NSColor.white : NSColor.black
            let stops: [CGFloat] = colors.isDark ? [0.18, 0.045, 0, 0.06] : [0.01, 0.05, 0.10, 0.035]
            wash.colors = stops.map { ink.withAlphaComponent($0).cgColor }
            wash.borderColor = NSColor.white.withAlphaComponent(colors.isDark ? 0.4 : 0.85).cgColor
        }
        wash.cornerRadius = radius
        fitControlGlass()
    }

    private func fitControlGlass() {
        guard let reflection else { return }
        controlGlass.fit(to: bounds)
        let radius = superview?.layer?.cornerRadius ?? 0
        if reflection.cornerRadius != radius, let opacity = controlOpacity {
            controlGlass.show(in: self, opacity: opacity, dark: colors.isDark, cornerRadius: radius)
            reflection.cornerRadius = radius
        }
        if reflection.frame != bounds { reflection.frame = bounds }
    }

    private var controlGlassReadout: String {
        guard let view = controlGlass.background, view.superview != nil else {
            return reflection?.superlayer == nil ? "" : " controls=misaligned"
        }
        guard view.superview === self, view.frame == bounds, reflection?.frame == bounds,
              reflection?.superlayer === layer else { return " controls=misaligned" }
        return " controls=glass@\(Int((view.alphaValue * 100).rounded()))"
    }

    private func refresh() {
        let reduce = ReduceTransparency.shared.isOn
        let floatingGlass = floating ? colors.floatingGlass : nil
        let wantsGlass = (floating ? floatingGlass : colors.glass) != nil
        // The sidebar is glass only where it has its capture (ShellView.usesBackdropLayer), so the card asks the same.
        // The floating panel's material needs none.
        let captureAvailable = wantsGlass && !floating && makeGround()
        ground = NowPlayingTint.glassGround(glass: wantsGlass, active: colors.glassActive, fullScreen: fullScreen, reduceTransparency: reduce,
                                            captureAvailable: captureAvailable, tintAvailable: tint != nil,
                                            floating: floating)
        if ground == .floatingMaterial {
            FloatingSidebarController.useGlassMaterial(makeMaterial(), dark: colors.isDark)
        }
        material?.isHidden = ground != .floatingMaterial
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let glass = floatingGlass ?? colors.glass, ground != .fill {
            layer?.backgroundColor = nil
            overlay.layer?.backgroundColor = glass.cgColor
            overlay.isHidden = false
        } else {
            layer?.backgroundColor = colors.fill.cgColor
            overlay.isHidden = true
        }
        let captureActive = SidebarBackdrop.captureLive(wantsBlur: ground == .behindWindow, miniaturized: false, occluded: occluded)
        if let capture {
            capture.isHidden = !captureActive
            if capture.responds(to: NSSelectorFromString("setEnabled:")) {
                capture.setValue(captureActive, forKey: "enabled")
            }
        }
        // As in ShellView: under the capture at 0.05 (covered), in its place in full screen; out with Reduce transparency.
        if let tint {
            tint.isHidden = ground == .fill || ground == .flat || ground == .floatingMaterial
            tint.opacity = ground == .desktopTint ? 1 : 0.05
        }
        updateControlGlass()
        CATransaction.commit()
    }

    /// cra://debug: "full" while every ground view in use covers the whole card, else which one doesn't and its size
    /// against the card's, then the floating material's size when the card stands on it (GitHub #1276: a strip across
    /// the open card's top showed the rows behind it; the material must not change size as the card opens or folds).
    var coverReadout: String {
        let size = { (r: NSRect) in "\(Int(r.width.rounded()))x\(Int(r.height.rounded()))" }
        let short = [("overlay", overlay), ("material", material)].compactMap { name, view -> String? in
            guard let view, !view.isHidden, !view.frame.contains(bounds) else { return nil }
            return "\(name):\(size(view.frame))@\(Int(view.frame.minY.rounded()))"
        }
        let cover = short.isEmpty ? "full" : short.joined(separator: ",") + "/\(size(bounds))"
        guard let material, !material.isHidden else { return cover + controlGlassReadout }
        return cover + " material=\(size(material.frame))" + controlGlassReadout
    }

    /// The glass overlay's size while shown, e.g. "612x833", or nil while hidden.
    var overlaySizeReadout: String? {
        guard !overlay.isHidden else { return nil }
        return "\(Int(overlay.frame.width.rounded()))x\(Int(overlay.frame.height.rounded()))"
    }

    override func layout() {
        super.layout()
        placeGround()
    }
}
