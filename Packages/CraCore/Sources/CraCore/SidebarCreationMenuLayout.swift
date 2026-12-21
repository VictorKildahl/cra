import CoreGraphics

/// Where the sidebar's + menu (Arc's ArcMenu from PlusMenuIcon) opens, in screen points (y up).
public enum SidebarCreationMenuLayout {
    /// The menu's frame and its tail's x in the menu.
    public struct Placement: Equatable, Sendable {
        public var frame: CGRect
        public var arrowX: CGFloat
    }

    /// Arc 1.172.1 (live, 9 Nov 2026): the button's centre 194 pt into the fill, the tail 3.5 pt left of it.
    public static let buttonCentre: CGFloat = 194
    /// The tail's tip 10 pt above the button.
    public static let gap: CGFloat = 10
    /// The tail keeps 18 pt from either end of the menu.
    public static let arrowInset: CGFloat = 18

    /// The menu keeps 6 pt inside the window's sides (#2279: Arc 1.172, the + 140 pt into a window, the
    /// menu's left edge 6 pt right of the window's, the tail moved along to stay over the button).
    public static let windowInset: CGFloat = 6

    /// `button` and `window` in screen coordinates; `screen` is the window's visible frame. The menu
    /// stays inside the window, its left edge first when the window is narrower than the menu, and
    /// the screen wins over the window.
    public static func place(size: CGSize, button: CGRect, window: CGRect, screen: CGRect) -> Placement {
        let inWindow = max(min(button.midX - buttonCentre, window.maxX - windowInset - size.width), window.minX + windowInset)
        let x = min(max(inWindow, screen.minX + 4), screen.maxX - size.width - 4)
        let y = min(button.maxY + gap, screen.maxY - size.height - 4)
        let arrowX = min(max(button.midX - x - 3.5, arrowInset), size.width - arrowInset)
        return Placement(frame: CGRect(x: x, y: y, width: size.width, height: size.height), arrowX: arrowX)
    }
}
