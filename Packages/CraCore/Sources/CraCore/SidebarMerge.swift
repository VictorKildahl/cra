import Foundation

/// Two Macs' sidebars put together for sync (SettingsSyncService). `base` is the bundle both
/// were written from, `local` this Mac's sidebar now, `remote` the bundle the other Mac wrote.
/// What changed on one Mac since `base` is kept. Where both changed one item, each of its fields
/// is the other Mac's (the later bundle's) unless only this Mac changed it, with the children of a
/// folder put together. Profiles made on either Mac and the Default name changed only here stay. An item gone
/// on either Mac stays gone: a tab closed on one Mac came back because the other Mac wrote its
/// whole sidebar first (reported by a user, 13 Nov 2026).
public enum SidebarMerge {
    public static func merge(base: SidebarDocument, local: SidebarDocument, remote: SidebarDocument) -> SidebarDocument {
        var result = remote
        result.version = max(local.version, remote.version)
        result.items = mergeItems(base: base.items, local: local.items, remote: remote.items)
        result.spaces = mergeByID(base: base.spaces, local: local.spaces, remote: remote.spaces)
        // A space both Macs changed is the other Mac's whole; its lock isn't lost with it (#929).
        let was = table(base.spaces), here = table(local.spaces), there = table(remote.spaces)
        for i in result.spaces.indices {
            guard let l = here[result.spaces[i].id], let r = there[l.id] else { continue }
            result.spaces[i].locked = SpaceLock.merged(base: was[l.id], local: l, remote: r)
        }
        let spaceIDs = Set(result.spaces.map(\.id))
        var order = mergeList(base: base.spaceOrder, local: local.spaceOrder, remote: remote.spaceOrder).filter { spaceIDs.contains($0) }
        order += result.spaces.map(\.id).filter { !order.contains($0) }
        result.spaceOrder = order
        if local.profiles != nil || remote.profiles != nil {
            result.profiles = mergeByID(base: base.profiles ?? [], local: local.profiles ?? [], remote: remote.profiles ?? [])
        }
        if local.defaultProfileName != base.defaultProfileName, remote.defaultProfileName == base.defaultProfileName {
            result.defaultProfileName = local.defaultProfileName
        }
        if local.profileFavorites != base.profileFavorites, remote.profileFavorites == base.profileFavorites {
            result.profileFavorites = local.profileFavorites
        }
        return result
    }

    /// No bundle both Macs had (#1199): the other Mac's sidebar put together with this one, nothing deleted. What only
    /// one Mac has stays, and an item both have is the other Mac's, as when both changed it. Applied whole instead, the
    /// bundle took with it everything changed here since: two Mac users on one Mac, one in use writing many bundles
    /// while the other's folder brought it none, lost their new pinned tabs (Discord, 4 Dec 2026). A tab the other Mac
    /// closed since stays here, the price of having nothing to tell a close there from an open here.
    public static func mergeWithoutBase(local: SidebarDocument, remote: SidebarDocument) -> SidebarDocument {
        var base = remote
        base.items = []
        base.spaces = []
        base.spaceOrder = []
        base.defaultProfileName = local.defaultProfileName
        base.profiles = local.profiles
        base.profileFavorites = local.profileFavorites
        var result = merge(base: base, local: local, remote: remote)
        if local.profiles != nil || remote.profiles != nil {
            result.profiles = mergeByID(base: [], local: local.profiles ?? [], remote: remote.profiles ?? [])
        }
        if local.profileFavorites != nil || remote.profileFavorites != nil {
            let there = remote.profileFavorites ?? []
            result.profileFavorites = there + (local.profileFavorites ?? []).filter { f in !there.contains { $0.profileID == f.profileID } }
        }
        return result
    }

    /// The other Mac's items in its order, then the ones made here since `base`. Each child list
    /// names only items in the result and each item is under its parent.
    static func mergeItems(base: [SidebarItem], local: [SidebarItem], remote: [SidebarItem]) -> [SidebarItem] {
        let b = table(base), l = table(local), r = table(remote)
        var ids: [UUID] = []
        var seen = Set<UUID>()
        for it in remote + local where seen.insert(it.id).inserted { ids.append(it.id) }
        var out: [UUID: SidebarItem] = [:]
        for id in ids {
            if let merged = mergeItem(base: b[id], local: l[id], remote: r[id]) { out[id] = merged }
        }
        // An item whose folder (or space's list) is gone on the other Mac, made or moved into it
        // here: it goes to the nearest folder up the chain still there, not to the first space.
        for (id, var it) in out {
            guard let p = it.parentID, out[p] == nil else { continue }
            var up: UUID? = p
            var steps = 0
            while let cur = up, out[cur] == nil, steps < 64 {
                up = (l[cur] ?? r[cur] ?? b[cur])?.parentID
                steps += 1
            }
            guard let found = up, out[found] != nil else { continue }
            it.parentID = found
            out[id] = it
        }
        // Concurrent moves can form a parent cycle (one Mac moves F1 into F2 while the other moves
        // F2 into F1). Neither triggers orphan reparenting and both still appear in each other's
        // children, so repair() would leave them detached and unreachable. Break cycles before
        // reconciling children lists and collapsing splits.
        breakCycles(ids: ids, out: &out, b: b, l: l, r: r)
        for (id, var it) in out {
            var kept = Set<UUID>()
            it.children = it.children.filter { out[$0]?.parentID == id && kept.insert($0).inserted }
            out[id] = it
        }
        // Sets, not `children.contains`: Today can hold thousands of tabs.
        var listed = out.mapValues { Set($0.children) }
        for id in ids {
            guard let it = out[id], let parentID = it.parentID, var parent = out[parentID], listed[parentID]?.contains(id) == false else { continue }
            parent.children.append(id)
            out[parentID] = parent
            listed[parentID]?.insert(id)
        }
        // Each Mac closed a different pane of one split: the pane left takes the split's place.
        ThinSplits.collapse(&out)
        return ids.compactMap { out[$0] }
    }

    private static func breakCycles(ids: [UUID], out: inout [UUID: SidebarItem], b: [UUID: SidebarItem],
                                    l: [UUID: SidebarItem], r: [UUID: SidebarItem]) {
        let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        var safe = Set<UUID>()
        for start in ids where out[start] != nil {
            while !safe.contains(start) {
                var path: [UUID] = []
                var pathIndex: [UUID: Int] = [:]
                var cur: UUID? = start
                var brokeCycle = false
                while let id = cur {
                    if safe.contains(id) { break }
                    if let cycleStart = pathIndex[id] {
                        let victim = cycleVictim(Array(path[cycleStart...]), order: order, out: out, b: b, l: l, r: r)
                        let fallback = fallbackParent(for: victim, out: out, b: b, l: l, r: r)
                        out[victim]?.parentID = fallback
                        brokeCycle = true
                        break
                    }
                    guard let item = out[id] else { break }
                    pathIndex[id] = path.count
                    path.append(id)
                    cur = item.parentID
                }
                if !brokeCycle { safe.formUnion(path) }
            }
        }
    }

    /// Prefer clearing a container that somehow gained a parent, then reverting a local-only move
    /// so remote wins (matching `mergeItem`), then any move from `base`, then deterministic `ids` order.
    private static func cycleVictim(_ cycle: [UUID], order: [UUID: Int], out: [UUID: SidebarItem],
                                    b: [UUID: SidebarItem], l: [UUID: SidebarItem], r: [UUID: SidebarItem]) -> UUID {
        func priority(_ id: UUID) -> Int {
            if out[id]?.container != nil { return -1 }
            guard let base = b[id] else { return 2 }
            let localMoved = l[id]?.parentID != base.parentID
            let remoteMoved = r[id]?.parentID != base.parentID
            if localMoved && !remoteMoved { return 0 }
            if out[id]?.parentID != base.parentID { return 1 }
            return 2
        }
        return cycle.min { a, b in
            let pa = priority(a), pb = priority(b)
            if pa != pb { return pa < pb }
            return (order[a] ?? .max) < (order[b] ?? .max)
        } ?? cycle[0]
    }

    /// Find the nearest existing ancestor in `out` that terminates without hitting `id`, any cycle,
    /// or a missing item. Returns `nil` when none exists so `SidebarStore.repair()` moves it to Today.
    private static func fallbackParent(for id: UUID, out: [UUID: SidebarItem], b: [UUID: SidebarItem],
                                       l: [UUID: SidebarItem], r: [UUID: SidebarItem]) -> UUID? {
        if out[id]?.container != nil { return nil }
        for table in [b, r, l] {
            var cur = table[id]?.parentID
            var seen = Set<UUID>()
            while let c = cur, seen.insert(c).inserted {
                if c != id, out[c] != nil, isSafeParent(c, for: id, in: out) { return c }
                cur = table[c]?.parentID
            }
        }
        return nil
    }

    private static func isSafeParent(_ candidate: UUID, for node: UUID, in out: [UUID: SidebarItem]) -> Bool {
        var seen: Set<UUID> = [node]
        var cur: UUID? = candidate
        while let id = cur {
            guard let item = out[id], seen.insert(id).inserted else { return false }
            cur = item.parentID
        }
        return true
    }

    static func mergeItem(base: SidebarItem?, local: SidebarItem?, remote: SidebarItem?) -> SidebarItem? {
        switch (base, local, remote) {
        case (nil, nil, nil): return nil
        case (nil, let l?, nil): return l
        case (nil, nil, let r?): return r
        case (nil, let l?, let r?):
            // Without a common bundle even Today has no base. Taking only its remote children
            // left local tabs for the repair pass to append at the bottom in UUID order.
            var m = r
            m.children = mergeList(base: [], local: l.children, remote: r.children)
            return m
        case (_?, nil, _): return nil
        case (_?, _, nil): return nil
        case (let b?, let l?, let r?):
            if l == b { return r }
            if r == b { return l }
            // Changed on both Macs: field by field. The whole item was the other Mac's, parent and all,
            // so tabs made into a split here while the other Mac only looked at them went back to Today
            // and left the split with no panes (#921, reported on X).
            var m = r
            func keepLocal<V: Equatable>(_ key: WritableKeyPath<SidebarItem, V>) {
                if l[keyPath: key] != b[keyPath: key], r[keyPath: key] == b[keyPath: key] { m[keyPath: key] = l[keyPath: key] }
            }
            keepLocal(\.parentID)
            keepLocal(\.title)
            keepLocal(\.isUnread)
            keepLocal(\.folderIcon)
            // Both keys as one: an SF Symbol here and Arc's glyph there would otherwise both survive.
            keepLocal(\.folderIconPick)
            keepLocal(\.folderIconReplaces)
            keepLocal(\.liveFolder)
            keepLocal(\.tabGroup)
            // A link group renamed here is a plain folder for good (SidebarStore.rename).
            keepLocal(\.linkGroup)
            keepLocal(\.linkGroupSource)
            keepLocal(\.groupColor)
            keepLocal(\.tabColor)
            keepLocal(\.groupIconKey)
            keepLocal(\.groupShowsFolder)
            keepLocal(\.groupMaker)
            m.children = mergeList(base: b.children, local: l.children, remote: r.children)
            m.data = mergeData(base: b.data, local: l.data, remote: r.data)
            return m
        }
    }

    /// A tab's or a split's data changed on both Macs: the other Mac's, unless all it changed is when
    /// it was looked at (and which pane had focus), as a Mac does with every look; then this Mac's. The
    /// later look either way, or this Mac's would read as idle to the archive pass.
    static func mergeData(base: ItemData, local: ItemData, remote: ItemData) -> ItemData {
        if local == base { return remote }
        if remote == base { return local }
        func later(_ a: Date?, _ b: Date?) -> Date? {
            guard let a else { return b }
            guard let b else { return a }
            return max(a, b)
        }
        switch (base, local, remote) {
        case (.tab(let b), .tab(let l), .tab(let r)):
            func page(_ t: TabData) -> TabData { var t = t; t.timeLastActiveAt = nil; return t }
            var t = page(r) == page(b) ? l : r
            t.timeLastActiveAt = later(l.timeLastActiveAt, r.timeLastActiveAt)
            return .tab(t)
        case (.split(let b), .split(let l), .split(let r)):
            func layout(_ s: SplitData) -> SplitData { var s = s; s.timeLastActiveAt = nil; s.focusTabID = nil; return s }
            var s = layout(r) == layout(b) ? l : r
            s.focusTabID = l.focusTabID != b.focusTabID && r.focusTabID == b.focusTabID ? l.focusTabID : r.focusTabID
            s.timeLastActiveAt = later(l.timeLastActiveAt, r.timeLastActiveAt)
            return .split(s)
        default:
            return remote
        }
    }

    /// The other Mac's in its order, then the ones made here; one gone on either Mac is left out,
    /// and one both changed is the other Mac's, as with items.
    static func mergeByID<T: Identifiable & Equatable>(base: [T], local: [T], remote: [T]) -> [T] where T.ID == UUID {
        let b = table(base), l = table(local), r = table(remote)
        var ids: [UUID] = []
        var seen = Set<UUID>()
        for it in remote + local where seen.insert(it.id).inserted { ids.append(it.id) }
        return ids.compactMap { id in
            switch (b[id], l[id], r[id]) {
            case (nil, let l?, nil): return l
            case (nil, _, let r?): return r
            case (_?, nil, _), (_?, _, nil), (nil, nil, nil): return nil
            case (let b?, let l?, let r?): return l != b && r == b ? l : r
            }
        }
    }

    /// Opening or closing a tab on the other Mac shouldn't undo a drag here. Compare only the
    /// rows that survived on both Macs. If both reordered them or there is no common bundle,
    /// keep the other Mac's order of shared rows.
    public static func mergeList(base: [UUID], local: [UUID], remote: [UUID]) -> [UUID] {
        if local == base { return remote }
        if remote == base { return local }
        let shared = Set(local).intersection(remote)
        let original = base.filter(shared.contains)
        let surviving = Set(original)
        let keepLocalOrder = original.count > 1
            && remote.filter(surviving.contains) == original && local.filter(surviving.contains) != original

        // Each run of new rows stays after the last shared row it followed, or at the top.
        // Collect the runs in one pass since thousands of tabs can be missing from an older bundle.
        let baseSet = Set(base)
        var after: [UUID?: [UUID]] = [:]
        var seen = Set<UUID>()
        for list in [local, remote] {
            var previous: UUID?
            for id in list {
                if shared.contains(id) { previous = id }
                else if !baseSet.contains(id), seen.insert(id).inserted { after[previous, default: []].append(id) }
            }
        }
        let order = keepLocalOrder ? local : remote
        var result = after[nil] ?? []
        for id in order where shared.contains(id) && seen.insert(id).inserted {
            result.append(id)
            if let added = after[id] { result += added }
        }
        return result
    }

    private static func table<T: Identifiable>(_ items: [T]) -> [UUID: T] where T.ID == UUID {
        Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
}

/// The bundles this Mac wrote or applied, newest first (`sync-history.json` in the data folder),
/// so a bundle the other Mac wrote from one of them is merged with what changed here since
/// (SidebarMerge). The last few, and the ones another Mac is tied to (#1199).
public struct SyncHistory: Codable, Equatable {
    public struct Entry: Codable, Equatable {
        public var id: UUID
        public var document: SidebarDocument
        /// The bundle's settings, what SettingsMerge merges against. With no settings in an older history,
        /// sync takes each choice the incoming file supplies.
        public var settings: AppSettings?
        /// The bundle's easels without their pictures, what Easel.merge merges against. Nil for a bundle without
        /// easels and in a history an older Cra wrote: then no easel is deleted.
        public var easels: [Easel]?

        public init(id: UUID, document: SidebarDocument, settings: AppSettings? = nil, easels: [Easel]? = nil) {
            self.id = id
            self.document = document
            self.settings = settings
            self.easels = easels
        }
    }

    public static let limit = 8

    public var entries: [Entry] = []
    /// The bundle last applied from each other Mac, by its deviceID, kept past `limit` (#1199). Missing in an older
    /// Cra's history.
    public var appliedFrom: [String: UUID]?
    /// The newest bundle each other Mac's manifest names that this Mac has too, by its deviceID, kept past `limit`: what
    /// that Mac's next bundle is merged against here. Missing in an older Cra's history.
    public var listedBy: [String: UUID]?

    public init() {}

    /// `from`: the other Mac whose bundle this is, applied here.
    public mutating func remember(_ id: UUID, _ document: SidebarDocument, settings: AppSettings? = nil, easels: [Easel]? = nil,
                                  from device: String? = nil) {
        entries.removeAll { $0.id == id }
        entries.insert(Entry(id: id, document: document, settings: settings, easels: easels), at: 0)
        if let device {
            var applied = appliedFrom ?? [:]
            applied[device] = id
            appliedFrom = applied
        }
        trim()
    }

    /// Another Mac's manifest, seen in the folder: the newest bundle it was written from that this Mac has too stays
    /// until that Mac names a newer one, however many bundles this Mac writes meanwhile. A Mac in use writes one at
    /// every change, last-active times too, so the last few were minutes; the other Mac's next bundle, written hours
    /// later from one of these, then had no base here and replaced the sidebar whole (#1199). Whether that changed.
    @discardableResult
    public mutating func saw(_ manifest: SyncManifest) -> Bool {
        guard let id = baseEntry(for: manifest)?.id, listedBy?[manifest.deviceID] != id else { return false }
        var listed = listedBy ?? [:]
        listed[manifest.deviceID] = id
        listedBy = listed
        trim()
        return true
    }

    /// The last `limit` bundles, and older ones only while another Mac is tied to them (`appliedFrom`, `listedBy`).
    private mutating func trim() {
        let kept = Set((appliedFrom ?? [:]).values).union((listedBy ?? [:]).values)
        var free = entries.filter { !kept.contains($0.id) }.count
        while free > Self.limit, let last = entries.lastIndex(where: { !kept.contains($0.id) }) {
            entries.remove(at: last)
            free -= 1
        }
        let ids = Set(entries.map(\.id))
        appliedFrom = appliedFrom?.filter { ids.contains($0.value) }
        listedBy = listedBy?.filter { ids.contains($0.value) }
    }

    public func document(for id: UUID?) -> SidebarDocument? {
        guard let id else { return nil }
        return entries.first { $0.id == id }?.document
    }

    /// What to merge a bundle against: the newest of the bundles its writer had (`parentIDs`,
    /// newest first) that this Mac has too. With none in common, sync uses `SidebarMerge.mergeWithoutBase`.
    public func base(for manifest: SyncManifest) -> SidebarDocument? {
        baseEntry(for: manifest)?.document
    }

    /// The settings of the same bundle `base(for:)` picks; nil when it has none (written by an older Cra).
    public func baseSettings(for manifest: SyncManifest) -> AppSettings? {
        baseEntry(for: manifest)?.settings
    }

    /// The easels of the newest of the manifest's `easelParentIDs` remembered with easels; nil when there is none.
    /// The bundle last applied from the same Mac stands in when newer here, as for the sidebar (#2165).
    public func baseEasels(for manifest: SyncManifest) -> [Easel]? {
        newestKnown(manifest, among: manifest.easelParentIDs ?? [], where: { $0.easels != nil })?.easels
    }

    /// The newest parent this Mac has, or the bundle last applied from the same Mac when that is newer here (#2165).
    /// A bundle is only applied when written after the last one applied (SettingsSync.shouldApply), so a later one from
    /// that Mac was written from it. A Mac that writes more bundles than it keeps (one per Library restore) stops naming
    /// it, and the older parent found instead read what it changed since as closed here. It falls out only behind `limit`
    /// newer ones, so only then: fewer, and that Mac didn't grow from it (its data folder put back from a backup), and the
    /// parent named stays the base. With no parent in common nothing is deleted, as before.
    private func baseEntry(for manifest: SyncManifest) -> Entry? {
        newestKnown(manifest, among: manifest.parentIDs ?? [], where: { _ in true })
    }

    /// The first of `ids` this Mac has (and `accepts`), or the bundle last applied from the manifest's Mac when that is
    /// newer here and `limit` or more of `ids` come before the one found (`baseEntry`).
    private func newestKnown(_ manifest: SyncManifest, among ids: [UUID], where accepts: (Entry) -> Bool) -> Entry? {
        var found: (offset: Int, index: Int)?
        for (offset, id) in ids.enumerated() {
            if let i = entries.firstIndex(where: { $0.id == id && accepts($0) }) { found = (offset, i); break }
        }
        guard let found else { return nil }
        if found.offset >= Self.limit, let applied = appliedFrom?[manifest.deviceID], applied != manifest.id,
           let index = entries.firstIndex(where: { $0.id == applied }), index < found.index, accepts(entries[index]) {
            return entries[index]
        }
        return entries[found.index]
    }

    /// The ids a bundle written now names as its parents (`SyncManifest.parentIDs`).
    public var ids: [UUID] { entries.map(\.id) }
    /// Whether a remembered bundle held the easel, so a Mac may merge against it.
    public func remembers(easel id: UUID) -> Bool { entries.contains { $0.easels?.contains { $0.id == id } == true } }
    /// The bundles remembered with their easels, newest first: a manifest's `easelParentIDs`.
    public var easelIDs: [UUID] { entries.filter { $0.easels != nil }.map(\.id) }
}
