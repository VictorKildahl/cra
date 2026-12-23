import Foundation

/// How wide the sidebar can be. Arc 1.17x clamps a drag of the sidebar's edge to 164–500 pt
/// (`WindowLayoutController.handleSidebarResizePanGestureRecognizer:`, read from the arm64
/// binary; issue #287). Cra used 220–520, so a sidebar people kept narrow in Arc came out wider.
public enum SidebarWidth {
    public static let minimum: Double = 164
    public static let maximum: Double = 500

    /// `width` held inside Arc's range: for a drag, and for a width imported from Arc.
    public static func clamped(_ width: Double) -> Double {
        min(max(width, minimum), maximum)
    }

    /// Where the docked sidebar ends and the page begins, for a sidebar `width` wide. At rest that is a whole point, as after
    /// a drag: a restored width with a fraction (281.609375, #2476) put the whole page between two pixels, and its text
    /// looked soft. While a Library swipe moves the edge (`swiping`) it follows the fingers exactly, or the page would go
    /// in steps beside the Library.
    public static func edge(_ width: Double, swiping: Bool) -> Double {
        swiping ? width : width.rounded()
    }
}
