import CoreFoundation
import CoreGraphics
import Foundation

/// A snapshot is truncated only when an otherwise matching row was left out.
public struct MCPSnapshotBudget {
    public enum Cutoff: String { case elements, bytes }
    public static let maxElements = 600
    public static let maxOmittedRoles = 10
    private static let maxBytes = 120_000
    private let offset: Int
    private let maxElements: Int
    private var skipped = 0
    private var elements = 0
    private var bytes = 0
    private var omittedCount = 0
    private var omittedRoleCounts: [String: Int] = [:]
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

    public mutating func accept(rowBytes: Int, role: String? = nil) -> Bool {
        guard cutoff == nil else { return false }
        if elements >= maxElements {
            cutoff = .elements
            recordCutoffRow(role: role)
            return false
        }
        if rowBytes > Self.maxBytes - bytes {
            cutoff = .bytes
            recordCutoffRow(role: role)
            return false
        }
        elements += 1
        bytes += rowBytes
        return true
    }

    /// Records a matching row skipped after cutoff. Safe no-op before cutoff.
    public mutating func recordOmitted(role: String) {
        guard cutoff != nil else { return }
        recordCutoffRow(role: role)
    }

    private mutating func recordCutoffRow(role: String?) {
        omittedCount += 1
        guard let role else { return }
        let normalized = role.isEmpty ? "unknown" : role
        omittedRoleCounts[normalized, default: 0] += 1
    }

    /// Total matching rows across skipped, accepted, and omitted when truncated; nil when complete.
    public var totalMatched: Int? {
        guard cutoff != nil else { return nil }
        return skipped + elements + omittedCount
    }

    /// Top omitted roles when truncated (at most `maxOmittedRoles` keys, tail folded into `"other"`).
    /// Nil when not truncated or no omitted roles were recorded.
    public var omittedRoles: [String: Int]? {
        guard cutoff != nil, !omittedRoleCounts.isEmpty else { return nil }
        guard omittedRoleCounts.count > Self.maxOmittedRoles else { return omittedRoleCounts }
        let sorted = omittedRoleCounts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }
        let topLimit = max(1, Self.maxOmittedRoles)
        let topIncludesOther = sorted.prefix(topLimit).contains { $0.key == "other" }
        let keepCount = topIncludesOther ? topLimit : max(0, topLimit - 1)
        var result: [String: Int] = [:]
        result.reserveCapacity(topLimit)
        for entry in sorted.prefix(keepCount) {
            result[entry.key] = entry.value
        }
        var otherTotal = result["other"] ?? 0
        for entry in sorted.dropFirst(keepCount) {
            otherTotal += entry.value
        }
        if otherTotal > 0 {
            result["other"] = otherTotal
        }
        return result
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
        let narrow = "rootRef or selector, viewport=true, interactive=true (controls and headings), query (words matching a name or role), maxElements, or compact=true."
        guard let nextOffset else {
            return "\(prefix) The next element alone exceeds the limit, so pagination cannot continue. Narrow it with \(narrow)"
        }
        return "\(prefix) Pass offset=\(nextOffset) to continue (page changes can shift offsets), or narrow it with \(narrow)"
    }

    /// Pure-Swift UTF-8 JSON byte size for a snapshot row dictionary, avoiding per-row
    /// `JSONSerialization.data` allocations inside hot accessibility tree loops.
    public static func estimatedJSONBytes(of row: [String: Any]) -> Int {
        guard !row.isEmpty else { return 2 }
        var total = 2 + (row.count - 1) // {} and commas
        for (key, value) in row {
            total += jsonStringBytes(key) + 1 + jsonValueBytes(value) // "key":value
        }
        return total
    }

    private static func jsonStringBytes(_ string: String) -> Int {
        var bytes = 2 // surrounding quotes
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 0x22, 0x2F, 0x5C, 0x08, 0x0C, 0x0A, 0x0D, 0x09: bytes += 2 // \", \\, \b, \f, \n, \r, \t
            case 0x00..<0x20: bytes += 6 // \u00XX
            default: bytes += UTF8.width(scalar)
            }
        }
        return bytes
    }

    private static func jsonValueBytes(_ value: Any) -> Int {
        if let string = value as? String { return jsonStringBytes(string) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? 4 : 5 }
            return number.stringValue.utf8.count
        }
        if value is NSNull { return 4 }
        return (try? JSONSerialization.data(withJSONObject: value).count) ?? 4
    }
}

/// Canonical kept accessibility properties and normalization rules for `page_snapshot`,
/// `compact=true`, `since` diffs, and action `changes` summaries.
public enum MCPSnapshotProperties {
    public static let stateKeys: [String] = [
        "checked", "selected", "expanded", "disabled", "focused", "required",
        "readonly", "invalid", "pressed", "multiselectable",
    ]
    public static let keptKeys: Set<String> = Set(stateKeys).union(["level"])

    private static let booleanTrueOnlyKeys: Set<String> = ["readonly", "multiselectable"]
    private static let nonDefaultInvalidTokens: Set<String> = ["true", "grammar", "spelling"]
    private static let pressedTokens: Set<String> = ["true", "false", "mixed"]

    /// Normalizes a raw CDP `Accessibility.AXProperty` value for `name`, returning `nil` when the
    /// property is unknown, null, malformed, or a default value omitted to keep snapshots quiet.
    public static func normalizedValue(forProperty name: String, rawValue: Any) -> Any? {
        guard keptKeys.contains(name), !(rawValue is NSNull) else { return nil }
        if booleanTrueOnlyKeys.contains(name) {
            return isGenuineTrueBoolean(rawValue) ? true : nil
        }
        if name == "invalid" {
            guard let token = normalizedToken(rawValue), nonDefaultInvalidTokens.contains(token) else { return nil }
            return token
        }
        if name == "pressed" {
            guard let token = normalizedToken(rawValue), pressedTokens.contains(token) else { return nil }
            return token
        }
        return rawValue
    }

    /// Formats present state properties of a snapshot row in canonical `stateKeys` order
    /// for `MCPChanges.Element.state`, rendering booleans as `"true"` / `"false"` rather than `"1"` / `"0"`.
    public static func stateString(for row: [String: Any]) -> String {
        stateKeys.compactMap { key -> String? in
            guard let value = row[key], !(value is NSNull) else { return nil }
            return "\(key)=\(formattedValue(value))"
        }.joined(separator: ", ")
    }

    private static func isGenuineTrueBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
    }

    private static func normalizedToken(_ value: Any) -> String? {
        guard let string = value as? String, string.utf8.count <= 64 else { return nil }
        let token = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return token.isEmpty ? nil : token
    }

    private static func formattedValue(_ value: Any) -> String {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            return number.stringValue
        }
        return "\(value)"
    }
}

/// Drops layout-only `LineBreak` nodes and `StaticText` nodes with no visible characters
/// before they consume `page_snapshot` element/byte budget, pagination offsets, or diff history.
public enum MCPSnapshotFilter {
    public static func shouldOmit(role: String, name: String) -> Bool {
        if role == "LineBreak" { return true }
        guard role == "StaticText" else { return false }
        return name.unicodeScalars.allSatisfy(isInvisibleScalar)
    }

    private static func isInvisibleScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace { return true }
        switch scalar.value {
        case 0x00AD, // soft hyphen
             0x200B, // zero-width space
             0x200C, // zero-width non-joiner
             0x200D, // zero-width joiner
             0x2060, // word joiner
             0xFEFF: // zero-width no-break space / BOM
            return true
        default:
            return false
        }
    }
}

/// Multi-word case-insensitive matcher for `page_snapshot(query:)`.
/// Matches when every query word appears in the element's accessible name or equals its role.
public struct MCPSnapshotQuery: Equatable, Sendable {
    private let words: [String]

    public init(_ query: String?) {
        self.words = (query ?? "")
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    public var isEmpty: Bool { words.isEmpty }

    public func matches(name: String, role: String) -> Bool {
        guard !words.isEmpty else { return true }
        let roleLower = role.lowercased()
        let nameLower = name.lowercased()
        return words.allSatisfy { word in
            roleLower == word || nameLower.contains(word)
        }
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

/// Filters accessibility rows to those whose layout box has a positive-area intersection with the
/// current viewport (including recursively projected same-origin iframe viewports), using one batch
/// `DOMSnapshot.captureSnapshot` plus `Page.getLayoutMetrics`.
///
/// Only numeric bounds, scroll offsets, backend node IDs, iframe document links, and `frameId` are
/// consumed; DOM text, attributes, styles, and form values are never read or retained. Layout-box
/// intersection does not evaluate nested ancestor `overflow` clipping, `clip-path`, `mask`,
/// `opacity`, occlusion, or CSS transforms on iframes.
public struct MCPSnapshotViewport {
    /// Parameters for `DOMSnapshot.captureSnapshot`. No computed styles are requested.
    public static let captureParams: [String: Any] = [
        "computedStyles": [] as [String],
        "includeDOMRects": true,
    ]

    private struct Document {
        let frameID: String
        let scrollX: Double
        let scrollY: Double
        let contentWidth: Double?
        let backendNodeIDs: [Int]
        let contentDocumentIndex: [Int: Int]
        let layoutNodeIndices: [Int]
        let bounds: [CGRect?]
        let clientRects: [CGRect?]
    }

    private let visibleByFrame: [String: Set<Int>]
    private let visibleFrames: Set<String>

    /// Builds a viewport filter from CDP `DOMSnapshot.captureSnapshot` and `Page.getLayoutMetrics`.
    /// Returns `nil` when required viewport metrics or document layout arrays are missing so callers
    /// fail explicitly rather than falling back to an unfiltered full-page snapshot.
    public init?(domSnapshot: [String: Any], layoutMetrics: [String: Any], rootFrameID: String? = nil) {
        guard let strings = domSnapshot["strings"] as? [String],
              let rawDocuments = domSnapshot["documents"] as? [[String: Any]],
              !rawDocuments.isEmpty else {
            return nil
        }

        var documents: [Document] = []
        documents.reserveCapacity(rawDocuments.count)
        for raw in rawDocuments {
            guard let doc = Self.parseDocument(raw, strings: strings) else { return nil }
            documents.append(doc)
        }

        if let rootFrameID, !rootFrameID.isEmpty, !documents[0].frameID.isEmpty, documents[0].frameID != rootFrameID {
            return nil
        }

        let scale = Self.layoutScale(metrics: layoutMetrics, rootContentWidth: documents[0].contentWidth)
        guard let rootViewport = Self.parseViewportRect(layoutMetrics, scale: scale) else {
            return nil
        }

        var visibleByFrame: [String: Set<Int>] = [:]
        var visibleFrames: Set<String> = []
        var visitedDocs: Set<Int> = []

        func evaluate(docIndex: Int, visibleRect: CGRect) {
            guard visitedDocs.insert(docIndex).inserted, Self.hasPositiveArea(visibleRect) else { return }
            let doc = documents[docIndex]
            let frameKey = doc.frameID.isEmpty && docIndex == 0 ? (rootFrameID ?? "") : doc.frameID
            visibleFrames.insert(frameKey)
            var frameNodes = visibleByFrame[frameKey] ?? []

            for i in 0..<doc.layoutNodeIndices.count {
                let nodeIndex = doc.layoutNodeIndices[i]
                guard nodeIndex >= 0, nodeIndex < doc.backendNodeIDs.count,
                      let box = doc.bounds[i] else { continue }
                let backend = doc.backendNodeIDs[nodeIndex]
                if backend > 0, Self.positiveIntersection(box, visibleRect) != nil {
                    frameNodes.insert(backend)
                }
                if let childDocIndex = doc.contentDocumentIndex[nodeIndex],
                   childDocIndex >= 0, childDocIndex < documents.count {
                    let innerBox = Self.iframeBox(bounds: box, clientRect: i < doc.clientRects.count ? doc.clientRects[i] : nil, scale: scale)
                    if let visibleInParent = Self.positiveIntersection(innerBox, visibleRect) {
                        let child = documents[childDocIndex]
                        let childVisible = CGRect(
                            x: visibleInParent.minX - innerBox.minX + child.scrollX,
                            y: visibleInParent.minY - innerBox.minY + child.scrollY,
                            width: visibleInParent.width,
                            height: visibleInParent.height
                        )
                        evaluate(docIndex: childDocIndex, visibleRect: childVisible)
                    }
                }
            }

            visibleByFrame[frameKey] = frameNodes
        }

        evaluate(docIndex: 0, visibleRect: rootViewport)
        self.visibleByFrame = visibleByFrame
        self.visibleFrames = visibleFrames
    }

    public func contains(backendNodeID: Int, frameID: String) -> Bool {
        visibleByFrame[frameID]?.contains(backendNodeID) == true
    }

    public func frameHasVisibleArea(frameID: String) -> Bool {
        visibleFrames.contains(frameID)
    }

    /// Positive-area intersection: disjoint, edge-touching, and zero-size rects return `nil`.
    public static func positiveIntersection(_ a: CGRect, _ b: CGRect) -> CGRect? {
        guard hasPositiveArea(a), hasPositiveArea(b) else { return nil }
        let inter = a.intersection(b)
        guard !inter.isNull, hasPositiveArea(inter) else { return nil }
        return inter
    }

    private static func hasPositiveArea(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width > 0 && rect.size.height > 0
    }

    /// Blink reports `DOMSnapshot` `bounds` and `scrollOffset` in physical/zoomed layout pixels
    /// (e.g. 2x on Retina) while `cssVisualViewport` and `clientRects` are in CSS pixels.
    private static func layoutScale(metrics: [String: Any], rootContentWidth: Double?) -> Double {
        if let snapW = rootContentWidth, snapW.isFinite, snapW > 0,
           let cssContent = metrics["cssContentSize"] as? [String: Any],
           let cssW = (cssContent["width"] as? NSNumber)?.doubleValue,
           cssW.isFinite, cssW > 0 {
            return snapW / cssW
        }
        if let layout = metrics["layoutViewport"] as? [String: Any],
           let cssLayout = metrics["cssLayoutViewport"] as? [String: Any],
           let layoutW = (layout["clientWidth"] as? NSNumber)?.doubleValue,
           let cssW = (cssLayout["clientWidth"] as? NSNumber)?.doubleValue,
           layoutW.isFinite, cssW.isFinite, layoutW > 0, cssW > 0 {
            return layoutW / cssW
        }
        return 1
    }

    private static func iframeBox(bounds: CGRect, clientRect: CGRect?, scale: Double) -> CGRect {
        guard let clientRect, clientRect.width >= 0, clientRect.height >= 0 else { return bounds }
        return CGRect(
            x: bounds.minX + clientRect.minX * scale,
            y: bounds.minY + clientRect.minY * scale,
            width: clientRect.width * scale,
            height: clientRect.height * scale
        )
    }

    private static func parseViewportRect(_ metrics: [String: Any], scale: Double) -> CGRect? {
        guard let viewport = (metrics["cssVisualViewport"] ?? metrics["cssLayoutViewport"]) as? [String: Any],
              let pageX = (viewport["pageX"] as? NSNumber)?.doubleValue,
              let pageY = (viewport["pageY"] as? NSNumber)?.doubleValue,
              let width = (viewport["clientWidth"] as? NSNumber)?.doubleValue,
              let height = (viewport["clientHeight"] as? NSNumber)?.doubleValue,
              pageX.isFinite, pageY.isFinite, width.isFinite, height.isFinite,
              width >= 0, height >= 0 else {
            return nil
        }
        return CGRect(x: pageX * scale, y: pageY * scale, width: width * scale, height: height * scale)
    }

    private static func parseDocument(_ raw: [String: Any], strings: [String]) -> Document? {
        guard let nodes = raw["nodes"] as? [String: Any],
              let layout = raw["layout"] as? [String: Any],
              let backendNodeIDs = (nodes["backendNodeId"] as? [NSNumber])?.map(\.intValue),
              let layoutNodeIndices = (layout["nodeIndex"] as? [NSNumber])?.map(\.intValue),
              let rawBounds = layout["bounds"] as? [[NSNumber]],
              layoutNodeIndices.count == rawBounds.count else {
            return nil
        }

        let frameID: String
        if let idx = (raw["frameId"] as? NSNumber)?.intValue, idx >= 0, idx < strings.count {
            frameID = strings[idx]
        } else {
            frameID = ""
        }
        let scrollX = (raw["scrollOffsetX"] as? NSNumber)?.doubleValue ?? 0
        let scrollY = (raw["scrollOffsetY"] as? NSNumber)?.doubleValue ?? 0
        guard scrollX.isFinite, scrollY.isFinite else { return nil }
        let contentWidth = (raw["contentWidth"] as? NSNumber)?.doubleValue

        var contentDocumentIndex: [Int: Int] = [:]
        if let rare = nodes["contentDocumentIndex"] as? [String: Any],
           let indices = (rare["index"] as? [NSNumber])?.map(\.intValue),
           let values = (rare["value"] as? [NSNumber])?.map(\.intValue),
           indices.count == values.count {
            for i in 0..<indices.count {
                contentDocumentIndex[indices[i]] = values[i]
            }
        }

        let bounds = rawBounds.map(parseRect)
        let clientRects = (layout["clientRects"] as? [[NSNumber]])?.map(parseRect) ?? []

        return Document(
            frameID: frameID,
            scrollX: scrollX,
            scrollY: scrollY,
            contentWidth: contentWidth,
            backendNodeIDs: backendNodeIDs,
            contentDocumentIndex: contentDocumentIndex,
            layoutNodeIndices: layoutNodeIndices,
            bounds: bounds,
            clientRects: clientRects
        )
    }

    private static func parseRect(_ values: [NSNumber]) -> CGRect? {
        guard values.count == 4 else { return nil }
        let x = values[0].doubleValue, y = values[1].doubleValue
        let w = values[2].doubleValue, h = values[3].doubleValue
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
