import CoreGraphics

/// Whether a view's hover shade belongs on, read from where the pointer is rather than from the last mouseEntered or
/// mouseExited AppKit sent (GitHub #1546). AppKit sends neither when the view moves under a resting pointer (the sidebar
/// sliding, a list scrolling) or when its tracking area is rebuilt with the pointer already inside, so a shade set on
/// entering stayed on after the view had gone from under the pointer.
public enum PointerInside {
    /// `pointer` and `rect` in the view's coordinates; `shown`: the view is on screen (in a visible window, not hidden);
    /// `needsActiveApp`: its hover only counts while Cra is the active app, as its tracking area says.
    public static func hovered(pointer: CGPoint, rect: CGRect, shown: Bool, appActive: Bool, needsActiveApp: Bool) -> Bool {
        shown && (appActive || !needsActiveApp) && !rect.isEmpty && rect.contains(pointer)
    }

    /// Where a view is hovered: its bounds, clipped by what of it shows. AppKit reports some views' visible rect as
    /// the whole window (the Library's rows and rail, whose rows don't clip), which would put every one of them under
    /// the pointer at once.
    public static func hoverRect(bounds: CGRect, visible: CGRect) -> CGRect {
        bounds.intersection(visible)
    }
}
