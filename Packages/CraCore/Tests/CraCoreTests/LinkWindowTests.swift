import CoreGraphics
import CraCore
import Foundation
import Testing

/// The browser window a link from another app opens in, with Cra windows on more than one macOS desktop (GitHub #1930).
struct LinkWindowTests {
    let a = UUID(), b = UUID(), c = UUID()

    /// Used last on desktop A, the user now on desktop B with a window there: the link opens on B and macOS stays on B,
    /// as Chrome's and Safari's do, instead of switching back to A.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1930"))
    func aWindowOnTheShowingDesktopTakesTheLink() {
        let windows = [LinkWindow.Candidate(id: a, onShowingDesktop: false), .init(id: b, onShowingDesktop: true)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == b)
    }

    /// The window in use is on a showing desktop (this one, or the current one of another display, as a full-screen
    /// window there is, #764): it keeps the link.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1930"))
    func theWindowInUseKeepsItWhenItIsShowing() {
        let windows = [LinkWindow.Candidate(id: b, onShowingDesktop: true), .init(id: a, onShowingDesktop: true)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == a)
    }

    /// Two windows on the showing desktop: the frontmost of them, the one used last there.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1930"))
    func theFrontmostShowingWindowWins() {
        let windows = [LinkWindow.Candidate(id: a, onShowingDesktop: false), .init(id: c, onShowingDesktop: true),
                       .init(id: b, onShowingDesktop: true)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == c)
    }

    private func onScreen(_ numbers: Int...) -> [StackedWindow] {
        numbers.map { StackedWindow(number: $0, pid: 1, bounds: CGRect(x: 0, y: 0, width: 800, height: 600)) }
    }

    /// AppKit calls both windows showing, or leaves the one in use out of its order, while the window server has only the
    /// one on the user's desktop on screen: that one takes the link.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1930"))
    func theWindowServersListSaysWhichWindowsShow() {
        let left = LinkWindow.Window(id: a, number: 1840, appKitShows: true)
        let here = LinkWindow.Window(id: b, number: 1844, appKitShows: true)
        for ordered in [[left, here], [here]] {
            let windows = LinkWindow.candidates(ordered: ordered, all: [left, here], onScreen: onScreen(99, 1844))
            #expect(windows.count == 2)
            #expect(LinkWindow.choose(inUse: a, windows: windows) == b)
        }
        // Both on screen (another display's desktop): the one in use keeps it.
        let both = LinkWindow.candidates(ordered: [here, left], all: [left, here], onScreen: onScreen(1844, 1840))
        #expect(LinkWindow.choose(inUse: a, windows: both) == a)
    }

    /// No list from the window server: AppKit's word, as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1930"))
    func withoutTheListAppKitSaysWhichWindowsShow() {
        let windows = LinkWindow.candidates(ordered: [], all: [.init(id: a, number: 1, appKitShows: false), .init(id: b, number: 2, appKitShows: true)],
                                            onScreen: [])
        #expect(LinkWindow.choose(inUse: a, windows: windows) == b)
    }

    /// No Cra window on the showing desktop: the window in use, as before (macOS goes to its desktop).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1930"))
    func noShowingWindowKeepsTheOneInUse() {
        let windows = [LinkWindow.Candidate(id: a, onShowingDesktop: false), .init(id: b, onShowingDesktop: false)]
        #expect(LinkWindow.choose(inUse: a, windows: windows) == a)
        #expect(LinkWindow.choose(inUse: c, windows: windows) == c, "a window not in the list is left alone")
    }
}
