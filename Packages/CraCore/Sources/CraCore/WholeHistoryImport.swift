import Foundation

/// The whole history of the browser an import came from, brought into the Cra profile's Chromium history (GitHub #1726,
/// Ian-Georgii; #1761, giladgd: "I want to have the full history"). Arc keeps no history of its own: ⌘T asks the
/// profile's Chromium history, which its import fills. Cra's ⌘T asks it too (ChromiumHistorySearch, #730) and the
/// engine keeps it whole, so every page visited in the other browser comes up in ⌘T, however old.
///
/// The import itself doesn't wait for it: the pages visited last still go into history.json at once
/// (ImportedVisitHistory), and the rest is copied out of the other browser's database into a small file of its own in
/// the data folder, which the engine takes into the profile's history a batch at a time on its history thread. The file
/// is removed once the history has every row, so a quit halfway leaves it for the next launch, and pages the history has
/// already are skipped, so taking a file again adds nothing twice.
public enum WholeHistoryImport {
    /// The data folder's folder for the files still to take in.
    public static let folder = "History Import"
    /// The one table of such a file.
    public static let table = "pages"

    /// Copies the visible pages of a Chromium History (attached as `main`) into `schema`'s `pages`.
    public static func copyChromium(into schema: String) -> String {
        """
        CREATE TABLE \(schema).\(table) AS
        SELECT url, title, visit_count, typed_count, last_visit_time FROM main.urls
        WHERE hidden = 0 AND visit_count > 0 AND last_visit_time > 0
        """
    }

    /// Firefox and Zen count microseconds from 1970; Chromium's history from 1601.
    public static let firefoxEpochOffset: Int64 = 11_644_473_600_000_000

    /// Copies the visible pages of a Firefox or Zen places.sqlite (attached as `main`) into `schema`'s `pages`, their
    /// times turned into Chromium's and the typed count from their typed visits.
    public static func copyFirefox(into schema: String) -> String {
        """
        CREATE TABLE \(schema).\(table) AS
        SELECT p.url AS url, p.title AS title, p.visit_count AS visit_count,
               (SELECT COUNT(*) FROM main.moz_historyvisits v WHERE v.place_id = p.id AND v.visit_type = 2) AS typed_count,
               p.last_visit_date + \(firefoxEpochOffset) AS last_visit_time
        FROM main.moz_places p
        WHERE p.hidden = 0 AND p.visit_count > 0 AND p.last_visit_date > 0
        """
    }

    /// A page of a history the import reads itself rather than copies with SQL: Yab's history.json (#2108).
    public struct Page: Equatable, Sendable {
        public let url: String
        public let title: String
        public let visitCount: Int
        /// Chromium's time: microseconds since 1601-01-01.
        public let lastVisitTime: Int64

        public init(url: String, title: String, visitCount: Int, lastVisitTime: Int64) {
            self.url = url
            self.title = title
            self.visitCount = visitCount
            self.lastVisitTime = lastVisitTime
        }
    }

    /// Seconds from 1601-01-01, where Chromium's history counts from, to 2001-01-01, where Yab's history.json does.
    public static let yabEpochOffset: Int64 = 12_622_780_800

    /// The pages of Yab's history.json (#2108), a history of its own that goes back further than its Chromium history
    /// and holds what Yab brought in from other browsers: an array of `{url, title, count, last, key}`, `last` in
    /// seconds since 2001-01-01. An entry without an address or a time, never visited, or dated before Chromium's
    /// epoch is left out; one without a count was visited once. Nothing for a file that isn't such a list.
    public static func yabPages(_ data: Data) -> [Page] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        return list.compactMap { item in
            guard let e = item as? [String: Any], let url = e["url"] as? String, !url.isEmpty,
                  let last = (e["last"] as? NSNumber)?.doubleValue, last.isFinite else { return nil }
            let count = (e["count"] as? NSNumber)?.intValue ?? 1
            let seconds = last + Double(yabEpochOffset)
            guard count > 0, seconds > 0, seconds < Double(Int64.max / 1_000_000) else { return nil }
            return Page(url: url, title: e["title"] as? String ?? "", visitCount: count, lastVisitTime: Int64((seconds * 1_000_000).rounded()))
        }
    }

    /// The table of a file written page by page, the shape `engineQuery` reads.
    public static let createPages =
        "CREATE TABLE \(table) (url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER)"
    /// One page into it: url, title, visit_count, last_visit_time; nothing typed.
    public static let insertPage =
        "INSERT INTO \(table) (url, title, visit_count, typed_count, last_visit_time) VALUES (?, ?, ?, 0, ?)"

    /// What the engine reads from such a file: url, title, visit_count, typed_count, last_visit_time, the pages visited
    /// last first, so a page from last week is in ⌘T before one from years ago.
    public static let engineQuery = "SELECT url, title, visit_count, typed_count, last_visit_time FROM \(table) ORDER BY last_visit_time DESC"

    /// One file waiting to be taken in: the Cra profile it goes to (nil: Default), in its name, so the folder needs
    /// nothing else to say what's left.
    public struct Job: Hashable, Sendable {
        public let id: UUID
        public let profile: UUID?

        public init(id: UUID = UUID(), profile: UUID?) {
            self.id = id
            self.profile = profile
        }

        /// "<profile or Default>.<id>.sqlite".
        public var fileName: String { "\(profile?.uuidString ?? "Default").\(id.uuidString).sqlite" }

        /// The job a file of the folder stands for; nil for anything else in it (a half-written file has another name).
        public init?(fileName: String) {
            let parts = fileName.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[2] == "sqlite", let id = UUID(uuidString: String(parts[1])) else { return nil }
            if parts[0] == "Default" {
                profile = nil
            } else if let profile = UUID(uuidString: String(parts[0])) {
                self.profile = profile
            } else {
                return nil
            }
            self.id = id
        }
    }

    /// What became of a file the engine was given: the pages it added (the file is done with), or the engine's -1
    /// (the file or the profile's history can't be read: done with too, nothing to retry), or -2 (the engine isn't
    /// ready or Cra is quitting: kept for later).
    public static func finished(engineAnswer: Int) -> Bool { engineAnswer != -2 }

    /// The jobs in the folder's `fileNames`, and the files for a profile that's gone (not in `known`), to remove.
    public static func jobs(fileNames: [String], knownProfiles known: Set<UUID>) -> (run: [Job], drop: [String]) {
        var run: [Job] = [], drop: [String] = []
        for name in fileNames.sorted() {
            guard let job = Job(fileName: name) else { continue }
            if let p = job.profile, !known.contains(p) { drop.append(name) } else { run.append(job) }
        }
        return (run, drop)
    }
}
