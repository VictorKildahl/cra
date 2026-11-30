import AppKit

/// A now-playing card's ground, under everything else in it. Usually the card's opaque fill
/// (NowPlayingColors.fill). Under Settings ▸ Tabs ▸ "Translucent sidebar", whatever the player's tint
/// (NowPlayingTint.glassOverlay, Ady on Discord, 30 Nov 2026), its own capture of what is behind the window
/// (the sidebar's, ShellView.makeBehindWindowCapture) under one colour that is the sidebar's layers and a
/// little white together, so the card is the translucent sidebar a shade lighter and changes
/// with whatever is behind the window. The capture never sees the tab rows or the cards behind this one.
/// Full screen has nothing behind the window to capture (the sidebar draws the desktop's tint there instead),
/// so the card keeps its fill there, as it does where the capture can't be made.
/// The capture is a sublayer as in ShellView (made a view's own backing layer, AppKit's settings undid its blur
/// and the page behind the window showed through nearly sharp), kept far larger than the card, which clips it,
/// so the open and fold animations never uncover it; the colour is a view sized with the card.
@MainActor
final class NowPlayingFillView: NSView {
    var colors: NowPlayingColors { didSet { refresh() } }
    /// Whether the card shows the glass now (cra://debug's card readout).
    private(set) var isGlass = false
    private var capture: CALayer?
    private var captureUnavailable = false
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
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The ground takes no clicks: the card under it does.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(fullScreenChanged), name: name, object: window)
            }
        }
        refresh()
    }

    @objc private func fullScreenChanged() { refresh() }

    private func makeCapture() -> CALayer? {
        if let capture { return capture }
        guard !captureUnavailable, let layer else { return nil }
        guard let c = ShellView.makeBehindWindowCapture() else {
            captureUnavailable = true
            return nil
        }
        c.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        layer.insertSublayer(c, at: 0)
        capture = c
        placeCapture()
        return c
    }

    /// Anchored at the card's bottom left and well past its top and right, which the card's corners clip.
    private func placeCapture() {
        guard let capture else { return }
        let frame = NSRect(x: 0, y: 0, width: max(bounds.width, 1) + 400, height: max(bounds.height, 1) + 800)
        guard capture.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capture.frame = frame
        CATransaction.commit()
    }

    private func refresh() {
        let fullScreen = window?.styleMask.contains(.fullScreen) ?? false
        let glass = fullScreen ? nil : colors.glass
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let glass, makeCapture() != nil {
            layer?.backgroundColor = nil
            overlay.layer?.backgroundColor = glass.cgColor
            overlay.isHidden = false
            capture?.isHidden = false
            isGlass = true
        } else {
            layer?.backgroundColor = colors.fill.cgColor
            overlay.isHidden = true
            capture?.isHidden = true
            isGlass = false
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        if overlay.frame != bounds { overlay.frame = bounds }
        placeCapture()
    }
}
