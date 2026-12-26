import Foundation

/// What a double click on a window's title bar does: System Settings ▸ Desktop & Dock "Double-click a window's title
/// bar to" (the global default AppleActionOnDoubleClick: Maximize, Fill, Minimize or Do Nothing; unset is Maximize).
/// Cra's window hides its real title bar under the content, so the parts that stand in for it run this themselves: the
/// sidebar's top, the strip above the card, and the toolbar's empty part (#685), as Arc's and other Mac apps' do.
public enum TitleBarDoubleClick: Equatable, Sendable {
    case zoom, minimize, nothing

    public init(setting: String?) {
        switch setting {
        case "None": self = .nothing
        case "Minimize": self = .minimize
        default: self = .zoom  // "Maximize", "Fill", unset
        }
    }

    /// Whether a press on a title-bar stand-in runs the action: the second click of a double click that stayed a
    /// click (a drag moves the window instead, #685).
    public static func runs(clickCount: Int, dragged: Bool) -> Bool { clickCount == 2 && !dragged }
}

/// A press the window takes for the strip above the card (a drag of the window, or the double click that zooms it) keeps
/// the rest of itself from the views under it: its drags and its release. AppKit sends a release to the view that got
/// the last press AppKit saw, not to the one under the pointer, so a release let through after the strip took its press
/// went to whatever had a press before. After a click on the window's top edge that was AppKit's own title bar, which ran
/// the double click a second time: with Rectangle's halves, where that edge is easy to hit, the window zoomed to the
/// screen and straight back (3 Dec 2026). The page's top does the same for its double click (WindowContentGrabber).
public struct TitleStripPress: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        /// A left press; `takenByStrip` when the strip above the card took it.
        case press(takenByStrip: Bool)
        case drag
        case release
    }

    /// Whether the press going on is the strip's.
    public private(set) var held = false

    public init() {}

    /// Whether a press the strip takes makes its window the one in use, as a press on any title bar does. AppKit does that for
    /// the presses it is handed, and the strip's never reach it: with another app in front, a click there brought Cra to the
    /// front with its window still grey and no window with the keyboard (#2848). With ⌘ held the window is dragged where it
    /// is, behind the one in use, as macOS does.
    public static func putsWindowInUse(windowIsKey: Bool, command: Bool) -> Bool { !windowIsKey && !command }

    /// Whether the window keeps `event` from the views under it (and so from AppKit's own title bar).
    public mutating func keeps(_ event: Event) -> Bool {
        switch event {
        case .press(let taken):
            held = taken
            return taken
        case .drag:
            return held
        case .release:
            defer { held = false }
            return held
        }
    }
}
