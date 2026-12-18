import Foundation

/// The bar across the top of a page's card (its address and buttons), alone or in each pane of a split.
public enum PaneBar {
    /// Arc 1.177, offline, a two-pane split with the toolbar on, captured at 2x (16 Dec 2026, #1829): each pane's
    /// bar is 64 px from the card's top edge to its page, 32 pt, the same as the bar over a page shown alone
    /// (Arc 1.170: 64 px). Its buttons sit on the bar's middle line, 4 pt from its top.
    public static let height: Double = 32
    /// Arc's developer-mode bar is taller (Arc 1.170 at 2x: 80 px against 64).
    public static let developerHeight: Double = 40
}
