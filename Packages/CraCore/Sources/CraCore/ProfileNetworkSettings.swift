import Foundation

public struct ProfileNetworkSettings: Codable, Equatable, Sendable {
    public var version: Int
    public var proxyManaged: Bool
    public var proxy: ProfileNetworkConfiguration?
    public var emulation: ProfileEmulationConfiguration?

    public init(
        version: Int = 1,
        proxyManaged: Bool = false,
        proxy: ProfileNetworkConfiguration? = nil,
        emulation: ProfileEmulationConfiguration? = nil
    ) {
        self.version = version
        self.proxyManaged = proxyManaged
        self.proxy = proxy
        self.emulation = emulation
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case proxyManaged
        case proxy
        case emulation
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            version: try container.decodeIfPresent(Int.self, forKey: .version) ?? 1,
            proxyManaged: try container.decodeIfPresent(Bool.self, forKey: .proxyManaged) ?? false,
            proxy: try container.decodeIfPresent(ProfileNetworkConfiguration.self, forKey: .proxy),
            emulation: try container.decodeIfPresent(ProfileEmulationConfiguration.self, forKey: .emulation)
        )
    }
}
