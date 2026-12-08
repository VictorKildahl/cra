import CraCore
import Testing

struct PageHostMoveTests {
    /// GitHub #1343: ⌘N, a search typed in the new window's bar, Return: the page host left the first window on
    /// screen and joined the new one from there, and the first window came back in front. It goes off screen first.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1343"))
    func aHostLeftOnScreenByAnotherWindowGoesOutBeforeJoining() {
        #expect(PageHostMove.ordersOutBeforeJoining(isPageHost: true, hasParent: false, onScreen: true))
    }

    /// Nothing else changes: other child windows (the command bar, panels, Chrome's bubbles), a host that already
    /// rides with a window, and one already off screen are added as before.
    @Test func everythingElseJoinsAsBefore() {
        #expect(!PageHostMove.ordersOutBeforeJoining(isPageHost: false, hasParent: false, onScreen: true))
        #expect(!PageHostMove.ordersOutBeforeJoining(isPageHost: true, hasParent: true, onScreen: true))
        #expect(!PageHostMove.ordersOutBeforeJoining(isPageHost: true, hasParent: false, onScreen: false))
    }
}
