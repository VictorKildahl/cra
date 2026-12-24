import CoreGraphics
import Foundation

/// The sizes a grid split keeps (`SplitData.grid`): each column's share of the width and each
/// row's share of the height, left to right and top to bottom. A list that doesn't match the
/// grid's shape (panes added or taken away, the split flipped) counts as equal shares.
public struct SplitGridFactors: Codable, Equatable, Sendable {
    public var columns: [Double]
    public var rows: [Double]
    public init(columns: [Double] = [], rows: [Double] = []) { self.columns = columns; self.rows = rows }
}

/// Links ▸ Split View ▸ "Show four panes as a grid" (Discussion #1050, off by default; not in Arc,
/// whose splits are always one row or one column): a split of four or more panes shows them in a
/// grid. Four make two by two. More (with "More than four panes in a split") fill rows of
/// ⌈√n⌉, the last pane taking what its row leaves. Flip Split View Orientation fills columns instead
/// of rows (a stacked split's panes go down first). Each axis is an Arc `SplitPaneLayout` of its own,
/// so a row or column keeps Arc's gap, minimum and divider snap.
public struct SplitGridLayout {
    /// The fewest panes the grid takes; fewer stay in one row or column, as in Arc.
    public static let minimumPanes = 4

    /// Whether a split of `panes` shows as a grid, with the setting `enabled`.
    public static func applies(panes: Int, enabled: Bool) -> Bool { enabled && panes >= minimumPanes }

    /// The grid's lines (rows when the split is side by side, columns when stacked) and the panes in
    /// each full line: ⌈√n⌉ to a line, so four make 2 × 2, five and six 2 × 3, seven to nine 3 × 3.
    public static func shape(panes n: Int) -> (lines: Int, perLine: Int) {
        guard n > 0 else { return (0, 0) }
        let perLine = Int(Double(n).squareRoot().rounded(.up))
        return ((n + perLine - 1) / perLine, perLine)
    }

    /// The number of columns and rows of a grid of `panes` with `orientation`.
    public static func size(panes: Int, orientation: SplitOrientation) -> (columns: Int, rows: Int) {
        let s = shape(panes: panes)
        return orientation == .horizontal ? (s.perLine, s.lines) : (s.lines, s.perLine)
    }

    public var ids: [UUID]
    public var orientation: SplitOrientation
    public var containerSize: CGSize
    public var factors: SplitGridFactors
    public var backingScaleFactor: CGFloat = 2
    public var gap: CGFloat = SplitPaneLayout.Constants.gap
    public var minimumPaneLength: CGFloat = SplitPaneLayout.Constants.minimumPaneLength
    /// The pane whose page is in full screen, or nil: it takes the whole area, as in a row (#1111).
    public var fullscreenPane: UUID?

    public init(ids: [UUID], orientation: SplitOrientation, containerSize: CGSize, factors: SplitGridFactors = .init()) {
        self.ids = ids
        self.orientation = orientation
        self.containerSize = containerSize
        self.factors = factors
    }

    /// Where pane `i` sits: its line and its first slot in that line.
    private func place(_ i: Int) -> (line: Int, slot: Int) {
        let perLine = Self.shape(panes: ids.count).perLine
        return (i / perLine, i % perLine)
    }

    /// The lines run down the window when the panes fill rows, across it when they fill columns.
    private var lineAxis: SplitOrientation { orientation == .horizontal ? .vertical : .horizontal }
    private var slotAxis: SplitOrientation { orientation }

    /// Stand-in ids for one axis's lines or slots, so each axis is a one-row `SplitPaneLayout`.
    private static func axisIDs(_ count: Int, salt: UInt8) -> [UUID] {
        (0..<count).map { i in UUID(uuid: (salt, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(i >> 8 & 0xff), UInt8(i & 0xff))) }
    }

    /// Stored shares for `count` entries, or nil (equal) when they don't fit.
    private static func shares(_ stored: [Double], count: Int) -> [CGFloat]? {
        guard stored.count == count, stored.allSatisfy({ $0.isFinite && $0 >= 0 }), stored.reduce(0, +) > 0 else { return nil }
        return stored.map { CGFloat($0) }
    }

    private func axisLayout(_ axis: SplitOrientation) -> SplitPaneLayout {
        let s = Self.shape(panes: ids.count)
        let count = axis == lineAxis ? s.lines : s.perLine
        // Physical columns are the horizontal axis, rows the vertical one.
        let stored = axis == .horizontal ? factors.columns : factors.rows
        let shares = Self.shares(stored, count: count) ?? Array(repeating: 1 / CGFloat(max(1, count)), count: count)
        let axisIDs = Self.axisIDs(count, salt: axis == lineAxis ? 1 : 2)
        var layout = SplitPaneLayout(panes: zip(axisIDs, shares).map { SplitPaneLayout.Pane(id: $0, factor: $1) },
                                     orientation: axis, containerSize: containerSize)
        layout.backingScaleFactor = backingScaleFactor
        layout.gap = gap
        layout.minimumPaneLength = minimumPaneLength
        return layout
    }

    public func compute() -> SplitPaneLayout.Result {
        var result = SplitPaneLayout.Result()
        let n = ids.count
        guard n > 0 else { return result }
        let s = Self.shape(panes: n)
        let lastCount = n - (s.lines - 1) * s.perLine
        let lineLayout = axisLayout(lineAxis), slotLayout = axisLayout(slotAxis)
        let lines = lineLayout.compute(), slots = slotLayout.compute()
        let lineFrames = lineLayout.panes.map { lines.frames[$0.id] ?? .zero }
        let slotFrames = slotLayout.panes.map { slots.frames[$0.id] ?? .zero }
        let linesDown = lineAxis == .vertical

        // One rect from a line's extent and a run of slots' extent.
        func rect(line: CGRect, from first: CGRect, to last: CGRect) -> CGRect {
            linesDown ? CGRect(x: first.minX, y: line.minY, width: last.maxX - first.minX, height: line.height)
                      : CGRect(x: line.minX, y: last.minY, width: line.width, height: first.maxY - last.minY)
        }

        for (i, id) in ids.enumerated() {
            let p = place(i)
            // The last pane takes what its line leaves.
            let lastSlot = i == n - 1 ? s.perLine - 1 : p.slot
            result.frames[id] = rect(line: lineFrames[p.line], from: slotFrames[p.slot], to: slotFrames[lastSlot])
        }
        // Between lines: across the whole area.
        for (k, g) in lines.gaps.enumerated() {
            result.gaps.append(g)
            result.dividers.append(.init(axis: lineAxis, index: k))
        }
        // Between slots: along the lines that have a pane on both sides, every line but a short last one.
        for (k, g) in slots.gaps.enumerated() {
            let through = k + 1 < lastCount ? s.lines - 1 : s.lines - 2
            guard through >= 0 else { continue }
            let first = lineFrames[0], last = lineFrames[through]
            result.gaps.append(linesDown ? CGRect(x: g.minX, y: last.minY, width: g.width, height: first.maxY - last.minY)
                                         : CGRect(x: first.minX, y: g.minY, width: last.maxX - first.minX, height: g.height))
            result.dividers.append(.init(axis: slotAxis, index: k))
        }
        if let full = fullscreenPane, result.frames[full] != nil {
            result.hidden = Set(ids).subtracting([full])
            result.frames[full] = CGRect(origin: .zero, size: containerSize)
            result.gaps = []
            result.dividers = []
        }
        return result
    }

    /// The sizes after `divider` moved `delta` points from these factors, each axis with Arc's
    /// minimum and centre snap. The other axis keeps its stored shares.
    public func dragging(_ divider: SplitPaneLayout.Divider, by delta: CGFloat?) -> SplitGridFactors {
        draggingSnap(divider, by: delta).factors
    }

    /// `dragging`, and whether the divider snapped its two sides equal (`SplitSnapTick`).
    public func draggingSnap(_ divider: SplitPaneLayout.Divider, by delta: CGFloat?) -> (factors: SplitGridFactors, snapped: Bool) {
        let layout = axisLayout(divider.axis)
        let moved = layout.dragging(dividerAfter: divider.index, by: delta)
        let shares = layout.panes.map { Double(moved.factors[$0.id] ?? $0.factor) }
        var out = factors
        let s = Self.size(panes: ids.count, orientation: orientation)
        // Keep the other axis's shares only when they still fit it.
        if out.columns.count != s.columns { out.columns = [] }
        if out.rows.count != s.rows { out.rows = [] }
        if divider.axis == .horizontal { out.columns = shares } else { out.rows = shares }
        return (out, moved.snapped)
    }
}
