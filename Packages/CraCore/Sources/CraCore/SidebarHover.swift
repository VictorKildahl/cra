import Foundation

/// When the sidebar's hover-only controls show: the URL field's buttons (copy link, site controls, #942) and ↓ Clear on
/// the line above Today (TodayClear.buttonShown takes this as its `pointerInSidebar`).
public enum SidebarHover {
    /// A docked sidebar shows them while the pointer is over it and hides them once it leaves (Arc, #942). A floating
    /// sidebar is out because the pointer brought it out from the window's edge, so Arc shows them the whole time it is
    /// out, the pointer over it or not: Arc keeps it out with the pointer up to ~256 pt beside the window, and Cra's
    /// asked for a second hover over the panel before they came (GitHub #1331).
    public static func controlsShown(pointerInSidebar: Bool, floating: Bool) -> Bool {
        floating || pointerInSidebar
    }
}
