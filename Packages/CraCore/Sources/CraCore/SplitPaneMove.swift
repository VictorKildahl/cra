import CoreGraphics
import Foundation

/// A split's pane dragged by its bar: where it would land, and the split it would make there. While the drag runs the
/// window shows that split with an empty place for the pane; letting go keeps it (Cra's own, after the room a tab
/// dragged from the sidebar opens, `SplitDropProposal`).
///
/// Everything is decided from where the panes were when the drag began, not from the preview on screen: the panes make
/// room as the pointer moves, and a decision read off them would chase its own result.
public struct SplitPaneMove: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// Back where it was.
        case home
        /// The place this pane had: in one row or column the panes between move up by one, in stacks or a grid the two
        /// trade. The places keep their sizes.
        case place(UUID)
        /// Stacked with this pane, above it (or to its left in a flipped split) or after it.
        case stack(UUID, after: Bool)
        /// A line of its own beside this pane's line, in a split that has stacks.
        case line(UUID, after: Bool)
        /// Two panes turned the other way, the dragged one first (on top, or left) or last.
        case flip(first: Bool)
    }

    /// The side of a pane (or of the two-pane split) the pointer is near: along the split, or across it.
    enum Side: Equatable, Sendable { case before, after, crossBefore, crossAfter }

    /// How far in from a pane's top and bottom it stacks, and from its sides it opens a line, as for a tab dragged from
    /// the sidebar; once offered, a place is kept a little further in than it was found, so an edge doesn't flutter.
    static let crossShare = SplitDropProposal.paneStackShare, crossKept: CGFloat = 0.4
    static let alongShare = SplitDropProposal.paneEdgeShare, alongKept: CGFloat = 0.3
    /// This far outside the panes still counts as at their edge; past it the pane goes back.
    public static let outset: CGFloat = 20

    public let pane: UUID
    public let children: [UUID]
    public private(set) var target = Target.home
    private let frames: [UUID: CGRect]
    private let area: CGRect
    private let orientation: SplitOrientation
    /// The stacks the split shows; nil for a row, a column or a grid.
    private let stacks: SplitStacks?
    private let widthFactors: [UUID: Double]
    private let stacking: Bool
    private let grid: Bool
    /// The side the pointer was near as the drag began. A pane's bar is its top edge, so a drag along the bars would
    /// always stack: that side counts only once the pointer has been away from it.
    private var held: Side?
    /// That side of the pane itself: back there it is where it was picked up, so home, wherever the drag has been.
    private var pickedUp: Side?

    /// - `frames`, `area`: the panes and the room they share, y up, as the drag begins at `start`.
    /// - `stacking`: Links ▸ "Stack panes in a split" is on. `grid`: the panes show as a grid.
    /// Nil when `pane` isn't one of two or more.
    public init?(pane: UUID, children: [UUID], data: SplitData, frames: [UUID: CGRect], area: CGRect, stacking: Bool, grid: Bool, start: CGPoint) {
        guard children.count > 1, children.contains(pane), children.allSatisfy({ frames[$0] != nil }) else { return nil }
        self.pane = pane
        self.children = children
        self.frames = frames
        self.area = area
        self.stacking = stacking
        self.grid = grid
        let shown = SplitStacks.applies(data.stacks, ids: children, enabled: stacking) ? data.stacks?.pruned(to: children) : nil
        if let shown, shown.lines.count == 1 {
            // One line holding every pane is a plain split the other way round.
            orientation = data.orientation == .horizontal ? .vertical : .horizontal
            widthFactors = shown.paneFactors
            stacks = nil
        } else {
            orientation = data.orientation
            widthFactors = data.widthFactors
            stacks = shown
        }
        held = side(at: start)?.side
        pickedUp = held
    }

    /// The pointer is at `point`. True when the pane would now land somewhere else than before.
    public mutating func move(to point: CGPoint) -> Bool {
        let old = target
        let found = side(at: point)
        if found?.side != held { held = nil }
        target = found.map { held == nil ? $0.target : .place($0.pane) } ?? place(at: point)
        if target == .place(pane) || (found?.pane == pane && found?.side == pickedUp) { target = .home }
        return target != old
    }

    private func place(at point: CGPoint) -> Target { paneNear(point).map(Target.place) ?? .home }

    private func paneNear(_ point: CGPoint) -> UUID? {
        guard area.insetBy(dx: -Self.outset, dy: -Self.outset).contains(point) else { return nil }
        func distance(_ r: CGRect) -> CGFloat {
            hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY))
        }
        return children.min { distance(frames[$0]!) < distance(frames[$1]!) }
    }

    /// The side near `point` and what landing there does; nil in a pane's middle, or where its sides do nothing.
    private func side(at point: CGPoint) -> (pane: UUID, side: Side, target: Target)? {
        guard let near = paneNear(point), !grid else { return nil }
        let horizontal = orientation == .horizontal
        func along(_ r: CGRect) -> CGFloat { horizontal ? (point.x - r.minX) / r.width : (r.maxY - point.y) / r.height }
        func across(_ r: CGRect) -> CGFloat { horizontal ? (r.maxY - point.y) / r.height : (point.x - r.minX) / r.width }
        if children.count == 2 {
            let t = across(area)
            if t < (target == .flip(first: true) ? Self.crossKept : Self.crossShare) { return (near, .crossBefore, .flip(first: true)) }
            if t > 1 - (target == .flip(first: false) ? Self.crossKept : Self.crossShare) { return (near, .crossAfter, .flip(first: false)) }
            return nil
        }
        guard stacking, let frame = frames[near] else { return nil }
        // A line of its own means something only where there are stacks: for the pane's own line, one it shares.
        if let stacks, near != pane || stacks.line(of: pane).map({ stacks.lines[$0].count > 1 }) == true {
            let t = along(frame)
            if t < (target == .line(near, after: false) ? Self.alongKept : Self.alongShare) { return (near, .before, .line(near, after: false)) }
            if t > 1 - (target == .line(near, after: true) ? Self.alongKept : Self.alongShare) { return (near, .after, .line(near, after: true)) }
        }
        let t = across(frame)
        // Its own top and bottom are sides too, so a drag along the bars has begun at one; landing there is staying put.
        if near == pane { return t < Self.crossShare ? (near, .crossBefore, .home) : t > 1 - Self.crossShare ? (near, .crossAfter, .home) : nil }
        if t < (target == .stack(near, after: false) ? Self.crossKept : Self.crossShare) { return (near, .crossBefore, .stack(near, after: false)) }
        if t > 1 - (target == .stack(near, after: true) ? Self.crossKept : Self.crossShare) { return (near, .crossAfter, .stack(near, after: true)) }
        return nil
    }

    /// The split as it would be with the pane let go now: its panes in order, and `data` with their places and sizes.
    /// Nil when nothing would change.
    public func result(from data: SplitData) -> (children: [UUID], data: SplitData)? {
        var out = data
        switch target {
        case .home:
            return nil
        case .place(let other):
            if stacks != nil || grid { return SplitPaneSwap.swapped(data, children: children, pane, other) }
            guard let from = children.firstIndex(of: pane), let to = children.firstIndex(of: other), from != to else { return nil }
            // One step at a time, as crossing the panes between would: each keeps its place's size.
            var order = children
            for i in stride(from: from, to: to, by: from < to ? 1 : -1) {
                guard let step = SplitPaneSwap.swapped(out, children: order, pane, order[i + (from < to ? 1 : -1)]) else { return nil }
                (order, out) = step
            }
            return (order, out)
        case .flip(let first):
            guard let other = children.first(where: { $0 != pane }) else { return nil }
            out.orientation = orientation == .horizontal ? .vertical : .horizontal
            out.widthFactors = [:]
            out.stacks = nil
            return (first ? [pane, other] : [other, pane], out)
        case .stack(let other, let after):
            return arranged(lines.stacking(pane, with: other, after: after), in: out)
        case .line(let other, let after):
            let rest = lines.pruned(to: children.filter { $0 != pane })
            // Beside its own line, that line is the one it leaves: the panes it was stacked with are still there.
            guard let l = other == pane ? lines.line(of: pane) : rest.line(of: other) else { return nil }
            return arranged(rest.insertingLine(pane, at: after ? l + 1 : l), in: out)
        }
    }

    /// What the empty place says while the pane is held there, in the words a tab dragged from the sidebar has
    /// (`SplitDropProposal.label`): where the pane ends up among the others. Nil when letting go changes nothing.
    public func label(from data: SplitData) -> String? {
        guard let result = result(from: data) else { return nil }
        let orientation = result.data.orientation
        if case .stack(_, let after) = target {
            return SplitDropProposal.label(for: .stack(.init(index: 0, after: after)), panes: result.children.count, orientation: orientation)
        }
        func label(at index: Int, of count: Int, _ orientation: SplitOrientation) -> String {
            SplitDropProposal.label(for: .insert(.init(index: index, orientation: orientation)), panes: count - 1, orientation: orientation)
        }
        // A grid's place is at two edges at once, or none.
        if grid { return label(at: 1, of: 3, orientation) }
        let stacked = SplitStacks.applies(result.data.stacks, ids: result.children, enabled: stacking) ? result.data.stacks?.lines : nil
        let lines = stacked ?? result.children.map { [$0] }
        guard let l = lines.firstIndex(where: { $0.contains(pane) }), let i = lines[l].firstIndex(of: pane) else { return nil }
        guard lines[l].count > 1 else { return label(at: l, of: lines.count, orientation) }
        return label(at: i, of: lines[l].count, orientation == .horizontal ? .vertical : .horizontal)
    }

    /// The split's lines, one per pane when it has no stacks.
    private var lines: SplitStacks { stacks ?? .lines(of: children, widthFactors: widthFactors) }

    private func arranged(_ new: SplitStacks, in data: SplitData) -> (children: [UUID], data: SplitData)? {
        guard new.lines != lines.lines else { return nil }
        var out = data
        out.orientation = orientation
        if new.isStacked {
            out.stacks = new
        } else {
            // Every pane has a line of its own again: a plain row or column.
            out.stacks = nil
            out.widthFactors = new.lineFactors.count == new.lines.count ? Dictionary(uniqueKeysWithValues: zip(new.order, new.lineFactors)) : [:]
        }
        return (new.order, out)
    }
}
