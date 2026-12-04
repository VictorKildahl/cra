import CoreGraphics
import Foundation

/// Arc's Little Arc extensions menu (LittleBrowser.State.MenuType.extensions, #1157): the puzzle piece in the
/// address pill opens a popover of the page's extensions, one row each, that runs the extension's action on a
/// click (ExtensionsAction.didClickExtension) and shows its menu on a right-click (didRightClickExtension).
///
/// Arc 1.175.0, measured live 3 Dec 2026 (a Little Arc on an http page, the puzzle pressed through AX, a 2x screen
/// capture and the popover's AX frames, 20 extensions): a 250 pt body with 12 pt corners under a 45° arrow 5.5 pt
/// tall, its tip under the puzzle's centre 2.5 pt below the strip. The list starts 8 pt down and stops 8 pt short
/// of the bottom, shows 300 pt of 40 pt rows and scrolls past that. A row is 234 pt wide, 8 pt in: a 24 pt icon
/// 8 pt in, the name 13 pt medium 39 pt in, cut short with "…". Rows go by name; the first is highlighted. Dark:
/// Arc's navy (#040731) with a #3D479D highlight, whatever the space's colours.
public enum LittleExtensionsMenu {
    public static let symbol = "puzzlepiece.extension"
    public static let width: CGFloat = 250
    public static let cornerRadius: CGFloat = 12
    public static let arrowHeight: CGFloat = 5.5
    /// From the strip's bottom edge down to the arrow's tip.
    public static let arrowGap: CGFloat = 2.5
    public static let listTop: CGFloat = 8
    public static let listBottom: CGFloat = 8
    public static let rowInset: CGFloat = 8
    public static let rowHeight: CGFloat = 40
    public static let rowRadius: CGFloat = 8
    public static let maxListHeight: CGFloat = 300
    public static let iconX: CGFloat = 8
    public static let iconSize: CGFloat = 24
    public static let nameX: CGFloat = 39
    public static let nameSize: CGFloat = 13
    /// Arc's dark menu: its highlighted row.
    public static let darkHighlight = RGB(0x3D / 255.0, 0x47 / 255.0, 0x9D / 255.0)

    /// The puzzle piece shows only while the page's profile has an extension to list
    /// (LittleBrowserToolbar.ViewState.Item.hasExtensions, URLField.shouldDisplayExtensionsButton).
    public static func showsButton(extensions: Int) -> Bool { extensions > 0 }

    /// Every row up to 300 pt, then the list scrolls.
    public static func listHeight(rows: Int) -> CGFloat { min(CGFloat(max(rows, 0)) * rowHeight, maxListHeight) }

    /// The body under the arrow.
    public static func bodyHeight(rows: Int) -> CGFloat { listTop + listHeight(rows: rows) + listBottom }

    /// From the popover's top edge to its body's: the gap above the arrow's tip and the arrow, 8 pt, so the popover
    /// starts at the strip's bottom edge and every frame stays on whole points (a window's frame is rounded to them).
    public static var bodyTop: CGFloat { arrowGap + arrowHeight }

    /// The popover's frame, arrow and the gap above it included, in the window's y-down coordinates: `buttonMidX` is
    /// the puzzle's centre, `stripBottom` the strip's bottom edge, `windowWidth` keeps the body inside the window.
    public static func frame(rows: Int, buttonMidX: CGFloat, stripBottom: CGFloat, windowWidth: CGFloat) -> CGRect {
        let x = min(max(buttonMidX - width / 2, 0), max(windowWidth - width, 0))
        return CGRect(x: x, y: stripBottom, width: width, height: bodyTop + bodyHeight(rows: rows))
    }

    /// Where the arrow's tip sits across the popover: under the button, kept clear of the rounded corners.
    public static func arrowX(buttonMidX: CGFloat, popoverMinX: CGFloat) -> CGFloat {
        min(max(buttonMidX - popoverMinX, cornerRadius + arrowHeight), width - cornerRadius - arrowHeight)
    }

    /// Row `index`'s rect from the list's top (y down).
    public static func rowRect(_ index: Int) -> CGRect {
        CGRect(x: rowInset, y: rowHeight * CGFloat(index), width: width - 2 * rowInset, height: rowHeight)
    }

    /// Arc lists them by name, case aside.
    public static func order<T>(_ items: [T], name: (T) -> String) -> [T] { DeveloperExtensionsList.order(items, name: name) }
}

/// What the left of a Little Window's address pill shows (Arc's URLField.Accessory, #1157): the profile indicator
/// once there is a profile besides Default, else the open padlock on a page that isn't served over https, else the
/// magnifier. The profile indicator takes the slot the padlock would have, and the padlock then goes in the label,
/// before the address (URLField.shouldShowInsecureIconInLabel).
public enum LittleAddressAccessory: Equatable, Sendable {
    case profileIndicator
    case search
    case insecureIcon

    public static func pick(showsProfile: Bool, insecure: Bool) -> LittleAddressAccessory {
        showsProfile ? .profileIndicator : insecure ? .insecureIcon : .search
    }

    /// The padlock in the label, before the address: an insecure page whose slot the profile indicator holds.
    public static func padlockInLabel(showsProfile: Bool, insecure: Bool) -> Bool { showsProfile && insecure }
}
