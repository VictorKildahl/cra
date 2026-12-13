import Foundation

/// The tabs closed in Incognito windows, for ⇧⌘T there (GitHub #1369). Arc and Chrome bring back a tab closed in an
/// incognito window while that window is open. An incognito tab never reaches the Archive, so this list stands in for it:
/// it is kept in memory only, one list per incognito window (by its space), newest last, and forgotten with the window.
public struct IncognitoClosedTabs: Equatable {
    /// How many closed tabs one window keeps: Chrome's TabRestoreService keeps 25.
    public static let kept = 25

    private var bySpace: [UUID: [ArchivedItem]] = [:]

    public init() {}

    public var isEmpty: Bool { bySpace.isEmpty }

    /// How many tabs closed in the window showing `space` ⇧⌘T can bring back.
    public func count(in space: UUID) -> Int { bySpace[space]?.count ?? 0 }

    /// All the windows' closed tabs together.
    public var total: Int { bySpace.values.reduce(0) { $0 + $1.count } }

    /// A tab closed in an incognito window, with the space it was closed from. One with no space is not kept: it has no
    /// window to come back to.
    public mutating func closed(_ entry: ArchivedItem) {
        guard let space = entry.sourceSpaceID else { return }
        var list = bySpace[space] ?? []
        list.append(entry)
        if list.count > Self.kept { list.removeFirst(list.count - Self.kept) }
        bySpace[space] = list
    }

    /// The tab closed last in the window showing `space`, taken off the list.
    public mutating func reopen(in space: UUID) -> ArchivedItem? {
        guard var list = bySpace[space], let last = list.popLast() else { return nil }
        bySpace[space] = list.isEmpty ? nil : list
        return last
    }

    /// In reverse closing order. Restore only a batch whose newest member was just undone.
    public mutating func remainingClearBatch(_ batch: UUID, in space: UUID) -> [ArchivedItem] {
        guard var list = bySpace[space] else { return [] }
        let entries = list.reversed().filter { $0.clearBatchID == batch }
        list.removeAll { $0.clearBatchID == batch }
        bySpace[space] = list.isEmpty ? nil : list
        return entries
    }

    /// The window showing `space` closed: what was closed in it goes too.
    public mutating func forget(_ space: UUID) { bySpace[space] = nil }
}
