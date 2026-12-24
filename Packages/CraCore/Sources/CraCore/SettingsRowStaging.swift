import Foundation

/// Which rows of a Settings page are drawn as the page opens (Victor, 24 Dec 2026: "in general setting feels slow and
/// laggy"). A page of twenty rows took a tenth of a second or more to build, measure and draw before anything showed,
/// most of it for rows below the window's edge. So the page opens with the rows in sight, and the rest, held at a row's
/// height until then, come a few at a time, a frame apart.
public struct SettingsRowStaging: Equatable, Sendable {
    /// The least a row takes: with a picture (62 and 10 above and below) and without.
    public static func rowHeight(pictured: Bool) -> Double { pictured ? 82 : 48 }
    /// How much more of the page each frame draws: four rows with pictures.
    public static let step = 330.0

    /// How far down the page rows are drawn.
    public private(set) var drawn: Double
    /// Where the next row placed starts, the rows above it at their least height.
    public private(set) var bottom = 0.0
    public private(set) var rows = 0
    /// How many rows the page opened with.
    public private(set) var openedWith = 0

    public init(visible: Double) { drawn = max(visible, 1) }

    /// A row's top, as the page first builds it.
    public mutating func place(pictured: Bool) -> Double {
        let top = bottom
        bottom += Self.rowHeight(pictured: pictured)
        rows += 1
        if draws(top: top) { openedWith += 1 }
        return top
    }

    public func draws(top: Double) -> Bool { top < drawn }
    /// Every row placed is drawn; one that comes later (a switch above it turned on) shows at once.
    public var done: Bool { drawn >= bottom }
    public mutating func advance() { drawn += Self.step }
    /// Everything at once: a search went to one of the rows, and the page scrolls to it.
    public mutating func finish() { drawn = .infinity }
}
