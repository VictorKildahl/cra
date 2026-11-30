import Foundation

/// Pin/Unpin Tab (⌘D) with several tabs picked by ⌘/⇧-click, the open one among them (GitHub #1018): every pick goes
/// the way the open tab goes, as Arc's picked-tab actions act on every pick. Cra pinned or unpinned only the open tab.
public enum PickedTabsPin {
    /// The picks, in sidebar order, that move: those not already where the open tab is headed, and the order to move
    /// them in so they keep their order there. Pinning appends each to Pinned, so they go top first; unpinning puts each
    /// at the top of Today, so they go bottom first. `pin`: where they are headed (the open tab was in Today).
    public static func moves(picks: [(id: UUID, pinned: Bool)], openPinned: Bool) -> (pin: Bool, order: [UUID]) {
        let pin = !openPinned
        let moving = picks.filter { $0.pinned != pin }.map(\.id)
        return (pin, pin ? moving : moving.reversed())
    }
}
