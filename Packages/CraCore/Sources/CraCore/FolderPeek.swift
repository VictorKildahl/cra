/// Arc keeps the open tab in sight when it sits in a closed folder (GitHub #85). Arc 1.171, 2 Nov
/// 2026: picking such a tab (from the command bar, say) leaves the folders closed and lists the
/// tab one level under the outermost closed one, whose glyph gets three dots; Arc's window state
/// keeps it as `expandedItems: [folder: .peeked([tab ids])]`. Opening that folder shows all of it
/// again; closing it keeps only the open tab in sight, as a closed folder always does.
public enum FolderPeek {
    /// The folder a tab is listed under while it is open: the outermost closed one among its
    /// folders, which run from the outermost in. Nil when they are all open.
    public static func host<ID: Hashable>(folders: [ID], isExpanded: (ID) -> Bool) -> ID? {
        folders.first { !isExpanded($0) }
    }

    /// The peeks once `tab` is open; tabs already peeked stay, as in Arc.
    public static func opening<ID: Hashable>(_ tab: ID, folders: [ID], isExpanded: (ID) -> Bool,
                                             peeks: [ID: [ID]]) -> [ID: [ID]] {
        guard let host = host(folders: folders, isExpanded: isExpanded), peeks[host]?.contains(tab) != true else { return peeks }
        var out = peeks
        out[host, default: []].append(tab)
        return out
    }

    /// The peeks once `folder` opens (nothing to keep in sight) or closes (only the open tab,
    /// when it is inside).
    public static func expanding<ID: Hashable>(_ folder: ID, _ expanded: Bool, openTabInside: ID?,
                                               peeks: [ID: [ID]]) -> [ID: [ID]] {
        var out = peeks
        out[folder] = expanded ? nil : openTabInside.map { [$0] }
        return out
    }

    /// Whether a click on a folder's row opens it: a closed one always does, also while it keeps
    /// the open tab in sight. Arc 1.171 doesn't open those (real clicks, 2 Nov 2026), which left
    /// the rest of the folder out of reach until the tab closed (GitHub #213). Closing it again
    /// keeps the open tab in sight, as before.
    public static func clickOpens(expanded: Bool) -> Bool {
        !expanded
    }

    /// The peeks once `tab` closes (⌘W) or leaves the sidebar.
    public static func removing<ID: Hashable>(_ tab: ID, peeks: [ID: [ID]]) -> [ID: [ID]] {
        var out: [ID: [ID]] = [:]
        for (folder, tabs) in peeks {
            let kept = tabs.filter { $0 != tab }
            if !kept.isEmpty { out[folder] = kept }
        }
        return out
    }

    /// The rows a closed folder lists under itself: its peeked tabs that are still inside it,
    /// in sidebar order (`tabsInside`, nested folders included).
    public static func listed<ID: Hashable>(in folder: ID, peeks: [ID: [ID]], tabsInside: [ID]) -> [ID] {
        guard let peeked = peeks[folder], !peeked.isEmpty else { return [] }
        let wanted = Set(peeked)
        return tabsInside.filter(wanted.contains)
    }

    /// The tabs a closed folder or group keeps in sight (Discussion #1031): its peeked ones (`listed`), and with Settings ▸
    /// General ▸ "Show loaded tabs in closed folders" on every tab inside it whose page is loaded as well, in sidebar order
    /// (`tabsInside`, nested folders included). A tab put to sleep goes back inside until it loads again. Off is Arc's:
    /// only the peeked ones, and `tabsInside` isn't read. The sidebar's rows and the tabs ⌘W hands over to both come from
    /// here, so a close never skips a row in sight.
    public static func shown<ID: Hashable>(peeked: [ID], showsLoaded: Bool, isLoaded: (ID) -> Bool, tabsInside: () -> [ID]) -> [ID] {
        guard showsLoaded else { return peeked }
        let kept = Set(peeked)
        return tabsInside().filter { kept.contains($0) || isLoaded($0) }
    }

    /// What Arc's − on a closed folder ("Close This Folder", #1493) closes with one press: the tabs it keeps in sight
    /// (`shown`) and every other tab inside it whose page is loaded, in sidebar order (`tabsInside`, nested folders
    /// included). Arc keeps only the open tab in sight, but its − closes the folder's other open tabs as well (gdHabits'
    /// recording, 14 Dec 2026), so none of them comes into sight in its place and asks for another press.
    public static func closedByMinus<ID: Hashable>(inSight: [ID], isLoaded: (ID) -> Bool, tabsInside: [ID]) -> [ID] {
        let kept = Set(inSight)
        return tabsInside.filter { kept.contains($0) || isLoaded($0) }
    }
}
