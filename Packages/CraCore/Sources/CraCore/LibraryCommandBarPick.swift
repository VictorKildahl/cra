import Foundation

/// Whether a pick in the command bar closes a Library that is open over the sidebar (`MainWindowController.handleCommit`).
/// The Library takes the place of the tab list, so a tab picked in ⌘T was in front with its row out of sight.
public enum LibraryCommandBarPick {
    /// True when the window shows another tab or another space after the pick, whatever row did it: a tab, a page in a new
    /// tab, a command such as Restore Last Closed Tab. `picked`: the open tab picked, or the empty one the page filled,
    /// which may have been in front already. Anything else leaves the Library alone: a page that opened elsewhere, a
    /// command that shows no tab, an address typed in ⌘L that loads in the tab in front.
    public static func closesLibrary(shownBefore before: CommandBarClosing.Shown, now: CommandBarClosing.Shown,
                                     picked: UUID? = nil) -> Bool {
        if now.space != before.space { return true }
        guard let tab = now.tab else { return false }
        return tab != before.tab || tab == picked
    }
}
