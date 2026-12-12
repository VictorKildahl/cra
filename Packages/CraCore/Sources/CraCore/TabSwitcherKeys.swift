import Foundation

/// What a key does while Arc's tab switcher (⌃Tab) is open: Tab / ⇧Tab and → / ← move (wrapping),
/// Return or Enter switches, Esc cancels. ` steps back, as in macOS's ⌘Tab switcher and in Arc
/// (GitHub #696), ⇧` forward; it is the key above Tab, a different key code on ISO keyboards.
public enum TabSwitcherKeys {
    public enum Action: Equatable, Sendable {
        case move(Int)
        case commit
        case cancel
    }

    /// `keyCode`: the key's virtual key code (NSEvent.keyCode).
    public static func action(keyCode: UInt16, shift: Bool) -> Action? {
        switch keyCode {
        case 48: .move(shift ? -1 : 1)        // Tab
        case 50, 10: .move(shift ? 1 : -1)    // `  (kVK_ANSI_Grave; kVK_ISO_Section, above Tab on ISO)
        case 124: .move(1)                    // →
        case 123: .move(-1)                   // ←
        case 53: .cancel                      // Esc
        case 36, 76: .commit                  // Return, Enter
        default: nil
        }
    }
}

/// Arc's keyboard ring (systemYellow under black dashes) on the tab a switcher picks: only when showing it took a change
/// of space, where the sidebar under the pointer is a new one and the selection alone doesn't say which row it is
/// (GitHub #12). ⌃Tab stays in its space and never rings; ⌃⌥Tab (#467) rings the tab it brings from another space,
/// which #1526 asked about. A click in the sidebar takes the ring away.
public enum TabSwitcherRing {
    /// `hidden` is Tabs & Links ▸ Behavior ▸ "Hide the tab switcher's keyboard ring" (#1526).
    public static func rings(changedSpace: Bool, hidden: Bool = false) -> Bool { !hidden && changedSpace }
    /// The ring stays on a tab only while that tab is the selected one: ⌃Tab, ⌘1 or anything else that selects
    /// another tab takes it away, so none is left behind on the tab the keys came from (#1526). A folder the command
    /// bar revealed is never selected, so its ring stays until a click.
    public static func stays(on ringed: UUID, isTab: Bool, selected: UUID?) -> Bool { !isTab || ringed == selected }
}
