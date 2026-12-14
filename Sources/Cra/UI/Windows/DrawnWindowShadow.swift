import AppKit
import QuartzCore

/// The window that holds a drawn shadow: never key or main, and clicks go through it.
final class DrawnShadowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Where it is put: round the window, its top above a window right under the menu bar. AppKit kept windows out of
    /// the menu bar as they went on screen, so the shadow went down by as much and its edge ran under the window's.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A see-through browser window's shadow, drawn once in a click-through window right under it (WindowShadow.Kind, #1068).
/// macOS redraws the system shadow of a see-through window whenever anything on the screen changes, so an idle Cra
/// window kept WindowServer's GPU busy, several times as busy as without it. This shadow is a still picture the window
/// server only places: a nine-part image of the system's shadow (DrawnShadowLook), stretched to the window's size.
@MainActor
final class DrawnWindowShadow {
    private weak var owner: NSWindow?
    private var panel: DrawnShadowPanel?
    /// The look on screen, nil while hidden.
    private(set) var look: DrawnShadowLook?
    private var imageKey: ImageKey?

    private struct ImageKey: Hashable {
        var active: Bool
        var radius: CGFloat
        var scale: CGFloat
    }

    /// One image per look, corner radius and screen scale: a few hundred KB each, made once.
    private static var images: [ImageKey: CGImage] = [:]

    /// The macOS it runs on, for WindowShadow.kind (#1672). `cra://debug?shadowMacOS=<n>` plays another one, 0 the real one.
    static var macOSMajorOverride: Int?
    static var macOSMajor: Int { macOSMajorOverride ?? ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

    init(owner: NSWindow) {
        self.owner = owner
    }

    var isShown: Bool { look != nil && panel?.isVisible == true }

    /// Under the window, with the key window's look or any other window's.
    func show(active: Bool) {
        guard let owner else { return }
        let look = DrawnShadowLook.look(active: active)
        let panel = self.panel ?? makePanel()
        let key = ImageKey(active: active, radius: Self.cornerRadius(of: owner), scale: max(1, owner.backingScaleFactor))
        if key != imageKey, let image = Self.image(for: key, look: look), let layer = panel.contentView?.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = image
            layer.contentsScale = key.scale
            layer.contentsCenter = look.stretchableCenter(cornerRadius: Double(key.radius))
            CATransaction.commit()
            imageKey = key
        }
        self.look = look
        fit()
        if panel.parent !== owner {
            panel.parent?.removeChildWindow(panel)
            // A child goes in and out with its window (Spaces, minimizing, ordering) and moves with it in the same frame.
            owner.addChildWindow(panel, ordered: .below)
        }
    }

    func hide() {
        look = nil
        guard let panel, panel.parent != nil || panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// The window moved or changed size: the shadow follows.
    func fit() {
        guard let owner, let panel, let look else { return }
        let frame = look.frame(around: owner.frame)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
    }

    /// For cra://debug?windowShadow: "drawn=active frame=…" or "drawn=none".
    var readout: String {
        guard let look, let panel else { return "drawn=none" }
        let f = panel.frame
        return "drawn=\(look == .active ? "active" : "inactive") visible=\(panel.isVisible) below=\(panel.parent === owner)"
            + String(format: " frame=%.0f,%.0f,%.0fx%.0f", f.minX, f.minY, f.width, f.height)
    }

    /// Whether the shadow's window is where `look` puts it round the window's frame, for cra://debug?drawnShadowFits.
    var fits: Bool {
        guard let owner, let panel, let look else { return false }
        return panel.frame == look.frame(around: owner.frame)
    }

    /// The window number of the shadow's window, for a capture of it alone (cra://debug?drawnShadow).
    var windowNumber: Int? { isShown ? panel?.windowNumber : nil }

    private func makePanel() -> DrawnShadowPanel {
        let p = DrawnShadowPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.isExcludedFromWindowsMenu = true
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.collectionBehavior = [.ignoresCycle]
        p.setAccessibilityElement(false)
        let view = NSView(frame: p.contentLayoutRect)
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .never
        view.layer?.contentsGravity = .resize
        view.setAccessibilityElement(false)
        p.contentView = view
        panel = p
        return p
    }

    /// The window's corner radius as AppKit draws it (16 pt on macOS 26), read where AppKit answers.
    static func cornerRadius(of window: NSWindow) -> CGFloat {
        if window.responds(to: NSSelectorFromString("_cornerRadius")),
           let r = (window.value(forKey: "_cornerRadius") as? NSNumber).map({ CGFloat($0.doubleValue) }), r > 0, r < 64 {
            return r
        }
        return 16
    }

    /// The shadow of the window's shape at its size in the image (DrawnShadowLook.shapeSize), cut out where the window is,
    /// with the ring round it: what the system draws, in pixels at `key.scale`.
    private static func image(for key: ImageKey, look: DrawnShadowLook) -> CGImage? {
        if let made = images[key] { return made }
        let s = key.scale
        let shape = look.shapeSize(cornerRadius: Double(key.radius))
        let width = Int(((shape.width + look.left + look.right) * s).rounded()), height = Int(((shape.height + look.top + look.bottom) * s).rounded())
        let ring = CGFloat(look.ringWidth) * s
        // CoreGraphics is y up here: the bottom reach comes first.
        let shapeRect = CGRect(x: CGFloat(look.left) * s, y: CGFloat(look.bottom) * s, width: shape.width * s, height: shape.height * s)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let window = shapeImage(size: shapeRect.size, radius: key.radius * s),
              let outline = shapeImage(size: shapeRect.insetBy(dx: -ring, dy: -ring).size, radius: key.radius * s + ring) else { return nil }
        // The shadow's blur and offset are in pixels: CoreGraphics keeps them out of the transform.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -CGFloat(look.drop) * s), blur: CGFloat(look.blur) * s,
                      color: CGColor(gray: 0, alpha: CGFloat(look.opacity)))
        ctx.draw(window, in: shapeRect)
        ctx.restoreGState()
        ctx.setAlpha(CGFloat(look.ringOpacity))
        ctx.draw(outline, in: shapeRect.insetBy(dx: -ring, dy: -ring))
        ctx.setAlpha(1)
        // Nothing under the window itself: its see-through parts show what is behind it, as with the system's shadow.
        ctx.setBlendMode(.destinationOut)
        ctx.draw(window, in: shapeRect)
        let image = ctx.makeImage()
        images[key] = image
        return image
    }

    /// The window's shape, black, with the continuous corners macOS gives windows.
    private static func shapeImage(size: CGSize, radius: CGFloat) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: width, height: height)
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.render(in: ctx)
        return ctx.makeImage()
    }
}
