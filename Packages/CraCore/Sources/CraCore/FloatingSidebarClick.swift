import Foundation

/// A click in the floating sidebar while Cra isn't the app in use (GitHub #1491). Its panel doesn't activate the app
/// (`.nonactivatingPanel`: the sidebar comes out under the pointer without taking another app's keyboard), so a click
/// in it ran in the background and left the window unfocused, however often it came. Arc brings its window into use
/// on that click, left or right (a context menu) alike, as a click anywhere in a window does. The traffic lights
/// stay as macOS's own: a background window's close, minimise or zoom acts without bringing the app forward.
public enum FloatingSidebarClick {
    /// Whether a press in the panel brings Cra forward with the sidebar's browser window in use.
    public static func focusesBrowserWindow(isMouseDown: Bool, craIsActive: Bool, onTrafficLights: Bool) -> Bool {
        isMouseDown && !craIsActive && !onTrafficLights
    }
}
