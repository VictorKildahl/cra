import Foundation

/// The app's key window that says it isn't key (#2585).
///
/// When Cra goes behind and comes forward again at once, AppKit can end up with `NSApp.keyWindow` naming a window whose
/// own `isKeyWindow` is false (macOS 26.6, 24 Dec 2026). Keys and clicks still go to it, so nothing puts it right: a
/// click makes no window key that is key already. The page in it was never told that its window is key, and Chromium
/// refuses full screen to a page whose window isn't ("not granted"): F and the player's button did nothing.
public enum KeyWindowMismatch {
    /// Whether the window that gets a key or a click is told that it is key first.
    public static func tellsWindow(appActive: Bool, isAppsKeyWindow: Bool, saysItIsKey: Bool) -> Bool {
        appActive && isAppsKeyWindow && !saysItIsKey
    }
}
