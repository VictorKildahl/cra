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

    /// Whether Cra puts an opaque view of its own in the bar, behind the lights, on macOS's fill. That fill alone isn't
    /// enough: on macOS 27 the bar is see-through, so the video still showed behind the lights with
    /// `titlebarAppearsTransparent` off (#1651, Cra 1.0). The same moments as the fill, for the same reason: never
    /// during the zoom.
    public static func backed(windowFullScreen: Bool, pageFullscreen: Bool) -> Bool {
        !transparent(windowFullScreen: windowFullScreen, pageFullscreen: pageFullscreen)
    }

    /// WebKit's own full-screen window gets the same backing. A site on Safari's engine (Twitch) goes full screen in a
    /// window WebKit makes, not in Cra's, so the backing on Cra's window never reached it and the video still showed
    /// behind the lights on macOS 27 (#1651, 1.0.1). Only once WebKit is all the way in, and gone as soon as it starts
    /// out, for the same reason as above: never during the zoom.
    public static func backed(webKitFullscreen state: WebKitFullscreenClose.State) -> Bool {
        state == .inFullscreen
    }
}
