import Foundation

public enum ProxyCredentialKey {
    public static let service = "dk.kildahl.cra.proxy-credentials"

    public static func profileKey(_ id: UUID?) -> String {
        id?.uuidString.lowercased() ?? "default"
    }

    public static func account(profileKey: String, configuration: ProfileNetworkConfiguration) -> String? {
        guard let username = configuration.username else { return nil }
        return "\(profileKey)/\(configuration.scheme.rawValue)/\(configuration.host):\(configuration.port)/\(username)"
    }

    public static func profilePrefix(_ profileKey: String) -> String {
        "\(profileKey)/"
    }
}
