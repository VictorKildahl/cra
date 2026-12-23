import Foundation

/// Each profile has containers of its own (GitHub #2012, Victor 19 Dec 2026; before, Discussion #1749's "way 3": only
/// spaces on Default had containers). A space offers its profile's containers, the same in each of that profile's
/// spaces; a tab that goes into a space on another profile leaves its container, and tabs left in another profile's
/// containers (a 1.0 setup, a space that changed profile) are asked about once.
public enum SpaceContainerRule {
    /// Whether a space offers containers (Move to Container ▸ and what a tab opens in): every space but incognito (#2012),
    /// and not while Settings ▸ Containers ▸ Tab containers is off (`enabled`, #2047).
    public static func offers(spaceProfile: UUID?, incognito: Bool, enabled: Bool = true) -> Bool { enabled && !incognito }

    /// The containers a space on `spaceProfile` lists: its profile's, nil for Default's (#2012).
    public static func containers(forProfile spaceProfile: UUID?, in containers: [TabContainer]) -> [TabContainer] {
        containers.filter { $0.profileID == spaceProfile }
    }

    /// Move to Container ▸ on a tab's menu: offered in every space, listing its profile's containers and New Container…,
    /// which makes one for that profile (#2012); not there in incognito, which has no containers to point to.
    public enum MenuRow: Equatable, Sendable {
        case offered
        case hidden
    }

    /// With Tab containers off (`enabled`, #2047: "so it will not pollute the menu") the row is gone, except on a tab still
    /// in a container (`inContainer`), whose menu keeps it so the tab can be taken out of it.
    public static func menuRow(spaceProfile: UUID?, incognito: Bool, enabled: Bool = true, inContainer: Bool = false) -> MenuRow {
        incognito || (!enabled && !inContainer) ? .hidden : .offered
    }

    /// The container a new tab keeps where it opens: its own when the container is the space's profile's
    /// (`containerProfile`, nil for Default's), none in a space on another profile, where its pages load in the space's
    /// profile (a link or pop-up opened from a container's tab into it, a Little Window sent there). A tab that moves
    /// there goes by `arrival`.
    public static func kept(_ container: UUID?, spaceProfile: UUID?, containerProfile: UUID? = nil) -> UUID? {
        containerProfile == spaceProfile ? container : nil
    }

    /// What happens to a tab's container when it arrives in another space.
    public enum Arrival: Equatable, Sendable {
        /// It stays in its container: a space on Default, or a tab in none.
        case keeps
        /// It leaves its container and loads in the space's profile.
        case takesProfile
        /// It keeps its container until the person answers the question (`question`), at once.
        case asks
    }

    /// A tab arriving with a container of another profile (`containerProfile`, nil for Default's) in a space: one the
    /// person dragged or moved there asks, as a 1.0 setup does (Victor 16 Dec 2026), so a sign-in is never dropped unseen;
    /// a link Air Traffic Control routed there (`routed`) takes the space's profile, unasked, as Toni asked ("must take
    /// that space's profile"). In a space of the container's own profile it keeps it (#2012).
    public static func arrival(container: UUID?, spaceProfile: UUID?, routed: Bool, containerProfile: UUID? = nil) -> Arrival {
        guard container != nil, containerProfile != spaceProfile else { return .keeps }
        return routed ? .takesProfile : .asks
    }

    /// The space a tab opened straight into a container goes to (an `ext+container:` link, #1716, or Settings ▸ Containers ▸
    /// Clear Data…): the window's own space when it is on the container's profile (`containerProfile`, nil for Default),
    /// else the first space on it in the sidebar's order; nil when there is none, and a space on it is made for it.
    /// `spaces`: id and profile of each space, in order.
    public static func spaceForContainerTab(focused: UUID, spaces: [(id: UUID, profile: UUID?)],
                                            containerProfile: UUID? = nil) -> UUID? {
        if let f = spaces.first(where: { $0.id == focused }), f.profile == containerProfile { return f.id }
        return spaces.first { $0.profile == containerProfile }?.id
    }

    /// The space's default container (Discussion #1749, YamauchiT, Victor 17 Dec 2026): one of its profile's containers
    /// still in the list (#2012). Incognito keeps its own off-the-record profile, so it has none; a removed container, or
    /// one of another profile, leaves the space with none.
    public static func defaultContainer(_ spaceDefault: UUID?, spaceProfile: UUID?, incognito: Bool,
                                        in containers: [TabContainer], enabled: Bool = true) -> UUID? {
        guard offers(spaceProfile: spaceProfile, incognito: incognito, enabled: enabled) else { return nil }
        return TabContainerRule.container(of: spaceDefault, in: Self.containers(forProfile: spaceProfile, in: containers))?.id
    }

    /// The container a new tab opens in (Discussion #1749). One opened from another tab (a link, a pop-up, Peek, a
    /// duplicate) stays in that tab's container, or none if it has none, so a tab moved out of the default keeps its links
    /// out too. A tab from nothing (`fresh`: ⌘T, the command bar, a link from another app, a link dropped on the sidebar)
    /// opens in the space's default container. Move to Container ▸ still moves any one tab.
    public static func newTab(inherited: UUID?, fresh: Bool, spaceDefault: UUID?) -> UUID? {
        fresh ? inherited ?? spaceDefault : inherited
    }

    /// The title of the space on Default made when there is none (every space on a profile).
    public static let newSpaceTitle = L10n.tr("Containers")

    /// Whether a space asks what to do with its tabs in another profile's containers (`otherProfileTabs`): from 1.0 (when
    /// containers were Default's), from before the space changed profile, or dragged there, and not asked yet this
    /// session (`asked`; a tab dragged there clears it). Answering empties it of them, so the question doesn't come back,
    /// and nothing new is saved in sidebar.json.
    public static func asks(incognito: Bool, otherProfileTabs: Int, asked: Bool) -> Bool {
        !incognito && otherProfileTabs > 0 && !asked
    }

    /// The one-time question, as Toni put it.
    public struct Question: Equatable, Sendable {
        public let title: String
        public let message: String
        /// Suggested: the tabs go to a space on Default, keeping their containers and sign-ins.
        public let move: String
        /// The tabs leave their containers and load again with the space's sign-ins.
        public let keep: String
    }

    /// `space`: the space's title; `profile`: its profile's name; `containerProfile`: the name of the profile the
    /// containers belong to; `tabs`: how many of its tabs are in them; `target`: the space on that profile they would go
    /// to, nil when a new one is made.
    public static func question(space: String, profile: String, containerProfile: String, tabs: Int, target: String?) -> Question {
        let one = tabs == 1
        let these = one ? L10n.tr("1 tab in “\(space)” is in a container of \(containerProfile)")
            : L10n.tr("\(tabs) tabs in “\(space)” are in containers of \(containerProfile)")
        let destination = target.map { L10n.tr("to “\($0)”, a space on \(containerProfile),") }
            ?? L10n.tr("to a new space on \(containerProfile)")
        return Question(
            title: L10n.tr("Containers Belong to a Profile"),
            message: one
                ? L10n.tr("\(these), but “\(space)” uses the \(profile) profile. Move it \(destination) to keep its container and sign-ins, or keep it here: it leaves its container and loads again with \(profile)’s sign-ins.")
                : L10n.tr("\(these), but “\(space)” uses the \(profile) profile. Move them \(destination) to keep their containers and sign-ins, or keep them here: they leave their containers and load again with \(profile)’s sign-ins."),
            move: L10n.tr("Move to a space on \(containerProfile)"), keep: L10n.tr("Keep in \(space)"))
    }
}
