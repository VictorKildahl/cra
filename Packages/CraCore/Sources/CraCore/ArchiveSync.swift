import Foundation

/// The Archive between Macs, with Settings ▸ Sync ▸ Sync through CloudKit only (GitHub #2166, Victor 20 Dec 2026). The
/// bundle (sidebar, settings, shortcuts, easels) never held the Archive, so a tab one Mac archived was in no other Mac's
/// Library, and a tab a merge took out of the sidebar was in neither Mac's Archive (#2165).
///
/// The Archive travels as one record of its own beside the bundle (`path`, outside SettingsSync's files): never in the
/// manifest, so the Documents container, the iPhone and an older Cra, which take only a bundle whose every file they know,
/// see nothing of it, and a released Cra on CloudKit ignores a record it doesn't know. The record holds the last
/// `window` of this Mac's Archive and what left it in that time (restored, removed, cleared): `gone`. The other Mac adds
/// the entries it lacks, unless the tab is open in its sidebar, and drops the ones the first Mac took out after they
/// were archived. Both Macs end with the same entries, so neither sends again.
public enum ArchiveSync {
    /// The record's path: not a bundle path (CloudSync.isBundlePath), so it never enters the mirror or a manifest.
    public static let path = "Archive/archive.json"
    /// How far back the record reaches: 30 days, about 850 KB for the reporter's 957 entries.
    public static let window: TimeInterval = 30 * 86_400

    /// One Mac's recent Archive. Entries newest first; `gone` by id with when they left.
    public struct Payload: Equatable, Sendable {
        public var entries: [ArchivedItem]
        public var gone: [UUID: Date]

        public init(entries: [ArchivedItem], gone: [UUID: Date]) {
            self.entries = entries
            self.gone = gone
        }
    }

    /// The record for `archive` (this Mac's, newest first) and its removals, at `now`.
    /// `open`: the other Mac's entries this one left out because the tab is still open here (merge's `open`); they go
    /// back up with this Mac's, or this Mac's record would take them out of the other's Archive.
    public static func payload(archive: [ArchivedItem], gone: [UUID: Date], open: [ArchivedItem] = [], now: Date) -> Payload {
        let since = now.addingTimeInterval(-window)
        let ids = Set(archive.map(\.id))
        let entries = archive + open.filter { !ids.contains($0.id) }
        return Payload(entries: newestFirst(entries.filter { $0.archivedAt.isAtOrAfter(since) }), gone: gone.filter { $0.value.isAtOrAfter(since) })
    }

    /// An entry as the last round saw it: enough to tell later that it left.
    public struct Seen: Codable, Equatable, Sendable {
        public var id: UUID
        public var at: Date
        public init(id: UUID, at: Date) { self.id = id; self.at = at }
    }

    /// What this Mac keeps between rounds (`<data folder>/CloudSync/archive-sync.json`): its recent entries at the last
    /// round, and what left its Archive within the window. A new file; nothing else reads it.
    public struct Local: Codable, Equatable, Sendable {
        public var seen: [Seen]
        public var gone: [Seen]
        public init(seen: [Seen] = [], gone: [Seen] = []) { self.seen = seen; self.gone = gone }
        public var goneByID: [UUID: Date] { Dictionary(gone.map { ($0.id, $0.at) }) { a, b in max(a, b) } }
        public init(archive: [ArchivedItem], gone: [UUID: Date], now: Date) {
            let since = now.addingTimeInterval(-ArchiveSync.window)
            seen = archive.filter { $0.archivedAt.isAtOrAfter(since) }.map { Seen(id: $0.id, at: $0.archivedAt) }
            self.gone = gone.filter { $0.value.isAtOrAfter(since) }.map { Seen(id: $0.key, at: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString }
        }
    }

    /// The entries that left the archive since it was `before`, with `now`, added to `known` (older ones forgotten). An
    /// entry older than every one still kept left by the archive's limit (ArchiveLimit drops the oldest), not by a
    /// person: the other Mac keeps it.
    public static func gone(before: [ArchivedItem], after: [ArchivedItem], known: [UUID: Date], now: Date) -> [UUID: Date] {
        gone(seen: before.map { Seen(id: $0.id, at: $0.archivedAt) }, after: after, known: known, now: now)
    }

    public static func gone(seen before: [Seen], after: [ArchivedItem], known: [UUID: Date], now: Date) -> [UUID: Date] {
        let since = now.addingTimeInterval(-window)
        var gone = known.filter { $0.value.isAtOrAfter(since) }
        let kept = Set(after.map(\.id))
        let oldestKept = after.map(\.archivedAt).min()
        for entry in before where !kept.contains(entry.id) && entry.at.isAtOrAfter(since) {
            // The limit never empties an archive: with none kept, everything that went was taken out (Clear, browsing data).
            if let oldestKept, entry.at < oldestKept { continue }
            gone[entry.id] = now
        }
        return gone
    }

    /// This Mac's Archive with another Mac's record merged in. `inSidebar`: tabs open in this Mac's sidebar, which don't
    /// go in its Archive as well. `added` and `removed` count what changed, for cra.log.
    public static func merge(local: [ArchivedItem], gone localGone: [UUID: Date], remote: Payload, inSidebar: Set<UUID>,
                             now: Date) -> (archive: [ArchivedItem], gone: [UUID: Date], open: [ArchivedItem], added: Int, removed: Int) {
        let since = now.addingTimeInterval(-window)
        var gone = localGone.filter { $0.value.isAtOrAfter(since) }
        for (id, at) in remote.gone where at.isAtOrAfter(since) { gone[id] = max(gone[id] ?? at, at) }
        func left(_ entry: ArchivedItem) -> Bool { gone[entry.id].map { $0.isAtOrAfter(entry.archivedAt) } ?? false }
        // Only the other Mac's removals take entries out here: this Mac's own already did.
        let kept = local.filter { entry in remote.gone[entry.id].map { $0 < entry.archivedAt } ?? true }
        let ids = Set(kept.map(\.id))
        let new = remote.entries.filter { !ids.contains($0.id) && !left($0) }
        let added = new.filter { !inSidebar.contains($0.id) }
        let open = new.filter { inSidebar.contains($0.id) }
        var archive = kept
        if !added.isEmpty { archive = newestFirst(kept + added) }
        let overflow = ArchiveLimit.overflow(archive.count)
        if overflow > 0 { archive.removeLast(overflow) }
        return (archive, gone, open, added.count, local.count - kept.count)
    }

    // MARK: Bytes

    private struct Gone: Codable { var id: UUID; var at: Date }
    private struct Wire: Encodable {
        var entries: [ArchivedItem]
        var gone: [Gone]
    }
    /// Read entry by entry, so one a newer Cra wrote (a reason this one doesn't know) is left out, not the whole record.
    private struct Lenient: Decodable {
        var entries: [ArchivedItem]
        var gone: [Gone]
        private enum Keys: String, CodingKey { case entries, gone }
        private struct Skip: Decodable {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            var list = try c.nestedUnkeyedContainer(forKey: .entries)
            var entries: [ArchivedItem] = []
            while !list.isAtEnd {
                if let entry = try? list.decode(ArchivedItem.self) { entries.append(entry) } else { _ = try list.decode(Skip.self) }
            }
            self.entries = entries
            gone = (try? c.decode([Gone].self, forKey: .gone)) ?? []
        }
    }

    /// The record's bytes: the same archive always gives the same bytes, so an unchanged Archive is never sent again.
    public static func encode(_ payload: Payload) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let gone = payload.gone.map { Gone(id: $0.key, at: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString }
        return (try? encoder.encode(Wire(entries: payload.entries, gone: gone))) ?? Data()
    }

    public static func decode(_ data: Data) -> Payload? {
        let decoder = JSONDecoder()
        guard let wire = try? decoder.decode(Lenient.self, from: data) else { return nil }
        return Payload(entries: wire.entries, gone: Dictionary(wire.gone.map { ($0.id, $0.at) }) { a, b in max(a, b) })
    }

    /// Newest first; ties by id, so every Mac orders the same entries alike.
    private static func newestFirst(_ entries: [ArchivedItem]) -> [ArchivedItem] {
        entries.sorted { $0.archivedAt != $1.archivedAt ? $0.archivedAt > $1.archivedAt : $0.id.uuidString < $1.id.uuidString }
    }
}
