import Foundation

/// Where New Folder puts its folder in a space's Pinned, from the Tabs menu, its shortcut, the sidebar's + menu and a
/// space's menu (GitHub #1649). With Settings ▸ Tabs & Links ▸ New tabs ▸ "New folders at the top" on, the default and
/// what Cra always did, it is first; off, it goes after the last pinned tab or folder, where the issue's reporter says
/// Arc puts it. New Folder Inside, New Folder with N Items and New Group on cards keep their own places.
public enum NewFolderPlacement {
    /// The index in Pinned's `children` for a new folder, Pinned holding `pinnedCount` rows.
    public static func index(pinnedCount: Int, atTop: Bool) -> Int {
        atTop ? 0 : max(pinnedCount, 0)
    }
}
