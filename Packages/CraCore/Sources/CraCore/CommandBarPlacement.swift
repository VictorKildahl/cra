import CoreGraphics

/// Where the bar that ⌘T and ⌘L open over the page sits in its window (#2006). Its top is 168.5 pt above the
/// window's middle whatever it lists, so the field stays put while the rows below it change. Measured in Arc 1.178.1
/// in windows 520, 684 and 900 pt tall: the top was 91.5, 173.5 and 281.5 pt down, and the five-row bar (328.5 pt)
/// sat 4 pt below the middle. Cra 1.0.2 put it half a five-row bar plus 40 pt above the middle, 35.5 pt higher.
public enum CommandBarPlacement {
    /// How far the bar's top is above the window's middle, in points.
    public static let topAboveMiddle: Double = 168.5

    /// The bar's top for a window from `windowMinY` up, `windowHeight` tall (AppKit's y, which grows upward).
    public static func top(windowMinY: Double, windowHeight: Double) -> Double {
        windowMinY + windowHeight / 2 + topAboveMiddle
    }

    /// How near the window's edges a bar on a split's pane may come. Arc: 80 pt right of it over the right pane (scaled
    /// from giladgd's picture in #2320, Dec 2026, and seen in Arc 1.170, docs/arc-reverse-engineering.md).
    /// The same above and below is Cra's own choice: Arc's in a stacked split wasn't measured.
    public static let paneInset: Double = 80

    /// The address bar's top left over the focused pane of a split: the pane's middle in place of the window's, kept
    /// inside the window (#2320, item 13). `height` is the tallest list's, so rows coming and going never move the field.
    public static func topLeft(pane: CGRect, window: CGRect, width: Double, height: Double) -> CGPoint {
        let x = kept(pane.midX - width / 2, from: window.minX + paneInset, to: window.maxX - paneInset - width, orElse: window.midX - width / 2)
        let y = kept(pane.midY + topAboveMiddle, from: window.minY + paneInset + height, to: window.maxY - paneInset,
                     orElse: top(windowMinY: window.minY, windowHeight: window.height))
        return CGPoint(x: x, y: y)
    }

    /// `value` between the two, or `orElse` in a window with no room between them.
    private static func kept(_ value: Double, from low: Double, to high: Double, orElse: Double) -> Double {
        low <= high ? min(max(value, low), high) : orElse
    }
}
