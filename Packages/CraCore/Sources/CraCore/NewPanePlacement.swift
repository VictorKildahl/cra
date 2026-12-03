/// Where a new pane goes in a split, from the pane it was made from (the anchor).
public enum NewPanePlacement: Equatable, Sendable {
    /// After the last pane: Add Split View (⌃⇧=) and the command bar's new pane. Arc adds the new pane at the end
    /// whichever pane has focus (1.172.2, docs/arc-reverse-engineering.md: focus on the first of two, "979 | 220 | 489,
    /// the new one at the end"); Cra put it right after the focused pane, between the two (#1112).
    case end
    /// Right after the anchor: a drop on a pane's trailing half, and an agent's tab opened beside a tab (MCP).
    case afterAnchor
    /// Right before the anchor: a drop on a pane's leading half.
    case beforeAnchor

    /// A page's Open Link in Split View and ⌥-click (#257): at the end, as Arc does. Arc 1.175.0, measured 3 Dec 2026:
    /// A | B with focus on A, A's link opened in Split View gave A | B | C. Cra used to put it right after the page it
    /// was clicked in (A | C | B), the order reversed against Arc (#1112).
    public static let openLink: NewPanePlacement = .end

    /// The index the new pane takes among a split's `count` panes, the anchor being at `anchor`.
    public func index(anchor: Int, count: Int) -> Int {
        switch self {
        case .end: count
        case .afterAnchor: min(anchor + 1, count)
        case .beforeAnchor: max(0, min(anchor, count))
        }
    }
}
