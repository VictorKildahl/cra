import CoreGraphics
import Foundation

/// A window's four corner radii, or anything else given per corner (#1819, not in Arc; Victor 18 Dec). Up to macOS 26
/// a window has one radius. macOS 27 rounds a corner more where it nears a rounded screen corner (the PROLED MacBook
/// Pro's bottom corners), each corner on its own, and the page card's corner inside it has to stay concentric with that
/// corner rather than keep its small one. Corners are named as they look on screen: top is the window's top.
public struct WindowCorners: Equatable, Sendable {
    public var topLeft: Double
    public var topRight: Double
    public var bottomLeft: Double
    public var bottomRight: Double

    public init(topLeft: Double, topRight: Double, bottomLeft: Double, bottomRight: Double) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }

    /// One radius on all four: every window up to macOS 26.
    public init(uniform r: Double) {
        self.init(topLeft: r, topRight: r, bottomLeft: r, bottomRight: r)
    }

    public var isUniform: Bool { topLeft == topRight && topLeft == bottomLeft && topLeft == bottomRight }

    /// The window's own round: the least of its corners, as macOS only ever rounds a corner more near the screen's.
    public var least: Double { min(topLeft, topRight, bottomLeft, bottomRight) }

    /// The same, each corner through `f`.
    public func map(_ f: (Double) -> Double) -> WindowCorners {
        WindowCorners(topLeft: f(topLeft), topRight: f(topRight), bottomLeft: f(bottomLeft), bottomRight: f(bottomRight))
    }

    /// For each corner of `card` (in `window`'s coordinates, y up as in AppKit), the window corner it has to stay
    /// concentric with: this window's corner there where the card's corner sits in it, no further than `within`
    /// (the page margin, 0 edge to edge) from both of the window's edges, and the window's own round (`least`)
    /// elsewhere: beside the docked sidebar, or at a split pane's inner corners, a card corner is nowhere near a
    /// window corner. A window with one radius gives that radius everywhere, so nothing changes up to macOS 26.
    public func meeting(_ card: CGRect, in window: CGRect, within: Double) -> WindowCorners {
        let reach = CGFloat(within) + 0.5
        let left = card.minX - window.minX <= reach, right = window.maxX - card.maxX <= reach
        let bottom = card.minY - window.minY <= reach, top = window.maxY - card.maxY <= reach
        let own = least
        return WindowCorners(topLeft: top && left ? topLeft : own, topRight: top && right ? topRight : own,
                             bottomLeft: bottom && left ? bottomLeft : own, bottomRight: bottom && right ? bottomRight : own)
    }
}
