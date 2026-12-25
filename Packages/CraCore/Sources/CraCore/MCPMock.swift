import Foundation

/// A validated `http` or `https` loopback origin (`localhost`, `127.0.0.1`, or `::1`), used to pin
/// `page_mock` rules and redirects to the tab's active local server.
public struct LoopbackOrigin: Equatable, Hashable, Sendable {
    public let scheme: String
    public let host: String
    public let port: Int

    /// Parses a strict `http` or `https` loopback URL into its normalized origin, rejecting userinfo,
    /// non-loopback hosts, IPv4/IPv6 shorthands, percent-encoded hosts, wildcards in authority, and invalid ports.
    public init?(urlString: String) {
        guard let parsed = MCPMock.splitOriginURL(urlString) else { return nil }
        self = parsed.origin
    }

    init(scheme: String, host: String, port: Int) {
        self.scheme = scheme
        self.host = host
        self.port = port
    }

    /// Canonical serialized origin (`[...]` for IPv6, default port 80/443 omitted).
    public var originString: String {
        let defaultPort = scheme == "https" ? 443 : 80
        let formattedHost = host == "::1" ? "[::1]" : host
        return port == defaultPort ? "\(scheme)://\(formattedHost)" : "\(scheme)://\(formattedHost):\(port)"
    }

    /// True when `urlString` parses as a loopback URL with this exact scheme, host, and effective port.
    public func isSameOrigin(as urlString: String) -> Bool {
        LoopbackOrigin(urlString: urlString) == self
    }
}

/// Decisions, validation, and per-tab rule state for `page_mock`.
public enum MCPMock {
    public static let maxRulesPerTab = 32
    public static let maxBodyBytes = 65_536
    public static let maxTotalBodyBytesPerTab = 262_144
    public static let maxHeaderCount = 16
    public static let maxHeaderNameBytes = 128
    public static let maxHeaderValueBytes = 2048
    public static let maxURLPatternBytes = 2048
    public static let maxContentTypeBytes = 256
    public static let maxListHeaderValueBytes = 128
    public static let maxListPayloadBytes = 180_000
    public static let defaultContentType = "application/json; charset=utf-8"

    public static let allowedMethods: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
    public static let allowedErrorReasons: [String] = ["Failed", "Aborted", "TimedOut", "ConnectionRefused", "InternetDisconnected"]
    public static let disabledReason = "page_mock is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages."
    public static let headersTypeError = "headers must be an object mapping header names to strings."

    public static let blockedHeaderNames: Set<String> = [
        "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
        "proxy-connection", "te", "trailer", "transfer-encoding", "upgrade",
        "content-length", "host",
    ]
    private static let allowedKeys: Set<String> = [
        "tabId", "action", "url", "method", "status", "body", "contentType", "headers", "error",
    ]
    private static let clearForbiddenKeys: [String] = ["status", "body", "contentType", "headers", "error"]
    private static let tokenSpecials = Set("!#$%&'*+-.^_`|~".unicodeScalars)

    public struct Header: Equatable, Hashable, Sendable {
        public let name: String
        public let value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public enum Response: Equatable, Sendable {
        case fulfill(status: Int, headers: [Header], body: String?)
        case fail(errorReason: String)
    }

    public struct Rule: Equatable, Sendable {
        public let pattern: String
        public let method: String?
        public let response: Response
        public let ownerID: UUID?
        public let isExact: Bool
        public let literalCount: Int
        public let bodyBytes: Int

        init(pattern: String, method: String?, response: Response, ownerID: UUID? = nil) {
            self.pattern = pattern
            self.method = method
            self.response = response
            self.ownerID = ownerID
            self.isExact = !pattern.contains("*")
            self.literalCount = pattern.unicodeScalars.reduce(0) { $0 + ($1 == "*" ? 0 : 1) }
            switch response {
            case .fulfill(_, _, let body):
                self.bodyBytes = body?.utf8.count ?? 0
            case .fail:
                self.bodyBytes = 0
            }
        }
    }

    public struct Failure: Error, LocalizedError, Equatable, Sendable {
        public let message: String

        public init(message: String) {
            self.message = message
        }

        public var errorDescription: String? { message }
    }

    public enum Resolution {
        case continueRequest
        case fulfill([String: Any])
        case fail([String: Any])
    }

    /// Parses and normalizes a rule `url` pattern against `tabOrigin`, returning nil when unsafe or cross-origin.
    public static func parseRuleURL(_ raw: String, tabOrigin: LoopbackOrigin) -> String? {
        guard hasValidURLPatternSyntax(raw) else { return nil }
        if raw.hasPrefix("/") {
            return tabOrigin.originString + raw
        }
        guard let split = splitOriginURL(raw), split.origin == tabOrigin else { return nil }
        return normalizedPattern(origin: tabOrigin, remainder: split.remainder)
    }

    /// Validates that a JSON `headers` argument is an object whose values are all strings.
    public static func validHeadersObject(_ value: Any) -> Bool {
        guard let dict = value as? [String: Any] else { return false }
        return dict.values.allSatisfy { $0 is String }
    }

    /// Why a `page_mock` call's arguments are refused, or nil when they are valid.
    public static func problem(arguments: [String: Any]) -> String? {
        if let unknown = arguments.keys.first(where: { !allowedKeys.contains($0) }) {
            return "page_mock has no argument \(unknown)."
        }
        guard let rawAction = arguments["action"] else { return "page_mock needs action." }
        guard let action = rawAction as? String else { return "action must be a string." }
        guard ["set", "list", "clear"].contains(action) else {
            return "action must be one of set, list, clear."
        }
        if action == "list" {
            if arguments.keys.contains(where: { $0 != "tabId" && $0 != "action" }) {
                return "list does not take url, method, status, body, contentType, headers or error."
            }
            return nil
        }
        if action == "clear" {
            return clearProblem(arguments: arguments)
        }
        return setProblem(arguments: arguments)
    }

    /// Iterative O(N*M) `*` glob matcher (zero regex; `?` is treated as a literal character).
    public static func globMatch(pattern: String, text: String) -> Bool {
        let p = Array(pattern.unicodeScalars)
        let t = Array(text.unicodeScalars)
        var pi = 0
        var ti = 0
        var starIdx: Int?
        var matchIdx = 0
        while ti < t.count {
            if pi < p.count && p[pi] == t[ti] {
                pi += 1
                ti += 1
            } else if pi < p.count && p[pi] == "*" {
                starIdx = pi
                matchIdx = ti
                pi += 1
            } else if let star = starIdx {
                pi = star + 1
                matchIdx += 1
                ti = matchIdx
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" {
            pi += 1
        }
        return pi == p.count
    }

    // MARK: - URL Parsing & Validation Helpers

    fileprivate static func splitOriginURL(_ raw: String) -> (origin: LoopbackOrigin, remainder: String)? {
        guard !raw.isEmpty,
              raw == raw.trimmingCharacters(in: .whitespacesAndNewlines),
              !containsWhitespaceOrControl(raw),
              let schemeEnd = raw.range(of: "://") else {
            return nil
        }
        let scheme = String(raw[..<schemeEnd.lowerBound]).lowercased()
        guard scheme == "http" || scheme == "https" else { return nil }
        let afterScheme = raw[schemeEnd.upperBound...]
        let delimIndex = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = String(afterScheme[..<delimIndex])
        let remainder = String(afterScheme[delimIndex...])
        guard !authority.isEmpty,
              !authority.contains("@"),
              !authority.contains("%"),
              !authority.contains("*"),
              !authority.contains("\\") else {
            return nil
        }
        let defaultPort = scheme == "https" ? 443 : 80
        guard let (host, port) = parseAuthority(authority, defaultPort: defaultPort) else { return nil }
        return (LoopbackOrigin(scheme: scheme, host: host, port: port), remainder)
    }

    private static func parseAuthority(_ authority: String, defaultPort: Int) -> (host: String, port: Int)? {
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return nil }
            let bracketed = String(authority[...close]).lowercased()
            guard bracketed == "[::1]" else { return nil }
            let suffix = String(authority[authority.index(after: close)...])
            if suffix.isEmpty { return ("::1", defaultPort) }
            guard suffix.hasPrefix(":"), let port = parsePort(String(suffix.dropFirst())) else { return nil }
            return ("::1", port)
        }
        if let colon = authority.firstIndex(of: ":") {
            let afterColon = authority[authority.index(after: colon)...]
            guard !afterColon.contains(":") else { return nil }
            let host = String(authority[..<colon]).lowercased()
            guard host == "localhost" || host == "127.0.0.1",
                  let port = parsePort(String(afterColon)) else { return nil }
            return (host, port)
        }
        let host = authority.lowercased()
        guard host == "localhost" || host == "127.0.0.1" else { return nil }
        return (host, defaultPort)
    }

    private static func parsePort(_ raw: String) -> Int? {
        guard !raw.isEmpty, !raw.hasPrefix("0"),
              raw.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
              let port = Int(raw), (1...65_535).contains(port) else {
            return nil
        }
        return port
    }

    fileprivate static func normalizedPattern(origin: LoopbackOrigin, remainder: String) -> String {
        if remainder.isEmpty {
            return origin.originString + "/"
        }
        if remainder.hasPrefix("?") {
            return origin.originString + "/" + remainder
        }
        return origin.originString + remainder
    }

    fileprivate static func normalizedRequestURL(_ urlString: String, origin: LoopbackOrigin) -> String? {
        guard let split = splitOriginURL(urlString), split.origin == origin else { return nil }
        let noFragment: String
        if let hash = split.remainder.firstIndex(of: "#") {
            noFragment = String(split.remainder[..<hash])
        } else {
            noFragment = split.remainder
        }
        return normalizedPattern(origin: origin, remainder: noFragment)
    }

    private static func hasValidURLPatternSyntax(_ raw: String) -> Bool {
        guard !raw.isEmpty,
              raw.utf8.count <= maxURLPatternBytes,
              raw == raw.trimmingCharacters(in: .whitespacesAndNewlines),
              !containsWhitespaceOrControl(raw),
              !raw.contains("#"),
              !raw.hasPrefix("//") else {
            return false
        }
        if raw.hasPrefix("/") { return true }
        return splitOriginURL(raw) != nil
    }

    private static func urlSyntaxProblem(_ rawAny: Any) -> String? {
        guard let raw = rawAny as? String else { return "url must be a string." }
        guard !raw.isEmpty else { return "url must not be empty." }
        guard raw.utf8.count <= maxURLPatternBytes else { return "url must be at most \(maxURLPatternBytes) bytes." }
        guard raw == raw.trimmingCharacters(in: .whitespacesAndNewlines),
              !containsWhitespaceOrControl(raw) else {
            return "url must not contain whitespace or control characters."
        }
        guard !raw.contains("#") else { return "url must not contain a # fragment." }
        guard !raw.hasPrefix("//") else { return "url must not be protocol-relative (//)." }
        if !raw.hasPrefix("/") && splitOriginURL(raw) == nil {
            return "url must start with / or be a loopback http/https URL (localhost, 127.0.0.1, ::1) without wildcards in scheme, host, or port."
        }
        return nil
    }

    private static func clearProblem(arguments: [String: Any]) -> String? {
        if clearForbiddenKeys.contains(where: { arguments[$0] != nil }) {
            return "clear does not take status, body, contentType, headers or error."
        }
        if arguments["method"] != nil && arguments["url"] == nil {
            return "method in clear requires url."
        }
        if let rawURL = arguments["url"], let issue = urlSyntaxProblem(rawURL) {
            return issue
        }
        if let rawMethod = arguments["method"], let issue = methodProblem(rawMethod) {
            return issue
        }
        return nil
    }

    private static func setProblem(arguments: [String: Any]) -> String? {
        guard let rawURL = arguments["url"] else { return "set needs url." }
        if let issue = urlSyntaxProblem(rawURL) { return issue }
        if let rawMethod = arguments["method"], let issue = methodProblem(rawMethod) { return issue }

        if let rawError = arguments["error"] {
            guard let error = rawError as? String else { return "error must be a string." }
            guard allowedErrorReasons.contains(error) else {
                return "error must be one of " + allowedErrorReasons.joined(separator: ", ") + "."
            }
            if arguments["status"] != nil || arguments["body"] != nil
                || arguments["contentType"] != nil || arguments["headers"] != nil {
                return "error cannot be combined with status, body, contentType or headers."
            }
            return nil
        }

        var effectiveStatus = 200
        if let rawStatus = arguments["status"] {
            guard let status = intValue(rawStatus) else { return "status must be a whole number." }
            guard status >= 200 else { return "status must be at least 200." }
            guard status <= 599 else { return "status must be at most 599." }
            effectiveStatus = status
        }

        if let rawBody = arguments["body"] {
            guard let body = rawBody as? String else { return "body must be a string." }
            guard body.utf8.count <= maxBodyBytes else { return "body must be at most \(maxBodyBytes) bytes." }
            if (effectiveStatus == 204 || effectiveStatus == 304) && !body.isEmpty {
                return "HTTP \(effectiveStatus) responses cannot have a body."
            }
        }

        if let rawContentType = arguments["contentType"] {
            guard let contentType = rawContentType as? String else { return "contentType must be a string." }
            if let issue = contentTypeProblem(contentType) { return issue }
        }

        if let rawHeaders = arguments["headers"] {
            guard validHeadersObject(rawHeaders), let dict = rawHeaders as? [String: String] else {
                return headersTypeError
            }
            if let issue = headersProblem(dict, hasContentTypeArg: arguments["contentType"] != nil) {
                return issue
            }
        }
        return nil
    }

    private static func methodProblem(_ raw: Any) -> String? {
        guard let method = raw as? String else { return "method must be a string." }
        guard allowedMethods.contains(method.uppercased()) else {
            return "method must be one of " + allowedMethods.sorted().joined(separator: ", ") + "."
        }
        return nil
    }

    private static func contentTypeProblem(_ value: String) -> String? {
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty else {
            return "contentType must not be empty."
        }
        guard value.utf8.count <= maxContentTypeBytes else {
            return "contentType must be at most \(maxContentTypeBytes) bytes."
        }
        guard isValidHeaderValue(value, allowTab: false) else {
            return "contentType contains invalid control characters."
        }
        return nil
    }

    private static func headersProblem(_ dict: [String: String], hasContentTypeArg: Bool) -> String? {
        guard dict.count <= maxHeaderCount else {
            return "headers allows at most \(maxHeaderCount) entries."
        }
        var seen = Set<String>()
        for (name, value) in dict {
            guard isValidHeaderName(name) else {
                return "Header name \"\(name)\" is invalid."
            }
            let lower = name.lowercased()
            guard seen.insert(lower).inserted else {
                return "Duplicate header \"\(name)\" (header names are case-insensitive)."
            }
            guard !blockedHeaderNames.contains(lower) else {
                return "Header \"\(name)\" cannot be set in a mock."
            }
            guard value.utf8.count <= maxHeaderValueBytes else {
                return "Header \"\(name)\" value exceeds \(maxHeaderValueBytes) bytes."
            }
            guard isValidHeaderValue(value, allowTab: true) else {
                return "Header \"\(name)\" value contains invalid control characters."
            }
            if lower == "content-type" && hasContentTypeArg {
                return "Give either contentType or a Content-Type header, not both."
            }
            if lower == "location" && !isValidLocationSyntax(value) {
                return "Location header must start with / (not //) or be a loopback http/https URL without whitespace or control characters."
            }
        }
        return nil
    }

    fileprivate static func isValidLocationSyntax(_ value: String) -> Bool {
        guard !value.isEmpty, !containsWhitespaceOrControl(value) else { return false }
        if value.hasPrefix("/") {
            return !value.hasPrefix("//") && !value.hasPrefix("/\\")
        }
        return splitOriginURL(value) != nil
    }

    private static func isValidHeaderName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= maxHeaderNameBytes else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || tokenSpecials.contains(scalar)
        }
    }

    private static func isValidHeaderValue(_ value: String, allowTab: Bool) -> Bool {
        value.unicodeScalars.allSatisfy { scalar in
            if allowTab && scalar.value == 0x09 { return true }
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
            return scalar.properties.generalCategory != .control
        }
    }

    private static func containsWhitespaceOrControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F
                || scalar.properties.generalCategory == .control
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
    }

    fileprivate static func intValue(_ raw: Any?) -> Int? {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d.rounded() == d else { return nil }
        return Int(exactly: d)
    }

    private static func truncateHeaderValue(_ value: String, maxBytes: Int) -> (value: String, truncated: Bool) {
        guard value.utf8.count > maxBytes else { return (value, false) }
        let ellipsis = "…"
        let ellipsisBytes = ellipsis.utf8.count
        let budget = max(0, maxBytes - ellipsisBytes)
        var used = 0
        var scalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            let step = scalar.utf8.count
            if used + step > budget { break }
            scalars.append(scalar)
            used += step
        }
        return (String(scalars) + (maxBytes >= ellipsisBytes ? ellipsis : ""), true)
    }

    fileprivate static func rulePayload(_ rule: Rule, maxHeaderValueBytes: Int? = nil) -> [String: Any] {
        var out: [String: Any] = ["url": rule.pattern]
        if let method = rule.method { out["method"] = method }
        switch rule.response {
        case .fulfill(let status, let headers, _):
            out["status"] = status
            if !headers.isEmpty {
                var headerDict: [String: String] = [:]
                var headersTruncated = false
                for header in headers {
                    if let maxHeaderValueBytes {
                        let (value, truncated) = truncateHeaderValue(header.value, maxBytes: maxHeaderValueBytes)
                        if truncated { headersTruncated = true }
                        headerDict[header.name] = value
                    } else {
                        headerDict[header.name] = header.value
                    }
                }
                out["headers"] = headerDict
                if headersTruncated {
                    out["headersTruncated"] = true
                }
            }
            out["bodyBytes"] = rule.bodyBytes
        case .fail(let reason):
            out["error"] = reason
        }
        return out
    }
}

/// Per-tab mock rule store enforcing origin pinning, per-tab rule/byte budgets, and deterministic request matching.
public struct MCPMockStore: Sendable {
    public private(set) var origin: LoopbackOrigin?
    public private(set) var rules: [MCPMock.Rule] = []

    public init() {}

    public var totalBodyBytes: Int {
        rules.reduce(0) { $0 + $1.bodyBytes }
    }

    public mutating func clearAll() {
        origin = nil
        rules.removeAll()
    }

    /// Installs or replaces a mock rule on the tab's loopback origin.
    public mutating func set(arguments: [String: Any], tabURL: String, ownerID: UUID? = nil) -> Result<[String: Any], MCPMock.Failure> {
        var normalizedArgs = arguments
        normalizedArgs["action"] = "set"
        if let issue = MCPMock.problem(arguments: normalizedArgs) {
            return .failure(MCPMock.Failure(message: issue))
        }
        guard let tabOrigin = LoopbackOrigin(urlString: tabURL) else {
            return .failure(MCPMock.Failure(message: "page_mock only works on loopback http/https pages (localhost, 127.0.0.1, or ::1)."))
        }
        let switchingOrigin = origin != nil && origin != tabOrigin
        guard let rawURL = arguments["url"] as? String,
              let pattern = MCPMock.parseRuleURL(rawURL, tabOrigin: tabOrigin) else {
            return .failure(MCPMock.Failure(message: "url must stay on the tab's origin (\(tabOrigin.originString)) or start with /."))
        }
        let method = (arguments["method"] as? String)?.uppercased()
        let response: MCPMock.Response
        if let reason = arguments["error"] as? String {
            response = .fail(errorReason: reason)
        } else {
            let status = MCPMock.intValue(arguments["status"]) ?? 200
            let rawBody = arguments["body"] as? String
            let normalizedBody: String? = (status == 204 || status == 304) && (rawBody?.isEmpty ?? true) ? nil : rawBody
            let rawHeaders = (arguments["headers"] as? [String: String]) ?? [:]
            if let locEntry = rawHeaders.first(where: { $0.key.lowercased() == "location" }) {
                if !locEntry.value.hasPrefix("/"), LoopbackOrigin(urlString: locEntry.value) != tabOrigin {
                    return .failure(MCPMock.Failure(message: "Location header must stay on the tab's origin (\(tabOrigin.originString)) or start with /."))
                }
            }
            var headers = rawHeaders.map { MCPMock.Header(name: $0.key, value: $0.value) }
            let hasContentTypeHeader = headers.contains { $0.name.lowercased() == "content-type" }
            if let explicitCT = arguments["contentType"] as? String {
                headers.append(MCPMock.Header(name: "Content-Type", value: explicitCT))
            } else if normalizedBody != nil && !hasContentTypeHeader {
                headers.append(MCPMock.Header(name: "Content-Type", value: MCPMock.defaultContentType))
            }
            headers.sort { ($0.name.lowercased(), $0.name) < ($1.name.lowercased(), $1.name) }
            response = .fulfill(status: status, headers: headers, body: normalizedBody)
        }

        let rule = MCPMock.Rule(pattern: pattern, method: method, response: response, ownerID: ownerID)
        let existingIndex = switchingOrigin ? nil : rules.firstIndex { $0.pattern == pattern && $0.method == method }
        let baseRuleCount = switchingOrigin ? 0 : rules.count
        if existingIndex == nil && baseRuleCount >= MCPMock.maxRulesPerTab {
            return .failure(MCPMock.Failure(message: "At most \(MCPMock.maxRulesPerTab) mock rules are allowed per tab."))
        }
        let baseTotalBytes = switchingOrigin ? 0 : totalBodyBytes
        let deducted = existingIndex.map { rules[$0].bodyBytes } ?? 0
        let nextTotalBytes = baseTotalBytes - deducted + rule.bodyBytes
        if nextTotalBytes > MCPMock.maxTotalBodyBytesPerTab {
            return .failure(MCPMock.Failure(message: "Mock response bodies for this tab would exceed \(MCPMock.maxTotalBodyBytesPerTab) bytes."))
        }

        if switchingOrigin {
            rules.removeAll()
        }
        origin = tabOrigin
        if let idx = existingIndex {
            rules.remove(at: idx)
        }
        rules.append(rule)
        return .success([
            "status": existingIndex == nil ? "set" : "updated",
            "origin": tabOrigin.originString,
            "rule": MCPMock.rulePayload(rule),
            "ruleCount": rules.count,
            "totalBodyBytes": totalBodyBytes,
        ])
    }

    /// Removes all rules (when `url` is omitted) or matching `(url, method)` rules.
    public mutating func clear(arguments: [String: Any], tabURL: String) -> Result<[String: Any], MCPMock.Failure> {
        var normalizedArgs = arguments
        normalizedArgs["action"] = "clear"
        if let issue = MCPMock.problem(arguments: normalizedArgs) {
            return .failure(MCPMock.Failure(message: issue))
        }
        guard let rawURL = arguments["url"] as? String else {
            let removed = rules.count
            clearAll()
            return .success(["status": "cleared", "removed": removed, "remaining": 0])
        }
        guard let tabOrigin = LoopbackOrigin(urlString: tabURL) else {
            return .failure(MCPMock.Failure(message: "page_mock only works on loopback http/https pages (localhost, 127.0.0.1, or ::1)."))
        }
        guard let pattern = MCPMock.parseRuleURL(rawURL, tabOrigin: tabOrigin) else {
            return .failure(MCPMock.Failure(message: "url must stay on the tab's origin (\(tabOrigin.originString)) or start with /."))
        }
        let method = (arguments["method"] as? String)?.uppercased()
        let before = rules.count
        rules.removeAll { rule in
            rule.pattern == pattern && (method == nil || rule.method == method)
        }
        if rules.isEmpty {
            origin = nil
        }
        return .success([
            "status": "cleared",
            "removed": before - rules.count,
            "remaining": rules.count,
        ])
    }

    /// Removes all rules owned by `ownerID` and returns how many were removed.
    @discardableResult
    public mutating func clear(ownerID: UUID) -> Int {
        let before = rules.count
        rules.removeAll { $0.ownerID == ownerID }
        if rules.isEmpty {
            origin = nil
        }
        return before - rules.count
    }

    /// Summary payload returned for `action: "list"`.
    public func listPayload() -> [String: Any] {
        var out: [String: Any] = [
            "rules": [[String: Any]](),
            "count": rules.count,
            "totalBodyBytes": totalBodyBytes,
        ]
        if let origin {
            out["origin"] = origin.originString
        }
        // Reserve `"truncated": true` bytes so adding it never exceeds maxListPayloadBytes.
        var budgetProbe = out
        budgetProbe["truncated"] = true
        var runningBytes = Self.jsonByteCount(budgetProbe) ?? 256
        var emitted: [[String: Any]] = []
        var truncated = false
        for rule in rules {
            let entry = MCPMock.rulePayload(rule, maxHeaderValueBytes: MCPMock.maxListHeaderValueBytes)
            let entryBytes = Self.jsonByteCount(entry) ?? Int.max
            let separatorBytes = emitted.isEmpty ? 0 : 1
            if runningBytes + separatorBytes + entryBytes > MCPMock.maxListPayloadBytes {
                truncated = true
                break
            }
            emitted.append(entry)
            runningBytes += separatorBytes + entryBytes
        }
        out["rules"] = emitted
        if truncated {
            out["truncated"] = true
        }
        return out
    }

    private static func jsonByteCount(_ value: Any) -> Int? {
        try? JSONSerialization.data(withJSONObject: value, options: []).count
    }

    /// True when active rules exist and the tab navigated away from `origin`.
    public func shouldClearOnNavigation(to urlString: String) -> Bool {
        origin != nil && !origin!.isSameOrigin(as: urlString)
    }

    /// Parameters for `Fetch.enable`, or `nil` when no rules are active (caller should `Fetch.disable`).
    public func cdpEnableParams() -> [String: Any]? {
        guard !rules.isEmpty else { return nil }
        var seen = Set<String>()
        var patterns: [[String: String]] = []
        for rule in rules where seen.insert(rule.pattern).inserted {
            patterns.append(["urlPattern": rule.pattern, "requestStage": "Request"])
        }
        return ["patterns": patterns]
    }

    /// Resolves an intercepted CDP `Fetch.requestPaused` request against the active rule set.
    public func resolution(forURL urlString: String, method: String) -> MCPMock.Resolution {
        guard let origin,
              let normalizedURL = MCPMock.normalizedRequestURL(urlString, origin: origin) else {
            return .continueRequest
        }
        let normalizedMethod = method.uppercased()
        var best: (index: Int, rule: MCPMock.Rule)?
        for (index, rule) in rules.enumerated() {
            if let ruleMethod = rule.method, ruleMethod != normalizedMethod { continue }
            let matched = rule.isExact ? (normalizedURL == rule.pattern) : MCPMock.globMatch(pattern: rule.pattern, text: normalizedURL)
            guard matched else { continue }
            if let current = best {
                if Self.rank(index: index, rule: rule) > Self.rank(index: current.index, rule: current.rule) {
                    best = (index, rule)
                }
            } else {
                best = (index, rule)
            }
        }
        guard let matchedRule = best?.rule else { return .continueRequest }
        switch matchedRule.response {
        case .fulfill(let status, let headers, let body):
            var params: [String: Any] = ["responseCode": status]
            if !headers.isEmpty {
                params["responseHeaders"] = headers.map { ["name": $0.name, "value": $0.value] }
            }
            if let body, !body.isEmpty {
                params["body"] = Data(body.utf8).base64EncodedString()
            }
            return .fulfill(params)
        case .fail(let reason):
            return .fail(["errorReason": reason])
        }
    }

    private static func rank(index: Int, rule: MCPMock.Rule) -> (Int, Int, Int, Int) {
        (rule.isExact ? 1 : 0, rule.method != nil ? 1 : 0, rule.literalCount, index)
    }
}

/// Pure Fetch interception setup, recovery, and teardown state machine for `MCPPage`.
/// Keeps CDP `Fetch.enable` / `Fetch.disable` decisions testable without Chromium.
public struct MCPMockLifecycle {
    public struct EnableAttempt {
        public let startEpoch: UInt64
        public let hadPreviousFetch: Bool
        public let previousParams: [String: Any]?

        public init(startEpoch: UInt64, hadPreviousFetch: Bool, previousParams: [String: Any]?) {
            self.startEpoch = startEpoch
            self.hadPreviousFetch = hadPreviousFetch
            self.previousParams = previousParams
        }
    }

    public enum Effect {
        case none
        case disable
        case restoreEnable([String: Any])
    }

    public struct FinishEnableResult {
        public let committed: Bool
        public let effect: Effect

        public init(committed: Bool, effect: Effect) {
            self.committed = committed
            self.effect = effect
        }
    }

    public var store = MCPMockStore()
    public private(set) var fetchEnabled = false
    public private(set) var fetchMayBeEnabled = false
    public private(set) var epoch: UInt64 = 0
    public private(set) var dispatchID: UInt64 = 0

    public init() {}

    /// Captures pre-call Fetch state and marks interception as potentially enabled before `Fetch.enable` is sent.
    public mutating func beginEnable() -> EnableAttempt {
        let attempt = EnableAttempt(
            startEpoch: epoch,
            hadPreviousFetch: fetchEnabled,
            previousParams: store.cdpEnableParams()
        )
        fetchMayBeEnabled = true
        dispatchID &+= 1
        return attempt
    }

    /// Commits `nextStore` if `attempt` completed validly, or emits recovery effects with `committed == false` if invalidated mid-flight.
    public mutating func finishEnable(
        _ attempt: EnableAttempt,
        nextStore: MCPMockStore,
        attached: Bool,
        browserClosed: Bool = false,
        allowsScripts: Bool
    ) -> FinishEnableResult {
        guard attached, allowsScripts, !browserClosed, epoch == attempt.startEpoch else {
            let effect = failEnable(attempt, attached: attached, browserClosed: browserClosed, allowsScripts: allowsScripts)
            return FinishEnableResult(committed: false, effect: effect)
        }
        fetchMayBeEnabled = false
        epoch &+= 1
        store = nextStore
        fetchEnabled = true
        return FinishEnableResult(committed: true, effect: .none)
    }

    /// Recovers Chromium's Fetch state after a failed, cancelled, timed-out, or invalidated `Fetch.enable` call.
    public mutating func failEnable(
        _ attempt: EnableAttempt,
        attached: Bool,
        browserClosed: Bool,
        allowsScripts: Bool
    ) -> Effect {
        if attempt.hadPreviousFetch, attached, !browserClosed, epoch == attempt.startEpoch, allowsScripts,
           let previousParams = attempt.previousParams {
            fetchMayBeEnabled = false
            dispatchID &+= 1
            return .restoreEnable(previousParams)
        }
        if epoch != attempt.startEpoch, !store.rules.isEmpty, attached, !browserClosed, allowsScripts {
            // A concurrent clearOwner already dispatched Fetch.enable for the remaining rules.
            fetchMayBeEnabled = false
            return .none
        }
        if !store.rules.isEmpty {
            return clearAll(browserClosed: browserClosed)
        }
        fetchEnabled = false
        return forceDisable(browserClosed: browserClosed)
    }

    /// Handles an asynchronous error from a direct `Fetch.enable` restore or owner-update dispatch.
    @discardableResult
    public mutating func failRestoreEnable(dispatchID expectedDispatchID: UInt64, browserClosed: Bool = false) -> Effect {
        guard dispatchID == expectedDispatchID else { return .none }
        return clearAll(browserClosed: browserClosed)
    }

    /// Records an empty store before awaiting `Fetch.disable`; returns true when `Fetch.disable` must be sent.
    public mutating func beginDisable(nextStore: MCPMockStore) -> Bool {
        epoch &+= 1
        store = nextStore
        guard fetchEnabled || fetchMayBeEnabled else { return false }
        fetchEnabled = false
        fetchMayBeEnabled = true
        dispatchID &+= 1
        return true
    }

    /// Marks an awaited `Fetch.disable` as completed.
    public mutating func finishDisable() {
        fetchMayBeEnabled = false
    }

    /// Forces direct `Fetch.disable` cleanup if an awaited `Fetch.disable` call failed.
    public mutating func failDisable(browserClosed: Bool = false) -> Effect {
        forceDisable(browserClosed: browserClosed)
    }

    /// Clears all rules and requests `Fetch.disable` whenever Fetch was enabled or may have been enabled.
    @discardableResult
    public mutating func clearAll(browserClosed: Bool = false) -> Effect {
        epoch &+= 1
        store.clearAll()
        return forceDisable(browserClosed: browserClosed)
    }

    /// Removes only `owner`'s rules, returning `.disable` if none remain or `.restoreEnable` for remaining rules.
    @discardableResult
    public mutating func clearOwner(
        _ owner: UUID,
        attached: Bool,
        browserClosed: Bool,
        allowsScripts: Bool
    ) -> Effect {
        let removed = store.clear(ownerID: owner)
        guard removed > 0 else { return .none }
        epoch &+= 1
        if store.rules.isEmpty {
            return forceDisable(browserClosed: browserClosed)
        }
        if fetchEnabled, attached, !browserClosed, allowsScripts, let params = store.cdpEnableParams() {
            dispatchID &+= 1
            return .restoreEnable(params)
        }
        return clearAll(browserClosed: browserClosed)
    }

    /// Resolves `Fetch.requestPaused` only while Fetch is confirmed enabled, scripts are allowed, and rules exist.
    public func resolution(forURL urlString: String?, method: String, allowsScripts: Bool) -> MCPMock.Resolution {
        guard fetchEnabled, allowsScripts, !store.rules.isEmpty, let urlString else {
            return .continueRequest
        }
        return store.resolution(forURL: urlString, method: method)
    }

    private mutating func forceDisable(browserClosed: Bool) -> Effect {
        guard fetchEnabled || fetchMayBeEnabled else { return .none }
        fetchEnabled = false
        fetchMayBeEnabled = false
        dispatchID &+= 1
        return browserClosed ? .none : .disable
    }
}
