import CoreFoundation
import Foundation

/// Decisions and pure-Swift formatting for `page_styles`: argument validation, CSS cascade
/// ordering, override detection, bounded `var()` resolution, and UTF-8 response budgeting.
public enum MCPStyles {
    public static let maxProperties = 50
    public static let propertyNameLimit = 128
    public static let defaultRuleLimit = 30
    public static let maxRuleLimit = 100
    public static let maxOffset = 10_000_000
    public static let maxValueBytes = 2_000
    public static let maxSelectorBytes = 512
    public static let maxAtRuleBytes = 256
    public static let maxVarDepth = 6
    public static let maxPayloadBytes = 195_000
    public static let propertiesError = "properties must be 1–\(maxProperties) valid CSS property names."
    public static let unavailableBoxNote = "Element has no rendered box (e.g., display: none, display: contents, or non-rendered element)."
    public static let ambiguousMarginNote = "Margin edge widths were omitted because this collapsed element's quads cannot unambiguously establish rotated, mirrored, or inverted margin directions."

    public enum Target: Equatable, Sendable {
        case ref(String)
        case selector(String)
    }

    public struct Options: Equatable, Sendable {
        public let target: Target
        public let properties: [String]?
        public let includeInherited: Bool
        public let includeUserAgent: Bool
        public let offset: Int
        public let limit: Int
        public let box: Bool

        public init(
            target: Target,
            properties: [String]? = nil,
            includeInherited: Bool = false,
            includeUserAgent: Bool = false,
            offset: Int = 0,
            limit: Int = defaultRuleLimit,
            box: Bool = false
        ) {
            self.target = target
            self.properties = properties
            self.includeInherited = includeInherited
            self.includeUserAgent = includeUserAgent
            self.offset = offset
            self.limit = limit
            self.box = box
        }
    }

    public struct StyleSheetMeta: Equatable, Sendable {
        public let styleSheetId: String
        public let sourceURL: String
        public let origin: String
        public let isInline: Bool
        public let startLine: Int

        public init(styleSheetId: String, sourceURL: String, origin: String, isInline: Bool, startLine: Int) {
            self.styleSheetId = styleSheetId
            self.sourceURL = sourceURL
            self.origin = origin
            self.isInline = isInline
            self.startLine = startLine
        }

        public static func parse(header: [String: Any]) -> StyleSheetMeta? {
            guard let id = header["styleSheetId"] as? String, !id.isEmpty else { return nil }
            return StyleSheetMeta(
                styleSheetId: id,
                sourceURL: header["sourceURL"] as? String ?? "",
                origin: header["origin"] as? String ?? "regular",
                isInline: boolFlag(header["isInline"]) == true,
                startLine: intValue(header["startLine"]) ?? 0
            )
        }
    }

    public struct ElementSummary: Equatable, Sendable {
        public let tag: String
        public let id: String?
        public let classes: [String]

        public init(tag: String, id: String? = nil, classes: [String] = []) {
            self.tag = tag
            self.id = id
            self.classes = classes
        }

        public static func parse(describeNode: [String: Any]) -> ElementSummary? {
            guard let node = describeNode["node"] as? [String: Any] else { return nil }
            if let type = intValue(node["nodeType"]), type != 1 { return nil }
            let rawTag = (node["localName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (node["nodeName"] as? String)?.lowercased()
                ?? ""
            guard !rawTag.isEmpty else { return nil }
            let attrs = node["attributes"] as? [String] ?? []
            var id: String?
            var classes: [String] = []
            var i = 0
            while i + 1 < attrs.count {
                let name = attrs[i].lowercased()
                let value = attrs[i + 1]
                if name == "id", !value.isEmpty {
                    id = truncateUTF8(value, maxBytes: 120)
                } else if name == "class" {
                    classes = value.split(whereSeparator: \.isWhitespace).prefix(20).map { truncateUTF8(String($0), maxBytes: 80) }
                }
                i += 2
            }
            return ElementSummary(tag: rawTag, id: id, classes: classes)
        }
    }

    public struct BoxEdges: Equatable, Sendable {
        public let top: Double
        public let right: Double
        public let bottom: Double
        public let left: Double

        public static let zero = BoxEdges(top: 0, right: 0, bottom: 0, left: 0)

        public init(top: Double, right: Double, bottom: Double, left: Double) {
            self.top = top
            self.right = right
            self.bottom = bottom
            self.left = left
        }

        public func rendered() -> [String: Any]? {
            guard top.isFinite, right.isFinite, bottom.isFinite, left.isFinite else { return nil }
            return [
                "top": MCPStyles.cleanZero(top),
                "right": MCPStyles.cleanZero(right),
                "bottom": MCPStyles.cleanZero(bottom),
                "left": MCPStyles.cleanZero(left),
            ]
        }
    }

    public struct BoxModel: Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double
        public let padding: BoxEdges
        public let border: BoxEdges
        public let margin: BoxEdges?

        public init(
            x: Double,
            y: Double,
            width: Double,
            height: Double,
            padding: BoxEdges,
            border: BoxEdges,
            margin: BoxEdges?
        ) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.padding = padding
            self.border = border
            self.margin = margin
        }

        /// Parses a CDP `DOM.getBoxModel` response into viewport-relative border-box bounds and
        /// CSS padding/border/margin edge widths, preserving accuracy under transforms and negative margins.
        public static func parse(getBoxModel response: [String: Any]) -> BoxModel? {
            guard let model = response["model"] as? [String: Any],
                  let contentQuad = MCPStyles.Quad.parse(model["content"]),
                  let paddingQuad = MCPStyles.Quad.parse(model["padding"]),
                  let borderQuad = MCPStyles.Quad.parse(model["border"]),
                  let marginQuad = MCPStyles.Quad.parse(model["margin"]) else {
                return nil
            }
            let xs = [borderQuad.p0.x, borderQuad.p1.x, borderQuad.p2.x, borderQuad.p3.x]
            let ys = [borderQuad.p0.y, borderQuad.p1.y, borderQuad.p2.y, borderQuad.p3.y]
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else {
                return nil
            }
            let rawWidth = maxX - minX
            let rawHeight = maxY - minY
            guard rawWidth.isFinite, rawHeight.isFinite, rawWidth >= 0, rawHeight >= 0 else {
                return nil
            }
            let axes = MCPStyles.canonicalAxes(from: [borderQuad, paddingQuad, contentQuad])
            let (dx, dy) = axes.vectors
            let nTop = MCPStyles.unitPerp(to: dx, alignedWith: dy)
            let nLeft = MCPStyles.unitPerp(to: dy, alignedWith: dx)
            guard let padding = MCPStyles.measureEdges(outer: paddingQuad, inner: contentQuad, nTop: nTop, nLeft: nLeft, clampNonNegative: true),
                  let border = MCPStyles.measureEdges(outer: borderQuad, inner: paddingQuad, nTop: nTop, nLeft: nLeft, clampNonNegative: true) else {
                return nil
            }
            guard let margin = MCPStyles.resolveMargin(outer: marginQuad, inner: borderQuad, axes: axes, nTop: nTop, nLeft: nLeft) else {
                return nil
            }
            return BoxModel(
                x: MCPStyles.roundCSS(minX),
                y: MCPStyles.roundCSS(minY),
                width: MCPStyles.roundCSS(rawWidth),
                height: MCPStyles.roundCSS(rawHeight),
                padding: padding,
                border: border,
                margin: margin
            )
        }

        public func rendered() -> [String: Any]? {
            guard x.isFinite, y.isFinite, width.isFinite, height.isFinite, width >= 0, height >= 0,
                  let paddingRendered = padding.rendered(),
                  let borderRendered = border.rendered() else {
                return nil
            }
            var out: [String: Any] = [
                "x": MCPStyles.cleanZero(x),
                "y": MCPStyles.cleanZero(y),
                "width": MCPStyles.cleanZero(width),
                "height": MCPStyles.cleanZero(height),
                "padding": paddingRendered,
                "border": borderRendered,
            ]
            if let margin {
                guard let marginRendered = margin.rendered() else { return nil }
                out["margin"] = marginRendered
            }
            return out
        }
    }

    /// High-signal layout, box-model, typography, colour, visibility and stacking properties kept
    /// by default when `properties` is omitted, avoiding Chromium's 350+ default computed entries.
    public static let defaultComputedProperties: Set<String> = [
        "display", "position", "top", "right", "bottom", "left", "z-index", "box-sizing",
        "width", "height", "min-width", "max-width", "min-height", "max-height",
        "margin-top", "margin-right", "margin-bottom", "margin-left",
        "padding-top", "padding-right", "padding-bottom", "padding-left",
        "border-top-width", "border-right-width", "border-bottom-width", "border-left-width",
        "border-top-style", "border-right-style", "border-bottom-style", "border-left-style",
        "border-top-color", "border-right-color", "border-bottom-color", "border-left-color",
        "border-radius", "overflow-x", "overflow-y", "visibility", "opacity", "pointer-events",
        "cursor", "color", "background-color", "background-image",
        "font-family", "font-size", "font-weight", "line-height", "text-align", "white-space",
        "flex-direction", "flex-wrap", "justify-content", "align-items", "align-self",
        "row-gap", "column-gap", "grid-template-columns", "grid-template-rows",
        "transform", "box-shadow",
    ]

    /// Validates an arbitrary `properties` JSON argument from `MCPProtocol`.
    public static func validProperties(_ value: Any) -> Bool {
        guard let list = value as? [String], (1...maxProperties).contains(list.count) else { return false }
        return list.allSatisfy(isValidPropertyName)
    }

    /// Why a `page_styles` call's arguments are refused, or nil when they are valid.
    public static func problem(arguments: [String: Any]) -> String? {
        let hasRef = arguments["ref"] != nil
        let hasSelector = arguments["selector"] != nil
        if hasRef && hasSelector { return "Give one target: ref or selector." }
        if !hasRef && !hasSelector { return "page_styles needs a target: ref or selector." }
        if let value = arguments["ref"] {
            guard let ref = value as? String else { return "ref must be a string." }
            if ref.isEmpty || ref.count > 100 { return "ref is not one page_snapshot returned." }
        }
        if let value = arguments["selector"] {
            guard let selector = value as? String else { return "selector must be a string." }
            if selector.isEmpty || selector.utf8.count > 2048 { return "selector must be 1–2048 bytes." }
        }
        if let value = arguments["properties"], !validProperties(value) {
            return propertiesError
        }
        if let value = arguments["box"], boolFlag(value) == nil {
            return "box must be true or false."
        }
        if let value = arguments["includeInherited"], boolFlag(value) == nil {
            return "includeInherited must be true or false."
        }
        if let value = arguments["includeUserAgent"], boolFlag(value) == nil {
            return "includeUserAgent must be true or false."
        }
        if let value = arguments["offset"] {
            guard let n = intValue(value) else { return "offset must be a whole number." }
            if n < 0 { return "offset must be at least 0." }
            if n > maxOffset { return "offset must be at most \(maxOffset)." }
        }
        if let value = arguments["limit"] {
            guard let n = intValue(value) else { return "limit must be a whole number." }
            if n < 1 { return "limit must be at least 1." }
            if n > maxRuleLimit { return "limit must be at most \(maxRuleLimit)." }
        }
        return nil
    }

    /// Parses validated `page_styles` arguments into typed options, or nil if invalid.
    public static func parse(_ arguments: [String: Any]) -> Options? {
        guard problem(arguments: arguments) == nil else { return nil }
        let target: Target
        if let ref = arguments["ref"] as? String {
            target = .ref(ref)
        } else if let selector = arguments["selector"] as? String {
            target = .selector(selector)
        } else {
            return nil
        }
        let properties: [String]?
        if let raw = arguments["properties"] as? [String] {
            var seen: Set<String> = []
            properties = raw.map(normalizePropertyName).filter { seen.insert($0).inserted }
        } else {
            properties = nil
        }
        return Options(
            target: target,
            properties: properties,
            includeInherited: boolFlag(arguments["includeInherited"]) == true,
            includeUserAgent: boolFlag(arguments["includeUserAgent"]) == true,
            offset: intValue(arguments["offset"]) ?? 0,
            limit: intValue(arguments["limit"]) ?? defaultRuleLimit,
            box: boolFlag(arguments["box"]) == true
        )
    }

    /// Returns true when Chromium's `CSS.getComputedStyleForNode` reply indicates a detached node:
    /// connected elements (even `display: none`) always have non-empty computed values for standard
    /// properties, whereas a detached node returns an empty list or all-empty property values.
    public static func isDetached(computed: [String: Any]) -> Bool {
        guard let list = computed["computedStyle"] as? [[String: Any]], !list.isEmpty else { return true }
        return !list.contains { entry in
            guard let name = entry["name"] as? String, !name.hasPrefix("--"),
                  let value = entry["value"] as? String else { return false }
            return !value.isEmpty
        }
    }

    /// Formats `CSS.getComputedStyleForNode` and `CSS.getMatchedStylesForNode` replies into a
    /// compact, cascade-ordered JSON object bounded under `maxPayloadBytes`.
    public static func format(
        computed: [String: Any],
        matched: [String: Any],
        styleSheets: [String: StyleSheetMeta],
        options: Options,
        element: ElementSummary? = nil,
        box: BoxModel? = nil,
        redactURL: (String) -> String = { $0 }
    ) -> [String: Any] {
        let filterSet = options.properties.map(Set.init)
        let allComputed = parseComputed(computed)

        // Custom properties from computed styles are already resolved per element by Chromium;
        // also index author declarations as fallback for unregistered or unit-test inputs.
        var customProps: [String: String] = [:]
        for (name, value) in allComputed where name.hasPrefix("--") {
            customProps[name] = value
        }

        var inlineDecls = parseStyleBlock(matched["inlineStyle"] as? [String: Any], isUserAgent: false)
        var attrDecls = parseStyleBlock(matched["attributesStyle"] as? [String: Any], isUserAgent: false)
        // Parse all matched rules (including UA) before cascade evaluation so UA !important rules
        // still mark beaten author declarations accurately even when includeUserAgent is false.
        let rawMatched = matched["matchedCSSRules"] as? [[String: Any]] ?? []
        var allRules = parseRuleList(rawMatched, styleSheets: styleSheets, redactURL: redactURL)

        var inheritedEntries: [ParsedInherited] = []
        if options.includeInherited {
            let rawInherited = matched["inherited"] as? [[String: Any]] ?? []
            for (depth, entry) in rawInherited.enumerated() {
                let inhInline = parseStyleBlock(entry["inlineStyle"] as? [String: Any], isUserAgent: false)
                let inhRules = parseRuleList(entry["matchedCSSRules"] as? [[String: Any]] ?? [], styleSheets: styleSheets, redactURL: redactURL)
                if !inhInline.isEmpty || !inhRules.isEmpty {
                    inheritedEntries.append(ParsedInherited(depth: depth + 1, inline: inhInline, rules: inhRules))
                }
            }
        }

        // Compute override state across the active element cascade (important + normal) with true
        // CSS Cascade 5 origin/layer inversion for !important declarations.
        var claimed = Set<String>()
        markCascade(inline: &inlineDecls, rules: &allRules, attributes: &attrDecls, claimed: &claimed)

        // Fill any missing custom properties on the inspected element (effective winning declarations first).
        func indexCustomProps(_ decls: [Declaration]) {
            for d in decls.reversed() where d.name.hasPrefix("--") && !d.overridden && customProps[d.name] == nil {
                customProps[d.name] = d.value
            }
        }
        indexCustomProps(inlineDecls)
        for rule in allRules { indexCustomProps(rule.declarations) }

        // Evaluate each ancestor's full cascade (both !important and normal) before moving to the
        // next ancestor: a parent's normal declaration beats a grandparent's !important declaration.
        var inheritedClaimed = claimed
        for i in inheritedEntries.indices {
            var entry = inheritedEntries[i]
            var emptyAttr: [Declaration] = []
            markCascade(
                inline: &entry.inline,
                rules: &entry.rules,
                attributes: &emptyAttr,
                claimed: &inheritedClaimed
            )
            inheritedEntries[i] = entry
        }

        // Drop user-agent rules from display unless requested.
        let visibleRules = options.includeUserAgent ? allRules : allRules.filter { $0.origin != "user-agent" }
        let visibleInherited: [ParsedInherited] = inheritedEntries.compactMap { entry in
            let keptRules = options.includeUserAgent ? entry.rules : entry.rules.filter { $0.origin != "user-agent" }
            guard !entry.inline.isEmpty || !keptRules.isEmpty else { return nil }
            return ParsedInherited(depth: entry.depth, inline: entry.inline, rules: keptRules)
        }

        // Collect properties declared in matched/inline styles (plus referenced --* tokens) so
        // default computed output surfaces every property the page actively styled.
        var activeNames = Set<String>()
        func collectActive(_ decls: [Declaration]) {
            for d in decls {
                activeNames.insert(d.name)
                for token in referencedVarNames(in: d.value) { activeNames.insert(token) }
            }
        }
        collectActive(inlineDecls)
        for rule in visibleRules where rule.origin != "user-agent" { collectActive(rule.declarations) }

        // Build filtered computed dictionary.
        var computedOut: [String: String] = [:]
        if let filterSet {
            for name in options.properties ?? [] where filterSet.contains(name) {
                if let value = allComputed[name] {
                    computedOut[name] = truncateUTF8(value, maxBytes: maxValueBytes)
                }
            }
        } else {
            for (name, value) in allComputed where defaultComputedProperties.contains(name) || activeNames.contains(name) {
                computedOut[name] = truncateUTF8(value, maxBytes: maxValueBytes)
            }
        }

        // Apply optional property filter to declaration lists.
        let filteredInline = filterDeclarations(inlineDecls, by: filterSet)
        let filteredAttr = filterDeclarations(attrDecls, by: filterSet)
        let filteredRules: [ParsedRule] = visibleRules.compactMap { rule in
            let kept = filterDeclarations(rule.declarations, by: filterSet)
            guard !kept.isEmpty else { return nil }
            var copy = rule
            copy.declarations = kept
            return copy
        }
        let filteredInherited: [ParsedInherited] = visibleInherited.compactMap { entry in
            let keptInline = filterDeclarations(entry.inline, by: filterSet)
            let keptRules: [ParsedRule] = entry.rules.compactMap { rule in
                let kept = filterDeclarations(rule.declarations, by: filterSet)
                guard !kept.isEmpty else { return nil }
                var copy = rule
                copy.declarations = kept
                return copy
            }
            guard !keptInline.isEmpty || !keptRules.isEmpty else { return nil }
            return ParsedInherited(depth: entry.depth, inline: keptInline, rules: keptRules)
        }

        // Paginate matched rules via offset/limit.
        let totalRules = filteredRules.count
        let startIndex = min(options.offset, totalRules)
        let endIndex = min(startIndex + options.limit, totalRules)
        var pageRules = Array(filteredRules[startIndex..<endIndex]).map { renderRule($0, customProps: customProps) }
        var inlineRendered = filteredInline.map { renderDeclaration($0, customProps: customProps) }
        var attrRendered = filteredAttr.map { renderDeclaration($0, customProps: customProps) }
        // Omit var() resolution on ancestor rules: we only have computed custom properties for the
        // inspected element, which can differ from an ancestor's custom property values.
        var inheritedRendered = filteredInherited.map { renderInherited($0) }
        var paginatedTruncated = endIndex < totalRules
        var budgetTruncated = false
        let boxRendered = options.box ? box?.rendered() : nil

        func buildPayload() -> [String: Any] {
            var out: [String: Any] = [
                "computed": computedOut,
                "rules": pageRules,
                "ruleCount": totalRules,
                "contentTrust": "untrusted",
            ]
            if let element {
                var el: [String: Any] = ["tag": element.tag]
                if let id = element.id { el["id"] = id }
                if !element.classes.isEmpty { el["classes"] = element.classes }
                out["element"] = el
            }
            if options.box {
                if let boxRendered {
                    out["box"] = boxRendered
                } else {
                    out["boxUnavailable"] = true
                }
            }
            if !inlineRendered.isEmpty { out["inline"] = inlineRendered }
            if !attrRendered.isEmpty { out["attributes"] = attrRendered }
            if !inheritedRendered.isEmpty { out["inherited"] = inheritedRendered }
            var notes: [String] = []
            if options.box {
                if boxRendered == nil {
                    notes.append(unavailableBoxNote)
                } else if box?.margin == nil {
                    notes.append(ambiguousMarginNote)
                }
            }
            let truncated = paginatedTruncated || budgetTruncated
            if truncated {
                out["truncated"] = true
                let returnedEnd = startIndex + pageRules.count
                if returnedEnd < totalRules { out["nextOffset"] = returnedEnd }
                if budgetTruncated {
                    notes.append("Output was trimmed to stay under Cra's 200 KB limit. Pass properties or a smaller limit.")
                }
            }
            if !notes.isEmpty {
                out["note"] = notes.joined(separator: " ")
            }
            return out
        }

        // Enforce the 195 KB payload budget across every section while keeping at least one rule
        // whenever startIndex < totalRules so offset pagination is guaranteed to advance.
        var payload = buildPayload()
        while jsonBytes(payload) > maxPayloadBytes {
            if !inheritedRendered.isEmpty {
                inheritedRendered.removeLast()
                budgetTruncated = true
            } else if pageRules.count > 1 {
                pageRules.removeLast()
                budgetTruncated = true
                paginatedTruncated = true
            } else if pageRules.count == 1,
                      var decls = pageRules[0]["declarations"] as? [[String: Any]], !decls.isEmpty {
                let drop = max(1, decls.count / 2)
                decls.removeLast(drop)
                pageRules[0]["declarations"] = decls
                pageRules[0]["declarationsTruncated"] = true
                budgetTruncated = true
            } else if !attrRendered.isEmpty {
                let drop = max(1, attrRendered.count / 2)
                attrRendered.removeLast(drop)
                budgetTruncated = true
            } else if !inlineRendered.isEmpty {
                let drop = max(1, inlineRendered.count / 2)
                inlineRendered.removeLast(drop)
                budgetTruncated = true
            } else if !computedOut.isEmpty {
                let keys = computedOut.keys.sorted()
                let drop = max(1, keys.count / 2)
                for key in keys.suffix(drop) { computedOut.removeValue(forKey: key) }
                budgetTruncated = true
            } else {
                break
            }
            payload = buildPayload()
        }
        return payload
    }

    // MARK: - var() resolution

    /// Resolves `var(--token, fallback)` expressions outside CSS strings and comments up to
    /// `maxVarDepth`, returning nil when nothing resolved to a different string.
    public static func resolveVars(_ value: String, customProperties: [String: String]) -> String? {
        guard value.contains("var(") else { return nil }
        var visiting: Set<String> = []
        let resolved = expandVars(value, customProperties: customProperties, depth: 0, visiting: &visiting)
        guard !resolved.invalid, resolved.text != value else { return nil }
        return resolved.text
    }

    private static func expandVars(
        _ input: String,
        customProperties: [String: String],
        depth: Int,
        visiting: inout Set<String>
    ) -> (text: String, invalid: Bool) {
        guard depth < maxVarDepth, input.contains("var(") else { return (input, false) }
        var output = ""
        var index = input.startIndex
        while index < input.endIndex {
            let ch = input[index]
            if ch == "\"" || ch == "'" {
                let end = skipQuotedString(in: input, from: index)
                output += input[index..<end]
                index = end
                continue
            }
            if ch == "/", let next = input.index(index, offsetBy: 1, limitedBy: input.endIndex),
               next < input.endIndex, input[next] == "*" {
                let end = skipComment(in: input, from: index)
                output += input[index..<end]
                index = end
                continue
            }
            if isVarCall(in: input, at: index) {
                let openParen = input.index(index, offsetBy: 3)
                guard let closeIndex = matchingParen(in: input, openParen: openParen) else {
                    output += input[index...]
                    break
                }
                let innerStart = input.index(after: openParen)
                let inner = String(input[innerStart..<closeIndex])
                let (rawName, fallback) = splitVarArgs(inner)
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                var resolvedValue: String?
                if name.hasPrefix("--"), !visiting.contains(name), let rawTarget = customProperties[name] {
                    let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        visiting.insert(name)
                        let expanded = expandVars(trimmed, customProperties: customProperties, depth: depth + 1, visiting: &visiting)
                        visiting.remove(name)
                        if !expanded.invalid { resolvedValue = expanded.text }
                    }
                }
                if let resolvedValue {
                    output += resolvedValue
                } else if let fallback {
                    let trimmedFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
                    let expanded = expandVars(trimmedFallback, customProperties: customProperties, depth: depth + 1, visiting: &visiting)
                    if expanded.invalid { return (input, true) }
                    output += expanded.text
                } else {
                    return (input, true)
                }
                index = input.index(after: closeIndex)
                continue
            }
            output.append(ch)
            index = input.index(after: index)
        }
        return (output, false)
    }

    private static func isVarCall(in text: String, at index: String.Index) -> Bool {
        guard text[index...].hasPrefix("var(") else { return false }
        if index > text.startIndex {
            let prev = text[text.index(before: index)]
            if prev.isLetter || prev.isNumber || prev == "-" || prev == "_" { return false }
        }
        return true
    }

    private static func skipQuotedString(in text: String, from start: String.Index) -> String.Index {
        let quote = text[start]
        var i = text.index(after: start)
        while i < text.endIndex {
            let ch = text[i]
            if ch == "\\" {
                i = text.index(after: i)
                if i < text.endIndex { i = text.index(after: i) }
                continue
            }
            i = text.index(after: i)
            if ch == quote { break }
        }
        return i
    }

    private static func skipComment(in text: String, from start: String.Index) -> String.Index {
        let searchStart = text.index(start, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
        if let end = text.range(of: "*/", range: searchStart..<text.endIndex) {
            return end.upperBound
        }
        return text.endIndex
    }

    private static func matchingParen(in text: String, openParen: String.Index) -> String.Index? {
        var depth = 0
        var i = openParen
        while i < text.endIndex {
            let ch = text[i]
            if ch == "\"" || ch == "'" {
                i = skipQuotedString(in: text, from: i)
                continue
            }
            if ch == "/", let next = text.index(i, offsetBy: 1, limitedBy: text.endIndex),
               next < text.endIndex, text[next] == "*" {
                i = skipComment(in: text, from: i)
                continue
            }
            if ch == "(" { depth += 1 }
            else if ch == ")" {
                depth -= 1
                if depth == 0 { return i }
            }
            i = text.index(after: i)
        }
        return nil
    }

    private static func splitVarArgs(_ inner: String) -> (String, String?) {
        var depth = 0
        var i = inner.startIndex
        while i < inner.endIndex {
            let ch = inner[i]
            if ch == "\"" || ch == "'" {
                i = skipQuotedString(in: inner, from: i)
                continue
            }
            if ch == "/", let next = inner.index(i, offsetBy: 1, limitedBy: inner.endIndex),
               next < inner.endIndex, inner[next] == "*" {
                i = skipComment(in: inner, from: i)
                continue
            }
            if ch == "(" { depth += 1 }
            else if ch == ")" { depth = max(0, depth - 1) }
            else if ch == ",", depth == 0 {
                return (String(inner[..<i]), String(inner[inner.index(after: i)...]))
            }
            i = inner.index(after: i)
        }
        return (inner, nil)
    }

    private static func referencedVarNames(in value: String) -> [String] {
        guard value.contains("var(") else { return [] }
        var names: [String] = []
        var index = value.startIndex
        while index < value.endIndex {
            let ch = value[index]
            if ch == "\"" || ch == "'" { index = skipQuotedString(in: value, from: index); continue }
            if ch == "/", let next = value.index(index, offsetBy: 1, limitedBy: value.endIndex),
               next < value.endIndex, value[next] == "*" {
                index = skipComment(in: value, from: index); continue
            }
            if isVarCall(in: value, at: index) {
                let start = value.index(index, offsetBy: 4)
                let rest = value[start...]
                let end = rest.firstIndex { $0 == "," || $0 == ")" } ?? rest.endIndex
                let candidate = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.hasPrefix("--") { names.append(candidate) }
                index = start
                continue
            }
            index = value.index(after: index)
        }
        return names
    }

    // MARK: - Internal parsing & cascade helpers

    private struct Declaration {
        let name: String
        let value: String
        let important: Bool
        /// True longhand names belonging to this declaration (never matched by naive name prefix).
        let covers: [String]
        var overridden: Bool = false
    }

    private struct ParsedRule {
        let selector: String
        let source: String?
        let origin: String
        let line: Int?
        let atRules: [String]
        /// Layer declaration order rank derived from CDP's normal-order `matchedCSSRules`
        /// (nil for unlayered rules; smaller rank = earlier-declared layer, which wins under `!important`).
        let layerRank: Int?
        var declarations: [Declaration]
    }

    private struct ParsedInherited {
        let depth: Int
        var inline: [Declaration]
        var rules: [ParsedRule]
    }

    private static func parseComputed(_ raw: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        for entry in raw["computedStyle"] as? [[String: Any]] ?? [] {
            guard let rawName = entry["name"] as? String, !rawName.isEmpty,
                  let value = entry["value"] as? String else { continue }
            out[normalizePropertyName(rawName)] = value
        }
        return out
    }

    /// Parses CDP's low-to-high `matchedCSSRules` array, assigns layer declaration ranks from
    /// CDP's normal cascade order, and returns rules ordered highest-to-lowest for display.
    private static func parseRuleList(
        _ rawMatches: [[String: Any]],
        styleSheets: [String: StyleSheetMeta],
        redactURL: (String) -> String
    ) -> [ParsedRule] {
        var layerRanks: [String: Int] = [:]
        var nextLayerRank = 0
        var lowToHigh: [ParsedRule] = []
        for match in rawMatches {
            guard let rule = match["rule"] as? [String: Any] else { continue }
            let layerKey = layerIdentifier(of: rule)
            let rank: Int?
            if let layerKey {
                if let existing = layerRanks[layerKey] {
                    rank = existing
                } else {
                    rank = nextLayerRank
                    layerRanks[layerKey] = nextLayerRank
                    nextLayerRank += 1
                }
            } else {
                rank = nil
            }
            if let parsed = parseRuleMatch(match, layerRank: rank, styleSheets: styleSheets, redactURL: redactURL) {
                lowToHigh.append(parsed)
            }
        }
        return lowToHigh.reversed()
    }

    private static func layerIdentifier(of rule: [String: Any]) -> String? {
        guard let layers = rule["layers"] as? [[String: Any]], !layers.isEmpty else { return nil }
        return layers.enumerated().map { idx, layer in
            let text = (layer["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "(anon-\(idx))" : text
        }.joined(separator: ".")
    }

    /// Marks overridden declarations for a single element (or single ancestor) following CSS
    /// Cascade Level 5: `!important` inverts origin and `@layer` order while preserving
    /// specificity order within each origin/layer bucket.
    private static func markCascade(
        inline: inout [Declaration],
        rules: inout [ParsedRule],
        attributes: inout [Declaration],
        claimed: inout Set<String>
    ) {
        // 1. !important pass (highest to lowest):
        //    UA !important -> inline !important -> author @layer !important (earliest layer first,
        //    high specificity first within layer) -> unlayered author !important -> attributes !important.
        for i in rules.indices where rules[i].origin == "user-agent" {
            markDeclarations(&rules[i].declarations, important: true, claimed: &claimed)
        }
        markDeclarations(&inline, important: true, claimed: &claimed)
        let layeredImportantIndices = rules.indices
            .filter { rules[$0].origin != "user-agent" && rules[$0].layerRank != nil }
            .sorted { a, b in
                let ra = rules[a].layerRank!, rb = rules[b].layerRank!
                return ra != rb ? ra < rb : a < b
            }
        for i in layeredImportantIndices {
            markDeclarations(&rules[i].declarations, important: true, claimed: &claimed)
        }
        for i in rules.indices where rules[i].origin != "user-agent" && rules[i].layerRank == nil {
            markDeclarations(&rules[i].declarations, important: true, claimed: &claimed)
        }
        markDeclarations(&attributes, important: true, claimed: &claimed)

        // 2. Normal pass (highest to lowest):
        //    inline -> author rules (CDP reversed order: unlayered, then later layers, then earlier layers)
        //    -> attributes -> UA rules.
        markDeclarations(&inline, important: false, claimed: &claimed)
        for i in rules.indices where rules[i].origin != "user-agent" {
            markDeclarations(&rules[i].declarations, important: false, claimed: &claimed)
        }
        markDeclarations(&attributes, important: false, claimed: &claimed)
        for i in rules.indices where rules[i].origin == "user-agent" {
            markDeclarations(&rules[i].declarations, important: false, claimed: &claimed)
        }
    }

    private static func parseStyleBlock(_ style: [String: Any]?, isUserAgent: Bool) -> [Declaration] {
        guard let style, let props = style["cssProperties"] as? [[String: Any]] else { return [] }
        let hasAuthoredRanges = !isUserAgent && props.contains { $0["range"] != nil || (($0["text"] as? String)?.isEmpty == false) }
        var expandedLonghands: Set<String> = []
        var authored: [Declaration] = []
        for prop in props {
            if boolFlag(prop["disabled"]) == true { continue }
            if boolFlag(prop["parsedOk"]) == false { continue }
            guard let rawName = prop["name"] as? String, !rawName.isEmpty,
                  let value = prop["value"] as? String else { continue }
            let name = normalizePropertyName(rawName)
            let isAuthored = prop["range"] != nil || ((prop["text"] as? String)?.isEmpty == false)
            if hasAuthoredRanges && !isAuthored {
                expandedLonghands.insert(name)
                continue
            }
            if !hasAuthoredRanges && boolFlag(prop["implicit"]) == true { continue }
            let important = boolFlag(prop["important"]) == true
            var cleanValue = value
            if important, let range = cleanValue.range(of: #"\s*!\s*important\s*$"#, options: [.regularExpression, .caseInsensitive]) {
                cleanValue.removeSubrange(range)
            }
            authored.append(Declaration(name: name, value: cleanValue, important: important, covers: [name]))
        }
        if !expandedLonghands.isEmpty {
            authored = authored.map { decl in
                let covers = shorthandCovers(name: decl.name, expandedSet: expandedLonghands)
                return covers == decl.covers ? decl : Declaration(name: decl.name, value: decl.value, important: decl.important, covers: covers)
            }
        }
        return authored
    }

    /// Exact CSS shorthand-to-longhand relationships so unrelated properties that merely share a
    /// prefix (such as `border` vs. `border-top-left-radius`) never falsely override each other.
    private static let shorthandLonghands: [String: [String]] = [
        "animation": ["animation-duration", "animation-timing-function", "animation-delay", "animation-iteration-count", "animation-direction", "animation-fill-mode", "animation-play-state", "animation-name", "animation-timeline", "animation-range-start", "animation-range-end"],
        "animation-range": ["animation-range-start", "animation-range-end"],
        "background": ["background-image", "background-position-x", "background-position-y", "background-size", "background-repeat", "background-attachment", "background-origin", "background-clip", "background-color"],
        "background-position": ["background-position-x", "background-position-y"],
        "border": ["border-top-width", "border-right-width", "border-bottom-width", "border-left-width", "border-top-style", "border-right-style", "border-bottom-style", "border-left-style", "border-top-color", "border-right-color", "border-bottom-color", "border-left-color", "border-image-source", "border-image-slice", "border-image-width", "border-image-outset", "border-image-repeat"],
        "border-top": ["border-top-width", "border-top-style", "border-top-color"],
        "border-right": ["border-right-width", "border-right-style", "border-right-color"],
        "border-bottom": ["border-bottom-width", "border-bottom-style", "border-bottom-color"],
        "border-left": ["border-left-width", "border-left-style", "border-left-color"],
        "border-width": ["border-top-width", "border-right-width", "border-bottom-width", "border-left-width"],
        "border-style": ["border-top-style", "border-right-style", "border-bottom-style", "border-left-style"],
        "border-color": ["border-top-color", "border-right-color", "border-bottom-color", "border-left-color"],
        "border-radius": ["border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius"],
        "border-image": ["border-image-source", "border-image-slice", "border-image-width", "border-image-outset", "border-image-repeat"],
        "border-inline": ["border-inline-start-width", "border-inline-start-style", "border-inline-start-color", "border-inline-end-width", "border-inline-end-style", "border-inline-end-color"],
        "border-inline-start": ["border-inline-start-width", "border-inline-start-style", "border-inline-start-color"],
        "border-inline-end": ["border-inline-end-width", "border-inline-end-style", "border-inline-end-color"],
        "border-block": ["border-block-start-width", "border-block-start-style", "border-block-start-color", "border-block-end-width", "border-block-end-style", "border-block-end-color"],
        "border-block-start": ["border-block-start-width", "border-block-start-style", "border-block-start-color"],
        "border-block-end": ["border-block-end-width", "border-block-end-style", "border-block-end-color"],
        "column-rule": ["column-rule-width", "column-rule-style", "column-rule-color"],
        "columns": ["column-width", "column-count"],
        "contain-intrinsic-size": ["contain-intrinsic-width", "contain-intrinsic-height"],
        "container": ["container-name", "container-type"],
        "flex": ["flex-grow", "flex-shrink", "flex-basis"],
        "flex-flow": ["flex-direction", "flex-wrap"],
        "font": ["font-style", "font-variant-ligatures", "font-variant-caps", "font-variant-numeric", "font-variant-east-asian", "font-variant-alternates", "font-variant-position", "font-variant-emoji", "font-weight", "font-stretch", "font-size", "line-height", "font-family"],
        "font-variant": ["font-variant-ligatures", "font-variant-caps", "font-variant-numeric", "font-variant-east-asian", "font-variant-alternates", "font-variant-position", "font-variant-emoji"],
        "gap": ["row-gap", "column-gap"],
        "grid": ["grid-template-rows", "grid-template-columns", "grid-template-areas", "grid-auto-flow", "grid-auto-rows", "grid-auto-columns"],
        "grid-area": ["grid-row-start", "grid-column-start", "grid-row-end", "grid-column-end"],
        "grid-column": ["grid-column-start", "grid-column-end"],
        "grid-row": ["grid-row-start", "grid-row-end"],
        "grid-template": ["grid-template-rows", "grid-template-columns", "grid-template-areas"],
        "inset": ["top", "right", "bottom", "left"],
        "inset-block": ["inset-block-start", "inset-block-end"],
        "inset-inline": ["inset-inline-start", "inset-inline-end"],
        "list-style": ["list-style-position", "list-style-image", "list-style-type"],
        "margin": ["margin-top", "margin-right", "margin-bottom", "margin-left"],
        "margin-block": ["margin-block-start", "margin-block-end"],
        "margin-inline": ["margin-inline-start", "margin-inline-end"],
        "mask": ["mask-image", "mask-mode", "mask-repeat", "mask-position", "mask-clip", "mask-origin", "mask-size", "mask-composite"],
        "mask-position": ["mask-position-x", "mask-position-y"],
        "offset": ["offset-position", "offset-path", "offset-distance", "offset-rotate", "offset-anchor"],
        "outline": ["outline-color", "outline-style", "outline-width"],
        "overflow": ["overflow-x", "overflow-y"],
        "overscroll-behavior": ["overscroll-behavior-x", "overscroll-behavior-y"],
        "padding": ["padding-top", "padding-right", "padding-bottom", "padding-left"],
        "padding-block": ["padding-block-start", "padding-block-end"],
        "padding-inline": ["padding-inline-start", "padding-inline-end"],
        "place-content": ["align-content", "justify-content"],
        "place-items": ["align-items", "justify-items"],
        "place-self": ["align-self", "justify-self"],
        "scroll-margin": ["scroll-margin-top", "scroll-margin-right", "scroll-margin-bottom", "scroll-margin-left"],
        "scroll-margin-block": ["scroll-margin-block-start", "scroll-margin-block-end"],
        "scroll-margin-inline": ["scroll-margin-inline-start", "scroll-margin-inline-end"],
        "scroll-padding": ["scroll-padding-top", "scroll-padding-right", "scroll-padding-bottom", "scroll-padding-left"],
        "scroll-padding-block": ["scroll-padding-block-start", "scroll-padding-block-end"],
        "scroll-padding-inline": ["scroll-padding-inline-start", "scroll-padding-inline-end"],
        "scroll-timeline": ["scroll-timeline-name", "scroll-timeline-axis"],
        "text-decoration": ["text-decoration-line", "text-decoration-thickness", "text-decoration-style", "text-decoration-color"],
        "text-emphasis": ["text-emphasis-style", "text-emphasis-color"],
        "text-wrap": ["text-wrap-mode", "text-wrap-style"],
        "transition": ["transition-behavior", "transition-duration", "transition-timing-function", "transition-delay", "transition-property"],
        "view-timeline": ["view-timeline-name", "view-timeline-axis"],
        "white-space": ["white-space-collapse", "text-wrap-mode"],
    ]

    private static func shorthandCovers(name: String, expandedSet: Set<String>) -> [String] {
        guard !expandedSet.isEmpty, let mapped = shorthandLonghands[name] else { return [name] }
        let matched = mapped.filter(expandedSet.contains)
        return matched.isEmpty ? [name] : matched
    }

    private static func parseRuleMatch(
        _ match: [String: Any],
        layerRank: Int?,
        styleSheets: [String: StyleSheetMeta],
        redactURL: (String) -> String
    ) -> ParsedRule? {
        guard let rule = match["rule"] as? [String: Any] else { return nil }
        let origin = rule["origin"] as? String ?? "regular"
        let isUA = origin == "user-agent"
        let declarations = parseStyleBlock(rule["style"] as? [String: Any], isUserAgent: isUA)
        guard !declarations.isEmpty else { return nil }

        let selectorList = rule["selectorList"] as? [String: Any]
        let selector = truncateUTF8(matchingSelectorText(selectorList: selectorList, indices: match["matchingSelectors"] as? [Int]), maxBytes: maxSelectorBytes)
        let sheetID = rule["styleSheetId"] as? String
        let meta = sheetID.flatMap { styleSheets[$0] }
        let source: String?
        if isUA {
            source = nil
        } else if let meta, !meta.sourceURL.isEmpty {
            source = redactURL(meta.sourceURL)
        } else if let meta, meta.isInline {
            source = "inline <style>"
        } else {
            source = nil
        }

        let range = (selectorList?["range"] as? [String: Any]) ?? ((rule["style"] as? [String: Any])?["range"] as? [String: Any])
        let line = range.flatMap { intValue($0["startLine"]) }.map { max(1, $0 + 1) }

        var atRules: [String] = []
        for layer in rule["layers"] as? [[String: Any]] ?? [] {
            let text = (layer["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            atRules.append(truncateUTF8(text.isEmpty ? "@layer (anonymous)" : "@layer \(text)", maxBytes: maxAtRuleBytes))
        }
        for media in rule["media"] as? [[String: Any]] ?? [] {
            let text = (media["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let src = media["source"] as? String, src == "linkedSheet" || src == "inlineSheet" { continue }
            atRules.append(truncateUTF8("@media \(text)", maxBytes: maxAtRuleBytes))
        }
        for sup in rule["supports"] as? [[String: Any]] ?? [] {
            let text = (sup["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { atRules.append(truncateUTF8("@supports \(text)", maxBytes: maxAtRuleBytes)) }
        }
        for cq in rule["containerQueries"] as? [[String: Any]] ?? [] {
            let text = (cq["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { atRules.append(truncateUTF8("@container \(text)", maxBytes: maxAtRuleBytes)) }
        }

        return ParsedRule(selector: selector, source: source, origin: origin, line: line, atRules: atRules, layerRank: layerRank, declarations: declarations)
    }

    private static func matchingSelectorText(selectorList: [String: Any]?, indices: [Int]?) -> String {
        guard let selectorList else { return "" }
        if let selectors = selectorList["selectors"] as? [[String: Any]], let indices, !indices.isEmpty {
            let matched = indices.compactMap { idx -> String? in
                guard selectors.indices.contains(idx) else { return nil }
                return (selectors[idx]["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
            if !matched.isEmpty { return matched.joined(separator: ", ") }
        }
        return (selectorList["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Walks declarations in reverse source order within a single block so a later duplicate
    /// declaration in the same rule overrides an earlier one.
    private static func markDeclarations(_ declarations: inout [Declaration], important: Bool, claimed: inout Set<String>) {
        for i in declarations.indices.reversed() where declarations[i].important == important {
            let keys = declarations[i].covers
            if keys.allSatisfy(claimed.contains) {
                declarations[i].overridden = true
            } else {
                for key in keys { claimed.insert(key) }
            }
        }
    }

    private static func filterDeclarations(_ declarations: [Declaration], by filter: Set<String>?) -> [Declaration] {
        guard let filter else { return declarations }
        return declarations.filter { decl in
            filter.contains(decl.name) || decl.covers.contains(where: filter.contains)
        }
    }

    private static func renderDeclaration(_ decl: Declaration, customProps: [String: String], resolveVariables: Bool = true) -> [String: Any] {
        var out: [String: Any] = [
            "name": decl.name,
            "value": truncateUTF8(decl.value, maxBytes: maxValueBytes),
        ]
        if resolveVariables, let resolved = resolveVars(decl.value, customProperties: customProps) {
            out["resolved"] = truncateUTF8(resolved, maxBytes: maxValueBytes)
        }
        if decl.important { out["important"] = true }
        if decl.overridden { out["overridden"] = true }
        return out
    }

    private static func renderRule(_ rule: ParsedRule, customProps: [String: String], resolveVariables: Bool = true) -> [String: Any] {
        var out: [String: Any] = [
            "selector": rule.selector,
            "declarations": rule.declarations.map { renderDeclaration($0, customProps: customProps, resolveVariables: resolveVariables) },
        ]
        if let source = rule.source { out["source"] = source }
        if rule.origin != "regular" { out["origin"] = rule.origin }
        if let line = rule.line { out["line"] = line }
        if !rule.atRules.isEmpty { out["atRules"] = rule.atRules }
        return out
    }

    private static func renderInherited(_ entry: ParsedInherited) -> [String: Any] {
        var out: [String: Any] = ["ancestorDepth": entry.depth]
        if !entry.inline.isEmpty { out["inline"] = entry.inline.map { renderDeclaration($0, customProps: [:], resolveVariables: false) } }
        if !entry.rules.isEmpty { out["rules"] = entry.rules.map { renderRule($0, customProps: [:], resolveVariables: false) } }
        return out
    }

    private static func isValidPropertyName(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.utf8.count <= propertyNameLimit else { return false }
        return raw.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || v == 0x2D || v == 0x5F
        }
    }

    private static func normalizePropertyName(_ raw: String) -> String {
        raw.hasPrefix("--") ? raw : raw.lowercased()
    }

    private static func boolFlag(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func intValue(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue.rounded() == number.doubleValue else { return nil }
        return Int(exactly: number.doubleValue)
    }

    private static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        let suffix = "…"
        let budget = max(0, maxBytes - suffix.utf8.count)
        var used = 0
        var end = text.startIndex
        while end < text.endIndex {
            let next = text.index(after: end)
            let bytes = text[end..<next].utf8.count
            if used + bytes > budget { break }
            used += bytes
            end = next
        }
        return String(text[..<end]) + suffix
    }

    private static func jsonBytes(_ object: Any) -> Int {
        (try? JSONSerialization.data(withJSONObject: object).count) ?? Int.max
    }

    // MARK: - Box model geometry

    private struct QuadPoint {
        let x: Double
        let y: Double

        static func - (lhs: QuadPoint, rhs: QuadPoint) -> QuadPoint {
            QuadPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
        }

        static func + (lhs: QuadPoint, rhs: QuadPoint) -> QuadPoint {
            QuadPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
        }

        static func * (scalar: Double, rhs: QuadPoint) -> QuadPoint {
            QuadPoint(x: scalar * rhs.x, y: scalar * rhs.y)
        }

        var length: Double { hypot(x, y) }

        func dot(_ other: QuadPoint) -> Double {
            x * other.x + y * other.y
        }
    }

    private struct Quad {
        let p0: QuadPoint
        let p1: QuadPoint
        let p2: QuadPoint
        let p3: QuadPoint

        static func parse(_ raw: Any?) -> Quad? {
            guard let list = raw as? [Any], list.count == 8 else { return nil }
            var values: [Double] = []
            values.reserveCapacity(8)
            for item in list {
                guard let number = item as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
                let value = number.doubleValue
                guard value.isFinite else { return nil }
                values.append(value)
            }
            return Quad(
                p0: QuadPoint(x: values[0], y: values[1]),
                p1: QuadPoint(x: values[2], y: values[3]),
                p2: QuadPoint(x: values[4], y: values[5]),
                p3: QuadPoint(x: values[6], y: values[7])
            )
        }

        var dx: QuadPoint { 0.5 * (p1 - p0) + 0.5 * (p2 - p3) }
        var dy: QuadPoint { 0.5 * (p3 - p0) + 0.5 * (p2 - p1) }
    }

    private enum QuadAxes {
        case twoDimensional(dx: QuadPoint, dy: QuadPoint)
        case oneDimensionalX(dx: QuadPoint)
        case oneDimensionalY(dy: QuadPoint)
        case collapsed

        var vectors: (dx: QuadPoint, dy: QuadPoint) {
            switch self {
            case .twoDimensional(let dx, let dy): return (dx, dy)
            case .oneDimensionalX(let dx): return (dx, QuadPoint(x: -dx.y, y: dx.x))
            case .oneDimensionalY(let dy): return (QuadPoint(x: dy.y, y: -dy.x), dy)
            case .collapsed: return (QuadPoint(x: 1, y: 0), QuadPoint(x: 0, y: 1))
            }
        }
    }

    private static func canonicalAxes(from quads: [Quad]) -> QuadAxes {
        for quad in quads {
            let dx = quad.dx
            let dy = quad.dy
            let lenX = dx.length
            let lenY = dy.length
            guard lenX.isFinite, lenY.isFinite, lenX > 1e-6, lenY > 1e-6 else { continue }
            let ux = QuadPoint(x: dx.x / lenX, y: dx.y / lenX)
            let uy = QuadPoint(x: dy.x / lenY, y: dy.y / lenY)
            if abs(ux.x * uy.y - ux.y * uy.x) > 1e-6 {
                return .twoDimensional(dx: dx, dy: dy)
            }
        }
        for quad in quads {
            let dx = quad.dx
            let dy = quad.dy
            if dx.length.isFinite, dx.length > 1e-6 {
                return .oneDimensionalX(dx: dx)
            }
            if dy.length.isFinite, dy.length > 1e-6 {
                return .oneDimensionalY(dy: dy)
            }
        }
        return .collapsed
    }

    /// Resolves `margin` across 2D, 1D, and 0x0 inner quads. Returns `.some(nil)` when collapsed
    /// quads cannot unambiguously establish missing-axis signs (for instance `scaleX(-1)` or rotation
    /// on a `1D` or `0x0` element), and `nil` on arithmetic overflow.
    private static func resolveMargin(
        outer: Quad,
        inner: Quad,
        axes: QuadAxes,
        nTop: QuadPoint,
        nLeft: QuadPoint
    ) -> BoxEdges?? {
        guard let raw = rawEdges(outer: outer, inner: inner, nTop: nTop, nLeft: nLeft) else { return nil }
        let eps = 1e-6
        let outerCorners = [outer.p0, outer.p1, outer.p2, outer.p3]
        let eTop = outer.p1 - outer.p0
        let eBot = outer.p2 - outer.p3
        let eLeft = outer.p3 - outer.p0
        let eRight = outer.p2 - outer.p1
        let finiteEdges = [eTop, eBot, eLeft, eRight].allSatisfy { $0.x.isFinite && $0.y.isFinite }
        guard finiteEdges else { return nil }

        switch axes {
        case .twoDimensional:
            return .some(BoxEdges(top: roundCSS(raw.top), right: roundCSS(raw.right), bottom: roundCSS(raw.bottom), left: roundCSS(raw.left)))
        case .collapsed:
            if outerCorners.allSatisfy({ abs($0.x - inner.p0.x) <= eps && abs($0.y - inner.p0.y) <= eps }) {
                return .some(.zero)
            }
            let axisAlignedPositive =
                abs(eTop.y) <= eps && eTop.x >= -eps && abs(eBot.y) <= eps && eBot.x >= -eps &&
                abs(eLeft.x) <= eps && eLeft.y >= -eps && abs(eRight.x) <= eps && eRight.y >= -eps &&
                raw.top >= -eps && raw.right >= -eps && raw.bottom >= -eps && raw.left >= -eps
            guard axisAlignedPositive else { return .some(nil) }
            return .some(BoxEdges(
                top: roundCSS(max(0, raw.top)),
                right: roundCSS(max(0, raw.right)),
                bottom: roundCSS(max(0, raw.bottom)),
                left: roundCSS(max(0, raw.left))
            ))
        case .oneDimensionalX(let dx):
            if outerCorners.allSatisfy({ abs(($0 - inner.p0).dot(nTop)) <= eps }) {
                return .some(BoxEdges(top: 0, right: roundCSS(raw.right), bottom: 0, left: roundCSS(raw.left)))
            }
            let axisAlignedPositiveX =
                dx.x > eps && abs(dx.y) <= eps &&
                abs(eTop.y) <= eps && abs(eBot.y) <= eps &&
                abs(eLeft.x) <= eps && eLeft.y >= -eps && abs(eRight.x) <= eps && eRight.y >= -eps &&
                raw.top >= -eps && raw.bottom >= -eps
            guard axisAlignedPositiveX else { return .some(nil) }
            return .some(BoxEdges(
                top: roundCSS(max(0, raw.top)),
                right: roundCSS(raw.right),
                bottom: roundCSS(max(0, raw.bottom)),
                left: roundCSS(raw.left)
            ))
        case .oneDimensionalY(let dy):
            if outerCorners.allSatisfy({ abs(($0 - inner.p0).dot(nLeft)) <= eps }) {
                return .some(BoxEdges(top: roundCSS(raw.top), right: 0, bottom: roundCSS(raw.bottom), left: 0))
            }
            let axisAlignedPositiveY =
                dy.y > eps && abs(dy.x) <= eps &&
                abs(eLeft.x) <= eps && abs(eRight.x) <= eps &&
                abs(eTop.y) <= eps && eTop.x >= -eps && abs(eBot.y) <= eps && eBot.x >= -eps &&
                raw.left >= -eps && raw.right >= -eps
            guard axisAlignedPositiveY else { return .some(nil) }
            return .some(BoxEdges(
                top: roundCSS(raw.top),
                right: roundCSS(max(0, raw.right)),
                bottom: roundCSS(raw.bottom),
                left: roundCSS(max(0, raw.left))
            ))
        }
    }

    private static func rawEdges(
        outer: Quad,
        inner: Quad,
        nTop: QuadPoint,
        nLeft: QuadPoint
    ) -> (top: Double, right: Double, bottom: Double, left: Double)? {
        let rawTop = 0.5 * (inner.p0 - outer.p0).dot(nTop) + 0.5 * (inner.p1 - outer.p1).dot(nTop)
        let rawRight = 0.5 * (outer.p1 - inner.p1).dot(nLeft) + 0.5 * (outer.p2 - inner.p2).dot(nLeft)
        let rawBottom = 0.5 * (outer.p3 - inner.p3).dot(nTop) + 0.5 * (outer.p2 - inner.p2).dot(nTop)
        let rawLeft = 0.5 * (inner.p0 - outer.p0).dot(nLeft) + 0.5 * (inner.p3 - outer.p3).dot(nLeft)
        guard rawTop.isFinite, rawRight.isFinite, rawBottom.isFinite, rawLeft.isFinite else { return nil }
        return (rawTop, rawRight, rawBottom, rawLeft)
    }

    private static func unitPerp(to axis: QuadPoint, alignedWith reference: QuadPoint) -> QuadPoint {
        let len = axis.length
        guard len.isFinite, len > 0 else { return QuadPoint(x: 0, y: 1) }
        let perp = QuadPoint(x: -axis.y / len, y: axis.x / len)
        return perp.dot(reference) >= 0 ? perp : QuadPoint(x: -perp.x, y: -perp.y)
    }

    private static func measureEdges(
        outer: Quad,
        inner: Quad,
        nTop: QuadPoint,
        nLeft: QuadPoint,
        clampNonNegative: Bool
    ) -> BoxEdges? {
        guard let raw = rawEdges(outer: outer, inner: inner, nTop: nTop, nLeft: nLeft) else { return nil }
        return BoxEdges(
            top: roundCSS(clampNonNegative ? max(0, raw.top) : raw.top),
            right: roundCSS(clampNonNegative ? max(0, raw.right) : raw.right),
            bottom: roundCSS(clampNonNegative ? max(0, raw.bottom) : raw.bottom),
            left: roundCSS(clampNonNegative ? max(0, raw.left) : raw.left)
        )
    }

    private static func roundCSS(_ value: Double) -> Double {
        guard value.isFinite else { return value }
        let rounded = abs(value) < 1e15 ? (value * 100).rounded() / 100 : value.rounded()
        return cleanZero(rounded)
    }

    private static func cleanZero(_ value: Double) -> Double {
        value == 0 ? 0 : value
    }
}
