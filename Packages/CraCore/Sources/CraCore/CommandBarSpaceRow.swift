import CoreGraphics

/// Arc's command bar row for a space: "Focus on" and the space in a pill, its icon then its name, after the arrow tile
/// where other rows have their icon (Arc's "Focus on <space>"; measured on Arc 1.176.0's 2x capture in PR #911, 28 Nov
/// 2026: the tile 24 pt at 10 pt in, the pill 10 pt after the title, 24 pt tall with the tile's corners, the icon 6.5 pt
/// in, the name 10 pt after it and 9 pt from the pill's end, white at 13 % on the selected row).
public enum CommandBarSpaceRow {
    /// The words before the pill.
    public static let lead = L10n.tr("Focus on")
    /// The row's title, what the bar's logs and VoiceOver read.
    public static func title(space: String) -> String { "\(lead) \(space)" }

    public static let pillGap: CGFloat = 10
    public static let pillHeight: CGFloat = 24
    public static let pillCorner: CGFloat = 4
    public static let iconInset: CGFloat = 6.5
    public static let iconToName: CGFloat = 10
    public static let nameInset: CGFloat = 9
    /// The pill over the selected row: white at 13 % (Arc's #AD789B over #A1638C).
    public static let selectedPillWhite: CGFloat = 0.13

    public struct Frames: Equatable {
        public var pill: CGRect
        public var icon: CGRect
        public var name: CGRect
    }

    /// Where the pill and what it holds go on a row `height` tall, the title ending at `titleEnd`, the icon and the name
    /// drawn `iconSize` and `nameSize` big. The name is cut short to end by `maxX`; nil when not even its first point fits.
    public static func frames(titleEnd: CGFloat, iconSize: CGSize, nameSize: CGSize, height: CGFloat, maxX: CGFloat) -> Frames? {
        let x = titleEnd + pillGap
        let nameX = x + iconInset + iconSize.width + iconToName
        let nameWidth = min(nameSize.width, maxX - nameInset - nameX)
        guard nameWidth >= 1 else { return nil }
        let pill = CGRect(x: x, y: (height - pillHeight) / 2, width: nameX + nameWidth + nameInset - x, height: pillHeight)
        return Frames(pill: pill,
                      icon: CGRect(x: x + iconInset, y: (height - iconSize.height) / 2, width: iconSize.width, height: iconSize.height),
                      name: CGRect(x: nameX, y: (height - nameSize.height) / 2, width: nameWidth, height: nameSize.height))
    }
}
