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
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let screenPoints = points.map { window.convertPoint(toScreen: view.convert($0, to: nil)) }
        let xs = screenPoints.map(\.x), ys = screenPoints.map(\.y)
        let minX = xs.min()!.rounded(.down), minY = (top - ys.max()!).rounded(.down)
        let maxX = max(minX + 1, ceil(xs.max()! + 0.001)), maxY = max(minY + 1, ceil(top - ys.min()! + 0.001))
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        // kCGWindowListOptionIncludingWindow, kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution
        guard let image = capture(rect, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        guard rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        let scaleX = Double(rep.pixelsWide) / Double(rect.width), scaleY = Double(rep.pixelsHigh) / Double(rect.height)
        var out: [String] = []
        out.reserveCapacity(screenPoints.count)
        for sp in screenPoints {
            let px = min(max(0, Int(((sp.x - rect.minX) * scaleX).rounded(.down))), rep.pixelsWide - 1)
            let py = min(max(0, Int((((top - sp.y) - rect.minY) * scaleY).rounded(.down))), rep.pixelsHigh - 1)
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

    /// Samples `view()` every display frame for `seconds` (waiting for it to exist), then hands back the runs.
    static func record(seconds: Double, view: @escaping @MainActor () -> NSView?, done: @escaping @MainActor (String) -> Void) {
        recordRuns(seconds: seconds, view: view) { runs in
            done(runs.isEmpty ? "none" : runs.map { "\($0.colour)x\($0.count)" }.joined(separator: " "))
        }
    }

    typealias ColourRun = (colour: String, count: Int)

    static func recordRuns(seconds: Double, view: @escaping @MainActor () -> NSView?,
                           done: @escaping @MainActor ([ColourRun]) -> Void) {
        var runs: [ColourRun] = []
        let end = Date().addingTimeInterval(seconds)
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
            MainActor.assumeIsolated {
                if let v = view(), let c = colour(at: v) {
                    if runs.last?.0 == c { runs[runs.count - 1].1 += 1 } else { runs.append((c, 1)) }
                }
                guard Date().isAtOrAfter(end) else { return }
                timer.invalidate()
                done(runs)
            }
        }
    }

    /// Compare composited frames in sRGB code values, allowing for sampling jitter.
    static func channelDistance(_ a: String, _ b: String) -> Int {
        guard let lhs = Int(a, radix: 16), let rhs = Int(b, radix: 16) else { return 255 }
        func delta(_ shift: Int) -> Int { abs(((lhs >> shift) & 255) - ((rhs >> shift) & 255)) }
        return max(delta(16), delta(8), delta(0))
    }
}
