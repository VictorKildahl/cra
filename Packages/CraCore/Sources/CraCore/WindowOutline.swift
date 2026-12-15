import CoreGraphics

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
