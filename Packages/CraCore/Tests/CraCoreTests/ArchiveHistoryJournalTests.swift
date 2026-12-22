import CraCore
import Foundation
import Testing

struct ArchiveHistoryJournalTests {
    private static func makeArchived(id: UUID, url: String, title: String = "Page", at seconds: TimeInterval = 1_700_000_000) -> ArchivedItem {
        let item = SidebarItem(
            id: id,
            parentID: nil,
            title: title,
            children: [],
            isUnread: false,
            createdAt: Date(timeIntervalSince1970: seconds),
            data: .tab(TabData(url: url, title: title))
        )
        return ArchivedItem(archivedAt: Date(timeIntervalSince1970: seconds), reason: .manual, sourceSpaceID: nil, wasPinned: false, item: item)
    }

    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-journal-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func decodeDetectsEmptyValidAndTornJournals() throws {
        let empty = NDJSONJournal.decode(HistoryJournalOp.self, from: Data())
        #expect(empty == JournalDecodeResult(ops: [], hadTornTail: false))

        let entry = HistoryEntry(url: "https://example.com/a", title: "A", lastVisit: Date(timeIntervalSince1970: 1_700_000_000), visitCount: 1)
        let valid = try NDJSONJournal.encode([HistoryJournalOp.put(entry)])
        let clean = NDJSONJournal.decode(HistoryJournalOp.self, from: valid)
        #expect(clean == JournalDecodeResult(ops: [.put(entry)], hadTornTail: false))

        // Valid JSON without a trailing newline must flag hadTornTail so the next append does not glue onto it.
        let missingNewline = Data(valid.dropLast())
        let unterminated = NDJSONJournal.decode(HistoryJournalOp.self, from: missingNewline)
        #expect(unterminated == JournalDecodeResult(ops: [.put(entry)], hadTornTail: true))

        // Truncated trailing JSON after a valid line keeps the valid op and flags hadTornTail.
        var truncated = valid
        truncated.append(Data("{\"put\":{\"_0\":{\"url\":\"https://broken".utf8))
        let torn = NDJSONJournal.decode(HistoryJournalOp.self, from: truncated)
        #expect(torn == JournalDecodeResult(ops: [.put(entry)], hadTornTail: true))
    }

    @Test func tornLastLineCompactsOnLoadSoNextAppendIsCleanlyReadable() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseURL = dir.appendingPathComponent("archive.json")
        let journalURL = dir.appendingPathComponent("archive.ndjson")
        let encoder = NDJSONJournal.makeEncoder()
        let decoder = NDJSONJournal.makeDecoder()

        let baseItem = Self.makeArchived(id: UUID(), url: "https://example.com/base")
        let goodItem = Self.makeArchived(id: UUID(), url: "https://example.com/good")
        let nextItem = Self.makeArchived(id: UUID(), url: "https://example.com/next")

        try encoder.encode([baseItem]).write(to: baseURL)
        var tornPayload = try NDJSONJournal.encode([ArchiveJournalOp.add(goodItem)], encoder: encoder)
        tornPayload.append(Data("{\"add\":{\"_0\":{\"archivedAt\":\"2026-11-01".utf8))
        try tornPayload.write(to: journalURL)

        let compact: ([ArchivedItem]) -> Bool = { snapshot in
            guard let encoded = try? encoder.encode(snapshot) else { return false }
            do {
                try encoded.write(to: baseURL, options: .atomic)
                try? FileManager.default.removeItem(at: journalURL)
                return true
            } catch {
                return false
            }
        }
        let loadBase: () -> [ArchivedItem] = {
            (try? decoder.decode([ArchivedItem].self, from: Data(contentsOf: baseURL))) ?? []
        }

        let loaded = NDJSONJournal.load(
            baseURL: baseURL,
            journalURL: journalURL,
            opType: ArchiveJournalOp.self,
            decoder: decoder,
            loadBase: loadBase,
            replay: ArchiveJournal.replay,
            compact: compact
        )
        #expect(loaded.compactedOnLoad)
        #expect(!loaded.discardedStaleJournal)
        #expect(loaded.journalOps == 0 && loaded.journalBytes == 0)
        #expect(loaded.snapshot.map(\.id) == [goodItem.id, baseItem.id])
        #expect(!FileManager.default.fileExists(atPath: journalURL.path), "load compacts torn journal and removes .ndjson")

        // A subsequent append writes to a fresh journal rather than concatenating onto the torn fragment.
        var current = [nextItem] + loaded.snapshot
        let appendResult = NDJSONJournal.appendOrCompact(
            [ArchiveJournalOp.add(nextItem)],
            to: journalURL,
            encoder: encoder,
            makeSnapshot: { current },
            compact: compact
        )
        if case .appended(let bytes) = appendResult {
            #expect(bytes > 0)
        } else {
            Issue.record("expected fresh append after torn-load compaction, got \(appendResult)")
        }

        let reloaded = NDJSONJournal.load(
            baseURL: baseURL,
            journalURL: journalURL,
            opType: ArchiveJournalOp.self,
            decoder: decoder,
            loadBase: loadBase,
            replay: ArchiveJournal.replay,
            compact: compact
        )
        #expect(!reloaded.compactedOnLoad)
        #expect(reloaded.snapshot.map(\.id) == [nextItem.id, goodItem.id, baseItem.id])
        current = reloaded.snapshot
        #expect(current.count == 3)
    }

    @Test func failedAppendFallsBackToCompactionAndLosesNothing() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseURL = dir.appendingPathComponent("archive.json")
        let journalURL = dir.appendingPathComponent("archive.ndjson")
        let encoder = NDJSONJournal.makeEncoder()
        let decoder = NDJSONJournal.makeDecoder()

        let first = Self.makeArchived(id: UUID(), url: "https://example.com/first")
        let second = Self.makeArchived(id: UUID(), url: "https://example.com/second")
        try encoder.encode([first]).write(to: baseURL)

        // Make journalURL read-only so real O_WRONLY | O_APPEND fails with EACCES.
        try Data("stale".utf8).write(to: journalURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journalURL.path)

        let compact: ([ArchivedItem]) -> Bool = { snapshot in
            guard let data = try? encoder.encode(snapshot) else { return false }
            do {
                try data.write(to: baseURL, options: .atomic)
                try? FileManager.default.removeItem(at: journalURL)
                return true
            } catch {
                return false
            }
        }

        let snapshot = [second, first]
        let result = NDJSONJournal.appendOrCompact(
            [ArchiveJournalOp.add(second)],
            to: journalURL,
            encoder: encoder,
            makeSnapshot: { snapshot },
            compact: compact
        )
        #expect(result == .compacted)
        #expect(!FileManager.default.fileExists(atPath: journalURL.path))
        let persisted = try decoder.decode([ArchivedItem].self, from: Data(contentsOf: baseURL))
        #expect(persisted.map(\.id) == [second.id, first.id])

        // Also verify injected write failure (e.g. partial ENOSPC) triggers compaction and returns .failed when compaction also fails.
        let injectedCompacted = NDJSONJournal.appendOrCompact(
            [ArchiveJournalOp.add(second)],
            to: journalURL,
            encoder: encoder,
            writeBytes: { _, _ in false },
            makeSnapshot: { snapshot },
            compact: compact
        )
        #expect(injectedCompacted == .compacted)

        let bothFailed = NDJSONJournal.appendOrCompact(
            [ArchiveJournalOp.add(second)],
            to: journalURL,
            encoder: encoder,
            writeBytes: { _, _ in false },
            makeSnapshot: { snapshot },
            compact: { _ in false }
        )
        #expect(bothFailed == .failed)
    }

    @Test func staleJournalOlderThanBaseFileIsDiscardedWithoutReplay() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseURL = dir.appendingPathComponent("history.json")
        let journalURL = dir.appendingPathComponent("history.ndjson")
        let encoder = NDJSONJournal.makeEncoder()
        let decoder = NDJSONJournal.makeDecoder()

        let downgraded = HistoryEntry(url: "https://example.com/downgraded", title: "Downgraded",
                                      lastVisit: Date(timeIntervalSince1970: 1_700_000_200), visitCount: 2)
        let obsolete = HistoryEntry(url: "https://example.com/obsolete", title: "Obsolete",
                                    lastVisit: Date(timeIntervalSince1970: 1_700_000_100), visitCount: 1)

        try NDJSONJournal.encode([HistoryJournalOp.put(obsolete)], encoder: encoder).write(to: journalURL)
        try encoder.encode([downgraded]).write(to: baseURL)

        // Simulate crash + downgrade write: base.json was written after the leftover journal.
        let olderDate = Date(timeIntervalSince1970: 1_700_000_100)
        let newerDate = Date(timeIntervalSince1970: 1_700_000_200)
        try FileManager.default.setAttributes([.modificationDate: olderDate], ofItemAtPath: journalURL.path)
        try FileManager.default.setAttributes([.modificationDate: newerDate], ofItemAtPath: baseURL.path)

        let loaded = NDJSONJournal.load(
            baseURL: baseURL,
            journalURL: journalURL,
            opType: HistoryJournalOp.self,
            decoder: decoder,
            loadBase: { (try? decoder.decode([HistoryEntry].self, from: Data(contentsOf: baseURL))) ?? [] },
            replay: HistoryJournal.replay,
            compact: { _ in true }
        )
        #expect(loaded.discardedStaleJournal)
        #expect(!loaded.compactedOnLoad)
        #expect(loaded.snapshot.map(\.url) == ["https://example.com/downgraded"])
        #expect(!FileManager.default.fileExists(atPath: journalURL.path), "stale journal is removed on upgrade")
    }

    @Test func archiveAndHistoryReplayCoverAddUpdateRemoveClearAndOverflow() {
        let a = Self.makeArchived(id: UUID(), url: "https://example.com/a", at: 100)
        let b = Self.makeArchived(id: UUID(), url: "https://example.com/b", at: 200)
        var archive = [a]
        ArchiveJournal.replay(&archive, ops: [.add(b), .add(a), .remove([b.id])])
        #expect(archive.map(\.id) == [a.id])
        ArchiveJournal.replay(&archive, ops: [.clear])
        #expect(archive.isEmpty)

        var history = [HistoryEntry(url: "https://example.com/z", title: "Z", lastVisit: Date(timeIntervalSince1970: 10), visitCount: 1)]
        let updated = HistoryEntry(url: "https://example.com/a", title: "A", lastVisit: Date(timeIntervalSince1970: 20), visitCount: 2)
        HistoryJournal.replay(&history, ops: [.put(updated), .remove(["https://example.com/z"])])
        #expect(history == [updated])
        HistoryJournal.replay(&history, ops: [.clear])
        #expect(history.isEmpty)
    }
}
