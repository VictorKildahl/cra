import AppKit
import ObjectiveC

/// A page that takes a drop from another app leaves Cra behind it, as Arc does (#1332): Chromium focuses the page that
/// took the drop, and its window shows and activates as it does, which brought the whole app to the front. While the
/// drop lands, and for a moment after it while Chromium's work for it runs, the app's activations are refused.
/// Wraps the page view's `performDragOperation:`: Chromium's page view in its card, or a Chrome-style page's in its
/// Chrome window, where PageDropRouter wraps it first and this goes around that.
@MainActor
enum PageDropActivation {
    /// How long after a drop its activations are still refused: Chromium shows and activates the page's widget from
    /// a run-loop source the drop pumps, after the page's own perform returned.
    static let settle: TimeInterval = 0.3
    /// Once: the wrap is on the page view's class.
    private(set) static var patched = false

    private typealias BoolIMP = @convention(c) (AnyObject, Selector, NSDraggingInfo) -> Bool

    static func install(on page: NSView) {
        guard !patched, NSStringFromClass(type(of: page)) == "WebContentsViewCocoa" else { return }
        patched = true
        ActivationGate.install()
        let cls: AnyClass = type(of: page)
        let sel = #selector(NSDraggingDestination.performDragOperation(_:))
        guard let m = class_getInstanceMethod(cls, sel) else { return }
        let original = unsafeBitCast(method_getImplementation(m), to: BoolIMP.self)
        let block: @convention(block) (AnyObject, NSDraggingInfo) -> Bool = { obj, info in
            let refuse = MainActor.assumeIsolated { () -> Bool in
                guard LinkDropActivation.refusesActivationWhilePageTakesIt(craIsActive: NSApp.isActive) else { return false }
                ActivationGate.refusing += 1
                return true
            }
            let taken = original(obj, sel, info)
            if refuse {
                DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                    ActivationGate.refusing -= 1
                    let n = ActivationGate.refused
                    ActivationGate.refused = 0
                    CraLog.note("page drop from another app: Cra stays behind (\(n) activation\(n == 1 ? "" : "s") refused)")
                }
            }
            return taken
        }
        if !class_addMethod(cls, sel, imp_implementationWithBlock(block), "B@:@") {
            method_setImplementation(m, imp_implementationWithBlock(block))
        }
    }
}

/// Refuses the app's activations while `refusing` is above zero (PageDropActivation, #1332). NSApplication's own
/// `activateIgnoringOtherApps:` and `activate` are wrapped, so Cra's application class, which calls them as super, goes
/// through here too.
@MainActor
enum ActivationGate {
    static var refusing = 0
    /// Activations refused since the last drop that reported them.
    static var refused = 0
    private static var installed = false

    private typealias ActivateIMP = @convention(c) (AnyObject, Selector, Bool) -> Void
    private typealias PlainIMP = @convention(c) (AnyObject, Selector) -> Void

    static func install() {
        guard !installed else { return }
        installed = true
        let cls: AnyClass = NSApplication.self
        let ignoringSel = #selector(NSApplication.activate(ignoringOtherApps:))
        if let m = class_getInstanceMethod(cls, ignoringSel) {
            let original = unsafeBitCast(method_getImplementation(m), to: ActivateIMP.self)
            let block: @convention(block) (AnyObject, Bool) -> Void = { app, flag in
                if MainActor.assumeIsolated({ refuseOne() }) { return }
                original(app, ignoringSel, flag)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }
        let plainSel = NSSelectorFromString("activate")
        if let m = class_getInstanceMethod(cls, plainSel) {
            let original = unsafeBitCast(method_getImplementation(m), to: PlainIMP.self)
            let block: @convention(block) (AnyObject) -> Void = { app in
                if MainActor.assumeIsolated({ refuseOne() }) { return }
                original(app, plainSel)
            }
            method_setImplementation(m, imp_implementationWithBlock(block))
        }
    }

    private static func refuseOne() -> Bool {
        guard refusing > 0 else { return false }
        refused += 1
        return true
    }
}
