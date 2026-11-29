import CoreGraphics
import Foundation

/// Arc's Extensions popover on the developer bar (giladgd, #944): its puzzle-piece button opens the page's profile
/// in a pill, then every extension of that profile, one row each with a pin to put it on the bar or take it off.
/// The bar's sliders opened the Site Control Center instead, which in developer mode hangs from the address glyph.
/// Measured in giladgd's screenshot of Arc 1.17x (points).
public enum DeveloperExtensionsList {
    public static let symbol = "puzzlepiece.extension"
    public static let width: CGFloat = 250
    /// The pill: 8 pt under the top, 16 in, 22 tall, a 14 pt profile glyph 6 pt in, then the name, 7 pt short of its end.
    public static let inset: CGFloat = 16
    public static let pillTop: CGFloat = 8
    public static let pillHeight: CGFloat = 22
    public static let pillGlyph: CGFloat = 14
    public static let pillPadding: CGFloat = 6
    /// Rows: 40 pt from 36 pt down, a 24 pt icon 16 pt in, the name 10 pt after it, the pin's centre 24 pt from the end.
    public static let firstRowTop: CGFloat = 36
    public static let rowHeight: CGFloat = 40
    public static let iconSize: CGFloat = 24
    public static let nameGap: CGFloat = 10
    public static let pinCentreFromEnd: CGFloat = 24
    public static let bottomInset: CGFloat = 7

    /// Arc lists them by name, a pinned one where its name puts it ("iCloud Passwords" before a pinned "uBlock").
    public static func order<T>(_ items: [T], name: (T) -> String) -> [T] {
        items.sorted {
            let c = name($0).localizedCaseInsensitiveCompare(name($1))
            return c == .orderedSame ? name($0) < name($1) : c == .orderedAscending
        }
    }

    public static func height(rows: Int) -> CGFloat { firstRowTop + rowHeight * CGFloat(max(rows, 0)) + bottomInset }

    /// Row `index`'s rect, from the popover's top left (y down).
    public static func rowRect(_ index: Int) -> CGRect {
        CGRect(x: 0, y: firstRowTop + rowHeight * CGFloat(index), width: width, height: rowHeight)
    }
}
