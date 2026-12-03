import Foundation

/// Settings ▸ General ▸ "Fade pinned tabs that aren’t loaded" (Cra's own, not in Arc; asked on X by @chandra_7852 and
/// others, Victor 2 Dec 2026): a pinned tab whose page isn't open, never loaded since launch or put to sleep
/// (TabSleepPolicy), shows its icon and title faded, as Zen draws its unloaded tabs. The open tab never fades: it is
/// loading. Today's tabs stay as they are, and so does every row with the switch off, as in Arc.
public enum UnloadedTabFade {
    /// The icon's and the title's opacity on a faded row.
    public static let opacity: Double = 0.5

    /// How opaque a tab row's icon and title are.
    /// - Parameters:
    ///   - enabled: the setting.
    ///   - pinned: the row is in Pinned (or a folder in it).
    ///   - awake: a window holds a live page for the tab (not discarded by tab sleeping).
    ///   - selected: the tab is open in its window.
    public static func opacity(enabled: Bool, pinned: Bool, awake: Bool, selected: Bool) -> Double {
        enabled && pinned && !awake && !selected ? opacity : 1
    }
}
