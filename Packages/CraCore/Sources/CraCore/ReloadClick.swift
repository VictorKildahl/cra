/// A click on Reload (↻) in the sidebar's address row or a toolbar (#1149). Arc, Safari and Chrome duplicate the tab on a
/// ⌘-click; Chrome leaves the copy in the background and brings it to the front with ⇧ as well, as a ⌘-clicked link
/// does. A middle click duplicates as a ⌘-click does, as Chrome's. ⌘R and a plain click reload.
public enum ReloadClick {
    public enum Action: Equatable, Sendable {
        case reload
        /// A copy of the tab right after it (SidebarStore.duplicateTab), opened when `select`.
        case duplicate(select: Bool)
    }

    public static func action(commandHeld: Bool, shiftHeld: Bool, byMouse: Bool, middleButton: Bool = false) -> Action {
        middleButton || (commandHeld && byMouse) ? .duplicate(select: shiftHeld) : .reload
    }
}
