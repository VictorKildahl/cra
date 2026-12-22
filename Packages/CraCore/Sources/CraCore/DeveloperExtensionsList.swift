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

    /// Row `index`'s rect, from the popover's top left (y down).
    public static func rowRect(_ index: Int) -> CGRect {
        CGRect(x: 0, y: firstRowTop + rowHeight * CGFloat(index), width: width, height: rowHeight)
    }
}
