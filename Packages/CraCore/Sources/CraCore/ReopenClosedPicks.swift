import Foundation

/// ⇧⌘T and ⌘Z after one ⌘W on tabs picked in the sidebar: one press brings back every pick that went to the Archive, each
/// at its place, as Dia 1.60.1 does. Arc 1.177 brings them back one per press, and so did Cra: the ⌘W sends the picks to
/// the Archive one at a time, each with an entry of its own (MainWindowController.closeCurrentTab). They come back as the
/// ⌘W found them: the tab that was in front is in front again, and all of them are picked, so a second ⌘W closes them
/// together again (`Reopened`).
///
/// The picks are kept as the ⌘W starts, because a loaded page answers before its tab goes, each on its own time. In memory
/// only, as ReopenClosedGroup's records: after a relaunch ⇧⌘T brings the tabs back one at a time, as before.
public enum ReopenClosedPicks {
    /// The picks of one ⌘W.
    public struct Closed: Equatable, Sendable {
        public var tabs: [UUID]
        /// The tab in front when the ⌘W closed them, when it was one of them.
        public var front: UUID?

        public init(tabs: [UUID], front: UUID? = nil) {
            self.tabs = tabs
            self.front = front
        }
    }

    /// What one ⇧⌘T or ⌘Z brings back of one ⌘W on picks.
    public struct Reopened: Equatable, Sendable {
        /// Every pick still in the Archive, in the Archive's order (newest first), so that each one put back in turn finds
        /// the list as it was when it went, and goes back at its place.
        public var tabs: [UUID]
        /// The tab that opens: the one in front at the ⌘W, else the tab asked for. Not the pick whose page answered its ⌘W
        /// last, which varies from one ⌘W to the next.
        public var opens: UUID
        /// The tabs picked again: all of them, the one that opens too, as a ⌘-click picks the open tab with the others
        /// (SidebarUIState.pick).
        public var picked: Set<UUID> { Set(tabs) }

        public init(tabs: [UUID], opens: UUID) {
            self.tabs = tabs
            self.opens = opens
        }
    }

    /// The picks of each ⌘W, newest first: the newest 50, as ReopenClosedGroup.Records keeps.
    public struct Records: Equatable, Sendable {
        public private(set) var all: [Closed] = []

        public init() {}

        /// One ⌘W is about to send `tabs`, the picks, to the Archive, with `front` the tab in front. One tab keeps no record:
        /// it comes back alone.
        public mutating func keep(_ tabs: [UUID], front: UUID?) {
            guard Set(tabs).count > 1 else { return }
            all.insert(Closed(tabs: tabs, front: front.flatMap { tabs.contains($0) ? $0 : nil }), at: 0)
            if all.count > 50 { all.removeLast(all.count - 50) }
        }

        /// A page's "Leave site?" Cancel kept `tab` open: it leaves every record, so that it comes back alone when it
        /// closes later. The picks that did go still come back together.
        public mutating func canceled(_ tab: UUID) {
            for i in all.indices {
                all[i].tabs.removeAll { $0 == tab }
                if all[i].front == tab { all[i].front = nil }
            }
            all.removeAll { $0.tabs.count < 2 }
        }

        /// `tab` leaves the Archive (`archived`, newest first). For ⇧⌘T and ⌘Z (`inPlace`): the newest record that holds
        /// `tab`, with every tab of it still in the Archive. Nil for `tab` alone: no record holds it, fewer than two of its
        /// tabs are left, or the Library or the command bar (not `inPlace`) restores it. The record ends either way.
        public mutating func reopening(_ tab: UUID, inPlace: Bool, archived: [UUID]) -> Reopened? {
            guard let i = all.firstIndex(where: { $0.tabs.contains(tab) }) else { return nil }
            let closed = all.remove(at: i)
            let picks = Set(closed.tabs)
            let back = archived.filter(picks.contains)
            guard inPlace, back.count > 1 else { return nil }
            return Reopened(tabs: back, opens: closed.front.flatMap { back.contains($0) ? $0 : nil } ?? tab)
        }
    }
}
