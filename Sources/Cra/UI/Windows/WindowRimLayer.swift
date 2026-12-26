import AppKit
import QuartzCore

/// The light line just inside a browser window's edge while the system's shadow, which draws it, is off (WindowRim, #1881):
/// a border on a layer over everything in the window, with the window's corners. A layer, not a view: it takes no clicks,
/// and AppKit lays out no view of its own over the theme frame's.
@MainActor
final class WindowRimLayer {
    private weak var window: NSWindow?
    private let layer = CALayer()
    /// The line on the window, nil while it is off.
    private(set) var rim: WindowRim?

    init(window: NSWindow) {
        self.window = window
        layer.name = "cra.windowRim"
        layer.cornerCurve = .continuous
        layer.zPosition = 10_000
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.isHidden = true
    }

    /// On with the look for the window's appearance and whether it is key, or off.
    func show(_ on: Bool, active: Bool) {
        guard let window, let host = window.contentView, let hostLayer = host.layer else { return }
        let rim = on ? WindowRim.look(dark: window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
                                      active: active, macOSMajor: DrawnWindowShadow.macOS.major) : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.superlayer !== hostLayer { hostLayer.addSublayer(layer) }
        layer.frame = hostLayer.bounds
        if let rim {
            layer.borderWidth = rim.width
            layer.borderColor = CGColor(gray: 1, alpha: rim.white)
            layer.cornerRadius = DrawnWindowShadow.cornerRadius(of: window)
        }
        layer.isHidden = rim == nil
        CATransaction.commit()
        self.rim = rim
    }

    /// For cra://debug?windowRim: "drawn=true white=0.20 width=1.0 radius=16 fills=true top=true lift=9" or
    /// "drawn=false lift=-5". lift is how much lighter the window's own picture is, as the window server has it (nothing
    /// behind it, no shadow), at the outermost pixel of its left side than 4 pt in, in 0-255 steps: the median over the
    /// middle of that side, as the theme's grain moves a single pixel by as much as the line does.
    var readout: String {
        let pixels = window.map { " lift=" + Self.edgeLift($0) } ?? ""
        guard let rim, let host = window?.contentView?.layer else { return "drawn=false" + pixels }
        let top = host.sublayers?.allSatisfy { $0 === layer || $0.zPosition < layer.zPosition } ?? false
        return String(format: "drawn=true white=%.2f width=%.1f radius=%.0f", rim.white, rim.width, layer.cornerRadius)
            + " fills=\(layer.frame == host.bounds && !layer.isHidden) top=\(top)" + pixels
    }

    private typealias CaptureFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    /// The Swift name is marked unavailable; the window server still serves a process its own windows (WindowColourProbe).
    private static let capture: CaptureFn? = {
        guard let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let fn = dlsym(cg, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(fn, to: CaptureFn.self)
    }()

    private static func edgeLift(_ window: NSWindow) -> String {
        // CGRectNull: the window's own bounds; kCGWindowListOptionIncludingWindow; kCGWindowImageBoundsIgnoreFraming |
        // kCGWindowImageBestResolution, so the system's shadow and its line stay out.
        guard let capture, let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue(),
              image.width > 16 else { return "-" }
        // Raw bytes: colorAt converts from the picture's colour space and skews them. The window is opaque at its edge, so
        // the alpha byte is the same in both and drops out of the sum.
        let rep = NSBitmapImageRep(cgImage: image)
        func sum(_ x: Int) -> Int {
            let rows = (rep.pixelsHigh / 4..<max(rep.pixelsHigh / 4 + 1, rep.pixelsHigh * 3 / 4)).map { y in
                var p = [Int](repeating: 0, count: 4)
                rep.getPixel(&p, atX: x, y: y)
                return p.reduce(0, +)
            }
            return rows.sorted()[rows.count / 2]
        }
        let scale = CGFloat(rep.pixelsWide) / max(1, window.frame.width)
        return "\((sum(0) - sum(Int(4 * scale))) / 3)"
    }
}
