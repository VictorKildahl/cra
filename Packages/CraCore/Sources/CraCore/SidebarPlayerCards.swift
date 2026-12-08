import Foundation

/// Which tabs get a card in the now-playing player at the bottom of the sidebar (issue #33, Arc's player):
/// those that played sound and aren't on screen in the window's panes, nor out in Picture in Picture,
/// oldest first as given. Settings ▸ Tabs ▸ "Sidebar player" off (#1317, not in Arc) shows none: the tabs
/// play on and Picture in Picture works as before, only the sidebar has no player.
public enum SidebarPlayerCards {
    public static func shown<ID: Hashable>(_ ids: [ID], onScreen: Set<ID>, pictureInPicture: Set<ID>, playerOn: Bool) -> [ID] {
        guard playerOn else { return [] }
        return ids.filter { !onScreen.contains($0) && !pictureInPicture.contains($0) }
    }
}
