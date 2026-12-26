import Foundation
import Observation

/// One sidebar item's change counter. A view that read the item depends on this, not on
/// every item.
@MainActor @Observable
public final class ItemSignal {
    public var version = 0

    public init() {}
}

/// The sidebar's items, observed one by one. As a single `[UUID: SidebarItem]` property, any
/// write (a tab switch marks the tab active, a page reports its title) re-rendered every list
/// and row in every space. Now a view re-renders when an item it read changed; a walk over
/// all items (`all`, `values`) still depends on every change.
@MainActor @Observable
public final class ItemTable {
    @ObservationIgnored private var storage: [UUID: SidebarItem] = [:]
    @ObservationIgnored private var signals: [UUID: ItemSignal] = [:]
    /// Bumped on every change: what a walk over all items observes.
    private var version = 0
    /// Bumped on every change too, read without observing: the same count means the same items, so
    /// sync encodes the sidebar again only after a change (#615).
    @ObservationIgnored public private(set) var changeCount = 0
    @ObservationIgnored private var tabs = 0
    /// Empty tab groups (`isTabGroup && children.isEmpty`), kept as items change so
    /// `SidebarStore.pruneEmptyGroups()` avoids scanning every space's Today list on each `touch()`.
    @ObservationIgnored public private(set) var emptyTabGroupIDs: Set<UUID> = []

    public init() {}

    public subscript(id: UUID) -> SidebarItem? {
        get {
            observe(id)
            return storage[id]
        }
        set {
            let old = storage[id]
            guard old != newValue else { return }
            storage[id] = newValue
            tabs += (newValue?.isTab == true ? 1 : 0) - (old?.isTab == true ? 1 : 0)
            let wasEmptyGroup = old.map { $0.isTabGroup && $0.children.isEmpty } ?? false
            let isEmptyGroup = newValue.map { $0.isTabGroup && $0.children.isEmpty } ?? false
            if wasEmptyGroup != isEmptyGroup {
                if isEmptyGroup { emptyTabGroupIDs.insert(id) } else { emptyTabGroupIDs.remove(id) }
            }
            notify(id)
            // Its readers were told and read it again if they still show it, which makes a new one. Kept, there was one
            // for every tab, folder and group of the session.
            if newValue == nil { signals[id] = nil }
        }
    }

    /// Change counters held, for tests.
    @ObservationIgnored public var signalCount: Int { signals.count }

    /// How many items are tabs, kept as items change: the performance recorder reads it every
    /// five seconds, and counting 2,600 items there cost 2–6 ms of the main thread (GitHub #214).
    public var tabCount: Int {
        _ = version
        return tabs
    }

    public var all: [UUID: SidebarItem] {
        _ = version
        return storage
    }

    public var values: Dictionary<UUID, SidebarItem>.Values { all.values }

    /// Depend on `id` without reading it (state kept elsewhere, keyed by the item: expansion,
    /// selection).
    public func observe(_ id: UUID) { _ = signal(id).version }

    /// What reads `id` is out of date.
    public func notify(_ id: UUID) {
        signal(id).version &+= 1
        version &+= 1
        changeCount &+= 1
    }

    private func signal(_ id: UUID) -> ItemSignal {
        if let s = signals[id] { return s }
        let s = ItemSignal()
        signals[id] = s
        return s
    }
}
