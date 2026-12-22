import CoreGraphics
import Foundation

/// Developer toolbar menu in Arc 1.177, measured in points from the top left.
public enum DeveloperExtensionsList {
    public static let symbol = "puzzlepiece"
    public static let width: CGFloat = 250
    public static let inset: CGFloat = 16
    public static let firstRowTop: CGFloat = 8
    public static let rowHeight: CGFloat = 40
    public static let iconSize: CGFloat = 24
    public static let nameGap: CGFloat = 10
    public static let pinCentreFromEnd: CGFloat = 24
    /// The fill under the row the pointer is over, white on a dark menu and black on a light one, and the text colour's
    /// share in the rule over Add Extension… (Risengan's captures of Arc 1.177, #2375).
    public static let rowHoverOpacity: CGFloat = 0.14
    public static let separatorOpacity: CGFloat = 0.22
    /// The arrow on the menu's top edge, and the gap from its tip up to the puzzle's box.
    public static let arrowHeight: CGFloat = 6
    public static let arrowGap: CGFloat = 4

    public static func separator(rows: Int) -> CGRect? {
        guard rows > 0 else { return nil }
        return CGRect(x: 12, y: rowRect(rows - 1).maxY + 8, width: width - 24, height: 1)
    }

    public static func addRow(rows: Int) -> CGRect {
        rowRect(0).offsetBy(dx: 0, dy: separator(rows: rows)?.maxY ?? 0)
    }

    public static func manageRow(rows: Int) -> CGRect {
        addRow(rows: rows).offsetBy(dx: 0, dy: rowHeight)
    }

    /// Arc lists them by name, a pinned one where its name puts it ("iCloud Passwords" before a pinned "uBlock").
    public static func order<T>(_ items: [T], name: (T) -> String) -> [T] {
        items.sorted {
            let c = name($0).localizedCaseInsensitiveCompare(name($1))
            return c == .orderedSame ? name($0) < name($1) : c == .orderedAscending
        }
    }

    public static func height(rows: Int) -> CGFloat { manageRow(rows: rows).maxY + firstRowTop }

    /// Where a menu whose rows take `size` hangs from the puzzle piece, in screen coordinates (y up), and where across it
    /// the arrow points: centred under `button` as far as the window and the screen let it, the arrow always at the button.
    /// Asked again whenever the button moves: a pin put on the bar pushes the puzzle left while the menu is up (#2375).
    public static func placement(button: CGRect, size: CGSize, window: CGRect, screen: CGRect) -> (frame: CGRect, arrowX: CGFloat) {
        let inWindow = min(max(button.midX - size.width / 2, window.minX), window.maxX - size.width)
        let x = min(max(inWindow, screen.minX), screen.maxX - size.width)
        let top = button.midY - CGFloat(DeveloperBarPanel.inputHeight) / 2 - arrowGap
        let height = min(size.height + arrowHeight, max(0, top - screen.minY))
        return (CGRect(x: x, y: top - height, width: size.width, height: height),
                LittleExtensionsMenu.arrowX(buttonMidX: button.midX, popoverMinX: x))
    }

    /// Row `index`'s rect, from the popover's top left (y down).
    public static func rowRect(_ index: Int) -> CGRect {
        CGRect(x: 0, y: firstRowTop + rowHeight * CGFloat(index), width: width, height: rowHeight)
    }
}
