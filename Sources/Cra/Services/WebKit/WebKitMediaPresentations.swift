import ObjectiveC
import WebKit

/// Closing a page's media presentations (Picture in Picture, a video's own full screen) in WebKit.
///
/// macOS 15's WebKit keeps the completion block closeAllMediaPresentations is given without retaining it, and calls it
/// when Picture in Picture closes or when the page's view goes; later WebKit copies it. Swift's block for a closure is
/// freed as the call returns (and Swift wraps even a stored block in a new one), so that WebKit called freed memory
/// (crash-webkit-close-media-presentations). Cra hands it one block that lives as long as Cra, through the method itself.
enum WebKitMediaPresentations {
    private static let done: @convention(block) () -> Void = {}
    private static let selector = NSSelectorFromString("closeAllMediaPresentationsWithCompletionHandler:")

    @MainActor
    static func close(_ web: WKWebView) {
        typealias Close = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        guard let imp = class_getMethodImplementation(type(of: web), selector) else { return }
        unsafeBitCast(imp, to: Close.self)(web, selector, unsafeBitCast(done, to: AnyObject.self))
    }
}
