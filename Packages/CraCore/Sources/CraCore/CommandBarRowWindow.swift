import Foundation

/// The ⌘T bar's list as Arc shows it (#805): five rows in view, more behind them. The arrows walk
/// past the fifth row and the list scrolls a row at a time to keep the selected one in view; past
/// the last row the selection wraps to the first, and the list back to the top. The list moves on the
/// step itself, without a slide, as Arc's does (#1236).
public enum CommandBarRowWindow {
    /// Rows in view, as Arc's bar is sized for (the banner takes the last place while it shows).
    public static let visibleRows = 5
    /// Rows the bar holds for a query, the completion and typed rows among them: Arc's
    /// `CommandBar.SuggestionConstants.MaxSuggestions`. Fifteen in the reporter's recording of Arc (#805):
    /// ↓ held walks rows 0, 3, 6, 9, 12 and wraps to 0, ↑ on the first row selects the fifteenth with
    /// rows 10–14 in view, and a page that matched one letter less was not among them.
    public static let maxSuggestions = 15

    /// Settings ▸ Advanced ▸ Command bar's choices (#1333, not in Arc): recent tabs on an empty bar, and results once
    /// something is typed. The first of each is Arc's.
    public static let recentRowChoices = [5, 10, 15, 20]
    public static let rowChoices = [15, 20, 30]

    /// Recent tabs the empty bar lists (#1333): the setting, between one and the largest choice.
    public static func recentRows(_ settings: AppSettings) -> Int {
        min(max(1, settings.commandBarRecentRows), recentRowChoices.last ?? visibleRows)
    }

    /// Rows the bar holds for a query (#1333): the setting, no fewer than the rows in view and no more than the
    /// largest choice.
    public static func rows(_ settings: AppSettings) -> Int {
        min(max(visibleRows, settings.commandBarRows), rowChoices.last ?? maxSuggestions)
    }

    /// Rows in view for `count` rows, with or without the search-suggestions banner below them.
    public static func shown(count: Int, banner: Bool) -> Int {
        min(count, max(0, visibleRows - (banner ? 1 : 0)))
    }

    /// The first row in view, so `selected` is: the list stays where it was (`previous`) while the
    /// selected row is in view and otherwise moves as little as it takes, so a step past the bottom
    /// scrolls one row and a wrap to the top or the bottom brings that end into view.
    public static func first(selected: Int, count: Int, shown: Int, previous: Int) -> Int {
        guard shown > 0, count > shown else { return 0 }
        let last = count - shown
        var first = min(max(0, previous), last)
        let s = min(max(0, selected), count - 1)
        if s < first { first = s }
        if s >= first + shown { first = s - shown + 1 }
        return min(first, last)
    }

    /// The first row in view after the list scrolled `rows` rows (#1333), down for a positive count, stopping at
    /// either end: a scroll doesn't wrap as the arrows do.
    public static func scrolled(first: Int, by rows: Int, count: Int, shown: Int) -> Int {
        guard shown > 0, count > shown else { return 0 }
        return min(max(0, first + rows), count - shown)
    }

    /// The selected row once the list scrolled to `first` (#1333): the row under the pointer, as hovering one
    /// selects it, else the selected row kept in view, so the list stays where the scroll left it.
    public static func selection(scrolledTo first: Int, shown: Int, count: Int, selected: Int, pointerRow: Int?) -> Int {
        guard shown > 0, count > 0 else { return selected }
        let last = min(count, first + shown) - 1
        if let p = pointerRow, (first...last).contains(p) { return p }
        return min(max(selected, first), last)
    }

    /// A mouse wheel over the list (#1333): a notch moves a whole row, as the arrows do (#1236). A trackpad's
    /// points add up to rows of the list's pitch here; the list itself follows the fingers (`Offset`).
    public struct Wheel: Equatable, Sendable {
        /// Rows scrolled and not moved yet, down positive.
        public private(set) var pending = 0.0

        public init() {}

        /// Rows to move for one scroll event, down positive. `deltaY` is AppKit's `scrollingDeltaY`: positive
        /// when the content moves down, which brings the rows above into view.
        public mutating func rows(deltaY: Double, precise: Bool, pitch: Double) -> Int {
            guard deltaY != 0 else { return 0 }
            guard precise, pitch > 0 else {
                pending = 0
                return -Int(deltaY.rounded(.awayFromZero))
            }
            pending -= deltaY / pitch
            let whole = Int(pending)
            pending -= Double(whole)
            return whole
        }
    }

    /// Where the list is scrolled to, in points from the top of the first row (#1333): two-finger scrolling moves it
    /// point by point and follows the fingers, as Arc's list does (shoeipikaia, checked in Arc), momentum included,
    /// so a row can show cut at the top or the bottom. A wheel's notch and the arrows still move whole rows.
    public enum Offset {
        /// The furthest the list scrolls: the last row at the bottom of the view.
        public static func maximum(count: Int, shown: Int, pitch: Double) -> Double {
            guard shown > 0, count > shown else { return 0 }
            return Double(count - shown) * pitch
        }

        /// The offset after a trackpad's scroll event. `deltaY` is AppKit's `scrollingDeltaY` in points: positive
        /// when the content moves down, which brings the rows above into view. It stops at both ends.
        public static func scrolled(_ offset: Double, deltaY: Double, count: Int, shown: Int, pitch: Double) -> Double {
            min(max(0, offset - deltaY), maximum(count: count, shown: shown, pitch: pitch))
        }

        /// The offset after a wheel moved `rows` whole rows, down positive: from a row cut at the top, the first
        /// notch down lines up the next row and the first notch up the row it cut.
        public static func scrolled(_ offset: Double, rows: Int, count: Int, shown: Int, pitch: Double) -> Double {
            guard pitch > 0 else { return 0 }
            let at = offset / pitch
            let from = rows > 0 ? at.rounded(.down) : rows < 0 ? at.rounded(.up) : at.rounded()
            let first = CommandBarRowWindow.scrolled(first: Int(from), by: rows, count: count, shown: shown)
            return Double(first) * pitch
        }

        /// The rows showing in the view, a cut one at either end included.
        public static func rowsInView(_ offset: Double, count: Int, shown: Int, pitch: Double, rowHeight: Double) -> Range<Int> {
            guard count > 0, shown > 0, pitch > 0 else { return 0..<0 }
            let low = max(0, Int(((offset - rowHeight) / pitch).rounded(.down)) + 1)
            let high = min(count, Int(((offset + Double(shown) * pitch) / pitch - 1e-9).rounded(.up)))
            return low..<max(low, high)
        }

        /// The rows wholly in view: the ones the selection may rest on.
        public static func wholeRows(_ offset: Double, count: Int, shown: Int, pitch: Double, rowHeight: Double) -> ClosedRange<Int> {
            guard count > 0, shown > 0, pitch > 0 else { return 0...0 }
            let low = min(count - 1, Int((offset / pitch - 1e-9).rounded(.up)))
            let high = min(count - 1, Int(((offset + Double(shown) * pitch - rowHeight) / pitch + 1e-9).rounded(.down)))
            return low...max(low, high)
        }

        /// The row at `y` points below the top of the view.
        public static func row(atY y: Double, offset: Double, pitch: Double) -> Int {
            guard pitch > 0 else { return 0 }
            return Int(((y + offset) / pitch).rounded(.down))
        }

        /// The selected row after a scroll: the one under the pointer when it is wholly in view, as hovering it
        /// selects it, else the selected row kept among the rows wholly in view.
        public static func selection(whole: ClosedRange<Int>, selected: Int, pointerRow: Int?) -> Int {
            if let p = pointerRow, whole.contains(p) { return p }
            return min(max(selected, whole.lowerBound), whole.upperBound)
        }

        /// The offset that shows `selected` wholly (`first(selected:…)` in points): the list stays where it was while
        /// the selected row is wholly in view, and otherwise moves as little as it takes, lined up on rows.
        public static func keeping(selected: Int, count: Int, shown: Int, previous: Double, pitch: Double, rowHeight: Double) -> Double {
            guard shown > 0, count > shown, pitch > 0 else { return 0 }
            let top = maximum(count: count, shown: shown, pitch: pitch)
            let previous = min(max(0, previous), top)
            let s = min(max(0, selected), count - 1)
            let whole = wholeRows(previous, count: count, shown: shown, pitch: pitch, rowHeight: rowHeight)
            if whole.contains(s) { return previous }
            // Above the view: that row at the top; below it: that row at the bottom.
            return min(max(0, Double(s < whole.lowerBound ? s : s - shown + 1) * pitch), top)
        }
    }
}
