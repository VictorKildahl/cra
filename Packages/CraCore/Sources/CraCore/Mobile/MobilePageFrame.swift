import CoreGraphics

/// When the page's view is given a new frame. The frame the chrome works out and the one the view
/// hands back can differ in their last bits (32.202173681612734 against 32.202173681612749): setting
/// that again does nothing on screen, yet WebKit lays its scroll view out once more, and inside a
/// chrome move that layout animates UIKit's scroll edge effects again. When a 0.38 s move took over a
/// 0.25 s one that way, one of those animations reported its start twice and never a second stop, so
/// the app never looked idle to XCUITest and every following step waited out a minute each (a
/// TabOrderTests run stalled 4–15 minutes in 7 of 13 runs, 8 Dec 2026).
public enum MobilePageFrame {
    /// Closer than this in every edge, in points, is the same frame: far below a pixel at any scale.
    public static let tolerance: CGFloat = 0.001

    /// Whether going from `current` to `wanted` moves or resizes the page's view at all.
    public static func moves(from current: CGRect, to wanted: CGRect) -> Bool {
        abs(current.minX - wanted.minX) >= tolerance || abs(current.minY - wanted.minY) >= tolerance
            || abs(current.width - wanted.width) >= tolerance || abs(current.height - wanted.height) >= tolerance
    }
}
