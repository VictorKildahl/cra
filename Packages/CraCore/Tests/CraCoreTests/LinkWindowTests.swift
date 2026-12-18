import CraCore
import Foundation
import Testing

/// The browser window a link from another app opens in, with Cra windows on more than one macOS desktop (GitHub #1930).
struct LinkWindowTests {
    let a = UUID(), b = UUID(), c = UUID()

    /// Used last on desktop A, the user now on desktop B with a window there: the link opens on B and macOS stays on B,
    /// as Chrome's and Safari's do, instead of switching back to A.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1930"))
    func aWindowOnTheShowingDesktopTakesTheLink() {
        let windows = [LinkWindow.Candidate(id: a, onShowingDesktop: false), .init(id: b, onShowingDesktop: true)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == b)
    }

    /// The window in use is on a showing desktop (this one, or the current one of another display, as a full-screen
    /// window there is, #764): it keeps the link.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1930"))
    func theWindowInUseKeepsItWhenItIsShowing() {
        let windows = [LinkWindow.Candidate(id: b, onShowingDesktop: true), .init(id: a, onShowingDesktop: true)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == a)
    }

    /// Two windows on the showing desktop: the frontmost of them, the one used last there.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1930"))
    func theFrontmostShowingWindowWins() {
        let windows = [LinkWindow.Candidate(id: a, onShowingDesktop: false), .init(id: c, onShowingDesktop: true),
                       .init(id: b, onShowingDesktop: true)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == c)
    }

    /// No Cra window on the showing desktop: the window in use, as before (macOS goes to its desktop).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1930"))
    func noShowingWindowKeepsTheOneInUse() {
        let windows = [LinkWindow.Candidate(id: a, onShowingDesktop: false), .init(id: b, onShowingDesktop: false)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == a)
        #expect(LinkWindow.choose(inUse: c, windows: windows) == c, "a window not in the list is left alone")
    }
}
