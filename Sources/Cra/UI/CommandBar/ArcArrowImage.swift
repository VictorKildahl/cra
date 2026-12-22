import AppKit

/// Arc's arrow on the command bar's tiles (CommandBarType.Arrow, #1759): the trailing "Switch to Tab" tile and a space
/// row's leading tile. SF's `arrow.right` at 17 pt medium was a third wider, its head shorter than its shaft.
enum ArcArrowImage {
    /// The tile's side: the image fills the tile, the arrow centred on it.
    static let side: CGFloat = 24

    /// A template image, tinted by the image view as the symbol was.
    @MainActor static let image: NSImage = {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.addPath(CommandBarType.Arrow.path(centre: CGPoint(x: side / 2, y: side / 2)))
            cg.setLineWidth(CommandBarType.Arrow.line)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.setStrokeColor(NSColor.black.cgColor)
            cg.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

extension NSFont.Weight {
    /// The weight a CraCore type rule names.
    init(_ weight: CommandBarType.Weight) {
        switch weight {
        case .regular: self = .regular
        case .medium: self = .medium
        case .semibold: self = .semibold
        }
    }
}
