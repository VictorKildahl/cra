import Foundation

/// Links the app opens to crabrowser.app, tagged with the button that opened them.
///
/// A tab Cra opens by itself sends no referrer, so the site's analytics (Phantom) counted
/// these visits as "Direct / None", the same as a typed address. `utm_source=cra-app` plus a
/// campaign that names the button lets the site's stats tell the "Cra updated!" card's
/// What's new from Help → Release Notes. The tag names the button and nothing else: nothing
/// about the person or the Mac goes in it. The site removes it from the address bar once the
/// page view is counted (cra-website `CampaignTagCleanup`).
public enum SiteLinks {
    public static let source = "cra-app"

    /// The button a link was opened from: the `utm_campaign` value.
    public enum Origin: String, CaseIterable, Sendable {
        /// What's new on the "Cra updated!" card.
        case whatsNew = "whats-new"
        /// Sponsor Cra and Star on GitHub on the "Cra updated!" card (crabrowser.app/go/…).
        case updatedCard = "updated-card"
        /// The Help menu's links.
        case helpMenu = "help-menu"
        /// "Learn more" on the site control center's protected-media card.
        case protectedMedia = "protected-media"
        /// Show How on the 1Password toast (OnePasswordHint, #2817).
        case onePassword = "1password-hint"
        /// "Learn more" under onboarding's sharing row and in Settings ▸ Privacy.
        case privacy
        /// "here" on the command bar's search-suggestions banner (#314).
        case commandBarNotice = "command-bar-notice"
        /// "What’s sent" on the sidebar's "Help improve Cra" card.
        case sharingCard = "sharing-card"
        /// The link a user sends from Share Cra with a Friend (Cra ▸ Share Cra, Settings' first tab, the Library's gift).
        case share
    }

    /// `url` with Cra's tag when it points at crabrowser.app; any other URL (GitHub, a typo)
    /// comes back unchanged. A tag already on the URL is replaced, other parameters and the
    /// fragment are kept.
    public static func tagged(_ url: String, from origin: Origin) -> String {
        guard var parts = URLComponents(string: url), parts.scheme == "https",
              let host = parts.host?.lowercased(), host == "crabrowser.app" || host == "www.crabrowser.app"
        else { return url }
        let kept = (parts.queryItems ?? []).filter { $0.name != "utm_source" && $0.name != "utm_campaign" }
        parts.queryItems = kept + [URLQueryItem(name: "utm_source", value: source), URLQueryItem(name: "utm_campaign", value: origin.rawValue)]
        return parts.string ?? url
    }
}

/// Help's links, in the order the menu shows them. A link with no URL is a command the app adds
/// itself (Release Notes, so the ⌘T bar finds it too, #1025). crabrowser.app links carry the
/// Help menu's tag; GitHub and Discord are left as they are.
public enum HelpMenuLinks {
    public struct Link: Equatable, Sendable {
        public let title: String
        public let url: String?
    }

    /// The Cra Discord server's permanent invite (lands in #general).
    public static let discord = "https://discord.gg/nQMSBTgFRy"

    public static let all: [Link] = [
        Link(title: L10n.tr("Cra Help"), url: SiteLinks.tagged("https://crabrowser.app/help", from: .helpMenu)),
        Link(title: L10n.tr("Release Notes"), url: nil),
        Link(title: L10n.tr("Report an Issue…"), url: "https://github.com/crabrowser/cra/issues"),
        Link(title: L10n.tr("Join the Cra Discord…"), url: discord),
        Link(title: L10n.tr("Star Cra on GitHub"), url: SiteLinks.tagged(UpdatedCardRow.starLink, from: .helpMenu)),
        Link(title: L10n.tr("Support Cra…"), url: SiteLinks.tagged("https://crabrowser.app/support", from: .helpMenu)),
    ]
}
