import CoreGraphics

/// Where the normal toolbar's address sits (GitHub #1357): centred on the bar, as Arc centres it on the window
/// whatever buttons are at either end (the reporter's Arc and Cra at the same 806 pt window, 7 Dec 2026). Cra centred
/// it between the button groups, so with four buttons on the left and three on the right it sat right of the middle.
/// Only an address that would come within `gap` of a group moves toward the other side, as far as it has to.
public enum ToolbarAddressPlacement {
    /// The address's left edge in the bar's coordinates. `leftEnd` and `rightStart`: where the button groups end and
    /// start; `width`: the address's, at most the room between them less `gap` each side.
    public static func x(width: CGFloat, barWidth: CGFloat, leftEnd: CGFloat, rightStart: CGFloat, gap: CGFloat) -> CGFloat {
        AddressAlignment.center.x(width: width, middle: barWidth / 2, lo: leftEnd + gap, hi: rightStart - gap)
    }

    /// The normal bar's address frame across the bar: `shown`, its width at rest; `full`, its width with the whole URL in
    /// the field an edit in place opens; `leftEnd` and `rightStart`, where the room between the button groups starts and
    /// ends. Edited, it takes the room 8 pt in from the groups (Arc's developer field's lead); at rest it keeps 14 pt clear
    /// (Spacer(min 8) plus the HStack's 6). On the left it starts where the edit starts, so a click to edit doesn't move
    /// it; centred, the edit widens it about where it sits to show the whole URL, no further than that room.
    public static func frame(shown: CGFloat, full: CGFloat, editing: Bool, barWidth: CGFloat, leftEnd: CGFloat, rightStart: CGFloat,
                             alignment: AddressAlignment) -> (x: CGFloat, width: CGFloat) {
        let edge: CGFloat = 8, rest: CGFloat = 8 + 6
        let wide = max(0, rightStart - leftEnd - 2 * edge)
        switch (alignment, editing) {
        case (.leading, true): return (leftEnd + edge, wide)
        case (.leading, false): return (leftEnd + edge, min(shown, wide))
        case (.center, false):
            let w = min(shown, max(0, rightStart - leftEnd - 2 * rest))
            return (x(width: w, barWidth: barWidth, leftEnd: leftEnd, rightStart: rightStart, gap: rest), w)
        case (.center, true):
            let w = min(max(shown, full), wide)
            return (x(width: w, barWidth: barWidth, leftEnd: leftEnd, rightStart: rightStart, gap: edge), w)
        }
    }
}
