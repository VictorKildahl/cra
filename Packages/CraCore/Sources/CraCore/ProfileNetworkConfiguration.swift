import Foundation

public enum ProxyScheme: String, Codable, Equatable, Sendable, CaseIterable {
    case http
    case https
    case socks4
    case socks5
}

public struct ProfileNetworkConfiguration: Codable, Equatable, Sendable {
    public var scheme: ProxyScheme
    public var host: String
    public var port: Int
    public var username: String?
    public var bypassList: [String]

    public init(scheme: ProxyScheme, host: String, port: Int, username: String? = nil, bypassList: [String] = []) throws {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.username = username
        self.bypassList = bypassList
    }

    public var chromiumServer: String {
        "\(host):\(port)"
    }

    public var chromiumPreferenceJSON: String {
        let object: [String: Any] = [
            "mode": "fixed_servers",
            "server": chromiumServer,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }
}
