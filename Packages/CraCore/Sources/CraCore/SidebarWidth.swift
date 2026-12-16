import Foundation

/// How wide the sidebar can be. Arc 1.17x clamps a drag of the sidebar's edge to 164–500 pt
/// (`WindowLayoutController.handleSidebarResizePanGestureRecognizer:`, read from the arm64
/// binary; issue #287). Cra used 220–520, so a sidebar people kept narrow in Arc came out wider.
///
/// Interface size (Ideas #1754; Cra's own, not in Arc) scales the narrowest, so a larger sidebar's rows still fit:
/// 139 pt at 85 %, 205 at 125 %. The widest stays Arc's, and the width someone dragged stays as they left it, in points.
public enum SidebarWidth {
    /// Arc's, at 100 %.
    public static let minimum: Double = 164
    public static let maximum: Double = 500

    /// The narrowest sidebar at `size`.
    public static func minimum(for size: InterfaceSize) -> Double { Double(size.scaled(CGFloat(minimum))) }

    /// `width` held inside Arc's range at `size`: for a drag, and for a width imported from Arc.
    public static func clamped(_ width: Double, size: InterfaceSize = .arc) -> Double {
        min(max(width, minimum(for: size)), maximum)
    }
}
