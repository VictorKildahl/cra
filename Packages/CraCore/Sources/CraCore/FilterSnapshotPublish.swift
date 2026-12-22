import Foundation

/// Content-addressed publishing and retry decision for Chromium's network filter snapshot
/// (`rules.json` and `revision.json`). Keeping the revision deterministic lets unchanged launches
/// skip rewriting `rules.json` and lets the filter worker skip re-indexing persistent DNR rules,
/// while a previously failed revision still clears `failed` and notifies the worker to retry.
public enum FilterSnapshotPublish {
    public struct Payload: Encodable {
        public let rules: [DesktopNetworkRules.Rule]
        public let siteExceptions: [DesktopNetworkRules.Rule]

        public init(rules: [DesktopNetworkRules.Rule], siteExceptions: [DesktopNetworkRules.Rule]) {
            self.rules = rules
            self.siteExceptions = siteExceptions
        }
    }

    public enum Action: Equatable, Sendable {
        /// New ruleset, or a `rules.json` that is missing, damaged or another revision's: write `rules.json` and `revision.json`.
        case write
        /// Same revision previously failed: clear `failed` and write both files with a fresh `revision.json` token so the watcher re-sends.
        case retry
        /// Exact revision is already on disk with its own `rules.json` and not failed: write nothing.
        case reuse
    }

    public struct Result: Equatable, Sendable {
        public let revision: String
        public let action: Action

        public init(revision: String, action: Action) {
            self.revision = revision
            self.action = action
        }
    }

    public static func encodePayload(
        rules: [DesktopNetworkRules.Rule],
        siteExceptions: [DesktopNetworkRules.Rule] = []
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Payload(rules: rules, siteExceptions: siteExceptions))
    }

    /// Deterministic RFC 4122 UUID from the payload's SHA-256, which the app passes in (CraCore has no CryptoKit).
    public static func revision(for payloadData: Data, sha256: (Data) -> [UInt8]) -> String {
        var bytes = Array(sha256(payloadData).prefix(16))
        precondition(bytes.count == 16, "a SHA-256 is 32 bytes")
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = uuid_t(
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: uuid).uuidString
    }

    /// Splices `"revision":"<UUID>"` into the already-encoded payload JSON object without a second encode pass.
    public static func snapshotData(revision: String, payloadData: Data) -> Data {
        var data = Data("{\"revision\":\"\(revision)\",".utf8)
        data.append(payloadData.dropFirst())
        return data
    }

    public static func action(
        revision: String,
        currentRevision: String?,
        rulesFileMatches: Bool,
        failedRevision: String?
    ) -> Action {
        if failedRevision == revision { return .retry }
        if currentRevision == revision, rulesFileMatches { return .reuse }
        return .write
    }

    public static func revisionFileData(revision: String, retryToken: String? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let retryToken {
            return try encoder.encode(["revision": revision, "retry": retryToken])
        }
        return try encoder.encode(["revision": revision])
    }

    /// Writes `rules.json` and `revision.json` under `directory` only when needed, retrying failed revisions cleanly.
    @discardableResult
    public static func writeIfNeeded(
        rules: [DesktopNetworkRules.Rule],
        siteExceptions: [DesktopNetworkRules.Rule] = [],
        in directory: URL,
        sha256: (Data) -> [UInt8],
        retryToken: () -> String = { UUID().uuidString }
    ) throws -> Result {
        let payloadData = try encodePayload(rules: rules, siteExceptions: siteExceptions)
        let revision = revision(for: payloadData, sha256: sha256)
        let snapshot = snapshotData(revision: revision, payloadData: payloadData)
        let rulesURL = directory.appendingPathComponent("rules.json")
        let revisionURL = directory.appendingPathComponent("revision.json")
        let failedURL = directory.appendingPathComponent("failed")

        let currentRevision: String? = (try? Data(contentsOf: revisionURL))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }?["revision"]
        let failedRevision = (try? String(contentsOf: failedURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // The file's own bytes, not only that it is there: a write cut short or a damaged file would
        // otherwise fail in the worker at every launch and never be written again.
        let rulesMatch = (try? Data(contentsOf: rulesURL)) == snapshot

        let decided = action(
            revision: revision,
            currentRevision: currentRevision,
            rulesFileMatches: rulesMatch,
            failedRevision: failedRevision
        )
        guard decided != .reuse else { return Result(revision: revision, action: .reuse) }
        for marker in ["failed", "applied", "applied-mode"] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(marker))
        }
        try snapshot.write(to: rulesURL, options: .atomic)
        try revisionFileData(revision: revision, retryToken: decided == .retry ? retryToken() : nil)
            .write(to: revisionURL, options: .atomic)
        return Result(revision: revision, action: decided)
    }
}
