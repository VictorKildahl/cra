import Foundation

/// A click in the floating sidebar while Cra isn't the app in use (GitHub #1491). Its panel doesn't activate the app
/// (`.nonactivatingPanel`: the sidebar comes out under the pointer without taking another app's keyboard), so a click
/// in it ran in the background and left the window unfocused, however often it came. Arc brings its window into use
/// on that click, left or right (a context menu) alike, as a click anywhere in a window does. The traffic lights
/// stay as macOS's own: a background window's close, minimise or zoom acts without bringing the app forward.
public enum FloatingSidebarClick {
    /// Whether a press in the panel brings Cra forward with the sidebar's browser window in use. Also with Cra in use
    /// while another of its windows has the keyboard (`browserInUse` false: Settings), as Arc's sidebar does: an empty
    /// click left the window grey and its sidebar opaque (#1978).
    public static func focusesBrowserWindow(isMouseDown: Bool, craIsActive: Bool, onTrafficLights: Bool, browserInUse: Bool = true) -> Bool {
        isMouseDown && !onTrafficLights && (!craIsActive || !browserInUse)
    }

    /// Whether the sidebar's browser window is the one in use: the key window is it or hangs from it (`keyWindowRoot`,
    /// the key window's top parent: the sidebar's panel, a Peek, a menu from the sidebar), or no window has the keyboard.
    public static func browserInUse(keyWindowRoot: AnyObject?, browser: AnyObject) -> Bool {
        keyWindowRoot == nil || keyWindowRoot === browser
    }
}
