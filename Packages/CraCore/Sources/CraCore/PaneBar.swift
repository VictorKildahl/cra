import Foundation

/// The bar across the top of a page's card (its address and buttons), alone or in each pane of a split.
public enum PaneBar {
    /// Arc 1.177, offline, a two-pane split with the toolbar on, captured at 2x (16 Dec 2026, #1829): each pane's
    /// bar is 64 px from the card's top edge to its page, 32 pt, the same as the bar over a page shown alone
    /// (Arc 1.170: 64 px). Its buttons sit on the bar's middle line, 4 pt from its top.
    public static let height: Double = 32
    /// Arc's developer-mode bar is taller (Arc 1.170 at 2x: 80 px against 64).
    public static let developerHeight: Double = 40

    /// Whether a pane's toolbar excludes itself from macOS's title-bar window-move region (#2711).
    /// A lone pane's bar stands in for the title bar so dragging it moves the window; in a split of
    /// two or more panes, dragging the bar moves the pane instead, so macOS must not drag the window
    /// at the same time.
    public static func excludesTitlebarWindowDrag(inSplit: Bool) -> Bool { inSplit }
}
