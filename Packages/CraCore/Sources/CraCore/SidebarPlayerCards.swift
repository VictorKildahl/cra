import Foundation

/// Which tabs get a card in the now-playing player at the bottom of the sidebar (issue #33, Arc's player):
/// those that played sound and aren't on screen in the window's panes, nor out in Picture in Picture,
/// oldest first as given. Settings ▸ Tabs ▸ "Sidebar player" off (#1317, not in Arc) shows none: the tabs
/// play on and Picture in Picture works as before, only the sidebar has no player.
public enum SidebarPlayerCards {
    /// `carded` (#1818): the tabs that earned a card (`carded(_:listed:playing:onScreen:)`); nil leaves every listed
    /// tab out of sight in.
    public static func shown<ID: Hashable>(_ ids: [ID], onScreen: Set<ID>, pictureInPicture: Set<ID>, playerOn: Bool,
                                           carded: Set<ID>? = nil) -> [ID] {
        guard playerOn else { return [] }
        return ids.filter { !onScreen.contains($0) && !pictureInPicture.contains($0) && carded?.contains($0) != false }
    }

    /// #1818, Arc: a tab earns its card as it leaves the window's panes while playing (into Picture in Picture too), or
    /// when it starts playing out of sight. A tab left while paused gets none: Cra gave one to every tab that had played
    /// since it loaded. Once earned the card stays while the tab is paused (from the card, or by ✕ on its Picture in
    /// Picture, which pauses), until the tab is on screen again; leaving it then asks again. `previous` is the last
    /// answer, `listed` the tabs the player knows (NowPlaying's entries), `playing` those playing now.
    public static func carded<ID: Hashable>(_ previous: Set<ID>, listed: [ID], playing: Set<ID>, onScreen: Set<ID>) -> Set<ID> {
        Set(listed.filter { !onScreen.contains($0) && (previous.contains($0) || playing.contains($0)) })
    }
}
