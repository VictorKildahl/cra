import AppKit
import SwiftUI

// The rows of a space's tab list, drawn by AppKit (see SpaceListView). Each row is a plain
// layer-backed view: hover comes from the list's one tracking area, clicks and drags from the
// row's own mouse events. Rows draw what their model says and nothing else; the list rebuilds
// the models when the store changes and hands a row a new one only when it differs.

/// The palette's colours as AppKit colours, converted once per list update.
struct SidebarColors: Equatable {
    var isDark = false
    var textPrimary = NSColor.labelColor
    var textSecondary = NSColor.secondaryLabelColor
    var textTertiary = NSColor.tertiaryLabelColor
    var hoverFill = NSColor.clear
    var selectedFill = NSColor.clear
    var separator = NSColor.separatorColor
    var pillFill = NSColor.clear
    var pillHoverFill = NSColor.clear
    var countBadgeFill = NSColor.clear
    /// Settings ▸ Design ▸ Sidebar ▸ Selected tab glow: the hairline and glow around the palette fill, nil for Off.
    var selectedTab: SelectedTabLook?

    init() {}

    init(_ p: SpacePalette, glow: SelectedTabGlow) {
        self.init(p)
        selectedTab = SelectedTabLook.look(glow, dark: p.isDark)
    }

    init(_ p: SpacePalette) {
        isDark = p.isDark
        textPrimary = NSColor(p.textPrimary)
        textSecondary = NSColor(p.textSecondary)
        textTertiary = NSColor(p.textTertiary)
        hoverFill = NSColor(p.hoverFill)
        selectedFill = NSColor(p.selectedFill)
        separator = NSColor(p.separator)
        pillFill = NSColor(p.pillFill)
        pillHoverFill = NSColor(p.pillHoverFill)
        countBadgeFill = NSColor(p.countBadgeFill)
    }

    /// SidebarIconButton's glyph tone outside the header (no active state).
    var glyph: NSColor { isDark ? NSColor.white.withAlphaComponent(0.55) : NSColor.black.withAlphaComponent(0.26) }
    /// The fill of a picked row that isn't the open tab (#1972): Arc's (SidebarRowPicks.fill), the same under the pointer.
    var pickedFill: NSColor {
        let f = SidebarRowPicks.fill(dark: isDark)
        return (f.white ? NSColor.white : NSColor.black).withAlphaComponent(f.alpha)
    }
    /// The space header's title and a tab group's name, dimmer than other secondary text: white 0.45
    /// on dark themes (1 Nov), black 0.46 on light ones (Arc 1.172.1 at 1x, 9 Nov, GitHub #293).
    var sectionTitle: NSColor {
        let t = SidebarTones.sectionTitle(dark: isDark)
        return (t.white ? NSColor.white : NSColor.black).withAlphaComponent(t.alpha)
    }
    /// ↓ Clear above Today at rest (SidebarTones.todayClear): dimmer than the tertiary text over a dark space, as Arc's.
    var todayClear: NSColor {
        let t = SidebarTones.todayClear(dark: isDark)
        return (t.white ? NSColor.white : NSColor.black).withAlphaComponent(t.alpha)
    }
    /// A one-colour favicon or GitHub's mark on the sidebar.
    var monoGlyph: NSColor { isDark ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.85) }
}

extension NSColor {
    /// A CraCore colour, in sRGB.
    convenience init(_ c: ArcThemeData.Color) {
        self.init(srgbRed: c.rgb.r, green: c.rgb.g, blue: c.rgb.b, alpha: c.alpha)
    }
}

enum SidebarSymbols {
    /// Arc's ↻ for a site that refreshes ignoring the cache (#942): the arrow with a second head behind its own.
    static let ignoreCacheReload = "cra.arrow.clockwise.ignoringCache"
    /// Arc's squircle site controls glyph (CraCore SiteControlsGlyph, #1742), `size` points square.
    static let siteControls = "cra.siteControls"
    /// Arc's boosted glyph, the squircle filled with its sliders cut out (CraCore BoostSparks, #1769).
    static let siteControlsBoosted = "cra.siteControls.boosted"
    private static func siteControlsImage(size: CGFloat, boosted: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.addPath(boosted ? SiteControlsGlyph.filledOutline(side: Double(size)) : SiteControlsGlyph.outline(side: Double(size)))
            cg.setFillColor(NSColor.black.cgColor)
            cg.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// A space's icon glyph: Arc's Ionicons planet, pizza, skull or shapes for their SF Symbol stand-ins (#944), else `image`.
    static func spaceImage(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
        IoniconSpaceGlyph.image(forSymbol: name, pointSize: size) ?? image(name, size: size, weight: weight)
    }

    /// The developer bar’s portrait capture button: a flower over a transparency grid.
    static let portraitCapture = "cra.portraitCapture"
    private static func portraitCaptureImage(size: CGFloat) -> NSImage? {
        guard let flower = image("camera.macro", size: size, weight: .semibold) else { return nil }
        let result = NSImage(size: NSSize(width: 17, height: 13), flipped: false) { rect in
            NSColor.black.set()
            let frame = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 1.75, yRadius: 1.75)
            frame.lineWidth = 1
            frame.stroke()

            let grid = rect.insetBy(dx: 1.8, dy: 1.8)
            let tile = NSSize(width: grid.width / 7, height: grid.height / 5)
            NSColor.black.withAlphaComponent(0.4).setFill()
            for row in 0..<5 {
                for column in 0..<7 where (row + column).isMultiple(of: 2) {
                    NSRect(x: grid.minX + CGFloat(column) * tile.width, y: grid.minY + CGFloat(row) * tile.height,
                           width: tile.width, height: tile.height).fill()
                }
            }

            // Knock the grid out around the SF Symbol, following its petals and leaves.
            let box = NSRect(x: 4, y: 2.75, width: 9, height: 8.5)
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4
                flower.draw(in: box.offsetBy(dx: 0.6 * cos(angle), dy: 0.6 * sin(angle)),
                            from: .zero, operation: .destinationOut, fraction: 1)
            }
            flower.draw(in: box)
            return true
        }
        result.isTemplate = true
        return result
    }

    private struct ImageKey: Hashable {
        let name: String
        let size: CGFloat
        let weight: NSFont.Weight
    }
    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var imageCache: [ImageKey: NSImage] = [:]

    static func image(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
        let key = ImageKey(name: name, size: size, weight: weight)
        cacheLock.lock()
        if let cached = imageCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let built: NSImage?
        if name == portraitCapture { built = portraitCaptureImage(size: size) }
        else if name == ignoreCacheReload { built = ignoreCacheReloadImage(size: size, weight: weight) }
        else if name == siteControls { built = siteControlsImage(size: size) }
        else if name == siteControlsBoosted { built = siteControlsImage(size: size, boosted: true) }
        else {
            built = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size, weight: weight))
        }
        guard let built else { return nil }
        cacheLock.lock()
        imageCache[key] = built
        cacheLock.unlock()
        return built
    }

    /// A glyph before an address or a search: Arc's short-handled magnifier (ArcGlassImage) in place of SF's
    /// `magnifyingglass`, whose handle reaches twice as far past the ring (#1400), and SF's symbols for the rest.
    static func addressImage(_ name: String, size: CGFloat) -> NSImage? {
        name == "magnifyingglass" ? ArcGlassImage.image(size: size) : image(name, size: size, weight: .medium)
    }

    /// The symbol for what a refresh button shows (RefreshButton.Glyph, #1733).
    static func refresh(_ glyph: RefreshButton.Glyph) -> String {
        switch glyph {
        case .reload: "arrow.clockwise"
        case .ignoreCacheReload: ignoreCacheReload
        case .stop: "xmark"
        }
    }

    /// Arc's double-headed ↻ (icon-browser-navigation-force-reload, #942, #1733): a circle open from its right to its top,
    /// whose line runs on from the top into a head, and a second head on its own just ahead of that one, with no line
    /// between them. Stroked from Arc's 20 pt vector, its points as offsets from the circle's centre (y up), and sized
    /// and placed as arrow.clockwise is at `size`: the circle's centre sits 1/16 of the height below the image's middle
    /// (NSImageView.pressTurn), its outer edge 0.47 × the point size out.
    private static func ignoreCacheReloadImage(size: CGFloat, weight: NSFont.Weight) -> NSImage? {
        guard let base = image("arrow.clockwise", size: size, weight: weight) else { return nil }
        let s = base.size
        // Arc's line is a touch thicker or thinner as the weight goes.
        let g = DoubleArrowGlyph.self
        let k = size * 0.47 / g.outerRadius
        let line = g.lineWidth * k * (weight == .regular ? 0.9 : weight == .semibold ? 1.12 : weight == .bold ? 1.25 : 1)
        let out = NSImage(size: s, flipped: false) { _ in
            let c = NSPoint(x: s.width / 2, y: s.height / 2 - s.height / 16)
            func at(_ p: DoubleArrowGlyph.Point) -> NSPoint { NSPoint(x: c.x + p.x * k, y: c.y + p.y * k) }
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: g.circleRadius * k, startAngle: 0, endAngle: 90, clockwise: true)
            for (i, stroke) in [g.tail, g.backLowerArm, g.frontHead].enumerated() {
                for (j, point) in stroke.enumerated() where i > 0 || j > 0 {
                    if j == 0 { p.move(to: at(point)) } else { p.line(to: at(point)) }
                }
            }
            p.lineWidth = line
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            NSColor.black.setStroke()
            p.stroke()
            return true
        }
        out.isTemplate = true
        out.accessibilityDescription = L10n.tr("Refresh (Ignore Cache)")
        return out
    }

    /// The tab row's ✕ (or − for a pinned tab that stays): Arc strokes two 2 pt round-capped lines
    /// 4.25 pt out from a centre on a whole point, crisp at 1x. No SF Symbol size matches it, and an
    /// NSImage drawn for it came out thinner and off-centre at 1x, so the button strokes this itself.
    static func closeMark(minus: Bool = false, centre c: CGPoint) -> CGPath {
        let d: CGFloat = 4.25
        let p = CGMutablePath()
        if minus {
            p.move(to: CGPoint(x: c.x - d, y: c.y)); p.addLine(to: CGPoint(x: c.x + d, y: c.y))
        } else {
            p.move(to: CGPoint(x: c.x - d, y: c.y - d)); p.addLine(to: CGPoint(x: c.x + d, y: c.y + d))
            p.move(to: CGPoint(x: c.x - d, y: c.y + d)); p.addLine(to: CGPoint(x: c.x + d, y: c.y - d))
        }
        return p
    }

    /// Arc's separate-from-split glyph (#1539), filled, on Arc's 22 pt grid about `c` (y up): a window 15.5 × 13.5
    /// with a 1.5 pt frame whose left side is open between its corners, a divider just right of the middle, and
    /// a 2 pt ↙ arrow coming out through the open side. Measured from Arc 1.176's icon-separate-from-split-opaque: its
    /// corners are tight (2 pt outside, 0.5 pt inside at 45°), so the frame's middle line turns on 1.3 pt.
    static func separateFromSplit(centre c: CGPoint) -> CGPath {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x, y: c.y + y) }
        let window = CGPath(roundedRect: CGRect(x: c.x - 7.75, y: c.y - 6.75, width: 15.5, height: 13.5),
                            cornerWidth: 1.3, cornerHeight: 1.3, transform: nil)
            .copy(strokingWithWidth: 1.5, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
            .subtracting(CGPath(rect: CGRect(x: c.x - 10, y: c.y - 5.5, width: 3, height: 11), transform: nil))
            .union(CGPath(rect: CGRect(x: c.x - 0.5, y: c.y - 6, width: 1.5, height: 12), transform: nil))
        let corner = CGMutablePath()
        corner.addLines(between: [at(-9, 3), at(-9, -2), at(-4, -2)])
        let shaft = CGMutablePath()
        shaft.addLines(between: [at(-9, -2), at(-4, 3)])
        let arrow = corner.copy(strokingWithWidth: 2, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
            .union(shaft.copy(strokingWithWidth: 2, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
        return window.union(arrow)
    }
}

/// For scenarios (cra://debug?refreshSwap, #1733): the last ↻ ⇄ ✕ swap's duration and curve.
@MainActor enum SymbolSwapLog { static var last = "none" }

extension NSImageView {
    /// Arc's refresh ⇄ stop swap (RefreshButton.swapDuration, #1733): the old glyph fades while shrinking to 0.7 and
    /// the new one fades in growing from 0.7, both at once, easing out over 150 ms as in Arc 1.177. (The system's
    /// Replace transition un-draws arrow.clockwise over 0.8 s.)
    func swapSymbol(_ image: NSImage?) {
        guard let superview, window != nil, let old = self.image, image != nil else { self.image = image; return }
        let ghost = NSImageView(frame: frame)
        ghost.wantsLayer = true
        ghost.imageScaling = imageScaling
        ghost.image = old
        ghost.contentTintColor = contentTintColor
        superview.addSubview(ghost, positioned: .above, relativeTo: self)
        self.image = image
        guard let layer, let ghostLayer = ghost.layer else { ghost.removeFromSuperview(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { ghost.removeFromSuperview() }
        // A press turn still settling goes out with the old glyph; the new one starts square.
        ghostLayer.transform = layer.transform
        for key in layer.animationKeys() ?? [] where key.hasPrefix("turn") {
            if let turn = layer.animation(forKey: key) { ghostLayer.add(turn, forKey: key) }
            layer.removeAnimation(forKey: key)
        }
        layer.transform = CATransform3DIdentity
        layer.setValue(nil, forKey: "turn")
        ghostLayer.opacity = 0
        ghostLayer.add(Self.swapAnimation(ghostLayer, fadeIn: false), forKey: "swap")
        layer.add(Self.swapAnimation(layer, fadeIn: true), forKey: "swap")
        CATransaction.commit()
    }

    private static func swapAnimation(_ layer: CALayer, fadeIn: Bool) -> CAAnimationGroup {
        let c = centre(of: layer)
        var small = CATransform3DMakeTranslation(c.x, c.y, 0)
        small = CATransform3DScale(small, RefreshButton.swapScale, RefreshButton.swapScale, 1)
        small = CATransform3DTranslate(small, -c.x, -c.y, 0)
        // Added to whatever turn the glyph has.
        let scale = CABasicAnimation(keyPath: "transform")
        scale.isAdditive = true
        scale.fromValue = NSValue(caTransform3D: fadeIn ? small : CATransform3DIdentity)
        scale.toValue = NSValue(caTransform3D: fadeIn ? CATransform3DIdentity : small)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fadeIn ? 0 : 1
        fade.toValue = fadeIn ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = RefreshButton.swapDuration
        let k = RefreshButton.swapCurve.map { Float($0) }
        group.timingFunction = CAMediaTimingFunction(controlPoints: k[0], k[1], k[2], k[3])
        if fadeIn { SymbolSwapLog.last = "\(group.duration) \(RefreshButton.swapCurve.map { "\($0)" }.joined(separator: ","))" }
        return group
    }

    /// Arc's press on the refresh arrow (same capture): a quarter turn clockwise about the arrow's
    /// circle while the button is down, back on release. The sidebar springs past each endpoint. A
    /// turn is added on top of one still running, so a quick click only nudges the arrow.
    func pressTurn(_ down: Bool, spring: Spring? = nil) {
        guard let layer else { return }
        let to: CGFloat = down ? .pi / 2 : 0
        let from = layer.value(forKey: "turn") as? CGFloat ?? 0
        guard to != from else { return }
        layer.setValue(to, forKey: "turn")
        let flipped = layer.contentsAreFlipped()
        // arrow.clockwise's circle sits 1/16 of the image's height below the image's centre.
        var c = Self.centre(of: layer)
        c.y += (flipped ? 1 : -1) * (image?.size.height ?? 0) / 16
        func turned(_ angle: CGFloat) -> CATransform3D {
            var t = CATransform3DMakeTranslation(c.x, c.y, 0)
            t = CATransform3DRotate(t, flipped ? angle : -angle, 0, 0, 1)
            return CATransform3DTranslate(t, -c.x, -c.y, 0)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = turned(to)
        if window != nil, !ReduceMotion.isOn {
            // Sample the angle so the pivot stays fixed, including during the sidebar spring's overshoot.
            let steps = 30
            let turn = CAKeyframeAnimation(keyPath: "transform")
            turn.duration = spring?.settlingDuration ?? 0.15
            turn.values = (0...steps).map { step in
                let t = Double(step) / Double(steps)
                let progress = spring?.value(target: 1.0, time: t * turn.duration) ?? t
                return NSValue(caTransform3D: turned((from - to) * (1 - progress)))
            }
            turn.isAdditive = true
            turn.timingFunction = CAMediaTimingFunction(name: spring == nil ? .easeInEaseOut : .linear)
            turn.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.add(turn, forKey: "turn\(turn.beginTime)")
        }
        CATransaction.commit()
    }

    /// The double-headed ↻'s full turn when a load starts (clockwise) or ends (anticlockwise), on Arc's spring
    /// (RefreshButton.spinTurns, #1733), about the arrow's circle as pressTurn turns it.
    func spin(_ direction: RefreshButton.Spin) {
        guard let layer, window != nil else { return }
        let flipped = layer.contentsAreFlipped()
        var c = Self.centre(of: layer)
        c.y += (flipped ? 1 : -1) * (image?.size.height ?? 0) / 16
        let sign: CGFloat = (direction == .clockwise) == flipped ? 1 : -1
        func turned(_ turns: Double) -> CATransform3D {
            var t = CATransform3DMakeTranslation(c.x, c.y, 0)
            t = CATransform3DRotate(t, sign * CGFloat(turns) * 2 * .pi, 0, 0, 1)
            return CATransform3DTranslate(t, -c.x, -c.y, 0)
        }
        let steps = 60
        let d = RefreshButton.spinDuration
        let anim = CAKeyframeAnimation(keyPath: "transform")
        anim.values = (0...steps).map { NSValue(caTransform3D: turned(RefreshButton.spinTurns(at: d * Double($0) / Double(steps)) - 1)) }
        anim.isAdditive = true
        anim.duration = d
        anim.calculationMode = .linear
        layer.add(anim, forKey: "spin")
    }

    /// The layer's centre relative to its anchor: AppKit keeps a view layer's anchor where it likes.
    private static func centre(of layer: CALayer) -> CGPoint {
        CGPoint(x: layer.bounds.width * (0.5 - layer.anchorPoint.x), y: layer.bounds.height * (0.5 - layer.anchorPoint.y))
    }
}

enum SidebarText {
    /// NSTextField draws its text this far in from its frame; labels are placed that much
    /// further left so the text lands where SwiftUI's Text put it.
    static let inset: CGFloat = 2
}

extension NSTextField {
    static func sidebarLabel(size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let l = SidebarLabel(labelWithString: "")
        l.font = .systemFont(ofSize: size, weight: weight)
        l.lineBreakMode = .byTruncatingTail
        l.usesSingleLineMode = true
        l.maximumNumberOfLines = 1
        l.cell?.truncatesLastVisibleLine = true
        return l
    }
}

extension NSView {
    /// The address button and each enabled Boost share the same twinkle, centred in their own bounds.
    @discardableResult
    func addBoostSparks(color: NSColor) -> [CAShapeLayer] {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else { return [] }
        let middle = SiteControlsGlyph.box / 2
        let steps = 120
        let times = (0...steps).map { Double($0) / Double(steps) * BoostSparks.period }
        let curves = times.map { time in
            let angle = BoostSparks.rotation(at: time)
            let turn = CATransform3DMakeRotation(isFlipped ? angle : -angle, 0, 0, 1)
            return BoostSparks.scales(at: time).map { scale in
                NSValue(caTransform3D: CATransform3DScale(turn, scale, scale, 1))
            }
        }
        let now = CACurrentMediaTime()
        return BoostSparks.sparks.enumerated().map { i, spark in
            let star = CAShapeLayer()
            star.path = BoostSparks.star(radius: spark.radius)
            effectiveAppearance.performAsCurrentDrawingAppearance { star.fillColor = color.cgColor }
            let dx = spark.x - middle
            let dy = spark.y - middle
            star.position = CGPoint(x: bounds.midX + dx, y: bounds.midY + (isFlipped ? dy : -dy))
            star.setAffineTransform(CGAffineTransform(scaleX: 0, y: 0))
            let grow = CAKeyframeAnimation(keyPath: "transform")
            grow.values = curves.map { $0[i] }
            grow.keyTimes = times.map { NSNumber(value: $0 / BoostSparks.period) }
            grow.duration = BoostSparks.period
            grow.repeatCount = .infinity
            grow.beginTime = now
            grow.isRemovedOnCompletion = false
            star.add(grow, forKey: "sparks")
            layer.addSublayer(star)
            return star
        }
    }
}

extension NSView {
    /// The same sparks cut out of a round view instead of drawn on it, as in the Site Control Center (#1815): a mask
    /// with the holes, which plays through the burst.
    func cutBoostSparks(spread: CGFloat = 1) {
        guard !ReduceMotion.isOn, let layer else { return }
        let steps = 120
        let times = (0...steps).map { Double($0) / Double(steps) * BoostSparks.period }
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.fillRule = .evenOdd
        mask.path = BoostSparks.circle(bounds, at: 0, spread: spread, flipped: isFlipped)
        let twinkle = CAKeyframeAnimation(keyPath: "path")
        twinkle.values = times.map { BoostSparks.circle(bounds, at: $0, spread: spread, flipped: isFlipped) }
        twinkle.keyTimes = times.map { NSNumber(value: $0 / BoostSparks.period) }
        twinkle.duration = BoostSparks.period
        twinkle.repeatCount = .infinity
        twinkle.isRemovedOnCompletion = false
        mask.add(twinkle, forKey: "sparks")
        layer.mask = mask
    }
}

/// SidebarIconButton for AppKit rows: a glyph with a rounded hover fill and an Arc tooltip.
final class SidebarGlyphButton: NSView {
    var action: () -> Void
    let size: NSSize
    private let glyph = NSImageView()
    /// The + that opens the creation menu, turned 45° into an × while it is open (Arc's PlusMenuIcon).
    private var plusMark: CAShapeLayer?
    private var shownSymbol: String?
    /// The size and weight `shownSymbol` was drawn at.
    private var shownSymbolStyle: (size: CGFloat, weight: NSFont.Weight)?
    /// Arc turns the refresh arrow while it is pressed (NSImageView.pressTurn).
    private static let refreshPressSpring = Spring(response: 0.28, dampingRatio: 0.64)
    private var turnsOnPress = false
    /// Stroked instead of the image (SidebarSymbols.closeMark).
    private var mark: CAShapeLayer?
    private var markMinus = false
    /// Filled in place of `mark` while ⌥ turns a split pane's ✕ into Arc's separate button (#1539).
    private var separateMark: CAShapeLayer?
    private var tip: ArcTooltipAnchorView?
    private var hovering = false { didSet { if hovering != oldValue { refresh(hoverChanged: true) } } }
    var hoverFade: SidebarHoverFade?
    var colors: SidebarColors { didSet { if colors != oldValue { refresh() } } }

    /// Header buttons follow the app's active state (nil: the plain sidebar tone).
    var active: Bool? { didSet { if active != oldValue { refresh() } } }
    var enabled = true { didSet { if enabled != oldValue { refresh() } } }
    /// Drawn in this colour instead of the sidebar's glyph tone.
    var tint: NSColor? { didSet { if tint != oldValue { refresh() } } }
    var hoverTint: NSColor? { didSet { if hoverTint != oldValue { refresh() } } }
    /// A tab row's speaker: drawn in the row glyph tone (SidebarTones.rowGlyph), as the row's ✕ is (#1790).
    var rowGlyph = false { didSet { if rowGlyph != oldValue { refresh() } } }
    /// Keeps the hover fill while what it opened is open (the player's volume drawer).
    var highlighted = false { didSet { if highlighted != oldValue { refresh() } } }
    /// Right-click, ⌃-click or a held press (ButtonHold): Back and Forward's history (#416).
    var secondaryAction: ((NSView) -> Void)?
    /// Takes the click that reaches it while its window isn't key: a button on a card that never becomes key, as the tab
    /// card's are (TabHoverCardController).
    var takesFirstClick = false
    /// A middle click presses it as a click does (Reload, whose action tells the two apart: ReloadClick).
    var takesMiddleClick = false
    private let hold = ButtonHold()
    /// The hover fill, on a layer of its own so a press shrinks it (#1750).
    private var pressFill: SidebarPressFill!
    /// A pane can fit the hover fill inside its highlight in the button's local coordinates.
    var hoverFillFrame: NSRect? { didSet { if hoverFillFrame != oldValue { needsLayout = true } } }
    /// Back and Forward push their arrow the way it points while held (#1750).
    var pressKind = SidebarButtonPress.Kind.other
    /// The address field scales its hover fill and glyph about the same centre.
    var scalesOnPress = false

    init(symbol: String, size: CGFloat, height: CGFloat? = nil, iconSize: CGFloat, weight: NSFont.Weight = .medium, help: String,
         optionHelp: String? = nil, colors: SidebarColors, hoverFade: SidebarHoverFade? = nil, action: @escaping () -> Void) {
        self.size = NSSize(width: size, height: height ?? min(size, 28))
        self.colors = colors
        self.hoverFade = hoverFade
        self.action = action
        super.init(frame: NSRect(origin: .zero, size: self.size))
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        pressFill = SidebarPressFill(in: self)
        glyph.animations = [#keyPath(NSImageView.contentTintColor): CABasicAnimation()]
        glyph.image = SidebarSymbols.image(symbol, size: iconSize, weight: weight)
        shownSymbol = symbol
        shownSymbolStyle = (iconSize, weight)
        glyph.imageScaling = .scaleNone
        glyph.frame = bounds
        glyph.autoresizingMask = [.width, .height]
        addSubview(glyph)
        if !help.isEmpty {
            tip = ArcTooltipAnchorView.attach(to: self, help: help)
            tip?.optionText = optionHelp
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Opt in where the glyph is a separate control, rather than part of a labelled row.
    func exposeAsButton(_ label: String) {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    override func accessibilityPerformPress() -> Bool {
        guard isAccessibilityElement(), accessibilityRole() == .button, enabled, !isHiddenOrHasHiddenAncestor else { return false }
        action()
        return true
    }

    /// Shows Arc's 14 × 14 pt menu + in place of the image; `open` turns it into an × on a spring.
    func setMenuOpen(_ open: Bool, animated: Bool = true) {
        let m: CAShapeLayer
        if let plusMark {
            m = plusMark
        } else {
            m = CAShapeLayer()
            m.fillColor = nil
            m.lineWidth = 2
            m.lineCap = .round
            m.actions = ["path": NSNull(), "strokeColor": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull(), "transform": NSNull()]
            layer?.addSublayer(m)
            plusMark = m
            needsLayout = true
            refresh()
        }
        glyph.isHidden = true
        mark?.isHidden = true
        m.isHidden = false
        SidebarPlusMark.turn(m, open: open, animated: animated && window != nil)
    }

    /// `animated` swaps another symbol in the way Arc swaps refresh and stop.
    func setSymbol(_ symbol: String, iconSize: CGFloat, weight: NSFont.Weight = .medium, help: String, animated: Bool = false) {
        turnsOnPress = animated && symbol == "arrow.clockwise"
        // The sidebar's top bar sets every button again on each load tick and badge update: the symbol it already shows
        // isn't looked up and drawn again (#2260). Not while the plus mark has the glyph hidden (setMenuOpen).
        if shownSymbol == symbol, !glyph.isHidden, let style = shownSymbolStyle, style.size == iconSize, style.weight == weight {
            setHelp(help)
            return
        }
        Self.debugSymbolBuilds += 1
        let image = SidebarSymbols.image(symbol, size: iconSize, weight: weight)
        if animated, shownSymbol != nil, shownSymbol != symbol {
            glyph.swapSymbol(image)
            setHelp(help)
        } else {
            setGlyph(image, help: help)
        }
        shownSymbol = symbol
        shownSymbolStyle = (iconSize, weight)
    }

    /// cra://debug?topBarCost= (#2260): the symbol images buttons have built since launch.
    static var debugSymbolBuilds = 0

    /// The double-headed ↻'s turn at either end of a load (#1733).
    func spin(_ direction: RefreshButton.Spin) { glyph.spin(direction) }
    /// cra://debug?refreshButton=: the drawn glyph's height in points (#1733).
    var debugGlyphHeight: CGFloat { glyph.image?.size.height ?? 0 }

    /// Arc's link → checkmark → link after a click on Copy Link (GitHub #361).
    func playCopyCheck(glyphSize: CGFloat) { glyph.playCopyCheck(glyphSize: glyphSize) }

    func setGlyph(_ image: NSImage?, help: String) {
        shownSymbol = nil
        glyph.image = image
        glyph.isHidden = false
        plusMark?.isHidden = true
        mark?.isHidden = true
        separateMark?.isHidden = true
        setHelp(help)
    }

    /// Aligns the fill and its stroke on the same vertical pixel grid in a tab row.
    func alignCloseMarkWithFill() {
        pressFill.verticalAlignmentView = self
        needsLayout = true
    }

    /// Shows the tab row's ✕ / − (SidebarSymbols.closeMark) in place of the image.
    func setCloseMark(minus: Bool, help: String) {
        if mark == nil {
            let m = CAShapeLayer()
            m.fillColor = nil
            m.lineWidth = 2
            m.lineCap = .round
            m.actions = ["path": NSNull(), "strokeColor": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(m)
            mark = m
        }
        markMinus = minus
        shownSymbol = nil
        glyph.isHidden = true
        plusMark?.isHidden = true
        mark?.isHidden = false
        separateMark?.isHidden = true
        needsLayout = true
        refresh()
        setHelp(help)
    }

    /// Shows Arc's separate-from-split glyph (SidebarSymbols.separateFromSplit) in place of the ✕ (#1539). The tip
    /// keeps its text: its `optionText` already swaps in while ⌥ is down.
    func setSeparateMark() {
        if separateMark == nil {
            let m = CAShapeLayer()
            m.strokeColor = nil
            m.actions = ["path": NSNull(), "fillColor": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(m)
            separateMark = m
        }
        shownSymbol = nil
        glyph.isHidden = true
        plusMark?.isHidden = true
        mark?.isHidden = true
        separateMark?.isHidden = false
        needsLayout = true
        refresh()
    }

    /// cra://debug?glyphs=: the symbol it shows and its tip, as `symbol "tip"`.
    var debugReadout: String { "\(shownSymbol ?? "none") \"\(tip?.text ?? "")\"" }
    var debugSymbolConfiguration: NSImage.SymbolConfiguration? { glyph.image?.symbolConfiguration }
    func showsSymbol(_ symbol: String) -> Bool { shownSymbol == symbol }
    /// cra://debug?groupHeaders=: the symbol it shows, with the stroked close mark as "xmark" or "minus".
    var debugSymbol: String {
        if let separateMark, !separateMark.isHidden { return "separate" }
        if let mark, !mark.isHidden { return markMinus ? "minus" : "xmark" }
        return shownSymbol ?? "none"
    }

    func setHelp(_ help: String) {
        if let tip { (tip.text, tip.keys) = TooltipShortcut.split(help) } else if !help.isEmpty { tip = ArcTooltipAnchorView.attach(to: self, help: help) }
    }

    /// Scenarios (#1769): the tooltip's text, "-" without one.
    var debugTip: String { tip.map { $0.text } ?? "-" }

    /// Arc's boost sparks round the site controls glyph (CraCore BoostSparks, #1769): three stars that grow and shrink
    /// round its corners, from now and again every period, in the glyph's colour. None with Reduce Motion on.
    private var sparks: [CAShapeLayer] = []
    func showSparks(_ on: Bool, color: NSColor) {
        sparks.forEach { $0.removeFromSuperlayer() }
        sparks = on ? addBoostSparks(color: color) : []
    }

    /// Scenarios (#1769): " sparks=<n> period=<s>" while the sparks twinkle, "" otherwise.
    var debugSparks: String {
        guard let grow = sparks.first?.animation(forKey: "sparks") else { return "" }
        return " sparks=\(sparks.count) period=\(String(format: "%.2f", grow.duration))"
    }

    /// Arc 1.170 draws these glyphs at roughly 26% black while the app is in the background; with
    /// the app active its header glyphs darken to ~59% black, disabled ones stay at ~24%.
    private func refresh(hoverChanged: Bool = false, animateInk: Bool = false) {
        let tint: NSColor
        if colors.isDark || ((mark != nil || rowGlyph) && active == nil) {
            // Arc's row ✕ is a touch brighter than its other glyphs (white 0.6 over the hover fill, 1x); on a light theme the
            // row's ✕ and speaker take the tone Arc's glyphs have with Arc in front (#1790).
            let t = SidebarTones.rowGlyph(dark: colors.isDark, close: mark != nil)
            tint = enabled ? (t.white ? NSColor.white : NSColor.black).withAlphaComponent(t.alpha)
                : colors.textTertiary.withAlphaComponent(colors.textTertiary.alphaComponent * 0.55)
        } else if let active {
            tint = NSColor.black.withAlphaComponent(enabled && active ? 0.59 : 0.24)
        } else {
            tint = enabled ? colors.glyph : colors.textTertiary.withAlphaComponent(colors.textTertiary.alphaComponent * 0.55)
        }
        // Held, the glyph turns nearly opaque, as Arc's does (#1750).
        let resting = (hovering ? hoverTint : nil) ?? self.tint ?? tint
        let ink = pressFill.pressed
            ? resting.withAlphaComponent(SidebarButtonPress.glyphOpacity(resting: resting.alphaComponent, pressed: true)) : resting
        if animateInk {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SidebarButtonPress.duration
                glyph.animator().contentTintColor = ink
            }
        } else {
            glyph.contentTintColor = ink
        }
        plusMark?.strokeColor = ink.cgColor
        mark?.strokeColor = ink.cgColor
        separateMark?.fillColor = ink.cgColor
        let fill = ((hovering || highlighted) && enabled ? colors.hoverFill : .clear).cgColor
        if let hoverFade {
            let animate = hoverChanged && enabled && window != nil && !isHiddenOrHasHiddenAncestor
            SidebarHoverFade.fill(fill, on: pressFill.layer, fade: animate ? hoverFade : nil)
        } else {
            pressFill.layer.backgroundColor = fill
        }
    }

    /// Held or let go (#1750): the fill shrinks about its middle and Back's and Forward's arrow moves the way it points.
    private func setPressed(_ on: Bool, animated: Bool = true) {
        let on = on && enabled
        guard on != pressFill.pressed else { return }
        pressFill.press(on, animated: animated && window != nil, scaling: scalesOnPress ? layer : nil)
        // The glyph's ink fades to its held tone and back over the fill's time.
        let animateInk = animated && window != nil && !ReduceMotion.isOn
        // A crossfade would show two copies of a moving arrow. Animate its tint instead.
        let movingGlyph = turnsOnPress || pressKind != .other
        if animateInk, !movingGlyph, let g = glyph.layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = SidebarButtonPress.duration
            g.add(fade, forKey: "pressInk")
        }
        refresh(animateInk: animateInk && movingGlyph)
        guard pressKind != .other, let g = glyph.layer else { return }
        nudged = on ? SidebarButtonPress.nudge(pressKind) : 0
        let spring = CASpringAnimation(perceptualDuration: 0.22, bounce: 0.17)
        SidebarPressFill.move(g, keyPath: "transform.translation.x", to: nudged, animated: animated && window != nil, spring: spring)
    }
    /// How far the press moved the glyph (Refresh's turn moves its layer too, about the ring's centre).
    private var nudged = 0.0

    /// Scenarios (cra://debug?buttonPress=, #1750): "fill=<scale> nudge=<pt>", where the fill and the glyph are heading.
    var debugPressReadout: String { "fill=\(pressFill.debugScale) nudge=\(String(format: "%+.1f", nudged))" }
    /// Scenarios (cra://debug?buttonPress=, #1750): the glyph's ink opacity, nearly opaque while held.
    var debugGlyphInk: String { String(format: "%.2f", glyph.contentTintColor?.alphaComponent ?? 0) }

    var debugHoverFill: (frame: NSRect, radius: CGFloat, curve: CALayerCornerCurve) {
        (pressFill.layer.frame, pressFill.layer.cornerRadius, pressFill.layer.cornerCurve)
    }

    /// How far the glyph sits below the box's centre: Arc's title-row boxes stand 1 pt above the traffic lights, their
    /// glyphs on them (#1730).
    var glyphDrop: CGFloat = 0 {
        didSet {
            guard glyphDrop != oldValue else { return }
            glyph.frame = bounds.offsetBy(dx: 0, dy: isFlipped ? glyphDrop : -glyphDrop)
            needsLayout = true
        }
    }

    /// The glyph's frame in this button, for the title row's readout (#876 measures glyphs, #1730 boxes).
    var glyphFrame: NSRect { glyph.frame }

    /// Checks the drawn stroke against its fill when a row puts the button on a half point.
    func debugCloseAlignment() -> String? {
        guard let parent = superview, let mark, !mark.isHidden else { return nil }
        let saved = frame
        defer { frame = saved; needsLayout = true }
        let windowCentre = parent.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
        let halfPoint = CGPoint(x: windowCentre.x, y: floor(windowCentre.y) + 0.5)
        let centreY = parent.convert(halfPoint, from: nil).y
        frame.origin.y += centreY - frame.midY
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard let path = mark.path else { return nil }
        return String(format: "%.2f", abs(path.boundingBoxOfPath.midY - pressFill.layer.position.y))
    }

    override func layout() {
        super.layout()
        // The fill takes the corners the button is given (7 pt, or the dock's 6).
        pressFill.place(in: hoverFillFrame ?? bounds, corner: layer?.cornerRadius ?? 7)
        glyph.frame = bounds.offsetBy(dx: 0, dy: isFlipped ? glyphDrop : -glyphDrop)
        // The centre on a whole point of the window: a dragged sidebar width is fractional.
        let mid = convert(CGPoint(x: bounds.midX, y: bounds.midY - (isFlipped ? -glyphDrop : glyphDrop)), to: nil)
        let centre = convert(CGPoint(x: mid.x.rounded(), y: mid.y.rounded()), from: nil)
        if let plusMark {
            // Turned about its own centre, so the layer sits on the glyph, not on the button.
            plusMark.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
            plusMark.position = centre
            plusMark.path = SidebarPlusMark.path
            plusMark.contentsScale = window?.backingScaleFactor ?? 2
        }
        let closeCentre = CGPoint(x: centre.x, y: pressFill.verticalAlignmentView == nil ? centre.y : pressFill.layer.position.y)
        if let separateMark {
            separateMark.frame = bounds
            separateMark.path = SidebarSymbols.separateFromSplit(centre: closeCentre)
            separateMark.contentsScale = window?.backingScaleFactor ?? 2
        }
        guard let mark else { return }
        mark.frame = bounds
        mark.path = SidebarSymbols.closeMark(minus: markMinus, centre: closeCentre)
        mark.contentsScale = window?.backingScaleFactor ?? 2
    }


    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        mark?.contentsScale = window?.backingScaleFactor ?? 2
        separateMark?.contentsScale = window?.backingScaleFactor ?? 2
        plusMark?.contentsScale = window?.backingScaleFactor ?? 2
        if pressFill?.verticalAlignmentView != nil { needsLayout = true }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    /// The sidebar header's ← → ↻ lie in the hidden title bar's band beside the traffic lights, where AppKit (macOS 27)
    /// zooms the window for a double click on a plain view. As the toolbar's buttons (#1078), the button keeps its presses
    /// by answering this as NSControl does: two quick clicks on Back go back twice and the window stays as it is (#1671).
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func titlebarDragExclusion() -> NSRect { hitArea }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesFirstClick || takesClickFromChildWindow }
    // Rows hide their buttons rather than remove them: a hidden one must not take the row's
    // clicks or run the action it had when it last showed (AppKit's hitTest skips hidden views).
    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHiddenOrHasHiddenAncestor && frame.insetBy(dx: -hitOutset, dy: 0).contains(point) ? self : nil
    }

    /// Clicks and hover reach this far past the drawn box, left and right (the sidebar header's 2 pt gaps, #818).
    var hitOutset: CGFloat = 0 { didSet { if hitOutset != oldValue { updateTrackingAreas() } } }
    private var hitArea: NSRect { bounds.insetBy(dx: -hitOutset, dy: 0) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        // A new area under the pointer gets no mouseEntered, so without assumeInside it never sends
        // the mouseExited either and the hover fill sticks (buttons moved under a resting pointer).
        let area = hitOutset > 0 ? hitArea : PointerInside.hoverRect(bounds: bounds, visible: visibleRect)
        let inside = window.map { area.contains(convert(PointerHover.pointer($0), from: nil)) } ?? false
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
        if hitOutset == 0 { options.insert(.inVisibleRect) }
        if inside { options.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: hitOutset > 0 ? hitArea : .zero, options: options, owner: self, userInfo: nil))
        if hovering != inside { hovering = inside }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A button that appears under a resting pointer (a row's hover buttons) is hovered at once.
        if let w = window { hovering = hitArea.contains(convert(PointerHover.pointer(w), from: nil)) }
    }

    // Rows hide their buttons rather than remove them; a button shown again under the pointer is hovered.
    override func viewDidHide() { hovering = false; setPressed(false, animated: false) }
    override func viewDidUnhide() {
        viewDidMoveToWindow()
        if mark != nil { needsLayout = true }   // the row may have scrolled while hidden
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        if mark != nil { needsLayout = true }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    /// A repeated press that belongs to the view under the pointer now (#1347), and one that came back from it.
    private let repeatPress = RepeatPress()

    override func mouseDown(with event: NSEvent) {
        if repeatPress.down(event, owner: self) { return }
        setPressed(true)
        // A held press opens the history menu, which takes the release: the fill grows back as it opens.
        if hold.down(event, enabled: enabled, secondary: secondaryAction.map { f in { [weak self] in
            guard let self else { return }
            self.setPressed(false)
            f(self)
        } }) { return }
        if turnsOnPress, enabled { glyph.pressTurn(true, spring: Self.refreshPressSpring) }
    }
    override func mouseDragged(with event: NSEvent) {
        if repeatPress.dragged(event) { return }
        let inside = hitArea.contains(convert(event.locationInWindow, from: nil))
        // Dragged off, the fill grows back, as a release there does nothing (SidebarButtonPress.scale).
        setPressed(SidebarButtonPress.scale(pressed: true, inside: inside) != 1)
        if turnsOnPress, enabled { glyph.pressTurn(inside, spring: Self.refreshPressSpring) }
    }
    override func mouseUp(with event: NSEvent) {
        if repeatPress.up(event) { return }
        setPressed(false)
        if turnsOnPress { glyph.pressTurn(false, spring: Self.refreshPressSpring) }
        if hold.up() { return }
        if enabled, hitArea.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func otherMouseDown(with event: NSEvent) {
        takesMiddleClick && event.isMiddleClick ? mouseDown(with: event) : super.otherMouseDown(with: event)
    }
    override func otherMouseDragged(with event: NSEvent) {
        takesMiddleClick && event.isMiddleClick ? mouseDragged(with: event) : super.otherMouseDragged(with: event)
    }
    override func otherMouseUp(with event: NSEvent) {
        takesMiddleClick && event.isMiddleClick ? mouseUp(with: event) : super.otherMouseUp(with: event)
    }
    override func rightMouseDown(with event: NSEvent) {
        guard enabled, let secondaryAction else { return super.rightMouseDown(with: event) }
        secondaryAction(self)
    }
}

/// FaviconView for AppKit rows: the cached favicon, one-colour glyphs flipped to suit the fill,
/// a globe while there is none.
final class SidebarFaviconView: NSImageView {
    /// What stands in while there is no icon: a globe, or Arc's grey square on a tab's row (SidebarRowLook, #2206).
    enum Blank { case globe, square }
    var blank: Blank = .globe
    /// Arc's square, 14 pt in the favicon's place, shown only while `blank` is `.square` and no icon is on hand.
    private lazy var blankSquare: CALayer = {
        let l = CALayer()
        l.cornerRadius = CGFloat(SidebarRowLook.BlankFavicon.corner)
        l.cornerCurve = .continuous
        l.isHidden = true
        layer?.addSublayer(l)
        return l
    }()
    private var shown: (NSImage?, Bool, Bool, Double)?
    /// The opacity `show` last drew the icon at (UnloadedTabFade).
    var shownOpacity: Double { shown?.3 ?? 1 }

    /// A tab's row (or a split's cell): Arc's grey square while the page has no icon (#2206).
    static func tabRow() -> SidebarFaviconView {
        let v = SidebarFaviconView()
        v.blank = .square
        return v
    }

    init(size: CGFloat = CraMetrics.favicon) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        imageScaling = .scaleProportionallyUpOrDown
        wantsLayer = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `opacity` below 1 draws the icon faded (UnloadedTabFade). It isn't the view's alpha, which a drag over the list sets
    /// (DropDecor).
    func show(_ icon: NSImage?, flip: Bool, colors: SidebarColors, opacity: Double = 1) {
        if let s = shown, s.0 === icon, s.1 == flip, s.2 == colors.isDark, s.3 == opacity { return }
        shown = (icon, flip, colors.isDark, opacity)
        let size = frame.width
        if let icon {
            imageScaling = .scaleProportionallyUpOrDown
            if flip {
                let t = icon.copy() as! NSImage
                t.isTemplate = true
                image = t
                contentTintColor = colors.monoGlyph.multipliedAlpha(opacity)
            } else {
                image = opacity < 1 ? Self.faded(icon, opacity) : icon
                contentTintColor = nil
            }
            layer?.cornerRadius = size * 0.22
            layer?.masksToBounds = true
        } else if blank == .square {
            image = nil
            contentTintColor = nil
            layer?.masksToBounds = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let side = CGFloat(SidebarRowLook.BlankFavicon.side)
            blankSquare.frame = CGRect(x: (size - side) / 2, y: (size - side) / 2, width: side, height: side)
            blankSquare.backgroundColor = colors.textPrimary
                .withAlphaComponent(colors.textPrimary.alphaComponent * SidebarRowLook.BlankFavicon.inkOpacity(dark: colors.isDark))
                .multipliedAlpha(opacity).cgColor
            blankSquare.isHidden = false
            CATransaction.commit()
            return
        } else {
            imageScaling = .scaleNone
            image = SidebarSymbols.image("globe", size: size * 0.8)
            contentTintColor = colors.textTertiary.multipliedAlpha(opacity)
            layer?.masksToBounds = false
        }
    }

    override var image: NSImage? {
        didSet { if image != nil, blank == .square, !blankSquare.isHidden { blankSquare.isHidden = true } }
    }

    /// Scenarios: whether Arc's grey square stands in for the icon (#2206).
    var showsBlankSquare: Bool { blank == .square && image == nil && !blankSquare.isHidden }

    private static func faded(_ icon: NSImage, _ opacity: Double) -> NSImage {
        NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity)
            return true
        }
    }

    /// An empty group's slot: a dashed square, 13 pt, the whole size nearest the globe's, made once.
    private static let emptyGroup = SidebarSymbols.image("square.dashed", size: 13)

    /// A group's icon on cards (GroupIcon): a tab's or the picked one, as a tab's row draws it, and for a group with
    /// nothing in it an empty slot, a dashed square in the globe's tone, not a folder.
    func showGroup(_ icon: GroupIcon, picture: NSImage?, flip: Bool, colors: SidebarColors) {
        guard case .empty = icon else { return show(picture, flip: flip, colors: colors) }
        shown = nil
        imageScaling = .scaleNone
        image = Self.emptyGroup
        contentTintColor = colors.textTertiary
        layer?.masksToBounds = false
    }

    /// cra://debug?groupIcons=: the empty slot is drawn.
    var showsEmptyGroup: Bool { image != nil && image === Self.emptyGroup }
    /// cra://debug?groupIcons=: the picture drawn, as it was given, nil for the globe of an icon not on hand.
    var drawnPicture: NSImage? { shown?.0 }

    func showPluginMark(_ mark: NSImage, colors: SidebarColors, color: NSColor? = nil) {
        shown = nil
        imageScaling = .scaleProportionallyUpOrDown
        image = mark
        contentTintColor = color ?? colors.monoGlyph
        layer?.masksToBounds = false
    }
}

/// Arc's keyboard-focus ring: 2 pt systemYellow with black 6/6 dashes, inside the edge.
final class FocusRingLayer: CALayer {
    private let yellow = CAShapeLayer()
    private let dashes = CAShapeLayer()
    private var radius = CraMetrics.rowCorner
    /// Arc's ring round the open tab of a site in developer mode (TabHighlightView,
    /// TabHighlightState.developerTab, GitHub #139): systemYellow under black dashes at 80 %, a
    /// radius of 11, and dashes cut to the edge's length (1/60, 1/80 or 1/100 of it by width).
    private(set) var developer = false

    // The two faces of the glass displace the same stripe by different amounts.
    private(set) var refraction: CGFloat = 0
    private var drawnBounds: CGRect?

    func setRefraction(_ points: CGFloat) {
        guard developer, refraction != points else { return }
        refraction = points
        drawnBounds = nil
        dashes.fillColor = points > 0 ? NSColor.black.cgColor : nil
        dashes.strokeColor = points > 0 ? nil : NSColor.black.cgColor
        setNeedsLayout()
    }

    // Follow the rounded rectangle by distance so a stripe crossing a corner bends with it.
    // Offset is measured outwards from the centre of the two-point stroke.
    private func refractedDashes(in rect: CGRect, radius: CGFloat, count: Int) -> CGPath {
        let w = rect.width - 2 * radius, h = rect.height - 2 * radius
        let arc = radius * .pi / 2
        let half = w + h + 2 * arc
        let dash = 2 * half / CGFloat(count)
        let bend = min(refraction, dash / 3)

        func point(_ distance: CGFloat, _ offset: CGFloat) -> CGPoint {
            // Reflect the second half through the centre. The first stripe can wrap across zero.
            let t = distance < 0 ? distance + 2 * half : distance
            let s = t >= half ? t - half : t
            let r = radius + offset
            let x: CGFloat, y: CGFloat
            if s < w {
                x = s - w / 2
                y = -h / 2 - r
            } else if s < w + arc {
                let angle = (s - w) / radius
                x = w / 2 + r * sin(angle)
                y = -h / 2 - r * cos(angle)
            } else if s < w + arc + h {
                x = w / 2 + r
                y = s - w - arc - h / 2
            } else {
                let angle = (s - w - arc - h) / radius
                x = w / 2 + r * cos(angle)
                y = h / 2 + r * sin(angle)
            }
            let sign: CGFloat = t >= half ? -1 : 1
            return CGPoint(x: rect.midX + sign * x, y: rect.midY + sign * y)
        }

        let path = CGMutablePath()
        // The outer lip shifts more than the inside. Bow each end instead of shearing the whole ring.
        for n in stride(from: 0, to: count, by: 2) {
            let start = CGFloat(n) * dash, end = start + dash
            let outer = start + 0.7 * bend, inner = end - 0.3 * bend
            path.move(to: point(outer, 1))
            for i in 1...8 { path.addLine(to: point(outer + dash * CGFloat(i) / 8, 1)) }
            path.addQuadCurve(to: point(inner, -1), control: point(end - 0.35 * bend, 0))
            for i in 1...8 { path.addLine(to: point(inner - dash * CGFloat(i) / 8, -1)) }
            path.addQuadCurve(to: point(outer, 1), control: point(start - 0.35 * bend, 0))
            path.closeSubpath()
        }
        return path
    }

    @MainActor func setGlassAccent(_ on: Bool, bend: CGFloat = 0) {
        guard developer else { return }
        setRefraction(bend)
        dashes.opacity = on ? 0.7 : 0.8
        let strength = min(1, bend / 1.8)
        opacity = on ? SidebarControlGlass.outlineAccent + 0.08 * Float(strength) : 1
        borderWidth = bend > 0 ? 0.5 : 0
        borderColor = NSColor.white.withAlphaComponent(0.35 * strength).cgColor
        cornerRadius = radius + 1
    }

    convenience init(radius: CGFloat) {
        self.init()
        self.radius = radius
    }

    /// ⌃Space's ring with the address in the sidebar (SidebarKeyRing, #1387): one solid 2 pt line in the space's ink,
    /// as Arc 1.176 draws it (dark olive on a light space, white on a dark one), no dashes.
    private(set) var ink = false

    convenience init(ink color: NSColor, radius: CGFloat = CraMetrics.rowCorner) {
        self.init()
        ink = true
        self.radius = radius
        dashes.isHidden = true
        setInk(color)
    }

    func setInk(_ color: NSColor) {
        guard ink else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        yellow.strokeColor = color.cgColor
        CATransaction.commit()
    }

    convenience init(developer: Bool) {
        self.init()
        guard developer else { return }
        self.developer = true
        radius = 11
        yellow.strokeColor = NSColor.systemYellow.cgColor
        dashes.strokeColor = NSColor.black.cgColor
        dashes.opacity = 0.8
    }

    override init() {
        super.init()
        for l in [yellow, dashes] {
            l.fillColor = nil
            l.lineWidth = 2
            addSublayer(l)
        }
        yellow.strokeColor = NSColor(red: 1, green: 0.8, blue: 0, alpha: 1).cgColor
        dashes.strokeColor = NSColor.black.withAlphaComponent(0.92).cgColor
        dashes.lineDashPattern = [6, 6]
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSublayers() {
        super.layoutSublayers()
        // Changes to the bezel or host can request layout without changing either stripe path.
        if developer {
            guard drawnBounds != bounds else { return }
            drawnBounds = bounds
        }
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let r = developer ? min(radius, rect.width / 2, rect.height / 2) : radius - 1
        let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        yellow.frame = bounds
        yellow.path = path
        dashes.frame = bounds
        if developer, rect.width > 0 {
            let count = rect.width < 210 ? 60 : rect.width < 346 ? 80 : 100
            if refraction > 0, r > 1 {
                dashes.lineDashPattern = nil
                dashes.path = refractedDashes(in: rect, radius: r, count: count)
                return
            } else {
                let edge = 2 * rect.width + 2 * rect.height - 8 * r + 2 * .pi * r
                let d = NSNumber(value: Double(edge) / Double(count))
                dashes.lineDashPattern = [d, d]
            }
        }
        dashes.path = path
    }
}

/// Arc's SlashView: between a pinned tab's favicon and its name once the tab has left its
/// pinned page (GitHub #139). A 2 pt round-capped stroke corner to corner of a 4 × 15 pt box,
/// in TabCellSlash (black or white at 30 %).
final class SidebarSlashView: NSView {
    static let size = NSSize(width: 4, height: 15)
    var color: NSColor = .gray { didSet { if color != oldValue { needsDisplay = true } } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 1, y: 1))
        p.line(to: NSPoint(x: bounds.width - 1, y: bounds.height - 1))
        p.lineWidth = 2
        p.lineCapStyle = .round
        color.setStroke()
        p.stroke()
    }
}

/// What a drag over the list does to one row (SidebarDropPreview).
struct DropDecor: Equatable {
    var dimmed = false
    var nudge: CGFloat = 0
    /// "Move to Folder" / "Add to Split" on a folder or split the drop goes into.
    var badge: Badge?
    /// The empty half of a split preview, or nil outside a split target.
    var splitLeading: Bool?
    /// On cards, a closed folder that takes the drop: its box grows down over Dia's gap by this much (SidebarDragGap).
    var growBox: CGFloat = 0
    /// A drag rests here and opens the row (SidebarSpring), and no other mark above shows it.
    var springLit = false

    struct Badge: Equatable {
        let symbol: String
        let label: String
    }
}

@MainActor
extension NSView {
    /// Arc moves the layer's anchor to its centre; AppKit owns a layer-backed view's anchor, so the
    /// transform carries the centre instead.
    func springPress(_ down: Bool, scale s: Double) {
        guard let layer else { return }
        var to = CATransform3DIdentity
        if down {
            let a = layer.anchorPoint
            let c = CGPoint(x: bounds.width * (0.5 - a.x), y: bounds.height * (0.5 - a.y))
            to = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), s, s, 1), -c.x, -c.y, 0)
        }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? CATransform3DIdentity)
        spring.toValue = NSValue(caTransform3D: to)
        spring.mass = 1
        spring.stiffness = SidebarRowPress.stiffness
        spring.damping = SidebarRowPress.damping
        spring.duration = spring.settlingDuration
        spring.fillMode = .forwards
        spring.isRemovedOnCompletion = !down
        layer.add(spring, forKey: "press_bounce")
    }
}

/// Manages a tab row's speaker button lazily so silent rows never allocate an NSView or SF Symbol.
@MainActor
final class TabRowSoundButton<Button: NSView> {
    private(set) var view: Button?
    private(set) var isShown = false

    @discardableResult
    func sync(in row: NSView, audible: Bool, muted: Bool, editing: Bool,
              make: () -> Button, configure: (Button) -> Void) -> Bool {
        let sound = (muted || audible) && !editing
        if sound {
            let button = view ?? make()
            view = button
            if button.superview == nil { row.addSubview(button) }
            configure(button)
            button.isHidden = false
        } else if let button = view {
            button.isHidden = true
        }
        let changed = sound != isShown
        isShown = sound
        return changed
    }
}

// MARK: - Row base

@MainActor
class SidebarRowView: NSView {
    /// A row whose item left the list fades out over the rows moving up, and takes no clicks while it does: in Arc
    /// (1.175, #1347) the next click on the same × archives the tab that slid under the pointer, not the one already gone.
    var isLeaving = false

    override func hitTest(_ point: NSPoint) -> NSView? { isLeaving ? nil : super.hitTest(point) }

    /// Arc's selection while a row's name is edited (#944): the row's ink at 20 % over the row, as the URL field's,
    /// not the system's accent colour. The window's field editor is shared, so its colours go back when the edit ends.
    private let renameTint = FieldEditorTint()

    func themeRenameEditor(_ field: NSTextField) {
        renameTint.apply(to: field, selection: Self.renameSelection(ink: colors.textPrimary), caret: colors.textPrimary)
    }

    func restoreRenameEditor(_ field: NSTextField) {
        renameTint.restore()
    }

    /// The selection's colours for a row whose text is `ink`.
    static func renameSelection(ink: NSColor) -> [NSAttributedString.Key: Any] {
        [.backgroundColor: ink.withAlphaComponent(0.2), .foregroundColor: ink]
    }

    weak var list: SpaceListView?
    let key: SpaceListView.RowKey
    var colors: SidebarColors
    var isHovered = false { didSet { if isHovered != oldValue { hoverChanged() } } }
    private(set) var decor = DropDecor()
    private var badgeView: DropBadgeView?
    private var combineView: CombineDropPreview?
    private var press: (event: NSEvent, point: NSPoint)?
    /// The hover/selection fill. Arc 1.170 draws it 36 pt tall on the 41 pt row pitch, so two
    /// filled rows keep a 5 pt gap (GitHub #10: Cra filled all 40 pt and rows touched).
    private let fillLayer = CALayer()
    fileprivate var selectionGlass: SidebarControlGlass?
    private struct ShadowGeometry: Equatable {
        var bounds: CGRect
        var cornerRadius: CGFloat
        var reach: CGFloat
    }
    private struct HairlineGeometry: Equatable {
        var bounds: CGRect
        var cornerRadius: CGFloat
    }
    private struct GlowFadeState: Equatable {
        var spans: SelectedTabGlowFade
        var area: CGRect
    }
    /// Casts the open row's shadow, inside the fill so it goes where the fill goes, masked to what lies outside the
    /// fill: the fill is translucent white, and a shadow under it showed through as grey (#831). Lazily created when
    /// the row is first lifted so unselected rows carry no extra layers.
    private var shadowLayer: CALayer?
    private var shadowMask: CAShapeLayer?
    private var shadowGeometry: ShadowGeometry?
    /// Selected tab glow fades out where the list stops drawing (#2102): the shape mask's own mask, clear at the list's
    /// edge and full at the row's (CraCore SelectedTabGlowFade). Attached only when an edge clips the glow.
    private var glowFade: CAGradientLayer?
    /// The fades last placed, for cra://debug?rowGlowFade.
    private var glowFadeSpans = SelectedTabGlowFade()
    private var glowFadeState: GlowFadeState?
    /// Selected tab glow's hairline round the open row's fill: a vertical gradient, shown through a stroke of the fill's
    /// outline half a hairline inside its edge. Lazily created when selected with Selected tab glow on.
    private var hairlineLayer: CAGradientLayer?
    private var hairlineMask: CAShapeLayer?
    private var hairlineGeometry: HairlineGeometry?
    static let fillInset: CGFloat = 2
    /// Arc starts a nested row's fill after its indent, so the gutter by a folder's tabs stays
    /// empty (GitHub #139). The fill, shadow, drop badge and focus ring all follow it.
    var fillLeading: CGFloat { 0 }
    var fillCorner: CGFloat { CraMetrics.rowCorner }
    var fillRect: CGRect {
        CGRect(x: fillLeading, y: Self.fillInset, width: max(0, bounds.width - fillLeading), height: max(0, bounds.height - 2 * Self.fillInset))
    }

    init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        self.key = key
        self.list = list
        self.colors = colors
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = CraMetrics.rowCorner
        layer?.cornerCurve = .continuous
        // The open row's shadow spills past the row (#831): clipped, it showed only in the 2 pt between the row's edge
        // and its fill, cut flat, and the row read as inset. What the row draws inside rounds its own corners.
        clipsToBounds = false
        fillLayer.cornerRadius = fillCorner
        fillLayer.cornerCurve = .continuous
        // Changes show at once, as the view's own layer background did.
        fillLayer.actions = ["backgroundColor": NSNull(), "position": NSNull(), "bounds": NSNull(), "cornerRadius": NSNull(),
                             "shadowOpacity": NSNull(), "shadowPath": NSNull(), "shadowOffset": NSNull(),
                             "shadowColor": NSNull(), "shadowRadius": NSNull()]
        layer?.insertSublayer(fillLayer, at: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The list takes every drag over a row. Each NSImageView asks for dragged files by itself, so the icon of the "Move to
    /// Folder" badge took a PDF from the list, and the folder it rested on never opened (SidebarSpring, #2320).
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        Self.leaveDragsToList(subview)
    }

    private static func leaveDragsToList(_ view: NSView) {
        view.unregisterDraggedTypes()
        view.subviews.forEach(leaveDragsToList)
    }

    /// A scenario's stand-in for the window's backing scale (`cra://debug?rowLook=…&scale=1`), for a 1x screen's rows.
    static var debugScale: CGFloat?

    /// `r`, a name's frame centred in the row, where Arc draws its names (#2206, SidebarRowLook.titleTop): a pixel
    /// higher on a 1x screen.
    func arcTitleFrame(_ r: NSRect) -> NSRect {
        guard let scale = Self.debugScale ?? window?.backingScaleFactor else { return r }
        var r = r
        r.origin.y = CGFloat(SidebarRowLook.titleTop(Double(r.minY), scale: Double(scale)))
        return r
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    /// The row can take another Tab height, Text size and Corners as it stands (resizeInPlace). Only a row that sets
    /// again, in resizeText, every size it was made with says yes.
    var resizesInPlace: Bool { false }
    func resizeText() {}

    /// Tab height, Text size or Corners changed: the row takes the new size as it stands, and says whether it could.
    /// One that says no is made again. A slider's every step made every row again before. No for a row with Liquid
    /// Glass, a box or a drop on it, or on its way out: those get their corners where they are put on.
    final func resizeInPlace() -> Bool {
        guard resizesInPlace, selectionGlass == nil, !boxed, !isLeaving, decor == DropDecor() else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer?.cornerRadius = CraMetrics.rowCorner
        fillLayer.cornerRadius = fillCorner
        if showsKeyRing {
            setKeyRing(false)
            setKeyRing(true)
        }
        resizeText()
        // Last: the commit can lay the row out at once, and it must find the new text size.
        needsLayout = true
        return true
    }

    /// Settings ▸ Tabs ▸ "Switch tabs from behind other apps" (#1015): on, the row hears the click that brings Cra
    /// forward however macOS orders the two, so that click opens it every time. Off (Arc's), AppKit keeps it.
    /// A click while a Peek or another of Cra's windows has the keys is taken either way (#1124).
    /// A press a test posted (`TestGesture.posted`) is taken too: AppKit activates a background copy for it, and kept,
    /// every scenario's click on a row did nothing.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        PageFirstClick.sidebarRowTakesFirstMouse(switchFromBehind: switchesFromBehind,
                                                 broughtCraForward: PageFirstClickPatch.bringsCraForward(event))
            || event.map(TestGesture.posted) == true
    }
    var switchesFromBehind: Bool { list?.store.settings.switchTabsFromBehind ?? false }

    func hoverChanged() { refreshBackground() }
    /// The row's resting fill (hover, selection).
    func baseFill() -> NSColor { .clear }
    /// Dia's box around a closed group under the pointer, and at rest for a group with a color (Open folders on cards,
    /// TabGroupCards.Header.showsBox): the open group's card one row tall, in place of the fill, with the corners of a
    /// card `level` cards deep. Nil while the row draws its fill.
    func boxLevel() -> Int? { nil }
    /// The box's color: its group's on Open folders on cards (GroupColor.drawn).
    var boxColor: GroupColor { .neutral }
    /// The level of the box a closed folder or group grows over Dia's gap while it takes a drop (DropDecor.growBox).
    var boxDepth: Int { 0 }
    /// The fill, or the box grown over Dia's gap.
    private var fillFrame: CGRect {
        var f = fillRect
        f.size.height += decor.growBox
        return f
    }
    /// The fill layer is drawn as the box.
    private var boxed = false
    /// cra://debug?groupHeaders=: the box is drawn, read from the layer.
    var drawsBox: Bool { fillLayer.borderWidth > 0 }
    /// cra://debug?groupColors=: the box's fill while it is drawn, read from the layer.
    var debugBoxFill: NSColor? { drawsBox ? fillLayer.backgroundColor.flatMap(NSColor.init(cgColor:)) : nil }
    /// cra://debug?dragGap=: how tall the box is drawn, nil when the row draws its fill.
    var debugBoxHeight: CGFloat? { boxed ? fillLayer.frame.height : nil }
    /// cra://debug?dragGap=: how long the box's last change of height over Dia's gap slid, 0 when it did not.
    private(set) var debugBoxSlide: TimeInterval = 0
    /// The closed group whose preview (FolderPreview) the pointer resting on this row opens; nil for every other row.
    var previewFolderID: UUID? { nil }
    /// Pointer moved within a hovered row (split rows track which pane it is over).
    func hoverMoved(to point: NSPoint) {}
    /// The item a press at `point` drags; nil when the row can't be dragged.
    func dragItemID(at point: NSPoint) -> UUID? { nil }
    func click(_ event: NSEvent, at point: NSPoint) {}
    func contextMenu(at point: NSPoint) -> NSMenu? { nil }
    /// The tooltip owner under the pointer.
    func tooltipTarget(at point: NSPoint) -> (any ArcTooltipTarget)? { nil }
    func setColors(_ c: SidebarColors) {
        guard c != colors else { return }
        colors = c
        keyRingLayer?.setInk(c.textPrimary)
        refreshBackground()
    }

    /// ⌃Space's ring round the row while it is the ringed stop (SidebarKeyRing, #1387), round the fill.
    private var keyRingLayer: FocusRingLayer?
    var showsKeyRing: Bool { keyRingLayer != nil }

    func setKeyRing(_ on: Bool) {
        guard on != showsKeyRing else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard on else {
            keyRingLayer?.removeFromSuperlayer()
            keyRingLayer = nil
            return
        }
        let r = FocusRingLayer(ink: colors.textPrimary, radius: fillCorner)
        r.frame = fillRect
        r.zPosition = 11
        layer?.addSublayer(r)
        keyRingLayer = r
    }

    func refreshBackground() {
        var fill = baseFill()
        if decor.splitLeading != nil { fill = .clear } else if decor.badge != nil || decor.springLit, fill == .clear { fill = colors.selectedFill }
        let level = decor.splitLeading == nil && decor.badge == nil && !decor.springLit ? (decor.growBox > 0 ? boxDepth : boxLevel()) : nil
        if level != nil || boxed {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let level {
                SpaceListView.paintCard(fillLayer, dark: colors.isDark, color: boxColor)
                // A card casts no row shadow (paintCard clears the fill's own), as before it moved to its layer (#831).
                if let shadow = shadowLayer {
                    shadow.shadowOpacity = 0
                    shadow.isHidden = true
                }
                shadowMask?.mask = nil
                list?.hideGlowSpill(for: self)
                glowFadeSpans = SelectedTabGlowFade()
                glowFadeState = nil
                fillLayer.cornerRadius = SidebarFolderCards.cornerRadius(level: level, roundness: CraMetrics.roundness)
            } else {
                fillLayer.borderWidth = 0
                fillLayer.cornerRadius = fillCorner
            }
            CATransaction.commit()
            boxed = level != nil
        }
        if !boxed { fillLayer.backgroundColor = fill.cgColor }
    }

    /// Arc's bounce when a close button keeps the item (TabCellView, `deselect`): the row jumps to
    /// 90 % and springs back in ~0.24 s without overshoot (critically damped, recorded at 100 fps).
    func bounce() {
        guard let layer else { return }
        let a = layer.anchorPoint
        let c = CGPoint(x: bounds.width * (0.5 - a.x), y: bounds.height * (0.5 - a.y))
        var t = CATransform3DMakeTranslation(c.x, c.y, 0)
        t = CATransform3DScale(t, 0.9, 0.9, 1)
        t = CATransform3DTranslate(t, -c.x, -c.y, 0)
        let spring = CASpringAnimation(keyPath: "sublayerTransform")
        spring.fromValue = NSValue(caTransform3D: t)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        // Critically damped; tuned against a Cra recording to Arc's curve (half way at ~0.12 s).
        spring.mass = 1
        spring.stiffness = 119
        spring.damping = 21.8
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "bounce")
    }

    /// cra://debug?rowLook (#831): what the row draws now, read from its layers, "fill=<selected|picked|hover|clear|box|other>
    /// lifted=<0|1> panel=<floating|docked>".
    var debugDrawnLook: String {
        let drawn = fillLayer.backgroundColor
        func same(_ c: NSColor) -> Bool { drawn.map { CFEqual($0, c.cgColor) } ?? (c.alphaComponent == 0) }
        // Check the drawn fill against the palette so a glow override cannot pass as the normal selection.
        let selected = list.map { same(NSColor($0.palette.selectedFill)) } ?? false
        let f = boxed ? "box" : selected ? "selected" : same(colors.pickedFill) ? "picked"
            : same(colors.hoverFill) ? "hover" : same(.clear) ? "clear" : "other"
        let lifted = shadowLayer.map { !$0.isHidden && $0.shadowOpacity > 0 } ?? false
        return "fill=\(f) lifted=\(lifted ? 1 : 0) panel=\(floatingSidebarPanel != nil ? "floating" : "docked")"
    }

    var debugDrawnFillCorner: CGFloat { fillLayer.cornerRadius }

    /// cra://debug?rowShadow (#831): the shadow the row casts now, "opacity=<o> radius=<r> drop=<points below the row,
    /// negative above>", or "none".
    var debugShadow: String {
        guard let l = shadowLayer, !l.isHidden, l.shadowOpacity > 0, fillLayer.superlayer != nil else { return "none" }
        let drop = l.contentsAreFlipped() ? l.shadowOffset.height : -l.shadowOffset.height
        return String(format: "opacity=%.2f radius=%.1f drop=%.1f", l.shadowOpacity, l.shadowRadius, drop)
    }

    /// cra://debug?rowShadowFalls (#831): where the open row's shadow can fall, "inside=<yes|no> below=<yes|no>": on the
    /// middle of its fill, and 1 pt below the fill's bottom edge; "none" without one. Read from the layer that casts it
    /// and its mask, as the window server draws them (a layer's shadow is cut by its mask).
    var debugShadowFalls: String {
        guard let caster = ([fillLayer] + (fillLayer.sublayers ?? [])).first(where: { !$0.isHidden && $0.shadowOpacity > 0 && $0.shadowPath != nil }),
              caster.superlayer != nil else { return "none" }
        let b = fillLayer.bounds
        let below = isFlipped ? b.maxY + 1 : b.minY - 1
        func falls(_ point: CGPoint) -> Bool {
            guard let mask = caster.mask as? CAShapeLayer, let path = mask.path else { return true }
            return path.contains(mask.convert(caster.convert(point, from: fillLayer), from: caster),
                                 using: mask.fillRule == .evenOdd ? .evenOdd : .winding)
        }
        func yes(_ b: Bool) -> String { b ? "yes" : "no" }
        return "inside=\(yes(falls(CGPoint(x: b.midX, y: b.midY)))) below=\(yes(falls(CGPoint(x: b.midX, y: below))))"
    }

    func setSelectionGlass(_ opacity: CGFloat?) {
        guard let opacity, let list, list.preparesControlGlass, decor.splitLeading == nil else {
            if let selectionGlass {
                if let list { list.returnSelectionGlass(selectionGlass) } else { selectionGlass.remove() }
                self.selectionGlass = nil
                fillLayer.zPosition = 0
            }
            return
        }
        let glass = selectionGlass ?? list.takeSelectionGlass()
        selectionGlass = glass
        // The ordinary selection fill sits underneath the glass, with regional hover and text above it.
        fillLayer.zPosition = -1
        glass.show(in: self, opacity: opacity, dark: colors.isDark, cornerRadius: fillCorner)
        glass.fit(to: fillRect)
    }

    /// Selected tab glow's glide (CraCore SelectionGlide): a row that can carry it draws its own fill, hairline and glow,
    /// with no Liquid Glass over them (the glass is a view of its own and would not move with them).
    var canGlide: Bool { selectionGlass == nil && decor.splitLeading == nil && !boxed && colors.selectedTab != nil }

    /// Where the fill shows now, in this row's coordinates: part way along a glide, or where it rests.
    var shownFillRect: CGRect {
        guard fillLayer.animation(forKey: Self.glideKey) != nil, let t = fillLayer.presentation()?.transform else { return fillLayer.frame }
        return SelectionGlide.shown(fillLayer.frame, dx: t.m41, dy: t.m42, sx: t.m11, sy: t.m22)
    }

    private static let glideKey = "selectionGlide"

    /// The fill, its hairline and its glow (both its sublayers) slide in from `from`, in this row's coordinates, to where
    /// they rest. The row goes under the rows it passes, so their titles stay over the fill.
    @discardableResult
    func glide(from: CGRect) -> CAAnimation {
        let o = SelectionGlide.offset(from: from, to: fillLayer.frame)
        var t = CATransform3DMakeTranslation(o.dx, o.dy, 0)
        t = CATransform3DScale(t, o.sx, o.sy, 1)
        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = NSValue(caTransform3D: t)
        slide.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        slide.duration = SelectionGlide.duration
        let c = SelectionGlide.controlPoints
        slide.timingFunction = CAMediaTimingFunction(controlPoints: Float(c.x1), Float(c.y1), Float(c.x2), Float(c.y2))
        layer?.zPosition = -0.5
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.fillLayer.animation(forKey: Self.glideKey) == nil else { return }
            self.layer?.zPosition = 0
        }
        fillLayer.add(slide, forKey: Self.glideKey)
        CATransaction.commit()
        return slide
    }

    /// A glide stops where it is: the row lost the selection, or the next glide starts from here.
    func stopGlide() {
        guard fillLayer.animation(forKey: Self.glideKey) != nil else { return }
        fillLayer.removeAnimation(forKey: Self.glideKey)
        layer?.zPosition = 0
    }

    private func ensureShadowLayers() -> (layer: CALayer, mask: CAShapeLayer) {
        if let shadowLayer, let shadowMask { return (shadowLayer, shadowMask) }
        let shadow = CALayer()
        shadow.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "shadowOpacity": NSNull(),
                          "shadowPath": NSNull(), "shadowOffset": NSNull(), "shadowColor": NSNull(),
                          "shadowRadius": NSNull()]
        let mask = CAShapeLayer()
        mask.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "mask": NSNull()]
        mask.fillRule = .evenOdd
        shadow.mask = mask
        fillLayer.addSublayer(shadow)
        shadowLayer = shadow
        shadowMask = mask
        return (shadow, mask)
    }

    private func ensureHairlineLayers() -> (layer: CAGradientLayer, mask: CAShapeLayer) {
        if let hairlineLayer, let hairlineMask { return (hairlineLayer, hairlineMask) }
        let hairline = CAGradientLayer()
        hairline.actions = ["position": NSNull(), "bounds": NSNull(), "colors": NSNull(), "hidden": NSNull(),
                            "startPoint": NSNull(), "endPoint": NSNull()]
        let mask = CAShapeLayer()
        mask.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "lineWidth": NSNull()]
        mask.fillColor = nil
        mask.strokeColor = NSColor.black.cgColor
        hairline.mask = mask
        fillLayer.insertSublayer(hairline, at: 0)
        hairlineLayer = hairline
        hairlineMask = mask
        return (hairline, mask)
    }

    private func ensureGlowFade() -> CAGradientLayer {
        if let glowFade { return glowFade }
        let fade = CAGradientLayer()
        fade.actions = ["position": NSNull(), "bounds": NSNull(), "colors": NSNull(), "locations": NSNull(),
                        "startPoint": NSNull(), "endPoint": NSNull()]
        glowFade = fade
        return fade
    }

    private func hideShadowLayers(keepHairline: Bool = false) {
        guard shadowLayer != nil || (!keepHairline && hairlineLayer != nil) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let shadow = shadowLayer {
            shadow.shadowOpacity = 0
            shadow.isHidden = true
        }
        shadowMask?.mask = nil
        list?.hideGlowSpill(for: self)
        if !keepHairline { hairlineLayer?.isHidden = true }
        CATransaction.commit()
        glowFadeSpans = SelectedTabGlowFade()
        glowFadeState = nil
    }

    /// The open row's shadow around its fill, on light themes only: Arc's, tight and below the row, so the row reads
    /// as lifted (CraCore SidebarRowShadow, #831). A layer of the fill's casts it, not the view's own layer: AppKit owns
    /// that layer's shadow and cleared it when the sidebar moved into the floating panel, so the open row there lay flat
    /// among the others until a click. It falls only outside the fill: cast by the fill itself, it fell under the whole
    /// translucent white too, and the open row came out grey (joodaloop, 6 Dec 2026).
    func setLifted(_ selected: Bool) {
        // Selected tab glow: the open row's hairline and a glow round it, over a dark space as well as a light one, in
        // place of Arc's lift.
        if let look = colors.selectedTab, decor.splitLeading == nil {
            guard selected else {
                hideShadowLayers()
                return
            }
            let lit = look.glowRadius > 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let (hairline, _) = ensureHairlineLayers()
            hairline.isHidden = false
            hairline.colors = [NSColor(look.hairlineTop).cgColor, NSColor(look.hairlineBottom).cgColor]
            if lit {
                let (shadow, _) = ensureShadowLayers()
                shadow.isHidden = false
                shadow.shadowOpacity = Float(look.glow.alpha)
                shadow.shadowColor = NSColor(ArcThemeData.Color(look.glow.rgb, 1)).cgColor
                shadow.shadowRadius = look.glowRadius
            } else {
                hideShadowLayers(keepHairline: true)
            }
            CATransaction.commit()
            placeShadow()
            return
        }
        let lifted = selected && !colors.isDark && decor.splitLeading == nil
        guard lifted else {
            hideShadowLayers()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hairlineLayer?.isHidden = true
        let (shadow, mask) = ensureShadowLayers()
        shadow.isHidden = false
        shadow.shadowOpacity = Float(SidebarRowShadow.layerOpacity)
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowRadius = SidebarRowShadow.layerRadius
        mask.mask = nil
        list?.hideGlowSpill(for: self)
        CATransaction.commit()
        glowFadeSpans = SelectedTabGlowFade()
        glowFadeState = nil
        placeShadow()
    }

    /// The shadow follows the fill's shape, and lies below it. Which way is down comes from the view, which is
    /// flipped: once AppKit has set up the row's layer, the fill's layers are flipped as the view is. Asked of the
    /// layer itself, the answer depends on when: a row made for a tab that ⇧⌘T brought back was lifted before AppKit
    /// had flipped its layer, and its shadow stayed above the row (tonibiocic on #831).
    private func placeShadow() {
        let fill = fillLayer
        let look = colors.selectedTab
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if look != nil, let hairline = hairlineLayer, let hMask = hairlineMask, !hairline.isHidden {
            let geometry = HairlineGeometry(bounds: fill.bounds, cornerRadius: fill.cornerRadius)
            if hairlineGeometry != geometry {
                hairlineGeometry = geometry
                let w = SelectedTabLook.hairlineWidth
                hairline.frame = fill.bounds
                hMask.frame = fill.bounds
                hMask.lineWidth = w
                hMask.path = Path(roundedRect: fill.bounds.insetBy(dx: w / 2, dy: w / 2),
                                  cornerRadius: max(0, fill.cornerRadius - w / 2), style: .continuous).cgPath
                // Top to bottom whichever way the layer is flipped.
                hairline.startPoint = CGPoint(x: 0.5, y: isFlipped ? 0 : 1)
                hairline.endPoint = CGPoint(x: 0.5, y: isFlipped ? 1 : 0)
            }
        }
        if let l = shadowLayer, let sMask = shadowMask, !l.isHidden, l.shadowOpacity > 0 {
            let reach = max(SidebarRowShadow.reach, look?.reach ?? 0)
            let drop = look?.glowDrop ?? SidebarRowShadow.layerDrop
            let offset = CGSize(width: 0, height: isFlipped ? drop : -drop)
            if l.shadowOffset != offset { l.shadowOffset = offset }
            let geometry = ShadowGeometry(bounds: fill.bounds, cornerRadius: fill.cornerRadius, reach: reach)
            if shadowGeometry != geometry {
                shadowGeometry = geometry
                l.frame = fill.bounds
                let shape = Path(roundedRect: l.bounds, cornerRadius: fill.cornerRadius, style: .continuous).cgPath
                l.shadowPath = shape
                // Everything around the fill, out as far as the shadow shows, and not the fill itself (even-odd).
                let outside = CGMutablePath()
                outside.addRect(l.bounds.insetBy(dx: -reach - 1, dy: -reach - 1))
                outside.addPath(shape)
                sMask.frame = l.bounds
                sMask.path = outside
            }
            placeGlowFade(look: look, reach: reach)
        }
        CATransaction.commit()
    }

    /// The glow's fade at the list's top and bottom edges (#2102), in the shadow layer's coordinates, top down as the
    /// row is flipped. Attached only while an edge clips the glow; Arc's own lift (no Selected tab glow) leaves the
    /// shape mask unmasked.
    private func placeGlowFade(look: SelectedTabLook?, reach: CGFloat) {
        guard let l = shadowLayer, let sMask = shadowMask else { return }
        let area = l.bounds.insetBy(dx: -reach - 1, dy: -reach - 1)
        var spans = SelectedTabGlowFade()
        if let look, let clip = enclosingScrollView?.contentView {
            let visible = convert(clip.bounds, from: clip)
            let top = fillFrame.minY
            let room = list?.glowRoom ?? 0
            let spill = SelectedTabGlowFade.spill(fillTop: 0, fillBottom: l.bounds.height, visibleTop: visible.minY - top, room: room)
            list?.placeGlowSpill(for: self, fill: fillFrame, corner: fillLayer.cornerRadius, look: look, strength: spill)
            spans = SelectedTabGlowFade.fade(fillTop: 0, fillBottom: l.bounds.height,
                                             visibleTop: visible.minY - top, visibleBottom: visible.maxY - top, reach: look.reach, room: room)
        }
        let state = GlowFadeState(spans: spans, area: area)
        let needsMask = spans.top != nil || spans.bottom != nil
        if !needsMask {
            if glowFadeState == state, sMask.mask == nil { return }
            glowFadeSpans = spans
            glowFadeState = state
            if sMask.mask != nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                sMask.mask = nil
                CATransaction.commit()
            }
            return
        }
        if glowFadeState == state, let fade = glowFade, sMask.mask === fade { return }
        glowFadeSpans = spans
        glowFadeState = state
        let fade = ensureGlowFade()
        let black = NSColor.black.cgColor, clear = NSColor.clear.cgColor
        func at(_ y: Double) -> NSNumber { NSNumber(value: min(1, max(0, (y - area.minY) / max(1, area.height)))) }
        var colors: [CGColor] = [], locations: [NSNumber] = []
        if let t = spans.top { colors += [clear, clear, black]; locations += [0, at(t.clear), at(t.full)] } else { colors += [black]; locations += [0] }
        if let b = spans.bottom { colors += [black, clear, clear]; locations += [at(b.full), at(b.clear), 1] } else { colors += [black]; locations += [1] }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = area
        fade.colors = colors
        fade.locations = locations
        // Top to bottom whichever way the layer is flipped, as the hairline.
        fade.startPoint = CGPoint(x: 0.5, y: isFlipped ? 0 : 1)
        fade.endPoint = CGPoint(x: 0.5, y: isFlipped ? 1 : 0)
        if sMask.mask !== fade { sMask.mask = fade }
        CATransaction.commit()
    }

    /// The list scrolled: the open row's glow fades at the list's edges where it is now (#2102).
    func listScrolled() {
        guard let look = colors.selectedTab, let l = shadowLayer, !l.isHidden, l.shadowOpacity > 0 else { return }
        placeGlowFade(look: look, reach: max(SidebarRowShadow.reach, look.reach))
    }

    /// cra://debug?rowGlowFade (#2102): where the open row's glow fades, "top=<clear>-><full> bottom=…", each "none"
    /// when the glow has room there, in points from the fill's top. "top=over <strength>": it goes on above the list.
    var debugGlowFade: String {
        func text(_ s: SelectedTabGlowFade.Span?) -> String {
            s.map { String(format: "%.0f->%.0f", $0.clear, $0.full) } ?? "none"
        }
        let over = list?.debugGlowSpill(for: self).map { String(format: "over %.2f", $0) }
        return "top=\(over ?? text(glowFadeSpans.top)) bottom=\(text(glowFadeSpans.bottom))"
    }

    override func layout() {
        super.layout()
        fillLayer.frame = fillFrame
        if !boxed { fillLayer.cornerRadius = fillCorner }
        selectionGlass?.fit(to: fillRect)
        if (shadowLayer?.shadowOpacity ?? 0) > 0 || hairlineLayer?.isHidden == false { placeShadow() }
        if let keyRingLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            keyRingLayer.frame = fillRect
            CATransaction.commit()
        }
    }

    /// The box grown over Dia's gap, or back: it slides as the rows around it do, as Dia's closed group's box does
    /// (41 pt in 0.125 s, easing out). The fill layer's own actions are off, so it would jump.
    private func growBox(sliding: Bool) {
        let from = fillLayer.presentation() ?? fillLayer
        let wasBounds = from.bounds, wasPosition = from.position
        fillLayer.frame = fillFrame
        guard sliding, wasBounds != fillLayer.bounds else { debugBoxSlide = 0; return }
        let size = CABasicAnimation(keyPath: "bounds")
        size.fromValue = NSValue(rect: wasBounds)
        let place = CABasicAnimation(keyPath: "position")
        place.fromValue = NSValue(point: wasPosition)
        let slide = CAAnimationGroup()
        slide.animations = [size, place]
        slide.duration = SidebarListMetrics.gapSlide
        slide.timingFunction = SidebarListMetrics.gapTiming
        fillLayer.add(slide, forKey: "growBox")
        debugBoxSlide = slide.duration
    }

    /// The row a drag rests on blinks its light twice before it opens (SidebarSpring).
    func blinkFill() {
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = SidebarSpring.blinkLevels
        blink.calculationMode = .discrete
        blink.duration = SidebarSpring.blink
        fillLayer.add(blink, forKey: "springBlink")
    }

    /// Dia's floating row (SidebarDragGap): the row as it looks now, without its fill, which the floating row paints
    /// in the open tab's look, laid out with a fill `fillWidth` wide, so its title and buttons sit as in a row of the
    /// level where the drag will land. The row's frame is put back before the drawing shows.
    func floatingShot(fillWidth: CGFloat) -> NSBitmapImageRep? {
        let size = frame.size
        let wide = NSSize(width: fillLeading + fillWidth, height: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.isHidden = true
        selectionGlass?.background?.isHidden = true
        if wide != size {
            setFrameSize(wide)
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        let rep = bitmapImageRepForCachingDisplay(in: bounds)
        if let rep { cacheDisplay(in: bounds, to: rep) }
        if wide != size {
            setFrameSize(size)
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        selectionGlass?.background?.isHidden = false
        fillLayer.isHidden = false
        CATransaction.commit()
        return rep
    }

    /// A stack's floating row names its picked tabs in its title's place (SidebarDragGap.stackTitle): the row shows
    /// `title` and gives back the title it showed, to put back after its shots. nil for a row with no title to swap.
    func swapTitle(_ title: String) -> String? { nil }

    func applyDecor(_ d: DropDecor, animated: Bool) {
        guard d != decor else { return }
        let old = decor
        decor = d
        if d.growBox != old.growBox { growBox(sliding: animated) }
        let alpha: CGFloat = d.splitLeading != nil ? 0 : (d.dimmed ? 0.4 : 1)
        for v in subviews where v !== combineView && v !== selectionGlass?.background {
            animated ? (v.animator().alphaValue = alpha) : (v.alphaValue = alpha)
        }
        if let badge = d.badge {
            let v = badgeView ?? DropBadgeView()
            if badgeView == nil {
                badgeView = v
                v.frame = fillRect
                v.autoresizingMask = [.width, .height]
                addSubview(v)
            }
            v.show(badge, colors: colors)
            v.alphaValue = alpha
        } else if let v = badgeView {
            badgeView = nil
            v.removeFromSuperview()
        }
        if let leading = d.splitLeading, let list, let target = list.store.item(itemIDForCombine) {
            if let combineView {
                combineView.move(toLeading: leading)
            } else {
                let host = CombineDropPreview(leading: leading, target: target,
                                              palette: list.palette, favicons: list.favicons)
                host.frame = fillRect
                host.autoresizingMask = [.width, .height]
                addSubview(host)
                combineView = host
            }
        } else {
            combineView?.removeFromSuperview()
            combineView = nil
        }
        refreshBackground()
    }

    /// The item a combine preview draws as the drop's target.
    var itemIDForCombine: UUID { if case .item(let id) = key { return id }; return UUID() }

    var pressRow: SidebarRowPress.Row { .other }
    private var pushedIn = false

    private func push(in down: Bool) {
        guard down != pushedIn else { return }
        pushedIn = down
        springPress(down, scale: SidebarRowPress.scale(pressRow))
    }

    /// Whether the press already did what the click would (a tab switches on the press, as in Arc).
    private var actedOnPress = false

    /// A row that acts on the press does so here and returns true; the release then does nothing.
    func pressDown(_ event: NSEvent, at point: NSPoint) -> Bool { false }

    // Clicks act on release (SwiftUI's tap), a tab's switch on the press (pressDown); a press that
    // moves 3 pt starts the row's drag.
    override func mouseDown(with event: NSEvent) {
        // A pinned tab's Previews card goes at once, as a favorite's does.
        FavoritePreviewCard.shared.cancel(self)
        // So does a tab's card: the press may start a drag.
        TabHoverCardController.shared.cancel(self)
        // The click that brought Cra forward from behind another app only does that, as Arc's does (#1015). macOS made
        // Cra active before or after handing it over, so it switched the tab on most such clicks and not on others.
        // Settings ▸ Tabs ▸ "Switch tabs from behind other apps" opens the row on that click too.
        if event.type == .leftMouseDown, let panel = window as? FloatingSidebarPanel, !TestGesture.posted(event) {
            // The floating sidebar's panel never makes Cra active itself: its click while another app is in front goes as
            // on the docked sidebar, bringing Cra forward and opening the row only with the setting on (#1070). The panel
            // brings Cra forward on the press now (#1491), so the row asks whether Cra was in use before it did.
            let click = PageFirstClick.floatingSidebarClick(craIsActive: panel.craWasActiveAtPress, switchFromBehind: switchesFromBehind)
            if click.bringsCraForward {
                window?.parent?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            if !click.rowTakesClick {
                press = nil
                return
            }
        } else if event.type == .leftMouseDown,
           !PageFirstClick.sidebarRowTakesClick(broughtCraForward: PageFirstClickPatch.broughtCraForward(event),
                                                switchFromBehind: switchesFromBehind) {
            press = nil
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        press = (event, point)
        if SidebarRowPress.pushesIn(pressRow, clickCount: event.clickCount) { push(in: true) }
        actedOnPress = pressDown(event, at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let p = press else { return }
        let q = convert(event.locationInWindow, from: nil)
        guard hypot(q.x - p.point.x, q.y - p.point.y) > 3 else { return }
        press = nil
        push(in: false)
        if let id = dragItemID(at: p.point) { list?.beginDrag(id, from: self, event: p.event) }
    }

    override func mouseUp(with event: NSEvent) {
        push(in: false)
        guard let p = press else { return }
        press = nil
        if actedOnPress { actedOnPress = false; return }
        click(event, at: p.point)
    }

    /// Where the last right-click on the row opened its menu, in the row: the ring's picker opens a group's menu there
    /// again (SpaceListView.groupMenuAgain).
    private(set) var menuPoint: NSPoint?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        menuPoint = point
        return contextMenu(at: point)
    }
}

/// The badge a folder or split shows while a drop would go into it.
private final class DropBadgeView: NSView {
    private let pill = NSView()
    private let icon = NSImageView()
    private let label = NSTextField.sidebarLabel(size: 11, weight: .semibold)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = CraMetrics.rowCorner
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.5
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 11
        pill.shadow = NSShadow()
        pill.layer?.shadowOpacity = 0.08
        pill.layer?.shadowRadius = 2
        pill.layer?.shadowOffset = CGSize(width: 0, height: -1)
        addSubview(pill)
        pill.addSubview(icon)
        pill.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ badge: DropDecor.Badge, colors: SidebarColors) {
        layer?.borderColor = colors.textPrimary.withAlphaComponent(0.3).cgColor
        pill.layer?.backgroundColor = NSColor.white.withAlphaComponent(colors.isDark ? 0.14 : 0.9).cgColor
        icon.image = SidebarSymbols.image(badge.symbol, size: 10, weight: .semibold)
        icon.contentTintColor = colors.textPrimary
        label.stringValue = badge.label
        label.textColor = colors.textPrimary
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let ls = label.intrinsicContentSize
        let w = 8 + 12 + 4 + ls.width + 8
        pill.frame = NSRect(x: bounds.width - 8 - w, y: (bounds.height - 22) / 2, width: w, height: 22)
        icon.frame = NSRect(x: 8, y: 5, width: 12, height: 12)
        label.frame = NSRect(x: 24, y: (22 - ls.height) / 2, width: ls.width, height: ls.height)
    }
}

// MARK: - Tab row

struct TabRowModel: Equatable {
    var id: UUID
    var depth: Int
    var pinned: Bool
    var title: String
    var customTitle: Bool
    var tabColor: GroupColor?
    var renameText: String
    var subtitle: String?
    var icon: NSImage?
    var flipIcon: Bool
    var liveIcon: NSImage?
    var editing: Bool
    var selected: Bool
    /// The open tab's white (SidebarRowPicks.Look.open).
    var highlighted: Bool
    /// Picked with ⌘/⇧-click and not the open tab (#1972): Arc's pick fill.
    var picked: Bool = false
    var glassOpacity: CGFloat?
    var capturing: Bool
    /// A call shares the tab (TabSharing): Arc's yellow ring on the row.
    var shared: Bool = false
    /// A call shares another tab and can switch to this one: "Share this tab instead" on hover.
    var canShareInstead: Bool = false
    /// An MCP agent works in the tab: its face sits where the close button shows on hover.
    var agent: Bool = false
    /// What else marks it while the agent works (Settings ▸ AI ▸ Agents ▸ Mark in the sidebar, Discussion #1123): a ring
    /// round its icon or a tint over the row; `.none` with no agent.
    var agentMark: MCPAgentPresence.SidebarMark = .none
    var audible: Bool
    var muted: Bool
    var unread: Bool
    var navigatedAway: Bool
    var focusRing: Bool
    /// The page's site is in developer mode: Arc rings the open tab (TabHighlightState.developerTab).
    var developerMode: Bool
    /// Shown under a closed folder (FolderPeek): its close button keeps it pinned.
    var peeked: Bool
    /// The pinned page's favicon (Arc: resetTabIcon), shown on the icon while it would go back there.
    var homeIcon: NSImage?
    var homeFlipIcon: Bool
    /// The favicon of a Peek opened from this tab (Arc: modalIcon), in the close button's place.
    var peekIcon: NSImage?
    /// Tidy Tab Titles just renamed it: the row plays Arc's rename once.
    var tidyRename: TidyTitlesService.Effect? = nil
    /// The icon's and title's opacity: below 1 for a pinned tab with no live page while "Fade pinned tabs that aren’t
    /// loaded" is on (UnloadedTabFade).
    var fade: Double = 1
    /// The tab's container colour ("#RRGGBB", TabContainer, #1535): a bar at the row's leading edge. nil for none.
    var containerColor: String? = nil
    /// Responsive tab titles (ResponsiveTitle.rewrites): the row may show the model's shorter title. With Settings ▸ Max ▸
    /// Responsive tab titles off it shows its page title and asks nothing.
    var responsiveTitle: Bool = false
    /// The page the tab shows now, its address: responsive tab titles drop a short title when the row goes to another
    /// page, so a click on a link never leaves the title of the page before on the row (ResponsiveTitleBoard).
    var page: String = ""
    var opensInToday: Bool = false
}

final class TabRowView: SidebarRowView, ArcTooltipTarget, NSTextFieldDelegate {
    private(set) var model: TabRowModel?
    private let favicon = SidebarFaviconView.tabRow()
    private let titleLabel = NSTextField.sidebarLabel(size: CraMetrics.titleSize)
    private let subtitleLabel = NSTextField.sidebarLabel(size: 11)
    private var renameField: NSTextField?
    private var accessories: [NSView] = []
    private var focusRing: FocusRingLayer?
    private var developerBacking: FocusRingLayer?
    private var developerBezel: CAGradientLayer?
    /// Arc's ring round a tab a call shares (TabSharing): 2 pt systemYellow along the fill's edge.
    private var sharedRing: CALayer?
    /// A tab container's colour bar (#1535) at the fill's leading edge.
    private var containerBar: CALayer?
    /// `cra://debug?tabSharing`: the row shows the yellow ring.
    var showsSharedRing: Bool { sharedRing != nil && sharedRing?.isHidden == false }
    /// cra://debug?rowLook=: "icon=<square|globe|favicon> gap=<pt>", what stands for the icon and how far the name's
    /// text starts after the favicon (#2206).
    var debugIconLook: String {
        let icon = favicon.showsBlankSquare ? "square" : favicon.drawnPicture == nil ? "globe" : "favicon"
        let gap = titleLabel.frame.minX + SidebarText.inset - favicon.frame.maxX
        return "icon=\(icon) gap=\(String(format: "%g", gap))"
    }
    /// cra://debug?rowTops=: how far down the row its name starts (#2206).
    var debugTitleTop: String { String(format: "%g", titleLabel.frame.minY) }
    /// `cra://debug?tabSharing`: the row shows "Share this tab instead".
    private(set) var showsShareInsteadButton = false
    /// `cra://debug?tabSharing=…&press=1`: the button's own action, as a click on it runs it. NO when it isn't shown.
    func pressShareInsteadButton() -> Bool {
        guard showsShareInsteadButton else { return false }
        shareInsteadButton.action()
        return true
    }
    private let slash = SidebarSlashView(frame: NSRect(origin: .zero, size: SidebarSlashView.size))
    /// The pointer is on the favicon of a pinned tab away from its page (Arc's icon region):
    /// a click there goes back, and the line under the name says so.
    private var overIcon = false
    /// Bumped by each hover-subtitle fade, so a finished fade-out only hides the label it faded.
    private var subtitleFade = 0
    /// ⌘ is down while `overIcon`: a click separates the page from the pinned tab instead.
    private var separating = false
    private var flagsMonitor: Any?
    /// Arc's regional hover background for a tab that can go back: the icon's square or the body.
    private let regionLayer = CALayer()
    /// The Tidy Tab Titles rename this row last played, and what it is drawing for it.
    private var playedRename: UUID?
    private let renameSweep = TidyTitleSweep()

    override var pressRow: SidebarRowPress.Row { .tab }

    override var fillCorner: CGFloat { CraMetrics.tabFillCorner }

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        addSubview(favicon)
        addSubview(slash)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        regionLayer.cornerRadius = fillCorner
        regionLayer.cornerCurve = .continuous
        regionLayer.actions = ["backgroundColor": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        layer?.insertSublayer(regionLayer, at: 1)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var resizesInPlace: Bool { renameField == nil && focusRing == nil && sharedRing == nil }
    override func resizeText() {
        titleLabel.font = .systemFont(ofSize: CraMetrics.titleSize)
        regionLayer.cornerRadius = fillCorner
        refreshResponsiveTitle()
    }

    var tidyTitleLayout: TidyTitleLayout {
        layoutSubtreeIfNeeded()
        return TidyTitleLayout(label: titleLabel, inset: SidebarText.inset)
    }

    override func swapTitle(_ title: String) -> String? {
        let shown = titleLabel.stringValue
        titleLabel.stringValue = title
        return shown
    }

    func apply(_ m: TabRowModel) {
        guard m != model else { return }
        // A subtitle coming or going moves the title (developer mode on a live tab, GitHub #88).
        if (m.subtitle == nil) != (model?.subtitle == nil) || m.depth != model?.depth || m.navigatedAway != model?.navigatedAway {
            needsLayout = true
        }
        model = m
        renameSweep.update(effectToken: m.tidyRename?.token, editing: m.editing)
        if overIcon, !canReset { overIcon = false; stopWatchingFlags(); needsLayout = true }
        refreshIcon()
        slash.color = (colors.isDark ? NSColor.white : .black).withAlphaComponent(0.3)
        titleLabel.stringValue = m.title
        refreshResponsiveTitle()
        titleLabel.textColor = colors.textPrimary.multipliedAlpha(m.fade)
        refreshSubtitle()
        setAccessibilityLabel(m.title)
        // The open tab's row reads as selected, as Arc's does (#1085).
        setAccessibilitySelected(SidebarRowAccessibility.selected(openInWindow: m.selected))
        if m.editing != (renameField != nil) {
            m.editing ? beginRename(m.renameText) : endRename()
            // The tab's card on hover is asked again: a rename from the keyboard leaves the pointer resting on the row.
            list?.tabRowRenameChanged(self)
        }
        // The keyboard's ring wins over developer mode's; they differ in tone and dash length.
        let ring: Bool? = m.focusRing ? false : (m.developerMode && m.selected ? true : nil)
        if ring != focusRing.map(\.developer) {
            focusRing?.removeFromSuperlayer()
            focusRing = nil
            if let developer = ring {
                let r = FocusRingLayer(developer: developer)
                r.frame = fillRect
                r.zPosition = 10
                layer?.addSublayer(r)
                focusRing = r
            }
        }
        if m.shared != (sharedRing != nil) {
            sharedRing?.removeFromSuperlayer()
            sharedRing = nil
            if m.shared {
                let r = CALayer()
                r.borderWidth = TabSharing.ringWidth
                r.borderColor = NSColor.systemYellow.cgColor
                r.cornerRadius = fillCorner
                r.cornerCurve = .continuous
                r.actions = ["bounds": NSNull(), "position": NSNull()]
                r.frame = fillRect
                r.zPosition = 9  // under the keyboard's ring
                layer?.addSublayer(r)
                sharedRing = r
            }
        }
        if let hex = m.containerColor {
            let bar = containerBar ?? {
                let b = CALayer()
                b.cornerRadius = 1.5
                b.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull()]
                b.zPosition = 8
                layer?.addSublayer(b)
                containerBar = b
                return b
            }()
            bar.backgroundColor = NSColor(hex: hex).cgColor
            bar.frame = containerBarRect
        } else if containerBar != nil {
            containerBar?.removeFromSuperlayer()
            containerBar = nil
        }
        rebuildAccessories()
        refreshBackground()
        // A rename that just happened plays once; a row rebuilt later shows only the subtitle.
        if let e = m.tidyRename, e.token != playedRename {
            playedRename = e.token
            if !m.editing, window != nil, Date().timeIntervalSince(e.start) < 0.3 { playTidyRename(from: e.oldTitle, token: e.token) }
        }
    }

    override func setColors(_ c: SidebarColors) {
        guard c != colors else { return }
        super.setColors(c)
        if let m = model { model = nil; apply(m) }
    }

    /// Arc's rename (TabCellView: animatedGradientView over the old and new title, sparksView;
    /// measured at 120 fps on Arc 1.171, 4 Nov 2026): one soft front 72 pt wide crosses the row
    /// left to right at ~1,180 pt/s, fading the old title out and the new title and its "Double-click
    /// to rename" in, the subtitle bright meanwhile; sparkles rise along a band that crosses the row in
    /// 0.55 s, and everything stops at once when it has.
    private func playTidyRename(from old: String, token: UUID) {
        layoutSubtreeIfNeeded()
        let total = TidyTitlesService.sweep
        let fade: CGFloat = 72, speed: CGFloat = 1180
        let start = titleLabel.frame.minX + SidebarText.inset + 20
        let oldLabel = NSTextField.sidebarLabel(size: CraMetrics.titleSize)
        oldLabel.stringValue = old
        oldLabel.textColor = colors.textPrimary
        oldLabel.lineBreakMode = .byClipping
        oldLabel.cell?.truncatesLastVisibleLine = false
        oldLabel.frame = NSRect(x: titleLabel.frame.minX, y: titleLabel.frame.minY,
                                width: max(titleLabel.frame.width, bounds.width - 8 - titleLabel.frame.minX), height: titleLabel.frame.height)
        oldLabel.wantsLayer = true
        addSubview(oldLabel)
        titleLabel.wantsLayer = true
        subtitleLabel.wantsLayer = true
        let sparkles = Self.sparkles(in: bounds, dark: colors.isDark, duration: total)
        renameSweep.begin(token: token, oldTitle: oldLabel, sparkles: sparkles,
                          title: titleLabel, subtitle: subtitleLabel, row: layer, duration: total) { [weak self] in
            self?.refreshSubtitle()
        }
        let end = oldLabel.frame.maxX + fade / 2
        let sweep = min(total, Double((end - start) / speed))
        for (view, reveal) in [(titleLabel as NSView, true), (subtitleLabel, true), (oldLabel, false)] {
            view.layer?.mask = Self.frontMask(reveal: reveal, fade: fade, height: view.bounds.height,
                                              from: start - view.frame.minX, to: end - view.frame.minX, duration: sweep)
        }
        refreshSubtitle()
        layer?.addSublayer(sparkles)
        layer?.zPosition = 50
    }

    /// A horizontal mask whose soft edge (`fade` wide) travels `from` → `to`: opaque behind the front
    /// when it reveals, opaque ahead of it when it hides.
    private static func frontMask(reveal: Bool, fade: CGFloat, height: CGFloat, from: CGFloat, to: CGFloat, duration: Double) -> CALayer {
        let span: CGFloat = 4000
        let g = CAGradientLayer()
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 0.5)
        let on = NSColor.black.cgColor, off = NSColor.clear.cgColor
        g.colors = reveal ? [on, on, off, off] : [off, off, on, on]
        let half = Double(fade / 2 / (2 * span))
        g.locations = [0, NSNumber(value: 0.5 - half), NSNumber(value: 0.5 + half), 1]
        g.bounds = CGRect(x: 0, y: 0, width: 2 * span, height: height + 40)
        g.position = CGPoint(x: to, y: height / 2)
        g.actions = ["position": NSNull(), "bounds": NSNull()]
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = from
        move.toValue = to
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        g.add(move, forKey: "front")
        return g
    }

    /// Arc's sparks: small dots that come up along a band crossing the row, scattered up to ~28 pt
    /// above and below it, most staying lit until the sweep ends, a few going out early.
    private static func sparkles(in rect: CGRect, dark: Bool, duration: Double) -> CALayer {
        let box = CALayer()
        box.frame = rect
        box.actions = ["sublayers": NSNull()]
        var rng = SystemRandomNumberGenerator()
        let count = 46
        let now = CACurrentMediaTime()
        for i in 0..<count {
            let born = duration * (Double(i) + Double.random(in: 0...1, using: &rng)) / Double(count)
            let x = rect.width * CGFloat(born / duration) + CGFloat.random(in: -14...14, using: &rng)
            let spread = CGFloat((0..<3).map { _ in Double.random(in: -1...1, using: &rng) }.reduce(0, +) / 3) * 28
            let r = CGFloat.random(in: 0.6...1.5, using: &rng)
            let dot = CALayer()
            dot.frame = CGRect(x: min(max(x, 2), rect.width - 2) - r, y: rect.midY + spread - r, width: 2 * r, height: 2 * r)
            dot.cornerRadius = r
            dot.backgroundColor = (dark ? NSColor.white : NSColor.black.withAlphaComponent(0.55)).cgColor
            dot.opacity = 0
            let life = Bool.random(using: &rng) && i % 3 == 0 ? Double.random(in: 0.15...0.3, using: &rng) : duration - born
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            let peak = Float.random(in: 0.55...1, using: &rng)
            blink.values = [0, peak, peak * 0.6, peak, 0]
            blink.keyTimes = [0, 0.12, 0.5, 0.85, 1]
            blink.beginTime = now + born
            blink.duration = max(0.05, life)
            blink.fillMode = .both
            blink.isRemovedOnCompletion = false
            dot.add(blink, forKey: "spark")
            box.addSublayer(dot)
        }
        return box
    }

    override var fillLeading: CGFloat { CGFloat(model?.depth ?? 0) * CraMetrics.indent }

    override func baseFill() -> NSColor {
        guard let m = model else { return .clear }
        if let color = m.tabColor {
            let tint = NSColor(displayP3: color.swatch(dark: colors.isDark))
            if m.highlighted {
                return colors.selectedFill.blended(withFraction: 0.3, of: tint) ?? colors.selectedFill
            }
            // A picked tab (⌘/⇧-click) shows the pick, as an uncoloured one does, so the picks stay readable.
            if m.picked { return colors.pickedFill }
            return tint.withAlphaComponent(isHovered && !canReset ? 0.32 : 0.2)
        }
        if m.highlighted { return colors.selectedFill }
        if m.picked { return colors.pickedFill }
        // A tab that can go back fills only the hovered region (regionLayer), as Arc does.
        return isHovered && !canReset ? colors.hoverFill : .clear
    }

    override func refreshBackground() {
        super.refreshBackground()
        setLifted(model?.highlighted == true)
        setSelectionGlass(model?.highlighted == true ? model?.glassOpacity : nil)
        refreshDeveloperRing()
        refreshRegion()
    }

    // Keep the two-point dashes legible and light the outer edge separately, like the bezel of a Favorite.
    private func refreshDeveloperRing() {
        let glass = focusRing?.developer == true ? selectionGlass?.background : nil
        guard glass != nil || developerBacking != nil else { return }
        // A hover refresh doesn't change the two faces of a selected developer ring.
        let bend = 0.5 * min(1, (glass?.alphaValue ?? 0) / 0.65)
        if glass != nil, developerBacking != nil, focusRing?.refraction == bend { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if glass != nil, developerBacking == nil {
            let backing = FocusRingLayer(developer: true)
            backing.zPosition = SidebarControlGlass.outlineZ
            layer?.addSublayer(backing)
            developerBacking = backing

            let bezel = CAGradientLayer()
            bezel.startPoint = .zero
            bezel.endPoint = CGPoint(x: 1, y: 0.2)
            bezel.colors = [0.64, 0.20, 0.12, 0.54, 0.05, 0.26, 0.64].map { NSColor.white.withAlphaComponent($0).cgColor }
            bezel.zPosition = 10.5
            let edge = CALayer()
            edge.borderWidth = 0.75
            edge.borderColor = NSColor.white.cgColor
            bezel.mask = edge
            layer?.addSublayer(bezel)
            developerBezel = bezel
        } else if glass == nil {
            developerBacking?.removeFromSuperlayer()
            developerBacking = nil
            developerBezel?.removeFromSuperlayer()
            developerBezel = nil
        }
        developerBacking?.setRefraction(0.35 * bend)
        focusRing?.setGlassAccent(glass != nil, bend: bend)
        layoutFocusRing()
    }

    private func layoutFocusRing() {
        guard let focusRing else { return }
        guard let bezel = developerBezel, let glass = selectionGlass?.background else {
            focusRing.frame = fillRect
            return
        }
        // Fade in the extra point of clearance up to the default glass setting.
        let inset = min(1, glass.alphaValue / 0.65)
        let frame = fillRect
        let rect = frame.insetBy(dx: inset, dy: inset)
        guard bezel.frame != frame || focusRing.frame != rect || developerBacking?.frame != rect
                || bezel.opacity != Float(inset) else { return }
        // During a resize the bezel and the two faces of the ring must follow the glass together.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusRing.frame = rect
        developerBacking?.frame = rect
        bezel.frame = frame
        bezel.mask?.frame = bezel.bounds
        bezel.mask?.cornerRadius = min(12 + inset, bezel.bounds.height / 2)
        bezel.opacity = Float(inset)
        CATransaction.commit()
    }

    var debugDeveloperRing: String {
        let plain = developerBacking == nil && developerBezel == nil
        guard let ring = focusRing, ring.developer else { return plain ? "none" : "stale" }
        if plain { return ring.opacity == 1 && ring.frame == fillRect ? "solid" : "partial" }
        guard let backing = developerBacking, let bezel = developerBezel, let glass = selectionGlass?.background?.layer,
              backing.zPosition < glass.zPosition, glass.zPosition < ring.zPosition, backing.frame == ring.frame,
              bezel.frame == fillRect, bezel.zPosition > ring.zPosition, ring.frame.minX > bezel.frame.minX,
              ring.opacity < 1 else { return "misplaced" }
        if ring.refraction == 0 && backing.refraction == 0 { return "under-glass+bezel" }
        guard backing.refraction > 0, ring.refraction > backing.refraction else { return "misplaced" }
        return "under-glass+bezel+refraction@\(ring.refraction)"
    }

    override func hoverChanged() {
        super.hoverChanged()
        if !isHovered { setOverIcon(false) }
        refreshIcon()
        rebuildAccessories()
    }

    override func hoverMoved(to point: NSPoint) { setOverIcon(canReset && iconRegion.contains(point)) }

    private var canReset: Bool { model.map { $0.navigatedAway && !$0.editing && !$0.opensInToday } ?? false }
    /// Arc's icon region (TabCellView.BackgroundRegion.icon): the 36 pt square at the fill's left.
    private var iconRegion: NSRect {
        NSRect(x: fillLeading, y: 0, width: Self.iconRegionWidth, height: bounds.height)
    }
    private static let iconRegionWidth: CGFloat = 36
    /// The body region starts this far into the fill (it overlaps the icon's square by 6 pt).
    private static let bodyRegionInset: CGFloat = 30

    private func setOverIcon(_ on: Bool) {
        guard on != overIcon else { return }
        let hadLine = shownSubtitle != nil, oldText = subtitleLabel.stringValue
        titleLabel.wantsLayer = true
        layoutSubtreeIfNeeded()
        let oldTitle = titleLabel.layer?.position
        overIcon = on
        if on { watchFlags() } else { stopWatchingFlags() }
        refreshIcon()
        refreshSubtitle()
        rebuildAccessories()
        refreshBackground()
        needsLayout = true
        if hadLine != (shownSubtitle != nil) { slideSubtitle(appearing: !hadLine, titleFrom: oldTitle, leavingText: oldText) }
    }

    /// Arc's hover subtitle comes in as a transition, not a cut (GitHub #189): the title slides
    /// between its centred and two-line places while "Back to Pinned URL" fades in under it, and
    /// back out the same way. layout() still sets both end states; the slide is an additive
    /// offset on the title's layer that settles to zero, so a relayout mid-way can't fight it.
    private func slideSubtitle(appearing: Bool, titleFrom old: CGPoint?, leavingText: String) {
        layoutSubtreeIfNeeded()
        let duration = PinnedIconClick.hoverSubtitleSlide
        guard window != nil, !ReduceMotion.isOn,
              let layer = titleLabel.layer, let old else { return }
        let move = CABasicAnimation(keyPath: "position")
        move.isAdditive = true
        move.fromValue = NSValue(point: NSPoint(x: old.x - layer.position.x, y: old.y - layer.position.y))
        move.toValue = NSValue(point: .zero)
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(move, forKey: "hoverSubtitle")
        subtitleFade += 1
        let token = subtitleFade
        if appearing {
            subtitleLabel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                subtitleLabel.animator().alphaValue = 1
            }
        } else {
            // The label stays where it was, with its text, until it has faded.
            subtitleLabel.stringValue = leavingText
            subtitleLabel.isHidden = false
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                subtitleLabel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                // AppKit calls this on the main thread; finishing here keeps the order of fades as before.
                MainActor.assumeIsolated {
                    guard let self, self.subtitleFade == token else { return }
                    self.subtitleLabel.alphaValue = 1
                    self.refreshSubtitle()
                }
            })
        }
    }

    private func watchFlags() {
        separating = NSEvent.modifierFlags.contains(.command)
        guard flagsMonitor == nil else { return }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if let self, self.overIcon {
                let cmd = event.modifierFlags.contains(.command)
                if cmd != self.separating {
                    self.separating = cmd
                    self.refreshIcon()
                    self.refreshSubtitle()
                }
            }
            return event
        }
    }

    private func stopWatchingFlags() {
        separating = false
        if let m = flagsMonitor { NSEvent.removeMonitor(m) }
        flagsMonitor = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { stopWatchingFlags() }
    }

    /// On the icon the pinned page's favicon stands in (⌘: the page's own, which separates);
    /// the slash hides on the icon and, on a background row, on the body too.
    private func refreshIcon() {
        guard let m = model else { return }
        if overIcon && !separating {
            favicon.show(m.homeIcon, flip: m.homeFlipIcon, colors: colors, opacity: m.fade)
        } else if let icon = m.liveIcon {
            favicon.showPluginMark(icon, colors: colors)
        } else {
            favicon.show(m.icon, flip: m.flipIcon, colors: colors, opacity: m.fade)
        }
        slash.isHidden = !m.navigatedAway || overIcon || (isHovered && !m.highlighted)
    }

    private func refreshRegion() {
        guard let m = model, canReset, isHovered else { regionLayer.isHidden = true; return }
        let fill = fillRect
        if overIcon {
            // Over the open row's white fill only the icon's left corners round.
            regionLayer.frame = CGRect(x: fill.minX, y: fill.minY, width: Self.iconRegionWidth, height: fill.height)
            regionLayer.maskedCorners = m.highlighted ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
                : [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        } else if !m.highlighted && !m.picked {
            // A picked row keeps its fill under the pointer, as in Arc (#1972).
            regionLayer.frame = CGRect(x: fill.minX + Self.bodyRegionInset, y: fill.minY,
                                       width: max(0, fill.width - Self.bodyRegionInset), height: fill.height)
            regionLayer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        } else {
            regionLayer.isHidden = true
            return
        }
        regionLayer.backgroundColor = colors.hoverFill.cgColor
        regionLayer.isHidden = false
    }

    /// Arc's hover subtitle (HoverSubtitleState.reset, ⌘: resetAndSeparate) stands in for the
    /// line under the title while the pointer is on the icon.
    private var shownSubtitle: String? {
        overIcon ? (separating ? L10n.tr("Separate From Pinned Tab") : L10n.tr("Back to Pinned URL")) : fittingSubtitle
    }

    /// The row's own line under its title, while the row has room for both inside its fill (#1174).
    private var fittingSubtitle: String? {
        guard let s = model?.subtitle, bounds.height > 0,
              TabSize.fitsSubtitle(rowHeight: bounds.height, titleLine: titleLabel.intrinsicContentSize.height,
                                   subtitleLine: subtitleLabel.intrinsicContentSize.height) else { return nil }
        return s
    }

    var isDeveloperRow: Bool { model?.developerMode == true }

    /// The container's bar: 3 pt wide at the fill's leading edge, half its height (#1535).
    private var containerBarRect: CGRect {
        let f = fillRect
        return CGRect(x: f.minX + 3, y: f.midY - f.height / 4, width: 3, height: f.height / 2)
    }

    /// `cra://debug?rowContainer`: the container colour the row shows, nil for none.
    var shownContainerColor: String? { containerBar == nil ? nil : model?.containerColor }

    /// Scenarios (cra://debug?developerRow, #1174): whether the line under the title shows, and whether every
    /// shown line sits inside the row's fill, where developer mode's ring runs.
    var debugTextReadout: String {
        layoutSubtreeIfNeeded()
        let fill = fillRect
        let lines = [titleLabel, subtitleLabel].filter { !$0.isHidden }
        let inside = lines.allSatisfy { $0.frame.minY >= fill.minY - 0.5 && $0.frame.maxY <= fill.maxY + 0.5 }
        return "row=\(Int(bounds.height)) subtitle=\(subtitleLabel.isHidden ? "hidden" : "shown") inside=\(inside ? 1 : 0) "
            + "ring=\(focusRing?.developer == true ? 1 : 0)"
    }

    private func refreshSubtitle() {
        // A fade-out still running ends here: the label shows what it should, fully.
        if subtitleLabel.alphaValue < 1, shownSubtitle != nil { subtitleFade += 1; subtitleLabel.alphaValue = 1 }
        subtitleLabel.stringValue = shownSubtitle ?? ""
        // Arc draws the subtitle bright while the rename sweeps in.
        subtitleLabel.textColor = renameSweep.isActive ? colors.textPrimary : colors.textTertiary
        subtitleLabel.isHidden = shownSubtitle == nil || renameField != nil
    }

    /// Arc's recording dot (RecordingDot): before the favicon, pulsing. Made once per row and shown or hidden.
    private lazy var captureDot: NSView = {
        let d = CGFloat(RecordingDot.diameter)
        let dot = NSView(frame: NSRect(x: 0, y: 0, width: d, height: d))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = d / 2
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        _ = ArcTooltipAnchorView.attach(to: dot, help: L10n.tr("This tab is using your camera or microphone"))
        addSubview(dot)
        return dot
    }()
    private var showsCaptureDot = false
    /// `cra://debug?recordingDot`: the dot shows, and where it and the favicon are in the row.
    /// `cra://debug?fadedRows`: the icon and the title are drawn faded (UnloadedTabFade).
    var drawsFaded: Bool { favicon.shownOpacity < 1 && (titleLabel.textColor?.alphaComponent ?? 1) < colors.textPrimary.alphaComponent }

    var recordingDotReadout: String {
        guard showsCaptureDot else { return "dot=0 icon=\(Int(favicon.frame.minX))" }
        let pulsing = captureDot.layer?.animation(forKey: "pulse") != nil
        return "dot=1 x=\(Int(captureDot.frame.minX)) w=\(Int(captureDot.frame.width)) icon=\(Int(favicon.frame.minX)) pulse=\(pulsing ? 1 : 0)"
    }

    /// Arc's pulse: the red toward white and back, forever; still under Reduce Motion.
    private func syncCapturePulse() {
        guard let layer = captureDot.layer else { return }
        let pulse = showsCaptureDot && window != nil && !ReduceMotion.isOn
        guard pulse != (layer.animation(forKey: "pulse") != nil) else { return }
        guard pulse else { layer.removeAnimation(forKey: "pulse"); return }
        let red = NSColor.systemRed
        let a = CABasicAnimation(keyPath: "backgroundColor")
        a.fromValue = red.cgColor
        a.toValue = (red.blended(withFraction: CGFloat(RecordingDot.pulseWhite), of: .white) ?? red).cgColor
        a.duration = RecordingDot.pulseHalfPeriod
        a.autoreverses = true
        a.repeatAsAmbient()
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(a, forKey: "pulse")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if showsCaptureDot { syncCapturePulse() }
    }
    /// Arc 1.171: a playing or muted tab shows a speaker between the favicon and the title (17.5 pt
    /// wide, 8 pt before the title, in the glyph tone); clicking it mutes or unmutes the tab
    /// (31 Oct 2026, issue #28).
    private let soundControl = TabRowSoundButton<SidebarGlyphButton>()
    private static let soundSymbol = "speaker.wave.3"
    private static let soundGlyphWidth: CGFloat = 17.5
    private lazy var peekBadge = SidebarFaviconView()

    /// For cra://debug?rowControls: the row's trailing controls left to right, with their x (#944).
    var debugTrailing: String {
        var names: [(NSView, String)] = [(peekBadge, "peek"), (closeButton, "close"), (unreadDot, "unread"),
                                         (agentFace, "agent"), (shareInsteadButton, "share")]
        if let sound = soundControl.view { names.append((sound, "sound")) }
        let shown = names.filter { $0.0.superview != nil && !$0.0.isHidden }.sorted { $0.0.frame.minX < $1.0.frame.minX }
        return shown.isEmpty ? "none" : shown.map { "\($0.1)@\(Int($0.0.frame.minX))" }.joined(separator: " ")
    }
    private lazy var agentFace = AgentFaceView()
    /// Mark in the sidebar ▸ Glow around the row (Discussion #1227), or ▸ Tinted row (#1123), there while it shows.
    private var agentGlow: AgentRowGlowLayer?
    private var agentTint: AgentTintLayer?

    private func syncAgentMark(_ mark: MCPAgentPresence.SidebarMark) {
        if mark == .glow, agentGlow == nil {
            // Under the row's fill: the open row's white covers its middle, as in Toni's mockup.
            let glow = AgentRowGlowLayer()
            glow.zPosition = -2  // Below the ordinary selection fill and its optional glass.
            layer?.insertSublayer(glow, at: 0)
            agentGlow = glow
        }
        if mark == .tint, agentTint == nil {
            let tint = AgentTintLayer()
            layer?.insertSublayer(tint, at: 1)
            agentTint = tint
        }
        // Gone with their endless animations, not hidden with them running: most rows an agent worked in never see it again.
        if mark != .glow { agentGlow?.removeFromSuperlayer(); agentGlow = nil }
        if mark != .tint { agentTint?.removeFromSuperlayer(); agentTint = nil }
        if mark == .glow || mark == .tint { needsLayout = true }
    }

    /// Scenarios (cra://debug?rowAgentMark=<row>): what marks the row besides the face: "glow around=<0|1> r=… o=…
    /// pulse=<0|1>" (around: the glow's layer reaches past the row's fill on every side), "tint" or "none".
    var agentMarkReadout: String {
        if let g = agentGlow, !g.isHidden {
            let around = g.frame.contains(fillRect) && g.frame.width > fillRect.width && g.frame.height > fillRect.height
            return "glow around=\(around ? 1 : 0) " + g.readout.dropFirst("glow ".count)
        }
        if let t = agentTint, !t.isHidden { return "tint" }
        return "none"
    }
    private lazy var unreadDot: NSView = {
        let dot = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        return dot
    }()
    private lazy var closeButton: SidebarGlyphButton = {
        let b = SidebarGlyphButton(symbol: "xmark", size: Self.closeSize, iconSize: 13, help: "", colors: colors,
                                   hoverFade: .tabRowButton) {}
        b.setCloseMark(minus: false, help: "")
        b.alignCloseMarkWithFill()
        return b
    }()
    /// Arc's tab-row audio and close buttons draw 24 pt square fills (GitHub #139).
    private static let closeSize: CGFloat = 24
    /// Arc's "Share this tab instead", against the close button while a call can switch to the tab (TabSharing).
    private lazy var shareInsteadButton: SidebarGlyphButton = {
        SidebarGlyphButton(symbol: TabSharing.shareInsteadSymbol, size: Self.closeSize, iconSize: 12.5, weight: .semibold,
                           help: TabSharing.shareInsteadHelp, colors: colors, hoverFade: .tabRowButton) { [weak self] in
            guard let self, let m = self.model, let list = self.list else { return }
            list.actions.shareTabInstead(m.id)
        }
    }()
    private var closeKind: SidebarClose.Button?
    /// `cra://debug?rowCloses=`: the button at the row's end with the pointer put on the row for the moment of the
    /// readout: `minus "Close and Keep Pinned"`, `xmark "Archive this tab"` (SidebarClose, #139, #1445) or `none`.
    var closeReadout: String {
        let resting = isHovered
        isHovered = true
        defer { isHovered = resting }
        guard let kind = closeKind, closeButton.superview != nil, !closeButton.isHidden else { return "none" }
        return "\(closeButton.debugSymbol) \"\(kind.help)\""
    }

    private func rebuildAccessories() {
        guard let m = model, list != nil else { return }
        let id = m.id
        var shown: [NSView] = []
        if m.capturing != showsCaptureDot {
            showsCaptureDot = m.capturing
            captureDot.isHidden = !m.capturing
            needsLayout = true
        }
        if showsCaptureDot { syncCapturePulse() }
        if soundControl.sync(in: self, audible: m.audible, muted: m.muted, editing: m.editing, make: { [weak self] in
            SidebarGlyphButton(symbol: Self.soundSymbol, size: Self.closeSize, iconSize: 13,
                               help: L10n.tr("Mute Tab"), colors: self?.colors ?? SidebarColors(), hoverFade: .tabRowButton) { [weak self] in
                guard let self, let m = self.model, let list = self.list else { return }
                list.store.setMuted(m.id, !m.muted)
                list.actions.performAction("muteTab:\(m.id)")
            }
        }, configure: { button in
            button.colors = colors
            button.rowGlyph = true
            button.setSymbol(m.muted ? "speaker.slash" : Self.soundSymbol, iconSize: 13,
                             help: m.muted ? L10n.tr("Unmute Tab") : L10n.tr("Mute Tab"))
        }) {
            needsLayout = true
        }
        if m.agent && !isHovered && !m.editing {
            agentFace.show(fill: colors.textPrimary)
            shown.append(agentFace)
        }
        syncAgentMark(m.agentMark)
        // A tab with a Peek open keeps its badge on hover, as Arc's does: the × comes in after it, not in its place (#944).
        if let peek = m.peekIcon, !m.editing {
            peekBadge.show(peek, flip: false, colors: colors)
            shown.append(peekBadge)
        }
        if m.unread && !m.selected && !isHovered {
            unreadDot.layer?.backgroundColor = colors.textPrimary.withAlphaComponent(0.55).cgColor
            shown.append(unreadDot)
        }
        showsShareInsteadButton = TabSharing.showsShareInstead(hovered: isHovered, editing: m.editing,
                                                               canShareInstead: m.canShareInstead, shared: m.shared)
        if showsShareInsteadButton {
            shareInsteadButton.colors = colors
            shown.append(shareInsteadButton)
        }
        // Arc hides the button while the pointer is on the icon of a tab it can take back.
        if isHovered && !m.editing && !overIcon {
            // SidebarClose: a minus keeps the tab pinned (it unloads and goes back to its page), an
            // ✕ archives it. Either acts on this row only, picked tabs or not; ⌘W takes them all.
            let button = SidebarClose.tab(pinned: m.pinned, current: m.selected, navigatedAway: m.navigatedAway, peeked: m.peeked)
            if button != closeKind {
                closeKind = button
                closeButton.setCloseMark(minus: button.minus, help: button.help)
                closeButton.action = { [weak self] in
                    guard let self, let list = self.list else { return }
                    if button.minus {
                        self.bounce()
                        list.actions.closeTab(id)
                    } else {
                        list.actions.archiveTab(id)
                    }
                    list.ui.multiSelection.remove(id)
                }
            }
            closeButton.colors = colors
            shown.append(closeButton)
        }
        guard shown.map(ObjectIdentifier.init) != accessories.map(ObjectIdentifier.init) else { return }
        for v in accessories where !shown.contains(where: { $0 === v }) { v.isHidden = true }
        for v in shown {
            if v.superview == nil { addSubview(v) }
            v.isHidden = false
        }
        accessories = shown
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let m = model else { return }
        let h = bounds.height
        let lead = RecordingDot.leading(iconX: Double(CraMetrics.rowLeading + CGFloat(m.depth) * CraMetrics.indent), recording: showsCaptureDot)
        if let dx = lead.dotX {
            let d = CGFloat(RecordingDot.diameter)
            captureDot.frame = NSRect(x: CGFloat(dx), y: (h - d) / 2, width: d, height: d)
        }
        var x = CGFloat(lead.iconX)
        favicon.frame = NSRect(x: x, y: (h - CraMetrics.favicon) / 2, width: CraMetrics.favicon, height: CraMetrics.favicon)
        if let glow = agentGlow, !glow.isHidden { glow.place(around: fillRect, radius: fillCorner) }
        if let tint = agentTint, !tint.isHidden { tint.place(over: fillRect, radius: fillCorner) }
        if m.navigatedAway {
            // Arc: 4 pt, the slash, then the name 5 pt on (2 pt later than without it).
            x += CraMetrics.favicon + 4
            let s = SidebarSlashView.size
            slash.frame = NSRect(x: x, y: ((h - s.height) / 2).rounded(), width: s.width, height: s.height)
            x += s.width + 5
        } else {
            x += CraMetrics.favicon + CGFloat(SidebarRowLook.tabTitleGap)
        }
        if soundControl.isShown, let button = soundControl.view {
            let s = button.size
            button.frame = NSRect(x: x - (s.width - Self.soundGlyphWidth) / 2, y: (h - s.height) / 2, width: s.width, height: s.height)
            x += Self.soundGlyphWidth + 8
        }
        // A Peek keeps its badge and title clear of the close button even before that button shows.
        // Otherwise moving across its row makes the badge and title jump between two positions.
        let trailing: TabRowTrailing.Layout
        if let peekIndex = accessories.firstIndex(where: { $0 === peekBadge }) {
            let leading = accessories[..<peekIndex].map { TabRowTrailing.Control(width: $0.frame.width, slot: Self.closeSize) }
            trailing = TabRowTrailing.peekLayout(rowWidth: bounds.width, textX: x, leading: leading, peekWidth: peekBadge.frame.width,
                unreadWidth: accessories.contains(where: { $0 === unreadDot }) ? unreadDot.frame.width : nil,
                shareWidth: showsShareInsteadButton ? shareInsteadButton.frame.width : nil,
                closeWidth: accessories.contains(where: { $0 === closeButton }) ? closeButton.frame.width : nil,
                reservesShare: m.canShareInstead && !m.shared, closeSlot: Self.closeSize)
        } else {
            // The unread dot is centred where the close button shows on hover, which is also under a live folder's refresh button.
            trailing = TabRowTrailing.layout(rowWidth: bounds.width, textX: x, controls: accessories.map {
                TabRowTrailing.Control(width: $0.frame.width,
                                       slot: $0 === unreadDot || $0 === agentFace ? Self.closeSize : nil,
                                       gapAfter: $0 === shareInsteadButton ? 0 : TabRowTrailing.controlGap)
            })
        }
        for (v, vx) in zip(accessories, trailing.controlX) {
            let s = v.frame.size
            v.frame = NSRect(x: vx, y: (h - s.height) / 2, width: s.width, height: s.height)
        }
        let textWidth = trailing.textWidth
        let th = titleLabel.intrinsicContentSize.height
        // The row's own line comes and goes with the row's height (#1174); the icon's hover line keeps its fades.
        if !overIcon, model?.subtitle != nil {
            subtitleLabel.stringValue = shownSubtitle ?? ""
            subtitleLabel.isHidden = shownSubtitle == nil || renameField != nil
        }
        if shownSubtitle != nil {
            let sh = subtitleLabel.intrinsicContentSize.height
            let top = (h - th - sh) / 2
            titleLabel.frame = arcTitleFrame(NSRect(x: x - SidebarText.inset, y: top, width: textWidth + 2 * SidebarText.inset, height: th))
            subtitleLabel.frame = NSRect(x: x - SidebarText.inset, y: titleLabel.frame.maxY, width: textWidth + 2 * SidebarText.inset, height: sh)
        } else {
            titleLabel.frame = arcTitleFrame(NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: textWidth + 2 * SidebarText.inset, height: th))
        }
        if let f = renameField {
            let fh = f.intrinsicContentSize.height
            f.frame = NSRect(x: x - SidebarText.inset, y: (h - fh) / 2, width: max(0, bounds.width - 6 - x + SidebarText.inset), height: fh)
        }
        responsiveTitleX = x
        refreshResponsiveTitle()  // Responsive tab titles: the title's width is known only now.
        layoutFocusRing()
        sharedRing?.frame = fillRect
        containerBar?.frame = containerBarRect
        refreshRegion()
    }

    // Responsive tab titles: where the name starts, from the last layout.
    private var responsiveTitleX: CGFloat = 0
    private var responsiveTitle = ResponsiveTitleRow()

    func forgetResponsiveTitleIfUsed() {
        responsiveTitle.forget(self)
    }

    /// Responsive tab titles: the controls the row shows at rest, which the title's width leaves room for. On hover the
    /// close button takes the slot the unread dot or the agent face sits in, and "Share this tab instead" comes with
    /// it, so the resting set is the one the title is written for (TabRowTrailing.restingControls).
    private var restingTrailingControls: [TabRowTrailing.Control] {
        guard let m = model, !m.editing else { return [] }
        return TabRowTrailing.restingControls(agentFace: m.agent ? agentFace.frame.width : nil,
                                              peekBadge: m.peekIcon != nil ? peekBadge.frame.width : nil,
                                              unreadDot: m.unread && !m.selected ? unreadDot.frame.width : nil,
                                              slot: Self.closeSize)
    }

    /// Responsive tab titles: the model's shorter title when the page's title does not fit the row
    /// (ResponsiveTitles). With the switch off or no model, a tab with a name of its own, and a row in rename keep their
    /// title (TabRowModel.responsiveTitle). The width is the resting one, from the row's own bounds and the controls it
    /// shows at rest: a hover never swaps the title, and a row under the pointer follows a resize.
    private func refreshResponsiveTitle() {
        guard let m = model, let font = titleLabel.font else { return }
        responsiveTitle.refresh(enabled: m.responsiveTitle, title: m.title, page: m.page, font: font, row: self,
                                width: {
                                    if m.peekIcon != nil, !m.editing {
                                        let leading: [TabRowTrailing.Control] = m.agent ? [.init(width: agentFace.frame.width, slot: Self.closeSize)] : []
                                        return TabRowTrailing.peekLayout(rowWidth: bounds.width, textX: responsiveTitleX,
                                            leading: leading, peekWidth: peekBadge.frame.width,
                                            unreadWidth: m.unread && !m.selected ? unreadDot.frame.width : nil,
                                            shareWidth: nil, closeWidth: nil, reservesShare: m.canShareInstead && !m.shared,
                                            closeSlot: Self.closeSize).textWidth
                                    }
                                    return TabRowTrailing.layout(rowWidth: bounds.width, textX: responsiveTitleX,
                                                                 controls: restingTrailingControls).textWidth
                                },
                                apply: { [weak self] text in
                                    guard let self, titleLabel.stringValue != text else { return }
                                    titleLabel.stringValue = text
                                })
    }

    /// `cra://debug?responsiveTitleRow=<label>&row=<part of its address>`: the row's responsive title, whether the
    /// pointer is on it, how many trailing controls its resting width leaves room for, and the width ResponsiveTitles
    /// last measured it for. A row under the pointer takes that width from its own bounds, so a drag of the sidebar's
    /// edge changes it; it used to keep the width it had when the pointer came onto it.
    var responsiveTitleReadout: String {
        let width = ResponsiveTitles.sharedIfInitialized?.measuredWidth(of: self)
        return "hovered=\(isHovered ? 1 : 0) controls=\(restingTrailingControls.count) "
            + "width=\(width.map { String(Int($0.rounded())) } ?? "-") shown='\(titleLabel.stringValue)'"
    }

    // MARK: Rename

    private func beginRename(_ text: String) {
        let f = NSTextField(string: text)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: CraMetrics.titleSize)
        f.textColor = colors.textPrimary
        f.delegate = self
        f.cell?.isScrollable = true
        renameField = f
        addSubview(f)
        titleLabel.isHidden = true
        subtitleLabel.isHidden = true
        needsLayout = true
        DispatchQueue.main.async { [weak self, weak f] in
            guard let f, let w = self?.window else { return }
            // The sidebar sliding out at the edge is a panel that becomes key only when a click needs
            // it, and a click on a row doesn't: the field showed selected while keys went to the page (#424).
            w.makeKey()
            // A rename the person started takes the keys from an overlay drawn in the window (the command bar filling
            // a split's empty pane), as a click in the field would.
            w.makeFirstResponderTakingKeys(f)
            self?.themeRenameEditor(f)
        }
    }

    private func endRename() {
        guard let f = renameField else { return }
        renameField = nil
        f.delegate = nil
        restoreRenameEditor(f)
        if let w = window, let editor = f.currentEditor(), w.firstResponder === editor { w.makeFirstResponder(nil) }
        f.removeFromSuperview()
        titleLabel.isHidden = false
        refreshSubtitle()
    }

    private func commitRename() {
        guard let m = model, let list, list.ui.renamingID == m.id, let f = renameField else { return }
        let typed = f.stringValue
        list.store.rename(m.id, to: typed)
        list.ui.renamingID = nil
        // Whether typed keys reached the field (#424), without the name itself.
        CraLog.note(typed == m.renameText ? "sidebar rename: name unchanged" : "sidebar rename: new name, \(typed.count) characters")
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { list?.ui.renamingID = nil; return true }
        if sel == #selector(NSResponder.insertNewline(_:)) { commitRename(); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitRename() }

    // MARK: Events

    override func dragItemID(at point: NSPoint) -> UUID? { model?.editing == true ? nil : model?.id }

    /// Arc switches tabs on the press (SidebarRowPress.selectsOnPress): a plain single press on the
    /// row, not on a pinned tab's icon away from home (that one goes back or separates on release).
    override func pressDown(_ event: NSEvent, at point: NSPoint) -> Bool {
        guard let m = model, let list, !m.editing, !m.opensInToday,
              SidebarRowPress.selectsOnPress(pressRow, clickCount: event.clickCount,
                                             modified: !event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty,
                                             inPicks: list.closeGroup(for: m.id).count > 1,
                                             outsideShownSplit: list.outsideShownSplit(m.id)),
              !(canReset && iconRegion.contains(point)) else { return false }
        list.ui.iconWentBack = nil
        list.ui.tabBeforePress = list.store.selectedTabID(window: list.ui.windowID)
        list.clickTab(m.id, event: event)
        return true
    }

    override func click(_ event: NSEvent, at point: NSPoint) {
        guard let m = model, let list else { return }
        // A click on the row (not the field) ends a rename, so it can never get stuck.
        if m.editing { commitRename() }

        // A saved-page click must not reset the pin's page or turn a second click into Rename.
        if m.opensInToday, event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty {
            list.ui.iconWentBack = nil
            list.clickTab(m.id, event: event)
            return
        }

        // Arc: the favicon of a pinned tab away from its page takes it back there and opens it;
        // with ⌘ the page moves out to a new Today tab first (GitHub #139). A double-click there
        // goes back once and doesn't rename the tab now at home (#345).
        let action = PinnedIconClick.action(clickCount: event.clickCount, onIcon: iconRegion.contains(point),
                                            navigatedAway: m.navigatedAway && !m.editing,
                                            command: event.modifierFlags.contains(.command), previousWentBack: list.ui.iconWentBack == m.id)
        list.ui.iconWentBack = action.wentBack ? m.id : nil
        switch action {
        case .separateFromPinnedTab:
            setOverIcon(false)
            list.actions.separatePinnedTab(m.id)
        case .backToPinnedPage:
            setOverIcon(false)
            CraLog.note("pinned icon: back to pinned URL")
            list.actions.resetPinnedTab(m.id)
            list.ui.clearPicks(anchor: m.id)
            list.store.selectTab(m.id, window: list.ui.windowID)
        case .nothing:
            CraLog.note("pinned icon: a double-click's second press stays home")
        case .row:
            list.clickTab(m.id, event: event)
        }
    }

    override func contextMenu(at point: NSPoint) -> NSMenu? {
        guard let m = model, let list else { return nil }
        TabHoverCardController.shared.cancel(self)
        return SidebarMenus.tab(m, list: list)
    }

    override func tooltipTarget(at point: NSPoint) -> (any ArcTooltipTarget)? { self }

    /// cra://debug?groupColors=: the title and the tone its label draws in.
    var debugTitleTone: (title: String, tone: NSColor?)? { model.map { ($0.title, titleLabel.textColor) } }

    // ArcTooltipTarget: the title by the pointer, and on the window's rename-hint tab "Double-click to rename" under it,
    // hover after hover (Arc's renameHintItemID, TabTooltip; #944). Tab tips always wait their delay.
    var text: String { model.map { $0.editing ? "" : $0.title } ?? "" }
    var keys: [String] { [] }
    var followsCursor: Bool { true }
    var alwaysWaits: Bool { true }
    var idleDelay: TimeInterval { TabTooltip.delay }
    private var renameHint: (shows: Bool, hintItem: UUID?)? {
        guard let m = model, let ui = list?.ui else { return nil }
        return TabTooltip.renameHint(for: m.id, renamed: m.customTitle != false, windowHintItem: ui.renameHintItemID)
    }
    var subtitle: String? { renameHint?.shows == true ? TabTooltip.renameHintText : nil }
    var optionText: String? { nil }
    var onShow: (() -> Void)? {
        { [weak self] in
            guard let self, let hint = self.renameHint else { return }
            self.list?.ui.renameHintItemID = hint.hintItem
        }
    }
    var screenFrame: NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }
    var hostWindow: NSWindow? { window }
}

// MARK: - Folder row

struct FolderRowModel: Equatable {
    var id: UUID
    var depth: Int
    var title: String
    var renameText: String
    var editing: Bool
    var expanded: Bool
    /// Closed with tabs kept in sight under it (FolderPeek): Arc draws three dots in the glyph.
    var peeked: Bool
    var live: Bool
    /// A ⌘-click group (LinkGroupFolder): Dia's ✕ under the pointer closes its tabs (Discussion #1104).
    var linkGroup = false
    /// In Today, where on cards the pointer shows a group's ✕, as Dia's groups there show it.
    var belowLine = false
    var tint: NSColor
    var fill: NSColor
    var back: NSColor
    var tabCount: Int
    var liveBusy: Bool
    /// The warning button after a failed refresh or while single sign-on hides some of the folder.
    var liveWarning: LiveFolderWarning?
    var liveHelp: String
    var liveIcon: NSImage? = nil
    /// Change Icon…'s pick as drawn (FolderIconLook): Arc's glyph, an SF Symbol, or under More folder icons an emoji.
    var symbol: FolderIconPick? = nil
    /// Under More folder icons, the pick in the glyph's place instead of on its front (FolderIconLook).
    var replacesFolder = false
    /// Settings ▸ Tabs ▸ "Open folders on cards": Dia's header (TabGroupCards.header).
    var cards = false
    /// On cards: the color of its card, name and chevron (GroupColor.drawn). Neutral with cards off.
    var color = GroupColor.neutral
    /// What shows before the name (GroupIcon): Arc's glyph for `.folder`, for a live folder and with cards off; else `iconImage`, the picked icon or a tab's, flipped to suit the fill as a tab's is (`iconFlip`), or an
    /// empty slot.
    var icon = GroupIcon.folder
    var iconImage: NSImage? = nil
    var iconFlip = false
    /// Picked with ⌘/⇧-click (#1972): Arc's pick fill (SidebarRowPicks.fill), as on a picked tab.
    var picked = false
    /// Below 1, the glyph (or icon) and the name are drawn faded: every tab in it is unloaded (UnloadedTabFade, #2233).
    var fade: Double = 1
}

final class FolderRowView: SidebarRowView, NSTextFieldDelegate {
    private(set) var model: FolderRowModel?
    private let glyph = FolderGlyphView(frame: NSRect(x: 0, y: 0, width: CraMetrics.favicon, height: 20))
    private let titleLabel = NSTextField.sidebarLabel(size: CraMetrics.titleSize, weight: .medium)
    private var renameField: NSTextField?
    private var accessory: NSView?
    private var header = TabGroupCards.header(.folder, expanded: false, cards: false)
    private var group = TabGroupCards.Group.folder
    /// Arc's − "Close This Folder" shows under the pointer (TabGroupCards.closesTabsInSight, #1493).
    private var closesInSight = false
    /// On cards, a group's icon in the glyph's place (GroupIcon), made when a group first shows one.
    private var favicon: SidebarFaviconView?
    /// The name's weight as drawn: Arc's medium, or Dia's semibold on cards.
    private var semibold = false
    private var chevron: GroupChevronView?

    override var fillCorner: CGFloat { CraMetrics.tabFillCorner }

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        addSubview(glyph)
        addSubview(titleLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    override var resizesInPlace: Bool { renameField == nil }
    override func resizeText() {
        titleLabel.font = .systemFont(ofSize: CraMetrics.titleSize, weight: semibold ? .semibold : .medium)
    }

    /// Open or closed, as Arc's folder row reads (#1084), with the action that turns it the other way: Expand on a
    /// closed folder, Collapse on an open one.
    private func refreshAccessibilityState(_ m: FolderRowModel) {
        setAccessibilityExpanded(m.expanded)
        let action = SidebarRowAccessibility.folderAction(expanded: m.expanded)
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: action.title) { [weak self] in
            guard let self, let id = self.model?.id, let list = self.list else { return false }
            list.store.setExpanded(id, action.opens, window: list.ui.windowID)
            return true
        }])
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ m: FolderRowModel, motion: SidebarRowMotion? = nil) {
        guard m != model else { return }
        // The same folder opening or closing turns its glyph; a row taking another folder doesn't.
        let toggled = model.map { $0.id == m.id && $0.expanded != m.expanded } ?? false
        model = m
        if toggled, m.expanded { FolderPreviewController.shared.folderDidExpand(m.id) }
        group = m.live ? .liveFolder : m.linkGroup ? .linkGroup : .folder
        header = TabGroupCards.header(group, expanded: m.expanded, cards: m.cards, belowLine: m.belowLine)
        let emblem: FolderEmblem? = m.live
            ? m.liveIcon.map { FolderEmblem(image: $0, coloring: .template) }
            : m.symbol.flatMap { pick in
                pick.image.map { FolderEmblem(image: $0, coloring: pick.coloring, replacesFolder: m.replacesFolder) }
            }
        glyph.show(expanded: m.expanded, peeked: m.peeked && header.peekDots, emblem: emblem,
                   tint: m.tint, fillColor: m.fill, backColor: m.back, motion: toggled ? motion : nil)
        showIcon(m)
        // Its tabs all unloaded, the folder fades as they do (#2233). The subviews', not the row's alpha: a drag sets that.
        glyph.alphaValue = m.fade
        favicon?.alphaValue = m.fade
        titleLabel.stringValue = m.title
        let tone = m.color.titleColor(dark: colors.isDark)
        titleLabel.textColor = (tone ?? colors.textPrimary).multipliedAlpha(m.fade)
        if header.semibold != semibold {
            semibold = header.semibold
            titleLabel.font = .systemFont(ofSize: CraMetrics.titleSize, weight: semibold ? .semibold : .medium)
        }
        chevron = GroupChevronView.update(chevron, header.chevron, in: self, tone: tone ?? colors.textTertiary)
        setAccessibilityLabel(m.title)
        refreshAccessibilityState(m)
        if m.editing != (renameField != nil) { m.editing ? beginRename(m.renameText) : endRename() }
        rebuildAccessory()
        refreshBackground()
    }

    override func setColors(_ c: SidebarColors) {
        guard c != colors else { return }
        super.setColors(c)
        if let m = model { model = nil; apply(m) }
    }

    /// On cards a group in Today or Pinned shows a site's logo or the icon picked for it, not the folder glyph; a live
    /// folder keeps the glyph (GroupIcon).
    private func showIcon(_ m: FolderRowModel) {
        glyph.isHidden = m.icon != .folder
        guard m.icon != .folder else {
            favicon?.removeFromSuperview()
            favicon = nil
            return
        }
        let v = favicon ?? SidebarFaviconView()
        v.showGroup(m.icon, picture: m.iconImage, flip: m.iconFlip, colors: colors)
        if v.superview !== self { addSubview(v) }
        favicon = v
        needsLayout = true
    }

    override var fillLeading: CGFloat { CGFloat(model?.depth ?? 0) * CraMetrics.indent }
    /// `cra://debug?fadedFolders`: the glyph (or icon) and the name are drawn faded (UnloadedTabFade, #2233).
    var drawsFaded: Bool {
        guard let m = model else { return false }
        let whole = m.color.titleColor(dark: colors.isDark) ?? colors.textPrimary
        return (favicon ?? glyph).alphaValue < 1 && (titleLabel.textColor?.alphaComponent ?? 1) < whole.alphaComponent
    }
    var iconRect: NSRect { favicon?.frame ?? glyph.frame }
    var debugTurnAnimation: CAAnimation? { glyph.debugTurnAnimation }
    override func baseFill() -> NSColor {
        if model?.picked == true { return colors.pickedFill }
        return isHovered ? colors.hoverFill : .clear
    }
    override var previewFolderID: UUID? {
        guard let m = model, !m.expanded, !m.editing, m.tabCount > 0 else { return nil }
        return m.id
    }

    /// On cards every open folder and group around the row is a card, so it lies on one card per level of depth. While
    /// the name is renamed the pointer gives no box; a group with a color keeps the one it draws at rest.
    override func boxLevel() -> Int? {
        guard let m = model, header.showsBox(color: m.color, hovered: isHovered && !m.editing) else { return nil }
        return m.depth
    }

    override var boxColor: GroupColor { model?.color ?? .neutral }
    override var boxDepth: Int { model?.depth ?? 0 }

    override func hoverChanged() {
        super.hoverChanged()
        rebuildAccessory()
    }

    /// A live folder's refresh button (spinner while it runs, warning after a failure);
    /// a ⌘-click group's ✕ on hover, Tidy's, which closes its tabs (Discussion #1104);
    /// Arc's − on a closed folder that keeps tabs in sight (#1493); a closed folder's tab count on hover, which Dia's
    /// header doesn't have.
    private func rebuildAccessory() {
        accessory?.removeFromSuperview()
        accessory = nil
        closesInSight = false
        guard let m = model, let list else { return }
        let id = m.id
        let hover = isHovered && !m.editing
        if m.live {
            if m.liveBusy {
                // A spinner fills its frame: the glyph's size, centred where the refresh button sits.
                let slot = NSView(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
                let p = NSProgressIndicator(frame: NSRect(x: 7, y: 7, width: 12, height: 12))
                p.style = .spinning
                p.controlSize = .mini
                p.isIndeterminate = true
                p.startAnimation(nil)
                slot.addSubview(p)
                accessory = slot
            } else if let warning = m.liveWarning {
                // Arc keeps the warning on hover too ("Sign back in to GitHub.", or a key for "Login with
                // SSO to unlock this folder"): a click signs in, or tries again.
                let signIn = warning.signInURL
                accessory = SidebarGlyphButton(symbol: warning.symbol, size: 26, iconSize: 13, weight: .regular,
                                               help: warning.help, colors: colors) { [weak list] in
                    if let signIn { list?.actions.openURL(signIn) } else { LiveFolderManager.shared.refresh(id) }
                }
            } else if hover {
                accessory = SidebarGlyphButton(symbol: "arrow.clockwise", size: 26, iconSize: 12, help: m.liveHelp, colors: colors) {
                    LiveFolderManager.shared.refresh(id)
                }
            }
        } else if hover && header.close {
            accessory = closeButton(id, removes: m.cards && !m.linkGroup, list: list)
        } else if hover && TabGroupCards.closesTabsInSight(group, expanded: m.expanded, cards: m.cards, inSight: m.peeked) {
            accessory = closeInSightButton(id, list: list)
            closesInSight = true
        } else if hover && !m.expanded && header.countOnHover {
            let l = NSTextField.sidebarLabel(size: 11, weight: .medium)
            l.stringValue = "\(m.tabCount)"
            l.textColor = colors.textTertiary
            l.sizeToFit()
            accessory = l
        }
        _ = list
        if let a = accessory { addSubview(a) }
        needsLayout = true
    }

    /// Tidy's ✕ (GroupHeaderRowView): the group's tabs close as the ✕ on each would close it, so they go to the archive
    /// and the group goes with its last link (LinkGroupFolder); ⇧⌘T and ⌘Z bring it back with them
    /// (SpaceListView.closeTabGroup). A pinned tab or a favorite its links came from isn't in the group and stays. On
    /// cards a group a person made stays when its tabs go, so its ✕ (`removes`) archives every tab of the group and
    /// removes it, as Close in its menu does, its pages asked first as for ⌘W (#944), and one ⇧⌘T brings it back whole
    /// (deleteFolder, TabGroupEdits.closesWhole).
    private func closeButton(_ id: UUID, removes: Bool, list: SpaceListView) -> SidebarGlyphButton {
        let close = SidebarGlyphButton(symbol: "xmark", size: 26, iconSize: 13, help: "", colors: colors) { [weak list] in
            guard let list else { return }
            if removes { list.actions.closeGroup(id, true) } else { list.closeTabGroup(id) }
        }
        close.setCloseMark(minus: false, help: L10n.tr("Close tab group"))
        return close
    }

    /// Arc's − on a closed folder, "Close This Folder" (#1493): a tab's 24 pt close button with its − mark, in the place a
    /// tab's − takes; the tabs the folder keeps in sight close as each one's − would (SpaceListView.closeTabsInSight).
    private func closeInSightButton(_ id: UUID, list: SpaceListView) -> SidebarGlyphButton {
        let close = SidebarGlyphButton(symbol: "minus", size: 24, iconSize: 13, help: "", colors: colors) { [weak list] in
            list?.closeTabsInSight(of: id)
        }
        close.setCloseMark(minus: true, help: L10n.tr("Close This Folder"))
        return close
    }

    /// cra://debug?pressGroupClose=: the ✕ (or Arc's −, #1493) under the pointer pressed, as a click on it does. False when
    /// the row has none.
    func debugPressClose() -> Bool {
        let resting = isHovered
        isHovered = true
        let button = accessory as? SidebarGlyphButton
        let pressed = (header.close || closesInSight) && button != nil
        if pressed { button?.action() }
        isHovered = resting
        return pressed
    }

    override func layout() {
        super.layout()
        guard let m = model else { return }
        let h = bounds.height
        var x = CraMetrics.rowLeading + CGFloat(m.depth) * CraMetrics.indent
        glyph.frame = NSRect(x: x, y: (h - 20) / 2, width: CraMetrics.favicon, height: 20)
        // Where a tab's favicon sits in its row.
        favicon?.frame = NSRect(x: x, y: (h - CraMetrics.favicon) / 2, width: CraMetrics.favicon, height: CraMetrics.favicon)
        x += CraMetrics.favicon + 11
        var right = bounds.width
        if let a = accessory {
            let s = a.frame.size
            // A live folder's button, a ⌘-click group's ✕ and Arc's − (#1493, 24 pt as a tab's) are centred over its
            // tabs' unread dots and close buttons (17 pt in).
            right -= (m.live || header.close ? 4 : closesInSight ? 5 : 8) + s.width
            a.frame = NSRect(x: right, y: (h - s.height) / 2, width: s.width, height: s.height)
            right -= 11
        }
        let th = titleLabel.intrinsicContentSize.height
        titleLabel.frame = NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: max(0, right - 8 - 11 - x) + 2 * SidebarText.inset, height: th)
        if let c = chevron {
            c.place(after: titleLabel, x: x, room: max(0, right - 8 - 11 - x), height: h)
            c.isHidden = renameField != nil
        }
        if let f = renameField {
            let fh = f.intrinsicContentSize.height
            f.frame = NSRect(x: x - SidebarText.inset, y: (h - fh) / 2, width: max(0, bounds.width - 8 - x + SidebarText.inset), height: fh)
        }
    }

    private func beginRename(_ text: String) {
        let f = NSTextField(string: text)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: CraMetrics.titleSize, weight: semibold ? .semibold : .medium)
        f.textColor = colors.textPrimary
        f.delegate = self
        f.cell?.isScrollable = true
        renameField = f
        addSubview(f)
        titleLabel.isHidden = true
        needsLayout = true
        DispatchQueue.main.async { [weak self, weak f] in
            guard let f, let w = self?.window else { return }
            // The sidebar sliding out at the edge is a panel that becomes key only when a click needs
            // it, and a click on a row doesn't: the field showed selected while keys went to the page (#424).
            w.makeKey()
            // A rename the person started takes the keys from an overlay drawn in the window (the command bar filling
            // a split's empty pane), as a click in the field would.
            w.makeFirstResponderTakingKeys(f)
            self?.themeRenameEditor(f)
        }
    }

    private func endRename() {
        guard let f = renameField else { return }
        renameField = nil
        f.delegate = nil
        restoreRenameEditor(f)
        if let w = window, let editor = f.currentEditor(), w.firstResponder === editor { w.makeFirstResponder(nil) }
        f.removeFromSuperview()
        titleLabel.isHidden = false
    }

    private func commitRename() {
        guard let m = model, let list, list.ui.renamingID == m.id, let f = renameField else { return }
        // A name typed away leaves Folder, Group on cards (TabGroupEdits.containerName).
        list.store.rename(m.id, to: f.stringValue.isEmpty ? TabGroupEdits.containerName(cards: m.cards) : f.stringValue)
        list.ui.renamingID = nil
        // A count, not the name: cra.log keeps no names.
        CraLog.note(f.stringValue == m.renameText ? "folder rename: name unchanged" : "folder rename: new name, \(f.stringValue.count) characters")
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { list?.ui.renamingID = nil; return true }
        if sel == #selector(NSResponder.insertNewline(_:)) { commitRename(); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitRename() }

    override func dragItemID(at point: NSPoint) -> UUID? { model?.editing == true ? nil : model?.id }

    // A click opens or closes the folder at once. A double-click on the name renames it and puts the
    // folder back as the first click found it (ToggleRowClick); on the glyph every click toggles,
    // however fast they come (0.1.18 dropped a whole-row double-click rename: fast open/close clicks
    // started renames). Dia's chevron is the glyph's too: every click on it toggles, and none renames.
    override func click(_ event: NSEvent, at point: NSPoint) {
        guard let m = model, let list else { return }
        if m.editing {
            commitRename()
            list.store.setExpanded(m.id, FolderPeek.clickOpens(expanded: m.expanded), window: list.ui.windowID)
            return
        }
        // ⌘ and ⇧ pick the folder with tabs and other folders, as in Arc; it stays open or closed (#1972).
        if !m.live, let range = SidebarRowPicks.picks(command: event.modifierFlags.contains(.command), shift: event.modifierFlags.contains(.shift)) {
            toggledAt = nil
            list.ui.pick(m.id, range: range, in: list.store)
            return
        }
        // The pair's first click toggled this folder only if it came within the double-click interval.
        let firstToggled = toggledAt.map { event.timestamp - $0 <= NSEvent.doubleClickInterval } ?? false
        // Only a quick pair on the name renames (#1087): two slower clicks open and close the folder.
        let sincePrevious = lastClickAt.map { event.timestamp - $0 }
        lastClickAt = event.timestamp
        let onName = point.x >= glyph.frame.maxX && chevron?.takes(point) != true
        switch ToggleRowClick.action(clickCount: event.clickCount, onName: onName, firstClickToggled: firstToggled,
                                     sincePreviousClick: sincePrevious,
                                     renameWindow: ToggleRowClick.renameWindow(system: NSEvent.doubleClickInterval)) {
        case .toggle:
            // The store's state, not the row's: two quick clicks can both come before the row redraws.
            list.store.setExpanded(m.id, FolderPeek.clickOpens(expanded: list.store.isExpanded(m.id, window: list.ui.windowID)), window: list.ui.windowID)
            toggledAt = event.timestamp
        case .rename(let undoToggle):
            toggledAt = nil
            let open = list.store.isExpanded(m.id, window: list.ui.windowID)
            if undoToggle { list.store.setExpanded(m.id, !open, window: list.ui.windowID) }
            CraLog.note("folder double-click: rename\(undoToggle ? ", put back \(open ? "closed" : "open")" : "")")
            list.ui.renamingID = m.id
        }
    }

    /// When this row's last click opened or closed the folder, for a double-click's second click to
    /// put it back.
    private var toggledAt: TimeInterval?
    /// When this row was last clicked, to time a double-click on the name (#1087).
    private var lastClickAt: TimeInterval?

    /// cra://debug?groupHeaders=: this header as drawn (GroupChevronView.readout), its tab count and button read from
    /// the row with the pointer put on it for the moment of the readout.
    var debugHeader: String? {
        guard let m = model else { return nil }
        let resting = isHovered
        isHovered = true
        let count = accessory is NSTextField
        let hover = (drawsBox ? ["box"] : []) + ((accessory as? SidebarGlyphButton).map { [$0.debugSymbol] } ?? [])
        isHovered = resting
        return GroupChevronView.readout(m.title, dia: header.chevron != nil, icon: favicon ?? glyph, label: titleLabel,
                                        chevron: chevron, row: self, count: count, hover: hover)
    }

    /// cra://debug?groupNamesAfterHover= (#1479): the name's width back after the pointer came and went.
    var debugNameAfterHover: String? { model.map { GroupNameHoverReadout.line($0.title, row: self, label: titleLabel) } }

    /// cra://debug?folderGlyphs=: "<title>=folder|inside:<pick>|replaced:<pick>", the folder glyph as drawn and the pick it
    /// draws (FolderIconLook), or "<title>=none" while a group's icon on cards takes its place.
    var debugGlyph: String? {
        guard let m = model else { return nil }
        guard glyph.superview === self, !glyph.isHidden else { return "\(m.title)=none" }
        let drawn = glyph.debugEmblem
        return "\(m.title)=\(drawn)" + (drawn == "folder" ? "" : ":" + (m.symbol?.pickerID ?? "?"))
    }

    /// cra://debug?groupIcons=: the icon as drawn (GroupIconReadout).
    var debugIcon: String? {
        guard let m = model else { return nil }
        return GroupIconReadout.line(m.title, group: m.id, glyph: glyph, favicon: favicon, row: self, list: list)
    }

    override func contextMenu(at point: NSPoint) -> NSMenu? {
        guard let m = model, let list, let item = list.store.item(m.id) else { return nil }
        // One of several picks: the menu for all of them, as on a picked tab (#1972).
        if list.closeGroup(for: m.id).count > 1 { return SidebarMenus.picked(list.ui.group(for: m.id, in: list.store), clicked: m.id, list: list) }
        return item.isLiveFolder ? SidebarMenus.liveFolder(item, list: list) : SidebarMenus.folder(item, list: list)
    }

    /// cra://debug?groupColors=: the name, the tone its label draws in, its chevron's, the fill of the box the pointer
    /// gives a closed folder and the fill of the one it draws at rest, read from the row with the pointer put on it and
    /// taken away for the moment of the readout.
    var debugTones: (title: String, name: NSColor?, chevron: NSColor?, box: NSColor?, rest: NSColor?)? {
        guard let m = model else { return nil }
        let resting = isHovered
        isHovered = false
        let rest = debugBoxFill
        isHovered = true
        let box = debugBoxFill
        isHovered = resting
        return (m.title, titleLabel.textColor, chevron?.debugTone, box, rest)
    }
}

// MARK: - Split row

struct SplitRowModel: Equatable {
    struct Cell: Equatable {
        var id: UUID
        var title: String
        var icon: NSImage?
        var flipIcon: Bool
        /// Below 1, the pane's icon and title are drawn faded: its page isn't loaded (UnloadedTabFade, #2549).
        var fade: Double = 1
    }
    var id: UUID
    var depth: Int
    var today: Bool
    /// The name given with Rename…; the row shows it in place of the panes.
    var title: String?
    var renameText: String
    var editing: Bool
    var selected: Bool
    /// Filled as the open row; not while the ⌘T bar's New Tab row stands in for it.
    var highlighted: Bool
    var glassOpacity: CGFloat?
    var focusRing: Bool
    var cells: [Cell]
    /// Arc's Change Icon… on a split (#600): its emoji or glyph, shown where the pane count goes.
    var icon: NSImage? = nil
    /// Below 1, a renamed split's icon (or count) and name are drawn faded: none of its pages is loaded (#2549).
    var fade: Double = 1

    /// Arc's customInfo layout for a renamed split, or one with an icon: the pane count (or the
    /// icon) and the name, "N Tabs" when it has none, one row.
    var named: Bool { title != nil || editing || icon != nil }
    var shownTitle: String { title ?? L10n.plural("%lld Tabs", cells.count) }
}

/// Arc's split cell (SplitViewCellView): the panes side by side, hairlines between them, each
/// pane a pill while the split is open. Its close buttons follow SidebarClose.split: one at the
/// row's end for a pinned split or a Today split in the background, one in every pane of an
/// open Today split (GitHub #139). A renamed split shows its name instead of the panes.
final class SplitRowView: SidebarRowView, NSTextFieldDelegate, ArcTooltipTarget {
    private(set) var model: SplitRowModel?
    private(set) var cells: [SplitCellView] = []
    private var separators: [NSView] = []

    /// cra://debug?splitLine= (#1817): "row=<h> line=<y>+<h> icon=<y>+<h>", in the row's points from its bottom.
    var debugSplitLine: String {
        func f(_ v: Double) -> String { String(format: "%g", v) }
        let line = separators.first { !$0.isHidden }.map { "\(f($0.frame.minY))+\(f($0.frame.height))" } ?? "none"
        let icon = cells.first.map { c -> String in
            let r = c.convert(c.debugFaviconFrame, to: self)
            return "\(f(r.minY))+\(f(r.height))"
        } ?? "none"
        return "row=\(f(bounds.height)) line=\(line) icon=\(icon)"
    }
    private var focusRing: FocusRingLayer?
    private let countBadge = SplitCountBadgeView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField.sidebarLabel(size: CraMetrics.titleSize)
    private var renameField: NSTextField?
    private lazy var closeButton: SidebarGlyphButton = {
        let b = SidebarGlyphButton(symbol: "xmark", size: SplitRowMetrics.button, iconSize: 13, help: "", colors: colors,
                                   hoverFade: .tabRowButton) {}
        b.setCloseMark(minus: false, help: "")
        b.alignCloseMarkWithFill()
        b.isHidden = true
        addSubview(b)
        return b
    }()
    private var shownButtons: SidebarClose.SplitButtons?

    override var fillCorner: CGFloat { CraMetrics.tabFillCorner }
    override var pressRow: SidebarRowPress.Row { .split }

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        addSubview(countBadge)
        iconView.imageScaling = .scaleNone
        addSubview(iconView)
        addSubview(titleLabel)
    }

    override var resizesInPlace: Bool { renameField == nil && focusRing == nil }
    override func resizeText() {
        titleLabel.font = .systemFont(ofSize: CraMetrics.titleSize)
        cells.forEach { $0.resizeText() }
    }

    /// `cra://debug?fadedSplits`: a renamed split's name, or each pane's title, with 1 where it and its icon are drawn faded.
    var fadedReadout: String {
        guard let m = model, m.named else { return cells.map(\.fadedReadout).joined(separator: ", ") }
        let mark: NSView = m.icon == nil ? countBadge : iconView
        let faded = mark.alphaValue < 1 && (titleLabel.textColor?.alphaComponent ?? 1) < colors.textPrimary.alphaComponent
        return "\(m.shownTitle) \(faded ? 1 : 0)"
    }

    /// Where the pane count or the icon sits, for the icon picker's arrow.
    var iconRect: NSRect { countBadge.frame }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ m: SplitRowModel) {
        guard m != model else { return }
        if m.named != model?.named { needsLayout = true }
        model = m
        if cells.map(\.cellID) != m.cells.map(\.id) {
            cells.forEach { $0.removeFromSuperview() }
            separators.forEach { $0.removeFromSuperview() }
            cells = m.cells.map { SplitCellView(cellID: $0.id, row: self) }
            separators = (0..<max(0, m.cells.count - 1)).map { _ in
                let v = NSView()
                v.wantsLayer = true
                return v
            }
            cells.forEach { addSubview($0) }
            separators.forEach { addSubview($0) }
        }
        for (c, cm) in zip(cells, m.cells) {
            c.apply(cm, colors: colors, pill: m.highlighted)
            c.isHidden = m.named
        }
        for s in separators {
            s.layer?.backgroundColor = colors.separator.cgColor
            s.isHidden = m.highlighted || m.named
        }
        countBadge.show(m.cells.count, colors: colors)
        countBadge.isHidden = !m.named || m.icon != nil
        iconView.image = m.icon
        iconView.contentTintColor = colors.textSecondary
        iconView.isHidden = !m.named || m.icon == nil
        // As a folder's: the subviews' alpha, not the row's, which a drag sets.
        countBadge.alphaValue = m.fade
        iconView.alphaValue = m.fade
        titleLabel.stringValue = m.named ? m.shownTitle : ""
        titleLabel.textColor = colors.textPrimary.multipliedAlpha(m.fade)
        titleLabel.isHidden = !m.named || m.editing
        if m.editing != (renameField != nil) { m.editing ? beginRename(m.renameText) : endRename() }
        if m.focusRing != (focusRing != nil) {
            if m.focusRing {
                let r = FocusRingLayer()
                r.zPosition = 10
                layer?.addSublayer(r)
                focusRing = r
            } else {
                focusRing?.removeFromSuperlayer()
                focusRing = nil
            }
        }
        refreshButtons()
        refreshBackground()
        needsLayout = true
    }

    override func setColors(_ c: SidebarColors) {
        guard c != colors else { return }
        super.setColors(c)
        if let m = model { model = nil; apply(m) }
    }

    override var fillLeading: CGFloat { CGFloat(model?.depth ?? 0) * CraMetrics.indent }

    override func baseFill() -> NSColor {
        guard let m = model else { return .clear }
        return m.highlighted ? colors.selectedFill : (isHovered ? colors.hoverFill : .clear)
    }

    override func refreshBackground() {
        super.refreshBackground()
        setLifted(model?.highlighted == true)
        setSelectionGlass(model?.highlighted == true ? model?.glassOpacity : nil)
    }

    override func hoverChanged() {
        super.hoverChanged()
        if !isHovered { cells.forEach { $0.hovering = false } }
        refreshButtons()
    }

    override func hoverMoved(to point: NSPoint) {
        for c in cells { c.hovering = c.frame.contains(point) }
    }

    /// The buttons show while the row is hovered, as on a tab's row.
    private func refreshButtons() {
        guard let m = model, let list else { return }
        var buttons: SidebarClose.SplitButtons? = isHovered && !m.editing ? SidebarClose.split(pinned: !m.today, current: m.selected) : nil
        // A renamed split shows no panes to put them on: one at the row's end archives the whole split.
        if m.named, case .perPane(let b)? = buttons { buttons = .row(b) }
        guard buttons != shownButtons else { return }
        shownButtons = buttons
        let panes = m.cells.map(\.id)
        if case .row(let b)? = buttons {
            closeButton.setCloseMark(minus: b.minus, help: b.help)
            closeButton.colors = colors
            closeButton.action = { [weak self, weak list] in
                guard let self, let list else { return }
                // Keep: the whole split unloads and stays pinned; archive: the whole split goes.
                if b.minus {
                    self.bounce()
                    if let first = panes.first { list.actions.closeTab(first) }
                } else {
                    for p in panes { list.store.archiveTab(p, reason: .manual) }
                }
            }
            closeButton.isHidden = false
        } else {
            closeButton.isHidden = true
        }
        let perPane: SidebarClose.Button?
        if case .perPane(let b)? = buttons { perPane = b } else { perPane = nil }
        for c in cells { c.setClose(perPane) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let m = model, !cells.isEmpty else { return }
        let fill = fillRect
        let gap = SplitRowMetrics.cellGap
        let n = CGFloat(cells.count)
        let w = (fill.width - 2 * SplitRowMetrics.cellInset - (n - 1) * gap) / n
        let button = closeButton.isHidden ? nil
            : NSRect(x: fill.maxX - SplitRowMetrics.buttonInset - SplitRowMetrics.button, y: (bounds.height - SplitRowMetrics.button) / 2,
                     width: SplitRowMetrics.button, height: SplitRowMetrics.button)
        if let button { closeButton.frame = button }
        focusRing?.frame = fillRect
        if m.named {
            // Laid out as a tab's row: the badge where the favicon goes, the name 11 pt on.
            let h = bounds.height
            var x = CraMetrics.rowLeading + CGFloat(m.depth) * CraMetrics.indent
            countBadge.frame = NSRect(x: x, y: (h - CraMetrics.favicon) / 2, width: CraMetrics.favicon, height: CraMetrics.favicon)
            iconView.frame = countBadge.frame
            x += CraMetrics.favicon + 11
            let right = button?.minX ?? bounds.width - 6
            let th = titleLabel.intrinsicContentSize.height
            titleLabel.frame = NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: max(0, right - 4 - x) + 2 * SidebarText.inset, height: th)
            if let f = renameField {
                let fh = f.intrinsicContentSize.height
                f.frame = NSRect(x: x - SidebarText.inset, y: (h - fh) / 2, width: max(0, bounds.width - 6 - x + SidebarText.inset), height: fh)
            }
            return
        }
        var x = fill.minX + SplitRowMetrics.cellInset
        for (i, c) in cells.enumerated() {
            if i > 0 {
                // As tall as the panes' site icons, centred on the row, as Arc's (#1817).
                let line = SplitRowSeparator.frame(rowHeight: Double(bounds.height), iconSize: Double(CraMetrics.favicon))
                separators[i - 1].frame = NSRect(x: x - gap / 2 - 0.5, y: CGFloat(line.y), width: 1, height: CGFloat(line.height))
            }
            var cw = w
            // The row's button takes the end of the last pane (Arc shortens its pill to 5 pt before it).
            if let button, i == cells.count - 1 { cw = max(0, button.minX - SplitRowMetrics.cellToButton - x) }
            c.frame = NSRect(x: x, y: fill.minY, width: cw, height: fill.height)
            x += w + gap
        }
    }

    private func cell(at point: NSPoint) -> SplitCellView? {
        model?.named == true ? nil : cells.first { $0.frame.contains(point) }
    }

    // The split moves as one (into Pinned, a folder, another space); a pane leaves it through
    // the menu or ⌥ on its close button, as in Arc.
    override func dragItemID(at point: NSPoint) -> UUID? { model?.editing == true ? nil : model?.id }

    override func click(_ event: NSEvent, at point: NSPoint) {
        guard let m = model, let list else { return }
        // A click on the row (not the field) ends a rename, so it can never get stuck.
        if m.editing { commitRename() }
        // A renamed split opens on the pane that had focus last.
        let panes = m.cells.map(\.id)
        let focus = list.store.item(m.id)?.split?.focusTabID.flatMap { panes.contains($0) ? $0 : nil }
        guard let pane = m.named ? focus ?? panes.first : cell(at: point)?.cellID else { return }
        list.store.selectTab(pane, window: list.ui.windowID)
    }

    // MARK: Rename (Arc: CustomInfo.isEditingTitle)

    private func beginRename(_ text: String) {
        let f = NSTextField(string: text)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: CraMetrics.titleSize)
        f.textColor = colors.textPrimary
        f.delegate = self
        f.cell?.isScrollable = true
        renameField = f
        addSubview(f)
        needsLayout = true
        DispatchQueue.main.async { [weak self, weak f] in
            guard let f, let w = self?.window else { return }
            // The sidebar sliding out at the edge is a panel that becomes key only when a click needs
            // it, and a click on a row doesn't: the field showed selected while keys went to the page (#424).
            w.makeKey()
            // A rename the person started takes the keys from an overlay drawn in the window (the command bar filling
            // a split's empty pane), as a click in the field would.
            w.makeFirstResponderTakingKeys(f)
            self?.themeRenameEditor(f)
        }
    }

    private func endRename() {
        guard let f = renameField else { return }
        renameField = nil
        f.delegate = nil
        restoreRenameEditor(f)
        if let w = window, let editor = f.currentEditor(), w.firstResponder === editor { w.makeFirstResponder(nil) }
        f.removeFromSuperview()
    }

    /// An empty name gives the split its panes back.
    private func commitRename() {
        guard let m = model, let list, list.ui.renamingID == m.id, let f = renameField else { return }
        list.store.rename(m.id, to: f.stringValue)
        list.ui.renamingID = nil
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { list?.ui.renamingID = nil; return true }
        if sel == #selector(NSResponder.insertNewline(_:)) { commitRename(); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitRename() }

    // Arc shows the split's menu over any pane; each pane's own items are a submenu in it.
    override func contextMenu(at point: NSPoint) -> NSMenu? {
        guard let m = model, let list else { return nil }
        return SidebarMenus.split(m, list: list)
    }

    override func tooltipTarget(at point: NSPoint) -> (any ArcTooltipTarget)? {
        model?.named == true ? self : cell(at: point)
    }

    // ArcTooltipTarget, for a renamed split: its name by the pointer (Arc 1.171).
    var text: String { model.map { $0.editing ? "" : $0.title ?? "" } ?? "" }
    var keys: [String] { [] }
    var followsCursor: Bool { true }
    var subtitle: String? { nil }
    var optionText: String? { nil }
    var onShow: (() -> Void)? { nil }
    var screenFrame: NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }
    var hostWindow: NSWindow? { window }
}

/// Arc 1.171, measured at 1x (GitHub #139): panes 4 pt inside the fill and 4 pt apart, buttons 24 pt.
enum SplitRowMetrics {
    static let cellInset: CGFloat = 4
    static let cellGap: CGFloat = 4
    static let button: CGFloat = 24
    /// The row's button ends this far before the fill's end; a pane's 2 pt before the pane's.
    static let buttonInset: CGFloat = 6
    static let paneButtonInset: CGFloat = 2
    static let paneButtonRadius: CGFloat = 6
    static let cellToButton: CGFloat = 5
    /// An open split's pane pill: 4 pt inside the fill top and bottom.
    static let pillInset: CGFloat = 4
    static let pillRadius: CGFloat = 8
    /// The favicon sits this far into its pane.
    static let favicon: CGFloat = 6
}

/// A renamed split's icon: how many panes it holds (Arc: SplitViewCellItemCountIconView). Arc 1.171
/// live: a 16 pt rounded square in the favicon's place, the digit bold, 7.5 pt tall, centred.
final class SplitCountBadgeView: NSView {
    private let label = NSTextField.sidebarLabel(size: 10, weight: .bold)

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: CraMetrics.favicon, height: CraMetrics.favicon))
        wantsLayer = true
        layer?.cornerRadius = CraMetrics.favicon * 0.22
        layer?.cornerCurve = .continuous
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ count: Int, colors: SidebarColors) {
        label.stringValue = "\(count)"
        label.textColor = colors.textPrimary
        layer?.backgroundColor = colors.countBadgeFill.cgColor
    }

    override func layout() {
        super.layout()
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
    }
}

/// One pane inside the split row (Arc: SplitViewCellChildItemView).
final class SplitCellView: NSView, ArcTooltipTarget {
    let cellID: UUID
    private weak var row: SplitRowView?
    private let favicon = SidebarFaviconView.tabRow()
    /// Where its site icon is (cra://debug?splitLine=, #1817).
    var debugFaviconFrame: NSRect { favicon.frame }
    private let titleLabel = NSTextField.sidebarLabel(size: CraMetrics.titleSize)
    private let pill = CALayer()
    private var close: SidebarGlyphButton?
    private var closeButton: SidebarClose.Button?
    private var optionMonitor: Any?
    private var title = ""
    /// cra://debug?fadedSplits: the title, with 1 where it and the icon were last drawn faded (#2549).
    private(set) var fadedReadout = ""
    var hovering = false

    init(cellID: UUID, row: SplitRowView) {
        self.cellID = cellID
        self.row = row
        super.init(frame: .zero)
        wantsLayer = true
        pill.cornerCurve = .circular
        pill.actions = ["backgroundColor": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(pill)
        addSubview(favicon)
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    // Presses go to the row, which knows which pane they are on; the close button keeps its own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let close, close.frame.contains(convert(point, from: superview)) { return close }
        return nil
    }

    /// SidebarRowView.resizeText, for one pane.
    func resizeText() {
        titleLabel.font = .systemFont(ofSize: CraMetrics.titleSize)
        needsLayout = true
    }

    func apply(_ m: SplitRowModel.Cell, colors: SidebarColors, pill shown: Bool) {
        title = m.title
        favicon.show(m.icon, flip: m.flipIcon, colors: colors, opacity: m.fade)
        titleLabel.stringValue = m.title
        titleLabel.textColor = colors.textPrimary.multipliedAlpha(m.fade)
        fadedReadout = "\(m.title) \(favicon.shownOpacity < 1 && (titleLabel.textColor?.alphaComponent ?? 1) < colors.textPrimary.alphaComponent ? 1 : 0)"
        close?.colors = colors
        // Arc's open split: each pane a pill a shade darker than the white fill (224 on 241).
        pill.backgroundColor = (colors.isDark ? NSColor.white : .black).withAlphaComponent(0.07).cgColor
        pill.isHidden = !shown
        needsLayout = true
    }

    /// An open Today split's ✕ in this pane, or none.
    func setClose(_ button: SidebarClose.Button?) {
        close?.removeFromSuperview()
        close = nil
        closeButton = nil
        guard let button, let row else { stopWatchingOption(); needsLayout = true; return }
        let b = SidebarGlyphButton(symbol: "xmark", size: SplitRowMetrics.button, iconSize: 13, help: button.help,
                                   optionHelp: SidebarClose.PaneButton.separate.help, colors: row.colors,
                                   hoverFade: .tabRowButton) { [weak self] in
            // The keys held through the click, as the row's own clicks read them.
            self?.pressButton(option: (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.option))
        }
        b.layer?.cornerRadius = SplitRowMetrics.paneButtonRadius
        addSubview(b)
        close = b
        b.alignCloseMarkWithFill()
        closeButton = button
        showCloseFace(option: NSEvent.modifierFlags.contains(.option))
        watchOption()
        needsLayout = true
    }

    /// Option-click un-splits instead of closing (Arc flag option-click-split-tab-close-button-to-unsplit, #1539).
    func pressButton(option: Bool) {
        guard let closeButton, let list = row?.list else { return }
        switch SidebarClose.splitPane(closeButton, option: option) {
        case .separate: list.store.separateFromSplit(cellID)
        case .close: list.actions.closePane(cellID)
        }
    }

    /// While the pane shows its button, ⌥ draws Arc's separate button in place of the ✕ (#1539).
    private func showCloseFace(option: Bool) {
        guard let close, let closeButton else { return }
        switch SidebarClose.splitPane(closeButton, option: option) {
        case .separate: close.setSeparateMark()
        case .close(let b): close.setCloseMark(minus: b.minus, help: b.help)
        }
    }

    private func watchOption() {
        guard optionMonitor == nil else { return }
        optionMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            self?.showCloseFace(option: e.modifierFlags.contains(.option))
            return e
        }
    }

    private func stopWatchingOption() {
        if let m = optionMonitor { NSEvent.removeMonitor(m) }
        optionMonitor = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { stopWatchingOption() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, close != nil {
            watchOption()
            showCloseFace(option: NSEvent.modifierFlags.contains(.option))
        }
    }

    /// cra://debug?splitPaneButtons=: the pane's title and what its button draws ("xmark", "separate", "none").
    var debugReadout: String { "\(title) \(close?.debugSymbol ?? "none")" }

    /// cra://debug?splitPaneButtons=&paneCorners=1: how the visible pane fill draws.
    var debugPillCorner: String {
        guard !pill.isHidden else { return "none" }
        let aligned = pill.frame == backingAlignedRect(pill.frame, options: .alignAllEdgesNearest)
        return "\(pill.cornerRadius)/\(pill.cornerCurve.rawValue)/\(aligned ? "aligned" : "fractional")"
    }

    /// The close button can keep its full hit area even when the visible fill is shorter.
    var debugCloseFill: String {
        guard !pill.isHidden, let close else { return "none" }
        let ink = close.debugHoverFill
        let frame = close.convert(ink.frame, to: self)
        let inset = SplitRowMetrics.paneButtonInset
        let fits = pill.frame.insetBy(dx: inset, dy: inset).contains(frame)
            && frame == backingAlignedRect(frame, options: .alignAllEdgesNearest)
        return "\(ink.radius)/\(ink.curve.rawValue) \(Int(frame.width))x\(Int(frame.height))"
            + " in \(Int(close.bounds.width))x\(Int(close.bounds.height)) \(fits ? "inset" : "unfitted")"
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fill = bounds.insetBy(dx: 0, dy: SplitRowMetrics.pillInset)
        pill.frame = backingAlignedRect(fill, options: .alignAllEdgesNearest)
        pill.cornerRadius = min(SplitRowMetrics.pillRadius, fill.width / 2)
        CATransaction.commit()
        let fx = SplitRowMetrics.favicon
        favicon.frame = NSRect(x: fx, y: (h - CraMetrics.favicon) / 2, width: CraMetrics.favicon, height: CraMetrics.favicon)
        var right = bounds.width
        if let close {
            let s = SplitRowMetrics.button
            let inset = SplitRowMetrics.paneButtonInset
            close.frame = NSRect(x: right - inset - s, y: (h - s) / 2, width: s, height: s)
            let aligned = backingAlignedRect(close.frame, options: .alignAllEdgesNearest)
            let fill = aligned.intersection(pill.frame.insetBy(dx: inset, dy: inset))
            close.hoverFillFrame = fill.isNull ? .zero : convert(fill, to: close)
            right = close.frame.minX
        }
        let th = titleLabel.intrinsicContentSize.height
        let x = fx + CraMetrics.favicon + 11
        titleLabel.frame = NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: max(0, right - 4 - x) + 2 * SidebarText.inset, height: th)
    }

    var text: String { title }
    var keys: [String] { [] }
    var followsCursor: Bool { true }
    var subtitle: String? { nil }
    var optionText: String? { nil }
    var onShow: (() -> Void)? { nil }
    var screenFrame: NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }
    var hostWindow: NSWindow? { window }
}

// MARK: - Small rows

struct LiveStatusModel: Equatable {
    var text: String
    var url: String?
    var depth: Int
}

/// A line inside an open live folder with nothing to show, or when GitHub can't be read.
final class LiveStatusRowView: SidebarRowView {
    private(set) var model: LiveStatusModel?
    private let label: NSTextField = {
        let l = NSTextField(wrappingLabelWithString: "")
        l.font = .systemFont(ofSize: 12)
        l.maximumNumberOfLines = 3
        // Truncating the tail would make the field one line high inside a row measured for
        // the wrapped text; the last of the three lines gets the ellipsis instead.
        l.lineBreakMode = .byWordWrapping
        l.cell?.truncatesLastVisibleLine = true
        return l
    }()

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func leading(depth: Int) -> CGFloat { CraMetrics.rowLeading + CGFloat(depth) * CraMetrics.indent + CraMetrics.favicon + 11 }

    static func height(_ m: LiveStatusModel, width: CGFloat) -> CGFloat {
        let w = max(1, width - leading(depth: m.depth) - 10)
        let font = NSFont.systemFont(ofSize: 12)
        let line = ceil(font.ascender - font.descender + font.leading)
        let r = (m.text as NSString).boundingRect(with: NSSize(width: w, height: line * 3), options: [.usesLineFragmentOrigin],
                                                  attributes: [.font: font])
        return ceil(min(r.height, line * 3)) + 16
    }

    func apply(_ m: LiveStatusModel) {
        guard m != model else { return }
        model = m
        label.stringValue = m.text
        refreshColors()
        needsLayout = true
    }

    private func refreshColors() {
        label.textColor = model?.url != nil && isHovered ? colors.textSecondary : colors.textTertiary
    }

    override func setColors(_ c: SidebarColors) {
        super.setColors(c)
        refreshColors()
    }

    override func baseFill() -> NSColor { model?.url != nil && isHovered ? colors.hoverFill : .clear }
    override var fillLeading: CGFloat { CGFloat(model?.depth ?? 0) * CraMetrics.indent }

    override func hoverChanged() {
        super.hoverChanged()
        refreshColors()
    }

    override func layout() {
        super.layout()
        guard let m = model else { return }
        let x = Self.leading(depth: m.depth)
        label.frame = NSRect(x: x - SidebarText.inset, y: 8, width: max(0, bounds.width - x - 10) + 2 * SidebarText.inset, height: max(0, bounds.height - 16))
    }

    override func click(_ event: NSEvent, at point: NSPoint) {
        if let url = model?.url { list?.actions.openURL(url) }
    }
}

struct InstantLinksRowModel: Equatable {
    var id: UUID
    var failed: Bool
    /// Drawn as the open row, with the selected row's fill (the run started from ⌘T's new-tab bar).
    var current = false
}

/// Instant Links' row (#407, Arc Max): "Searching the web for you…" at the top of Today as tall as a tab,
/// Arc Max's flower where the favicon goes, turning once a second until the results replace the row.
/// When the search fails it reads "Oops, something went wrong.", stops, and has a ✕ that removes it.
final class InstantLinksRowView: SidebarRowView {
    private(set) var model: InstantLinksRowModel?
    private let spinner = CALayer()
    private let flower = CAShapeLayer()
    private let titleLabel = NSTextField.sidebarLabel(size: CraMetrics.titleSize)
    private lazy var closeButton: SidebarGlyphButton = {
        let b = SidebarGlyphButton(symbol: "xmark", size: 24, iconSize: 13, help: "", colors: colors) { [weak self] in
            guard let id = self?.model?.id else { return }
            InstantLinksService.shared.dismiss(id)
        }
        b.setCloseMark(minus: false, help: "")
        return b
    }()
    private var showsClose = false

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        spinner.bounds = CGRect(x: 0, y: 0, width: CraMetrics.favicon, height: CraMetrics.favicon)
        flower.frame = spinner.bounds
        flower.fillColor = nil
        flower.lineWidth = 1.5
        flower.lineJoin = .round
        flower.path = Self.flowerPath(in: spinner.bounds)
        flower.actions = ["strokeColor": NSNull()]
        spinner.addSublayer(flower)
        layer?.addSublayer(spinner)
        addSubview(titleLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Arc Max's flower, as drawn in its 30 fps capture: one line of four teardrop petals that start at
    /// the centre, round out and cross the next petal's line on the way back, leaving a small diamond
    /// in the middle.
    static func flowerPath(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let reach = rect.width * 0.47
        let belly = reach * 0.44
        for k in 0..<4 {
            let turn = CGAffineTransform(translationX: rect.midX, y: rect.midY)
                .rotated(by: CGFloat(k) * .pi / 2 + .pi / 9)
            let petal = CGMutablePath()
            petal.move(to: .zero)
            petal.addCurve(to: CGPoint(x: 0, y: reach), control1: CGPoint(x: -belly * 1.7, y: reach * 0.05), control2: CGPoint(x: -belly * 1.2, y: reach))
            petal.addCurve(to: .zero, control1: CGPoint(x: belly * 1.2, y: reach), control2: CGPoint(x: belly * 1.7, y: reach * 0.05))
            path.addPath(petal, transform: turn)
        }
        return path
    }

    func apply(_ m: InstantLinksRowModel) {
        guard m != model else { return }
        model = m
        titleLabel.stringValue = m.failed ? InstantLinks.errorTitle : InstantLinks.searchingTitle
        setAccessibilityLabel(titleLabel.stringValue)
        refreshColors()
        refreshBackground()
        refreshSpin()
        rebuildClose()
        needsLayout = true
    }

    private func refreshColors() {
        titleLabel.textColor = colors.textPrimary
        flower.strokeColor = colors.textPrimary.cgColor
    }

    override func baseFill() -> NSColor { model?.current == true ? colors.selectedFill : .clear }

    override func refreshBackground() {
        super.refreshBackground()
        setLifted(model?.current == true)
    }

    override func setColors(_ c: SidebarColors) {
        guard c != colors else { return }
        super.setColors(c)
        refreshColors()
        closeButton.colors = c
    }

    /// One turn a second, linear, for as long as it works; Reduce Motion leaves it still.
    private func refreshSpin() {
        let spins = model?.failed == false && !ReduceMotion.isOn
        if !spins { spinner.removeAnimation(forKey: "spin"); return }
        guard spinner.animation(forKey: "spin") == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = 2 * Double.pi
        turn.duration = 1
        turn.timingFunction = CAMediaTimingFunction(name: .linear)
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        spinner.add(turn, forKey: "spin")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Core Animation drops a layer's animations when its view leaves a window.
        spinner.removeAnimation(forKey: "spin")
        refreshSpin()
    }

    private func rebuildClose() {
        let shown = model?.failed == true && isHovered
        guard shown != showsClose else { return }
        showsClose = shown
        if shown { addSubview(closeButton) } else { closeButton.removeFromSuperview() }
        needsLayout = true
    }

    override func hoverChanged() {
        super.hoverChanged()
        rebuildClose()
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let x = CraMetrics.rowLeading
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinner.position = CGPoint(x: x + CraMetrics.favicon / 2, y: h / 2)
        CATransaction.commit()
        let textX = x + CraMetrics.favicon + 11
        var right = bounds.width - TabRowTrailing.endInset
        if showsClose {
            let s = closeButton.size
            closeButton.frame = NSRect(x: right - s.width, y: (h - s.height) / 2, width: s.width, height: s.height)
            right = closeButton.frame.minX - TabRowTrailing.controlGap
        } else {
            right = bounds.width - TabRowTrailing.restingTail
        }
        let th = titleLabel.intrinsicContentSize.height
        titleLabel.frame = NSRect(x: textX - SidebarText.inset, y: (h - th) / 2, width: max(0, right - textX) + 2 * SidebarText.inset, height: th)
    }
}

final class NewTabRowView: SidebarRowView {
    private let plus = NSImageView()
    private let label = NSTextField.sidebarLabel(size: CraMetrics.titleSize)
    /// Zen's ⌘ + New Tab: the clipboard's text under "Paste and Search", in Arc's 11 pt second line.
    private let preview = NSTextField.sidebarLabel(size: 11)
    private var flagsMonitor: Any?
    /// What a click opens while ⌘ is held over the row with text on the clipboard; nil reads New Tab.
    private var paste: ClipboardPaste?
    private var pasteCheck: Task<Void, Never>?

    override var pressRow: SidebarRowPress.Row { .newTab }

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        // Arc's plus, fitted pixel by pixel at 1x and 2x.
        plus.image = Self.plusImage
        plus.imageScaling = .scaleNone
        label.stringValue = L10n.tr("New Tab")
        preview.lineBreakMode = .byTruncatingTail
        preview.isHidden = true
        addSubview(plus)
        addSubview(label)
        addSubview(preview)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.tr("New Tab"))
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var resizesInPlace: Bool { true }
    override func resizeText() { label.font = .systemFont(ofSize: CraMetrics.titleSize) }

    private static let plusImage = SidebarSymbols.image("plus", size: 14.5, weight: .medium)
    private static let clipboardImage = SidebarSymbols.image("doc.on.clipboard", size: 13, weight: .medium)

    /// While the ⌘T bar is open Arc draws this row as the open one: the selected tab's fill,
    /// shadow and text.
    private var active = false
    private var glassOpacity: CGFloat?

    func apply(active: Bool, glassOpacity: CGFloat?) {
        guard active != self.active || glassOpacity != self.glassOpacity else { return }
        self.active = active
        self.glassOpacity = glassOpacity
        refreshColors()
        refreshBackground()
    }

    /// Hovered, an ordinary hovered row with its muted ink; the selected look only while ⌘T's bar is open
    /// (CraCore NewTabRowLook, #788).
    private var look: NewTabRowLook { NewTabRowLook(hovered: isHovered, barOpen: active) }

    /// cra://debug?newTabRow (#788): the palette slots the row draws with now, "fill=<selected|hover|clear|other>
    /// ink=<primary|secondary|other> lifted=<0|1> hovered=<0|1>".
    var debugLook: String {
        let fill = baseFill()
        let f = fill == colors.selectedFill ? "selected" : fill == colors.hoverFill ? "hover" : fill == .clear ? "clear" : "other"
        let ink = label.textColor
        let i = ink == colors.textPrimary ? "primary" : ink == colors.textSecondary ? "secondary" : "other"
        return "fill=\(f) ink=\(i) lifted=\(look.lifted ? 1 : 0) hovered=\(isHovered ? 1 : 0)"
    }

    /// cra://debug?rowLook=: how far "New Tab" starts after the "+" box (#2206).
    var debugTitleGap: CGFloat { label.frame.minX + SidebarText.inset - plus.frame.maxX }
    /// cra://debug?rowTops=: how far down the row "New Tab" starts (#2206).
    var debugTitleTop: String { String(format: "%g", label.frame.minY) }

    private func refreshColors() {
        let c = look.ink == .primary ? colors.textPrimary : colors.textSecondary
        plus.contentTintColor = c
        label.textColor = c
        preview.textColor = colors.textTertiary
    }

    override func setColors(_ c: SidebarColors) {
        super.setColors(c)
        refreshColors()
    }

    override func baseFill() -> NSColor {
        switch look.fill {
        case .selected: return colors.selectedFill
        case .hover: return colors.hoverFill
        case .none: return .clear
        }
    }

    override func refreshBackground() {
        super.refreshBackground()
        setLifted(look.lifted)
        setSelectionGlass(glassOpacity)
    }

    override func hoverChanged() {
        super.hoverChanged()
        refreshColors()
        if isHovered, flagsMonitor == nil {
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
                self?.checkClipboard(e.modifierFlags)
                return e
            }
        } else if !isHovered {
            stopWatchingKeys()
        }
        checkClipboard(NSEvent.modifierFlags)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopWatchingKeys() }
    }

    private func stopWatchingKeys() {
        if let m = flagsMonitor { NSEvent.removeMonitor(m) }
        flagsMonitor = nil
    }

    /// ⌘ alone over the row: what the clipboard holds, asked without reading it where reading
    /// would raise macOS's paste alert.
    private func checkClipboard(_ flags: NSEvent.ModifierFlags) {
        pasteCheck?.cancel()
        guard isHovered, flags.intersection([.command, .shift, .option, .control]) == .command else { return show(nil) }
        pasteCheck = Task { [weak self] in
            let found = await ClipboardPaste.peek { [weak self] text in self?.opensAsAddress(text) ?? false }
            guard !Task.isCancelled else { return }
            self?.show(found)
        }
    }

    /// As a click opens it (SidebarActions.openTyped), in this space's profile.
    private func opensAsAddress(_ text: String) -> Bool {
        guard let list else { return false }
        return list.store.isAddress(text, profile: list.store.profileID(space: list.spaceID))
    }

    private func show(_ p: ClipboardPaste?) {
        guard p != paste else { return }
        paste = p
        plus.image = p == nil ? Self.plusImage : Self.clipboardImage
        label.stringValue = p?.title ?? L10n.tr("New Tab")
        preview.stringValue = p?.text?.replacingOccurrences(of: "\n", with: " ") ?? ""
        preview.isHidden = preview.stringValue.isEmpty
        setAccessibilityLabel(label.stringValue)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        plus.frame = NSRect(x: CraMetrics.rowLeading, y: 0, width: CraMetrics.favicon, height: h)
        let th = label.intrinsicContentSize.height
        let x = CraMetrics.rowLeading + CraMetrics.favicon + CGFloat(SidebarRowLook.newTabTitleGap)
        let w = max(0, bounds.width - 10 - x) + 2 * SidebarText.inset
        guard !preview.isHidden else {
            label.frame = arcTitleFrame(NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: w, height: th))
            return
        }
        let ph = preview.intrinsicContentSize.height
        let top = (h - th - ph) / 2
        label.frame = arcTitleFrame(NSRect(x: x - SidebarText.inset, y: top, width: w, height: th))
        preview.frame = NSRect(x: x - SidebarText.inset, y: label.frame.maxY, width: w, height: ph)
    }

    override func click(_ event: NSEvent, at point: NSPoint) {
        // Read on the click: the user asked for the paste, so macOS lets it through or asks once.
        if paste != nil, event.modifierFlags.contains(.command), let text = ClipboardPaste.read() {
            show(nil)
            list?.actions.openTyped(text)
        } else {
            list?.actions.openCommandBar(.newTab)
        }
    }
}

/// The clipboard's text as a new tab (Zen's ⌘ + New Tab; Chrome's "Paste and Go" / "Paste and Search").
struct ClipboardPaste: Equatable {
    let isAddress: Bool
    /// The text itself where it can be read without macOS's paste alert, else nil.
    let text: String?

    var title: String { isAddress ? L10n.tr("Paste and Go") : L10n.tr("Paste and Search") }

    /// What the clipboard holds. Since macOS 15.4 reading it unasked raises an alert unless the user
    /// allowed Cra always; asking what kind of text it is never does.
    @MainActor static func peek(isAddress: (String) -> Bool) async -> ClipboardPaste? {
        let board = NSPasteboard.general
        guard board.types?.contains(.string) == true else { return nil }
        if #available(macOS 15.4, *), board.accessBehavior != .alwaysAllow {
            guard let found = try? await board.detectedPatterns(for: [\.probableWebURL, \.probableWebSearch]), !found.isEmpty else { return nil }
            return ClipboardPaste(isAddress: found.contains(\.probableWebURL), text: nil)
        }
        return read().map { ClipboardPaste(isAddress: isAddress($0), text: $0) }
    }

    /// The clipboard's text on one line, nil when it holds none.
    @MainActor static func read() -> String? {
        PasteAndGo.line(NSPasteboard.general.string(forType: .string))
    }
}

/// Tidy on the divider: off, offered (shown on hover), or sorting (shown, squiggling).
enum DividerTidy: Equatable {
    case none, offered, running
}

/// The line between pinned and Today; "Clear" shows while the pointer is over the sidebar, and always on a Library ▸
/// Spaces card, and "Tidy" before it once Tidy Tabs can sort Today, on a card only while it sorts
/// (TodayClear.buttonShown; Arc 1.171: UnpinnedSectionHeaderCellView with SidebarTidyButton, a SquiggleDivider while it
/// works).
final class DividerRowView: SidebarRowView {
    fileprivate static let lineThickness: CGFloat = 1
    private let line = NSView()
    /// Made the first time Clear shows, then kept and only faded in and out: the pager keeps a list per space, and each
    /// one's line made and dropped a button every time the pointer came into the sidebar or left it.
    private var clearButton: ClearButton?
    /// Clear's reveal, as Arc's (#1748): the line cut short at once and the word fading in over it; on the way out the
    /// word fades first and only then does the line grow back.
    private var clearReveal = SidebarHoverReveal()
    /// Clear while the line makes room for it: shown, or still fading out.
    private var clear: ClearButton? { clearReveal.covered ? clearButton : nil }
    /// Kept the same way: made the first time Tidy shows, then only faded and hidden.
    private var tidyButton: TidyButton?
    private var tidyReveal = SidebarHoverReveal()
    private let squiggle = SquiggleLayer()
    private var hasToday = false
    private var tidy = DividerTidy.none

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        line.wantsLayer = true
        addSubview(line)
        layer?.addSublayer(squiggle)
        squiggle.onFlat = { [weak self] in self?.refresh() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool {
        SidebarWindowDrag.movesWindow(in: .emptySpace,
                                      disableEmptySpaceDrag: list?.store.settings.disableSidebarEmptyWindowDrag ?? false)
    }
    override func mouseDown(with event: NSEvent) { super.mouseDown(with: event) }

    func apply(hasToday: Bool, tidy: DividerTidy) {
        let wasRunning = self.tidy == .running
        self.hasToday = hasToday
        self.tidy = tidy
        if (tidy == .running) != wasRunning {
            squiggle.setRunning(tidy == .running, animated: window != nil)
        }
        refresh()
    }

    override func setColors(_ c: SidebarColors) {
        super.setColors(c)
        refresh()
    }

    override func hoverChanged() { refresh() }

    /// The pointer came into the window's sidebar or left it (SpaceListView.sidebarHoverChanged).
    func sidebarHoverChanged() { refresh() }

    /// Scenarios (cra://debug?todayClear=): whether the line shows ↓ Clear now.
    var debugClear: String { !hasToday ? "no line" : clearReveal.buttonsOpaque ? "shown" : "hidden" }
    func debugClearLook(hover: Bool?) -> String {
        guard let clear else { return "no button" }
        return clear.debugLook(hover: hover) + " tidy=" + (tidyButton.map { tidyReveal.covered ? $0.debugInk : "hidden" } ?? "none")
    }
    /// Scenarios (cra://debug?hoverReveal=, #1748): Clear's reveal, and where the line ends in the row.
    var debugReveal: String {
        layoutSubtreeIfNeeded()
        let phase = { (r: SidebarHoverReveal) in "\(r.phase)" }
        return "clear=\(phase(clearReveal)) line=\(clearReveal.covered ? "cut" : "whole") lineEnd=\(Int(line.frame.maxX.rounded()))"
            + "/\(Int(bounds.width.rounded()))"
    }
    func debugClickClear(press: String?) -> Bool {
        guard let clear, let window = clear.window else { return false }
        let center = clear.convert(NSPoint(x: clear.bounds.midX, y: clear.bounds.midY), to: nil)
        switch press {
        case "down": TestGesture.button(.leftMouseDown, at: center, in: window)
        case "cancel":
            let outside = clear.convert(NSPoint(x: -1, y: clear.bounds.midY), to: nil)
            TestGesture.button(.leftMouseUp, at: outside, in: window)
        default: TestGesture.click(at: center, in: window)
        }
        return true
    }

    private func refresh() {
        line.layer?.backgroundColor = colors.separator.cgColor
        squiggle.strokeColor = colors.separator.cgColor
        // The squiggle stands in for the line while Tidy works.
        line.alphaValue = hasToday && !squiggle.isShowing ? 1 : 0
        let inSidebar = list?.ui.pointerInSidebar == true, onCard = list?.showsNewTab == false
        let show = TodayClear.buttonShown(todayHasRows: hasToday, pointerInSidebar: inSidebar, pointerOnLine: isHovered,
                                          tidying: tidy == .running, onSpacesCard: onCard)
        if show, clearButton == nil, let list {
            let b = ClearButton(colors: colors) { [weak list] in
                guard let list else { return }
                list.actions.clearToday(list.spaceID)
            }
            b.alphaValue = 0
            addSubview(b)
            clearButton = b
        }
        if let b = clearButton, show != clearReveal.buttonsOpaque {
            clearReveal.show(show)
            fadeKept(b, in: show, stillShown: { [weak self] in self?.clearReveal.buttonsOpaque == true }, beforeShow: { b.readKeys() },
                     gone: { [weak self] in self?.clearReveal.fadedOut() })
        }
        // A Spaces card shows Clear whenever its Today has tabs, and Tidy only while it sorts (Arc).
        let showTidy = tidy != .none && TodayClear.buttonShown(todayHasRows: hasToday, pointerInSidebar: inSidebar,
                                                               pointerOnLine: isHovered, tidying: tidy == .running,
                                                               onSpacesCard: onCard, forTidy: true)
        if showTidy, tidyButton == nil, let list {
            let b = TidyButton(colors: colors) { [weak list] in
                guard let list else { return }
                TidyTabsService.shared.tidy(list.spaceID, store: list.store)
            }
            b.alphaValue = 0
            addSubview(b)
            tidyButton = b
        }
        if let b = tidyButton {
            // Its state follows Tidy Tabs while the button is kept: sweeping only while it works and shows.
            b.setSweeping(showTidy && tidy == .running)
            if showTidy != tidyReveal.buttonsOpaque {
                tidyReveal.show(showTidy)
                fadeKept(b, in: showTidy, stillShown: { [weak self] in self?.tidyReveal.buttonsOpaque == true },
                         gone: { [weak self] in self?.tidyReveal.fadedOut() })
            }
        }
        clearButton?.colors = colors
        tidyButton?.colors = colors
        needsLayout = true
    }

    /// Only the button's alpha changes, both ways over the URL field's fade so the two move as one (#1748). Faded out, it
    /// is hidden as well, so it takes no click and brings up no tip where it was (the shown space's line shows it only
    /// while the pointer is in the sidebar), and only then does the line grow back (`gone`); unless it came back meanwhile.
    private func fadeKept(_ b: NSView, in show: Bool, stillShown: @escaping () -> Bool, beforeShow: () -> Void = {},
                          gone: @escaping () -> Void = {}) {
        if show {
            beforeShow()
            b.isHidden = false
        }
        // The line is cut at once on the way in (layout reads the reveal).
        needsLayout = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = ReduceMotion.isOn || window == nil ? 0 : SidebarHoverReveal.fade
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            b.animator().alphaValue = show ? 1 : 0
        } completionHandler: { [weak self] in
            guard !show, !stillShown() else { return }
            b.isHidden = true
            gone()
            self?.needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        // Arc 1.177: the full line begins and ends 18 pt in. "Clear" also leaves about 18 pt after its ink.
        var right = bounds.width - 18
        if let clear {
            let s = clear.fittingSize
            // Text fields inset the word; align the frame to backing pixels even while the sidebar is dragged.
            clear.frame = backingAlignedRect(NSRect(x: bounds.width - 16 - s.width, y: (bounds.height - s.height) / 2, width: s.width,
                                                    height: s.height), options: .alignAllEdgesNearest)
            right = clear.leadingInkX - 10
            if let tidy = tidyButton, tidyReveal.covered {
                // Arc 1.171: the line ends 9.5 pt before the broom.
                let t = tidy.fittingSize
                tidy.frame = backingAlignedRect(NSRect(x: clear.leadingInkX - TidyButton.separatorGap - t.width,
                                                      y: (bounds.height - t.height) / 2, width: t.width, height: t.height),
                                                options: .alignAllEdgesNearest)
                right = tidy.frame.minX + TidyButton.broomInkInset - 9.5
            }
        }
        let thickness = Self.lineThickness
        line.frame = backingAlignedRect(NSRect(x: 18, y: (bounds.height - thickness) / 2,
                                               width: max(0, right - 18), height: thickness), options: .alignAllEdgesNearest)
        squiggle.place(from: 18, to: max(18, right), midY: bounds.midY)
    }

    fileprivate static func actionLabel() -> NSTextField {
        // Clear in Arc 1.177 matches 10 pt bold at 1x and 2x. Keep Tidy on the same type as its neighbour.
        NSTextField.sidebarLabel(size: 10, weight: .bold)
    }

    private final class ClearButton: NSView {
        private let label = DividerRowView.actionLabel()
        private var tip: ArcTooltipAnchorView?
        private let action: () -> Void
        private var hovering = false { didSet { tint() } }
        private var held = false { didSet { tint() } }
        var colors: SidebarColors { didSet { tint() } }

        init(colors: SidebarColors, action: @escaping () -> Void) {
            self.action = action
            self.colors = colors
            super.init(frame: .zero)
            wantsLayer = true
            label.stringValue = L10n.tr("Clear")
            label.sizeToFit()
            addSubview(label)
            frame.size = fittingSize
            tip = ArcTooltipAnchorView.attach(to: self, help: "")
            readKeys()
            tint()
        }

        required init?(coder: NSCoder) { fatalError() }

        /// The tip, with Clear Today's keys as they are bound now: the line keeps its button, so a rebinding comes after it.
        func readKeys() {
            guard let tip else { return }
            let keys = KeyBindingRegistry.shared.action("clearToday")?.primary?.display
            (tip.text, tip.keys) = TooltipShortcut.split(L10n.tr("Clear Today tabs") + (keys.map { " (\($0))" } ?? ""))
        }

        /// A press a test posted (`TestGesture.posted`) is taken, as on the rows: with the floating sidebar drawn in the
        /// browser window (`CRA_FLAGS=sidebar=window`), AppKit kept a background copy's click and Clear never heard it
        /// (EzraNz, PR #1941). A real click is unchanged.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { event.map(TestGesture.posted) == true }

        var leadingInkX: CGFloat { frame.minX + SidebarText.inset }
        override var fittingSize: NSSize { label.frame.size }

        override func layout() {
            super.layout()
            let l = label.frame.size
            label.frame = NSRect(x: 0, y: (bounds.height - l.height) / 2, width: l.width, height: l.height)
        }

        private func tint() {
            label.textColor = colors.dividerActionInk(hovering: hovering, held: held)
        }

        /// Scenarios (cra://debug?todayClearLook=): what the button draws, with the pointer put on it or off it first.
        func debugLook(hover: Bool?) -> String {
            if let hover { hovering = hover }
            let ink: String
            switch label.textColor {
            case colors.textPrimary: ink = "primary"
            case colors.todayClear: ink = "rest"
            case colors.dividerActionInk(hovering: true, held: true): ink = "pressed"
            default: ink = "other"
            }
            return "arrow=0 ink=\(ink) tip=\(tip?.text ?? "none") keys=\(tip?.keys.joined() ?? "")"
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
            // Made or moved under a resting pointer, it gets no mouseEntered: it lights at once, and assumeInside brings the
            // mouseExited (ArcTooltipAnchorView does the same).
            let inside = pointerIsOn
            var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
            if inside { options.insert(.assumeInside) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
            if hovering != inside { hovering = inside }
        }

        private var pointerIsOn: Bool {
            guard !isHiddenOrHasHiddenAncestor, let w = window else { return false }
            // Inside its bounds as well: AppKit gives this button a visible rect far larger than itself (328 × 420 pt for
            // its 33 × 14 in a docked sidebar), so a pointer anywhere in the sidebar lit it as it came back (#1748).
            let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
            return bounds.contains(p) && visibleRect.contains(p)
        }

        // Hidden once faded out, not removed: shown again under the pointer, it lights at once.
        override func viewDidHide() { held = false; hovering = false }
        override func viewDidUnhide() { hovering = pointerIsOn }

        override func mouseEntered(with event: NSEvent) { hovering = true }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override var mouseDownCanMoveWindow: Bool { false }
        // Faded out, it is hidden rather than removed (AppKit's hitTest skips hidden views, an override has to say so).
        override func hitTest(_ point: NSPoint) -> NSView? { !isHiddenOrHasHiddenAncestor && frame.contains(point) ? self : nil }
        override func mouseDown(with event: NSEvent) { held = true }
        override func mouseUp(with event: NSEvent) {
            hovering = bounds.contains(convert(event.locationInWindow, from: nil))
            held = false
            if hovering { action() }
        }
    }
}

private extension SidebarColors {
    // Arc 1.177 keeps the held word at 82% of its hovered contrast until release, even when dragged out.
    func dividerActionInk(hovering: Bool, held: Bool) -> NSColor {
        held ? textPrimary.multipliedAlpha(0.82) : hovering ? textPrimary : todayClear
    }
}

/// Timings of Tidy on the divider, measured on Arc 1.171 (120 fps capture, 4 Nov 2026).
enum SidebarTidyMetrics {
    /// The squiggle: a sine of 12.75 pt period, 3 pt amplitude, travelling left at 5 periods a
    /// second; the amplitude ramps in and out linearly over 0.4 s (SquiggleDivider's
    /// amplitudeAnimationDuration).
    static let period: CGFloat = 12.75
    static let amplitude: CGFloat = 3
    static let cyclesPerSecond: Double = 5
    static let ramp: TimeInterval = 0.4
    /// One sweep of the broom: tips 31° clockwise from the top of its handle in 0.2 s, holds,
    /// swings 7° past upright and settles, 0.9 s in all.
    static let sweep: TimeInterval = 0.9
}

/// The divider's squiggle (Arc's SquiggleDivider): the line becomes a travelling sine wave
/// while Tidy works and flattens back when it is done.
final class SquiggleLayer: CALayer {
    private let wave = CAShapeLayer()
    private(set) var isShowing = false
    /// Called once the wave has flattened and the straight line can come back.
    var onFlat: (() -> Void)?
    private var width: CGFloat = 0
    var strokeColor: CGColor? {
        get { wave.strokeColor }
        set { wave.strokeColor = newValue }
    }

    override init() {
        super.init()
        masksToBounds = true
        isHidden = true
        actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        wave.fillColor = nil
        wave.lineWidth = DividerRowView.lineThickness
        wave.lineCap = .round
        wave.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "strokeColor": NSNull()]
        addSublayer(wave)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// Spans the line's run, centred on it.
    func place(from x0: CGFloat, to x1: CGFloat, midY: CGFloat) {
        let h = 2 * SidebarTidyMetrics.amplitude + 4
        frame = CGRect(x: x0, y: midY - h / 2, width: x1 - x0, height: h)
        if abs(width - (x1 - x0)) > 0.5 {
            width = x1 - x0
            wave.frame = CGRect(x: 0, y: 0, width: width + 2 * SidebarTidyMetrics.period, height: h)
            if isShowing, wave.animation(forKey: "flatten") == nil { wave.path = path(amplitude: SidebarTidyMetrics.amplitude) }
        }
    }

    /// One point per 0.5 pt, the same count flat or waving, so the path animates point by point.
    private func path(amplitude: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let mid = bounds.height / 2
        let total = width + 2 * SidebarTidyMetrics.period
        var x: CGFloat = 0
        p.move(to: CGPoint(x: 0, y: mid))
        while x <= total {
            p.addLine(to: CGPoint(x: x, y: mid + amplitude * sin(2 * .pi * x / SidebarTidyMetrics.period)))
            x += 0.5
        }
        return p
    }

    func setRunning(_ on: Bool, animated: Bool) {
        let flat = path(amplitude: 0), full = path(amplitude: SidebarTidyMetrics.amplitude)
        if on {
            isShowing = true
            isHidden = false
            wave.removeAnimation(forKey: "flatten")
            wave.path = full
            if animated {
                let grow = CABasicAnimation(keyPath: "path")
                grow.fromValue = flat
                grow.toValue = full
                grow.duration = SidebarTidyMetrics.ramp
                wave.add(grow, forKey: "grow")
            }
            // Leftward travel: the wave slides one period left, over and over. A translation, so the
            // line growing shorter as the Tidy button comes in doesn't move it.
            let travel = CABasicAnimation(keyPath: "transform.translation.x")
            travel.fromValue = 0
            travel.toValue = -SidebarTidyMetrics.period
            travel.duration = 1 / SidebarTidyMetrics.cyclesPerSecond
            travel.repeatCount = .infinity
            wave.add(travel, forKey: "travel")
        } else {
            guard isShowing else { return }
            let finish = { [weak self] in
                guard let self else { return }
                self.isShowing = false
                self.isHidden = true
                self.wave.removeAllAnimations()
                self.onFlat?()
            }
            guard animated else { finish(); return }
            let flatten = CABasicAnimation(keyPath: "path")
            flatten.fromValue = wave.presentation()?.path ?? full
            flatten.toValue = flat
            flatten.duration = SidebarTidyMetrics.ramp
            CATransaction.begin()
            CATransaction.setCompletionBlock { finish() }
            wave.path = flat
            wave.add(flatten, forKey: "flatten")
            CATransaction.commit()
        }
    }
}

/// Arc's SidebarTidyButton: a broom, "Tidy" and a separator before "Clear". The broom sweeps while
/// Tidy works.
final class TidyButton: NSView {
    /// Leave the same space from the separator to the visible ink on either side.
    static let separatorGap: CGFloat = 9
    /// The broom's box is 14 pt; its ink starts 3 pt in.
    static let broomInkInset: CGFloat = 3
    private let broom = CALayer()
    private let broomMask = CALayer()
    private let label = DividerRowView.actionLabel()
    private let bar = CALayer()
    private let action: () -> Void
    private var hovering = false { didSet { tint() } }
    private var held = false { didSet { tint() } }
    private var sweeping = false
    var colors: SidebarColors { didSet { if colors != oldValue { tint() } } }

    init(colors: SidebarColors, action: @escaping () -> Void) {
        self.colors = colors
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        label.stringValue = L10n.tr("Tidy")
        label.sizeToFit()
        addSubview(label)
        broomMask.contents = BroomGlyph.image
        broom.mask = broomMask
        broom.actions = ["backgroundColor": NSNull(), "position": NSNull(), "bounds": NSNull()]
        bar.actions = ["backgroundColor": NSNull(), "position": NSNull(), "bounds": NSNull()]
        layer?.addSublayer(broom)
        layer?.addSublayer(bar)
        frame.size = fittingSize
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.tr("Tidy"))
        _ = ArcTooltipAnchorView.attach(to: self, help: L10n.tr("Organize Today Tabs"))
        tint()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The broom, label and separator share one frame, ending at the separator's right edge.
    override var fittingSize: NSSize {
        NSSize(width: separatorX + separatorWidth, height: max(14, label.frame.height))
    }

    /// The broom's ink ends about 11 pt into its box. "Tidy" starts 5 pt later.
    private static let labelX: CGFloat = 11 + 5 - SidebarText.inset
    private var separatorWidth: CGFloat { 1 / (window?.backingScaleFactor ?? 2) }
    private var separatorX: CGFloat { Self.labelX + label.frame.width - SidebarText.inset + Self.separatorGap }

    override func layout() {
        super.layout()
        let h = bounds.height
        let l = label.frame.size
        // The broom turns about the top of its handle, as a hand holds it.
        let pivot = BroomGlyph.pivot
        broom.anchorPoint = pivot
        broom.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
        broom.position = CGPoint(x: 14 * pivot.x, y: (h - 14) / 2 + 14 * (isFlipped ? 1 - pivot.y : pivot.y))
        broomMask.frame = broom.bounds
        label.frame = NSRect(x: Self.labelX, y: (h - l.height) / 2, width: l.width, height: l.height)
        bar.frame = CGRect(x: bounds.maxX - separatorWidth, y: (h - 12.5) / 2, width: separatorWidth, height: 12.5)
        broomMask.contentsScale = window?.backingScaleFactor ?? 2
    }

    private func tint() {
        // At rest as dim as Clear beside it, as Arc's pair (#1748); Cra had the brighter secondary text.
        let c = colors.dividerActionInk(hovering: hovering || sweeping, held: held)
        label.textColor = c
        broom.backgroundColor = c.cgColor
        bar.backgroundColor = colors.separator.cgColor
    }

    /// Scenarios (#1748): the word's ink, "rest" or "primary".
    var debugInk: String { label.textColor == colors.textPrimary ? "primary" : label.textColor == colors.todayClear ? "rest" : "other" }

    /// Arc's broom while Tidy works: sweep after sweep until the answer is in.
    func setSweeping(_ on: Bool) {
        guard on != sweeping else { return }
        sweeping = on
        if on { held = false }
        tint()
        if on {
            let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            let tip = -31 * CGFloat.pi / 180, past = 7 * CGFloat.pi / 180
            a.values = [0, tip, tip, past, 0]
            a.keyTimes = [0, 0.22, 0.39, 0.72, 1]
            a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear),
                                 CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            a.duration = SidebarTidyMetrics.sweep
            a.repeatCount = .infinity
            broom.add(a, forKey: "sweep")
        } else {
            // Back to upright from wherever the sweep is.
            let now = (broom.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
            broom.removeAnimation(forKey: "sweep")
            let settle = CABasicAnimation(keyPath: "transform.rotation.z")
            settle.fromValue = now
            settle.toValue = 0
            settle.duration = 0.25
            settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
            broom.add(settle, forKey: "settle")
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override var mouseDownCanMoveWindow: Bool { false }
    // Faded out, it is hidden rather than removed (AppKit's hitTest skips hidden views, an override has to say so).
    override func hitTest(_ point: NSPoint) -> NSView? { !isHiddenOrHasHiddenAncestor && frame.contains(point) ? self : nil }
    override func viewDidHide() { held = false; hovering = false }
    override func mouseDown(with event: NSEvent) { held = !sweeping }
    override func mouseUp(with event: NSEvent) {
        hovering = bounds.contains(convert(event.locationInWindow, from: nil))
        held = false
        if hovering && !sweeping { action() }
    }
    override func accessibilityPerformPress() -> Bool {
        if !sweeping { action() }
        return true
    }
}

/// Tidy's tilted broom. The rounded band and the four bristle tips are separate silhouettes in a 14 pt box.
enum BroomGlyph {
    /// The centre of the handle's cap, in the image's unit square (y up).
    static let pivot = CGPoint(x: 10 / 14, y: 1 - 1.8 / 14)

    static let image: NSImage = {
        let img = NSImage(size: NSSize(width: 14, height: 14), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            // Draw upright about the handle's axis, then tilt the whole broom together.
            context.translateBy(x: 10.2, y: 1.05)
            context.rotate(by: 17.4 * .pi / 180)
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(CGPath(roundedRect: CGRect(x: -0.8, y: 0, width: 1.6, height: 7.8), cornerWidth: 0.8,
                                   cornerHeight: 0.8, transform: nil))
            context.addPath(CGPath(roundedRect: CGRect(x: -2.95, y: 7.02, width: 5.9, height: 1.2), cornerWidth: 0.6,
                                   cornerHeight: 0.6, transform: nil))
            context.fillPath()

            let bristles = CGMutablePath()
            let top: CGFloat = 8.57, bottom: CGFloat = 11.55
            let upperRight = CGPoint(x: 3.03, y: top), lowerRight = CGPoint(x: 4.38, y: bottom)
            let upperLeft = CGPoint(x: -3.03, y: top), lowerLeft = CGPoint(x: -4.38, y: bottom)
            let start = CGPoint(x: 0, y: top)
            bristles.move(to: start)
            bristles.addArc(tangent1End: upperRight, tangent2End: lowerRight, radius: 0.38)
            bristles.addArc(tangent1End: lowerRight, tangent2End: lowerLeft, radius: 0.68)
            // The left cut opens wider toward the bottom and leaves a narrower outside bristle.
            let cuts: [(left: CGFloat, tip: CGPoint, right: CGFloat)] = [
                (1.14, CGPoint(x: 1.57, y: 10.64), 1.94),
                (-0.86, CGPoint(x: -0.56, y: 10.67), -0.15),
                (-3.01, CGPoint(x: -2.57, y: 10.68), -1.92),
            ]
            for cut in cuts {
                let right = CGPoint(x: cut.right, y: bottom), left = CGPoint(x: cut.left, y: bottom)
                bristles.addArc(tangent1End: right, tangent2End: cut.tip, radius: 0.13)
                bristles.addArc(tangent1End: cut.tip, tangent2End: left, radius: 0.12)
                bristles.addArc(tangent1End: left, tangent2End: lowerLeft, radius: 0.13)
            }
            bristles.addArc(tangent1End: lowerLeft, tangent2End: upperLeft, radius: 0.68)
            bristles.addArc(tangent1End: upperLeft, tangent2End: start, radius: 0.38)
            bristles.closeSubpath()
            context.addPath(bristles)
            context.fillPath()
            return true
        }
        img.isTemplate = true
        return img
    }()
}

// MARK: - Tab group header

struct GroupHeaderRowModel: Equatable {
    var id: UUID
    var title: String
    /// Settings ▸ Tabs ▸ "Open folders on cards" (#1093): the group opens and closes as a folder does.
    var cards = false
    var expanded = true
    /// Closed with its open tab kept in sight (FolderPeek): the glyph's three dots, as a folder's.
    var peeked = false
    /// The folder glyph's tones, the space's own (SpacePalette.folderColors), so a theme that moves them redraws it.
    var tint: NSColor
    var fill: NSColor
    var back: NSColor
    /// On cards: the color of its card, name and chevron (GroupColor.drawn). Neutral with cards off.
    var color = GroupColor.neutral
}

/// Arc's TabGroupHeaderCellView: a group's name over its tabs in Today (13 pt semibold in the space
/// header's tone, at the tabs' icon inset, a tab row's height). Hovered, it offers "Create Folder"
/// and "Close tab group"; its menu has "Remove header". Arc 1.171, offline copy, 4 Nov 2026.
/// On Open folders on cards (#1093) the folder glyph comes before the name, and a click on the row opens or closes the
/// group as one on a folder's row does. The header is then Dia's, as a folder's is (TabGroupCards.header): the name in
/// semibold at the tabs' text size where a folder's name sits and in its tone, and the chevron after it.
final class GroupHeaderRowView: SidebarRowView {
    private(set) var model: GroupHeaderRowModel?
    private let titleLabel = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private var buttons: [SidebarGlyphButton] = []
    private var header = TabGroupCards.header(.tidyTabs, expanded: true, cards: false)
    private var glyph: FolderGlyphView?
    private var chevron: GroupChevronView?

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        addSubview(titleLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ m: GroupHeaderRowModel) {
        guard m != model else { return }
        // The same group opening or closing turns its glyph, as a folder's turns; a row taking another group doesn't.
        let toggled = model.map { $0.id == m.id && $0.expanded != m.expanded } ?? false
        let cardsChanged = (model?.cards ?? false) != m.cards
        model = m
        if toggled, m.expanded { FolderPreviewController.shared.folderDidExpand(m.id) }
        header = TabGroupCards.header(.tidyTabs, expanded: m.expanded, cards: m.cards)
        titleLabel.stringValue = m.title
        let tone = m.color.titleColor(dark: colors.isDark)
        titleLabel.textColor = m.cards ? tone ?? colors.textPrimary : colors.sectionTitle
        if cardsChanged {
            titleLabel.font = .systemFont(ofSize: m.cards ? CraMetrics.titleSize : 13, weight: .semibold)
            // The header's buttons follow it: the ones showing go, and a pointer resting on the row gets them again.
            buttons.forEach { $0.removeFromSuperview() }
            buttons = []
            hoverChanged()
        }
        setAccessibilityLabel(m.title)
        showHeaderMark(m, animated: toggled && window != nil)
        chevron = GroupChevronView.update(chevron, header.chevron, in: self, tone: tone ?? colors.textTertiary)
        refreshAccessibilityState(m)
        refreshBackground()
        needsLayout = true
    }

    /// A Tidy Tabs group lives only in Today's top level, on no card.
    override func boxLevel() -> Int? { header.showsBox(color: boxColor, hovered: isHovered) ? 0 : nil }

    override var boxColor: GroupColor { model?.color ?? .neutral }

    /// Closed, which only cards allow, it lists its tabs in the preview as a closed folder does.
    override var previewFolderID: UUID? { model.flatMap { $0.expanded ? nil : $0.id } }

    /// On cards, the folder glyph before the name, open or closed with the group, in the space's folder tones; with
    /// cards off, Arc's header has none.
    private func showHeaderMark(_ m: GroupHeaderRowModel, animated: Bool) {
        guard header.icon else {
            glyph?.removeFromSuperview()
            glyph = nil
            return
        }
        let g = glyph ?? FolderGlyphView(frame: NSRect(x: 0, y: 0, width: CraMetrics.favicon, height: 20))
        g.show(expanded: m.expanded, peeked: m.peeked && header.peekDots, tint: m.tint, fillColor: m.fill, backColor: m.back,
               motion: animated ? .standard : nil)
        if g.superview !== self { addSubview(g) }
        glyph = g
    }

    /// On cards the row reads as a folder's does (#1084): a button, open or closed, with the action that turns it the
    /// other way. With cards off it is Arc's header, static text.
    private func refreshAccessibilityState(_ m: GroupHeaderRowModel) {
        setAccessibilityRole(m.cards ? .button : .staticText)
        setAccessibilityExpanded(m.cards && m.expanded)
        guard m.cards else { return setAccessibilityCustomActions([]) }
        let action = SidebarRowAccessibility.folderAction(expanded: m.expanded)
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: action.title) { [weak self] in
            guard let self, let id = self.model?.id, let list = self.list else { return false }
            list.store.setExpanded(id, action.opens, window: list.ui.windowID)
            return true
        }])
    }

    /// cra://debug?groupRows=: the glyph this header draws, "open", "closed" or "none".
    var debugGlyph: String {
        guard let model, glyph?.superview === self else { return "none" }
        return model.expanded ? "open" : "closed"
    }

    override func setColors(_ c: SidebarColors) {
        guard c != colors else { return }
        super.setColors(c)
        for b in buttons { b.colors = c }
        if let m = model { model = nil; apply(m) }
    }

    override func hoverChanged() {
        super.hoverChanged()
        if isHovered, buttons.isEmpty, let m = model, let list {
            let id = m.id
            // On cards Create Group, as cards draw the folder it makes as a group (TabGroupEdits.createFolderHelp).
            let folder = SidebarGlyphButton(symbol: "folder.badge.plus", size: 26, iconSize: 13, weight: .regular,
                                            help: TabGroupEdits.createFolderHelp(cards: m.cards), colors: colors) { [weak list] in
                guard let list, let f = list.store.folderFromGroup(id) else { return }
                list.store.setExpanded(f.id, true, window: list.ui.windowID)
            }
            let close = SidebarGlyphButton(symbol: "xmark", size: 26, iconSize: 13, help: "", colors: colors) { [weak list] in
                list?.closeTabGroup(id)
            }
            close.setCloseMark(minus: false, help: L10n.tr("Close tab group"))
            buttons = (header.createFolder ? [folder] : []) + (header.close ? [close] : [])
            buttons.forEach(addSubview)
            needsLayout = true
        } else if !isHovered, !buttons.isEmpty {
            buttons.forEach { $0.removeFromSuperview() }
            buttons = []
            // The name takes back the room the buttons had: it stayed cut short ("Mu…") until the sidebar was shown
            // again (#1479).
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        // Arc: the ✕ ends 5 pt in from the row, the folder button right before it.
        var right = bounds.width - 5
        for b in buttons.reversed() {
            b.frame = NSRect(x: right - b.size.width, y: (h - b.size.height) / 2, width: b.size.width, height: b.size.height)
            right = b.frame.minX
        }
        var x = CraMetrics.rowLeading
        if let g = glyph {
            // Where a folder's glyph and name sit (FolderRowView).
            g.frame = NSRect(x: x, y: (h - 20) / 2, width: CraMetrics.favicon, height: 20)
            x += CraMetrics.favicon + 11
        }
        let th = titleLabel.intrinsicContentSize.height
        titleLabel.frame = NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: max(0, right - 8 - x) + 2 * SidebarText.inset, height: th)
        chevron?.place(after: titleLabel, x: x, room: max(0, right - 8 - x), height: h)
    }

    /// On cards a click opens or closes the group, as one on a folder's glyph does; Arc's header takes no click.
    override func click(_ event: NSEvent, at point: NSPoint) { _ = toggle() }

    /// On cards the row reads as a button, and VoiceOver's press on it is a click; Arc's header, static text, takes none.
    override func accessibilityPerformPress() -> Bool { toggle() }

    private func toggle() -> Bool {
        guard let m = model, m.cards, let list else { return false }
        // The store's state, not the row's: two quick clicks can both come before the row redraws.
        list.store.setExpanded(m.id, FolderPeek.clickOpens(expanded: list.store.isExpanded(m.id, window: list.ui.windowID)), window: list.ui.windowID)
        return true
    }

    override func contextMenu(at point: NSPoint) -> NSMenu? {
        guard let m = model, let list else { return nil }
        return SidebarMenus.tabGroup(m.id, list: list)
    }

    /// cra://debug?groupColors=: the name, the tone its label draws in, its chevron's, the fill of the box the pointer
    /// gives a closed group and the fill of the one it draws at rest, read from the row with the pointer put on it and
    /// taken away for the moment of the readout.
    var debugTones: (title: String, name: NSColor?, chevron: NSColor?, box: NSColor?, rest: NSColor?)? {
        guard let m = model else { return nil }
        let resting = isHovered
        isHovered = false
        let rest = debugBoxFill
        isHovered = true
        let box = debugBoxFill
        isHovered = resting
        return (m.title, titleLabel.textColor, chevron?.debugTone, box, rest)
    }

    /// cra://debug?groupNamesAfterHover= (#1479): the name's width back after the pointer came and went.
    var debugNameAfterHover: String? { model.map { GroupNameHoverReadout.line($0.title, row: self, label: titleLabel) } }

    /// cra://debug?groupHeaders=: this header as drawn (GroupChevronView.readout), its hover buttons read from the row
    /// with the pointer put on it for the moment of the readout.
    var debugHeader: String? {
        guard let m = model else { return nil }
        let resting = isHovered
        isHovered = true
        let hover = (drawsBox ? ["box"] : []) + buttons.map(\.debugSymbol)
        isHovered = resting
        return GroupChevronView.readout(m.title, dia: header.chevron != nil, icon: glyph, label: titleLabel, chevron: chevron,
                                        row: self, count: false, hover: hover)
    }

    /// cra://debug?pressGroupClose=: the ✕ under the pointer pressed, as a click on it does. False when the row has none.
    func debugPressClose() -> Bool {
        let resting = isHovered
        isHovered = true
        let close = header.close ? buttons.last : nil
        close?.action()
        isHovered = resting
        return close != nil
    }
}

/// cra://debug?groupNamesAfterHover= (#1479): "<title>=kept" when a group header's name is as wide after the pointer came
/// onto its row and left as before, laid out as AppKit lays it out (only what asked for layout), else "<title>=narrowed".
@MainActor
enum GroupNameHoverReadout {
    static func line(_ title: String, row: SidebarRowView, label: NSTextField) -> String {
        let resting = row.isHovered
        row.isHovered = false
        row.layoutSubtreeIfNeeded()
        let before = label.frame.width
        row.isHovered = true
        row.layoutSubtreeIfNeeded()
        row.isHovered = false
        row.layoutSubtreeIfNeeded()
        let after = label.frame.width
        row.isHovered = resting
        row.layoutSubtreeIfNeeded()
        return "\(title)=" + (after < before - 0.5 ? "narrowed" : "kept")
    }
}

/// Dia's chevron right after a group's name, on Open folders on cards (TabGroupCards.Header.chevron): ⌄ open, › closed,
/// 9 pt semibold in the tertiary tone, or the name's in a group with a color (GroupColor), 4 pt after the text. The name's frame is only as wide as its text, so the chevron
/// follows the name. A click on it is the row's. The tone shows through the glyph on a layer, as Tidy's broom does.
final class GroupChevronView: NSView {
    static let gap: CGFloat = 4
    /// Each direction, rasterized once into a box of whole points: only its alpha shows, through the colour of `ink`.
    private static let openImage = glyph("chevron.down")
    private static let closedImage = glyph("chevron.right")
    private(set) var shown: TabGroupCards.Header.Chevron = .open
    private let ink = CALayer()
    private let inkMask = CALayer()
    /// The name's text width, measured once per name and font instead of on every layout pass.
    private var measured: (text: String, font: NSFont?, width: CGFloat)?

    private static func glyph(_ name: String) -> NSImage {
        let symbol = SidebarSymbols.image(name, size: 9, weight: .semibold)
        let s = symbol?.size ?? .zero
        let img = NSImage(size: NSSize(width: ceil(s.width), height: ceil(s.height)), flipped: false) { rect in
            symbol?.draw(in: NSRect(x: 0, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            return true
        }
        img.isTemplate = true
        return img
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        ink.mask = inkMask
        layer?.addSublayer(ink)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The chevron `chevron` asks for in `row`, in `tone`: `view` redrawn, a new one, or none.
    static func update(_ view: GroupChevronView?, _ chevron: TabGroupCards.Header.Chevron?, in row: NSView, tone: NSColor) -> GroupChevronView? {
        guard let chevron else {
            view?.removeFromSuperview()
            return nil
        }
        let v = view ?? GroupChevronView()
        v.shown = chevron
        let image = chevron == .open ? openImage : closedImage
        v.setFrameSize(image.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        v.inkMask.contents = image
        v.ink.backgroundColor = tone.cgColor
        CATransaction.commit()
        v.needsLayout = true
        if v.superview !== row { row.addSubview(v) }
        return v
    }

    /// Whole pixels, as FolderGlyphView's `px()`: a dragged sidebar width cuts a long name at a fractional point.
    private func px(_ v: CGFloat) -> CGFloat {
        let scale = window?.backingScaleFactor ?? 2
        return (v * scale).rounded() / scale
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        // The row places the chevron again, on the new scale's pixels.
        superview?.needsLayout = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ink.frame = bounds
        inkMask.frame = ink.bounds
        inkMask.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }

    /// Narrows `title`, whose text starts at `x`, to its text and puts the chevron after it, the two within `room`
    /// points: a long name is cut short before the chevron.
    func place(after title: NSTextField, x: CGFloat, room: CGFloat, height h: CGFloat) {
        let name = title.stringValue, font = title.font
        if measured?.text != name || measured?.font != font {
            measured = (name, font, ceil(title.attributedStringValue.size().width))
        }
        let text = px(max(0, min(measured?.width ?? 0, room - Self.gap - frame.width)))
        title.frame = NSRect(x: x - SidebarText.inset, y: title.frame.minY, width: text + 2 * SidebarText.inset, height: title.frame.height)
        frame = NSRect(x: px(x + text + Self.gap), y: px((h - frame.height) / 2), width: frame.width, height: frame.height)
    }

    /// cra://debug?groupColors=: the tone the chevron is drawn in, read from its layer.
    var debugTone: NSColor? { ink.backgroundColor.flatMap(NSColor.init(cgColor:)) }

    /// A click near the chevron, a gap's width either side of it.
    func takes(_ point: NSPoint) -> Bool { !isHidden && point.x >= frame.minX - Self.gap && point.x <= frame.maxX + Self.gap }

    /// "<title>[<arc|dia> icon=<0|1|1+dots> <weight> <pt> h<row height> chevron=<none|open+<gap>|closed+<gap>>
    /// count=<0|1> hover=<none|parts>]": a group's header as its row draws it, Arc's or Dia's, with Arc's peek dots in its
    /// glyph and the gap in points from the name's text to the chevron. `count` and `hover` are what the row's own views
    /// show with the pointer put on it: the tab count, and Dia's box ("box") and the buttons' symbols
    /// (SidebarGlyphButton.debugSymbol).
    static func readout(_ title: String, dia: Bool, icon: NSView?, label: NSTextField, chevron: GroupChevronView?, row: NSView,
                        count: Bool, hover: [String]) -> String {
        let weights: [(String, NSFont.Weight)] = [("regular", .regular), ("medium", .medium), ("semibold", .semibold), ("bold", .bold)]
        let font = label.font
        let weight = font.flatMap { f in weights.first { NSFont.systemFont(ofSize: f.pointSize, weight: $0.1) == f }?.0 } ?? "other"
        let iconShown = icon.map { $0.superview === row && !$0.isHidden } ?? false
        let dots = (icon as? FolderGlyphView)?.showsDots == true ? "+dots" : ""
        let shown = chevron.map { c in
            "\(c.shown == .open ? "open" : "closed")+\(Int((c.frame.minX - (label.frame.maxX - SidebarText.inset)).rounded()))"
        } ?? "none"
        return "\(title)[\(dia ? "dia" : "arc") icon=\(iconShown ? 1 : 0)\(dots) \(weight) \(Int(font?.pointSize ?? 0)) h\(Int(row.bounds.height))"
            + " chevron=\(shown) count=\(count ? 1 : 0) hover=\(hover.isEmpty ? "none" : hover.joined(separator: ","))]"
    }
}

/// cra://debug?groupIcons=: "<title>=<icon>", a folder header's icon named from the picture its row draws, not from the
/// rule that chose it (GroupIcon), so a scenario checks what shows: "folder" for Arc's glyph, "empty" for an empty
/// group's slot, "globe" for the globe drawn while no picture is on hand, "picked:<emoji|symbol|image>" for the picture of
/// the icon picked for the group, "tab:<title>" for the picture a tab's own row draws (the first tab in the group with
/// that picture), and "other" for a picture of none of them.
@MainActor
enum GroupIconReadout {
    static func line(_ title: String, group: UUID, glyph: NSView, favicon: SidebarFaviconView?, row: NSView,
                     list: SpaceListView?) -> String {
        func shown(_ v: NSView?) -> Bool { v.map { $0.superview === row && !$0.isHidden } ?? false }
        guard !shown(glyph) else { return "\(title)=folder" }
        guard let f = favicon, shown(f) else { return "\(title)=none" }
        guard !f.showsEmptyGroup else { return "\(title)=empty" }
        guard let picture = f.drawnPicture else { return "\(title)=globe" }
        guard let list, let item = list.store.item(group) else { return "\(title)=other" }
        if let key = item.groupIconKey, list.favicons.image(forKey: key) === picture {
            let kinds = [(TabCustomIcon.emojiPrefix, "emoji"), (TabCustomIcon.symbolPrefix, "symbol")]
            return "\(title)=picked:" + (kinds.first { key.hasPrefix($0.0) }?.1 ?? "image")
        }
        for tab in list.store.tabs(under: group) {
            guard let t = tab.tab else { continue }
            let drawn: NSImage?
            switch GroupIcon.row(tab.id, t) {
            case .easel: drawn = SpaceListView.easelGlyph
            case .tab(_, let key): drawn = list.favicons.image(forKey: key)
            case .folder, .picked, .empty: drawn = nil
            }
            if drawn === picture { return "\(title)=tab:\(tab.displayTitle)" }
        }
        return "\(title)=other"
    }
}

/// "Drop to Pin": an empty pinned list opens a target while a drag is on.
final class PinPlaceholderRowView: SidebarRowView {
    private let border = CAShapeLayer()
    private let icon = NSImageView()
    private let label = NSTextField.sidebarLabel(size: 12, weight: .medium)
    private var active = false

    override init(key: SpaceListView.RowKey, list: SpaceListView, colors: SidebarColors) {
        super.init(key: key, list: list, colors: colors)
        border.fillColor = nil
        border.lineWidth = 1
        border.lineDashPattern = [4, 3]
        layer?.addSublayer(border)
        icon.image = SidebarSymbols.image("pin", size: 11, weight: .semibold)
        icon.imageScaling = .scaleNone
        label.stringValue = L10n.tr("Drop to Pin")
        addSubview(icon)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(active: Bool) {
        self.active = active
        refresh()
    }

    override func setColors(_ c: SidebarColors) {
        super.setColors(c)
        refresh()
    }

    override func baseFill() -> NSColor { active ? colors.hoverFill : .clear }

    private func refresh() {
        border.strokeColor = colors.textTertiary.withAlphaComponent(active ? 0.6 : 0.3).cgColor
        icon.contentTintColor = colors.textSecondary
        label.textColor = colors.textSecondary
        refreshBackground()
    }

    override func layout() {
        super.layout()
        border.frame = bounds
        border.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: CraMetrics.rowCorner, cornerHeight: CraMetrics.rowCorner, transform: nil)
        let ls = label.intrinsicContentSize
        let w = 14 + 6 + ls.width
        let x = (bounds.width - w) / 2
        icon.frame = NSRect(x: x, y: 0, width: 14, height: bounds.height)
        label.frame = NSRect(x: x + 20, y: (bounds.height - ls.height) / 2, width: ls.width, height: ls.height)
    }
}

private extension NSColor {
    /// The colour with its alpha scaled, for a faded row (UnloadedTabFade); 1 returns it as it is.
    func multipliedAlpha(_ f: Double) -> NSColor { f >= 1 ? self : withAlphaComponent(alphaComponent * f) }
}

extension TidyButton: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
    }
}

/// Its own tracking area already starts from the pointer; the sweep after the sidebar's slide re-checks it (#1546).
extension SidebarGlyphButton: PointerHovering {
    var pointerHoverRect: NSRect { hitOutset > 0 ? hitArea : PointerInside.hoverRect(bounds: bounds, visible: visibleRect) }
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        if hovering != inside { hovering = inside }
    }
}
