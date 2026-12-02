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
    private var capture: CALayer?
    private var tint: CALayer?
    private var captureUnavailable = false
    /// The window's full screen, from its will-enter and will-exit notifications as ShellView's windowFullscreen,
    /// so the card swaps its ground with the sidebar's rather than after the animation.
    private var fullScreen = false
    /// In the auto-hiding sidebar's panel, which draws its own material (#1114).
    private var floating = false
    private var material: NSVisualEffectView?
    private let overlay = NSView()

    init(colors: NowPlayingColors) {
        self.colors = colors
        super.init(frame: .zero)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.autoresizingMask = [.width, .height]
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
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            center.removeObserver(self, name: name, object: nil)
        }
        if let window {
            center.addObserver(self, selector: #selector(willEnterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(willExitFullScreen), name: NSWindow.willExitFullScreenNotification, object: window)
            // A full screen the window gave up without the will-exit (a failed transition) still ends here.
            center.addObserver(self, selector: #selector(fullScreenSettled), name: NSWindow.didEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(fullScreenSettled), name: NSWindow.didExitFullScreenNotification, object: window)
        }
        fullScreen = window?.styleMask.contains(.fullScreen) ?? false
        floating = window is FloatingSidebarPanel
        refresh()
    }

    @objc private func willEnterFullScreen() { fullScreen = true; refresh() }
    @objc private func willExitFullScreen() { fullScreen = false; refresh() }
    @objc private func fullScreenSettled() { fullScreen = window?.styleMask.contains(.fullScreen) ?? false; refresh() }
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
    private func placeGround() {
        let frame = NSRect(x: 0, y: 0, width: max(bounds.width, 1) + 400, height: max(bounds.height, 1) + 800)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [capture, tint].compactMap({ $0 }) where l.frame != frame { l.frame = frame }
        CATransaction.commit()
    }

    /// The auto-hiding sidebar's material, made the first time the card is glass in its panel; under everything.
    private func makeMaterial() -> NSVisualEffectView {
        if let material { return material }
        let m = NSVisualEffectView(frame: bounds)
        m.autoresizingMask = [.width, .height]
        m.blendingMode = .behindWindow
        m.state = .active
        addSubview(m, positioned: .below, relativeTo: overlay)
        material = m
        return m
    }

    private func refresh() {
        let reduce = ReduceTransparency.shared.isOn
        let floatingGlass = floating ? colors.floatingGlass : nil
        let wantsGlass = (floating ? floatingGlass : colors.glass) != nil
        // The sidebar is glass only where it has its capture (ShellView.usesBackdropLayer), so the card asks the same.
        // The floating panel's material needs none.
        let captureAvailable = wantsGlass && !floating && makeGround()
        ground = NowPlayingTint.glassGround(glass: wantsGlass, fullScreen: fullScreen, reduceTransparency: reduce,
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
        capture?.isHidden = ground != .behindWindow
        // As in ShellView: under the capture at 0.05 (covered), in its place in full screen; out with Reduce transparency.
        if let tint {
            tint.isHidden = ground == .fill || ground == .flat || ground == .floatingMaterial
            tint.opacity = ground == .desktopTint ? 1 : 0.05
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        if overlay.frame != bounds { overlay.frame = bounds }
        placeGround()
    }
}
