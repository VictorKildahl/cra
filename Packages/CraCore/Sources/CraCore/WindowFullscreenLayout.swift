/// Whether a browser window lays itself out for full screen: the sidebar header's toggle in the traffic lights' place
/// (Arc), the page card and the glass behind it.
/// It takes the transition's way at its start, so the toggle moves with the window, and the window's own style mask
/// at every call after it. Set only at the start, it stayed full screen in a window when an entry failed (Cra relaunched
/// by its updater behind a locked screen), and the lights drew over the toggle until the next full screen.
public struct WindowFullscreenLayout: Equatable, Sendable {
    /// AppKit's calls to the window's delegate, and the window becoming key.
    public enum Event: Equatable, Sendable {
        case willEnter, didEnter, didFailToEnter, willExit, didExit, didFailToExit, becameKey
    }

    public private(set) var fullscreen = false

    public init() {}

    /// `styleMaskFullscreen`: whether the window's style mask holds `.fullScreen` as the call comes. AppKit changes it
    /// only after windowWillEnterFullScreen and windowWillExitFullScreen return (macOS 26.5), so those two give the
    /// way the window is going; the rest give where it is. A failed exit can still leave it windowed: macOS 26.5
    /// sends windowDidFailToExitFullScreen and then windowDidExitFullScreen for a window that left.
    public mutating func window(_ event: Event, styleMaskFullscreen: Bool) {
        switch event {
        case .willEnter: fullscreen = true
        case .willExit: fullscreen = false
        case .didEnter, .didFailToEnter, .didExit, .didFailToExit, .becameKey: fullscreen = styleMaskFullscreen
        }
    }
}
