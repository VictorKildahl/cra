import AppKit
import ObjectiveC

/// Whether a window's traffic lights draw in colour. Cra's are Apple's apps' (Victor, 7 Dec 2026, GitHub #1321: not Arc's
/// grey until hovered): in colour while the window is the one in use, grey while it isn't, and in colour with their symbols
/// under the pointer either way. AppKit already draws a window's own buttons like that; this is for the floating sidebar,
/// whose panel carries the browser window's buttons (FloatingTrafficLights) and answers for that window.
enum WindowLights {
    /// What macOS 26's glass buttons ask their window before drawing in colour.
    static let glassAsk = NSSelectorFromString("_hasActiveAppearanceIgnoringKeyFocus")
    /// What macOS 14 and 15's buttons ask their window, button by button.
    static let buttonAsk = NSSelectorFromString("_hasActiveAppearanceForStandardWindowButton:")
    /// What the glass buttons go by on screen in a window that isn't key (measured on macOS 26.7, 7 Dec 2026): a panel
    /// answering yes only to the two above still showed grey discs, one answering yes to this as well showed colour.
    static let keyAsk = NSSelectorFromString("hasKeyAppearance")

    private typealias Ask = @convention(c) (AnyObject, Selector) -> Bool
    private typealias AskButton = @convention(c) (AnyObject, Selector, UInt) -> Bool

    /// Whether the window's buttons draw in colour, as they ask the window (and cra://debug?windowButtons reads).
    static func drawActive(_ window: NSWindow) -> Bool {
        if #available(macOS 26, *), window.responds(to: glassAsk) {
            return unsafeBitCast(window.method(for: glassAsk), to: Ask.self)(window, glassAsk)
        }
        if window.responds(to: buttonAsk) {
            return unsafeBitCast(window.method(for: buttonAsk), to: AskButton.self)(window, buttonAsk, 0)
        }
        return NSApp.isActive && (window.isMainWindow || window.isKeyWindow)
    }

    /// AppKit's own answer for the window, past any override.
    static func appKitAnswer(_ window: NSWindow) -> Bool {
        if #available(macOS 26, *), let m = class_getInstanceMethod(NSWindow.self, glassAsk) {
            return unsafeBitCast(method_getImplementation(m), to: Ask.self)(window, glassAsk)
        }
        if let m = class_getInstanceMethod(NSWindow.self, buttonAsk) {
            return unsafeBitCast(method_getImplementation(m), to: AskButton.self)(window, buttonAsk, 0)
        }
        return NSApp.isActive && (window.isMainWindow || window.isKeyWindow)
    }

    /// AppKit's own hasKeyAppearance for the window, past any override.
    static func appKitKeyAppearance(_ window: NSWindow) -> Bool {
        guard let m = class_getInstanceMethod(NSWindow.self, keyAsk) else { return window.isKeyWindow }
        return unsafeBitCast(method_getImplementation(m), to: Ask.self)(window, keyAsk)
    }
}
