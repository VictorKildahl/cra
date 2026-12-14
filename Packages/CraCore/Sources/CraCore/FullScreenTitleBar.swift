/// The title bar macOS slides down, with the traffic lights, while the pointer is at the top of a full-screen window.
/// Cra's windows draw their own top (the sidebar, the toolbar card), so the bar has no fill of its own and shows what
/// is under it. With a page in its own full screen that is the video, behind the lights (#1651): then the bar gets
/// macOS's own solid fill, as in Safari and in Cra's window full screen, where the sidebar's colour is under it.
public enum FullScreenTitleBar {
    /// Whether the window's title bar stays see-through (NSWindow.titlebarAppearsTransparent).
    /// `windowFullScreen`: the window is in full screen and not on its way in or out. A fill set during the zoom
    /// would show as a grey strip over the top of the page as it grows or shrinks; out of full screen the bar sits
    /// over Cra's own top, which needs no fill. `pageFullscreen`: a page in the window is in its own full screen.
    public static func transparent(windowFullScreen: Bool, pageFullscreen: Bool) -> Bool {
        !(windowFullScreen && pageFullscreen)
    }
}
