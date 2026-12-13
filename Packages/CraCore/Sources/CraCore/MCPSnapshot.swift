import Foundation

/// A snapshot is truncated only when an otherwise matching row was left out.
public struct MCPSnapshotBudget {
    public enum Cutoff: String { case elements, bytes }
    public static let maxElements = 600
    private static let maxBytes = 120_000
    private let offset: Int
    private let maxElements: Int
    private var skipped = 0
    private var elements = 0
    private var bytes = 0
    public private(set) var cutoff: Cutoff?

    public init(offset: Int = 0, maxElements: Int = Self.maxElements) {
        self.offset = max(0, offset)
        self.maxElements = min(Self.maxElements, max(1, maxElements))
    }

    /// Consumes a matching row before `offset` without spending element or byte budget.
    public mutating func skip() -> Bool {
        guard skipped < offset else { return false }
        skipped += 1
        return true
    }

    public mutating func accept(rowBytes: Int) -> Bool {
        guard cutoff == nil else { return false }
        if elements >= maxElements { cutoff = .elements; return false }
        if rowBytes > Self.maxBytes - bytes { cutoff = .bytes; return false }
        elements += 1
        bytes += rowBytes
        return true
    }

    /// Next matching-row offset when truncated after making progress; nil when complete or no row fits.
    public var nextOffset: Int? {
        guard cutoff != nil, elements > 0 else { return nil }
        return skipped + elements
    }

    public var hint: String? {
        let prefix: String
        switch cutoff {
        case .elements:
            let noun = maxElements == 1 ? "element" : "elements"
            prefix = "Cut off at \(maxElements) \(noun)."
        case .bytes:
            let limit = Self.maxBytes.formatted(.number.locale(Locale(identifier: "en_US")))
            let noun = elements == 1 ? "element" : "elements"
            prefix = "Cut off at the \(limit)-byte limit after \(elements) \(noun)."
        case nil:
            guard offset > 0, elements == 0 else { return nil }
            let noun = skipped == 1 ? "element" : "elements"
            return "Offset \(offset) is past the end of the \(skipped) matching \(noun) (page changes can shift results). Read again from offset=0."
        }
        let narrow = "interactive=true (controls and headings) or query (words of a name)."
        guard let nextOffset else {
            return "\(prefix) The next element alone exceeds the limit, so pagination cannot continue. Narrow it with \(narrow)"
        }
        return "\(prefix) Pass offset=\(nextOffset) to continue (page changes can shift offsets), or narrow it with \(narrow)"
    }
}

/// Reversible row-array encoding for `page_snapshot` with `compact=true`.
public enum MCPSnapshotCompact {
    public static let columns = ["role", "name", "ref", "attrs"]

    public static func encode(_ snapshot: [String: Any]) -> [String: Any] {
        var result = snapshot
        let rows = snapshot["elements"] as? [[String: Any]] ?? []
        result["columns"] = columns
        result["elements"] = rows.map { row -> [Any] in
            let role = row["role"] as? String ?? ""
            let name = row["name"] as? String ?? ""
            let ref: Any = (row["ref"] as? String) ?? NSNull()
            let attrs = row.filter { $0.key != "role" && $0.key != "name" && $0.key != "ref" }
            return attrs.isEmpty ? [role, name, ref] : [role, name, ref, attrs]
        }
        return result
    }
}
