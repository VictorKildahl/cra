import AppKit

/// Arc's Library glyph: a box with a star, a dot and a triangle above it, which move when the pointer
/// is on the button and go back when it leaves (GitHub #608). Where everything is, and how it moves,
/// is `LibraryGlyph` in CraCore; this view draws its frames, on the display's refresh while a change
/// runs and not at all otherwise.
@MainActor
final class LibraryGlyphView: NSView {
    private var motion = LibraryGlyph.Motion()
    private var link: CADisplayLink?
    /// The frame drawn last, and how many were drawn since the last hover change, for cra://debug.
    private(set) var drawn = LibraryGlyph.Frame(pose: LibraryGlyph.rest)
    private(set) var framesSinceChange = 0
    var dark = false { didSet { if dark != oldValue { needsDisplay = true } } }
    /// Held, the ink turns nearly opaque, as Arc's does (#1750).
    private(set) var pressed = false

    func setPressed(_ on: Bool, animated: Bool) {
        guard on != pressed else { return }
        pressed = on
        if animated, !ReduceMotion.isOn, let l = layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = SidebarButtonPress.duration
            l.add(fade, forKey: "pressInk")
        }
        needsDisplay = true
    }

    /// The ink's opacity: Arc's resting tone, or nearly opaque while held (SidebarButtonPress).
    var inkOpacity: CGFloat { SidebarButtonPress.glyphOpacity(resting: dark ? 0.55 : 0.26, pressed: pressed) }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private(set) var hovered = false
    private var target: LibraryGlyph.Pose { hovered ? LibraryGlyph.hovered : LibraryGlyph.rest }

    func setHovered(_ on: Bool) {
        guard on != hovered else { return }
        hovered = on
        framesSinceChange = 0
        // With Reduce Motion the glyph takes its new place at once.
        if ReduceMotion.isOn || window == nil {
            link?.invalidate()
            link = nil
            motion = LibraryGlyph.Motion(at: target)
            needsDisplay = true
            return
        }
        if link == nil {
            let l = displayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        // Start and sample on the same display clock, including when a hover reverses.
        motion.head(to: target, at: link.timestamp)
        needsDisplay = true
        if motion.isSettled(at: link.timestamp) {
            link.invalidate()
            self.link = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            link?.invalidate()
            link = nil
            motion = LibraryGlyph.Motion(at: target)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let f = motion.frame(at: link?.timestamp ?? CACurrentMediaTime())
        if f != drawn || framesSinceChange == 0 { framesSinceChange += 1 }
        drawn = f
        let ink = dark ? NSColor.white : NSColor.black
        ctx.saveGState()
        ctx.translateBy(x: bounds.midX, y: bounds.midY)
        let lift = f.liftProgress
        if dark, lift > 0 { drawLight(in: ctx, lift: lift) }

        ctx.setFillColor(ink.withAlphaComponent(inkOpacity).cgColor)
        ctx.addPath(LibraryGlyph.boxPath())
        ctx.fillPath(using: .evenOdd)

        let resting: CGFloat = dark ? 0.60 : 0.26
        if f.dotVisible {
            let r = LibraryGlyph.dotRadius
            let opacity = SidebarButtonPress.glyphOpacity(resting: resting, pressed: pressed)
            ctx.setFillColor(ink.withAlphaComponent(opacity * f.piecesOpacity).cgColor)
            ctx.fillEllipse(in: CGRect(x: f.pose.dot.x - r, y: f.pose.dot.y - r, width: 2 * r, height: 2 * r))
        }

        let lifted: CGFloat = dark ? 0.76 : 0.32
        let brightness = resting + (lifted - resting) * lift * lift
        ctx.setAlpha(SidebarButtonPress.glyphOpacity(resting: brightness, pressed: pressed) * f.piecesOpacity)
        // Clip the shapes inside the layer so their glow can fade past the cut-off.
        if lift > 0 {
            ctx.setShadow(offset: .zero, blur: 3, color: ink.withAlphaComponent((dark ? 0.6 : 0.3) * lift).cgColor)
        }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(ink.cgColor)
        ctx.clip(to: CGRect(x: -bounds.width, y: -bounds.height, width: 2 * bounds.width,
                            height: bounds.height + LibraryGlyph.clipBottom))
        ctx.addPath(LibraryGlyph.starPath(center: f.pose.star, angle: f.pose.starAngle))
        ctx.fillPath()
        ctx.setFillColor(ink.withAlphaComponent(f.triangleOpacity).cgColor)
        ctx.addPath(LibraryGlyph.trianglePath(center: f.pose.triangle, angle: f.pose.triangleAngle, scale: f.triangleScale))
        ctx.fillPath()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private static let light = CGGradient(
        colorSpace: CGColorSpaceCreateDeviceGray(),
        colorComponents: [1, 0.15, 1, 0.32, 1, 0.19, 1, 0],
        locations: [0, 1.0 / 6, 7.0 / 12, 1], count: 4)
    private static let edge = CGGradient(
        colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: [1, 0, 1, 1],
        locations: nil, count: 2)

    /// Light rises from the full width of the box and fans out as it fades.
    private func drawLight(in ctx: CGContext, lift: CGFloat) {
        guard let light = Self.light, let edge = Self.edge else { return }
        let box = LibraryGlyph.box
        ctx.saveGState()
        ctx.setAlpha(lift)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let rim = CGPoint(x: box.midX, y: box.minY)
        ctx.drawLinearGradient(light, start: rim, end: CGPoint(x: rim.x, y: rim.y - 10.5), options: [])
        ctx.setBlendMode(.destinationOut)
        for x in [box.minX, box.maxX] {
            let corner = CGPoint(x: x, y: box.minY)
            let inward: CGFloat = x < box.midX ? 1 : -1
            // Pin the light to the corner, then feather the widening beam above it.
            ctx.drawLinearGradient(edge, start: CGPoint(x: x + 0.6 * inward, y: corner.y - 0.4),
                                   end: corner, options: .drawsAfterEndLocation)
            ctx.drawLinearGradient(edge, start: CGPoint(x: x + 2 * inward, y: corner.y),
                                   end: CGPoint(x: x - 3 * inward, y: corner.y + 0.75), options: .drawsAfterEndLocation)
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// For cra://debug?libraryHover: where the glyph was drawn last, and in how many frames.
    var readout: String {
        let p = drawn.pose
        return String(format: "hover=%@ frames=%d star=%.2f,%.2f@%.0f dot=%.2f,%.2f triangle=%.2f,%.2f@%.0f",
                      hovered ? "on" : "off", framesSinceChange, p.star.x, p.star.y, p.starAngle,
                      p.dot.x, p.dot.y, p.triangle.x, p.triangle.y, p.triangleAngle)
    }
}
