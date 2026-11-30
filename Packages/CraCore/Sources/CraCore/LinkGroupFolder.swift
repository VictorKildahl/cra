import Foundation

/// Settings ▸ Links ▸ "Group links you ⌘-click" (Cra's own, off by default), after Dia 1.58.1's "⌘-clicking links creates
/// tab groups", measured on a running Dia (30 Nov 2026): ⌘-clicking a link in a loose Today tab makes a folder named
/// "Group N" in that tab's place, open, holding the tab and then the link's tab; the tab stays the one shown. Every
/// further ⌘-click from a tab in that folder adds its link's tab at the folder's end. When the folder is down to one tab
/// (the others closed or moved out) it goes away and that tab takes its place, so the folder is only there while the
/// links are. Renaming it keeps it as a plain folder.
public enum LinkGroupFolder {
    public enum Plan: Equatable, Sendable {
        /// Not grouped: the tab goes where a background link's tab goes anyway (`LinkTabPlacement`).
        case none
        /// Into the link group `source` is in, at `index` (its end).
        case append(folder: UUID, index: Int)
        /// A new folder named `name` at `index` among `parent`'s children (where `source` is now), `source` moved into it.
        case group(parent: UUID, index: Int, name: String)
    }

    /// Where a link ⌘-clicked in `source` goes. Only a tab in Today or in a link group is grouped: a pinned tab's or a
    /// favorite's links, a pane of a split and a tab in a folder of its own open as they always have.
    public static func plan(source: UUID, item: (UUID) -> SidebarItem?, folderTitles: Set<String>) -> Plan {
        guard let tab = item(source), tab.isTab, let parentID = tab.parentID, let parent = item(parentID) else { return .none }
        if parent.isLinkGroup { return .append(folder: parentID, index: parent.children.count) }
        guard case .today? = parent.container, let at = parent.children.firstIndex(of: source) else { return .none }
        return .group(parent: parentID, index: at, name: name(taken: folderTitles))
    }

    /// Dia's name for a new group, "Group N", the lowest N no folder in the space is called already.
    public static func name(taken: Set<String>) -> String {
        var n = 1
        while taken.contains("Group \(n)") { n += 1 }
        return "Group \(n)"
    }

    /// A link group with one tab or none left goes away.
    public static func dissolves(_ folder: SidebarItem) -> Bool { folder.isLinkGroup && folder.children.count <= 1 }
}
