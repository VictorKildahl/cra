import Foundation

/// The websites a profile lets open a kind of link (a page's navigator.registerProtocolHandler: Gmail for email links,
/// GitHub #1103), as Settings ▸ Links lists them. Chrome keeps them in the profile (its ProtocolHandlerRegistry, which
/// chrome://settings/handlers shows); the engine hands them over as rows and this decides how they read.
public enum LinkHandlerSites {
    /// One site for one kind of link.
    public struct Site: Equatable, Sendable, Identifiable {
        /// The link's scheme, lowercased: "mailto".
        public let scheme: String
        /// The site's address, `%s` standing for the link.
        public let url: String
        /// The site's host, shown as its name.
        public let host: String
        /// Links of this kind go to it (the first one allowed for the scheme, unless another was picked).
        public let isDefault: Bool
        /// Turned down (Not Now on the card): the site doesn't ask again until it's removed here.
        public let blocked: Bool

        public var id: String { "\(blocked ? "blocked" : "allowed") \(scheme) \(url)" }

        public init(scheme: String, url: String, host: String, isDefault: Bool, blocked: Bool) {
            self.scheme = scheme.lowercased()
            self.url = url
            self.host = host
            self.isDefault = isDefault
            self.blocked = blocked
        }

        /// From a row of CraEngineRuntime.linkHandlersForProfile; nil when it lacks the scheme or the address.
        public init?(row: [String: Any]) {
            guard let scheme = row["scheme"] as? String, !scheme.isEmpty,
                  let url = row["url"] as? String, !url.isEmpty else { return nil }
            let host = (row["host"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? URL(string: url)?.host ?? url
            self.init(scheme: scheme, url: url, host: host,
                      isDefault: row["isDefault"] as? Bool ?? false, blocked: row["blocked"] as? Bool ?? false)
        }

        /// What the row says under the site's name: "Opens email links", "Asked to open email links".
        public var detail: String {
            blocked ? L10n.tr("Asked to open \(LinkHandlerSites.kind(of: scheme)), turned down")
                : isDefault ? L10n.tr("Opens \(LinkHandlerSites.kind(of: scheme))")
                : L10n.tr("Can open \(LinkHandlerSites.kind(of: scheme))")
        }
    }

    /// The kind of link a scheme is, in the words the card and the list use. A site may only ask for Chrome's safelist
    /// (html.spec.whatwg.org's safelisted schemes) or a web+ scheme of its own.
    public static func kind(of scheme: String) -> String {
        let s = scheme.lowercased()
        switch s {
        case "mailto": return L10n.tr("email links")
        case "webcal": return L10n.tr("calendar links")
        case "tel", "callto": return L10n.tr("phone links")
        case "sms", "smsto", "mms": return L10n.tr("text message links")
        case "geo": return L10n.tr("map links")
        case "magnet": return L10n.tr("magnet links")
        case "irc", "ircs", "im", "xmpp", "matrix": return L10n.tr("chat links")
        case "news", "nntp", "snews": return L10n.tr("newsgroup links")
        case "bitcoin": return L10n.tr("bitcoin links")
        case "ssh": return L10n.tr("SSH links")
        default:
            if s.hasPrefix("web+"), s.count > 4 { return L10n.tr("\(s.dropFirst(4)) links") }
            return L10n.tr("\(s): links")
        }
    }

    /// The sites in the order the list shows them: allowed before turned down, then by kind of link (email first, as
    /// it's what nearly everyone has), the one links go to first within a kind, then by name.
    public static func ordered(_ sites: [Site]) -> [Site] {
        sites.sorted { a, b in
            if a.blocked != b.blocked { return !a.blocked }
            if a.scheme != b.scheme {
                if a.scheme == "mailto" || b.scheme == "mailto" { return a.scheme == "mailto" }
                return a.scheme < b.scheme
            }
            if a.isDefault != b.isDefault { return a.isDefault }
            return a.host.localizedStandardCompare(b.host) == .orderedAscending
        }
    }
}
