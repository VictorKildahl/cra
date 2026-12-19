import Foundation

/// #1920 (sherpascott), not in Arc: a space's own row of sites on its home page, shown and edited there instead of the
/// shared row (HomePageChoices.pinnedSites and siteOrder) once the page's menu has Sites for This Space Only ticked. A
/// space without one (Space.homeSites nil) shows the shared row, as before, and sidebar.json carries no field for it.
public struct HomeSpaceSites: Codable, Equatable, Sendable {
    /// Added with Add Website… in this space, in that order; eight at most, as on the shared row (FrequentSites.limit).
    public var pinned: [FrequentSites.Site]
    /// The row as it was last dragged into place, by host (HomeSites.arrange).
    public var order: [String]

    public init(pinned: [FrequentSites.Site] = [], order: [String] = []) {
        self.pinned = pinned
        self.order = order
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Site by site, as settings.json's row: one that doesn't read is dropped, not the row; past eight are a hand edit.
        let sites = (try? c.decodeIfPresent([Lossy].self, forKey: .pinned))?.compactMap(\.site) ?? []
        pinned = Array(sites.prefix(FrequentSites.limit))
        order = (try? c.decodeIfPresent([String].self, forKey: .order)) ?? []
    }

    /// The row a space's page shows and edits: its own, or else the shared one.
    public static func row(own: HomeSpaceSites?, shared: HomePageChoices) -> HomeSpaceSites {
        own ?? HomeSpaceSites(pinned: shared.pinnedSites, order: shared.siteOrder)
    }

    /// Sites for This Space Only pressed: on, the space starts with a copy of the row it showed, so no card moves; off, it
    /// shows the shared row again and its own is let go.
    public static func toggled(_ own: HomeSpaceSites?, shared: HomePageChoices) -> HomeSpaceSites? {
        own == nil ? row(own: nil, shared: shared) : nil
    }

    /// Whether Add Website… can take `site`: while the row has fewer than eight, or it's one already there.
    public func canAdd(_ site: FrequentSites.Site) -> Bool {
        pinned.count < FrequentSites.limit || pinned.contains { $0.host == site.host }
    }

    /// Add Website…: the site goes last among those added, once by host; nothing when the row is full.
    public mutating func add(_ site: FrequentSites.Site) {
        guard canAdd(site) else { return }
        pinned = pinned.filter { $0.host != site.host } + [site]
    }

    private struct Lossy: Decodable {
        let site: FrequentSites.Site?
        init(from decoder: Decoder) throws { site = try? FrequentSites.Site(from: decoder) }
    }
}
