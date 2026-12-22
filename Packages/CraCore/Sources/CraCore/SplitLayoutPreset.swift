import Foundation

/// The layouts a split's menu offers with Links ▸ "Stack panes in a split" on (not in Arc, whose split menu has
/// Flip Split View Orientation only): a Layout section at the top of a pane's split menu, a row per way the panes
/// can sit (a picture and its name, the split's own checked), and a click puts them that way. The pane whose menu it is becomes the big one in a "main" layout.
public enum SplitLayoutPreset: String, CaseIterable, Sendable {
    /// Side by side, as Arc's split: one column per pane.
    case columns
    /// One pane the full height on the left, the others stacked on the right.
    case mainLeft
    /// The others stacked on the left, one pane the full height on the right.
    case mainRight
    /// Columns of two (three panes or more when there are five or more).
    case grid
    /// Stacked top to bottom, as Arc's flipped split: one row per pane.
    case rows
    /// One pane the full width on top, the others side by side below it.
    case mainTop
    /// The others side by side on top, one pane the full width below them.
    case mainBottom

    /// The layouts for a split of `panes`: columns and rows for two, the main layouts from three, and the
    /// grid from four.
    public static func presets(panes: Int) -> [SplitLayoutPreset] {
        guard panes >= 2 else { return [] }
        guard panes >= 3 else { return [.columns, .rows] }
        var out: [SplitLayoutPreset] = [.columns, .mainLeft, .mainRight]
        if panes >= 4 { out.append(.grid) }
        out += [.rows, .mainTop, .mainBottom]
        return out
    }

    /// The menu row's name for a split of `panes`, the others counted: "One Left, Two Stacked" for three.
    public func title(panes: Int) -> String {
        let others = Self.number(max(1, panes - 1))
        switch self {
        case .columns: return L10n.tr("Side by Side")
        case .mainLeft: return L10n.tr("One Left, \(others) Stacked")
        case .mainRight: return L10n.tr("\(others) Stacked, One Right")
        case .grid: return L10n.tr("Grid")
        case .rows: return L10n.tr("Stacked")
        case .mainTop: return L10n.tr("One on Top, \(others) Below")
        case .mainBottom: return L10n.tr("\(others) on Top, One Below")
        }
    }

    private static func number(_ n: Int) -> String {
        ["One", L10n.tr("Two"), L10n.tr("Three"), L10n.tr("Four"), L10n.tr("Five"), L10n.tr("Six"), L10n.tr("Seven"), L10n.tr("Eight")].indices.contains(n - 1)
            ? ["One", L10n.tr("Two"), L10n.tr("Three"), L10n.tr("Four"), L10n.tr("Five"), L10n.tr("Six"), L10n.tr("Seven"), L10n.tr("Eight")][n - 1] : "\(n)"
    }

    /// The split's orientation in this layout: its lines are columns (horizontal) or rows (vertical).
    public var orientation: SplitOrientation {
        switch self {
        case .columns, .mainLeft, .mainRight, .grid: .horizontal
        case .rows, .mainTop, .mainBottom: .vertical
        }
    }

    /// How many panes each line holds for a split of `panes`, in order: what the menu's picture draws.
    public func lineCounts(panes n: Int) -> [Int] {
        guard n > 0 else { return [] }
        switch self {
        case .columns, .rows: return Array(repeating: 1, count: n)
        case .mainLeft, .mainTop: return n > 1 ? [1, n - 1] : [1]
        case .mainRight, .mainBottom: return n > 1 ? [n - 1, 1] : [1]
        case .grid:
            // As square as it goes: four is two by two, five and six three columns of two, seven and eight of three.
            let lines = Int(Double(n).squareRoot().rounded(.up))
            return (0..<lines).map { n / lines + ($0 < n % lines ? 1 : 0) }
        }
    }

    /// The split's panes `ids` (in reading order) in this layout, with `main` as the big pane (the first one when
    /// it isn't among them). Every line, and every pane in a line, starts with an equal share. A layout without
    /// stacks (columns, rows) is lines of one, which shows as Arc's row or column.
    public func stacks(_ ids: [UUID], main: UUID? = nil) -> SplitStacks {
        guard !ids.isEmpty else { return SplitStacks(lines: []) }
        let main = main.flatMap { ids.contains($0) ? $0 : nil }
        var order = ids
        switch self {
        case .mainLeft, .mainTop:
            if let main { order.removeAll { $0 == main }; order.insert(main, at: 0) }
        case .mainRight, .mainBottom:
            if let main { order.removeAll { $0 == main }; order.append(main) }
        default: break
        }
        var lines: [[UUID]] = []
        var start = 0
        for count in lineCounts(panes: order.count) {
            lines.append(Array(order[start..<(start + count)]))
            start += count
        }
        return SplitStacks(lines: lines, lineFactors: lines.map { _ in 1 / Double(lines.count) })
    }

    /// The layout a split of `ids` laid out `orientation` with `stacks` shows now, nil when it is none of them
    /// (a stack shaped some other way, made by dragging tabs). `stacked` is whether it shows its stacks
    /// (Links ▸ "Stack panes in a split" on).
    public static func current(ids: [UUID], orientation: SplitOrientation, stacks: SplitStacks?, stacked: Bool = true) -> SplitLayoutPreset? {
        let lines = stacked ? stacks?.pruned(to: ids) : nil
        guard let lines, lines.isStacked else { return orientation == .horizontal ? .columns : .rows }
        let counts = lines.lines.map(\.count)
        return presets(panes: ids.count).first { $0.orientation == orientation && $0.lineCounts(panes: ids.count) == counts && $0 != .columns && $0 != .rows }
    }
}
