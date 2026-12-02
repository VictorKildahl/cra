import CraCore
import Testing

/// A double-click on a space's or a folder's name renames it (X request, 27 Nov 2026); a click still
/// opens or closes it at once, as in Arc.
struct ToggleRowClickTests {
    /// One click anywhere on the row toggles at once, with no wait for a second click.
    @Test func aClickToggles() {
        #expect(ToggleRowClick.action(clickCount: 1, onName: true, firstClickToggled: false) == .toggle)
        #expect(ToggleRowClick.action(clickCount: 1, onName: false, firstClickToggled: true) == .toggle)
    }

    /// The second click of a double-click on the name opens the field and puts back what the first
    /// click opened or closed, so a rename leaves the row as it was.
    @Test func doubleClickOnTheNameRenames() {
        #expect(ToggleRowClick.action(clickCount: 2, onName: true, firstClickToggled: true) == .rename(undoToggle: true))
        #expect(ToggleRowClick.action(clickCount: 2, onName: true, firstClickToggled: false) == .rename(undoToggle: false))
    }

    /// The icon is the toggle's: fast clicks there open and close and never rename (why folders lost
    /// double-click rename in 0.1.18). A third click is the field's, and past it a click toggles.
    @Test func onTheIconADoubleClickStaysTwoToggles() {
        #expect(ToggleRowClick.action(clickCount: 2, onName: false, firstClickToggled: true) == .toggle)
        #expect(ToggleRowClick.action(clickCount: 3, onName: true, firstClickToggled: false) == .toggle)
    }

    /// A folder's name renames only on a quick double-click, 0.25 s at most (or the Mac's own double-click time
    /// if that's shorter): opening a folder and closing it again with two clicks on its name, a little slower,
    /// started a rename (Discussion #1087; Victor tried 0.3 and 0.2 s and chose 0.25 s between them).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1087"))
    func aSlowerDoubleClickOnTheNameOpensAndCloses() {
        let window = ToggleRowClick.renameWindow(system: 0.5)
        #expect(window == 0.25)
        #expect(ToggleRowClick.action(clickCount: 2, onName: true, firstClickToggled: true,
                                      sincePreviousClick: 0.3, renameWindow: window) == .toggle)
        #expect(ToggleRowClick.action(clickCount: 2, onName: true, firstClickToggled: true,
                                      sincePreviousClick: 0.12, renameWindow: window) == .rename(undoToggle: true))
        // Exactly at the window still counts as a double-click.
        #expect(ToggleRowClick.action(clickCount: 2, onName: true, firstClickToggled: false,
                                      sincePreviousClick: 0.25, renameWindow: window) == .rename(undoToggle: false))
        // A Mac set to a shorter double-click time keeps it.
        #expect(ToggleRowClick.renameWindow(system: 0.15) == 0.15)
        // With nothing to time it by, AppKit's own count decides, as before.
        #expect(ToggleRowClick.action(clickCount: 2, onName: true, firstClickToggled: true,
                                      sincePreviousClick: nil, renameWindow: window) == .rename(undoToggle: true))
    }
}
