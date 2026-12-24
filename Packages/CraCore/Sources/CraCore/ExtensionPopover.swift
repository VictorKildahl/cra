import CoreGraphics

/// How an extension's popup shows (Settings ▸ Extensions ▸ Popups, `AppSettings.extensionPopupsAttachedToIcon`).
/// Arc's is a small titled window under the toolbar that can be dragged away (ExtensionPopupWindow). Attached to
/// the icon it is a popover, as in Safari and Chrome: no title bar, an arrow pointing at the extension's button,
/// and it stays where it opened. Not in Arc: off by default, an opt-in Victor approved (#1379).
public enum ExtensionPopupStyle: String, Equatable, Sendable {
    /// Arc's detached titled window, with a close button, which the user can drag away.
    case window
    /// A popover attached to the extension's icon by an arrow.
    case popover

    public init(attachedToIcon: Bool) { self = attachedToIcon ? .popover : .window }

    /// How one popup shows with this setting. Run without a button (its shortcut, the command bar, the menu bar's Extensions
    /// menu) while no toolbar shows, a popover has no icon to point at: the popup opens as with the setting off (#2434).
    public func shown(pressedButton: Bool, toolbarShown: Bool) -> ExtensionPopupStyle {
        pressedButton || toolbarShown ? self : .window
    }
}

/// Where a popover popup goes and what it draws, in AppKit's coordinates (y up). The page fills the body, which
/// hangs from an arrow whose tip is under the middle of the extension's button.
public enum ExtensionPopover {
    /// The arrow, as wide at its base as NSPopover's and as tall from base to tip.
    public static let arrowWidth: CGFloat = 20
    public static let arrowHeight: CGFloat = 10
    /// The body's corners, and the page's in it.
    public static let cornerRadius: CGFloat = 12
    /// How far a popover keeps from the screen's visible edges, as the titled window does.
    public static let screenMargin: CGFloat = 4
    /// Popups hang from the right edge of their button (Chrome anchors them that way); the toolbar's buttons are 32 pt
    /// wide (PaneToolbarView's `rightBox`), so their middle is 16 pt left of it.
    public static let buttonHalfWidth: CGFloat = 16

    public struct Layout: Equatable, Sendable {
        /// The window, on screen.
        public var frame: CGRect
        /// The arrow's tip, on screen.
        public var tip: CGPoint
        /// The middle of the arrow's base, from the window's left edge.
        public var arrowX: CGFloat
        /// Where the page goes, in the window: all of it under the arrow.
        public var body: CGRect
    }

    /// A popover for a page of `page` size whose popup hangs from `anchor` (the top-right point under its button that
    /// the titled window hangs from), kept inside `visible` (the screen's visible frame) when it is known. The body is
    /// centred under the arrow; at a screen edge it moves inward and the arrow stays on the button.
    public static func layout(page: CGSize, anchor: CGPoint, visible: CGRect?) -> Layout {
        let tip = CGPoint(x: anchor.x - buttonHalfWidth, y: anchor.y)
        let size = CGSize(width: page.width, height: page.height + arrowHeight)
        var origin = CGPoint(x: tip.x - size.width / 2, y: tip.y - size.height)
        if let v = visible {
            origin.x = min(max(origin.x, v.minX + screenMargin), v.maxX - screenMargin - size.width)
            origin.y = max(origin.y, v.minY + screenMargin)
        }
        let frame = CGRect(origin: origin, size: size)
        // The arrow's base stays clear of the rounded corners.
        let low = cornerRadius + arrowWidth / 2, high = size.width - cornerRadius - arrowWidth / 2
        let arrowX = low <= high ? min(max(tip.x - frame.minX, low), high) : size.width / 2
        return Layout(frame: frame, tip: tip, arrowX: arrowX, body: CGRect(x: 0, y: 0, width: page.width, height: page.height))
    }

    /// The popover's outline in a window of `size`: the body's rounded rect and, on its top edge at `arrowX`, the
    /// arrow up to the window's top, its tip slightly rounded.
    public static func outline(size: CGSize, arrowX: CGFloat) -> CGPath {
        let bodyTop = max(0, size.height - arrowHeight)
        let body = CGRect(x: 0, y: 0, width: size.width, height: bodyTop)
        let r = max(0, min(cornerRadius, body.width / 2, body.height / 2))
        let half = arrowWidth / 2
        let path = CGMutablePath()
        path.move(to: CGPoint(x: body.minX + r, y: body.minY))
        path.addArc(tangent1End: CGPoint(x: body.maxX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: body.maxX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.maxY), radius: r)
        path.addLine(to: CGPoint(x: arrowX + half, y: bodyTop))
        path.addArc(tangent1End: CGPoint(x: arrowX, y: size.height), tangent2End: CGPoint(x: arrowX - half, y: bodyTop), radius: 2)
        path.addLine(to: CGPoint(x: arrowX - half, y: bodyTop))
        path.addArc(tangent1End: CGPoint(x: body.minX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: body.minX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.minY), radius: r)
        path.closeSubpath()
        return path
    }
}
