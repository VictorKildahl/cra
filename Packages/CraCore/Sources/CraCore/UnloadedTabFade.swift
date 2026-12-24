import Foundation

/// Settings ▸ General ▸ "Fade pinned tabs that aren’t loaded" (Cra's own, not in Arc; asked on X by @chandra_7852 and
/// others, Victor 2 Dec 2026): a pinned tab whose page isn't open, never loaded since launch or put to sleep
/// (TabSleepPolicy), shows its icon and title faded, as Zen draws its unloaded tabs. The open tab never fades: it is
/// loading. Today's tabs stay as they are, and so does every row with the switch off, as in Arc.
///
/// Settings ▸ General ▸ "Fade Today tabs that aren’t loaded" (Cra's own, not in Arc; asked on X by @NandiyaLive, "it only
/// fades pinned tabs", Victor 5 Dec 2026) does the same for the tabs in Today, on its own switch, so turning one on never
/// changes the other's rows.
///
/// Favorites (Cra's own, not in Arc; asked in #1715, Victor 15 Dec 2026) fade the same way on a third switch: a favorite
/// whose page isn't loaded draws its icon faded, and the open one never does.
///
/// A split's row follows the switch of the section it is in, pane by pane (#2549).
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
        opacity(fadePinned: enabled, fadeToday: false, pinned: pinned, awake: awake, selected: selected)
    }

    /// How opaque a tab row's icon and title are, with both switches.
    /// - Parameters:
    ///   - fadePinned: "Fade pinned tabs that aren’t loaded".
    ///   - fadeToday: "Fade Today tabs that aren’t loaded".
    ///   - pinned: the row is in Pinned (or a folder in it); otherwise it is in Today.
    ///   - awake: a window holds a live page for the tab (not discarded by tab sleeping).
    ///   - selected: the tab is open in its window.
    public static func opacity(fadePinned: Bool, fadeToday: Bool, pinned: Bool, awake: Bool, selected: Bool) -> Double {
        (pinned ? fadePinned : fadeToday) && !awake && !selected ? opacity : 1
    }

    /// How opaque a folder's glyph and name are (#2233, Victor 21 Dec 2026): faded, on the switch of its section, when it
    /// holds tabs and none of them has a live page or is open. One loaded or open tab, or no tabs at all, keeps it whole.
    /// - Parameters:
    ///   - fadePinned: "Fade tabs that aren’t loaded" ▸ Pinned.
    ///   - fadeToday: "Fade tabs that aren’t loaded" ▸ Today.
    ///   - pinned: the folder is in Pinned (or a folder in it); otherwise it is in Today.
    ///   - tabs: each tab in the folder, its subfolders' too: whether a window holds a live page for it, and whether it is open.
    public static func folderOpacity(fadePinned: Bool, fadeToday: Bool, pinned: Bool, tabs: [(awake: Bool, selected: Bool)]) -> Double {
        (pinned ? fadePinned : fadeToday) && !tabs.isEmpty && tabs.allSatisfy({ !$0.awake && !$0.selected }) ? opacity : 1
    }

    /// How opaque a split row is (#2549): each pane's icon and title on its own page, as a split favorite's are, and the one
    /// name a renamed split shows for them all, faded when none of its pages is loaded, as a folder's.
    /// - Parameters:
    ///   - fadePinned: "Fade tabs that aren’t loaded" ▸ Pinned.
    ///   - fadeToday: "Fade tabs that aren’t loaded" ▸ Today.
    ///   - pinned: the split is in Pinned (or a folder in it); otherwise it is in Today.
    ///   - selected: the split is open in its window, which loads every pane.
    ///   - awake: for each pane, whether a window holds a live page for it.
    public static func splitOpacity(fadePinned: Bool, fadeToday: Bool, pinned: Bool, selected: Bool, awake: [Bool]) -> (panes: [Double], name: Double) {
        (awake.map { opacity(fadePinned: fadePinned, fadeToday: fadeToday, pinned: pinned, awake: $0, selected: selected) },
         folderOpacity(fadePinned: fadePinned, fadeToday: fadeToday, pinned: pinned, tabs: awake.map { (awake: $0, selected: selected) }))
    }

    /// How opaque a favorite's icon is (each pane's, for a split favorite).
    /// - Parameters:
    ///   - fadeFavorites: "Fade tabs that aren’t loaded" ▸ Favorites.
    ///   - awake: a window holds a live page for the favorite (or this pane of it).
    ///   - selected: the favorite is open in its window.
    public static func favoriteOpacity(fadeFavorites: Bool, awake: Bool, selected: Bool) -> Double {
        fadeFavorites && !awake && !selected ? opacity : 1
    }
}
