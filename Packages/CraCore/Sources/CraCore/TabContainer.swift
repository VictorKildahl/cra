import Foundation

/// A tab container (#1535): the tabs in one keep their cookies, site storage and cache apart from
/// the space's profile and from every other container, so two accounts of one site can be open side
/// by side. Firefox's Multi-Account Containers and Ardia's tab containers (0.2.51) work this way.
/// Each container is a Chromium profile folder of its own, next to the spaces' profiles.
public struct TabContainer: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var color: Color

    public init(id: UUID = UUID(), name: String, color: Color) {
        self.id = id
        self.name = name
        self.color = color
    }

    /// Chromium's folder for it, under AppPaths.chromiumCache beside Default and the profiles.
    public var directoryName: String { "Container \(id.uuidString)" }

    /// The containers a first "Open in Container" offers, as Firefox and Ardia start out.
    public static func starters() -> [TabContainer] {
        [TabContainer(name: "Personal", color: .blue), TabContainer(name: "Work", color: .orange),
         TabContainer(name: "Banking", color: .green), TabContainer(name: "Shopping", color: .pink)]
    }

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

        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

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

    /// The list once a container is removed: its tabs go back to the space's profile.
    public static func removing(_ id: UUID, from containers: [TabContainer]) -> [TabContainer] {
        containers.filter { $0.id != id }
    }
}
