import Darwin
import Foundation

/// One incremental mutation written to `archive.ndjson` between compactions of `archive.json`.
public enum ArchiveJournalOp: Codable, Equatable {
    case add(ArchivedItem)
    case remove([UUID])
    case clear
}

/// One incremental mutation written to `history.ndjson` between compactions of `history.json`.
public enum HistoryJournalOp: Codable, Equatable {
    case put(HistoryEntry)
    case remove([String])
    case clear
}

/// Decoded operations from an NDJSON journal and whether a torn or corrupt line was encountered.
public struct JournalDecodeResult<Op> {
    public let ops: [Op]
    public let hadTornTail: Bool

    public init(ops: [Op], hadTornTail: Bool) {
        self.ops = ops
        self.hadTornTail = hadTornTail
    }
}

extension JournalDecodeResult: Equatable where Op: Equatable {}

/// Result of loading a base JSON snapshot together with its companion NDJSON journal.
public struct JournalLoadResult<Snapshot> {
    public let snapshot: Snapshot
    public let journalOps: Int
    public let journalBytes: Int
    public let compactedOnLoad: Bool
    public let discardedStaleJournal: Bool

    public init(snapshot: Snapshot, journalOps: Int, journalBytes: Int, compactedOnLoad: Bool, discardedStaleJournal: Bool) {
        self.snapshot = snapshot
        self.journalOps = journalOps
        self.journalBytes = journalBytes
        self.compactedOnLoad = compactedOnLoad
        self.discardedStaleJournal = discardedStaleJournal
    }
}

/// Outcome of appending operations to an NDJSON journal with automatic compaction fallback.
public enum JournalAppendResult: Equatable {
    case appended(bytes: Int)
    case compacted
    case failed
}

/// Pure NDJSON encoding, decoding, torn-tail detection, and file-level journal recovery.
public enum NDJSONJournal {
    public static func makeEncoder(sortedKeys: Bool = false) -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        if sortedKeys { e.outputFormatting = [.sortedKeys] }
        return e
    }

    public static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Encodes each operation as one compact JSON line terminated by a newline.
    public static func encode<Op: Encodable>(_ ops: [Op], encoder: JSONEncoder = makeEncoder()) throws -> Data {
        var payload = Data()
        for op in ops {
            payload.append(try encoder.encode(op))
            payload.append(UInt8(ascii: "\n"))
        }
        return payload
    }

    /// Decodes valid NDJSON lines and flags `hadTornTail` if any line fails to decode or the file lacks a trailing newline.
    public static func decode<Op: Decodable>(_ type: Op.Type, from data: Data,
                                             decoder: JSONDecoder = makeDecoder()) -> JournalDecodeResult<Op> {
        guard !data.isEmpty else { return JournalDecodeResult(ops: [], hadTornTail: false) }
        var ops: [Op] = []
        // A non-empty journal without a trailing newline would glue the next O_APPEND onto its last line.
        var hadTornTail = data.last != UInt8(ascii: "\n")
        for line in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
            if let op = try? decoder.decode(Op.self, from: Data(line)) {
                ops.append(op)
            } else {
                hadTornTail = true
            }
        }
        return JournalDecodeResult(ops: ops, hadTornTail: hadTornTail)
    }

    /// Appends raw NDJSON bytes to `journalURL` with `O_APPEND`, returning false on open or write failure.
    public static func appendBytes(_ payload: Data, to journalURL: URL) -> Bool {
        guard !payload.isEmpty else { return true }
        let fd = Darwin.open(journalURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        return payload.withUnsafeBytes { raw -> Bool in
            guard let basePtr = raw.baseAddress else { return true }
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(fd, basePtr.advanced(by: offset), remaining)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += n
                remaining -= n
            }
            return true
        }
    }

    /// Appends `ops` to `journalURL`; if encoding or writing fails, immediately falls back to compacting the full snapshot.
    public static func appendOrCompact<Snapshot, Op: Encodable>(
        _ ops: [Op],
        to journalURL: URL,
        encoder: JSONEncoder = makeEncoder(),
        writeBytes: (Data, URL) -> Bool = appendBytes,
        makeSnapshot: () -> Snapshot?,
        compact: (Snapshot) -> Bool
    ) -> JournalAppendResult {
        guard !ops.isEmpty else { return .appended(bytes: 0) }
        if let payload = try? encode(ops, encoder: encoder), writeBytes(payload, journalURL) {
            return .appended(bytes: payload.count)
        }
        guard let snapshot = makeSnapshot(), compact(snapshot) else { return .failed }
        return .compacted
    }

    /// Loads `baseURL` and replays `journalURL` when present and not older than `baseURL`.
    /// Discards a stale journal written before a newer base file, and compacts immediately when a torn tail is seen.
    public static func load<Snapshot, Op: Decodable>(
        baseURL: URL,
        journalURL: URL,
        opType: Op.Type = Op.self,
        decoder: JSONDecoder = makeDecoder(),
        loadBase: () -> Snapshot,
        replay: (inout Snapshot, [Op]) -> Void,
        compact: (Snapshot) -> Bool
    ) -> JournalLoadResult<Snapshot> {
        var snapshot = loadBase()
        let fm = FileManager.default
        guard fm.fileExists(atPath: journalURL.path) else {
            return JournalLoadResult(snapshot: snapshot, journalOps: 0, journalBytes: 0,
                                     compactedOnLoad: false, discardedStaleJournal: false)
        }
        // Discard a stale journal if an older Cra or direct write replaced the base file after the journal.
        if fm.fileExists(atPath: baseURL.path),
           let baseDate = (try? baseURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           let journalDate = (try? journalURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           journalDate < baseDate {
            try? fm.removeItem(at: journalURL)
            return JournalLoadResult(snapshot: snapshot, journalOps: 0, journalBytes: 0,
                                     compactedOnLoad: false, discardedStaleJournal: true)
        }
        guard let data = try? Data(contentsOf: journalURL) else {
            return JournalLoadResult(snapshot: snapshot, journalOps: 0, journalBytes: 0,
                                     compactedOnLoad: false, discardedStaleJournal: false)
        }
        guard !data.isEmpty else {
            try? fm.removeItem(at: journalURL)
            return JournalLoadResult(snapshot: snapshot, journalOps: 0, journalBytes: 0,
                                     compactedOnLoad: false, discardedStaleJournal: false)
        }
        let decoded = decode(opType, from: data, decoder: decoder)
        if !decoded.ops.isEmpty {
            replay(&snapshot, decoded.ops)
        }
        if decoded.hadTornTail {
            let compacted = compact(snapshot)
            return JournalLoadResult(snapshot: snapshot,
                                     journalOps: compacted ? 0 : decoded.ops.count,
                                     journalBytes: compacted ? 0 : data.count,
                                     compactedOnLoad: compacted,
                                     discardedStaleJournal: false)
        }
        return JournalLoadResult(snapshot: snapshot, journalOps: decoded.ops.count, journalBytes: data.count,
                                 compactedOnLoad: false, discardedStaleJournal: false)
    }
}

/// Deterministic replay for `archive.ndjson` onto `archive.json`.
public enum ArchiveJournal {
    public static func replay(_ snapshot: inout [ArchivedItem], ops: [ArchiveJournalOp]) {
        for op in ops {
            switch op {
            case .add(let entry):
                snapshot.removeAll { $0.id == entry.id }
                snapshot.insert(entry, at: 0)
                let overflow = ArchiveLimit.overflow(snapshot.count)
                if overflow > 0 { snapshot.removeLast(overflow) }
            case .remove(let ids):
                let set = Set(ids)
                snapshot.removeAll { set.contains($0.id) }
            case .clear:
                snapshot.removeAll()
            }
        }
    }
}

/// Deterministic replay for `history.ndjson` onto `history.json`.
public enum HistoryJournal {
    public static func replay(_ snapshot: inout [HistoryEntry], ops: [HistoryJournalOp]) {
        var byURL = Dictionary(snapshot.map { ($0.url, $0) }, uniquingKeysWith: { _, latest in latest })
        for op in ops {
            switch op {
            case .put(let entry):
                byURL[entry.url] = entry
            case .remove(let urls):
                for url in urls { byURL[url] = nil }
            case .clear:
                byURL.removeAll()
            }
        }
        snapshot = byURL.values.sorted { $0.url < $1.url }
    }
}
