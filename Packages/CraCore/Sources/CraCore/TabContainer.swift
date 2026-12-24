import Foundation

/// A tab container (#1535): the tabs in one keep their cookies, site storage and cache apart from
/// the space's profile and from every other container, so two accounts of one site can be open side
/// by side. Firefox's Multi-Account Containers and Ardia's tab containers (0.2.51) work this way.
/// Each container is a Chromium profile folder of its own, next to the spaces' profiles.
public struct TabContainer: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var color: Color
    /// The profile it belongs to (GitHub #2012): its spaces list it in Move to Container ▸ and may make it their
    /// default. nil is Default's, as every container was before, and is left out of sidebar.json.
    public var profileID: UUID?

    public init(id: UUID = UUID(), name: String, color: Color, profileID: UUID? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.profileID = profileID
    }

    /// Chromium's folder for it, under AppPaths.chromiumCache beside Default and the profiles: one for every space, so
    /// its logins are the same in each, whatever the space's profile (Victor, 15 Dec 2026).
    public var directoryName: String { "Container \(id.uuidString)" }

    /// The containers Cra starts with, as Firefox and Ardia do: on by default (Victor, 14 Dec 2026). Their ids are fixed,
    /// so Settings and Move to Container ▸ name the same four before the person changes any.
    public static func starters() -> [TabContainer] {
        [TabContainer(id: starterID(1), name: L10n.tr("Personal"), color: .blue), TabContainer(id: starterID(2), name: L10n.tr("Work"), color: .orange),
         TabContainer(id: starterID(3), name: L10n.tr("Banking"), color: .green), TabContainer(id: starterID(4), name: L10n.tr("Shopping"), color: .pink)]
    }

    private static func starterID(_ n: Int) -> UUID { UUID(uuidString: "C0A7A1E5-0000-4000-8000-00000000000\(n)")! }

    /// Firefox's eight container colours.
    public enum Color: String, Codable, CaseIterable, Sendable {
        case blue, turquoise, green, yellow, orange, red, pink, purple

        /// "#RRGGBB", Firefox's container palette.
        public var hex: String {
            switch self {
            case .blue: "#37ADFF"
            case .turquoise: "#00C79A"
            case .green: "#51CD00"
            case .yellow: "#FFCB00"
            case .orange: "#FF9F00"
            case .red: "#FF613D"
            case .pink: "#FF4BDA"
            case .purple: "#AF51F5"
            }
        }

        public var title: String {
            switch self {
            case .blue: L10n.tr("Blue")
            case .turquoise: L10n.tr("Turquoise")
            case .green: L10n.tr("Green")
            case .yellow: L10n.tr("Yellow")
            case .orange: L10n.tr("Orange")
            case .red: L10n.tr("Red")
            case .pink: L10n.tr("Pink")
            case .purple: L10n.tr("Purple")
            }
        }

        public init(from decoder: Decoder) throws {
            // A colour a newer Cra added reads as blue rather than failing the whole sidebar file.
            self = Color(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .blue
        }
    }
}

/// Cra's Chromium folders under its cache: Default, a space profile's "Profile <id>", and a tab container's
/// "Container <id>" (#1535). Each keeps cookies, passwords and site data, so each is re-encrypted with a new key and
/// deleted when its profile or container goes.
public enum ChromiumProfileFolder {
    /// Whether `name` is one of the folders Cra loads pages in.
    public static func holdsSiteData(_ name: String) -> Bool { name == "Default" || removable(name) }

    /// Whether `name` is a folder Cra deletes once its profile or container is deleted (never Default).
    public static func removable(_ name: String) -> Bool { name.hasPrefix("Profile ") || name.hasPrefix("Container ") }

    /// Whether `name` is a tab container's folder (TabContainer.directoryName), not a profile's.
    public static func isContainer(_ name: String) -> Bool {
        name.hasPrefix("Container ") && UUID(uuidString: String(name.dropFirst("Container ".count))) != nil
    }
}

/// Which container a tab's pages load in (#1535).
public enum TabContainerRule {
    /// The container a tab is in: nil when it has none, when its container was removed (its pages then
    /// load in the space's profile again), and in incognito, which keeps its own off-the-record profile.
    public static func container(of id: UUID?, in containers: [TabContainer], incognito: Bool = false) -> TabContainer? {
        guard !incognito, let id else { return nil }
        return containers.first { $0.id == id }
    }

    /// The container a tab opened from another one goes in: a link, a popup, Peek or a duplicate stays in the
    /// opener's container, so its sign-in comes along. A new tab from nothing (⌘T, the command bar) has none.
    public static func inherited(from opener: UUID?, in containers: [TabContainer]) -> UUID? {
        container(of: opener, in: containers)?.id
    }

    /// The container a tab an extension opens (chrome.tabs.create: 1Password's open-and-fill, a popup's link) goes in:
    /// the one of the tab in use, when the extension runs in that tab's profile. Its toolbar button shows on a container's
    /// tab, but the extension runs in the space's profile, so Chrome makes the page there; put in a tab of its own outside
    /// the container, a site's sign-in page came up signed in as the space's account (Victor 15 Dec 2026, Reddit through
    /// 1Password). An extension loaded in every profile also runs in the container's own folder; a tab it opens from there
    /// went to the space's profile as well, as no space has that folder. `extensionProfile`: the Chromium profile folder the
    /// extension runs in, nil off the record.
    /// `inUse`: the window's selected tab, its container and its profile folder.
    public static func forExtensionTab(extensionProfile: String?, inUse: (container: UUID?, profile: String)?,
                                       in containers: [TabContainer]) -> UUID? {
        guard let extensionProfile else { return nil }
        // An extension that runs in the container itself (one loaded in every profile, as an unpacked one is): its folder.
        if let own = containers.first(where: { $0.directoryName == extensionProfile }) { return own.id }
        guard let inUse, inUse.profile == extensionProfile else { return nil }
        return container(of: inUse.container, in: containers)?.id
    }

    /// The containers there are: the person's own list once they changed it (empty included), Firefox's four before.
    public static func shown(saved: [TabContainer]?) -> [TabContainer] { saved ?? TabContainer.starters() }

    /// What sidebar.json keeps: nothing while the list is still the starters nobody changed, so an untouched file
    /// stays as older Cras wrote it; the list, even an empty one, once it was changed.
    public static func stored(_ list: [TabContainer], changed: Bool) -> [TabContainer]? { changed ? list : nil }

    /// Settings ▸ Containers ▸ Clear Data… (#1535, Victor 14 Dec 2026): Chrome's Delete browsing data in a new tab in that
    /// container, so what it deletes is the container's own (its Chromium folder), at once, and the container and its tabs
    /// stay. Arc's Clear Browsing Data opens the same dialog for a profile; Remove is the only other way to empty one.
    public static let clearDataPage = "chrome://settings/clearBrowserData"  // BrowsingDataClear.pageURL

    /// Whether History ticked in Chrome's dialog also clears Cra's own history (the command bar's). Not when the dialog is
    /// in a container's tab: Cra's history isn't kept per container, so it would take every space's pages with it when
    /// the person only meant to empty one container.
    public static func clearsCommandBarHistory(inContainer container: TabContainer?) -> Bool { container == nil }

    /// The list once a container is removed: its tabs go back to the space's profile.
    public static func removing(_ id: UUID, from containers: [TabContainer]) -> [TabContainer] {
        containers.filter { $0.id != id }
    }
}
