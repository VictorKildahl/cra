import Foundation

/// Where an address entered in ⌘T opens, worked out before it opens: the tab in front (⌘L, an empty split pane), the
/// space an Air Traffic Control route sends it to (#421), the end of the group whose + row opened the bar (Open folders
/// on cards), or a new tab in the space in use. The address counts for
/// typed completion (#667) in the profile of the space it opens in. Counting it in the typing space's profile, as
/// Cra did, made a profile complete an address Air Traffic Control had sent to another profile, which Arc doesn't
/// (#864).
public enum TypedDestination: Equatable, Sendable {
    case selectedTab
    case routed(space: UUID)
    /// A new tab at the end of this group.
    case group(UUID)
    case newTab

    /// `loadsInSelectedTab`: ⌘L or an empty pane, and the tab may take another host. `route`: the space a route
    /// sends the address to, if it is another space that exists and the window isn't standalone. `group`: the group
    /// whose + row opened the bar, if it still exists; the person asked for a tab there, so an empty pane in front
    /// doesn't take the address, while a route still does, as it does for every new tab.
    public static func of(loadsInSelectedTab: Bool, route: UUID?, focused: UUID, group: UUID? = nil) -> TypedDestination {
        if loadsInSelectedTab && group == nil { return .selectedTab }
        if let route, route != focused { return .routed(space: route) }
        if let group { return .group(group) }
        return .newTab
    }

    /// The space whose profile the typed address counts in.
    public func space(focused: UUID) -> UUID {
        if case .routed(let space) = self { return space }
        return focused
    }
}
