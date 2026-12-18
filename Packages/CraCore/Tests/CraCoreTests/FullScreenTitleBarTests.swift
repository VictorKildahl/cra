import CraCore
import Testing

/// The title bar macOS slides down at the top of a full-screen window: see-through over Cra's own top, solid over a
/// page in its own full screen.
struct FullScreenTitleBarTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1651"))
    func aPageInItsOwnFullScreenGetsASolidBar() {
        #expect(!FullScreenTitleBar.transparent(windowFullScreen: true, pageFullscreen: true),
                "a video full screen: the bar that slides down has a fill, not the video behind the lights")
    }

    /// macOS 27's bar is see-through even with its fill asked for (Cra 1.0, macOS 27.3): Cra's own opaque backing goes
    /// on that fill, behind the lights, whenever the bar has a fill, and never where it stays clear.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1651"))
    func aSolidBarHasCrasOwnOpaqueBacking() {
        #expect(FullScreenTitleBar.backed(windowFullScreen: true, pageFullscreen: true),
                "a video full screen: an opaque view of Cra's own behind the lights, whatever macOS's fill is")
        for window in [false, true] {
            for page in [false, true] {
                #expect(FullScreenTitleBar.backed(windowFullScreen: window, pageFullscreen: page)
                        == !FullScreenTitleBar.transparent(windowFullScreen: window, pageFullscreen: page),
                        "the backing comes and goes with the fill: window \(window), page \(page)")
            }
        }
    }

    @Test func theWindowsOwnFullScreenKeepsTheSidebarUnderTheBar() {
        #expect(FullScreenTitleBar.transparent(windowFullScreen: true, pageFullscreen: false),
                "window full screen without a page's: the bar shows the sidebar's colour under the lights, as before")
    }

    @Test func outOfFullScreenOrOnTheWayTheBarStaysClear() {
        // A page taking a plain window full screen: the window is on its way in, and a fill now draws a grey strip
        // over the growing page. The same on the way out, and in a plain window, where the bar is over Cra's top.
        #expect(FullScreenTitleBar.transparent(windowFullScreen: false, pageFullscreen: true))
        #expect(FullScreenTitleBar.transparent(windowFullScreen: false, pageFullscreen: false))
    }

    /// A site on Safari's engine goes full screen in WebKit's own window, which the backing on Cra's window never
    /// reached (EzraNz, 1.0.1, Twitch): that window's bar gets it too, only while WebKit is all the way in.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1651"))
    func webKitsOwnFullScreenWindowIsBackedOnceIn() {
        #expect(FullScreenTitleBar.backed(webKitFullscreen: .inFullscreen), "in WebKit's full screen: backed")
        for state in [WebKitFullscreenClose.State.out, .entering, .exiting] {
            #expect(!FullScreenTitleBar.backed(webKitFullscreen: state), "not during WebKit's zoom, nor out: \(state)")
        }
    }
}
