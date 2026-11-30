/// A space's name collapses its pinned tabs (Arc's spacesWithCollapsedPinnedSections), and then there was nowhere
/// to drag a tab to pin it. Arc takes a drop on the name: it darkens while a tab is over it, and the tab let go there
/// joins the pinned tabs (#1014). The section stays collapsed, and an open tab pinned this way isn't listed under the
/// name until it comes on screen again (Arc's collapsed section lists the pinned row last shown).
public enum CollapsedPinnedDrop {
    /// Where the dragged row is in its space's sidebar.
    public enum Section: Sendable { case favorites, pinned, today }

    /// Whether a space's name takes the drop: its pinned tabs are collapsed (expanded, the section is in the list,
    /// which takes the drop itself), it isn't a Blank Window (which pins nothing), and the drag is a Today tab or split
    /// of this space. A pinned row or a favorite has nothing to gain there, and a tab of another space moves by the
    /// space switcher.
    public static func accepts(pinnedCollapsed: Bool, blankWindow: Bool, dragged: Section?, sameSpace: Bool) -> Bool {
        pinnedCollapsed && !blankWindow && dragged == .today && sameSpace
    }

    /// The rows the drop pins, in the order given (sidebar order): each once, so two picked panes of one split pin
    /// that split once.
    public static func rows<ID: Hashable>(_ rows: [ID]) -> [ID] {
        var seen = Set<ID>()
        return rows.filter { seen.insert($0).inserted }
    }
}
