import Foundation

/// Where Max features run on this Mac: Apple's on-device FoundationModels (default) or a local
/// loopback OpenAI/Anthropic-compatible HTTP server so nothing leaves the Mac.
public enum MaxModelProvider: String, Codable, Equatable, Sendable, CaseIterable {
    case appleIntelligence
    case localEndpoint

    public var title: String {
        switch self {
        case .appleIntelligence: return "Apple Intelligence"
        case .localEndpoint: return "Local Endpoint"
        }
    }
}

/// Wire protocol spoken by a custom local Max endpoint.
public enum MaxEndpointFormat: String, Codable, Equatable, Sendable, CaseIterable {
    case openAICompatible
    case anthropicCompatible

    public var title: String {
        switch self {
        case .openAICompatible: return "OpenAI-compatible"
        case .anthropicCompatible: return "Anthropic-compatible"
        }
    }
}

/// Persisted configuration for a custom local Max endpoint (no secrets; the optional API key lives
/// separately in an owner-only 0600 file).
public struct MaxLocalEndpointConfig: Codable, Equatable, Sendable {
    public var format: MaxEndpointFormat
    public var baseURL: String
    public var model: String

    public init(format: MaxEndpointFormat = .openAICompatible, baseURL: String = "", model: String = "") {
        self.format = format
        self.baseURL = baseURL
        self.model = model
    }

    private enum CodingKeys: String, CodingKey {
        case format, baseURL, model
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = (try? c.decodeIfPresent(MaxEndpointFormat.self, forKey: .format)) ?? .openAICompatible
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
    }
}

public enum MaxEndpointValidationError: Equatable, Sendable, Error {
    case emptyBaseURL
    case invalidURL
    case unsupportedScheme
    case embeddedCredentials
    case unexpectedQueryOrFragment
    case nonLoopbackHost
    case emptyModel

    public var message: String {
        switch self {
        case .emptyBaseURL:
            return "Enter a local Base URL such as http://127.0.0.1:11434/v1."
        case .invalidURL:
            return "Enter a valid http:// or https:// Base URL."
        case .unsupportedScheme:
            return "Base URL must use http:// or https://."
        case .embeddedCredentials:
            return "Base URL cannot include a username or password."
        case .unexpectedQueryOrFragment:
            return "Base URL cannot include a query string or fragment."
        case .nonLoopbackHost:
            return "Only loopback addresses (localhost, 127.0.0.1, or [::1]) are allowed so nothing leaves this Mac."
        case .emptyModel:
            return "Enter a model name."
        }
    }
}

public struct ValidatedMaxEndpoint: Equatable, Sendable {
    public let format: MaxEndpointFormat
    public let baseURL: URL
    public let completionURL: URL
    public let model: String

    public init(format: MaxEndpointFormat, baseURL: URL, completionURL: URL, model: String) {
        self.format = format
        self.baseURL = baseURL
        self.completionURL = completionURL
        self.model = model
    }
}

/// Validates and resolves custom local Max endpoints. Only loopback hosts (`localhost`,
/// `127.0.0.1`, `[::1]`) are permitted to uphold Cra's nothing-leaves-the-Mac boundary.
public enum MaxLocalEndpoint {
    public static func isLoopbackHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "localhost" || normalized == "127.0.0.1" || normalized == "::1" || normalized == "[::1]"
    }

    public static func validate(_ config: MaxLocalEndpointConfig) -> Result<ValidatedMaxEndpoint, MaxEndpointValidationError> {
        var rawURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawURL.isEmpty else { return .failure(.emptyBaseURL) }
        while rawURL.hasSuffix("/") { rawURL.removeLast() }
        guard let components = URLComponents(string: rawURL),
              let scheme = components.scheme?.lowercased() else {
            return .failure(.invalidURL)
        }
        guard scheme == "http" || scheme == "https" else {
            return .failure(.unsupportedScheme)
        }
        guard components.user == nil, components.password == nil else {
            return .failure(.embeddedCredentials)
        }
        guard components.query == nil, components.fragment == nil else {
            return .failure(.unexpectedQueryOrFragment)
        }
        if let port = components.port, port <= 0 || port > 65_535 {
            return .failure(.invalidURL)
        }
        guard let host = components.host, !host.isEmpty else {
            return .failure(.invalidURL)
        }
        guard isLoopbackHost(host) else {
            return .failure(.nonLoopbackHost)
        }
        var baseComponents = components
        var path = baseComponents.path
        while path.hasSuffix("/") { path.removeLast() }
        baseComponents.path = path
        guard let baseURL = baseComponents.url else {
            return .failure(.invalidURL)
        }
        let completionURL = resolveCompletionURL(components: baseComponents, format: config.format)
        guard let resolvedHost = completionURL.host, isLoopbackHost(resolvedHost) else {
            return .failure(.nonLoopbackHost)
        }
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            return .failure(.emptyModel)
        }
        return .success(ValidatedMaxEndpoint(format: config.format, baseURL: baseURL, completionURL: completionURL, model: model))
    }

    static func resolveCompletionURL(components: URLComponents, format: MaxEndpointFormat) -> URL {
        var next = components
        var path = next.path
        while path.hasSuffix("/") { path.removeLast() }
        switch format {
        case .openAICompatible:
            if path.hasSuffix("/chat/completions") {
                next.path = path
            } else if path.isEmpty {
                next.path = "/v1/chat/completions"
            } else {
                next.path = path + "/chat/completions"
            }
        case .anthropicCompatible:
            if path.hasSuffix("/messages") {
                next.path = path
            } else if path.hasSuffix("/v1") {
                next.path = path + "/messages"
            } else if path.isEmpty {
                next.path = "/v1/messages"
            } else {
                next.path = path + "/v1/messages"
            }
        }
        return next.url!
    }
}

public struct MaxLocalChatTurn: Equatable, Sendable {
    public let user: String
    public let assistant: String

    public init(user: String, assistant: String) {
        self.user = user
        self.assistant = assistant
    }
}

/// Process-wide active Max provider configuration, synchronized from SidebarStore and 0600 credentials.
public final class MaxLocalEndpointRegistry: @unchecked Sendable {
    public static let shared = MaxLocalEndpointRegistry()

    private let lock = NSLock()
    private var _provider: MaxModelProvider = .appleIntelligence
    private var _config = MaxLocalEndpointConfig()
    private var _apiKey = ""
    private var _validated: ValidatedMaxEndpoint?

    public init() {}

    public var provider: MaxModelProvider {
        lock.withLock { _provider }
    }

    public var config: MaxLocalEndpointConfig {
        lock.withLock { _config }
    }

    public var activeEndpoint: (endpoint: ValidatedMaxEndpoint, apiKey: String)? {
        lock.withLock {
            guard _provider == .localEndpoint, let validated = _validated else { return nil }
            return (validated, _apiKey)
        }
    }

    public var validationError: MaxEndpointValidationError? {
        lock.withLock {
            guard _provider == .localEndpoint else { return nil }
            if case .failure(let error) = MaxLocalEndpoint.validate(_config) { return error }
            return nil
        }
    }

    public func configure(provider: MaxModelProvider, endpoint: MaxLocalEndpointConfig, apiKey: String) {
        let validated: ValidatedMaxEndpoint?
        if provider == .localEndpoint, case .success(let ok) = MaxLocalEndpoint.validate(endpoint) {
            validated = ok
        } else {
            validated = nil
        }
        lock.withLock {
            _provider = provider
            _config = endpoint
            _apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            _validated = validated
        }
    }

    public func reset() {
        configure(provider: .appleIntelligence, endpoint: MaxLocalEndpointConfig(), apiKey: "")
    }
}

public enum MaxLocalJSON {
    public struct TidyAssignmentPayload: Decodable, Equatable, Sendable {
        public let tab: Int
        public let group: String

        private enum CodingKeys: String, CodingKey { case tab, group }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let intVal = try? c.decode(Int.self, forKey: .tab) {
                tab = intVal
            } else if let strVal = try? c.decode(String.self, forKey: .tab),
                      let parsed = Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) {
                tab = parsed
            } else {
                throw DecodingError.typeMismatch(Int.self, .init(codingPath: c.codingPath, debugDescription: "Expected tab integer"))
            }
            group = try c.decode(String.self, forKey: .group)
        }

        public init(tab: Int, group: String) {
            self.tab = tab
            self.group = group
        }
    }

    public struct TidyTabsPayload: Decodable, Equatable, Sendable {
        public let assignments: [TidyAssignmentPayload]
    }

    public struct TidyTitlePayload: Decodable, Equatable, Sendable {
        public let filtered: String
        public let rewritten: String

        public init(filtered: String, rewritten: String) {
            self.filtered = filtered
            self.rewritten = rewritten
        }
    }

    public struct TidyDownloadPayload: Decodable, Equatable, Sendable {
        public let newName: String
    }

    public struct AskOnPageAnswerPayload: Equatable, Sendable {
        public let excerpts: [String]
        public let answer: String
        public let keyAnswer: String?

        public init(excerpts: [String], answer: String, keyAnswer: String? = nil) {
            self.excerpts = excerpts
            self.answer = answer
            self.keyAnswer = keyAnswer
        }
    }

    public struct AskOnPageSummaryPayload: Equatable, Sendable {
        public let points: [String]

        public init(points: [String]) {
            self.points = points
        }
    }

    public struct LinkSummaryDetailPayload: Equatable, Sendable {
        public let label: String
        public let icon: String
        public let info: String

        public init(label: String, icon: String, info: String) {
            self.label = label
            self.icon = icon
            self.info = info
        }
    }

    public struct LinkSummaryPayload: Equatable, Sendable {
        public let blocked: Bool
        public let userQuestion: String?
        public let quickSummary: String?
        public let details: [LinkSummaryDetailPayload]

        public init(blocked: Bool, userQuestion: String? = nil, quickSummary: String? = nil, details: [LinkSummaryDetailPayload] = []) {
            self.blocked = blocked
            self.userQuestion = userQuestion
            self.quickSummary = quickSummary
            self.details = details
        }
    }

    public struct InstantLinksSearchPayload: Decodable, Equatable, Sendable {
        public let query: String
        public let count: Int

        private enum CodingKeys: String, CodingKey { case query, count }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            query = try c.decode(String.self, forKey: .query)
            if let intVal = try? c.decode(Int.self, forKey: .count) {
                count = intVal
            } else if let strVal = try? c.decode(String.self, forKey: .count),
                      let parsed = Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) {
                count = parsed
            } else {
                count = 1
            }
        }

        public init(query: String, count: Int) {
            self.query = query
            self.count = count
        }
    }

    public struct InstantLinksPayload: Decodable, Equatable, Sendable {
        public let title: String
        public let format: String
        public let searches: [InstantLinksSearchPayload]
    }

    public static func visibleText(from raw: String, streaming: Bool = false) -> String {
        var text = raw
        while let start = text.range(of: "<think>", options: .caseInsensitive) {
            if let end = text.range(of: "</think>", options: .caseInsensitive, range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            } else if streaming {
                text.removeSubrange(start.lowerBound..<text.endIndex)
                break
            } else {
                text.removeSubrange(start)
                break
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func stripCodeFences(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("```") else { return text }
        if let firstNewline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: firstNewline)...])
        } else {
            return text
        }
        if let close = text.range(of: "```", options: .backwards) {
            text = String(text[..<close.lowerBound])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func extractJSONObject(from raw: String) -> String? {
        let cleaned = stripCodeFences(visibleText(from: raw, streaming: false))
        guard let start = cleaned.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < cleaned.endIndex {
            let ch = cleaned[index]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(cleaned[start...index])
                    }
                }
            }
            index = cleaned.index(after: index)
        }
        return nil
    }

    public static func tidyTabsInstructions(_ base: String) -> String {
        base + "\n\nRespond ONLY with valid JSON matching: {\"assignments\":[{\"tab\":0,\"group\":\"Group Name\"}]}. No markdown or extra text."
    }

    public static func tidyTitlesInstructions(_ base: String) -> String {
        base + "\nRespond ONLY with a single JSON object {\"filtered\": \"...\", \"rewritten\": \"...\"}. No markdown or extra text."
    }

    public static func tidyDownloadsInstructions(_ base: String) -> String {
        base + "\nRespond ONLY with a single JSON object {\"newName\": \"<new filename including extension>\"}. No markdown or extra text."
    }

    public static func askOnPageInstructions(_ base: String, includeQuotes: Bool, isSummary: Bool, isPlain: Bool) -> String {
        if isPlain { return base }
        if isSummary {
            return base + "\n\nRespond ONLY with a single JSON object matching: {\"points\": [\"Point 1\", \"Point 2\"]}. Include 1 to 8 concise strings, no markdown or extra text."
        }
        if includeQuotes {
            return base + "\n\nRespond ONLY with a single JSON object with keys in this order: {\"excerpts\": [\"Exact sentence from PAGE SOURCE\"], \"answer\": \"Concise plain-text answer\", \"keyAnswer\": \"Decisive phrase copied from answer or null\"}. Use [] for excerpts if unsupported. No markdown or extra text."
        }
        return base
    }

    public static func linkSummaryInstructions(_ base: String) -> String {
        base + """

        Respond ONLY with a single JSON object with keys in this order:
        {
          "blocked": false,
          "userQuestion": null,
          "quickSummary": "3-8 word summary beyond the title",
          "details": [
            {"label": "Price", "icon": "tag", "info": "5-10 word summary"}
          ]
        }
        Rules:
        - "blocked": true only if the page asks to enable JavaScript or pass a security/bot check.
        - "userQuestion": 1-word focus from the User search query if provided, otherwise null.
        - "icon": valid SF Symbol name (e.g. "info.circle", "tag", "star", "clock", "doc.text").
        - "details": 2 to 4 items.
        No markdown or extra text.
        """
    }

    public static func instantLinksInstructions(_ base: String) -> String {
        base + """

        Respond ONLY with a single JSON object matching:
        {
          "title": "Short Title Case Name",
          "format": "tab",
          "searches": [{"query": "search terms", "count": 1}]
        }
        Rules:
        - "format" must be "tab", "folder", or "split".
        - "searches" must contain 1 to 4 items, each with "count" between 1 and 10.
        No markdown or extra text.
        """
    }

    public static func decodeTidyTabsAssignments(from raw: String) -> [TidyAssignmentPayload]? {
        guard let json = extractJSONObject(from: raw), let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(TidyTabsPayload.self, from: data) else {
            return nil
        }
        return decoded.assignments
    }

    public static func decodeTidyTitleAnswer(from raw: String) -> TidyTitlePayload? {
        guard let json = extractJSONObject(from: raw), let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(TidyTitlePayload.self, from: data) else {
            return nil
        }
        return decoded
    }

    public static func decodeTidyDownloadName(from raw: String) -> String? {
        guard let json = extractJSONObject(from: raw), let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(TidyDownloadPayload.self, from: data) else {
            return nil
        }
        return decoded.newName
    }

    public static func decodeAskOnPageAnswer(from raw: String) -> AskOnPageAnswerPayload? {
        guard let json = extractJSONObject(from: raw), let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answer = obj["answer"] as? String else {
            return nil
        }
        let excerpts = (obj["excerpts"] as? [Any])?.compactMap { $0 as? String } ?? []
        let keyAnswer = obj["keyAnswer"] as? String
        return AskOnPageAnswerPayload(excerpts: excerpts, answer: answer, keyAnswer: keyAnswer)
    }

    public static func decodePartialAskOnPageAnswer(from raw: String) -> AskOnPageAnswerPayload? {
        let partial = PartialJSONScanner.scan(visibleText(from: raw, streaming: true))
        let excerpts = partial.stringArrays["excerpts"]
        let answer = partial.strings["answer"]
        let keyAnswer = partial.strings["keyAnswer"]
        guard excerpts != nil || answer != nil || keyAnswer != nil else { return nil }
        return AskOnPageAnswerPayload(excerpts: excerpts ?? [], answer: answer ?? "", keyAnswer: keyAnswer)
    }

    public static func decodeAskOnPageSummary(from raw: String) -> AskOnPageSummaryPayload? {
        guard let json = extractJSONObject(from: raw), let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawPoints = obj["points"] as? [Any] else {
            return nil
        }
        let points = rawPoints.compactMap { $0 as? String }
        guard !points.isEmpty else { return nil }
        return AskOnPageSummaryPayload(points: points)
    }

    public static func decodePartialAskOnPageSummary(from raw: String) -> AskOnPageSummaryPayload? {
        let partial = PartialJSONScanner.scan(visibleText(from: raw, streaming: true))
        guard let points = partial.stringArrays["points"], !points.isEmpty else { return nil }
        return AskOnPageSummaryPayload(points: points)
    }

    public static func decodeLinkSummary(from raw: String) -> LinkSummaryPayload? {
        guard let json = extractJSONObject(from: raw), let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let blocked = obj["blocked"] as? Bool ?? false
        let userQuestion = obj["userQuestion"] as? String
        let quickSummary = obj["quickSummary"] as? String
        let rawDetails = obj["details"] as? [[String: Any]] ?? []
        let details = rawDetails.compactMap { item -> LinkSummaryDetailPayload? in
            let label = item["label"] as? String ?? ""
            let icon = item["icon"] as? String ?? ""
            let info = item["info"] as? String ?? ""
            guard !label.isEmpty || !info.isEmpty else { return nil }
            return LinkSummaryDetailPayload(label: label, icon: icon, info: info)
        }
        return LinkSummaryPayload(blocked: blocked, userQuestion: userQuestion, quickSummary: quickSummary, details: details)
    }

    public static func decodePartialLinkSummary(from raw: String) -> LinkSummaryPayload? {
        let partial = PartialJSONScanner.scan(visibleText(from: raw, streaming: true))
        let blocked = partial.bools["blocked"] ?? false
        let userQuestion = partial.strings["userQuestion"]
        let quickSummary = partial.strings["quickSummary"]
        let details = partial.detailObjects.map {
            LinkSummaryDetailPayload(label: $0["label"] ?? "", icon: $0["icon"] ?? "", info: $0["info"] ?? "")
        }
        guard partial.bools["blocked"] != nil || quickSummary != nil || !details.isEmpty else { return nil }
        return LinkSummaryPayload(blocked: blocked, userQuestion: userQuestion, quickSummary: quickSummary, details: details)
    }

    public static func decodeInstantLinks(from raw: String) -> InstantLinksPayload? {
        guard let json = extractJSONObject(from: raw), let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(InstantLinksPayload.self, from: data) else {
            return nil
        }
        return decoded
    }
}

/// Scans an incomplete JSON object prefix during SSE streaming so fields appear before closing `}`.
enum PartialJSONScanner {
    struct Result {
        var strings: [String: String] = [:]
        var bools: [String: Bool] = [:]
        var stringArrays: [String: [String]] = [:]
        var detailObjects: [[String: String]] = []
    }

    static func scan(_ raw: String) -> Result {
        var out = Result()
        let cleaned = MaxLocalJSON.stripCodeFences(raw)
        guard let openBrace = cleaned.firstIndex(of: "{") else { return out }
        var idx = cleaned.index(after: openBrace)
        while idx < cleaned.endIndex {
            skipWhitespaceAndCommas(&idx, in: cleaned)
            guard idx < cleaned.endIndex, cleaned[idx] != "}" else { break }
            guard let (key, nextIdx) = readString(from: idx, in: cleaned, allowPartial: false) else { break }
            idx = nextIdx
            skipWhitespace(&idx, in: cleaned)
            guard idx < cleaned.endIndex, cleaned[idx] == ":" else { break }
            idx = cleaned.index(after: idx)
            skipWhitespace(&idx, in: cleaned)
            guard idx < cleaned.endIndex else { break }

            switch cleaned[idx] {
            case "\"":
                if let (val, after, complete) = readStringWithCompleteness(from: idx, in: cleaned) {
                    out.strings[key] = val
                    idx = after
                    if !complete { return out }
                } else {
                    return out
                }
            case "[":
                if key == "details" {
                    let (objs, after, complete) = readObjectArray(from: idx, in: cleaned)
                    out.detailObjects = objs
                    idx = after
                    if !complete { return out }
                } else {
                    let (items, after, complete) = readStringArray(from: idx, in: cleaned)
                    out.stringArrays[key] = items
                    idx = after
                    if !complete { return out }
                }
            case "t", "f":
                if cleaned[idx...].hasPrefix("true") {
                    out.bools[key] = true
                    idx = cleaned.index(idx, offsetBy: 4)
                } else if cleaned[idx...].hasPrefix("false") {
                    out.bools[key] = false
                    idx = cleaned.index(idx, offsetBy: 5)
                } else {
                    return out
                }
            case "n":
                if cleaned[idx...].hasPrefix("null") {
                    idx = cleaned.index(idx, offsetBy: 4)
                } else {
                    return out
                }
            case "{":
                idx = skipBalanced(from: idx, open: "{", close: "}", in: cleaned)
            default:
                while idx < cleaned.endIndex, ![",", "}"].contains(cleaned[idx]) {
                    idx = cleaned.index(after: idx)
                }
            }
        }
        return out
    }

    private static func skipWhitespace(_ idx: inout String.Index, in s: String) {
        while idx < s.endIndex, s[idx].isWhitespace { idx = s.index(after: idx) }
    }

    private static func skipWhitespaceAndCommas(_ idx: inout String.Index, in s: String) {
        while idx < s.endIndex, s[idx].isWhitespace || s[idx] == "," { idx = s.index(after: idx) }
    }

    private static func readString(from start: String.Index, in s: String, allowPartial: Bool) -> (String, String.Index)? {
        guard let (value, after, complete) = readStringWithCompleteness(from: start, in: s) else { return nil }
        guard complete || allowPartial else { return nil }
        return (value, after)
    }

    private static func readStringWithCompleteness(from start: String.Index, in s: String) -> (String, String.Index, Bool)? {
        guard start < s.endIndex, s[start] == "\"" else { return nil }
        var idx = s.index(after: start)
        var result = ""
        while idx < s.endIndex {
            let ch = s[idx]
            if ch == "\"" {
                return (result, s.index(after: idx), true)
            }
            if ch == "\\" {
                let escIdx = s.index(after: idx)
                guard escIdx < s.endIndex else { return (result, s.endIndex, false) }
                let esc = s[escIdx]
                switch esc {
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                case "/": result.append("/")
                case "b": result.append("\u{08}")
                case "f": result.append("\u{0C}")
                case "n": result.append("\n")
                case "r": result.append("\r")
                case "t": result.append("\t")
                case "u":
                    let hexStart = s.index(after: escIdx)
                    guard let hexEnd = s.index(hexStart, offsetBy: 4, limitedBy: s.endIndex) else {
                        return (result, s.endIndex, false)
                    }
                    if let code = UInt16(s[hexStart..<hexEnd], radix: 16) {
                        if UTF16.isLeadSurrogate(code),
                           hexEnd < s.endIndex, s[hexEnd...].hasPrefix("\\u"),
                           let lowStart = s.index(hexEnd, offsetBy: 2, limitedBy: s.endIndex),
                           let lowEnd = s.index(lowStart, offsetBy: 4, limitedBy: s.endIndex),
                           let low = UInt16(s[lowStart..<lowEnd], radix: 16),
                           UTF16.isTrailSurrogate(low) {
                            let scalar = UnicodeScalar(0x10000 + ((UInt32(code) - 0xD800) << 10) + (UInt32(low) - 0xDC00))!
                            result.append(Character(scalar))
                            idx = lowEnd
                            continue
                        }
                        if let scalar = UnicodeScalar(code) {
                            result.append(Character(scalar))
                        }
                        idx = hexEnd
                        continue
                    }
                default: result.append(esc)
                }
                idx = s.index(after: escIdx)
            } else {
                result.append(ch)
                idx = s.index(after: idx)
            }
        }
        return (result, s.endIndex, false)
    }

    private static func readStringArray(from start: String.Index, in s: String) -> ([String], String.Index, Bool) {
        var items: [String] = []
        var idx = s.index(after: start)
        while idx < s.endIndex {
            skipWhitespaceAndCommas(&idx, in: s)
            guard idx < s.endIndex else { return (items, idx, false) }
            if s[idx] == "]" { return (items, s.index(after: idx), true) }
            guard let (str, after, complete) = readStringWithCompleteness(from: idx, in: s) else {
                return (items, s.endIndex, false)
            }
            if !str.isEmpty || complete { items.append(str) }
            idx = after
            if !complete { return (items, idx, false) }
        }
        return (items, idx, false)
    }

    private static func readObjectArray(from start: String.Index, in s: String) -> ([[String: String]], String.Index, Bool) {
        var objects: [[String: String]] = []
        var idx = s.index(after: start)
        while idx < s.endIndex {
            skipWhitespaceAndCommas(&idx, in: s)
            guard idx < s.endIndex else { return (objects, idx, false) }
            if s[idx] == "]" { return (objects, s.index(after: idx), true) }
            guard s[idx] == "{" else { return (objects, s.endIndex, false) }
            idx = s.index(after: idx)
            var current: [String: String] = [:]
            var closed = false
            while idx < s.endIndex {
                skipWhitespaceAndCommas(&idx, in: s)
                guard idx < s.endIndex else { break }
                if s[idx] == "}" {
                    idx = s.index(after: idx)
                    closed = true
                    break
                }
                guard let (k, afterKey) = readString(from: idx, in: s, allowPartial: false) else {
                    if !current.isEmpty { objects.append(current) }
                    return (objects, s.endIndex, false)
                }
                idx = afterKey
                skipWhitespace(&idx, in: s)
                guard idx < s.endIndex, s[idx] == ":" else {
                    if !current.isEmpty { objects.append(current) }
                    return (objects, s.endIndex, false)
                }
                idx = s.index(after: idx)
                skipWhitespace(&idx, in: s)
                guard let (v, afterVal, complete) = readStringWithCompleteness(from: idx, in: s) else {
                    if !current.isEmpty { objects.append(current) }
                    return (objects, s.endIndex, false)
                }
                current[k] = v
                idx = afterVal
                if !complete {
                    objects.append(current)
                    return (objects, idx, false)
                }
            }
            if !current.isEmpty { objects.append(current) }
            if !closed { return (objects, s.endIndex, false) }
        }
        return (objects, idx, false)
    }

    private static func skipBalanced(from start: String.Index, open: Character, close: Character, in s: String) -> String.Index {
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < s.endIndex {
            let ch = s[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == open { depth += 1 }
                else if ch == close {
                    depth -= 1
                    if depth == 0 { return s.index(after: idx) }
                }
            }
            idx = s.index(after: idx)
        }
        return s.endIndex
    }
}
