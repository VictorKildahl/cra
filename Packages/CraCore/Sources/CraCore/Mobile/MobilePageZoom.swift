import Foundation

/// Zooming a page on the iPhone (GitHub #939, #1002). Safari and Arc Search let a pinch zoom every page, even one whose
/// viewport tag says `user-scalable=no` or caps `maximum-scale`, so a desktop layout too big for the screen can still
/// be read. WebKit's web view obeys those limits unless told to ignore them, and Cra's did: on such a page a pinch did
/// nothing, and Page Zoom alone couldn't make it usable.
public enum MobilePageZoom {
    /// The page's web view ignores the page's limits on zooming (`WKWebViewConfiguration.ignoresViewportScaleLimits`),
    /// so a pinch always zooms, as in Safari and Arc Search.
    public static let ignoresPageScaleLimits = true

    /// Page Zoom in the page menu lays the page out again at the screen's width divided by the zoom, so at 50 % it is
    /// laid out twice as wide and still fills the screen, as in Safari and Arc Search. It is WebKit's view scale, not
    /// `WKWebView.pageZoom`: on iOS that shrinks every CSS pixel but leaves the page laid out at the screen's width, so
    /// at 50 % the page took half the screen with blank page beside it (seen on the iPhone Duo, #1002), or WebKit
    /// zoomed it back in and the stepper seemed to do nothing.
    public static let laysPageOutAgain = true
}
