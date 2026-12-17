import AppKit
import ImageIO
import QuartzCore

/// Visual stand-in layered directly over an on-screen page host view while Chromium executes a
/// `captureBeyondViewport: true` `Page.captureScreenshot`, hiding the transient `RenderWidgetHostViewCocoa`
/// resize and canvas background flash without modifying hidden/windowless tabs (#1834).
@MainActor
final class PageCaptureFreezeView: NSView {
    init(frame: NSRect, image: CGImage, scale: CGFloat) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.contentsScale = scale
        layer?.masksToBounds = true
        layer?.contents = image
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

/// Manages one page's active visual freeze session with guaranteed cleanup across completion,
/// timeout, cancellation, navigation, tab switches, view hides, and window close (#1834).
@MainActor
final class PageCaptureFreezeOverlay {
    private static let decodeQueue = DispatchQueue(label: "app.cra.capture-freeze", qos: .userInitiated)

    private var activeToken: UUID?
    private var freezeView: PageCaptureFreezeView?
    private weak var trackedHostView: NSView?
    private weak var trackedSuperview: NSView?
    private weak var trackedWindow: NSWindow?
    private var hiddenObservation: NSKeyValueObservation?
    private var windowObservation: NSKeyValueObservation?
    private var frameObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var windowMiniaturizeObserver: NSObjectProtocol?
    private var maxTimer: DispatchWorkItem?

    var isShowing: Bool { freezeView != nil }

    func beginSession() -> UUID {
        cancelAll()
        let token = UUID()
        activeToken = token
        return token
    }

    func isActive(_ token: UUID) -> Bool { activeToken == token }

    func isShowing(_ token: UUID) -> Bool { activeToken == token && freezeView != nil }

    func end(token: UUID) {
        guard activeToken == token else { return }
        cancelAll()
    }

    func show(image: CGImage, over hostView: NSView, token: UUID) {
        guard activeToken == token,
              let superview = hostView.superview,
              let window = hostView.window,
              !hostView.bounds.isEmpty else {
            return
        }
        clearOverlay()

        let scale = CGFloat(PageCaptureFreeze.layerScale(
            pixelWidth: image.width,
            viewWidth: Double(hostView.bounds.width),
            backingScale: Double(window.backingScaleFactor)
        ))
        let view = PageCaptureFreezeView(frame: hostView.frame, image: image, scale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        superview.addSubview(view, positioned: .above, relativeTo: hostView)
        superview.layoutSubtreeIfNeeded()
        CATransaction.commit()
        CATransaction.flush()

        freezeView = view
        trackedHostView = hostView
        trackedSuperview = superview
        trackedWindow = window

        hostView.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: hostView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncHostFrame() }
        }
        hiddenObservation = hostView.observe(\.isHidden, options: [.new]) { [weak self] view, _ in
            MainActor.assumeIsolated {
                if view.isHidden { self?.cancelAll() }
            }
        }
        windowObservation = hostView.observe(\.window, options: [.new]) { [weak self] view, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if view.window !== self.trackedWindow { self.cancelAll() }
            }
        }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelAll() }
        }
        windowMiniaturizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMiniaturizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelAll() }
        }

        let safety = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.end(token: token) }
        }
        maxTimer = safety
        DispatchQueue.main.asyncAfter(deadline: .now() + PageCaptureFreeze.maxFreezeDuration, execute: safety)
    }

    func cancelAll() {
        activeToken = nil
        clearOverlay()
    }

    static func clearViews(in superview: NSView) {
        let stale = superview.subviews.compactMap { $0 as? PageCaptureFreezeView }
        guard !stale.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in stale { view.removeFromSuperview() }
        CATransaction.commit()
    }

    /// Decodes a `Page.captureScreenshot` response into an opaque BGRX `CGImage` off the main thread
    /// so Core Animation does not stall the first commit decoding a PNG on the main thread.
    static func decodeImage(fromJSON json: String?, then done: @escaping @MainActor (CGImage?) -> Void) {
        decodeQueue.async {
            let image = decodeDrawableImage(fromJSON: json)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { done(image) }
            }
        }
    }

    private func syncHostFrame() {
        guard let host = trackedHostView,
              let freezeView,
              host.superview === trackedSuperview,
              host.window === trackedWindow,
              !host.isHidden,
              !host.bounds.isEmpty else {
            cancelAll()
            return
        }
        if freezeView.frame != host.frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            freezeView.frame = host.frame
            CATransaction.commit()
        }
    }

    private func clearOverlay() {
        maxTimer?.cancel()
        maxTimer = nil
        hiddenObservation?.invalidate()
        hiddenObservation = nil
        windowObservation?.invalidate()
        windowObservation = nil
        for observer in [frameObserver, windowCloseObserver, windowMiniaturizeObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        frameObserver = nil
        windowCloseObserver = nil
        windowMiniaturizeObserver = nil
        trackedHostView = nil
        trackedSuperview = nil
        trackedWindow = nil
        if let view = freezeView {
            freezeView = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.removeFromSuperview()
            CATransaction.commit()
            CATransaction.flush()
        }
    }

    nonisolated private static func decodeDrawableImage(fromJSON json: String?) -> CGImage? {
        guard let data = PageCaptureFreeze.decodeImageData(fromJSON: json),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
              decoded.width > 0, decoded.height > 0 else {
            return nil
        }
        let space = decoded.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil,
            width: decoded.width,
            height: decoded.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
        return context.makeImage()
    }

    deinit {
        maxTimer?.cancel()
        hiddenObservation?.invalidate()
        windowObservation?.invalidate()
        for observer in [frameObserver, windowCloseObserver, windowMiniaturizeObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        let staleView = freezeView
        if let staleView {
            if Thread.isMainThread {
                MainActor.assumeIsolated { staleView.removeFromSuperview() }
            } else {
                DispatchQueue.main.async { staleView.removeFromSuperview() }
            }
        }
    }
}
