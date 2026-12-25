import CoreGraphics

/// Where the Settings window comes back when it is opened again. Its bottom edge can be dragged down to make it taller
/// (Discussion #2138; Arc's is fixed), and it keeps that height while Cra runs.
public enum SettingsWindowFrame {
    /// Title-bar search button geometry in flipped window coordinates (y down from the top edge): 22 × 22 pt inset
    /// 5 pt from the top and 11 pt from the trailing edge so macOS's 3 pt focus ring stays unclipped inside the
    /// title bar and clear of the top-right window corner (#2522).
    public static let searchButtonSize: CGFloat = 22
    public static let searchButtonTop: CGFloat = 5
    public static let searchButtonTrailing: CGFloat = 11
    public static let searchButtonCorner: CGFloat = Design.Radius.glyphButton
    /// macOS draws its focus ring ~3 pt outside a control's frame.
    public static let focusRingOutset: CGFloat = 3

    public static func searchButtonFrame(windowWidth: CGFloat) -> CGRect {
        CGRect(x: windowWidth - searchButtonTrailing - searchButtonSize,
               y: searchButtonTop,
               width: searchButtonSize,
               height: searchButtonSize)
    }

    /// Whether macOS's focus ring around `buttonFrame` stays inside the title bar without clipping (#2522).
    public static func focusRingFits(_ buttonFrame: CGRect, windowWidth: CGFloat, titleBarHeight: CGFloat) -> Bool {
        let ring = buttonFrame.insetBy(dx: -focusRingOutset, dy: -focusRingOutset)
        return ring.minX >= 0 && ring.minY >= 0 && ring.maxX <= windowWidth && ring.maxY <= titleBarHeight
    }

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
