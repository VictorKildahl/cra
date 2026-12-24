import CoreGraphics

/// Where a view drawn over the page goes among the browser window's views. Drawing follows each layer's zPosition, clicks
/// follow the views' order: with the two apart, the floating sidebar was drawn over a Peek and its clicks went to the
/// Peek's click catcher, which closed the Peek and opened no tab (#2594). So a view goes in by its level.
public enum InWindowOrder {
    /// The sibling a view at `level` goes right under: the first one drawn over it. nil: on top of them all.
    public static func under(_ level: CGFloat, siblings: [CGFloat]) -> Int? {
        siblings.firstIndex { $0 > level }
    }
}
