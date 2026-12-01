import CraCore
import Testing

/// Zooming pages on the iPhone, as in Safari and Arc Search (GitHub #939, #1002).
struct MobilePageZoomTests {
    /// A page whose viewport says `user-scalable=no` or `maximum-scale=1` still zooms under a pinch: the web view
    /// ignores those limits. Before, Cra's obeyed them and a pinch did nothing on such a page.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/939"))
    func aPinchZoomsAPageThatForbidsIt() {
        #expect(MobilePageZoom.ignoresPageScaleLimits)
    }

    /// Page Zoom lays the page out again for its new size (WebKit's view scale), so at 50 % it is laid out twice as
    /// wide and fills the screen. Before, it was `WKWebView.pageZoom`, which kept the page laid out at the screen's
    /// width: zoomed out, the page took part of the screen with blank page beside it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1002"))
    func pageZoomLaysThePageOutAgain() {
        #expect(MobilePageZoom.laysPageOutAgain)
    }
}
