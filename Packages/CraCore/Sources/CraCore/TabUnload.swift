import Foundation

/// A tab's "Unload Tab" (Cra's own, not in Arc: Zen's Unload Tab, asked on X by @NandiyaLive, Victor 5 Dec 2026), in its
/// right-click menu and the command bar: the tab's page closes now, as tab sleeping closes it after hours unseen, and the
/// tab stays where it is, on the page it was on. Opened again, it loads that page with its back and forward list
/// (PageHistory). The open tab hands over first, as a pinned tab's ⌘W does.
public enum TabUnload {
    /// The row is on every tab, dimmed while the tab has no live page (never loaded, or already put to sleep).
    public static func isEnabled(awake: Bool) -> Bool { awake }

    /// The open tab unloading: the tab to show instead, the newest of the tabs the window showed before
    /// (`shownBefore`, ShownTabs) that `counts` (still loaded, in the same space) and isn't one of its own `panes`;
    /// nil when there is none, and the window shows no tab, as after a pinned tab's ⌘W.
    public static func successor<ID: Equatable>(unloading panes: [ID], shownBefore: [ID], counts: (ID) -> Bool) -> ID? {
        shownBefore.first { !panes.contains($0) && counts($0) }
    }
}
