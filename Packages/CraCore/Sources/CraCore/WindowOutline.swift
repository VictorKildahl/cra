import CoreGraphics
import Foundation

/// How far the blue outline Mission Control draws round a window reaches past it (#1693). Mission Control takes a window
/// and the windows attached to it as one, so an attached window that reaches past its parent grows the outline by as
/// much, whatever its collectionBehavior (measured on macOS 27.2.1, 15 Dec 2026). The drawn shadow's window does: 56 pt
/// left and right, 38 pt above and 74 pt below the key window (DrawnShadowLook). The system's shadow doesn't count.
public struct WindowOutline: Equatable, Sendable {
    public var left: Double
    public var right: Double
    public var top: Double
    public var bottom: Double

    /// Frames in AppKit's screen coordinates (y up); `attached` are the windows on screen attached to `window`.
    public init(window: CGRect, attached: [CGRect]) {
        let all = attached.filter { !$0.isEmpty }.reduce(window) { $0.union($1) }
        left = window.minX - all.minX
        right = all.maxX - window.maxX
        top = all.maxY - window.maxY
        bottom = window.minY - all.minY
    }

    /// The outline is the window's own edge, as round other apps' windows.
    public var hugs: Bool { max(left, right, top, bottom) <= 0 }
}

/// Where the drawn shadow's window goes (DrawnWindowShadow, #1693). It isn't attached to the browser window: Mission
/// Control outlines a window together with the windows attached to it, so the shadow's window, which reaches 38 to 74 pt
/// past the window, made the blue outline as much too wide, whatever its collectionBehavior. A transient window that
/// isn't attached is left out of Mission Control altogether and still belongs to its Space, sliding with it on a swipe
/// (both measured on macOS 26.6, 15 Dec 2026). So Cra keeps it right under the window itself, and attaches it only
/// while the user drags the window, so it moves in the same frame (`attachedWhileDragging`).
public enum DrawnShadowPlacement: String, Sendable {
    /// Right under the window, on the Space in front.
    case under
    /// Off the screen: the window isn't shown, is in the Dock, or went to another Space and left its shadow here, or
    /// Mission Control is up on macOS 15 (ShadowInMissionControl).
    case out
    /// Where it is: the window and its shadow are both on a Space not in front, which slides back with them.
    case stays

    public static func of(windowShown: Bool, minimized: Bool, windowOnSpaceInFront: Bool,
                          shadowOnSpaceInFront: Bool, outForMissionControl: Bool = false) -> DrawnShadowPlacement {
        guard windowShown, !minimized, !outForMissionControl else { return .out }
        if windowOnSpaceInFront { return .under }
        return shadowOnSpaceInFront ? .out : .stays
    }

    /// Attached for a drag only: AppKit moves an attached window in the same frame as its parent, where one Cra moved
    /// itself would trail the window by a frame or more. Mission Control can't open in the middle of a drag.
    public static func attachedWhileDragging(_ dragging: Bool) -> Bool { dragging }

    /// The WindowServer sub-level to apply to the shadow's window so `order(.below, relativeTo:)` can keep it
    /// beneath `owner`, or `nil` when both already share one. Tiling WMs such as yabai lower tiled windows to a
    /// negative sub-level (`LAYER_BELOW`, -20) while leaving unmanaged shadow panels at 0; WindowServer ignores
    /// `order(.below)` across sub-levels, leaving the shadow panel above the browser window and breaking macOS's
    /// `⇧⌘5` / `⇧⌘4 + Space` window screenshot picker.
    public static func targetSubLevel(owner: Int32, shadow: Int32) -> Int32? {
        owner == shadow ? nil : owner
    }
}

/// Keeps the drawn shadow's window out while Mission Control is up on macOS 15 (#2495). macOS leaves a transient window
/// out of Mission Control itself, but macOS 15 brings it back over the browser window while Mission Control closes: for
/// about 0.2 s the shadow's frame ran across the page, then went under it (recorded on macOS 15.8.3, 24 Dec 2026; a
/// window Cra had taken out itself, and put back later, never showed over it).
/// The window server makes a Space as Mission Control opens (MissionControlOpening in the app). From then on Cra asks
/// every `interval` whether Mission Control is up, takes the shadow out when it is, and puts it back once it has closed.
public struct ShadowInMissionControl: Equatable, Sendable {
    public static let interval: TimeInterval = 0.1
    /// The asks without Mission Control before the Space counts as made for something else. Mission Control may be listed
    /// about 0.7 s after it starts to open (WindowCoverage.OffScreenWait).
    public static let patience = 12

    public enum Step: Equatable, Sendable {
        /// Keep asking.
        case wait
        /// Mission Control is up: the shadow goes out.
        case takeOut
        /// Mission Control has closed: the shadow goes back under its window, and the asking ends.
        case putBack
        /// It wasn't Mission Control: the shadow stays as it is, and the asking ends.
        case stop
    }

    public private(set) var isOut = false
    private var asks = 0

    public init() {}

    /// Only macOS 15 was seen to bring the shadow back over its window; macOS 26 puts it under.
    public static func applies(macOSMajor: Int) -> Bool { macOSMajor < 26 }

    public mutating func tick(missionControl: Bool) -> Step {
        if missionControl {
            if isOut { return .wait }
            isOut = true
            return .takeOut
        }
        if isOut {
            isOut = false
            return .putBack
        }
        asks += 1
        return asks >= Self.patience ? .stop : .wait
    }
}
