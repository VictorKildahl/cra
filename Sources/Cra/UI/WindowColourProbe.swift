import AppKit

/// What the window server shows at the centre of a page, frame by frame (cra://debug?pageColours=): the colours a
/// person sees while a page opens, as runs ("000000x40 FFFFFF x9 0D1117x30"). A process may read its own windows
/// without Screen Recording access.
@MainActor
enum WindowColourProbe {
    private typealias CaptureFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let capture: CaptureFn? = {
        // The Swift name is marked unavailable; the window server still serves a process its own windows.
        guard let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let fn = dlsym(cg, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(fn, to: CaptureFn.self)
    }()

    private static func hex(_ color: NSColor?, alpha: Bool = false) -> String? {
        guard let pixel = color?.usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
        let r = byte(pixel.redComponent), g = byte(pixel.greenComponent), b = byte(pixel.blueComponent)
        return alpha ? String(format: "%02X%02X%02X%02X", r, g, b, byte(pixel.alphaComponent))
            : String(format: "%02X%02X%02X", r, g, b)
    }

    /// The colour at the centre of `view` as composited on screen, "RRGGBB"; nil while it has no window.
    static func colour(at view: NSView) -> String? {
        colours(in: view, at: [NSPoint(x: view.bounds.midX, y: view.bounds.midY)])?.first
    }

    /// The colours at `points` (in `view.bounds` coordinates) as composited on screen, "RRGGBB"; nil while `view` has no window.
    static func colours(in view: NSView, at points: [NSPoint]) -> [String]? {
        guard let window = view.window, let capture, !view.bounds.isEmpty, !points.isEmpty else { return nil }
        let frame = window.frame
        guard !frame.isEmpty else { return nil }
        // CGRectNull captures the window's own backing image regardless of display bounds, so corners overhanging a
        // display edge or off-screen windows don't read as 000000. kCGWindowListOptionIncludingWindow,
        // kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution.
        guard let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        guard rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        let backing = Double(window.backingScaleFactor > 0 ? window.backingScaleFactor : 1)
        let scale = abs(Double(rep.pixelsWide) - Double(frame.width) * backing) <= min(16, max(4, Double(frame.width) * backing * 0.1))
            ? backing : Double(rep.pixelsWide) / Double(frame.width)
        let padX = (Double(rep.pixelsWide) - Double(frame.width) * scale) / 2
        let padY = (Double(rep.pixelsHigh) - Double(frame.height) * scale) / 2
        var out: [String] = []
        out.reserveCapacity(points.count)
        for pt in points {
            let wp = view.convert(pt, to: nil)
            let px = min(max(0, Int((Double(wp.x) * scale + padX).rounded(.down))), rep.pixelsWide - 1)
            let py = min(max(0, Int((Double(frame.height - wp.y) * scale + padY).rounded(.down))), rep.pixelsHigh - 1)
            guard let colour = hex(rep.colorAt(x: px, y: py)) else { return nil }
            out.append(colour)
        }
        return out
    }

    /// Five probe points spanning `view.bounds` (center plus 4 corners inset by `inset`) to detect partial-pane shrinks.
    static func fivePoints(in view: NSView, inset: CGFloat = 24) -> [NSPoint] {
        let b = view.bounds
        let dx = min(inset, max(0, b.width / 4))
        let dy = min(inset, max(0, b.height / 4))
        return [
            NSPoint(x: b.midX, y: b.midY),
            NSPoint(x: b.minX + dx, y: b.maxY - dy),
            NSPoint(x: b.maxX - dx, y: b.maxY - dy),
            NSPoint(x: b.minX + dx, y: b.minY + dy),
            NSPoint(x: b.maxX - dx, y: b.minY + dy),
        ]
    }

    /// The pixel in the middle of `window`'s own picture, alone (nothing behind it), "RRGGBBAA": AA 00 where the window
    /// draws nothing, as a see-through title bar does (#1651). nil while the window server has no picture of it.
    static func ownPixel(_ window: NSWindow) -> String? {
        guard let capture else { return nil }
        // CGRectNull: the window's own bounds, wherever it is, even slid up above the screen.
        guard let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue(),
              image.width > 0, image.height > 0 else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        return hex(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2), alpha: true)
    }

    /// The pixel `x`, `y` pixels into `window`'s own picture (from its top left; negative from its right or bottom),
    /// alone, "RRGGBBAA": AA 00 where the window draws nothing (the find bar's corners, #1812).
    static func ownPixel(_ window: NSWindow, x: Int, y: Int) -> String? {
        guard let capture else { return nil }
        guard let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue(),
              image.width > 0, image.height > 0 else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        let px = x < 0 ? rep.pixelsWide + x : x, py = y < 0 ? rep.pixelsHigh + y : y
        guard (0..<rep.pixelsWide).contains(px), (0..<rep.pixelsHigh).contains(py) else { return nil }
        return hex(rep.colorAt(x: px, y: py), alpha: true)
    }

    /// What the screen shows at the middle of `window` (it and Cra's windows under it, composited), "RRGGBB": over a
    /// page in a known colour, a see-through title bar shows that colour, a solid one doesn't (#1651).
    static func shownPixel(middleOf window: NSWindow) -> String? {
        guard let capture else { return nil }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let f = window.frame
        let rect = CGRect(x: f.midX.rounded(.down), y: (top - f.midY).rounded(.down), width: 1, height: 1)
        // kCGWindowListOptionOnScreenBelowWindow | kCGWindowListOptionIncludingWindow
        guard let image = capture(rect, 1 << 2 | 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() else { return nil }
        return hex(NSBitmapImageRep(cgImage: image).colorAt(x: 0, y: 0))
    }

    /// Samples `view()` every display frame for `seconds` (waiting for it to exist), then hands back the runs. `at`: a
    /// point that many points from the view's top left instead of its centre (#2332: a dark menu down a light page).
    /// `until`: the colours to see (ShownColours); the recording ends once the page has settled on the last, and
    /// `seconds` is the longest it waits.
    static func record(seconds: Double, at: NSPoint? = nil, until: String? = nil, view: @escaping @MainActor () -> NSView?,
                       done: @escaping @MainActor (String) -> Void) {
        sample(seconds: seconds, at: at, until: until, view: view) { done($0.text) }
    }

    typealias ColourRun = ShownColours.Run

    static func recordRuns(seconds: Double, at: NSPoint? = nil, view: @escaping @MainActor () -> NSView?,
                           done: @escaping @MainActor ([ColourRun]) -> Void) {
        sample(seconds: seconds, at: at, until: nil, view: view) { done($0.runs) }
    }

    private static func sample(seconds: Double, at: NSPoint?, until: String?, view: @escaping @MainActor () -> NSView?,
                               done: @escaping @MainActor (ShownColours) -> Void) {
        var shown = ShownColours(awaiting: until)
        let end = Date().addingTimeInterval(seconds)
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
            MainActor.assumeIsolated {
                if let v = view(), let c = colour(at: at, in: v) { shown.add(c) }
                guard shown.isSettled || Date().isAtOrAfter(end) else { return }
                timer.invalidate()
                done(shown)
            }
        }
    }

    /// What is on screen `offset` points from `view`'s top left, or at its centre without one.
    private static func colour(at offset: NSPoint?, in view: NSView) -> String? {
        guard let offset else { return colour(at: view) }
        return colours(in: view, at: [point(offset, in: view)])?.first
    }

    /// `offset` points from `view`'s top left, in its own coordinates.
    static func point(_ offset: NSPoint, in view: NSView) -> NSPoint {
        NSPoint(x: view.bounds.minX + offset.x, y: view.isFlipped ? view.bounds.minY + offset.y : view.bounds.maxY - offset.y)
    }

    /// Compare composited frames in sRGB code values, allowing for sampling jitter.
    static func channelDistance(_ a: String, _ b: String) -> Int {
        ShownColours.channelDistance(a, b)
    }
}
