import CoreFoundation
import Foundation

/// Explicit cursor-based incremental snapshot diffing (`page_snapshot` `since`) backed by a
/// bounded, document-isolated LRU ring buffer.
public enum MCPSnapshotDiff {
    public static let maxCursorBytes = 64
    public static let maxEntries = 6
    public static let maxTotalBytes = 256 * 1024
    public static let maxChangeRatio = 0.40
    public static let maxDeltaByteRatio = 0.50

    static let truncatedEntryBytes = 256
    static let nonTruncatedOverheadBytes = 64

    public enum FallbackReason: String, Equatable, Sendable {
        case navigated = "navigated"
        case expired = "expired"
        case scopeMismatch = "scope_mismatch"
        case truncated = "truncated"
        case changedTooMuch = "changed_too_much"
    }

    public enum AttrValue: Equatable, Hashable, Sendable {
        case bool(Bool)
        case int(Int)
        case double(Double)
        case string(String)

        public init?(any value: Any) {
            if let number = value as? NSNumber {
                // Check CFBoolean before numeric types because Foundation bridges JSON booleans as NSNumber.
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    self = .bool(number.boolValue)
                } else if !CFNumberIsFloatType(number), let intValue = Int(exactly: number) {
                    self = .int(intValue)
                } else {
                    let doubleValue = number.doubleValue
                    guard doubleValue.isFinite else { return nil }
                    self = .double(doubleValue)
                }
            } else if let string = value as? String {
                self = .string(string)
            } else if let bool = value as? Bool {
                self = .bool(bool)
            } else {
                self = .string(String(describing: value))
            }
        }

        public func toAny() -> Any {
            switch self {
            case .bool(let value): return value
            case .int(let value): return value
            case .double(let value): return value
            case .string(let value): return value
            }
        }

        var estimatedJSONBytes: Int {
            switch self {
            case .bool(let value): return value ? 4 : 5
            case .int(let value): return String(value).utf8.count
            case .double(let value): return NSNumber(value: value).stringValue.utf8.count
            case .string(let value): return MCPSnapshotDiff.jsonStringBytes(value)
            }
        }
    }

    public struct Attr: Equatable, Hashable, Sendable {
        public let key: String
        public let value: AttrValue

        public init(key: String, value: AttrValue) {
            self.key = key
            self.value = value
        }
    }

    public struct Row: Equatable, Hashable, Sendable {
        public let role: String
        public let name: String
        public let ref: String?
        public let attrs: [Attr]

        public init(role: String, name: String, ref: String? = nil, attrs: [Attr] = []) {
            self.role = role
            self.name = name
            self.ref = ref
            self.attrs = attrs.sorted { $0.key < $1.key }
        }

        public init(dictionary: [String: Any]) {
            let role = dictionary["role"] as? String ?? ""
            let name = dictionary["name"] as? String ?? ""
            let ref = dictionary["ref"] as? String
            var attrs: [Attr] = []
            attrs.reserveCapacity(max(0, dictionary.count - 2))
            for (key, value) in dictionary where key != "role" && key != "name" && key != "ref" && !(value is NSNull) {
                if let attrValue = AttrValue(any: value) {
                    attrs.append(Attr(key: key, value: attrValue))
                }
            }
            self.init(role: role, name: name, ref: ref, attrs: attrs)
        }

        public func toDictionary() -> [String: Any] {
            var dict: [String: Any] = ["role": role, "name": name]
            dict.reserveCapacity(attrs.count + (ref == nil ? 2 : 3))
            if let ref { dict["ref"] = ref }
            for attr in attrs { dict[attr.key] = attr.value.toAny() }
            return dict
        }

        public var estimatedJSONBytes: Int {
            var total = 2 // {}
            var fieldCount = 2
            total += jsonStringBytes("role") + 1 + jsonStringBytes(role)
            total += jsonStringBytes("name") + 1 + jsonStringBytes(name)
            if let ref {
                total += jsonStringBytes("ref") + 1 + jsonStringBytes(ref)
                fieldCount += 1
            }
            for attr in attrs {
                total += jsonStringBytes(attr.key) + 1 + attr.value.estimatedJSONBytes
                fieldCount += 1
            }
            return total + (fieldCount - 1)
        }

        public var estimatedCompactJSONBytes: Int {
            // [role,name,ref] or [role,name,ref,{attrs}]
            var total = 2 // []
            total += jsonStringBytes(role) + 1
            total += jsonStringBytes(name) + 1
            total += ref.map(jsonStringBytes) ?? 4 // null
            if !attrs.isEmpty {
                total += 1 + 2 // ,{}
                for (index, attr) in attrs.enumerated() {
                    if index > 0 { total += 1 }
                    total += jsonStringBytes(attr.key) + 1 + attr.value.estimatedJSONBytes
                }
            }
            return total
        }
    }

    /// Semantic snapshot parameters that define equivalence for cursor diffing.
    /// Deliberately excludes `compact` because compact and default rows encode the same snapshot.
    public struct Scope: Equatable, Hashable, Sendable {
        public let rootRef: String?
        public let selector: String?
        public let interactive: Bool
        public let query: String
        public let offset: Int
        public let maxElements: Int
        public let viewport: Bool

        public init(
            rootRef: String? = nil,
            selector: String? = nil,
            interactive: Bool = false,
            query: String? = nil,
            offset: Int = 0,
            maxElements: Int = MCPSnapshotBudget.maxElements,
            viewport: Bool = false
        ) {
            self.rootRef = rootRef
            self.selector = selector
            self.interactive = interactive
            self.query = (query ?? "")
                .lowercased()
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            self.offset = max(0, offset)
            self.maxElements = min(MCPSnapshotBudget.maxElements, max(1, maxElements))
            self.viewport = viewport
        }
    }

    /// Validates the wire shape of the `since` argument before lookup.
    public static func isValidCursorArgument(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= maxCursorBytes
            && value.trimmingCharacters(in: .whitespacesAndNewlines) == value
    }

    /// O(N log N) length of the strictly increasing subsequence of `values`.
    public static func lisLength(_ values: [Int]) -> Int {
        var tails: [Int] = []
        tails.reserveCapacity(values.count)
        for value in values {
            var low = 0
            var high = tails.count
            while low < high {
                let mid = (low + high) / 2
                if tails[mid] < value {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            if low == tails.count {
                tails.append(value)
            } else {
                tails[low] = value
            }
        }
        return tails.count
    }

    /// Deterministic 64-bit FNV-1a fingerprint over typed snapshot rows for truncated marker dedup.
    public static func fingerprint(rows: [Row]) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        func mix(_ byte: UInt8) {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        func mixString(_ string: String) {
            for byte in string.utf8 { mix(byte) }
            mix(0xFF)
        }
        func mixInt(_ value: Int) {
            var bits = UInt64(bitPattern: Int64(value))
            for _ in 0..<8 {
                mix(UInt8(truncatingIfNeeded: bits))
                bits >>= 8
            }
        }
        mixInt(rows.count)
        for row in rows {
            mixString(row.role)
            mixString(row.name)
            if let ref = row.ref {
                mix(1)
                mixString(ref)
            } else {
                mix(0)
            }
            mixInt(row.attrs.count)
            for attr in row.attrs {
                mixString(attr.key)
                switch attr.value {
                case .bool(let value):
                    mix(0x10)
                    mix(value ? 1 : 0)
                case .int(let value):
                    mix(0x11)
                    mixInt(value)
                case .double(let value):
                    mix(0x12)
                    var bits = value.bitPattern
                    for _ in 0..<8 {
                        mix(UInt8(truncatingIfNeeded: bits))
                        bits >>= 8
                    }
                case .string(let value):
                    mix(0x13)
                    mixString(value)
                }
            }
        }
        return hash
    }

    static func jsonStringBytes(_ string: String) -> Int {
        var bytes = 2 // surrounding quotes
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 0x22, 0x2F, 0x5C, 0x08, 0x0C, 0x0A, 0x0D, 0x09: bytes += 2
            case 0x00..<0x20: bytes += 6
            default: bytes += UTF8.width(scalar)
            }
        }
        return bytes
    }

    static func jsonAnyBytes(_ value: Any) -> Int {
        if let string = value as? String { return jsonStringBytes(string) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? 4 : 5 }
            return number.stringValue.utf8.count
        }
        if value is NSNull { return 4 }
        if let dict = value as? [String: Any] {
            guard !dict.isEmpty else { return 2 }
            var total = 2 + (dict.count - 1)
            for (key, nested) in dict {
                total += jsonStringBytes(key) + 1 + jsonAnyBytes(nested)
            }
            return total
        }
        if let array = value as? [Any] {
            guard !array.isEmpty else { return 2 }
            var total = 2 + (array.count - 1)
            for item in array { total += jsonAnyBytes(item) }
            return total
        }
        return (try? JSONSerialization.data(withJSONObject: value).count) ?? 4
    }
}

/// Per-tab bounded LRU history of `page_snapshot` states keyed by monotonic cursors.
public struct MCPSnapshotHistory: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        let id: String
        let scope: MCPSnapshotDiff.Scope
        let truncated: Bool
        let rows: [MCPSnapshotDiff.Row]
        let fingerprint: UInt64
        let byteCost: Int
    }

    public let maxEntries: Int
    public let maxTotalBytes: Int
    public let prefix: String

    private var document = ""
    private var sequence = 0
    private var documentStartSequence = 1
    private var entries: [Entry] = [] // oldest (LRU) at index 0, newest (MRU) at end
    private var totalBytes = 0

    public init(
        maxEntries: Int = MCPSnapshotDiff.maxEntries,
        maxTotalBytes: Int = MCPSnapshotDiff.maxTotalBytes,
        prefix: String = String(UUID().uuidString.prefix(8)).lowercased()
    ) {
        self.maxEntries = max(0, maxEntries)
        self.maxTotalBytes = max(0, maxTotalBytes)
        self.prefix = prefix
    }

    public var count: Int { entries.count }
    public var retainedBytes: Int { totalBytes }

    /// Clears cached baselines and marks all earlier cursors from this history as navigated.
    public mutating func didNavigate() {
        entries.removeAll()
        totalBytes = 0
        document = ""
        documentStartSequence = sequence + 1
    }

    /// Clears cached baselines without treating teardown/detach as a page navigation.
    public mutating func clear() {
        entries.removeAll()
        totalBytes = 0
        document = ""
    }

    /// Applies cursor recording and optional incremental diffing to a raw `MCPPage.collect(...)` dictionary.
    public mutating func apply(
        snapshot: [String: Any],
        scope: MCPSnapshotDiff.Scope,
        since: String?,
        compact: Bool = false
    ) -> [String: Any] {
        let currentDocument = snapshot["document"] as? String ?? ""
        if currentDocument != document {
            if !document.isEmpty || !entries.isEmpty {
                entries.removeAll()
                totalBytes = 0
                documentStartSequence = sequence + 1
            }
            document = currentDocument
        }

        let rawElements = snapshot["elements"] as? [[String: Any]] ?? []
        let currentRows = rawElements.map(MCPSnapshotDiff.Row.init(dictionary:))
        let currentTruncated = snapshot["truncated"] as? Bool == true

        guard let since else {
            let cursor = record(scope: scope, rows: currentRows, truncated: currentTruncated)
            var full = snapshot
            full["snapshotId"] = cursor
            return full
        }

        guard let baselineIndex = entries.firstIndex(where: { $0.id == since }) else {
            let reason: MCPSnapshotDiff.FallbackReason = isNavigatedCursor(since) ? .navigated : .expired
            return fallback(snapshot: snapshot, scope: scope, rows: currentRows, truncated: currentTruncated, since: since, reason: reason)
        }

        let baseline = entries[baselineIndex]
        if baseline.scope != scope {
            return fallback(snapshot: snapshot, scope: scope, rows: currentRows, truncated: currentTruncated, since: since, reason: .scopeMismatch)
        }
        if baseline.truncated || currentTruncated {
            return fallback(snapshot: snapshot, scope: scope, rows: currentRows, truncated: currentTruncated, since: since, reason: .truncated)
        }

        let diff = computeDiff(before: baseline.rows, after: currentRows)
        if diff.added.isEmpty && diff.changed.isEmpty && diff.removed.isEmpty && !diff.reordered {
            touch(index: baselineIndex)
            var unchanged = metadata(from: snapshot)
            unchanged["snapshotId"] = baseline.id
            unchanged["since"] = since
            unchanged["unchanged"] = true
            return unchanged
        }

        // Pure reorder carries no element order list in the delta format, so send the full snapshot.
        if diff.added.isEmpty && diff.changed.isEmpty && diff.removed.isEmpty && diff.reordered {
            return fallback(snapshot: snapshot, scope: scope, rows: currentRows, truncated: false, since: since, reason: .changedTooMuch)
        }

        let changedUnits = diff.added.count + diff.changed.count + diff.removed.count + diff.movedCount
        let denom = max(baseline.rows.count, currentRows.count)
        if denom > 0 && Double(changedUnits) / Double(denom) > MCPSnapshotDiff.maxChangeRatio {
            return fallback(snapshot: snapshot, scope: scope, rows: currentRows, truncated: false, since: since, reason: .changedTooMuch)
        }

        let fullBytes = estimateFullBytes(snapshot: snapshot, rows: currentRows, compact: compact)
        let deltaBytes = estimateDeltaBytes(snapshot: snapshot, since: since, diff: diff)
        if deltaBytes >= Int(Double(fullBytes) * MCPSnapshotDiff.maxDeltaByteRatio) {
            return fallback(snapshot: snapshot, scope: scope, rows: currentRows, truncated: false, since: since, reason: .changedTooMuch)
        }

        let cursor = record(scope: scope, rows: currentRows, truncated: false)
        var delta = metadata(from: snapshot)
        delta["snapshotId"] = cursor
        delta["since"] = since
        if !diff.added.isEmpty { delta["added"] = diff.added }
        if !diff.changed.isEmpty { delta["changed"] = diff.changed }
        if !diff.removed.isEmpty { delta["removed"] = diff.removed }
        if diff.reordered { delta["reordered"] = true }
        return delta
    }

    private mutating func fallback(
        snapshot: [String: Any],
        scope: MCPSnapshotDiff.Scope,
        rows: [MCPSnapshotDiff.Row],
        truncated: Bool,
        since: String,
        reason: MCPSnapshotDiff.FallbackReason
    ) -> [String: Any] {
        let cursor = record(scope: scope, rows: rows, truncated: truncated)
        var full = snapshot
        full["snapshotId"] = cursor
        full["since"] = since
        full["diffFallback"] = reason.rawValue
        return full
    }

    private mutating func record(
        scope: MCPSnapshotDiff.Scope,
        rows: [MCPSnapshotDiff.Row],
        truncated: Bool
    ) -> String {
        let fingerprint = truncated ? MCPSnapshotDiff.fingerprint(rows: rows) : 0
        if let existingIndex = entries.firstIndex(where: { entry in
            entry.scope == scope
                && entry.truncated == truncated
                && (truncated ? entry.fingerprint == fingerprint : entry.rows == rows)
        }) {
            let id = entries[existingIndex].id
            touch(index: existingIndex)
            return id
        }

        sequence += 1
        let id = "s-\(prefix)-\(sequence)"
        let byteCost = truncated
            ? MCPSnapshotDiff.truncatedEntryBytes
            : MCPSnapshotDiff.nonTruncatedOverheadBytes + rows.reduce(0) { $0 + $1.estimatedJSONBytes }

        guard maxEntries > 0, byteCost <= maxTotalBytes else {
            return id
        }

        let entry = Entry(
            id: id,
            scope: scope,
            truncated: truncated,
            rows: truncated ? [] : rows,
            fingerprint: fingerprint,
            byteCost: byteCost
        )
        entries.append(entry)
        totalBytes += byteCost

        while entries.count > maxEntries || totalBytes > maxTotalBytes {
            let evicted = entries.removeFirst()
            totalBytes -= evicted.byteCost
        }
        return id
    }

    private mutating func touch(index: Int) {
        guard index < entries.count - 1 else { return }
        let entry = entries.remove(at: index)
        entries.append(entry)
    }

    private func isNavigatedCursor(_ cursor: String) -> Bool {
        let expectedPrefix = "s-\(prefix)-"
        guard cursor.hasPrefix(expectedPrefix) else { return false }
        let tail = cursor.dropFirst(expectedPrefix.count)
        guard !tail.isEmpty, tail.allSatisfy({ $0.isASCII && $0.isNumber }),
              let seq = Int(tail), seq >= 1 else {
            return false
        }
        return seq < documentStartSequence
    }

    private func metadata(from snapshot: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [
            "url": snapshot["url"] ?? "",
            "frames": snapshot["frames"] ?? 0,
            "contentTrust": snapshot["contentTrust"] ?? "untrusted",
            "document": snapshot["document"] ?? "",
        ]
        if let rootRef = snapshot["rootRef"] {
            result["rootRef"] = rootRef
        }
        return result
    }

    private struct DiffOutput {
        let added: [[String: Any]]
        let changed: [[String: Any]]
        let removed: [[String: Any]]
        let movedCount: Int
        let reordered: Bool
    }

    private func computeDiff(before: [MCPSnapshotDiff.Row], after: [MCPSnapshotDiff.Row]) -> DiffOutput {
        if before == after {
            return DiffOutput(added: [], changed: [], removed: [], movedCount: 0, reordered: false)
        }

        var oldRefByID: [String: (index: Int, row: MCPSnapshotDiff.Row)] = [:]
        var oldNonRefIndices: [MCPSnapshotDiff.Row: [Int]] = [:]
        for (index, row) in before.enumerated() {
            if let ref = row.ref {
                if oldRefByID[ref] == nil {
                    oldRefByID[ref] = (index, row)
                }
            } else {
                oldNonRefIndices[row, default: []].append(index)
            }
        }

        var newRefIDs: Set<String> = []
        var newNonRefCounts: [MCPSnapshotDiff.Row: Int] = [:]
        for row in after {
            if let ref = row.ref {
                newRefIDs.insert(ref)
            } else {
                newNonRefCounts[row, default: 0] += 1
            }
        }

        var excessAddedNonRef: [MCPSnapshotDiff.Row: Int] = [:]
        for (row, count) in newNonRefCounts {
            let extra = count - (oldNonRefIndices[row]?.count ?? 0)
            if extra > 0 { excessAddedNonRef[row] = extra }
        }
        var excessRemovedNonRef: [MCPSnapshotDiff.Row: Int] = [:]
        var survivingNonRefCursors: [MCPSnapshotDiff.Row: Int] = [:]
        for (row, indices) in oldNonRefIndices {
            let extra = indices.count - (newNonRefCounts[row] ?? 0)
            if extra > 0 {
                excessRemovedNonRef[row] = extra
                // Removed rows are taken from the front of `before`, so surviving copies start at `extra`.
                survivingNonRefCursors[row] = extra
            }
        }

        var added: [[String: Any]] = []
        var changed: [[String: Any]] = []
        var survivingOldIndices: [Int] = []
        var seenAfterRefs: Set<String> = []

        for row in after {
            if let ref = row.ref {
                guard seenAfterRefs.insert(ref).inserted else { continue }
                guard let old = oldRefByID[ref] else {
                    added.append(row.toDictionary())
                    continue
                }
                survivingOldIndices.append(old.index)
                let previous = attrAndFieldChanges(from: old.row, to: row)
                if !previous.isEmpty {
                    var updated = row.toDictionary()
                    updated["previous"] = previous
                    changed.append(updated)
                }
            } else if let remaining = excessAddedNonRef[row], remaining > 0 {
                excessAddedNonRef[row] = remaining - 1
                added.append(row.toDictionary())
            } else if let indices = oldNonRefIndices[row] {
                let cursor = survivingNonRefCursors[row, default: 0]
                if cursor < indices.count {
                    survivingOldIndices.append(indices[cursor])
                    survivingNonRefCursors[row] = cursor + 1
                }
            }
        }

        var removed: [[String: Any]] = []
        var seenBeforeRefs: Set<String> = []
        for row in before {
            if let ref = row.ref {
                guard seenBeforeRefs.insert(ref).inserted else { continue }
                if !newRefIDs.contains(ref) {
                    removed.append(row.toDictionary())
                }
            } else if let remaining = excessRemovedNonRef[row], remaining > 0 {
                excessRemovedNonRef[row] = remaining - 1
                removed.append(row.toDictionary())
            }
        }

        let movedCount = survivingOldIndices.count - MCPSnapshotDiff.lisLength(survivingOldIndices)
        return DiffOutput(
            added: added,
            changed: changed,
            removed: removed,
            movedCount: movedCount,
            reordered: movedCount > 0
        )
    }

    private func attrAndFieldChanges(from old: MCPSnapshotDiff.Row, to new: MCPSnapshotDiff.Row) -> [String: Any] {
        var previous: [String: Any] = [:]
        if old.role != new.role { previous["role"] = old.role }
        if old.name != new.name { previous["name"] = old.name }

        var i = 0
        var j = 0
        while i < old.attrs.count && j < new.attrs.count {
            let oldAttr = old.attrs[i]
            let newAttr = new.attrs[j]
            if oldAttr.key == newAttr.key {
                if oldAttr.value != newAttr.value {
                    previous[oldAttr.key] = oldAttr.value.toAny()
                }
                i += 1
                j += 1
            } else if oldAttr.key < newAttr.key {
                previous[oldAttr.key] = oldAttr.value.toAny()
                i += 1
            } else {
                previous[newAttr.key] = NSNull()
                j += 1
            }
        }
        while i < old.attrs.count {
            let oldAttr = old.attrs[i]
            previous[oldAttr.key] = oldAttr.value.toAny()
            i += 1
        }
        while j < new.attrs.count {
            let newAttr = new.attrs[j]
            previous[newAttr.key] = NSNull()
            j += 1
        }
        return previous
    }

    private func estimateFullBytes(snapshot: [String: Any], rows: [MCPSnapshotDiff.Row], compact: Bool) -> Int {
        var envelope = metadata(from: snapshot)
        envelope["snapshotId"] = "s-\(prefix)-\(sequence + 1)"
        envelope["truncated"] = false
        if compact {
            envelope["columns"] = MCPSnapshotCompact.columns
        }
        var total = MCPSnapshotDiff.jsonAnyBytes(envelope)
        total += MCPSnapshotDiff.jsonStringBytes("elements") + 4 // ,"elements":[]
        for (index, row) in rows.enumerated() {
            if index > 0 { total += 1 }
            total += compact ? row.estimatedCompactJSONBytes : row.estimatedJSONBytes
        }
        return total
    }

    private func estimateDeltaBytes(snapshot: [String: Any], since: String, diff: DiffOutput) -> Int {
        var delta = metadata(from: snapshot)
        delta["snapshotId"] = "s-\(prefix)-\(sequence + 1)"
        delta["since"] = since
        if !diff.added.isEmpty { delta["added"] = diff.added }
        if !diff.changed.isEmpty { delta["changed"] = diff.changed }
        if !diff.removed.isEmpty { delta["removed"] = diff.removed }
        if diff.reordered { delta["reordered"] = true }
        return MCPSnapshotDiff.jsonAnyBytes(delta)
    }
}
