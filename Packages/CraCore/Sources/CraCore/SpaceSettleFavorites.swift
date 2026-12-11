import Foundation

/// Which pages a space switch's settle holds the shared favorites still across (#154, #1069, #1488).
///
/// With Settings ▸ Tabs ▸ Share Favorites on, the sidebar's pages show one favorites list, and a settle runs the landing
/// page's tiles against the strip's spring so they stay put on screen; every other page the strip crosses hides its copy.
/// Until #1488 only the page beside the landing one hid it, so a jump two or more spaces away (⌃3 from the first space, a
/// click on a far space's icon) left the starting page's tiles sliding out under the still ones: the favorites flickered.
public enum SpaceSettleFavorites {
    /// The pages from where the strip shows (`shown`, in pages, mid-settle too) to `landing`, when they all show the
    /// landing page's list (`lists`, a page's favorites container, nil for none); nil when one of them shows another,
    /// so the tiles go with their pages.
    public static func held<List: Hashable>(from shown: Double, to landing: Int, lists: [List?]) -> ClosedRange<Int>? {
        let lo = Int(min(shown, Double(landing)).rounded(.down)), hi = Int(max(shown, Double(landing)).rounded(.up))
        guard lo < hi, lists.indices.contains(lo), lists.indices.contains(hi),
              let list = lists[landing] else { return nil }
        return (lo...hi).allSatisfy { lists[$0] == list } ? lo...hi : nil
    }
}
