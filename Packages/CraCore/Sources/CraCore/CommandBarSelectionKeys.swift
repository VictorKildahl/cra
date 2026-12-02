/// Arc's command bar moves its selection with ⌃J (down a row) and ⌃K (up), as with ⌃N and ⌃P, which macOS's text
/// key bindings already send as moveDown/moveUp (Arc 1.175, measured 2 Dec 2026 on an offline copy with "page" typed:
/// ⌃J, ⌃J, ⌃K went to the second row, the third, then the second again, the field showing each row's address; #1102).
/// In a text field ⌃K deletes to the end of the line and ⌃J does nothing, so the bar takes them first.
public enum CommandBarSelectionKeys {
    /// Rows to move for a key pressed with only Control held: +1 for J, -1 for K, nil for anything else.
    public static func step(character: String?, controlOnly: Bool) -> Int? {
        guard controlOnly else { return nil }
        switch character?.lowercased() {
        case "j": return 1
        case "k": return -1
        default: return nil
        }
    }
}
