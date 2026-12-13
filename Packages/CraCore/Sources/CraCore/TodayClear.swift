import Foundation

/// Arc's Clear on Today (the button on the Today divider and ⇧⌘K, "Clear unselected Today
/// tabs" in Arc's strings): every Today row is archived except one holding a tab that a window
/// has on screen or that is playing sound. A split or tab group stays whole when one of its tabs
/// stays (GitHub #406).
public enum TodayClear {
    /// A Today row and its tabs: the tab itself, or every pane of a split or tab group.
    public struct Row: Equatable, Sendable {
        public let id: UUID
        public let tabs: [UUID]
        public init(id: UUID, tabs: [UUID]) {
            self.id = id
            self.tabs = tabs
        }
    }

    /// The tabs Clear archives, in sidebar order.
    public static func archived(_ rows: [Row], selected: Set<UUID>, playing: Set<UUID>) -> [UUID] {
        let kept = selected.union(playing)
        return rows.filter { $0.tabs.allSatisfy { !kept.contains($0) } }.flatMap(\.tabs)
    }

    /// Whether Clear would archive anything: `archived` isn't empty. It stops at the first row Clear
    /// would take, so the Tabs menu can dim Clear Today without listing a long Today on every check
    /// (GitHub #622; 5,000 Today tabs took 7 ms to list).
    public static func archivesAny<Rows: Sequence>(_ rows: Rows, selected: Set<UUID>, playing: Set<UUID>) -> Bool where Rows.Element == Row {
        let kept = selected.union(playing)
        return rows.contains { !$0.tabs.isEmpty && $0.tabs.allSatisfy { !kept.contains($0) } }
    }

    /// If there is nothing else left to clear, a second press can take the remaining
    /// selected tab. Never take a playing tab, a row with other tabs, or another window's tab.
    public static func remainingSelected<Rows: Sequence>(_ rows: Rows, active: UUID?, otherSelections: Set<UUID>,
                                                         playing: Set<UUID>) -> UUID? where Rows.Element == Row {
        guard let active, !otherSelections.contains(active), !playing.contains(active) else { return nil }
        var found = false
        for row in rows where !row.tabs.isEmpty {
            guard !found, row.id == active, row.tabs == [active] else { return nil }
            found = true
        }
        return found ? active : nil
    }

    /// Whether the line above Today shows ↓ Clear (and Tidy before it, when offered). Arc 1.176 shows it while the
    /// pointer is anywhere over the window's sidebar and hides it once the pointer has left (a screen recording, 30 Nov
    /// 2026). Cra showed it only with the pointer on the 18 pt line itself, where few looked for it. The line's own
    /// hover still counts, and Tidy keeps it while it sorts. Never with Today empty: the line isn't drawn then.
    /// On a Library ▸ Spaces card Arc 1.176.0 shows Clear whenever Today has tabs, wherever the pointer is, but Tidy
    /// only while it sorts: a card with many Today tabs shows "↓ Clear" alone (a capture, 1 Dec 2026). `forTidy` asks for
    /// Tidy, which on a card follows `tidying` alone and not the pointer.
    public static func buttonShown(todayHasRows: Bool, pointerInSidebar: Bool, pointerOnLine: Bool, tidying: Bool,
                                   onSpacesCard: Bool = false, forTidy: Bool = false) -> Bool {
        guard todayHasRows else { return false }
        if onSpacesCard && forTidy { return tidying }
        return onSpacesCard || pointerInSidebar || pointerOnLine || tidying
    }
}
