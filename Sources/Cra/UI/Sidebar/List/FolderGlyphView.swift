import AppKit

struct SidebarRowMotion {
    let duration: TimeInterval
    let timing: CAMediaTimingFunction

    static let standard = SidebarRowMotion(duration: 0.25, timing: CAMediaTimingFunction(name: .default))
}

/// An image printed on the folder's front panel, independent of its source or folder type.
struct FolderEmblem: Equatable {
    enum Coloring { case template, original }

    var image: NSImage
    var coloring: Coloring = .original
    var relativeSize: CGFloat? = nil
    /// Alone in the glyph's place, the folder not drawn (More folder icons' Replace Folder, FolderIconLook).
    var replacesFolder = false

    fileprivate func sourceImage() -> CGImage? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        var proposedRect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil)
    }
}

/// Arc's folder glyph (FolderIconView, read from Arc 1.171's binary): a back panel with the tab
/// and a front panel, both hinged at the bottom-left corner. Opening turns them toward you in
/// perspective, the front tipping forward and the back leaning away, each shaded darker as it
/// turns. The list supplies the duration and curve so the glyph and rows move together. An optional emblem turns
/// with the front, or stands alone in the glyph's 16 pt square in place of the folder (`FolderEmblem.replacesFolder`).
final class FolderGlyphView: NSView {
    /// Arc fixes the glyph at 16 × 16 pt.
    static let side: CGFloat = 16
    private let icon = CALayer()
    private let back = CAShapeLayer()
    private let backShade = CAGradientLayer()
    private let backShadeMask = CAShapeLayer()
    private let frontHolder = CALayer()
    private let front = CALayer()
    private let frontPanel = CAShapeLayer()
    private let frontShade = CAGradientLayer()
    private let frontShadeMask = CAShapeLayer()
    /// The back panel shows only outside the front one. Theme folders are opaque (FolderTones), so
    /// the front hides the back's outline anyway; the White and Black icon styles fill with
    /// translucent tones, and without this an open folder showed the back's edges through the
    /// front. The mask is the front panel's shape cut out of a larger square, turned with the
    /// front's own transform so it moves with it.
    private let backHolder = CALayer()
    private let frontHole = CAShapeLayer()
    private let mark = CALayer()
    private let markMask = CALayer()
    /// The emblem in place of the folder.
    private let alone = CALayer()
    private let aloneMask = CALayer()
    private var emblem: FolderEmblem?
    private var emblemTint = NSColor.labelColor
    private var renderedImage: NSImage?
    private var emblemContents: CGImage?
    /// Arc's peeked folder (FolderPeek): three 2 pt dots on a 4 pt pitch in the closed body.
    private let dots = CAShapeLayer()
    private var expanded = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Arc: black from clear to 0.36 across the back, to 0.15 across the front.
        backShade.colors = [NSColor.black.withAlphaComponent(0).cgColor, NSColor.black.withAlphaComponent(0.36).cgColor]
        backShade.startPoint = CGPoint(x: 0, y: 0)
        backShade.endPoint = CGPoint(x: 0.6, y: 1)
        backShade.mask = backShadeMask
        frontShade.colors = [NSColor.black.withAlphaComponent(0).cgColor, NSColor.black.withAlphaComponent(0.15).cgColor]
        frontShade.startPoint = CGPoint(x: 0.1, y: 0)
        frontShade.endPoint = CGPoint(x: 0.9, y: 1)
        frontShade.mask = frontShadeMask
        back.addSublayer(backShade)
        front.addSublayer(frontPanel)
        // The mark is in the panel's local coordinates, so its perspective, hinge and animation
        // come from the panel. Shading covers the printed mark as well as the folder's surface.
        front.addSublayer(mark)
        front.addSublayer(frontShade)
        for l in [back, front, frontHole] as [CALayer] {
            // Hinged on the bottom-left corner.
            l.anchorPoint = CGPoint(x: 0, y: 1)
        }
        frontHole.fillRule = .evenOdd
        frontHole.fillColor = NSColor.black.cgColor
        backHolder.addSublayer(back)
        backHolder.mask = frontHole
        icon.addSublayer(backHolder)
        // Under the panels, which Replace Folder hides.
        icon.insertSublayer(alone, at: 0)
        // Composite the tilted front on a flat layer above the masked back so the back cannot cover its stroke.
        frontHolder.addSublayer(front)
        icon.addSublayer(frontHolder)
        layer?.addSublayer(icon)
        layer?.addSublayer(dots)
        for l in [mark, markMask, alone, aloneMask] { l.contentsGravity = .resizeAspect }
        apply(motion: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// cra://debug?groupHeaders=: Arc's three dots show.
    var showsDots: Bool { !dots.isHidden }

    var debugTurnAnimation: CAAnimation? { front.animation(forKey: "transform") }

    /// cra://debug?folderGlyphs=: "folder" with nothing on its front, "inside" with an emblem printed on the front, or
    /// "replaced" for an emblem alone in the folder's place, read from the layers as drawn.
    var debugEmblem: String {
        func drawn(_ l: CALayer) -> Bool { !l.isHidden && (l.contents != nil || l.mask?.contents != nil) }
        if drawn(alone), backHolder.isHidden, front.isHidden { return "replaced" }
        return !front.isHidden && drawn(mark) ? "inside" : "folder"
    }

    func show(expanded: Bool, peeked: Bool = false, emblem: FolderEmblem? = nil, tint: NSColor,
              fillColor: NSColor, backColor: NSColor? = nil, motion: SidebarRowMotion? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.fillColor = (backColor ?? fillColor).cgColor
        frontPanel.fillColor = fillColor.cgColor
        for l in [back, frontPanel] { l.strokeColor = tint.cgColor }
        self.emblem = emblem
        emblemTint = tint
        let replaced = emblem?.replacesFolder == true
        backHolder.isHidden = replaced
        front.isHidden = replaced
        alone.isHidden = !replaced
        mark.isHidden = emblem == nil || replaced
        dots.isHidden = !peeked || expanded || emblem != nil
        dots.fillColor = tint.cgColor
        CATransaction.commit()
        needsLayout = true
        guard expanded != self.expanded else { return }
        self.expanded = expanded
        apply(motion: motion)
    }

    /// Arc's per-state transforms: perspective m34 −0.00291, 3 pt to the right, 32° about the
    /// vertical axis, then the back 28° and the front −30° about the horizontal one.
    private func apply(motion: SidebarRowMotion?) {
        CATransaction.begin()
        CATransaction.setDisableActions(motion == nil)
        if let motion {
            CATransaction.setAnimationDuration(motion.duration)
            CATransaction.setAnimationTimingFunction(motion.timing)
        }
        let open = expanded
        var t = CATransform3DIdentity
        t.m34 = -0.0029129464
        t = CATransform3DTranslate(t, open ? 3 : 0, 0, 0)
        t = CATransform3DRotate(t, open ? 32 * .pi / 180 : 0, 0, 1, 0)
        back.transform = CATransform3DRotate(t, open ? 28 * .pi / 180 : 0, 1, 0, 0)
        front.transform = CATransform3DRotate(t, open ? -30 * .pi / 180 : 0, 1, 0, 0)
        frontHole.transform = front.transform
        frontShade.opacity = open ? 1 : 0
        backShade.opacity = open ? 1 : 0.2
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        func px(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        let w = Self.side, h = Self.side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for imageLayer in [icon, backHolder, back, backShade, backShadeMask, frontHolder, front, frontPanel,
                           frontShade, frontShadeMask, frontHole, mark, markMask, alone, aloneMask, dots] {
            imageLayer.contentsScale = scale
        }
        icon.frame = CGRect(x: px((bounds.width - w) / 2), y: px((bounds.height - h) / 2), width: w, height: h)
        let r = (w / 7).rounded()
        let tabH = px((h * 0.25).rounded())
        let t = (tabH / 1.5).rounded(.down)
        let line = px(1.25)
        // The back panel with its tab (the view is flipped: y runs down).
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r, y: 0))
        path.addLine(to: CGPoint(x: px(0.41 * w), y: 0))
        path.addLine(to: CGPoint(x: px(0.58 * w), y: t))
        path.addLine(to: CGPoint(x: w - r, y: t))
        path.addArc(center: CGPoint(x: w - r, y: t + r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        path.addLine(to: CGPoint(x: w, y: h - r))
        path.addArc(center: CGPoint(x: w - r, y: h - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: r, y: h))
        path.addArc(center: CGPoint(x: r, y: h - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
        path.addLine(to: CGPoint(x: 0, y: r))
        path.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: false)
        path.closeSubpath()
        let backFrame = CGRect(x: 0, y: 0, width: w, height: h)
        back.bounds = CGRect(origin: .zero, size: backFrame.size)
        back.position = CGPoint(x: backFrame.minX, y: backFrame.maxY)
        back.path = path
        back.lineWidth = line
        backShade.frame = back.bounds
        backShadeMask.frame = back.bounds
        backShadeMask.path = path
        frontHolder.frame = icon.bounds
        let frontFrame = CGRect(x: 0, y: tabH, width: w, height: h - tabH)
        front.bounds = CGRect(origin: .zero, size: frontFrame.size)
        front.position = CGPoint(x: frontFrame.minX, y: frontFrame.maxY)
        let panel = CGPath(roundedRect: front.bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        frontPanel.frame = front.bounds
        frontPanel.path = panel
        frontPanel.lineWidth = line
        frontShade.frame = front.bounds
        frontShadeMask.frame = front.bounds
        frontShadeMask.path = panel
        layoutEmblem()
        // In the holder's space (the icon's), everything but the front panel; the margin keeps the
        // turned square over the whole glyph.
        backHolder.frame = CGRect(x: 0, y: 0, width: w, height: h)
        frontHole.bounds = front.bounds
        frontHole.position = front.position
        let hole = CGMutablePath()
        hole.addRect(front.bounds.insetBy(dx: -w, dy: -h))
        hole.addPath(panel)
        frontHole.path = hole
        // In the front panel, on whole points so each dot is two pixels square at 1x.
        dots.frame = bounds
        let dotPath = CGMutablePath()
        let y = (icon.frame.minY + frontFrame.midY).rounded(.down) - 1
        for i in -1...1 { dotPath.addEllipse(in: CGRect(x: (bounds.width / 2).rounded(.down) + CGFloat(i) * 4 - 1, y: y, width: 2, height: 2)) }
        dots.path = dotPath
        CATransaction.commit()
    }

    private func layoutEmblem() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let replaced = emblem?.replacesFolder == true
        let shorterSide = min(front.bounds.width, front.bounds.height)
        let side: CGFloat
        if replaced {
            side = Self.side
        } else if let relativeSize = emblem?.relativeSize {
            side = shorterSide * min(1, max(0, relativeSize))
        } else {
            side = max(0, shorterSide - 2.5)
        }
        func clear(_ l: CALayer, _ mask: CALayer) {
            l.contents = nil
            l.mask = nil
            mask.contents = nil
            l.backgroundColor = nil
        }
        guard let emblem, side > 0 else {
            clear(mark, markMask)
            clear(alone, aloneMask)
            emblemContents = nil
            renderedImage = nil
            return
        }
        // Printed on the front panel, in its coordinates so it turns with it; or alone in the icon's square.
        let (shown, shownMask) = replaced ? (alone, aloneMask) : (mark, markMask)
        replaced ? clear(mark, markMask) : clear(alone, aloneMask)
        shown.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        shown.position = replaced ? CGPoint(x: Self.side / 2, y: Self.side / 2) : CGPoint(x: front.bounds.midX, y: front.bounds.midY)
        shownMask.frame = shown.bounds
        if emblem.image != renderedImage {
            emblemContents = emblem.sourceImage()
            renderedImage = emblem.image
        }
        switch emblem.coloring {
        case .template:
            shown.contents = nil
            shownMask.contents = emblemContents
            shown.mask = shownMask
            shown.backgroundColor = emblemContents == nil ? nil : emblemTint.cgColor
        case .original:
            shown.mask = nil
            shownMask.contents = nil
            shown.backgroundColor = nil
            shown.contents = emblemContents
        }
    }
}
