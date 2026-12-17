import CoreGraphics

/// The page card's stand-in fill: the page's colour where the page will be, shown until the page window paints
/// (a tab restored, slept or not loaded yet) and under it afterwards.
///
/// The page window rounds the card's corners itself, anti-aliased. A fill of the same shape reaching the card's
/// edge shows through those corner pixels as a light rim, so the rounded part of the fill keeps 1 pt inside the
/// card: the same radius on the inset rect stays inside the page's curve.
public enum PageFill {
    public struct Frames: Equatable, Sendable {
        /// The fill with the card's round, 1 pt inside every edge.
        public var round: CGRect
        /// The full-width band between the rounded corners, where the page's edges are straight and opaque.
        /// Nil on a square card, whose `round` already reaches every edge.
        public var sides: CGRect?
    }

    /// - Parameters:
    ///   - page: the page's area in the card (the card's width, under the toolbar).
    ///   - cornerRadius: the card's round; 0 when it fills the window.
    ///   - toolbar: a toolbar sits above the page, so only the bottom corners are round.
    public static func frames(page: CGRect, cornerRadius: CGFloat, toolbar: Bool) -> Frames {
        guard cornerRadius > 0 else { return Frames(round: page, sides: nil) }
        var round = page.insetBy(dx: 1, dy: 0)
        round.origin.y += 1
        round.size.height = max(0, round.height - (toolbar ? 1 : 2))
        // Between the corners the page's edges are straight: the fill meets the card's edges there, as the toolbar
        // above it does, or the sidebar shows through a 1 pt strip down both sides until the page paints.
        let bottom = page.minY + cornerRadius
        let top = toolbar ? page.maxY : page.maxY - cornerRadius
        let sides = top > bottom ? CGRect(x: page.minX, y: bottom, width: page.width, height: top - bottom) : nil
        return Frames(round: round, sides: sides)
    }
}
