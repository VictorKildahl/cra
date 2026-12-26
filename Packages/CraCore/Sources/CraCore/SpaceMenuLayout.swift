import Foundation

/// Arc's space menu (SpaceMenu.swift in Arc 1.171), the same from the space header's ••• and
/// right-click, the Library's Spaces cards and, since GitHub #339, a right-click on a space's
/// icon in the bottom bar (Arc 1.172.2): no Move Left or Move Right there, dragging reorders.
/// "Share Space…" is left out: it publishes the space through Arc's servers. Search Engine is
/// Cra's (#306).
public enum SpaceMenuLayout {
    public enum Item: Equatable, Sendable {
        case changeIcon, rename, editTheme, setProfile, defaultContainer, searchEngine
        case newFolder, liveFolders
        case lock, lockNow, unlock, removeLock
        case export
        case manageSpaces, hideSpaceHeader, showSpaceHeader
        case delete
    }

    /// Where the menu was opened.
    public enum Origin: Equatable, Sendable {
        case header, library, dock
    }

    /// The menu's groups, a separator between two. Arc offers Hide Space Header only while there
    /// is one space. Arc 1.176.0 opens this menu from the sidebar's empty part as well (captured
    /// 30 Nov 2026), the only place in the sidebar left to open it from while the header is hidden
    /// (Arc's single-space mode, or Settings ▸ Tabs ▸ Space header off with any number of spaces).
    /// Then Show Space Header takes Hide's place wherever the menu opens (Arc's strings call the two
    /// one toggle), and from the list and the top bar (`.header`) Change Space Icon… goes, as no icon
    /// is on screen there for its popover to point at; the dock's icon and a Library card's are, so
    /// their menus keep it. An incognito window's space (#413) has no profile to set (its pages all
    /// load in one off-the-record context), no Live Folders, no Export (its tabs never move into a
    /// saved space) and none of what the window's Spaces menu turns off there: Manage Spaces…, Hide
    /// Space Header, Delete Space. A card's menu in the Spaces manager (`.library`) leaves out Manage
    /// Spaces…, the page it is already on, and with more than one space the separator that only that
    /// row needs, as Arc 1.176.0's does (30 Nov 2026).
    /// Default Container ▸ (Discussion #1749, not in Arc) follows Set Profile in a space that offers containers (`containers`:
    /// on Default, with at least one container).
    /// Lock Space (Discussion #929, not in Arc) has a group of its own. While the space is locked its menu keeps only what
    /// tells nothing about its tabs and moves none: deleting or exporting it would put them in the Archive or another space.
    public static func sections(spaceCount: Int, incognito: Bool = false, headerHidden: Bool = false,
                                from origin: Origin = .header, containers: Bool = false,
                                lock: SpaceLock.State = .off) -> [[Item]] {
        if incognito { return [[.changeIcon, .rename, .editTheme, .searchEngine], [.newFolder]] }
        let look: [Item] = [.changeIcon, .rename, .editTheme, .setProfile] + (containers ? [.defaultContainer] : []) + [.searchEngine]
        var spaces: [Item] = origin == .library ? [] : [.manageSpaces]
        if headerHidden { spaces.append(.showSpaceHeader) } else if spaceCount == 1 { spaces.append(.hideSpaceHeader) }
        let hidesIcon = headerHidden && origin == .header
        if lock == .locked {
            return [[.changeIcon, .rename, .editTheme].filter { !hidesIcon || $0 != .changeIcon }, [.unlock, .removeLock], spaces]
                .filter { !$0.isEmpty }
        }
        return [
            hidesIcon ? look.filter { $0 != .changeIcon } : look,
            [.newFolder, .liveFolders],
            lock == .off ? [.lock] : [.lockNow, .removeLock],
            [.export],
            spaces,
            [.delete],
        ].filter { !$0.isEmpty }
    }

    /// Whether choosing `item` opens the space first. From the dock on a space that isn't open,
    /// Arc switches to it for Edit Theme Color… (the editor previews on the sidebar). Cra also
    /// switches for Rename Space…, so its dialog renames the space in view (Arc does nothing
    /// there), and New Folder, whose name field is in the space's list. Change Space Icon… points
    /// at the clicked icon and leaves the open space open, as in Arc.
    public static func opensSpaceFirst(_ item: Item, from origin: Origin, spaceIsOpen: Bool) -> Bool {
        guard origin == .dock, !spaceIsOpen else { return false }
        switch item {
        case .rename, .editTheme, .newFolder: return true
        default: return false
        }
    }
}
