import CoreGraphics

/// Where the Settings window comes back when it is opened again. Its bottom edge can be dragged down to make it taller
/// (Discussion #2138; Arc's is fixed), and it keeps that height while Cra runs.
public enum SettingsWindowFrame {
    /// `frame`, the one it closed at, made to fit the screen it is mostly on when it is taller than it first opens:
    /// that screen may have become shorter, or the window may have been left partly below it. A window nobody dragged
    /// comes back exactly where it was, and none gets shorter than `openingHeight`.
    /// - Parameter screens: the visible frame of each screen.
    public static func reopened(_ frame: CGRect, openingHeight: CGFloat, screens: [CGRect]) -> CGRect {
        func shown(_ screen: CGRect) -> CGFloat {
            let part = screen.intersection(frame)
            return part.width * part.height
        }
        guard frame.height > openingHeight,
              let screen = screens.max(by: { shown($0) < shown($1) }), shown(screen) > 0 else { return frame }
        let height = max(openingHeight, min(frame.height, screen.height))
        let top = min(max(frame.maxY, screen.minY + height), screen.maxY)
        return CGRect(x: frame.minX, y: top - height, width: frame.width, height: height)
    }
}
