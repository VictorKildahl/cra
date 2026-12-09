import CoreGraphics
import Foundation

/// A split whose panes sit in stacks (`SplitData.stacks`): Links ▸ Split View ▸ "Stack panes in a split"
/// (not in Arc, whose splits are one row or one column; after a split Joyce sent from another browser on X,
/// 7 Dec 2026). The split keeps its orientation for its lines: side by side, each line is a column and the
/// panes in it are stacked top to bottom; flipped, each line is a row and its panes sit side by side. Two
/// panes stacked on the left and one beside them is `[[a, c], [b]]`.
public struct SplitStacks: Codable, Equatable, Sendable {
    /// The lines in order (left to right, or top to bottom when the split is flipped), each its panes in
    /// order. Panes are the split's children.
    public var lines: [[UUID]]
    /// Each line's share of the split; a list that doesn't match the lines counts as equal shares.
    public var lineFactors: [Double]
    /// Each pane's share of its line; a pane without one gets an equal share of what is left.
    public var paneFactors: [UUID: Double]

    public init(lines: [[UUID]], lineFactors: [Double] = [], paneFactors: [UUID: Double] = [:]) {
        self.lines = lines
        self.lineFactors = lineFactors
        self.paneFactors = paneFactors
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lines = try c.decode([[UUID]].self, forKey: .lines)
        lineFactors = (try? c.decodeIfPresent([Double].self, forKey: .lineFactors)) ?? []
        paneFactors = (try? c.decodeIfPresent([UUID: Double].self, forKey: .paneFactors)) ?? [:]
    }

    /// One line per pane, in order, each with the pane's share: a split as Arc shows it, before a pane is stacked.
    public static func lines(of ids: [UUID], widthFactors: [UUID: Double] = [:]) -> SplitStacks {
        let shares = SplitPaneLayout.normalizedFactors(ids: ids, stored: widthFactors)
        return SplitStacks(lines: ids.map { [$0] }, lineFactors: ids.map { Double(shares[$0] ?? 0) })
    }

    /// Whether any line holds more than one pane; otherwise the split is Arc's row or column.
    public var isStacked: Bool { lines.contains { $0.count > 1 } }

    /// The panes in reading order: down the first line, then the next.
    public var order: [UUID] { lines.flatMap { $0 } }

    /// Whether a split of `ids` with these stacks shows them, with the setting `enabled`.
    public static func applies(_ stacks: SplitStacks?, ids: [UUID], enabled: Bool) -> Bool {
        enabled && stacks?.pruned(to: ids).isStacked == true
    }

    /// The stacks for the split's panes `ids` now: a pane that left goes from its line (a line left empty
    /// goes with its share), and a pane no line lists, added some other way, gets a line of its own at the end.
    public func pruned(to ids: [UUID]) -> SplitStacks {
        let present = Set(ids)
        var seen = Set<UUID>()
        var out = SplitStacks(lines: [], paneFactors: paneFactors.filter { present.contains($0.key) })
        let sharesFit = lineFactors.count == lines.count
        var shares: [Double] = []
        for (i, line) in lines.enumerated() {
            let kept = line.filter { present.contains($0) && seen.insert($0).inserted }
            guard !kept.isEmpty else { continue }
            out.lines.append(kept)
            if sharesFit { shares.append(lineFactors[i]) }
        }
        let missing = ids.filter { !seen.contains($0) }
        if sharesFit, !missing.isEmpty, !shares.isEmpty {
            // New lines take an even share; the others keep their proportions in what is left.
            let n = Double(shares.count + missing.count), sum = shares.reduce(0, +)
            shares = shares.map { sum > 0 ? $0 / sum * Double(shares.count) / n : 1 / n } + missing.map { _ in 1 / n }
        }
        for id in missing { out.lines.append([id]) }
        out.lineFactors = sharesFit ? shares : []
        return out
    }

    /// The line `id` is in.
    public func line(of id: UUID) -> Int? { lines.firstIndex { $0.contains(id) } }

    /// The line that starts at pane `index` in reading order (`order`); past the last pane, the end.
    public func line(startingAt index: Int) -> Int {
        var start = 0
        for (i, line) in lines.enumerated() {
            if index <= start { return i }
            start += line.count
        }
        return lines.count
    }

    /// The first pane of `line` in reading order, and the one after its last.
    public func bounds(ofLine line: Int) -> Range<Int> {
        let start = lines.prefix(line).reduce(0) { $0 + $1.count }
        return start..<(start + (lines.indices.contains(line) ? lines[line].count : 0))
    }

    /// `id` stacked with `target` in its line, before it (above, or to its left when flipped) or after it.
    /// The two share what `target` had; the line's other panes keep theirs.
    public func stacking(_ id: UUID, with target: UUID, after: Bool) -> SplitStacks {
        var out = self
        if let l = out.line(of: id) {
            out.lines[l].removeAll { $0 == id }
            if out.lines[l].isEmpty {
                out.lines.remove(at: l)
                if out.lineFactors.count == out.lines.count + 1 { out.lineFactors.remove(at: l) } else { out.lineFactors = [] }
            }
        }
        out.paneFactors[id] = nil
        guard let l = out.line(of: target), let i = out.lines[l].firstIndex(of: target) else { return self }
        let line = out.lines[l]
        let shares = SplitPaneLayout.normalizedFactors(ids: line, stored: out.paneFactors)
        for p in line { out.paneFactors[p] = Double(shares[p] ?? 0) }
        let half = Double(shares[target] ?? 0) / 2
        out.paneFactors[target] = half
        out.paneFactors[id] = half
        out.lines[l].insert(id, at: after ? i + 1 : i)
        return out
    }

    /// `id` in a line of its own at `line`: it takes an even share, and the others keep their proportions.
    public func insertingLine(_ id: UUID, at line: Int) -> SplitStacks {
        var out = self
        let at = min(max(0, line), out.lines.count)
        if out.lineFactors.count == out.lines.count {
            let n = Double(out.lines.count + 1), sum = out.lineFactors.reduce(0, +)
            out.lineFactors = out.lineFactors.map { sum > 0 ? $0 / sum * (n - 1) / n : 1 / n }
            out.lineFactors.insert(1 / n, at: at)
        } else {
            out.lineFactors = []
        }
        out.lines.insert([id], at: at)
        return out
    }

    /// `new` in `old`'s place, with its share.
    public func replacing(_ old: UUID, with new: UUID) -> SplitStacks {
        var out = self
        guard let l = out.line(of: old), let i = out.lines[l].firstIndex(of: old) else { return self }
        out.lines[l][i] = new
        out.paneFactors[new] = out.paneFactors.removeValue(forKey: old)
        return out
    }
}

/// Lays out a stacked split: the lines along the split's orientation, then each line's panes across it.
/// Each is an Arc `SplitPaneLayout` of its own, so a line or a stacked pane keeps Arc's gap, minimum and
/// divider snap, as the grid's rows do (`SplitGridLayout`).
public struct SplitStackLayout {
    public var stacks: SplitStacks
    public var orientation: SplitOrientation
    public var containerSize: CGSize
    public var backingScaleFactor: CGFloat = 2
    public var gap: CGFloat = SplitPaneLayout.Constants.gap
    public var minimumPaneLength: CGFloat = SplitPaneLayout.Constants.minimumPaneLength
    /// The pane whose page is in full screen, or nil: it takes the whole area, as in a row (#1111).
    public var fullscreenPane: UUID?

    /// The panes `ids` (the split's children) in `stacks`, pruned to them.
    public init(ids: [UUID], stacks: SplitStacks, orientation: SplitOrientation, containerSize: CGSize) {
        self.stacks = stacks.pruned(to: ids)
        self.orientation = orientation
        self.containerSize = containerSize
    }

    private var crossAxis: SplitOrientation { orientation == .horizontal ? .vertical : .horizontal }

    /// Stand-in ids for the lines, so the lines are a one-row `SplitPaneLayout`.
    private static func lineIDs(_ count: Int) -> [UUID] {
        (0..<count).map { i in UUID(uuid: (3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(i >> 8 & 0xff), UInt8(i & 0xff))) }
    }

    private func configured(_ layout: SplitPaneLayout) -> SplitPaneLayout {
        var layout = layout
        layout.backingScaleFactor = backingScaleFactor
        layout.gap = gap
        layout.minimumPaneLength = minimumPaneLength
        return layout
    }

    private func lineLayout() -> SplitPaneLayout {
        let n = stacks.lines.count
        let stored = stacks.lineFactors
        let fits = stored.count == n && stored.allSatisfy({ $0.isFinite && $0 >= 0 }) && stored.reduce(0, +) > 0
        let shares = fits ? stored.map { CGFloat($0) } : Array(repeating: 1 / CGFloat(max(1, n)), count: n)
        let panes = zip(Self.lineIDs(n), shares).map { SplitPaneLayout.Pane(id: $0, factor: $1) }
        return configured(SplitPaneLayout(panes: panes, orientation: orientation, containerSize: containerSize))
    }

    private func innerLayout(_ line: Int, size: CGSize) -> SplitPaneLayout {
        let ids = stacks.lines[line]
        let shares = SplitPaneLayout.normalizedFactors(ids: ids, stored: stacks.paneFactors)
        let panes = ids.map { SplitPaneLayout.Pane(id: $0, factor: shares[$0] ?? 0) }
        return configured(SplitPaneLayout(panes: panes, orientation: crossAxis, containerSize: size))
    }

    private func lineFrames() -> [CGRect] {
        let layout = lineLayout()
        let result = layout.compute()
        return layout.panes.map { result.frames[$0.id] ?? .zero }
    }

    public func compute() -> SplitPaneLayout.Result {
        var result = SplitPaneLayout.Result()
        guard !stacks.lines.isEmpty else { return result }
        let lines = lineLayout().compute()
        let frames = lineFrames()
        for (k, g) in lines.gaps.enumerated() {
            result.gaps.append(g)
            result.dividers.append(.init(axis: orientation, index: k))
        }
        for (l, f) in frames.enumerated() {
            let inner = innerLayout(l, size: f.size).compute()
            for (id, r) in inner.frames { result.frames[id] = r.offsetBy(dx: f.minX, dy: f.minY) }
            for (id, share) in inner.factors { result.factors[id] = share }
            for (k, g) in inner.gaps.enumerated() {
                result.gaps.append(g.offsetBy(dx: f.minX, dy: f.minY))
                result.dividers.append(.init(axis: crossAxis, index: k, line: l))
            }
        }
        if let full = fullscreenPane, result.frames[full] != nil {
            result.hidden = Set(stacks.order).subtracting([full])
            result.frames[full] = CGRect(origin: .zero, size: containerSize)
            result.gaps = []
            result.dividers = []
        }
        return result
    }

    /// The stacks after `divider` moved `delta` points, with Arc's minimum and centre snap: a divider
    /// between lines changes the lines' shares, one in a line that line's panes'.
    public func dragging(_ divider: SplitPaneLayout.Divider, by delta: CGFloat) -> SplitStacks {
        draggingSnap(divider, by: delta).stacks
    }

    /// `dragging`, and whether the divider snapped its two sides equal (`SplitSnapTick`).
    public func draggingSnap(_ divider: SplitPaneLayout.Divider, by delta: CGFloat) -> (stacks: SplitStacks, snapped: Bool) {
        var out = stacks
        if let l = divider.line {
            let frames = lineFrames()
            guard frames.indices.contains(l) else { return (out, false) }
            let layout = innerLayout(l, size: frames[l].size)
            let moved = layout.dragging(dividerAfter: divider.index, by: delta)
            for p in layout.panes { out.paneFactors[p.id] = Double(moved.factors[p.id] ?? p.factor) }
            return (out, moved.snapped)
        }
        let layout = lineLayout()
        let moved = layout.dragging(dividerAfter: divider.index, by: delta)
        out.lineFactors = layout.panes.map { Double(moved.factors[$0.id] ?? $0.factor) }
        return (out, moved.snapped)
    }

    /// Equal shares everywhere (a divider's double-click).
    public static func evened(_ stacks: SplitStacks) -> SplitStacks {
        SplitStacks(lines: stacks.lines)
    }
}
