import Foundation

/// Chooses which command runs when more than one offered command shares a shortcut (#2368).
///
/// The registry lists commands in menu order, so Edit ▸ Find ▸ Find Next (⌘G) and Find Previous
/// (⇧⌘G) sit ahead of New Group with Tab (no default shortcut). When a user binds New Group with
/// Tab to ⌘G or ⇧⌘G, picking sidebar rows while Find is closed makes New Group with Tab take the
/// key; with nothing picked, with Find open, or in a Little Window or Peek, the Find command stays
/// in front.
public enum SharedShortcut {
    /// The window state that decides between commands sharing a key press.
    public struct Context: Equatable, Sendable {
        /// Rows are picked in the active browser window's focused space and can form a new group.
        public var canGroupPickedRows: Bool
        /// The active browser window's find bar is open.
        public var findOpen: Bool
        /// A Little Window or Peek is in front rather than a browser window's sidebar.
        public var littleWindowInFront: Bool

        public init(canGroupPickedRows: Bool = false, findOpen: Bool = false, littleWindowInFront: Bool = false) {
            self.canGroupPickedRows = canGroupPickedRows
            self.findOpen = findOpen
            self.littleWindowInFront = littleWindowInFront
        }
    }

    /// Find stepping commands that yield their shared key to `newGroupWithTab` while sidebar rows
    /// are picked and Find is closed.
    public static let findStepActions: Set<String> = ["findNext", "findPrevious"]

    /// Picks the command to run from `matching` (offered commands matching one key press, in
    /// registry order) for `context`. Returns the first match unless `newGroupWithTab` shares its
    /// key with a Find stepping command and rows can be grouped while Find is closed.
    public static func pick(from matching: [String], context: Context) -> String? {
        guard matching.count > 1 else { return matching.first }
        if context.canGroupPickedRows, !context.findOpen, !context.littleWindowInFront,
           matching.contains("newGroupWithTab"),
           matching.first.map(findStepActions.contains) == true {
            return "newGroupWithTab"
        }
        return matching.first
    }

    /// Whether AppKit's menu bar (`NSApp.mainMenu?.performKeyEquivalent`) must be skipped for
    /// `chosen` because another command sits ahead of it in `matching` (and would otherwise claim
    /// the key in the menu bar, as Edit ▸ Find ▸ Find Next does for ⌘G).
    public static func bypassesMenuBar(chosen: String, matching: [String]) -> Bool {
        matching.count > 1 && matching.first != chosen
    }
}
