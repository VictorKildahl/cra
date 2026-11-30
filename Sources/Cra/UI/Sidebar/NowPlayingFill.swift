import AppKit

/// A now-playing card's ground, under everything else in it. Usually the card's opaque fill
/// (NowPlayingColors.fill). Under Settings ▸ Tabs ▸ "Translucent sidebar" with "Player in the space's colour"
/// (NowPlayingTint.glassOverlay, Ady on Discord, 30 Nov 2026), its own capture of what is behind the window
/// (the sidebar's, ShellView.makeBehindWindowCapture) under one colour that is the sidebar's layers and a
/// selected tab's white together, so the card is the translucent sidebar under a selected row and changes
/// with whatever is behind the window. The capture never sees the tab rows or the cards behind this one.
/// Full screen has nothing behind the window to capture (the sidebar draws the desktop's tint there instead),
/// so the card keeps its fill there, as it does where the capture can't be made.
/// The capture and the colour are views sized with the card, so its open and fold animations carry them.
@MainActor
final class NowPlayingFillView: NSView {
    var colors: NowPlayingColors { didSet { refresh() } }
    /// Whether the card shows the glass now (cra://debug's card readout).
    private(set) var isGlass = false
    private var capture: NowPlayingCaptureView?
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

    private func makeCapture() -> NowPlayingCaptureView? {
        if let capture { return capture }
        guard !captureUnavailable else { return nil }
        guard let c = NowPlayingCaptureView(capture: ShellView.makeBehindWindowCapture()) else {
            captureUnavailable = true
            return nil
        }
        c.frame = bounds
        c.autoresizingMask = [.width, .height]
        addSubview(c, positioned: .below, relativeTo: overlay)
        capture = c
        return c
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
        if let capture, capture.frame != bounds { capture.frame = bounds }
    }
}

/// A view whose own layer is the behind-window capture, so it is resized (and animated) as a view.
private final class NowPlayingCaptureView: NSView {
    private let capture: CALayer

    init?(capture c: CALayer?) {
        guard let c else { return nil }
        capture = c
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { capture }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
