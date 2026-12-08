import CoreGraphics

/// Where the normal toolbar's address sits (GitHub #1357): centred on the bar, as Arc centres it on the window
/// whatever buttons are at either end (the reporter's Arc and Cra at the same 806 pt window, 7 Dec 2026). Cra centred
/// it between the button groups, so with four buttons on the left and three on the right it sat right of the middle.
/// Only an address that would come within `gap` of a group moves toward the other side, as far as it has to.
public enum ToolbarAddressPlacement {
    /// The address's left edge in the bar's coordinates. `leftEnd` and `rightStart`: where the button groups end and
    /// start; `width`: the address's, at most the room between them less `gap` each side.
    public static func x(width: CGFloat, barWidth: CGFloat, leftEnd: CGFloat, rightStart: CGFloat, gap: CGFloat) -> CGFloat {
        let lowest = leftEnd + gap, highest = rightStart - gap - width
        return max(lowest, min((barWidth - width) / 2, highest))
    }
}
