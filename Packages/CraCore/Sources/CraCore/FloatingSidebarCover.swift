import Foundation

/// Whether another window covers the hidden sidebar's edge strip (GitHub #82: a covered edge brings nothing out),
/// seen through the Dock's bar (GitHub #1528). With the Dock hidden on the sidebar's side, the pointer pushed to
/// the screen's edge brings the Dock up over the strip; Arc's sidebar still comes out, under the Dock. Cra's saw the
/// Dock's window under the pointer, counted the edge as covered, and waited until the Dock went away again.
public enum FloatingSidebarCover {
    /// The window server's layer for the Dock's bar (kCGDockWindowLevel, 20). The Dock's other windows (the
    /// desktop picture, Mission Control, Launchpad) sit on other layers and still count as covering.
    public static let dockLayer = 20

    /// Whether a window lets the edge under it decide: only the Dock's own bar.
    public static func seesThrough(ownedByDock: Bool, layer: Int) -> Bool {
        ownedByDock && layer == dockLayer
    }

    /// The window that decides at a point: `top` (the window server's topmost there), or, while that one is seen
    /// through, the next below it (`below`). `limit` bounds the walk; 0 means no window.
    public static func cover(top: Int, below: (Int) -> Int, seesThrough: (Int) -> Bool, limit: Int = 8) -> Int {
        var number = top
        for _ in 0..<limit {
            guard number > 0, seesThrough(number) else { return number }
            number = below(number)
        }
        return number
    }
}
