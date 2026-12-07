import CoreGraphics

/// How tall a sidebar list's document is: its rows, then Arc's ~121 pt of empty space after the last one, and never
/// shorter than the list itself, so the empty space below a short list still takes drops and clicks. Arc's legacy
/// scroller shows only while the list overflows (#48), so the height follows the list's height as it is now: one
/// kept from a taller sidebar made a list of one tab overflow, with a knob nearly as tall as the sidebar (#1319).
public enum SidebarListHeight {
    public static let spaceAfterLastRow: CGFloat = 121

    public static func document(contentBottom: CGFloat, visible: CGFloat) -> CGFloat {
        max(contentBottom + spaceAfterLastRow, visible)
    }

    public static func overflows(contentBottom: CGFloat, visible: CGFloat) -> Bool {
        document(contentBottom: contentBottom, visible: visible) > visible
    }
}
