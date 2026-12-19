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
}
