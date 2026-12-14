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
}
