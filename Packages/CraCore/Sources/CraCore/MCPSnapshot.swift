import Foundation

/// A snapshot is truncated only when an otherwise matching row was left out.
public struct MCPSnapshotBudget {
    public enum Cutoff: String { case elements, bytes }
    private static let maxElements = 600
    private static let maxBytes = 120_000
    private var elements = 0
    private var bytes = 0
    public private(set) var cutoff: Cutoff?

    public init() {}

    public mutating func accept(rowBytes: Int) -> Bool {
        guard cutoff == nil else { return false }
        if elements >= Self.maxElements { cutoff = .elements; return false }
        if rowBytes > Self.maxBytes - bytes { cutoff = .bytes; return false }
        elements += 1
        bytes += rowBytes
        return true
    }

    public var hint: String? {
        let narrow = "Narrow it with interactive=true (controls and headings) or query (words of a name)."
        switch cutoff {
        case .elements:
            return "Cut off at \(Self.maxElements) elements. \(narrow)"
        case .bytes:
            let limit = Self.maxBytes.formatted(.number.locale(Locale(identifier: "en_US")))
            let noun = elements == 1 ? "element" : "elements"
            return "Cut off at the \(limit)-byte limit after \(elements) \(noun). \(narrow)"
        case nil: return nil
        }
    }
}
