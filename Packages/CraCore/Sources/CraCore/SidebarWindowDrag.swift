import Foundation

/// Settings ▸ System ▸ About ▸ "Disable window dragging from empty sidebar space" (GitHub #2437,
/// not in Arc, off by default): turning this on stops dragging the empty space below the tabs or
/// the sidebar column's gaps from moving the window. The strip at the top of the sidebar, beside
/// the traffic lights, and the page's toolbar still move it.
public enum SidebarWindowDrag {
    public enum Region: Sendable {
        /// Empty space below the tabs, the sidebar column's gaps, and the divider line.
        case emptySpace
        /// The top strip of the sidebar beside the traffic lights.
        case topStrip
        /// The page's toolbar.
        case toolbar
    }

    /// Whether a drag starting in `region` moves the browser window.
    public static func movesWindow(in region: Region, disableEmptySpaceDrag: Bool) -> Bool {
        switch region {
        case .emptySpace: !disableEmptySpaceDrag
        case .topStrip, .toolbar: true
        }
    }
}
