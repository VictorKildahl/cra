import CoreGraphics
import Foundation

/// Arc's command bar row for a space: "Focus on" and the space in a pill, its icon then its name, after the arrow tile
/// where other rows have their icon (Arc's "Focus on <space>"; measured on Arc 1.176.0's 2x capture in PR #911, 28 Nov
/// 2026: the tile 24 pt at 10 pt in, the pill 10 pt after the title, 24 pt tall with the tile's corners, the icon 6.5 pt
/// in, the name 10 pt after it and 9 pt from the pill's end, white at 13 % on the selected row).
public enum CommandBarSpaceRow {
    /// The words before and after the pill: "Focus on" and nothing in English, nothing and "Alanına Odaklan" in Turkish.
    public static var words: (lead: String, tail: String) {
        let around = L10nSlots.around(sentence)
        return (around.before.trimmingCharacters(in: .whitespaces), around.after.trimmingCharacters(in: .whitespaces))
    }
    /// The row's title, what the bar's logs and VoiceOver read.
    public static func title(space: String) -> String { L10nSlots.fill(sentence, [space]) }
    /// One sentence with the space's place in it, so a translation puts the pill where its grammar wants it.
    private static var sentence: String { L10n.tr("Focus on \(L10nSlots.at(0))") }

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
        /// Where the words after the pill start.
        public var tailX: CGFloat
    }

    /// Where the pill and what it holds go on a row `height` tall, the title ending at `titleEnd`, the icon and the name
    /// drawn `iconSize` and `nameSize` big. With no words before it (`leads` false) the pill starts at `titleEnd` itself.
    /// The name is cut short so that it and the `tailWidth` words after the pill end by `maxX`; nil when not even its
    /// first point fits.
    public static func frames(titleEnd: CGFloat, iconSize: CGSize, nameSize: CGSize, height: CGFloat, maxX: CGFloat,
                              leads: Bool = true, tailWidth: CGFloat = 0) -> Frames? {
        let x = titleEnd + (leads ? pillGap : 0)
        let maxX = tailWidth > 0 ? maxX - pillGap - tailWidth : maxX
        let nameX = x + iconInset + iconSize.width + iconToName
        let nameWidth = min(nameSize.width, maxX - nameInset - nameX)
        guard nameWidth >= 1 else { return nil }
        let pill = CGRect(x: x, y: (height - pillHeight) / 2, width: nameX + nameWidth + nameInset - x, height: pillHeight)
        return Frames(pill: pill,
                      icon: CGRect(x: x + iconInset, y: (height - iconSize.height) / 2, width: iconSize.width, height: iconSize.height),
                      name: CGRect(x: nameX, y: (height - nameSize.height) / 2, width: nameWidth, height: nameSize.height),
                      tailX: pill.maxX + pillGap)
    }
}
