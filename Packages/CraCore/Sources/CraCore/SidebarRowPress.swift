import Foundation

/// Arc 1.172.1's sidebar press (SidebarBouncyClickCell, AppTrayItemViewAppKit.isPressed); see
/// "Pressing a sidebar row" in docs/arc-reverse-engineering.md.
public enum SidebarRowPress {
    public enum Row: Sendable {
        case tab, split, newTab, favorite, other
    }

    public static func scale(_ row: Row) -> Double { row == .favorite ? 0.99 : 0.992 }
    public static let dampingRatio = 0.5
    public static let response = 0.2
    public static var stiffness: Double { pow(2 * .pi / response, 2) }
    public static var damping: Double { 4 * .pi * dampingRatio / response }

    /// Arc switches tabs on the press, not the release (Arc 1.173.1, 12 Nov 2026, live: 250 ms into
    /// a held press the window already shows the pressed tab, and a press that becomes a drag has
    /// switched too). A ⌘ or ⇧ press (picking), a double-click's second press (rename) and a press
    /// with ⌃ (the menu) still act on the release, as Arc's ⌘-press does. So does a press on one of
    /// several picked tabs: switching there drops the picks, and a drag from it moves them all.
    ///
    /// Cra's own: a press on a tab that isn't one of the split the window shows waits for the release too (Victor,
    /// 8 Dec 2026: "when i click and hold to drag, it switches to that tab immediately, so i cant drag it into the
    /// right position of the split view"). The split stays on screen while the drag aims at a place in it; a click
    /// still opens the tab.
    public static func selectsOnPress(_ row: Row, clickCount: Int, modified: Bool, inPicks: Bool = false,
                                      outsideShownSplit: Bool = false) -> Bool {
        row == .tab && clickCount == 1 && !modified && !inPicks && !outsideShownSplit
    }

    /// What a click on a tab's row does once released (or pressed, for a plain one).
    public enum TabClick: Equatable, Sendable {
        /// ⌘ picks the tab, ⇧ the range up to it.
        case pick(range: Bool)
        case rename
        /// The tab opens in Split View with the open one, as the tab menu's Open in Split View.
        case openInSplit
        case select
    }

    /// ⌥ on a tab other than the open one splits them: Arc's `alternateClick` way into Split View
    /// (SplitViewEnteredSource, docs/arc-reverse-engineering.md), which Cra had not done ("That was a
    /// core Arc thing", #922). `canSplit` is what the menu row needs: a tab open in
    /// the space the row is in, with a page. Otherwise ⌥ is a plain click. ⌘ and ⇧ pick, as before.
    public static func tabClick(command: Bool, shift: Bool, option: Bool, clickCount: Int, isOpen: Bool, canSplit: Bool) -> TabClick {
        if command || shift { return .pick(range: shift) }
        if clickCount == 2 { return .rename }
        if option, clickCount == 1, !isOpen, canSplit { return .openInSplit }
        return .select
    }

    /// ⌥⌘ on a tab (its row, its pane in a split's row, its favorite) opens a copy of its page in a Little Window,
    /// as in Arc; the tab stays where it is. Asked before the click's other meanings, so ⌘ doesn't pick the row first.
    /// Not behind "⌥⌘-click opens a Little Window", which is Arc's switch for links. `modifiers` is AppKit's
    /// `NSEvent.ModifierFlags.rawValue`; Caps Lock and Fn don't count. A tab with no page has nothing to copy.
    public static func opensLittleWindow(modifiers: UInt, hasPage: Bool) -> Bool {
        KeyChord.Modifiers(rawValue: modifiers).intersection([.shift, .control, .option, .command]) == [.option, .command]
            && hasPage
    }

    /// Arc skips the second press of a double-click on tabs and splits only.
    public static func pushesIn(_ row: Row, clickCount: Int) -> Bool {
        switch row {
        case .tab, .split: return clickCount == 1
        case .newTab, .favorite: return true
        case .other: return false
        }
    }
}
