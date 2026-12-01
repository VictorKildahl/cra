import CraCore
import Testing

/// Arc's Peek is a card in its browser window: ⌃Tab with a Peek open over a pinned tab switches to the recent tab and
/// parks the Peek, which comes back with its tab (Arc 1.174.3, offline copy, 30 Nov 2026). Cra's Peek kept ⌃Tab off
/// the browser window, as a Little Window does, and nothing happened (#1026).
struct PeekBrowserWindowActionsTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1026"))
    func aPeekHandsTheRecentTabSwitcherToItsWindow() {
        for id in ["recentTab", "recentTabBackward", "recentTabAllSpaces", "recentTabAllSpacesBackward"] {
            #expect(PeekBrowserWindowActions.goesToBrowserWindow(id, isPeek: true), "\(id) in a Peek")
            #expect(!PeekBrowserWindowActions.goesToBrowserWindow(id, isPeek: false), "\(id) in a Little Window: no sidebar there")
        }
        // The page's own commands stay with the Peek's page.
        #expect(!PeekBrowserWindowActions.goesToBrowserWindow("reload", isPeek: true))
        #expect(!PeekBrowserWindowActions.goesToBrowserWindow("closeTab", isPeek: true))
    }
}
