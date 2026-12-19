import AppKit
import ObjectiveC

/// Chrome's AppController (chrome/browser/app_controller_mac.mm) is Chrome's app delegate, which Cra's AppDelegate
/// replaces. Chrome still makes it the first time some code asks for `+[AppController sharedController]`, and making it
/// sets `NSApp.delegate` to it: an installed site's window does as it opens (AppShimManager calls
/// app_controller_mac::ResetKeepAliveWhileHidden when the site's launcher connects). From then on AppKit asked
/// Chrome's controller, not Cra's, about every Dock click, quit and Dock menu, and a minimized window no longer came back
/// when the Dock icon was clicked (#2069: it worked after a restart, until the user's Fastmail app opened). Taking the
/// delegate back isn't enough: sharedController CHECKs that NSApp's delegate is its controller on every call, so the next
/// site that opened would end Cra. Instead Chrome's controller is never made here: sharedController answers nil, and
/// Chrome's few callers in Cra (a site's launcher connecting, a guest profile, Chrome's own menus) send their message to
/// nil, a no-op. Cra keeps itself running (the bridge's keep-alive) and quits through its own delegate.
@MainActor
enum ChromeAppController {
    /// Before Chromium starts, so no code of Chrome's can make the controller first. False when Chrome's framework has no
    /// AppController (a framework that never makes one).
    @discardableResult
    static func keepOut() -> Bool {
        let selector = NSSelectorFromString("sharedController")
        guard let cls = NSClassFromString("AppController"), let method = class_getClassMethod(cls, selector) else {
            CraLog.note("app delegate: Chrome has no AppController, nothing to keep out")
            return false
        }
        let none: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
        method_setImplementation(method, imp_implementationWithBlock(none))
        return true
    }

    /// For cra://debug?appDelegate=: asks for Chrome's controller the way Chrome's code does, then names NSApp's delegate,
    /// which stays Cra's.
    static func askAsChromeDoes() -> String {
        let selector = NSSelectorFromString("sharedController")
        guard let cls = NSClassFromString("AppController") as? NSObject.Type, cls.responds(to: selector) else { return "no AppController" }
        let answer = cls.perform(selector)?.takeUnretainedValue()
        return "Chrome's controller \(answer.map { NSStringFromClass(type(of: $0)) } ?? "none")"
    }

    /// The class of NSApp's delegate: Cra.AppDelegate while Cra's own delegate has it.
    static var delegateName: String { NSApp.delegate.map { NSStringFromClass(type(of: $0)) } ?? "none" }
}
