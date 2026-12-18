import Foundation

/// What the toolbar's address reads, in three runs: what comes before the host and what follows it are drawn dim, the
/// host bright. Arc shows the host only unless "Show Full URL" is on (#88). With it on, Cra shows the whole address:
/// its scheme, `www.`, port, path and query, `cra://` pages included (#2000). That goes past Arc, whose Show Full URL
/// leaves the scheme out; Victor okayed it on 18 Dec 2026.
public struct ToolbarAddressText: Equatable, Sendable {
    public var lead: String
    public var host: String
    public var path: String

    public init(lead: String = "", host: String, path: String = "") {
        (self.lead, self.host, self.path) = (lead, host, path)
    }

    /// `host` is the site as people read it (Unicode, not Punycode, #1148), or the command bar's short form of the
    /// address where the page has no site (a `cra://` page). The full address is `url` as Cra shows it
    /// (`ChromePageAddress.display`), not the command bar's short form, which drops the scheme and `www.` and stops at
    /// 70 characters. The host is looked for after the scheme; an address it isn't in reads whole and bright.
    public static func make(url: String, host: String, showsFullURL: Bool) -> ToolbarAddressText {
        guard showsFullURL else { return ToolbarAddressText(host: host) }
        let full = ChromePageAddress.display(url)
        let after = full.range(of: "://")?.upperBound ?? full.startIndex
        guard !host.isEmpty, let site = full.range(of: host, range: after..<full.endIndex) else {
            return ToolbarAddressText(host: full)
        }
        return ToolbarAddressText(lead: String(full[..<site.lowerBound]), host: host, path: String(full[site.upperBound...]))
    }
}
