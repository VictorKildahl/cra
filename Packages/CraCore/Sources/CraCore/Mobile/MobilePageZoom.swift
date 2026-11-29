import Foundation

/// Zooming a page on the iPhone (GitHub #939). Safari and Arc Search let a pinch zoom every page, even one whose
/// viewport tag says `user-scalable=no` or caps `maximum-scale`, so a desktop layout too big for the screen can still
/// be read. WebKit's web view obeys those limits unless told to ignore them, and Cra's did: on such a page a pinch did
/// nothing, and Page Zoom alone couldn't make it usable.
public enum MobilePageZoom {
    /// The page's web view ignores the page's limits on zooming (`WKWebViewConfiguration.ignoresViewportScaleLimits`),
    /// so a pinch always zooms, as in Safari and Arc Search.
    public static let ignoresPageScaleLimits = true
}
