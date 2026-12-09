import Darwin
import Foundation

public enum ProxyScheme: String, Codable, Equatable, Sendable, CaseIterable {
    case http
    case https
    case socks4
    case socks5

    public var supportsCredentials: Bool {
        self == .http || self == .https
    }
}

public enum ProxyValidationError: Error, Equatable, Sendable {
    case emptyHost
    case invalidHost
    case invalidPort
    case credentialsUnsupported
    case invalidUsername
    case invalidBypassEntry
}

public struct ProfileNetworkConfiguration: Codable, Equatable, Sendable {
    public var scheme: ProxyScheme
    public var host: String
    public var port: Int
    public var username: String?
    public var bypassList: [String]

    public init(scheme: ProxyScheme, host: String, port: Int, username: String? = nil, bypassList: [String] = []) throws {
        guard port >= 1 && port <= 65_535 else { throw ProxyValidationError.invalidPort }
        guard !host.isEmpty else { throw ProxyValidationError.emptyHost }
        guard username == nil || scheme.supportsCredentials else { throw ProxyValidationError.credentialsUnsupported }
        if let username {
            guard !username.isEmpty, !username.contains(where: { $0 == ":" || $0.isNewline || $0.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) }) else {
                throw ProxyValidationError.invalidUsername
            }
        }
        guard let canonicalHost = Self.canonicalHost(host) else { throw ProxyValidationError.invalidHost }
        guard bypassList.allSatisfy(Self.isValidBypassEntry) else { throw ProxyValidationError.invalidBypassEntry }

        self.scheme = scheme
        self.host = canonicalHost
        self.port = port
        self.username = username
        self.bypassList = bypassList
    }

    private enum CodingKeys: String, CodingKey {
        case scheme
        case host
        case port
        case username
        case bypassList
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            scheme: container.decode(ProxyScheme.self, forKey: .scheme),
            host: container.decode(String.self, forKey: .host),
            port: container.decode(Int.self, forKey: .port),
            username: container.decodeIfPresent(String.self, forKey: .username),
            bypassList: container.decodeIfPresent([String].self, forKey: .bypassList) ?? []
        )
    }

    public var chromiumServer: String {
        let authority = "\(host):\(port)"
        switch scheme {
        case .http:
            return authority
        case .https:
            return "https://\(authority)"
        case .socks4:
            return "socks4://\(authority)"
        case .socks5:
            return "socks5://\(authority)"
        }
    }

    public var chromiumPreferenceJSON: String {
        var object: [String: Any] = [
            "mode": "fixed_servers",
            "server": chromiumServer,
        ]
        if !bypassList.isEmpty {
            object["bypass_list"] = bypassList.joined(separator: ",")
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    /// Chromium's most private WebRTC routing policy. A fixed HTTP or SOCKS proxy does not by itself
    /// stop WebRTC from offering a non-proxied UDP candidate, which can expose the machine's direct
    /// public address while every page request uses the profile's proxy.
    public var webRTCIPHandlingPolicy: String {
        "disable_non_proxied_udp"
    }

    public var logSummary: String {
        "\(scheme.rawValue) \(host):\(port)"
    }

    private static func isValidBypassEntry(_ entry: String) -> Bool {
        !entry.isEmpty && !entry.contains(where: {
            $0.isWhitespace || $0.isNewline || $0 == "," || $0 == ";" || $0.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f })
        })
    }

    static func canonicalHost(_ host: String) -> String? {
        guard host == host.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.contains(where: { $0 == "@" || $0 == "/" || $0 == "\\" || $0 == "?" || $0 == "#" || $0 == "%" || $0.isWhitespace || $0.isNewline }) else {
            return nil
        }

        if host.hasPrefix("[") {
            guard host.hasSuffix("]") else { return nil }
            let inside = String(host.dropFirst().dropLast())
            guard let ipv6 = canonicalIPv6(inside) else { return nil }
            return "[\(ipv6)]"
        }
        if host.contains(":") {
            guard let ipv6 = canonicalIPv6(host) else { return nil }
            return "[\(ipv6)]"
        }
        if host.hasSuffix("."), isIPv4(String(host.dropLast())) {
            return nil
        }
        if isIPv4(host) || isHostname(host) {
            return host.lowercased()
        }
        return nil
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber), let value = Int(part), value <= 255 else { return false }
            return part == "0" || !part.hasPrefix("0")
        }
    }

    private static func canonicalIPv6(_ host: String) -> String? {
        var address = in6_addr()
        guard host.withCString({ inet_pton(AF_INET6, $0, &address) == 1 }) else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else { return nil }
        return String(cString: buffer)
    }

    private static func isHostname(_ host: String) -> Bool {
        guard host.count <= 253 else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        for (index, label) in labels.enumerated() {
            if label.isEmpty {
                return index == labels.count - 1 && labels.count > 1
            }
            guard label.count <= 63,
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                  label.first != "-",
                  label.last != "-" else {
                return false
            }
        }
        return true
    }
}
