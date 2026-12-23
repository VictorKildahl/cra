import CryptoKit
import Foundation
import Testing
@testable import CraCore

@Suite("FilterSnapshotPublish")
struct FilterSnapshotPublishTests {
    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-filter-publish-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func sha256(_ data: Data) -> [UInt8] { Array(SHA256.hash(data: data)) }

    private static func sampleRule(id: Int = 1, domain: String = "ads.example") -> DesktopNetworkRules.Rule {
        DesktopNetworkRules.Rule(
            id: id,
            priority: 1,
            action: .init(type: "block"),
            condition: .init(requestDomains: [domain])
        )
    }

    @Test("same rules give the same valid UUID revision; changed rule or site exception gives a new one")
    func deterministicRevisionRespondsToRuleAndExceptionChanges() throws {
        let rules = [Self.sampleRule(id: 1, domain: "ads.example")]
        let exceptions = DesktopNetworkRules.siteExceptions(for: ["news.example"], after: 0)

        let p1 = try FilterSnapshotPublish.encodePayload(rules: rules, siteExceptions: exceptions)
        let p2 = try FilterSnapshotPublish.encodePayload(rules: rules, siteExceptions: exceptions)
        let rev1 = FilterSnapshotPublish.revision(for: p1, sha256: Self.sha256)
        let rev2 = FilterSnapshotPublish.revision(for: p2, sha256: Self.sha256)

        #expect(rev1 == rev2)
        #expect(UUID(uuidString: rev1) != nil)

        let changedRules = [Self.sampleRule(id: 1, domain: "trackers.example")]
        let revChangedRule = FilterSnapshotPublish.revision(
            for: try FilterSnapshotPublish.encodePayload(rules: changedRules, siteExceptions: exceptions),
            sha256: Self.sha256
        )
        #expect(revChangedRule != rev1)

        let changedExceptions = DesktopNetworkRules.siteExceptions(for: ["other.example"], after: 0)
        let revChangedException = FilterSnapshotPublish.revision(
            for: try FilterSnapshotPublish.encodePayload(rules: rules, siteExceptions: changedExceptions),
            sha256: Self.sha256
        )
        #expect(revChangedException != rev1)

        // Spliced snapshot JSON decodes cleanly with matching revision, rules, and siteExceptions.
        let snapshotData = FilterSnapshotPublish.snapshotData(revision: rev1, payloadData: p1)
        let parsed = try JSONSerialization.jsonObject(with: snapshotData) as? [String: Any]
        let parsedRevision = parsed?["revision"] as? String
        let parsedRules = parsed?["rules"] as? [[String: Any]]
        let parsedExceptions = parsed?["siteExceptions"] as? [[String: Any]]
        #expect(parsedRevision == rev1)
        #expect(parsedRules?.count == 1)
        #expect(parsedExceptions?.count == 2)
    }

    @Test("unchanged publish writes nothing when rules.json exists and revision has not failed")
    func unchangedPublishWritesNothing() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let rules = [Self.sampleRule()]
        let first = try FilterSnapshotPublish.writeIfNeeded(rules: rules, siteExceptions: [], in: dir, sha256: Self.sha256)
        #expect(first.action == .write)

        let rulesURL = dir.appendingPathComponent("rules.json")
        let revisionURL = dir.appendingPathComponent("revision.json")
        var rulesStatBefore = stat(), revStatBefore = stat()
        #expect(lstat(rulesURL.path, &rulesStatBefore) == 0)
        #expect(lstat(revisionURL.path, &revStatBefore) == 0)

        let second = try FilterSnapshotPublish.writeIfNeeded(rules: rules, siteExceptions: [], in: dir, sha256: Self.sha256)
        #expect(second.action == .reuse)
        #expect(second.revision == first.revision)

        var rulesStatAfter = stat(), revStatAfter = stat()
        #expect(lstat(rulesURL.path, &rulesStatAfter) == 0)
        #expect(lstat(revisionURL.path, &revStatAfter) == 0)
        #expect(rulesStatBefore.st_ino == rulesStatAfter.st_ino)
        #expect(revStatBefore.st_ino == revStatAfter.st_ino)

        // If rules.json is deleted, publishing again writes it back.
        try FileManager.default.removeItem(at: rulesURL)
        let restored = try FilterSnapshotPublish.writeIfNeeded(rules: rules, siteExceptions: [], in: dir, sha256: Self.sha256)
        #expect(restored.action == .write)
        #expect(FileManager.default.fileExists(atPath: rulesURL.path))
    }

    @Test("a rules.json that is cut short or another revision's is written again, though the revision matches")
    func damagedRulesFileIsWrittenAgain() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let rulesURL = dir.appendingPathComponent("rules.json")
        let rules = [Self.sampleRule()]
        let first = try FilterSnapshotPublish.writeIfNeeded(rules: rules, in: dir, sha256: Self.sha256)
        let good = try Data(contentsOf: rulesURL)

        // A file cut short, then the state a quit between the two writes leaves: another
        // revision's rules beside this revision.
        let other = try FilterSnapshotPublish.encodePayload(rules: [Self.sampleRule(domain: "other.example")])
        let leftOver = FilterSnapshotPublish.snapshotData(
            revision: FilterSnapshotPublish.revision(for: other, sha256: Self.sha256), payloadData: other
        )
        for damaged in [Data(good.prefix(good.count / 2)), leftOver] {
            try damaged.write(to: rulesURL)
            let again = try FilterSnapshotPublish.writeIfNeeded(rules: rules, in: dir, sha256: Self.sha256)
            #expect(again == .init(revision: first.revision, action: .write))
            #expect(try Data(contentsOf: rulesURL) == good)
        }
    }

    @Test("failed revision clears failed marker and writes a distinct retry revision.json")
    func failedRevisionIsRetried() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let rules = [Self.sampleRule()]
        let first = try FilterSnapshotPublish.writeIfNeeded(rules: rules, siteExceptions: [], in: dir, sha256: Self.sha256)
        #expect(first.action == .write)

        let revisionURL = dir.appendingPathComponent("revision.json")
        let failedURL = dir.appendingPathComponent("failed")
        let firstRevBytes = try Data(contentsOf: revisionURL)

        // Simulate worker reporting failure for this revision.
        try Data(first.revision.utf8).write(to: failedURL, options: .atomic)

        var tokens = ["retry-1", "retry-2"]
        let retried = try FilterSnapshotPublish.writeIfNeeded(
            rules: rules,
            siteExceptions: [],
            in: dir,
            sha256: Self.sha256,
            retryToken: { tokens.removeFirst() }
        )
        #expect(retried.action == .retry)
        #expect(retried.revision == first.revision)
        #expect(!FileManager.default.fileExists(atPath: failedURL.path))

        let retryRevBytes = try Data(contentsOf: revisionURL)
        #expect(retryRevBytes != firstRevBytes)
        let decoded = try JSONDecoder().decode([String: String].self, from: retryRevBytes)
        #expect(decoded["revision"] == first.revision)
        #expect(decoded["retry"] == "retry-1")

        // A second failure produces distinct revision.json bytes again so the watcher re-notifies.
        try Data(first.revision.utf8).write(to: failedURL, options: .atomic)
        let retriedAgain = try FilterSnapshotPublish.writeIfNeeded(
            rules: rules,
            siteExceptions: [],
            in: dir,
            sha256: Self.sha256,
            retryToken: { tokens.removeFirst() }
        )
        #expect(retriedAgain.action == .retry)
        #expect(try Data(contentsOf: revisionURL) != retryRevBytes)
    }

    @Test("toggling blocking off and on after a failure clears stale failed marker and republishes")
    func toggleOffAndOnAfterFailureClearsStaleMarker() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let rules = [Self.sampleRule()]
        let first = try FilterSnapshotPublish.writeIfNeeded(rules: rules, siteExceptions: [], in: dir, sha256: Self.sha256)
        let failedURL = dir.appendingPathComponent("failed")
        try Data(first.revision.utf8).write(to: failedURL, options: .atomic)

        // Turning blocking off publishes an empty ruleset and clears stale applied/failed markers.
        let appliedURL = dir.appendingPathComponent("applied")
        let appliedModeURL = dir.appendingPathComponent("applied-mode")
        try Data(first.revision.utf8).write(to: appliedURL, options: .atomic)
        try Data("updated".utf8).write(to: appliedModeURL, options: .atomic)
        let off = try FilterSnapshotPublish.writeIfNeeded(rules: [], siteExceptions: [], in: dir, sha256: Self.sha256)
        #expect(off.action == .write)
        #expect(off.revision != first.revision)
        #expect(!FileManager.default.fileExists(atPath: failedURL.path))
        #expect(!FileManager.default.fileExists(atPath: appliedURL.path))
        #expect(!FileManager.default.fileExists(atPath: appliedModeURL.path))

        // Turning blocking back on writes the original ruleset cleanly.
        let onAgain = try FilterSnapshotPublish.writeIfNeeded(rules: rules, siteExceptions: [], in: dir, sha256: Self.sha256)
        #expect(onAgain.action == .write)
        #expect(onAgain.revision == first.revision)
    }
}
