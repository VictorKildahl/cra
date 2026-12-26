import Foundation

/// Runtime-only, agent-tab scoped HTTP request/response header overrides for MCP (`browser_headers`).
/// Rules live purely in memory via Chromium DNR session rules (never written to disk) and clear when the session ends, on Take Over, Abort, or quit.
public enum BrowserHeaders {
    public static let disabledReason = "browser_headers is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages."
    public static let maxRules = 32
    public static let maxDomainsPerRule = 32
    public static let maxHeadersPerSide = 16
    public static let maxRuleIDLength = 64
    public static let maxURLFilterBytes = 512
    public static let maxHeaderNameBytes = 128
    public static let maxHeaderValueBytes = 4096

    /// DNR rule ID base kept strictly separate from `DesktopNetworkRules` (1...30_000).
    public static let dnrRuleIDStart = 100_000

    /// Seconds to wait for Chromium's filter worker to confirm `updateSessionRules` before reporting a timeout.
    /// Above 5 s to absorb cold MV3 worker startup and queued snapshot updates, while leaving headroom for
    /// sequential tab probes and IPC inside `MCPProtocol`'s 20 s default tool timeout.
    public static let dnrApplyTimeout: TimeInterval = 10.0

    /// Whether a tab's handoff has to wait for a header sync. An empty store isn't enough: a `clear` or Abort empties it
    /// before Chromium has dropped the rules, and a first `set` fills it only after Chromium has them.
    public static func handoffNeedsSync(hasRules: Bool, hasPushedRules: Bool, isSyncing: Bool) -> Bool {
        hasRules || hasPushedRules || isSyncing
    }

    public static let zeroScopedTabsWarning = "No active eligible Chromium tabs are currently attached to this session; rules are saved and will apply automatically once a tab opens, attaches, or navigates."

    /// Populates confirmation fields for an applied `browser_headers(action: "set")` response.
    /// Keeps `applied: true` even with zero scoped tabs so callers saving rules before `tab_open` still succeed,
    /// while surfacing an actionable warning until an eligible tab opens, attaches, or navigates.
    public static func decorateAppliedSetPayload(_ payload: inout [String: Any], scopedTabCount: Int) {
        let count = max(0, scopedTabCount)
        payload["applied"] = true
        payload["scopedTabCount"] = count
        if count == 0 {
            payload["warning"] = zeroScopedTabsWarning
        } else {
            payload.removeValue(forKey: "warning")
        }
    }

    public static let allowedActions = ["set", "list", "clear"]

    public static let defaultResourceTypes: [String] = [
        "main_frame", "sub_frame", "stylesheet", "script", "image", "font",
        "object", "xmlhttprequest", "ping", "csp_report", "media",
        "websocket", "webtransport", "webbundle", "other",
    ]

    /// Transport, credential, and security request headers blocked from agent modification.
    public static let forbiddenRequestHeaders: Set<String> = [
        "host", "content-length", "transfer-encoding", "connection",
        "keep-alive", "upgrade", "te",
        "cookie", "authorization", "proxy-authorization",
        "origin", "referer",
    ]

    public static let forbiddenRequestHeaderPrefixes: [String] = [
        "sec-",
    ]

    /// Transport, session-cookie, and browser security response headers blocked from agent modification.
    public static let forbiddenResponseHeaders: Set<String> = [
        "transfer-encoding", "connection", "keep-alive", "upgrade", "set-cookie",
        "content-security-policy", "content-security-policy-report-only",
        "access-control-expose-headers",
        "x-frame-options", "x-content-type-options", "permissions-policy", "strict-transport-security",
        "cross-origin-opener-policy", "cross-origin-embedder-policy", "cross-origin-resource-policy",
        "clear-site-data", "location", "refresh",
    ]

    public static let forbiddenResponseHeaderPrefixes: [String] = [
        "access-control-allow-",
    ]

    /// Credential headers never revealed in plaintext by `page_network` or conflict reports.
    public static let alwaysRedactedHeaders: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie",
        "x-api-key", "api-key", "x-auth-token", "x-csrf-token", "x-xsrf-token",
    ]

    public enum HeaderTarget: String, Codable, CaseIterable, Sendable {
        case request
        case response
    }

    public enum HeaderValue: Equatable, Hashable, Sendable {
        case set(String)
        case remove
    }

    public struct HeaderEntry: Equatable, Hashable, Sendable {
        public let name: String
        public let lowerName: String
        public let value: HeaderValue

        public init(name: String, value: HeaderValue) {
            self.name = name
            self.lowerName = name.lowercased()
            self.value = value
        }
    }

    /// One active runtime override rule (`domains == []` means match all HTTP/HTTPS hosts `*`).
    public struct Rule: Equatable, Sendable {
        public let id: String
        public let domains: [String]
        public let urlFilter: String?
        public let requestHeaders: [HeaderEntry]
        public let responseHeaders: [HeaderEntry]
        public let ownerID: UUID?
        public let agentName: String?
        public let sessionName: String?

        public init(
            id: String,
            domains: [String],
            urlFilter: String? = nil,
            requestHeaders: [HeaderEntry],
            responseHeaders: [HeaderEntry],
            ownerID: UUID? = nil,
            agentName: String? = nil,
            sessionName: String? = nil
        ) {
            self.id = id
            self.domains = domains
            self.urlFilter = urlFilter
            self.requestHeaders = requestHeaders
            self.responseHeaders = responseHeaders
            self.ownerID = ownerID
            self.agentName = agentName
            self.sessionName = sessionName
        }
    }

    public struct VisibleHeaders: Equatable, Sendable {
        public let request: Set<String>
        public let response: Set<String>

        public static let empty = VisibleHeaders()

        public init(request: Set<String> = [], response: Set<String> = []) {
            self.request = request
            self.response = response
        }
    }

    public struct Conflict: Equatable, Hashable, Sendable {
        public let target: HeaderTarget
        public let headerName: String
        public let expected: HeaderValue
        public let actual: String?
        public let url: String
        public let ruleID: String
        public let ownerID: UUID?

        public init(
            target: HeaderTarget,
            headerName: String,
            expected: HeaderValue,
            actual: String?,
            url: String,
            ruleID: String,
            ownerID: UUID? = nil
        ) {
            self.target = target
            self.headerName = headerName
            self.expected = expected
            self.actual = actual
            self.url = url
            self.ruleID = ruleID
            self.ownerID = ownerID
        }
    }

    public enum Notice: Equatable, Sendable {
        case conflict([Conflict], networkExtensions: [String])
        case abortedByUser
        case pausedByUser
        case resumedByUser
    }

    /// Responsive button compaction tier for `HeaderOverrideBannerView` based on pane width.
    public enum BannerLayoutTier: Equatable, Sendable {
        /// Wide pane (`>= 420 pt`): `[Abort] | [Pause / Resume] [Dismiss]` (all text labels).
        case full
        /// Medium split pane (`260..<420 pt`): `[Abort] | [Pause / Resume] [✕]` (icon Dismiss).
        case compactDismiss
        /// Narrow split pane (`< 260 pt`): `[Abort] [⏸/▶] [✕]` (icon Pause/Resume + icon Dismiss).
        case compactAll
    }

    public static func bannerLayoutTier(width: Double) -> BannerLayoutTier {
        if width >= 420 { return .full }
        if width >= 260 { return .compactDismiss }
        return .compactAll
    }

    public struct BannerSummary: Equatable, Sendable {
        public let ownerIDs: Set<UUID>
        public let ruleCount: Int
        public let agentName: String
        public let sessionNames: [String]
        public let headerNames: [String]
        public let isPaused: Bool
        public let hasConflict: Bool
        public let conflictSummary: String?
        public let detailLines: [String]

        public init(
            ownerIDs: Set<UUID> = [],
            ruleCount: Int,
            agentName: String,
            sessionNames: [String] = [],
            headerNames: [String],
            isPaused: Bool = false,
            hasConflict: Bool,
            conflictSummary: String?,
            detailLines: [String]
        ) {
            self.ownerIDs = ownerIDs
            self.ruleCount = ruleCount
            self.agentName = agentName
            self.sessionNames = sessionNames
            self.headerNames = headerNames
            self.isPaused = isPaused
            self.hasConflict = hasConflict
            self.conflictSummary = conflictSummary
            self.detailLines = detailLines
        }

        public var agentDisplayLabel: String {
            guard !sessionNames.isEmpty else { return agentName }
            return "\(agentName) (\(sessionNames.joined(separator: ", ")))"
        }

        public var compactScopeLabel: String {
            sessionNames.isEmpty ? agentName : sessionNames.joined(separator: ", ")
        }

        public func bannerText(for tier: BannerLayoutTier) -> String {
            let maxShown: Int
            switch tier {
            case .full: maxShown = 4
            case .compactDismiss: maxShown = 2
            case .compactAll: maxShown = 1
            }
            let headerList = headerNames.prefix(maxShown).joined(separator: ", ")
            let extraHeaders = headerNames.count > maxShown ? " +\(headerNames.count - maxShown)" : ""
            let headersPart = headerList.isEmpty ? "" : ": \(headerList)\(extraHeaders)"
            let ruleWord = ruleCount == 1 ? "rule" : "rules"
            switch tier {
            case .full:
                if isPaused {
                    return "Headers paused on this tab\(headersPart) · \(agentDisplayLabel)"
                }
                if hasConflict {
                    let detail = conflictSummary ?? "wire headers did not match"
                    return "Header conflict (\(detail)) · \(agentDisplayLabel) · \(ruleCount) \(ruleWord)"
                }
                return "Headers modified on this tab\(headersPart) · \(agentDisplayLabel)"
            case .compactDismiss:
                if isPaused {
                    return "Paused\(headersPart) · \(compactScopeLabel)"
                }
                if hasConflict {
                    return "Conflict\(headersPart) · \(compactScopeLabel)"
                }
                return "Headers\(headersPart) · \(compactScopeLabel)"
            case .compactAll:
                if isPaused {
                    return headerList.isEmpty ? "Paused" : "\(headerList)\(extraHeaders)"
                }
                if hasConflict {
                    return headerList.isEmpty ? "Conflict" : "Conflict: \(headerList)\(extraHeaders)"
                }
                return headerList.isEmpty ? "Headers" : "\(headerList)\(extraHeaders)"
            }
        }

        public var bannerToolTip: String {
            var lines: [String] = [
                isPaused ? "Status: Paused (headers are not being modified)" : "Status: Active (clears on session end)",
                "Agent: \(agentDisplayLabel)",
            ]
            if let conflictSummary, hasConflict, !isPaused {
                lines.append("Conflict: \(conflictSummary)")
            }
            lines.append(contentsOf: detailLines)
            return lines.joined(separator: "\n")
        }

        public var stripToolTip: String {
            let prefix = isPaused ? "Paused — header overrides suspended" : "Active header overrides (\(agentDisplayLabel))"
            let details = detailLines.joined(separator: "\n")
            if details.isEmpty {
                return "\(prefix)\nClick to expand banner"
            }
            return "\(prefix)\n\(details)\nClick to expand banner"
        }
    }

    public struct Failure: Error, LocalizedError, Equatable, Sendable {
        public let message: String
        public var errorDescription: String? { message }

        public init(message: String) {
            self.message = message
        }
    }

    // MARK: - DNR Schema


    // MARK: - Validation & Domain Parsing

    /// Normalizes a domain pattern (`*`, `*.com`, `*.example.com`, `https://api.example.com:8443/v1`, `localhost`).
    /// Returns `nil` for invalid syntax; returns `""` to represent the global wildcard `*`.
    public static func normalizeDomainToken(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }
        if s == "*" || s == "*.*" || s == "*://*/*" || s == "http://*/*" || s == "https://*/*" {
            return ""
        }
        if let range = s.range(of: "://") {
            let scheme = s[..<range.lowerBound]
            guard scheme == "http" || scheme == "https" else { return nil }
            s = String(s[range.upperBound...])
        }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if let query = s.firstIndex(of: "?") { s = String(s[..<query]) }
        if let frag = s.firstIndex(of: "#") { s = String(s[..<frag]) }
        guard !s.contains("@") else { return nil }

        if s == "*" || s == "*.*" { return "" }
        if s.hasPrefix("*.") {
            s = String(s.dropFirst(2))
        } else if s.hasPrefix(".") {
            s = String(s.dropFirst())
        }
        if s.hasPrefix("[") {
            guard let close = s.firstIndex(of: "]") else { return nil }
            let inside = String(s[s.index(after: s.startIndex)..<close])
            let after = s[s.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":"), !after.dropFirst().isEmpty,
                      after.dropFirst().allSatisfy(\.isNumber) else { return nil }
            }
            return inside == "::1" ? "::1" : nil
        }
        if let colon = s.lastIndex(of: ":") {
            let port = s[s.index(after: colon)...]
            guard !port.isEmpty, port.allSatisfy(\.isNumber) else { return nil }
            s = String(s[..<colon])
        }
        while s.hasSuffix(".") { s.removeLast() }
        guard !s.isEmpty, !s.contains("*"), !s.contains("..") else { return nil }
        guard s.utf8.count <= 253 else { return nil }
        let labels = s.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return nil }
        for label in labels {
            guard !label.isEmpty, label.count <= 63 else { return nil }
            guard !label.hasPrefix("-"), !label.hasSuffix("-") else { return nil }
            guard label.unicodeScalars.allSatisfy({ sc in
                (sc >= "a" && sc <= "z") || (sc >= "0" && sc <= "9") || sc == "-"
            }) else { return nil }
        }
        return s
    }

    public static let missingDomainsMessage = "domains is required for action \"set\" (pass [\"*\"] to apply to all sites, or explicit host patterns like [\"*.example.com\"])."

    /// Normalizes a non-empty `domains` argument; containing `*` resolves to `[]` (global match).
    public static func normalizeDomains(_ raw: [String]?) -> Result<[String], Failure> {
        guard let raw, !raw.isEmpty else { return .failure(Failure(message: missingDomainsMessage)) }
        guard raw.count <= maxDomainsPerRule else {
            return .failure(Failure(message: "At most \(maxDomainsPerRule) domains are allowed per rule."))
        }
        var hasWildcard = false
        var out: [String] = []
        var seen = Set<String>()
        for token in raw {
            guard let norm = normalizeDomainToken(token) else {
                return .failure(Failure(message: "Invalid domain \"\(token)\"."))
            }
            if norm.isEmpty {
                hasWildcard = true
            } else if seen.insert(norm).inserted {
                out.append(norm)
            }
        }
        return .success(hasWildcard ? [] : out)
    }

    /// Validates an HTTP header name against RFC 7230 token characters.
    public static func validateHeaderName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxHeaderNameBytes else { return nil }
        for scalar in trimmed.unicodeScalars {
            guard scalar.isASCII else { return nil }
            let v = scalar.value
            let isAlphaNum = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            let isPunct = "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar)
            guard isAlphaNum || isPunct else { return nil }
        }
        return trimmed
    }

    /// Validates an HTTP header value (no CR, LF, NUL, or control chars; bounded bytes).
    public static func validateHeaderValue(_ raw: String) -> String? {
        guard raw.utf8.count <= maxHeaderValueBytes else { return nil }
        for scalar in raw.unicodeScalars {
            if scalar == "\r" || scalar == "\n" || scalar == "\0" { return nil }
            if scalar.value < 0x20 && scalar != "\t" { return nil }
            if scalar.value == 0x7F { return nil }
        }
        return raw
    }

    public static func isForbiddenHeaderName(_ lowerName: String, target: HeaderTarget) -> Bool {
        switch target {
        case .request:
            return forbiddenRequestHeaders.contains(lowerName)
                || forbiddenRequestHeaderPrefixes.contains(where: { lowerName.hasPrefix($0) })
        case .response:
            return forbiddenResponseHeaders.contains(lowerName)
                || forbiddenResponseHeaderPrefixes.contains(where: { lowerName.hasPrefix($0) })
        }
    }

    // MARK: - MCP Argument Validation

    private static let allowedKeys: Set<String> = [
        "action", "id", "domains", "urlFilter", "requestHeaders", "responseHeaders",
    ]

    public static func problem(arguments: [String: Any]) -> String? {
        for key in arguments.keys where !allowedKeys.contains(key) {
            return "browser_headers has no argument \(key)."
        }
        guard let rawAction = arguments["action"] else { return "browser_headers needs action." }
        guard let action = rawAction as? String, allowedActions.contains(action) else {
            return "action must be set, list, or clear."
        }
        switch action {
        case "list":
            let extra = arguments.keys.filter { $0 != "action" }
            return extra.isEmpty ? nil : "browser_headers list accepts no extra arguments."
        case "clear":
            return clearProblem(arguments: arguments)
        case "set":
            return setProblem(arguments: arguments)
        default:
            return "action must be set, list, or clear."
        }
    }

    private static func clearProblem(arguments: [String: Any]) -> String? {
        let allowed: Set<String> = ["action", "id"]
        if let extra = arguments.keys.first(where: { !allowed.contains($0) }) {
            return "browser_headers clear has no argument \(extra)."
        }
        if let rawID = arguments["id"] {
            guard let id = rawID as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  id.count <= maxRuleIDLength else {
                return "id must be a non-empty string up to \(maxRuleIDLength) characters."
            }
        }
        return nil
    }

    private static func setProblem(arguments: [String: Any]) -> String? {
        for key in arguments.keys where !allowedKeys.contains(key) {
            return "browser_headers has no argument \(key)."
        }
        if let rawID = arguments["id"] {
            guard let id = rawID as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  id.count <= maxRuleIDLength else {
                return "id must be a non-empty string up to \(maxRuleIDLength) characters."
            }
        }
        guard let rawDomains = arguments["domains"] else {
            return missingDomainsMessage
        }
        guard let domains = rawDomains as? [String] else {
            return "domains must be an array of domain strings (or [\"*\"])."
        }
        if case .failure(let err) = normalizeDomains(domains) {
            return err.message
        }
        if let rawFilter = arguments["urlFilter"] {
            guard let filter = rawFilter as? String else { return "urlFilter must be a string." }
            let trimmed = filter.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.utf8.count > maxURLFilterBytes {
                return "urlFilter must be at most \(maxURLFilterBytes) bytes."
            }
            if !trimmed.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 0x20 && $0.value != 0x7F }) {
                return "urlFilter must contain printable ASCII characters."
            }
        }
        let hasReq = arguments["requestHeaders"] != nil
        let hasResp = arguments["responseHeaders"] != nil
        guard hasReq || hasResp else {
            return "browser_headers set needs requestHeaders or responseHeaders."
        }
        var total = 0
        if let rawReq = arguments["requestHeaders"] {
            switch parseHeaderEntries(rawReq, target: .request) {
            case .failure(let err): return err.message
            case .success(let list): total += list.count
            }
        }
        if let rawResp = arguments["responseHeaders"] {
            switch parseHeaderEntries(rawResp, target: .response) {
            case .failure(let err): return err.message
            case .success(let list): total += list.count
            }
        }
        guard total > 0 else {
            return "Provide at least one entry in requestHeaders or responseHeaders."
        }
        return nil
    }

    static func parseHeaderEntries(_ raw: Any, target: HeaderTarget) -> Result<[HeaderEntry], Failure> {
        guard let dict = raw as? [String: Any] else {
            return .failure(Failure(message: "\(target.rawValue)Headers must be an object mapping header names to strings or null."))
        }
        guard dict.count <= maxHeadersPerSide else {
            return .failure(Failure(message: "At most \(maxHeadersPerSide) \(target.rawValue)Headers are allowed per rule."))
        }
        var seen = Set<String>()
        var out: [HeaderEntry] = []
        for rawName in dict.keys.sorted() {
            guard let name = validateHeaderName(rawName) else {
                return .failure(Failure(message: "Invalid \(target.rawValue) header name \"\(rawName)\"."))
            }
            let lower = name.lowercased()
            if isForbiddenHeaderName(lower, target: target) {
                return .failure(Failure(message: "Header \"\(name)\" is blocked on \(target.rawValue)s and cannot be modified for security and protocol integrity."))
            }
            guard seen.insert(lower).inserted else {
                return .failure(Failure(message: "Duplicate \(target.rawValue) header \"\(name)\"."))
            }
            let rawValue = dict[rawName]!
            if rawValue is NSNull {
                out.append(HeaderEntry(name: name, value: .remove))
            } else if let str = rawValue as? String {
                guard let valid = validateHeaderValue(str) else {
                    return .failure(Failure(message: "Invalid value for header \"\(name)\"."))
                }
                out.append(HeaderEntry(name: name, value: .set(valid)))
            } else {
                return .failure(Failure(message: "\(target.rawValue)Headers[\"\(name)\"] must be a string or null."))
            }
        }
        return .success(out)
    }

    // MARK: - Runtime Store

    /// Which sessions' requests are checked for conflicts. Resume counts a session as active at once, but
    /// Chromium gets the rules back a moment later: a request in between goes out unchanged, and that isn't a conflict.
    public struct ConflictWatch: Equatable, Sendable {
        private var resumes: [UUID: Int] = [:]
        private var lastResume = 0

        public init() {}

        /// The user resumed `owners`; pass the returned number to `rulesAreBack` once Chromium has answered.
        public mutating func resumed(_ owners: Set<UUID>) -> Int {
            lastResume += 1
            for owner in owners { resumes[owner] = lastResume }
            return lastResume
        }

        /// A session paused and resumed again since keeps waiting for its own, newer answer.
        public mutating func rulesAreBack(after resume: Int) {
            resumes = resumes.filter { $0.value != resume }
        }

        public func checked(_ tabOwners: Set<UUID>, paused: Set<UUID>) -> Set<UUID> {
            tabOwners.subtracting(paused).filter { resumes[$0] == nil }
        }
    }

    public struct Store: Equatable, Sendable {
        public private(set) var rules: [Rule] = []

        public init() {}

        public var isEmpty: Bool { rules.isEmpty }

        public mutating func set(
            arguments: [String: Any],
            ownerID: UUID?,
            agentName: String?,
            sessionName: String? = nil
        ) -> Result<[String: Any], Failure> {
            if let issue = BrowserHeaders.setProblem(arguments: arguments) {
                return .failure(Failure(message: issue))
            }
            let id = (arguments["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "default"
            let domains: [String]
            switch BrowserHeaders.normalizeDomains(arguments["domains"] as? [String]) {
            case .failure(let err): return .failure(err)
            case .success(let d): domains = d
            }
            let trimmedFilter = (arguments["urlFilter"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let urlFilter = (trimmedFilter?.isEmpty == false) ? trimmedFilter : nil

            let reqEntries: [HeaderEntry]
            if let rawReq = arguments["requestHeaders"] {
                switch BrowserHeaders.parseHeaderEntries(rawReq, target: .request) {
                case .failure(let err): return .failure(err)
                case .success(let list): reqEntries = list
                }
            } else {
                reqEntries = []
            }
            let respEntries: [HeaderEntry]
            if let rawResp = arguments["responseHeaders"] {
                switch BrowserHeaders.parseHeaderEntries(rawResp, target: .response) {
                case .failure(let err): return .failure(err)
                case .success(let list): respEntries = list
                }
            } else {
                respEntries = []
            }

            let trimmedSession = sessionName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedSession = (trimmedSession?.isEmpty == false) ? trimmedSession : nil
            let rule = Rule(
                id: id,
                domains: domains,
                urlFilter: urlFilter,
                requestHeaders: reqEntries,
                responseHeaders: respEntries,
                ownerID: ownerID,
                agentName: agentName,
                sessionName: normalizedSession
            )
            if let idx = rules.firstIndex(where: { $0.id == id && $0.ownerID == ownerID }) {
                rules[idx] = rule
            } else {
                guard rules.count < BrowserHeaders.maxRules else {
                    return .failure(Failure(message: "At most \(BrowserHeaders.maxRules) browser header rules are supported."))
                }
                rules.append(rule)
            }
            let ownerCount = ownerID.map { id in rules.filter { $0.ownerID == id }.count } ?? rules.count
            return .success([
                "scope": "agent_tabs",
                "clearsOnSessionEnd": true,
                "clearsOnQuit": true,
                "rule": Self.rulePayload(rule),
                "ruleCount": ownerCount,
            ])
        }

        public func rules(for ownerID: UUID?) -> [Rule] {
            guard let ownerID else { return rules }
            return rules.filter { $0.ownerID == ownerID }
        }

        public func hasRules(for ownerID: UUID) -> Bool {
            rules.contains { $0.ownerID == ownerID }
        }

        public func hasRules(forAny owners: Set<UUID>) -> Bool {
            guard !owners.isEmpty else { return false }
            return rules.contains { $0.ownerID.map(owners.contains) == true }
        }

        public func activeRules(excludingPaused pausedOwners: Set<UUID>) -> [Rule] {
            guard !pausedOwners.isEmpty else { return rules }
            return rules.filter { rule in
                guard let ownerID = rule.ownerID else { return true }
                return !pausedOwners.contains(ownerID)
            }
        }

        public func hasActiveRules(forAny owners: Set<UUID>, excludingPaused pausedOwners: Set<UUID>) -> Bool {
            let effectiveOwners = owners.subtracting(pausedOwners)
            return hasRules(forAny: effectiveOwners)
        }

        /// Intersects `owners` with the set of owners that currently still have rules in the store.
        public func prunedOwners(_ owners: Set<UUID>) -> Set<UUID> {
            guard !owners.isEmpty else { return [] }
            let liveOwners = Set(rules.compactMap(\.ownerID))
            return owners.intersection(liveOwners)
        }

        public func listPayload(
            for ownerID: UUID? = nil,
            conflicts: [Conflict] = [],
            isPaused: Bool = false,
            scopedTabCount: Int? = nil
        ) -> [String: Any] {
            let scopedRules = rules(for: ownerID)
            let scopedConflicts = isPaused ? [] : (ownerID.map { id in conflicts.filter { $0.ownerID == id } } ?? conflicts)
            var out: [String: Any] = [
                "scope": "agent_tabs",
                "clearsOnSessionEnd": true,
                "clearsOnQuit": true,
                "ruleCount": scopedRules.count,
                "rules": scopedRules.map(Self.rulePayload),
            ]
            if let scopedTabCount {
                out["scopedTabCount"] = max(0, scopedTabCount)
            }
            if isPaused {
                out["paused"] = true
            }
            if !scopedConflicts.isEmpty {
                out["conflicts"] = scopedConflicts.map(Self.conflictPayload)
            }
            return out
        }

        public mutating func clear(arguments: [String: Any], ownerID: UUID? = nil) -> Result<[String: Any], Failure> {
            if let issue = BrowserHeaders.clearProblem(arguments: arguments) {
                return .failure(Failure(message: issue))
            }
            let before = rules.count
            if let rawID = arguments["id"] as? String {
                let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                rules.removeAll { $0.id == id && (ownerID == nil || $0.ownerID == ownerID) }
            } else if let ownerID {
                rules.removeAll { $0.ownerID == ownerID }
            } else {
                rules.removeAll()
            }
            let removed = before - rules.count
            let remaining = rules(for: ownerID).count
            return .success(["removed": removed, "ruleCount": remaining])
        }

        @discardableResult
        public mutating func clearOwner(_ ownerID: UUID) -> Int {
            let before = rules.count
            rules.removeAll { $0.ownerID == ownerID }
            return before - rules.count
        }

        @discardableResult
        public mutating func removeRule(id: String, ownerID: UUID) -> Bool {
            let before = rules.count
            rules.removeAll { $0.id == id && $0.ownerID == ownerID }
            return rules.count != before
        }

        public mutating func clearAll() {
            rules.removeAll()
        }

        public func matchingRules(forURL urlString: String, owners: Set<UUID>? = nil) -> [Rule] {
            rules.filter { rule in
                if let owners {
                    guard let ownerID = rule.ownerID, owners.contains(ownerID) else { return false }
                }
                return BrowserHeaders.rule(rule, matchesURL: urlString)
            }
        }

        /// Side-specific unredaction: setting a request header only reveals that request header, never a same-named response header.
        public func visibleHeaders(
            forURL urlString: String,
            owners: Set<UUID>? = nil,
            excludingPaused pausedOwners: Set<UUID> = []
        ) -> VisibleHeaders {
            let effectiveOwners = owners?.subtracting(pausedOwners)
            if let effectiveOwners, effectiveOwners.isEmpty { return .empty }
            var reqNames = Set<String>()
            var respNames = Set<String>()
            let matched = matchingRules(forURL: urlString, owners: effectiveOwners).filter { rule in
                guard let ownerID = rule.ownerID else { return true }
                return !pausedOwners.contains(ownerID)
            }
            for rule in matched {
                for entry in rule.requestHeaders {
                    if case .set = entry.value,
                       !BrowserHeaders.alwaysRedactedHeaders.contains(entry.lowerName),
                       !BrowserHeaders.isForbiddenHeaderName(entry.lowerName, target: .request) {
                        reqNames.insert(entry.lowerName)
                    }
                }
                for entry in rule.responseHeaders {
                    if case .set = entry.value,
                       !BrowserHeaders.alwaysRedactedHeaders.contains(entry.lowerName),
                       !BrowserHeaders.isForbiddenHeaderName(entry.lowerName, target: .response) {
                        respNames.insert(entry.lowerName)
                    }
                }
            }
            return VisibleHeaders(request: reqNames, response: respNames)
        }

        public func bannerSummary(
            for owners: Set<UUID>? = nil,
            pausedOwners: Set<UUID> = [],
            conflicts: [Conflict]
        ) -> BannerSummary? {
            let scopedRules: [Rule]
            if let owners {
                guard !owners.isEmpty else { return nil }
                scopedRules = rules.filter { $0.ownerID.map(owners.contains) == true }
            } else {
                scopedRules = rules
            }
            guard !scopedRules.isEmpty else { return nil }

            let ruleOwners = Set(scopedRules.compactMap(\.ownerID))
            let isPaused = !ruleOwners.isEmpty && ruleOwners.isSubset(of: pausedOwners)

            let agents = Array(NSOrderedSet(array: scopedRules.compactMap { $0.agentName }.filter { !$0.isEmpty })) as? [String] ?? []
            let agentLabel = agents.isEmpty ? "Agent" : agents.joined(separator: ", ")

            let sessionNames = Array(NSOrderedSet(array: scopedRules.compactMap { $0.sessionName }.filter { !$0.isEmpty })) as? [String] ?? []

            var seenHeaders = Set<String>()
            var headerNames: [String] = []
            for rule in scopedRules {
                for entry in rule.requestHeaders + rule.responseHeaders {
                    if seenHeaders.insert(entry.lowerName).inserted {
                        headerNames.append(entry.name)
                    }
                }
            }

            var detailLines: [String] = []
            for rule in scopedRules {
                let targetLabel = rule.domains.isEmpty ? "*" : rule.domains.joined(separator: ", ")
                let filterLabel = rule.urlFilter.map { " (\($0))" } ?? ""
                let req = rule.requestHeaders.map { e -> String in
                    switch e.value {
                    case .set(let v): return "\(e.name)=\(v)"
                    case .remove: return "-\(e.name)"
                    }
                }
                let resp = rule.responseHeaders.map { e -> String in
                    switch e.value {
                    case .set(let v): return "resp:\(e.name)=\(v)"
                    case .remove: return "-resp:\(e.name)"
                    }
                }
                detailLines.append("[\(rule.id)] \(targetLabel)\(filterLabel): \((req + resp).joined(separator: ", "))")
            }

            let scopedConflicts: [Conflict]
            if isPaused {
                scopedConflicts = []
            } else {
                scopedConflicts = conflicts.filter { conflict in
                    if let ownerID = conflict.ownerID {
                        if pausedOwners.contains(ownerID) { return false }
                        if let owners, !owners.contains(ownerID) { return false }
                    } else if owners != nil {
                        return false
                    }
                    return true
                }
            }

            let conflictSummary: String?
            if let first = scopedConflicts.first {
                let extra = scopedConflicts.count > 1 ? " (+\(scopedConflicts.count - 1) more)" : ""
                conflictSummary = "\(first.headerName) was overridden/blocked\(extra)"
            } else {
                conflictSummary = nil
            }

            return BannerSummary(
                ownerIDs: ruleOwners,
                ruleCount: scopedRules.count,
                agentName: agentLabel,
                sessionNames: sessionNames,
                headerNames: headerNames,
                isPaused: isPaused,
                hasConflict: !scopedConflicts.isEmpty,
                conflictSummary: conflictSummary,
                detailLines: detailLines
            )
        }

        private static func rulePayload(_ rule: Rule) -> [String: Any] {
            var req: [String: Any] = [:]
            for e in rule.requestHeaders {
                switch e.value {
                case .set(let v): req[e.name] = v
                case .remove: req[e.name] = NSNull()
                }
            }
            var resp: [String: Any] = [:]
            for e in rule.responseHeaders {
                switch e.value {
                case .set(let v): resp[e.name] = v
                case .remove: resp[e.name] = NSNull()
                }
            }
            var out: [String: Any] = [
                "id": rule.id,
                "domains": rule.domains.isEmpty ? ["*"] : rule.domains,
            ]
            if let filter = rule.urlFilter { out["urlFilter"] = filter }
            if !req.isEmpty { out["requestHeaders"] = req }
            if !resp.isEmpty { out["responseHeaders"] = resp }
            return out
        }

        private static func conflictPayload(_ c: Conflict) -> [String: Any] {
            var out: [String: Any] = [
                "target": c.target.rawValue,
                "header": c.headerName,
                "url": c.url,
                "ruleId": c.ruleID,
            ]
            switch c.expected {
            case .set(let v): out["expected"] = v
            case .remove: out["expected"] = NSNull()
            }
            if let actual = c.actual { out["actual"] = actual }
            return out
        }
    }

}
