import CoreGraphics
import Foundation

/// Arc's Top App badging: a favorite on Gmail, X or WhatsApp wears a small dot in its tile's bottom right corner while
/// the site counts something unread in its page title ("Inbox (3) - … - Gmail", "(2) Home / X", "(5) WhatsApp").
/// Cra badges Messenger too (Victor, 9 Dec 2026; Arc doesn't): messenger.com, and Facebook's /messages pages but not
/// the rest of facebook.com, whose count is its notifications ("(1) Anna | Messenger", "(3) Messenger | Facebook").
///
/// Read from Arc 1.176.1 (9 Dec 2026): its AppTray has an AppTrayBadgingProvider and a badge colour per app in its
/// asset catalogue (GMailBadgeRed and WhatsAppBadgeRed #EA4335, TwitterBadgeGray #444444 and white in dark mode);
/// the favorite kinds it badges are gmail, twitter and whatsApp. The favorite's menu has ✓Show Unread Badge, which
/// Arc keeps per host (badgingDisabledHosts). Measured live on a Gmail favorite: a round dot about 5 pt across, its
/// centre 10.5 pt in from the tile's right and bottom edges.
public enum FavoriteBadge {
    public enum App: String, Equatable, Sendable {
        case gmail, x, whatsApp, messenger
    }

    /// The app a page is on, by its host (and for Facebook its path); nil for every other site. `alsoHosts` counts more hosts as an app (scenarios
    /// on a test server).
    public static func app(for url: String, alsoHosts: [String: App] = [:]) -> App? {
        guard let host = host(of: url) else { return nil }
        if let app = alsoHosts[host] { return app }
        switch host {
        case "mail.google.com": return .gmail
        case "x.com", "twitter.com", "mobile.x.com", "mobile.twitter.com": return .x
        case "web.whatsapp.com": return .whatsApp
        case "www.messenger.com", "messenger.com": return .messenger
        case "www.facebook.com", "facebook.com", "web.facebook.com":
            let path = URLComponents(string: url)?.path ?? ""
            return path == "/messages" || path.hasPrefix("/messages/") ? .messenger : nil
        default: return nil
        }
    }

    /// The key the menu's Show Unread Badge is kept under: the page's host, lower case.
    public static func host(of url: String) -> String? {
        guard let host = URLComponents(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host
    }

    /// The unread count in the app's page title, nil when it shows none. Gmail puts it after the label, before the
    /// first " - " ("Inbox (1,234) - me@example.com - Gmail"); X, WhatsApp and Messenger in front ("(3) Home / X",
    /// "(20+) …", "(1) Anna | Messenger").
    public static func unreadCount(title: String, app: App) -> Int? {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        switch app {
        case .gmail:
            let label = text.components(separatedBy: " - ").first ?? text
            return count(in: label, pattern: #"\((\d[\d.,\x{00A0}\x{202F} ]*)\+?\)$"#)
        case .x, .whatsApp, .messenger:
            return count(in: text, pattern: #"^\((\d[\d.,\x{00A0}\x{202F} ]*)\+?\)"#)
        }
    }

    private static func count(in text: String, pattern: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        let digits = text[r].filter(\.isNumber)
        guard let n = Int(digits), n > 0 else { return nil }
        return n
    }

    /// The app whose dot a favorite shows, from its pages (one, or one per pane of a split; the first with a count
    /// wins): nil when none is on a badged app with something unread, or its host has Show Unread Badge off.
    public static func badge(pages: [(url: String, title: String)], offHosts: Set<String>,
                             alsoHosts: [String: App] = [:]) -> App? {
        for page in pages {
            guard let app = app(for: page.url, alsoHosts: alsoHosts), let host = host(of: page.url), !offHosts.contains(host),
                  unreadCount(title: page.title, app: app) != nil else { continue }
            return app
        }
        return nil
    }

    /// The dot's colour as hex: Arc's asset for the app, in light or dark.
    public static func color(_ app: App, dark: Bool) -> String {
        switch app {
        case .gmail, .whatsApp, .messenger: return "#EA4335"
        case .x: return dark ? "#FFFFFF" : "#444444"
        }
    }

    /// Arc's AppTrayChildItemView fades the dot in and out: a CABasicAnimation on opacity from where the layer is
    /// now, 0.3 s, ease-out, under the key "badge_opacity" (no scale, unlike a Peek's badge). A tile that appears
    /// with the dot already on just shows it.
    public static let fadeDuration: Double = 0.3
    public static let fadeKey = "badge_opacity"

    public static let side: CGFloat = 5
    /// From the tile's right and bottom edges to the dot's centre.
    public static let centreInset: CGFloat = 10.5

    /// The dot on a tile of `size`, y down as the tile lays out.
    public static func frame(tile size: CGSize) -> CGRect {
        CGRect(x: size.width - centreInset - side / 2, y: size.height - centreInset - side / 2, width: side, height: side)
    }
}
