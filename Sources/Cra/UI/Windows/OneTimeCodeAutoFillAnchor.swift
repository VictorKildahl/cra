import AppKit
import ObjectiveC

/// macOS's "Fill code … From Messages" bubble over a page's one-time-code field (#2219). AppKit's
/// `-[NSAutoFillHeuristicController _showOneTimeCodeAutoFillIfNecessaryForTextInputContext:view:selectedTextRect:]` gets
/// the caret's screen rect (`firstRectForCharacterRange:`) and turns it into the window coordinates SafariPlatformSupport
/// places the bubble in: it converts it from the window into the view when the view isn't flipped (Chromium's page view
/// isn't), then takes off the view's frame origin on the screen as if its superview were the window. That is right only
/// for a view at the window's bottom left, as Chrome's page is. Cra's page sits beside the sidebar, so the bubble landed
/// one sidebar width left of the field. The caret rect itself, which IME candidates and the emoji picker use, is right.
/// For Chromium's page view the rect AppKit gets is moved by what it takes off, so the bubble lands at the caret.
@MainActor
enum OneTimeCodeAutoFillAnchor {
    private static let showSelector = NSSelectorFromString("_showOneTimeCodeAutoFillIfNecessaryForTextInputContext:view:selectedTextRect:")
    private typealias ShowIMP = @convention(c) (AnyObject, Selector, AnyObject?, NSView?, NSRect) -> Void
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        guard let cls = NSClassFromString("NSAutoFillHeuristicController"), let m = class_getInstanceMethod(cls, showSelector),
              let types = method_getTypeEncoding(m), String(cString: types) == "v64@0:8@16@24{CGRect={CGPoint=dd}{CGSize=dd}}32" else {
            CraLog.note("one-time code AutoFill: AppKit's method changed, its bubble's place left as it is")
            return
        }
        let original = unsafeBitCast(method_getImplementation(m), to: ShowIMP.self)
        let block: @convention(block) (AnyObject, AnyObject?, NSView?, NSRect) -> Void = { controller, context, view, rect in
            let moved = view.map { v in MainActor.assumeIsolated { anchor(rect, in: v) } } ?? rect
            original(controller, showSelector, context, view, moved)
        }
        method_setImplementation(m, imp_implementationWithBlock(block))
    }

    /// `rect` (screen) as AppKit has to get it for its bubble to land on it in `view`, Chromium's page view.
    static func anchor(_ rect: NSRect, in view: NSView) -> NSRect {
        guard NSStringFromClass(type(of: view)) == "RenderWidgetHostViewCocoa" else { return rect }
        var r = view.isFlipped ? rect : view.convert(rect, to: nil)
        r.origin.x += view.frame.minX
        r.origin.y += view.frame.minY
        return r
    }

    // MARK: cra://debug?otpAutoFillAnchor

    private static let displaySelector = NSSelectorFromString("displayOTPAutoFillRelativeToRect:ofView:oneTimeCodeMode:completionHandler:")
    private typealias DisplayIMP = @convention(c) (AnyObject, Selector, NSRect, NSView?, UInt, AnyObject?) -> Void
    private static var capturing = false
    private static var captured: NSRect?

    /// The caret's screen rect in `view` (Chromium's page view) and the screen rect macOS's bubble would be placed at
    /// for it now: AppKit's own method runs, with this fix when installed, and is stopped where SafariPlatformSupport
    /// would show the bubble (it shows one only for a code Messages delivered). Nil when AppKit's methods aren't there.
    static func debugCaretAndBubble(in view: NSView) -> (caret: NSRect, bubble: NSRect)? {
        guard let client = view as? NSTextInputClient, let window = view.window,
              let controllerClass = NSClassFromString("NSAutoFillHeuristicController"),
              let controller = (controllerClass as AnyObject).perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue(),
              catchDisplay() else { return nil }
        let caret = client.firstRect(forCharacterRange: client.selectedRange(), actualRange: nil)
        let show = unsafeBitCast(class_getMethodImplementation(controllerClass, showSelector), to: ShowIMP.self)
        capturing = true
        captured = nil
        show(controller, showSelector, view.inputContext, view, caret.integral)
        capturing = false
        // SafariPlatformSupport reads the rect in the window's coordinates (_topLeftPointOfCompletionWindowInWindow:).
        return captured.map { (caret, window.convertToScreen($0)) }
    }

    private static var displayCaught = false

    /// SafariPlatformSupport's display method keeps the rect instead of showing anything while `capturing`.
    private static func catchDisplay() -> Bool {
        if displayCaught { return true }
        if NSClassFromString("SPSafariPlatformSupport") == nil {
            dlopen("/System/Library/PrivateFrameworks/SafariPlatformSupport.framework/SafariPlatformSupport", RTLD_LAZY)
        }
        guard let cls = NSClassFromString("SPSafariPlatformSupport"), let m = class_getInstanceMethod(cls, displaySelector),
              let types = method_getTypeEncoding(m), String(cString: types) == "v72@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48Q56@?64" else {
            return false
        }
        let original = unsafeBitCast(method_getImplementation(m), to: DisplayIMP.self)
        let block: @convention(block) (AnyObject, NSRect, NSView?, UInt, AnyObject?) -> Void = { support, rect, view, mode, done in
            if MainActor.assumeIsolated({ capturing }) {
                MainActor.assumeIsolated { captured = rect }
                return
            }
            original(support, displaySelector, rect, view, mode, done)
        }
        method_setImplementation(m, imp_implementationWithBlock(block))
        displayCaught = true
        return true
    }
}
