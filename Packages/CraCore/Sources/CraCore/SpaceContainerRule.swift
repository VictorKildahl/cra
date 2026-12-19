import Foundation

/// Each space uses a profile or tab containers, never both (Discussion #1749, Toni's "way 3", Victor 16 Dec 2026). Containers
/// work in spaces on Default and are the same in each of them; a space on a profile keeps that profile's sign-ins and shows
/// no containers, as Arc's profiles have none. A tab that goes into a profile space takes the space's profile, and tabs a
/// 1.0 setup left in containers in a profile space (or a Default space that gets a profile) are asked about once.
public enum SpaceContainerRule {
    /// Whether a space offers containers (Move to Container ▸ and what a tab opens in): on Default only, never incognito,
    /// and not while Settings ▸ Containers ▸ Tab containers is off (`enabled`, #2047).
    public static func offers(spaceProfile: UUID?, incognito: Bool, enabled: Bool = true) -> Bool {
        enabled && spaceProfile == nil && !incognito
    }

    /// Move to Container ▸ on a tab's menu: offered in a space on Default; dimmed in a space on a profile, with the reason
    /// under it, so a person on a profile space sees why it does nothing (Macstein23 on Discord, 18 Dec 2026: "the second
    /// one will not give me the option"); not there in incognito, which has no containers to point to.
    public enum MenuRow: Equatable, Sendable {
        case offered
        case dimmed(reason: String)
        case hidden
    }

    /// The reason a space on a profile dims Move to Container ▸, one short line.
    public static let profileSpaceReason = "Only in spaces on the Default profile"

    /// With Tab containers off (`enabled`, #2047: "so it will not pollute the menu") the row is gone, except on a tab still
    /// in a container (`inContainer`), whose menu keeps it so the tab can be taken out of it.
    public static func menuRow(spaceProfile: UUID?, incognito: Bool, enabled: Bool = true, inContainer: Bool = false) -> MenuRow {
        if incognito || (!enabled && !inContainer) { return .hidden }
        return offers(spaceProfile: spaceProfile, incognito: false) ? .offered : .dimmed(reason: profileSpaceReason)
    }

    /// The container a new tab keeps where it opens: its own in a space on Default, none in a space on a profile, where its
    /// pages load in the space's profile (a link or pop-up opened from a container's tab into a profile space, a Little
    /// Window sent there). A tab that moves there goes by `arrival`.
    public static func kept(_ container: UUID?, spaceProfile: UUID?) -> UUID? { spaceProfile == nil ? container : nil }

    /// What happens to a tab's container when it arrives in another space.
    public enum Arrival: Equatable, Sendable {
        /// It stays in its container: a space on Default, or a tab in none.
        case keeps
        /// It leaves its container and loads in the space's profile.
        case takesProfile
        /// It keeps its container until the person answers the question (`question`), at once.
        case asks
    }

    /// A tab arriving in a space on a profile with a container: one the person dragged or moved there asks, as a 1.0 setup
    /// does (Victor 16 Dec 2026), so a sign-in is never dropped unseen; a link Air Traffic Control routed there (`routed`)
    /// takes the space's profile, unasked, as Toni asked ("must take that space's profile").
    public static func arrival(container: UUID?, spaceProfile: UUID?, routed: Bool) -> Arrival {
        guard container != nil, spaceProfile != nil else { return .keeps }
        return routed ? .takesProfile : .asks
    }

    /// The space a tab opened straight into a container goes to (an `ext+container:` link, #1716, or Settings ▸ Containers ▸
    /// Clear Data…): the window's own space when it is on Default, else the first space on Default in the sidebar's order;
    /// nil when every space is on a profile, and a space on Default is made for it.
    /// `spaces`: id and profile of each space, in order.
    public static func spaceForContainerTab(focused: UUID, spaces: [(id: UUID, profile: UUID?)]) -> UUID? {
        if let f = spaces.first(where: { $0.id == focused }), f.profile == nil { return f.id }
        return spaces.first { $0.profile == nil }?.id
    }

    /// The space's default container (Discussion #1749, YamauchiT, Victor 17 Dec 2026): one still in the list, in a space
    /// on Default. A space on a profile already keeps its sign-ins apart, and incognito its own off-the-record profile, so
    /// neither has one; a removed container leaves the space with none.
    public static func defaultContainer(_ spaceDefault: UUID?, spaceProfile: UUID?, incognito: Bool,
                                        in containers: [TabContainer], enabled: Bool = true) -> UUID? {
        guard offers(spaceProfile: spaceProfile, incognito: incognito, enabled: enabled) else { return nil }
        return TabContainerRule.container(of: spaceDefault, in: containers)?.id
    }

    /// The container a new tab opens in (Discussion #1749). One opened from another tab (a link, a pop-up, Peek, a
    /// duplicate) stays in that tab's container, or none if it has none, so a tab moved out of the default keeps its links
    /// out too. A tab from nothing (`fresh`: ⌘T, the command bar, a link from another app, a link dropped on the sidebar)
    /// opens in the space's default container. Move to Container ▸ still moves any one tab.
    public static func newTab(inherited: UUID?, fresh: Bool, spaceDefault: UUID?) -> UUID? {
        fresh ? inherited ?? spaceDefault : inherited
    }

    /// The title of the space on Default made when there is none (every space on a profile).
    public static let newSpaceTitle = "Containers"

    /// Whether a space asks what to do with its container tabs: a space on a profile that still holds tabs in containers,
    /// from 1.0, from before it got the profile or dragged there, and that has not been asked yet this session (`asked`; a
    /// tab dragged there clears it). Answering empties
    /// it of container tabs, so the question doesn't come back, and nothing new is saved in sidebar.json.
    public static func asks(spaceProfile: UUID?, incognito: Bool, containerTabs: Int, asked: Bool) -> Bool {
        spaceProfile != nil && !incognito && containerTabs > 0 && !asked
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

    /// `space`: the space's title; `profile`: its profile's name; `tabs`: how many of its tabs are in containers;
    /// `target`: the space on Default they would go to, nil when a new one is made.
    public static func question(space: String, profile: String, tabs: Int, target: String?) -> Question {
        let one = tabs == 1
        let these = one ? "1 tab in “\(space)” is in a container" : "\(tabs) tabs in “\(space)” are in containers"
        let them = one ? "it" : "them"
        let destination = target.map { "to “\($0)”, a space on Default," } ?? "to a new space on Default"
        return Question(
            title: "Containers Work in Spaces on Default",
            message: "\(these), but “\(space)” uses the \(profile) profile. Move \(them) \(destination) to keep "
                + (one ? "its container" : "their containers") + " and sign-ins, or keep \(them) here: "
                + (one ? "it leaves its container and loads" : "they leave their containers and load") + " again with \(profile)’s sign-ins.",
            move: "Move to a space on Default", keep: "Keep in \(space)")
    }
}
