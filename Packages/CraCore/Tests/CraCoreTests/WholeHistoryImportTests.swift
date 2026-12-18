import Foundation
import SQLite3
import Testing
@testable import CraCore

/// The whole history of the browser an import came from goes into the profile's Chromium history, without the
/// import waiting for it (GitHub #1726, #1761).
struct WholeHistoryImportTests {
    /// A SQLite database in a folder of its own, run on with plain SQL.
    private final class DB {
        let dir: URL
        let path: String
        var handle: OpaquePointer?

        init(_ name: String) {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("whole-history-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            path = dir.appendingPathComponent(name).path
            sqlite3_open(path, &handle)
        }

        deinit {
            sqlite3_close(handle)
            try? FileManager.default.removeItem(at: dir)
        }

        @discardableResult
        func run(_ sql: String) -> Bool { sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK }

        func rows(_ sql: String) -> [[String]] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(statement) }
            var out: [[String]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                out.append((0..<sqlite3_column_count(statement)).map { i in
                    sqlite3_column_text(statement, i).map { String(cString: $0) } ?? ""
                })
            }
            return out
        }
    }

    /// The file the import leaves for the engine, made from `source` as the app makes it, read as the engine reads it.
    private func pendingRows(from source: DB, copy: (String) -> String) -> [[String]] {
        let pending = source.dir.appendingPathComponent("Default.\(UUID().uuidString).sqlite").path
        #expect(source.run("ATTACH DATABASE '\(pending)' AS pending"))
        #expect(source.run(copy("pending")))
        #expect(source.run("DETACH DATABASE pending"))
        var handle: OpaquePointer?
        sqlite3_open_v2(pending, &handle, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, WholeHistoryImport.engineQuery, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var out: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            out.append((0..<5).map { i in sqlite3_column_text(statement, Int32(i)).map { String(cString: $0) } ?? "" })
        }
        return out
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"), .bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func everyVisitedPageOfAChromiumHistoryComesOverNewestFirst() {
        let arc = DB("History")
        arc.run("""
            CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER,
                               last_visit_time INTEGER, hidden INTEGER, favicon_id INTEGER);
            INSERT INTO urls VALUES (1, 'https://old.example/2019', 'Old', 3, 0, 13200000000000000, 0, 0);
            INSERT INTO urls VALUES (2, 'https://new.example/', 'New', 40, 6, 13400000000000000, 0, 0);
            INSERT INTO urls VALUES (3, 'https://hidden.example/frame', 'Frame', 2, 0, 13300000000000000, 1, 0);
            INSERT INTO urls VALUES (4, 'https://never.example/', 'Never', 0, 0, 13300000000000000, 0, 0);
            """)
        // Far more than the 3,000 history.json takes (ImportedVisitHistory.limit): nothing is left behind.
        arc.run("BEGIN")
        for i in 0..<5_000 {
            arc.run("INSERT INTO urls VALUES (\(10 + i), 'https://many.example/\(i)', 'Page \(i)', 1, 0, \(13_250_000_000_000_000 + i), 0, 0)")
        }
        arc.run("COMMIT")
        let rows = pendingRows(from: arc, copy: WholeHistoryImport.copyChromium(into:))
        #expect(rows.count == 5_002, "every visible, visited page")
        #expect(rows.first == ["https://new.example/", "New", "40", "6", "13400000000000000"], "the newest first, its counts kept")
        #expect(rows.last?.first == "https://old.example/2019", "a page from years ago comes too")
        #expect(!rows.contains { $0[0].contains("hidden.example") || $0[0].contains("never.example") })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func aFirefoxHistoryComesOverInChromiumsTimeWithItsTypedVisits() {
        let zen = DB("places.sqlite")
        zen.run("""
            CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, hidden INTEGER,
                                     typed INTEGER, last_visit_date INTEGER, frecency INTEGER);
            CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, place_id INTEGER, visit_date INTEGER, visit_type INTEGER);
            INSERT INTO moz_places VALUES (1, 'https://zen.example/', 'Zen', 3, 0, 1, 1700000000000000, 100);
            INSERT INTO moz_places VALUES (2, 'https://unvisited.example/', 'Bookmark only', 0, 0, 0, NULL, 0);
            INSERT INTO moz_historyvisits VALUES (1, 1, 1690000000000000, 2);
            INSERT INTO moz_historyvisits VALUES (2, 1, 1695000000000000, 1);
            INSERT INTO moz_historyvisits VALUES (3, 1, 1700000000000000, 2);
            """)
        let rows = pendingRows(from: zen, copy: WholeHistoryImport.copyFirefox(into:))
        #expect(rows == [["https://zen.example/", "Zen", "3", "2", "\(1_700_000_000_000_000 + WholeHistoryImport.firefoxEpochOffset)"]])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func aFileSaysWhichProfileItIsForAndOnlyItsOwnNameCounts() {
        let work = UUID()
        let job = WholeHistoryImport.Job(profile: work)
        #expect(WholeHistoryImport.Job(fileName: job.fileName) == job)
        let fallback = WholeHistoryImport.Job(profile: nil)
        #expect(fallback.fileName.hasPrefix("Default."))
        #expect(WholeHistoryImport.Job(fileName: fallback.fileName) == fallback)
        for other in ["Default.\(UUID().uuidString).sqlite-journal", ".DS_Store", "Default.not-a-uuid.sqlite",
                      "\(job.fileName).part", "Someone.\(UUID().uuidString).sqlite"] {
            #expect(WholeHistoryImport.Job(fileName: other) == nil, "\(other)")
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func aFileWaitsUntilTheEngineHasTakenItAndOneForADeletedProfileGoes() {
        let kept = UUID(), deleted = UUID()
        let jobs = [WholeHistoryImport.Job(profile: kept), WholeHistoryImport.Job(profile: deleted), WholeHistoryImport.Job(profile: nil)]
        let sorted = WholeHistoryImport.jobs(fileNames: jobs.map(\.fileName) + ["notes.txt"], knownProfiles: [kept])
        #expect(Set(sorted.run) == Set([jobs[0], jobs[2]]))
        #expect(sorted.drop == [jobs[1].fileName])
        #expect(WholeHistoryImport.finished(engineAnswer: 412_000), "taken in: the file goes")
        #expect(WholeHistoryImport.finished(engineAnswer: 0), "nothing new (imported before): it goes too")
        #expect(WholeHistoryImport.finished(engineAnswer: -1), "unreadable: nothing to retry")
        #expect(!WholeHistoryImport.finished(engineAnswer: -2), "Cra quitting: kept for the next launch")
    }
}
