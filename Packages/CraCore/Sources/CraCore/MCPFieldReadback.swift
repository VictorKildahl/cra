import Foundation

/// First touch wins so undo cannot turn the user's original text into an addition.
public struct MCPFieldReadback {
    public enum Reading: Equatable {
        case added(String, truncated: Bool)
        case notTouched
        case originalChanged
    }

    private var document = ""
    private var baselines: [Int: String] = [:]
    public init() {}

    public static func qualifies(kind: String, inputType: String) -> Bool {
        // Inputs can autofill after a click; rich editors may reveal previously hidden text.
        kind == "field" && inputType.isEmpty
    }

    public static func browserFillable(autocomplete: String, autofilled: Bool) -> Bool {
        autofilled || autocomplete.split(whereSeparator: { $0.isWhitespace }).contains { $0.lowercased() != "off" }
    }

    public mutating func touch(node: Int, document: String, value: String) {
        if self.document != document {
            self.document = document
            baselines.removeAll()
        }
        guard baselines[node] == nil, baselines.count < 100 else { return }
        baselines[node] = value
    }

    public func read(node: Int, document: String, value: String) -> Reading {
        guard self.document == document, let baseline = baselines[node] else { return .notTouched }
        let before = Array(baseline.unicodeScalars), current = Array(value.unicodeScalars)
        var prefix = 0, suffix = 0
        while prefix < min(before.count, current.count), before[prefix] == current[prefix] { prefix += 1 }
        while prefix + suffix < min(before.count, current.count),
              before[before.count - suffix - 1] == current[current.count - suffix - 1] { suffix += 1 }
        guard prefix + suffix == before.count else { return .originalChanged }
        let added = current[prefix..<(current.count - suffix)]
        return .added(String(String.UnicodeScalarView(added.prefix(4000))), truncated: added.count > 4000)
    }
}
