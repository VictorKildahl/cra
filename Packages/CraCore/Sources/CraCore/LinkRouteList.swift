import CoreGraphics
import Foundation

/// Dragging a route in the Air Traffic Control sheet: the first match wins, so the order is part of what a route does.
public enum LinkRouteList {
    /// The list with the route at `index`, counted in the list as it is afterwards and clamped to it. An unknown id
    /// leaves the list alone.
    public static func moved(_ routes: [LinkRoute], id: UUID, to index: Int) -> [LinkRoute] {
        guard let from = routes.firstIndex(where: { $0.id == id }) else { return routes }
        var routes = routes
        let route = routes.remove(at: from)
        routes.insert(route, at: min(max(index, 0), routes.count))
        return routes
    }

    /// Where a dragged row lands: rows have different heights and no spacing, the drag moved it by `translation` points,
    /// and it passes a neighbour once its centre passes the centre that neighbour has at rest.
    public static func dropIndex(from index: Int, translation: CGFloat, heights: [CGFloat]) -> Int {
        guard heights.indices.contains(index) else { return index }
        var centres: [CGFloat] = []
        var top: CGFloat = 0
        for height in heights {
            centres.append(top + height / 2)
            top += height
        }
        let dragged = centres[index] + translation
        let passedBelow = centres[(index + 1)...].prefix { dragged > $0 }.count
        let passedAbove = centres[..<index].reversed().prefix { dragged < $0 }.count
        return index + passedBelow - passedAbove
    }

    /// How far from its old place the row dropped at `to` rests: past the rows it passed.
    public static func offset(from: Int, to: Int, heights: [CGFloat]) -> CGFloat {
        guard heights.indices.contains(from), heights.indices.contains(to) else { return 0 }
        return to > from ? heights[(from + 1)...to].reduce(0, +) : -heights[to..<from].reduce(0, +)
    }

    /// How far the row at `index` makes room while the one at `from` is held over `to`.
    public static func shift(of index: Int, from: Int, to: Int, heights: [CGFloat]) -> CGFloat {
        guard heights.indices.contains(from) else { return 0 }
        if index > from, index <= to { return -heights[from] }
        if index < from, index >= to { return heights[from] }
        return 0
    }
}
