import Foundation

/// Chromium DNR compilation, domain/URL matching, wire conflict detection, and agent notices for `BrowserHeaders`.
extension BrowserHeaders {
    private static let httpOWS = CharacterSet(charactersIn: " \t")

    public struct DNRModifyHeadersRule: Codable, Equatable, Sendable {
        public struct HeaderOp: Codable, Equatable, Sendable {
            public let header: String
            public let operation: String
            public let value: String?

            public init(header: String, operation: String, value: String?) {
                self.header = header
                self.operation = operation
                self.value = value
            }

            private enum CodingKeys: String, CodingKey {
                case header, operation, value
            }

            public func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(header, forKey: .header)
                try container.encode(operation, forKey: .operation)
                // Chrome DNR rejects `remove` entries that include a `value` key.
                if operation != "remove" {
                    try container.encode(value ?? "", forKey: .value)
                }
            }
        }

        public struct Action: Codable, Equatable, Sendable {
            public let type: String
            public let requestHeaders: [HeaderOp]?
            public let responseHeaders: [HeaderOp]?

            public init(
                type: String = "modifyHeaders",
                requestHeaders: [HeaderOp]? = nil,
                responseHeaders: [HeaderOp]? = nil
            ) {
                self.type = type
                self.requestHeaders = requestHeaders
                self.responseHeaders = responseHeaders
            }
        }

        public struct Condition: Codable, Equatable, Sendable {
            public let requestDomains: [String]?
            public let urlFilter: String?
            public let resourceTypes: [String]

            public init(
                requestDomains: [String]?,
                urlFilter: String? = nil,
                resourceTypes: [String] = BrowserHeaders.defaultResourceTypes
            ) {
                self.requestDomains = requestDomains
                self.urlFilter = urlFilter
                self.resourceTypes = resourceTypes
            }
        }

        public let id: Int
        public let priority: Int
        public let action: Action
        public let condition: Condition

        public init(id: Int, priority: Int = 100, action: Action, condition: Condition) {
            self.id = id
            self.priority = priority
            self.action = action
            self.condition = condition
        }
    }

    // MARK: - DNR Compilation

    /// Compiles active runtime rules into Chromium DNR `modifyHeaders` dynamic rules.
    public static func compileDNR(rules: [Rule]) -> [DNRModifyHeadersRule] {
        var compiled: [DNRModifyHeadersRule] = []
        for (index, rule) in rules.enumerated() {
            let reqOps = rule.requestHeaders.map { entry -> DNRModifyHeadersRule.HeaderOp in
                switch entry.value {
                case .set(let val): return DNRModifyHeadersRule.HeaderOp(header: entry.name, operation: "set", value: val)
                case .remove: return DNRModifyHeadersRule.HeaderOp(header: entry.name, operation: "remove", value: nil)
                }
            }
            let respOps = rule.responseHeaders.map { entry -> DNRModifyHeadersRule.HeaderOp in
                switch entry.value {
                case .set(let val): return DNRModifyHeadersRule.HeaderOp(header: entry.name, operation: "set", value: val)
                case .remove: return DNRModifyHeadersRule.HeaderOp(header: entry.name, operation: "remove", value: nil)
                }
            }
            guard !reqOps.isEmpty || !respOps.isEmpty else { continue }
            let condition = DNRModifyHeadersRule.Condition(
                requestDomains: rule.domains.isEmpty ? nil : rule.domains,
                urlFilter: rule.urlFilter,
                resourceTypes: defaultResourceTypes
            )
            let action = DNRModifyHeadersRule.Action(
                requestHeaders: reqOps.isEmpty ? nil : reqOps,
                responseHeaders: respOps.isEmpty ? nil : respOps
            )
            compiled.append(DNRModifyHeadersRule(
                id: dnrRuleIDStart + compiled.count,
                priority: 100 + min(index, 900),
                action: action,
                condition: condition
            ))
        }
        return compiled
    }

    // MARK: - URL Matching & Wire Conflict Detection

    public static func host(_ host: String, matchesDomain domain: String) -> Bool {
        let lowerHost = host.lowercased()
        let lowerDomain = domain.lowercased()
        return lowerHost == lowerDomain || lowerHost.hasSuffix("." + lowerDomain)
    }

    public static func rule(_ rule: Rule, matchesURL urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = url.host?.lowercased(), !rawHost.isEmpty else {
            return false
        }
        if !rule.domains.isEmpty && !rule.domains.contains(where: { host(rawHost, matchesDomain: $0) }) {
            return false
        }
        if let filter = rule.urlFilter, !filter.isEmpty {
            return matchesDNRURLFilter(filter, url: urlString)
        }
        return true
    }

    static func matchesDNRURLFilter(_ filter: String, url: String) -> Bool {
        var pattern = filter
        if pattern.hasPrefix("||") {
            pattern = "*://" + String(pattern.dropFirst(2))
        }
        let anchoredStart = pattern.hasPrefix("|")
        if anchoredStart { pattern = String(pattern.dropFirst()) }
        let anchoredEnd = pattern.hasSuffix("|")
        if anchoredEnd { pattern = String(pattern.dropLast()) }

        var regex = "^" + (anchoredStart ? "" : ".*")
        for ch in pattern {
            switch ch {
            case "*": regex += ".*"
            case "^": regex += #"(?:[^\w\-.%]|$)"#
            default: regex += NSRegularExpression.escapedPattern(for: String(ch))
            }
        }
        regex += anchoredEnd ? "$" : ".*"
        return url.range(of: regex, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Compares actual wire-level headers from CDP `ExtraInfo` events against expected headers for `url`.
    /// Detects headers that were not applied, dropped, or overwritten by external extensions/proxies.
    public static func detectConflicts(
        target: HeaderTarget,
        wireHeaders rawWire: [String: Any],
        url: String,
        rules: [Rule]
    ) -> [Conflict] {
        let matched = rules.filter { rule($0, matchesURL: url) }
        guard !matched.isEmpty else { return [] }

        var expected: [String: (entry: HeaderEntry, ruleID: String)] = [:]
        var orderedKeys: [String] = []
        for rule in matched {
            let entries = target == .request ? rule.requestHeaders : rule.responseHeaders
            for entry in entries {
                if expected[entry.lowerName] == nil {
                    orderedKeys.append(entry.lowerName)
                }
                expected[entry.lowerName] = (entry, rule.id)
            }
        }
        guard !orderedKeys.isEmpty else { return [] }

        var actualByLower: [String: String] = [:]
        for (rawKey, rawVal) in rawWire {
            let trimmedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedKey.isEmpty || trimmedKey.hasPrefix(":") { continue }
            let lower = trimmedKey.lowercased()
            let strVal: String
            if let s = rawVal as? String { strVal = s }
            else if let n = rawVal as? NSNumber { strVal = n.stringValue }
            else { continue }
            if let existing = actualByLower[lower] {
                actualByLower[lower] = existing + ", " + strVal
            } else {
                actualByLower[lower] = strVal
            }
        }

        let scrubbedURL = redactURL(url)
        var conflicts: [Conflict] = []
        for lower in orderedKeys {
            guard let (entry, ruleID) = expected[lower] else { continue }
            let actual = actualByLower[lower]
            switch entry.value {
            case .set(let expectedValue):
                let actualTrimmed = actual?.trimmingCharacters(in: httpOWS)
                let expectedTrimmed = expectedValue.trimmingCharacters(in: httpOWS)
                if actualTrimmed != expectedTrimmed {
                    let safeActual = actual.map { alwaysRedactedHeaders.contains(lower) ? "…" : $0 }
                    conflicts.append(Conflict(
                        target: target,
                        headerName: entry.name,
                        expected: .set(expectedValue),
                        actual: safeActual,
                        url: scrubbedURL,
                        ruleID: ruleID
                    ))
                }
            case .remove:
                if let actual {
                    let safeActual = alwaysRedactedHeaders.contains(lower) ? "…" : actual
                    conflicts.append(Conflict(
                        target: target,
                        headerName: entry.name,
                        expected: .remove,
                        actual: safeActual,
                        url: scrubbedURL,
                        ruleID: ruleID
                    ))
                }
            }
        }
        return conflicts
    }

    private static func redactURL(_ raw: String) -> String {
        guard var components = URLComponents(string: raw) else {
            return String(raw.prefix(200))
        }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.string ?? String(raw.prefix(200))
    }

    /// Formats a conflict or user-abort notice appended on the agent's next tool response.
    public static func formatNotice(_ notice: Notice) -> String {
        switch notice {
        case .abortedByUser:
            return "[browser_headers notice] User clicked Abort on the browser header-override banner and cleared all active header overrides. Re-apply with browser_headers if needed."
        case .conflict(let conflicts, let networkExtensions):
            var lines: [String] = [
                "[browser_headers conflict warning] Observed wire-level headers did not match active browser_headers rules (likely overwritten or blocked by another extension or proxy):"
            ]
            for c in conflicts.prefix(8) {
                let exp: String
                switch c.expected {
                case .set(let v): exp = "\"\(v)\""
                case .remove: exp = "<removed>"
                }
                let act = c.actual.map { "\"\($0)\"" } ?? "<missing>"
                lines.append("- [\(c.target.rawValue)] \(c.headerName) on \(c.url) (rule \"\(c.ruleID)\"): expected \(exp), actual \(act)")
            }
            if conflicts.count > 8 {
                lines.append("- ... and \(conflicts.count - 8) more mismatch(es).")
            }
            if !networkExtensions.isEmpty {
                lines.append("Enabled network-capable extensions in this profile: \(networkExtensions.joined(separator: ", ")).")
            }
            return lines.joined(separator: "\n")
        }
    }
}
