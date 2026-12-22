import Foundation

/// The tabs archived since archive.json was last written whole, in a small file beside it (archive-recent.json): every
/// tab closed rewrote the whole archive, 3–5 MB once it holds thousands. Only entries put in front of the archive go
/// here. Anything else (one restored, removed or cleared, an import) writes archive.json whole again, and so does quitting.
public struct ArchiveRecent: Codable, Equatable, Sendable {
    /// The checksum of the archive.json these belong in front of. With another archive.json beside it (written whole
    /// after these, or by an older Cra) they are not used: an entry removed since would come back.
    public var base: String
    /// Newest first, as in the archive.
    public var entries: [ArchivedItem]

    public init(base: String, entries: [ArchivedItem]) {
        self.base = base
        self.entries = entries
    }

    /// The file is folded into archive.json past this many entries, so it stays small.
    public static let foldsPast = 200

    /// The archive as it was: `whole`, archive.json's entries, behind these when they belong to it. `wholeChecksum` is that
    /// file's (nil: there is none). `wholeUnreadable`: it is damaged and set aside, so these are all there is to keep.
    public static func joined(_ recent: ArchiveRecent?, whole: [ArchivedItem], wholeChecksum: String?,
                              wholeUnreadable: Bool) -> (archive: [ArchivedItem], recentCount: Int) {
        guard let recent, let wholeChecksum, wholeUnreadable || recent.base == wholeChecksum else { return (whole, 0) }
        let all = recent.entries + whole
        return (Array(all.prefix(ArchiveLimit.kept)), recent.entries.count)
    }
}

/// What the next save of the archive has to write. Every change means the whole file unless it is known to have only put
/// entries in front.
public struct ArchiveGrowth: Equatable, Sendable {
    /// Entries put in front since archive.json was written whole; nil: it changed in another way.
    public private(set) var added: Int?

    public init(added: Int? = nil) { self.added = added }

    /// This growth and one more entry in front.
    public func withOneMore() -> ArchiveGrowth { ArchiveGrowth(added: added.map { $0 + 1 }) }

    /// Called as a save is made: how many of the archive's first entries it writes to the small file, or nil for the
    /// whole archive, from which the count starts over.
    public mutating func next() -> Int? {
        if let added, added > 0, added <= ArchiveRecent.foldsPast { return added }
        added = 0
        return nil
    }
}
