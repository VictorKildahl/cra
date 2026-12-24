import CoreGraphics
import Foundation

/// Where an extension's popup opens when no button was pressed for it: its keyboard shortcut, its "Extension: <name>"
/// row in the command bar (#1703), or its row in the menu bar's Extensions menu (#2434). Arc 1.177 opens it in its titled window at the browser window's top left, 40 pt in
/// from the window's left edge and 10 pt down from its top, over the sidebar, or over the toolbar with the sidebar hidden,
/// wherever the window is on screen (measured live, 15 Dec 2026; from the menu in 1.178, 22 Dec 2026). A popup from a button hangs under that button.
public enum ExtensionPopupCorner {
    /// Which corner of the popup's frame its anchor holds.
    public enum Edge: Sendable, Equatable {
        /// Under a button: the frame's right edge on the button's, so a page that widens grows to the left.
        case topRight
        /// At the window's corner: the frame's left edge stays, so a page that widens grows to the right.
        case topLeft
    }

    /// From the window's top left to the popup's, in points: right, then down.
    public static let inset = CGSize(width: 40, height: 10)

    /// Whether a popup hangs from the window's corner: one opened without a button, in Cra's titled frame. The popover
    /// Cra offers instead (#1379, not in Arc) points its arrow at a button, so it keeps hanging under the toolbar; with no
    /// toolbar to point at, the popup isn't a popover (ExtensionPopupStyle.shown, #2434).
    public static func hangsFromWindowCorner(pressedButton: Bool, popover: Bool) -> Bool {
        !pressedButton && !popover
    }

    /// The popup's top left for a browser window `frame` (AppKit screen coordinates, y up).
    public static func anchor(inWindow frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + inset.width, y: frame.maxY - inset.height)
    }

    /// The top left of a popup frame `width` wide, hanging from `anchor` by `edge`, moved by `offset` (where the user last
    /// dragged a popup, from where it would have opened).
    public static func topLeft(anchor: CGPoint, edge: Edge, width: CGFloat, offset: CGPoint) -> CGPoint {
        let x = edge == .topRight ? anchor.x - width : anchor.x
        return CGPoint(x: x + offset.x, y: anchor.y + offset.y)
    }

    /// The offset to keep after the user dropped a popup frame `width` wide with its top left at `dropped`: how far that is
    /// from where it would have opened, so the next popup opens as far from its own place.
    public static func offset(dropped: CGPoint, anchor: CGPoint, edge: Edge, width: CGFloat) -> CGPoint {
        let opened = topLeft(anchor: anchor, edge: edge, width: width, offset: .zero)
        return CGPoint(x: dropped.x - opened.x, y: dropped.y - opened.y)
    }
}
