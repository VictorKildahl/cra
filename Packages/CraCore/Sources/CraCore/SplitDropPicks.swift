import Foundation

/// Tabs picked with ⌘/⇧-click and dragged onto a tab's middle or a split's row go into the split together, in sidebar
/// order, or none of them does, as Open in Split View on picked tabs takes every pick or is dimmed past the split's
/// most panes (#386). Before, only the dragged tab went in and the other picks stayed where they were.
public enum SplitDropPicks {
    /// Whether `picked` tabs, the dragged one counted, all fit a split that holds `panes` already, with `limit` panes at
    /// most (SplitPaneLimit). A tab's middle makes a split of that tab and the picks, so `panes` is 1 there.
    public static func fit(_ picked: Int, into panes: Int, limit: Int) -> Bool { picked > 0 && panes + picked <= limit }

    /// The new split's panes, left to right: the picks in sidebar order, before the tab let go on or after it, on the
    /// side of its row where they were let go. That tab is a pane once, also when it was among the picks.
    public static func panes(picks: [UUID], onto target: UUID, leading: Bool) -> [UUID] {
        let picks = picks.filter { $0 != target }
        return leading ? picks + [target] : [target] + picks
    }
}
