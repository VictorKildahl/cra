import CraCore
import Testing

/// A pinch zooms every page on the iPhone, as in Safari and Arc Search (GitHub #939).
struct MobilePageZoomTests {
    /// A page whose viewport says `user-scalable=no` or `maximum-scale=1` still zooms under a pinch: the web view
    /// ignores those limits. Before, Cra's obeyed them and a pinch did nothing on such a page.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/939"))
    func aPinchZoomsAPageThatForbidsIt() {
        #expect(MobilePageZoom.ignoresPageScaleLimits)
    }
}
