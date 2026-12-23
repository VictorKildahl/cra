import Foundation

/// A Boost's Size is the site's own zoom, as in Arc (#2320 item 26): ⌘+ goes on from it and the site's other tabs
/// follow. This is the size a Boost last gave each site, by profile, so a zoom the user then picks stands.
/// boost-zooms.json.
public struct BoostZooms: Codable, Equatable, Sendable {
    /// Profile, then host, to the zoom factor (1.5 is 150 %).
    public private(set) var sizes: [String: [String: Double]]

    public init(sizes: [String: [String: Double]] = [:]) { self.sizes = sizes }

    /// The size a page's Boosts ask for: the last one that has any, as its rule wins in a stylesheet. Nil for none.
    public static func size(of boosts: [Boost]) -> Double? { boosts.map(\.textScale).last { $0 != 1 } }

    /// Whether the site's Boosts ask for another size than the one it was last given.
    public func needsChange(to size: Double?, host: String, profile: String) -> Bool { sizes[profile]?[host] != size }

    /// The zoom level the site gets now, with its page at `level`. Nil leaves the zoom alone: the Boosts ask for what
    /// they gave it before, or they ask for nothing and the user has zoomed the site since.
    public mutating func change(to size: Double?, host: String, profile: String, level: Double) -> Double? {
        let given = sizes[profile]?[host]
        guard given != size else { return nil }
        sizes[profile, default: [:]][host] = size
        if sizes[profile]?.isEmpty == true { sizes[profile] = nil }
        if let size { return PageZoomSteps.level(factor: size) }
        guard let given, abs(PageZoomSteps.level(factor: given) - level) < 0.001 else { return nil }
        return 0
    }

    /// A profile that is gone, or the incognito session that ended, takes its sites along.
    public mutating func forget(profile: String) { sizes[profile] = nil }
}
