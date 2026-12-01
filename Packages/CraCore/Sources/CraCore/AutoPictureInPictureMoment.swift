import Foundation

/// When a page left behind may go into its automatic Picture in Picture. Arc opens it when you switch to another tab,
/// and not when you switch to another space (#703): the page stays in its space, still playing, as it does when you
/// go to another app.
public enum AutoPictureInPictureMoment {
    /// `from`: the space whose pages were on screen; `to`: the space on screen now. Without a space before (the
    /// window's first pages), it's an ordinary switch.
    /// `alsoOnSpaceSwitch`: Settings ▸ Advanced's "Also when you switch spaces" (#1044, not in Arc, off by default): a
    /// space switch opens it too, for a video that should follow you while you work in another space.
    public static func opensOnLeaving(from: UUID?, to: UUID?, alsoOnSpaceSwitch: Bool = false) -> Bool {
        guard let from, let to else { return true }
        return from == to || alsoOnSpaceSwitch
    }
}
