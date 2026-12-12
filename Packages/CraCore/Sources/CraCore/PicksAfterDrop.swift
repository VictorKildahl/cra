/// What a drop does to the tabs picked with ⌘/⇧-click. A drop into a split ends the picks, as Open in Split View on
/// picked tabs ends them (#386). They used to stay picked inside the split's row, which draws no picks, and came back
/// picked when the split came apart: after Separate All Tabs some of its tabs showed picked and the others did not.
public enum PicksAfterDrop {
    /// Whether a drop at `place` ends the picks: onto a tab's middle, which makes a split, or onto a split's row, which
    /// adds a pane. Into a list or a folder the picks are still rows of the list, and they stay picked.
    public static func end(at place: SidebarOptionDrop.Place?) -> Bool { place == .split || place == .splitRow }
}
