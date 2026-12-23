import Foundation

/// Where the browser window's traffic lights go (issue #445). Arc moves the group to its taller
/// title row but keeps the system's spacing between the buttons: on macOS 26 its lights are 23 pt
/// apart from x 13 (AX frames 16 pt wide at 12/35/58, docs/arc-reverse-engineering.md), which is
/// AppKit's own pitch there. macOS 15 spaces them 20 pt apart, so a fixed pitch is wrong on one of
/// them: Cra's 24 pt left Sequoia's buttons 10 pt apart instead of 6.
public enum TrafficLightLayout {
    /// The close button's left edge in the browser window and the floating sidebar.
    public static let leading: Double = 13

    /// The buttons' left edges, given where AppKit put them (close, minimize, zoom, any that
    /// exist): the same gaps, shifted so the first starts at `leading`.
    public static func originsX(system: [Double], leading: Double = leading) -> [Double] {
        guard let first = system.first else { return [] }
        return system.map { leading + $0 - first }
    }

    /// The pitch AppKit gives an app linked on the SDK of the macOS it runs on: 23 pt from macOS 26 (the glass
    /// buttons), 20 pt before.
    public static func systemPitch(macOSMajor: Int) -> Double { macOSMajor >= 26 ? 23 : 20 }

    /// One traffic light as it sits in its window: its frame in points and its opacity.
    public struct Light: Equatable, Sendable {
        public var x, y, width, height, alpha: Double
        public init(x: Double, y: Double, width: Double, height: Double, alpha: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height; self.alpha = alpha
        }
    }

    /// Whether close, minimize and zoom show as three equal discs: the same size, on one row, evenly spaced and equally
    /// opaque (#1548). AppKit draws all three; Cra only moves them, together.
    public static func equalDiscs(_ lights: [Light]) -> Bool {
        guard lights.count == 3, let first = lights.first else { return false }
        let same = lights.allSatisfy {
            abs($0.width - first.width) < 0.5 && abs($0.height - first.height) < 0.5 && abs($0.y - first.y) < 0.5
                && abs($0.alpha - first.alpha) < 0.01
        }
        return same && abs((lights[1].x - lights[0].x) - (lights[2].x - lights[1].x)) < 0.5
    }

    /// How high in the window a press on a traffic light goes to AppKit, when the light hangs below the title bar AppKit
    /// keeps it in: AppKit gives a press under that bar to the window's content, so the light did nothing there (GitHub
    /// #2507). Cra's title row is taller than the bar, 32 pt on macOS 26 and 28 pt before: with the sidebar slid out,
    /// macOS 15's lights had their middle under it. The middle of the light's part in the bar; nil for a press the bar
    /// takes as it is, one on no light, and a light with nothing in the bar. Points from the window's bottom left.
    /// - Parameters:
    ///   - lights: the frames of the lights that show.
    ///   - barBottom: the title bar's lower edge.
    public static func pressHeight(x: Double, y: Double, lights: [Light], barBottom: Double) -> Double? {
        guard y < barBottom,
              let light = lights.first(where: { x >= $0.x && x < $0.x + $0.width && y >= $0.y && y < $0.y + $0.height }) else { return nil }
        let top = light.y + light.height
        return top > barBottom ? (barBottom + top) / 2 : nil
    }

    /// Whether the buttons AppKit drew are that macOS's own. AppKit picks them by the SDK a binary records: 0.1.59
    /// recorded SDK 14.0 (Xcode 27.2's `swift build`) and got macOS 14's flat buttons, 20 pt apart, on macOS 26
    /// (GitHub #876). `pitch` is the gap between the close and minimize buttons' left edges.
    public static func isCurrentLook(pitch: Double, macOSMajor: Int) -> Bool {
        abs(pitch - systemPitch(macOSMajor: macOSMajor)) < 0.5
    }

    /// Whether the window's own buttons are hidden. A hidden sidebar takes them away in a window, as in Arc; full screen
    /// brings them back for the title bar the pointer reveals at the top (#308). On the way out of full screen they
    /// go as it starts: hidden only once it had ended, they showed through the whole exit at the system's corner
    /// over the page, where the sidebar wasn't, and went late (GitHub #1175).
    /// - Parameters:
    ///   - sidebarHidden: the window's sidebar is hidden (it may be out over the page, with its own buttons).
    ///   - fullScreen: the window is full screen (its style mask says so).
    ///   - leavingFullScreen: AppKit announced the way out and hasn't finished it.
    public static func windowButtonsHidden(sidebarHidden: Bool, fullScreen: Bool, leavingFullScreen: Bool) -> Bool {
        sidebarHidden && (!fullScreen || leavingFullScreen)
    }

    /// Whether the window's buttons get their hidden state set now. A change of it does, and so does the end of a way
    /// into or out of full screen: AppKit then puts the title bar back where it belongs and can show the buttons in it
    /// again. Hidden as the exit started (#1175) and not set again once it had ended, they stayed in the window over the
    /// toolbar's buttons with the sidebar hidden (GitHub #1177).
    /// - Parameters:
    ///   - hidden: whether they should be hidden (`windowButtonsHidden`).
    ///   - applied: what was last set on them.
    ///   - fullScreenChanged: AppKit has just entered, left or failed to enter or leave full screen.
    public static func setsWindowButtons(hidden: Bool, applied: Bool, fullScreenChanged: Bool) -> Bool {
        hidden != applied || fullScreenChanged
    }

    /// Whether the window's buttons ride a slide of the docked sidebar (⌘S) in its top row, as Arc's do, instead of
    /// fading where they rest: shown as the slide in starts, they come in from the window's edge with it; hidden only
    /// once the slide out ends, they go out with it (GitHub #2022). They faded in place over 85 ms while the sidebar
    /// and its icons slid, so on ⌘S they were at their spot at once. A sidebar going into the floating panel (held open
    /// over a window with no tab, #483) hands over to the panel's own buttons, and with a page in full screen the window
    /// has no lights to move: both keep the fade.
    public static func windowButtonsRideSlide(sidebarFloats: Bool, pageFullScreen: Bool) -> Bool {
        !sidebarFloats && !pageFullScreen
    }

    /// How far the window's buttons sit from their docked spot while they ride a slide (`windowButtonsRideSlide`): as
    /// far as the sidebar's edge is from where it docks, on either side (#464). Negative on the left, coming in or going
    /// out; 0 once docked.
    public static func slideShift(sidebarX: Double, dockedX: Double) -> Double {
        sidebarX - dockedX
    }

    /// How far across the window's buttons go from their docked spot for a floating sidebar drawn in the window, whose top
    /// row they stand in: as far as it rests from where it docks, on either side (#464). `retreat` is how far it has
    /// backed out by its own edge for the Library coming in, which takes them with it.
    public static func floatingShift(sidebarX: Double, dockedX: Double, retreat: Double, side: SidebarSide) -> Double {
        sidebarX - dockedX + (side == .right ? retreat : -retreat)
    }

    /// What the floating sidebar's panel is to full screen. In a window it is full-screen capable, which is what gives
    /// its green button the full-screen arrows (#1107). Over a window in full screen it only rides along with it:
    /// full-screen capable there, it left the window unable to leave full screen once the sidebar had been out
    /// (GitHub #1175), and its buttons are hidden there anyway (#315).
    public enum PanelFullScreenRole: Equatable, Sendable { case primary, auxiliary }

    public static func floatingPanelRole(windowFullScreen: Bool) -> PanelFullScreenRole {
        windowFullScreen ? .auxiliary : .primary
    }
}
