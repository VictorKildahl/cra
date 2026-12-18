import CoreGraphics

/// The sidebar's rows hold still under a drag, as Arc's do (#1760, giladgd's recordings of Arc and Cra side by side):
/// in Arc the rows stay where they are and the insertion line shows where the drop lands; they move only once it is
/// dropped. Cra moved the rows either side of the line 3 pt apart, and the row under the pointer took its hover, its
/// fill and its ✕, which cut its title shorter, so the rows changed under every move. Neither was measured on Arc: both
/// came with the first AppKit sidebar (0.1.18).
///
/// Dia's gap on Settings ▸ Tabs ▸ "Open folders on cards" (SidebarDragGap) still moves the rows apart, and a rest on a
/// tab's middle still offers Arc's split (SidebarSplitHold).
public enum SidebarDragStill {
    /// How far the rows either side of Arc's insertion line move apart.
    public static let lineNudge: CGFloat = 0

    /// Whether a row takes the pointer's hover: not while a drag is over the list (`dragging`: a row of the sidebar's
    /// own, or a link or tab dragged in from elsewhere).
    public static func hovers(dragging: Bool) -> Bool { !dragging }
}
