import Foundation

/// Arc's Blank Window (File ▸ Blank Window, ⌃⌘N; GitHub #220): a normal (not incognito) window whose
/// sidebar is its own, on the profile of the space it was opened from (#954). Arc keeps it as a `standalone` sidebar container keyed by the window
/// (`sidebarContext: standalone` in StorableWindows.json, `{standalone: <window id>}` in
/// StorableSidebar.json) beside the global one every other window shares. Seen in Arc 1.172
/// (6 Nov 2026): the header reads "This Window", there are no favorites, no pinned section and no
/// space icons, the command bar opens, and closing the window removes its container. Its + does
/// nothing. "Move to…" lists the spaces; picking one moves the window's tabs to the top of that
/// space's Today, opens its open tab in the main window and closes the Blank Window.
/// Cra gives the window a space of its own that no space list shows (`Space.standaloneWindowID`).
public enum BlankWindow {
    /// The sidebar header, Arc's words.
    public static let title = L10n.tr("This Window")

    /// Arc's theme-less window draws Arc's colourless theme, following macOS (#1401). Offline Arc 1.176.1, 10 Dec 2026: a
    /// space with the colourless theme reads what a Blank Window reads beside it, active and inactive, on both halves (150,
    /// 20 pt: 220 219 242 → 233 232 255 light, 37 37 56 → 11 10 29 dark). Until then Cra drew colours of its own fitted on
    /// inactive captures (#DCDBF3 to #E6E3EF light, #222337 to #2B273A dark), which went paler still behind another app
    /// once #1401 shifted opaque themes there.
    public static let theme = SpaceThemeVariants.colourless(appearance: "auto")

    /// The space a new Blank Window shows, with its three containers. `profileID` is the profile of the
    /// space it was opened from (nil: Default): Arc 1.174.3 saves a Blank Window opened from a space on a
    /// second profile with that profile, and one from a space on Default with Default (#954, discussion #728).
    public static func space(window: UUID, at date: Date, id: UUID = UUID(), profileID: UUID? = nil) -> (space: Space, containers: [SidebarItem]) {
        let favorites = SidebarItem.container(.favorites(spaceID: id))
        let pinned = SidebarItem.container(.pinned(spaceID: id))
        let today = SidebarItem.container(.today(spaceID: id))
        let space = Space(id: id, title: title, emoji: "", theme: theme, favoritesContainerID: favorites.id,
                          pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: date,
                          profileID: profileID, standaloneWindowID: window)
        return (space, [favorites, pinned, today])
    }

    /// The order of the spaces a sidebar lists, from a saved file: the saved order, then any
    /// space the order missed. A Blank Window's space is never listed.
    public static func spaceOrder(saved: [UUID], spaces: [Space]) -> [UUID] {
        let listed = spaces.filter { $0.standaloneWindowID == nil }
        let known = Set(listed.map(\.id))
        var order = saved.filter { known.contains($0) }
        for s in listed where !order.contains(s.id) { order.append(s.id) }
        return order
    }

    /// Blank Windows' spaces whose window is not among the saved windows (windows.json lost or
    /// reset, or a crash between the two files): they go, as the window would have taken them.
    public static func orphans(spaces: [Space], windows: [WindowSession]) -> Set<UUID> {
        Set(spaces.compactMap { s in
            guard let wid = s.standaloneWindowID else { return nil }
            return windows.contains { $0.id == wid && $0.focusedSpaceID == s.id } ? nil : s.id
        })
    }
}
