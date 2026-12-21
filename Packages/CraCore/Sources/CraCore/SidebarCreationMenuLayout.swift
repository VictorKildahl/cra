import CoreGraphics
import Foundation

/// Where the sidebar's + menu (Arc's ArcMenu from the + button) hangs, in screen coordinates (y up).
///
/// Arc 1.172.1 (live, 9 Nov 2026): with room to its left the menu hangs 194 pt left of the button's centre, its tail
/// 3.5 pt left of that centre, the tail's tip 10 pt above the button. Arc keeps the menu inside the window (#2279,
/// the reporter's 2x capture of Arc, 21 Dec 2026): 6 pt in from the window's edge, the tail moved along so it still
/// points at the button. Cra clamped it to the screen alone, so a window with the sidebar near the screen's middle
/// had the menu hanging past its left edge over the desktop, the tail 20 pt from the menu's right end.
public enum SidebarCreationMenuLayout {
    /// From the menu's left edge to the button's centre, when the window leaves room.
    public static let buttonCentre: CGFloat = 194
    /// The tail's tip sits this far left of the button's centre.
    public static let tailOffset: CGFloat = 3.5
    /// From the button's top edge up to the tail's tip (the menu's bottom edge).
    public static let tipGap: CGFloat = 10
    /// The menu keeps this far inside the window's left and right edges.
    public static let windowInset: CGFloat = 6
    /// And this far inside the screen's visible frame, which wins over the window.
    public static let screenInset: CGFloat = 4
    /// The tail's tip stays this far from the menu's ends, clear of the rounded corners.
    public static let arrowMargin: CGFloat = 18

    public struct Placement: Equatable, Sendable {
        /// The menu's frame on screen, its tail included.
        public var frame: CGRect
        /// The tail's tip, from the menu's left edge.
        public var arrowX: CGFloat

        public init(frame: CGRect, arrowX: CGFloat) { (self.frame, self.arrowX) = (frame, arrowX) }
    }

    /// The menu of `size` for the + at `button`, in `window`, on `screen` (its visible frame), all on screen.
    public static func place(button: CGRect, size: CGSize, window: CGRect, screen: CGRect) -> Placement {
        let x = clamp(clamp(button.midX - buttonCentre, from: window.minX + windowInset,
                            to: window.maxX - size.width - windowInset),
                      from: screen.minX + screenInset, to: screen.maxX - size.width - screenInset)
        let y = min(button.maxY + tipGap, screen.maxY - size.height - screenInset)
        let arrowX = clamp(button.midX - x - tailOffset, from: arrowMargin, to: size.width - arrowMargin)
        return Placement(frame: CGRect(x: x, y: y, width: size.width, height: size.height), arrowX: arrowX)
    }

    /// `value` kept between `low` and `high`; `low` when the room is narrower than the menu.
    private static func clamp(_ value: CGFloat, from low: CGFloat, to high: CGFloat) -> CGFloat {
        max(min(value, high), low)
    }
}
