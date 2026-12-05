import Foundation

/// Settings ▸ Links ▸ "⌥⇧-click opens tab in group" (Cra's own, not in Arc, after Dia), off by default: a link ⌥⇧-clicked in
/// a tab of a group opens as a tab in that group, where new tabs go (its top with Settings ▸ Tabs ▸ "New tabs at the top"
/// on, its end with it off), behind the page, as a ⌘-clicked link opens one, and no Peek
/// opens. Every kind of group counts, in Today or pinned, at any depth: a folder a person made, a ⌘-click group, a Tidy
/// Tabs group. A pane of a split in a group opens it in the split's group. From a tab in no group, a favorite,
/// or a tab of a live folder, which fills itself (nothing is dropped into one), the click stays what it was: a
/// Shift-click, a Peek while Settings ▸ Links' Shift-click Peek is on. ⇧ alone is never taken. The rule doesn't read
/// "Open folders on cards", so it holds with cards on or off.
///
/// Chromium reports a ⌥⇧-click as a Shift-click (a new window: Blink's `NavigationPolicyFromEventModifiers` lets ⇧ win
/// over ⌥) and hands Cra no keys, so the keys are the click's own, the page's last mouse-up or Return, as
/// `LittleWindowTrigger` reads a ⌥⌘-click's; not the ones held when the engine asks.
public enum GroupLinkClick {
    private static let relevant: KeyChord.Modifiers = [.shift, .control, .option, .command]

    /// Where the tab of a link to `url` clicked in `source` goes, when the click is one the switch takes: the switch is on
    /// (`enabled`, AppSettings' optionShiftClickOpensTabInGroup), the page's last click had ⌥⇧ and no ⌘ or ⌃
    /// (`clickModifiers`, AppKit's flags; Caps Lock and Fn don't count) `clickAge` seconds ago (-1: none in this page),
    /// the link is a page's own address, and `source` is in a group (`groupSlot`). `atTop`: Settings ▸ Tabs ▸ "New tabs
    /// at the top", the group's top when on, its end when off. Nil: the click stays a Shift-click.
    public static func slot(_ url: String, from source: UUID, clickModifiers: UInt, clickAge: TimeInterval, enabled: Bool,
                            atTop: Bool, item: (UUID) -> SidebarItem?) -> LinkTabPlacement.Slot? {
        guard enabled, KeyChord.Modifiers(rawValue: clickModifiers).intersection(relevant) == [.option, .shift],
              clickAge >= 0, clickAge <= LinkSplitClick.freshness, isPage(url) else { return nil }
        return groupSlot(of: source, atTop: atTop, item: item)
    }

    /// Where new tabs go in the group `source` is in, or in the group its split is in: its top (`atTop`) or its end; nil
    /// when that is no group: Today, Pinned or Favorites itself, a folder of favorites, or a live folder or a folder
    /// inside one.
    public static func groupSlot(of source: UUID, atTop: Bool, item: (UUID) -> SidebarItem?) -> LinkTabPlacement.Slot? {
        guard let found = LinkTabPlacement.groupSlot(of: source, atTop: atTop, item: item) else { return nil }
        if case .favorites = found.section { return nil }
        return found.slot
    }

    private static func isPage(_ url: String) -> Bool {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), let host = u.host, !host.isEmpty else { return false }
        return scheme == "http" || scheme == "https"
    }
}
