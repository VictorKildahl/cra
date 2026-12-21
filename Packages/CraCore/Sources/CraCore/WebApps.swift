import Foundation

// Sites installed as apps (Discussion #470): File ▸ Install Page as App… turns the page in front into an app of
// its own, with a window, a Dock icon and a ⌘-Tab entry, on the page's Cra profile (Chrome's web apps, which the
// engine has). Any site can be installed, as with Safari's Add to Dock: the engine reads its web app manifest when
// it has one, and otherwise the page's title, address and icon.

/// The name the install sheet suggests and the name an app is saved under.
public enum WebAppName {
    /// The sheet's suggestion from what the engine read: the manifest's name, or the page's title. A title's unread
    /// count ("(3) Inbox", "(99+) Feed") goes, as it would stay frozen in the app's name; with nothing left the
    /// host is the name ("www." dropped), and with no host either, "Web App".
    public static func suggested(title: String, url: String) -> String {
        var name = collapsed(title)
        if let counter = name.range(of: #"^\(\d+\+?\)\s*"#, options: .regularExpression) {
            name.removeSubrange(counter)
        }
        if !name.isEmpty { return name }
        if let host = URLComponents(string: url)?.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return L10n.tr("Web App")
    }

    /// The name typed in the sheet, as the app is saved: spaces and line breaks collapsed to single spaces, and at
    /// most `maxLength` characters. nil when nothing is left, so the sheet's Install button stays off.
    public static func cleaned(_ typed: String) -> String? {
        let name = collapsed(typed)
        guard !name.isEmpty else { return nil }
        return name.count > maxLength ? String(name.prefix(maxLength)).trimmingCharacters(in: .whitespaces) : name
    }

    /// Longer names don't fit the Dock's label or ⌘-Tab, and the name is also the launcher's file name.
    public static let maxLength = 60

    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }
}

/// Where a link clicked in an app's window opens (Settings ▸ Links ▸ Links in Apps).
public enum WebAppLinkPolicy: String, Codable, CaseIterable, Identifiable {
    /// A link to another site opens in Cra, as a new tab in front: the app keeps to its own site (Arc's Little
    /// Window and Safari's web apps do the same).
    case openInCra
    /// Every link opens in the app's window, as in Chrome's apps.
    case stayInApp

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .openInCra: L10n.tr("Open in Cra")
        case .stayInApp: L10n.tr("Stay in the App")
        }
    }

    public static let `default` = WebAppLinkPolicy.openInCra
}

/// Where one link from an app's window goes.
public enum WebAppLinkDestination: Equatable {
    case app
    case cra
}

public enum WebAppLinks {
    /// A link clicked in the app whose scope is `scope` (the manifest's, or the folder of the address it was installed
    /// from). One that asks for a new tab or window (⌘-click, target=_blank) opens in Cra whatever the setting, since
    /// an app's window holds one page; one into the app's own site stays; any other follows the setting.
    public static func destination(for url: String, scope: String, policy: WebAppLinkPolicy, newTab: Bool) -> WebAppLinkDestination {
        guard let link = URLComponents(string: url), let scheme = link.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            // mailto:, tel:, an app's own scheme: the engine hands those to macOS, wherever they were clicked.
            return .app
        }
        if newTab { return .cra }
        if WebAppScope.contains(url, scope: scope) { return .app }
        return policy == .stayInApp ? .app : .cra
    }
}

public enum WebAppScope {
    /// Whether `url` is inside `scope` as Chrome's web apps decide it: same scheme, host and port, and a path that
    /// starts with the scope's path. A scope of "https://mail.google.com/mail/" holds "/mail/u/0/" but not
    /// "/calendar/", nor "https://google.com/mail/".
    public static func contains(_ url: String, scope: String) -> Bool {
        guard let link = URLComponents(string: url), let within = URLComponents(string: scope),
              let linkHost = link.host?.lowercased(), let scopeHost = within.host?.lowercased(),
              link.scheme?.lowercased() == within.scheme?.lowercased(), linkHost == scopeHost,
              port(of: link) == port(of: within) else { return false }
        let path = link.percentEncodedPath.isEmpty ? "/" : link.percentEncodedPath
        let prefix = within.percentEncodedPath.isEmpty ? "/" : within.percentEncodedPath
        return path.hasPrefix(prefix)
    }

    /// The scope of a site installed without a manifest: the folder of the address it was installed from, as the
    /// engine gives it ("https://example.com/docs/page.html" → "https://example.com/docs/").
    public static func fallback(for url: String) -> String? {
        guard var parts = URLComponents(string: url), parts.host != nil else { return nil }
        let path = parts.percentEncodedPath
        if let slash = path.lastIndex(of: "/") {
            parts.percentEncodedPath = String(path[...slash])
        } else {
            parts.percentEncodedPath = "/"
        }
        parts.query = nil
        parts.fragment = nil
        return parts.string
    }

    static func port(of parts: URLComponents) -> Int? {
        if let port = parts.port { return port }
        switch parts.scheme?.lowercased() {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }
}

/// An installed app, as the engine lists it.
public struct InstalledWebApp: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var startURL: String
    public var scope: String
    /// The Cra profile it runs in (the space's profile it was installed from).
    public var profile: String

    public init(id: String, name: String, startURL: String, scope: String, profile: String) {
        self.id = id
        self.name = name
        self.startURL = startURL
        self.scope = scope
        self.profile = profile
    }

    /// Settings ▸ Apps lists them by name, as Finder sorts (case and digits as a person reads them), then by
    /// address for two of the same name.
    public static func sorted(_ apps: [InstalledWebApp]) -> [InstalledWebApp] {
        apps.sorted {
            switch $0.name.localizedStandardCompare($1.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.startURL < $1.startURL
            }
        }
    }
}
