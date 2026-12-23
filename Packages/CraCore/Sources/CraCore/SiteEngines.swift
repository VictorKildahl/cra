import Foundation

/// Chromium or Safari's engine for any site (#1203). The choice itself is the Safari's Engine
/// switch's (`ProtectedMediaChoices.choosing`); this is the command bar's way to it and Settings'
/// list of the sites someone chose an engine for.

/// The command bar's "Open in Safari's Engine" / "Open in Chromium": the Site Control Center's
/// switch for the page in front. Not in the page menu, which matches Arc's.
public enum SafariEngineCommand {
    public static let id = "safariEngine"
    public static let triggers = ["safari", "webkit", "chromium", "engine", "switch engine"]

    /// The command's name for the page's row, or nil for none: a page with no row, a WebKit page
    /// whose row is off, and a Chromium page whose row is on (a mixed site's videos with Always,
    /// which the command would leave where it is).
    public static func title(row: SafariEngineRow?, engine: PageEngine) -> String? {
        guard let row else { return nil }
        switch engine {
        case .webKit: return row.isOn ? L10n.tr("Open in Chromium") : nil
        case .chromium: return row.isOn ? nil : L10n.tr("Open in Safari’s Engine")
        }
    }
}

/// A site someone chose an engine for, as Settings lists it.
public struct SiteEngineChoice: Equatable, Sendable, Identifiable {
    /// "github.com", or a listed entry taken back ("netflix.com", "amazon.com/gp/video").
    public var site: String
    public var engine: PageEngine
    public var id: String { site }

    public init(site: String, engine: PageEngine) {
        self.site = site
        self.engine = engine
    }
}

extension ProtectedMediaChoices {
    /// The sites set to Safari's engine (`added`) and the ones set to Chromium (`removed`, the
    /// listed services taken back, and `kept`, sites the switch took back), by name. A site taken
    /// back under a listed entry it falls under is that entry's (www.netflix.com is netflix.com's, and
    /// www.amazon.com is amazon.com/gp/video's: `kept` holds the page's host, not its path).
    public var siteEngines: [SiteEngineChoice] {
        let webKit = added.compactMap(ProtectedMediaSites.normalizedHost)
        let removed = self.removed.compactMap(ProtectedMediaSites.normalizedHost)
        var chromium = removed
        for host in kept.compactMap(ProtectedMediaSites.normalizedHost) where !removed.contains(where: { Self.holdsKept($0, host) }) {
            chromium.append(host)
        }
        var seen = Set<String>()
        return (webKit.map { SiteEngineChoice(site: $0, engine: .webKit) } + chromium.map { SiteEngineChoice(site: $0, engine: .chromium) })
            .filter { seen.insert($0.site).inserted }
            .sorted { $0.site < $1.site }
    }

    /// After Settings removed `site`'s choice: the site goes back to the engine Cra picks by itself,
    /// Safari's for the listed services and Chromium for the rest, and its Widevine failing may move
    /// it again. A choice under it goes too (www.netflix.com under netflix.com, and the host kept with
    /// amazon.com/gp/video).
    public func forgetting(_ site: String) -> ProtectedMediaChoices {
        guard let entry = ProtectedMediaSites.normalizedHost(site) else { return self }
        func under(_ e: String) -> Bool { ProtectedMediaSites.normalizedHost(e).map { Self.covers(entry, $0) } ?? false }
        func keptUnder(_ e: String) -> Bool { ProtectedMediaSites.normalizedHost(e).map { Self.holdsKept(entry, $0) } ?? false }
        var next = self
        next.added.removeAll(where: under)
        next.removed.removeAll(where: under)
        next.kept.removeAll(where: keptUnder)
        return next
    }

    /// Whether `entry` covers the host `kept` holds, whatever its path: the switch keeps the page's host.
    static func holdsKept(_ entry: String, _ host: String) -> Bool {
        covers(ProtectedMediaSites.split(entry).host, ProtectedMediaSites.split(host).host)
    }

    /// Whether `entry` ("netflix.com", "amazon.com/gp/video") covers `host` (itself or a subdomain;
    /// with a path, the same entry or one deeper).
    static func covers(_ entry: String, _ host: String) -> Bool {
        let (eh, ep) = ProtectedMediaSites.split(entry), (h, p) = ProtectedMediaSites.split(host)
        guard h == eh || h.hasSuffix("." + eh) else { return false }
        guard let ep else { return true }
        guard let p else { return false }
        return p == ep || p.hasPrefix(ep + "/")
    }
}
