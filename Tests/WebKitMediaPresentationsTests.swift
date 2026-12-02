import Foundation
import ObjectiveC
import WebKit

/// What Cra hands WebKit when it closes a page's media presentations (Picture in Picture, a video's full screen).
@main
enum WebKitMediaPresentationsTests {
    /// The completion block the page's WebKit received, held weakly: nil once nothing keeps it alive.
    nonisolated(unsafe) static weak var received: AnyObject?
    nonisolated(unsafe) static var calls = 0

    @MainActor
    static func main() {
        blockOutlivesTheCall()
        print("WebKit media presentations: 1 check passed")
    }

    // promise: crash-webkit-close-media-presentations
    /// macOS 15's WebKit keeps the block closeAllMediaPresentations is given without retaining it, and calls it when
    /// Picture in Picture closes or when the page's view goes: Swift's block for `{}` was freed as the call returned,
    /// so WebKit called freed memory (0.1.61 Intel crash report, five from a macOS 15 dev build). A WKWebView whose
    /// closeAllMediaPresentationsWithCompletionHandler: records its block the way that WebKit does (no retain) checks
    /// that the block is still alive after the call, through every way Cra closes them.
    @MainActor
    static func blockOutlivesTheCall() {
        let cls: AnyClass = objc_allocateClassPair(WKWebView.self, "CraUnretainingWebView", 0)!
        let record: @convention(block) (AnyObject, AnyObject?) -> Void = { _, block in
            received = block
            calls += 1
        }
        class_addMethod(cls, NSSelectorFromString("closeAllMediaPresentationsWithCompletionHandler:"),
                        imp_implementationWithBlock(record), "v@:@?")
        objc_registerClassPair(cls)
        let web = (cls as! WKWebView.Type).init(frame: .zero, configuration: WKWebViewConfiguration())

        for round in 1...3 {
            received = nil
            autoreleasepool { WebKitMediaPresentations.close(web) }
            guard calls == round else {
                print("FAIL: closing a page's media presentations reaches WebKit's closeAllMediaPresentationsWithCompletionHandler: (\(calls) calls after \(round))")
                exit(1)
            }
            guard let block = received else {
                print("FAIL: the completion block WebKit is given outlives the call (round \(round): freed as it returned)")
                exit(1)
            }
            // WebKit calls it later; it must still be a block that runs.
            unsafeBitCast(block, to: (@convention(block) () -> Void).self)()
        }
    }
}
