import Foundation

/// The Developer Mode bar's address, as Arc draws it (#1731, from @giladgd's pixel-aligned captures of Arc and Cra in
/// #942): the glyph before the URL, its size and hover box, and the URL's type.
public enum DeveloperBarAddress {
    /// Hide the root slash Chromium adds at rest. The editor and Copy URL keep the full address.
    public static func displayURL(_ address: String) -> String {
        let shown = IDNDisplay.url(address)
        guard address.hasSuffix("/"), let url = URLComponents(string: address),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false, url.percentEncodedPath == "/",
              url.query == nil, url.fragment == nil else { return shown }
        return String(shown.dropLast())
    }

    /// The glyph before the URL.
    public enum Glyph: String, Equatable, Sendable {
        /// An https page: Arc's lock.
        case lock
        /// A page on this Mac over http (localhost, 127.0.0.0/8, [::1], *.localhost), or anything else that isn't
        /// http(s): Arc's "i".
        case info
        /// An http page anywhere else: Arc's red crossed-out lock.
        case insecure

        /// The SF Symbol it is drawn with.
        public var symbol: String {
            switch self {
            case .lock: "lock.fill"
            case .info: "info"
            case .insecure: "lock.slash.fill"
            }
        }
    }

    public static func glyph(url: String) -> Glyph {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased() else { return .info }
        switch scheme {
        case "https": return .lock
        case "http": return isLoopback(host: u.host ?? "") ? .info : .insecure
        default: return .info
        }
    }

    /// Hosts that never leave this Mac, as Chrome counts them (net::IsLocalhost): localhost and its subdomains,
    /// 127.0.0.0/8 and [::1].
    public static func isLoopback(host raw: String) -> Bool {
        var host = raw.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host = String(host.dropLast()) }
        if host == "localhost" || host.hasSuffix(".localhost") { return true }
        if host == "::1" || host == "0:0:0:0:0:0:0:1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "127" else { return false }
        return parts.allSatisfy { p in p.count <= 3 && Int(p).map { (0...255).contains($0) } == true }
    }

    /// The glyph's point size: Arc's lock is 10 × 14 pt of ink, SF's lock.fill at 14 pt medium (Cra drew 11 pt, 7 × 11).
    public static let glyphPointSize: Double = 14
    /// The glyph is a button of its own (a click opens the Site Control Center): its hover box, 28 pt square.
    public static let glyphHoverBox: Double = 28
    /// Arc 1.178.1: Inconsolata Medium at 13 pt advances 6.5 pt per character.
    public static let urlFontSize: Double = 13
    /// Arc shows no tooltip with the URL over the glyph or the URL: the URL is on screen already.
    public static let showsURLTooltip = false
    /// Arc's red for the crossed-out lock on the developer bar, sRGB (211, 97, 77).
    public static let insecureRed = RGB(211.0 / 255, 97.0 / 255, 77.0 / 255)
}

extension SidebarAddressField {
    /// What the sidebar's field reads for the page at `url`: Arc's red crossed-out lock when it is http off this Mac
    /// (#1737). Here, beside the glyph's rule, so SidebarAddressField.swift builds on its own (scripts/test-arc-glass.sh).
    /// `safariEngine`: Safari's engine plays the page, for its compass (SafariEngineNotice).
    public static func reads(address: String, hasPage: Bool, searching: Bool = false, url: String,
                             safariEngine: Bool = false) -> SidebarAddressField {
        reads(address: address, hasPage: hasPage, searching: searching, insecure: DeveloperBarAddress.glyph(url: url) == .insecure,
              safariEngine: safariEngine)
    }
}
