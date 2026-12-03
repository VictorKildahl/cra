/// Where a new pane goes in a split, from the pane it was made from (the anchor).
public enum NewPanePlacement: Equatable, Sendable {
    /// After the last pane: Add Split View (⌃⇧=) and the command bar's new pane. Arc adds the new pane at the end
    /// whichever pane has focus (1.172.2, docs/arc-reverse-engineering.md: focus on the first of two, "979 | 220 | 489,
    /// the new one at the end"); Cra put it right after the focused pane, between the two (#1112).
    case end
    /// Right after the anchor: a page's Open Link in Split View (#257), and a drop on a pane's trailing half.
    case afterAnchor
    /// Right before the anchor: a drop on a pane's leading half.
    case beforeAnchor

    /// The index the new pane takes among a split's `count` panes, the anchor being at `anchor`.
    public func index(anchor: Int, count: Int) -> Int {
        switch self {
        case .end: count
        case .afterAnchor: min(anchor + 1, count)
        case .beforeAnchor: max(0, min(anchor, count))
        }
    }
}
