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
        /// New ruleset or missing `rules.json`: write `rules.json` and `revision.json`.
        case write
        /// Same revision previously failed: clear `failed` and write a fresh `revision.json` token so the watcher re-sends.
        case retry
        /// Exact revision is already on disk with `rules.json` present and not failed: write nothing.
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

    /// Deterministic RFC 4122 UUID derived from SHA-256 of the serialized rule payload.
    public static func revision(for payloadData: Data) -> String {
        var bytes = Array(sha256(payloadData).prefix(16))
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
        rulesFileExists: Bool,
        failedRevision: String?
    ) -> Action {
        if failedRevision == revision { return .retry }
        if currentRevision == revision, rulesFileExists { return .reuse }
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
        retryToken: () -> String = { UUID().uuidString }
    ) throws -> Result {
        let fm = FileManager.default
        let payloadData = try encodePayload(rules: rules, siteExceptions: siteExceptions)
        let revision = revision(for: payloadData)
        let rulesURL = directory.appendingPathComponent("rules.json")
        let revisionURL = directory.appendingPathComponent("revision.json")
        let failedURL = directory.appendingPathComponent("failed")
        let appliedURL = directory.appendingPathComponent("applied")
        let appliedModeURL = directory.appendingPathComponent("applied-mode")

        let currentRevision: String? = (try? Data(contentsOf: revisionURL))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }?["revision"]
        let failedRevision = (try? String(contentsOf: failedURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rulesExist = fm.fileExists(atPath: rulesURL.path)

        let decided = action(
            revision: revision,
            currentRevision: currentRevision,
            rulesFileExists: rulesExist,
            failedRevision: failedRevision
        )
        switch decided {
        case .reuse:
            return Result(revision: revision, action: .reuse)
        case .retry:
            try? fm.removeItem(at: failedURL)
            try? fm.removeItem(at: appliedURL)
            try? fm.removeItem(at: appliedModeURL)
            if !rulesExist {
                try snapshotData(revision: revision, payloadData: payloadData).write(to: rulesURL, options: .atomic)
            }
            try revisionFileData(revision: revision, retryToken: retryToken()).write(to: revisionURL, options: .atomic)
            return Result(revision: revision, action: .retry)
        case .write:
            if failedRevision != nil {
                try? fm.removeItem(at: failedURL)
            }
            try? fm.removeItem(at: appliedURL)
            try? fm.removeItem(at: appliedModeURL)
            try snapshotData(revision: revision, payloadData: payloadData).write(to: rulesURL, options: .atomic)
            try revisionFileData(revision: revision).write(to: revisionURL, options: .atomic)
            return Result(revision: revision, action: .write)
        }
    }

    /// Standard FIPS 180-4 SHA-256 (CraCore depends only on Foundation).
    static func sha256(_ data: Data) -> [UInt8] {
        let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
        ]
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]

        var message = [UInt8](data)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while (message.count % 64) != 56 { message.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8((bitLength >> shift) & 0xFF))
        }

        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: message.count, by: 64) {
            for i in 0..<16 {
                let j = chunkStart + i * 4
                w[i] = (UInt32(message[j]) << 24) | (UInt32(message[j + 1]) << 16)
                    | (UInt32(message[j + 2]) << 8) | UInt32(message[j + 3])
            }
            for i in 16..<64 {
                let s0 = (w[i - 15] >> 7 | w[i - 15] << 25) ^ (w[i - 15] >> 18 | w[i - 15] << 14) ^ (w[i - 15] >> 3)
                let s1 = (w[i - 2] >> 17 | w[i - 2] << 15) ^ (w[i - 2] >> 19 | w[i - 2] << 13) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let s1 = (e >> 6 | e << 26) ^ (e >> 11 | e << 21) ^ (e >> 25 | e << 7)
                let ch = (e & f) ^ (~e & g)
                let temp1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = (a >> 2 | a << 30) ^ (a >> 13 | a << 19) ^ (a >> 22 | a << 10)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj
                hh = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }
            h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d
            h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
        }

        var digest = [UInt8]()
        digest.reserveCapacity(32)
        for word in h {
            digest.append(UInt8((word >> 24) & 0xFF))
            digest.append(UInt8((word >> 16) & 0xFF))
            digest.append(UInt8((word >> 8) & 0xFF))
            digest.append(UInt8(word & 0xFF))
        }
        return digest
    }
}
