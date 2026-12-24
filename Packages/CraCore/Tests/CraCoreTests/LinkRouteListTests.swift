import CoreGraphics
import CraCore
import Foundation
import Testing

/// Dragging a route in the Air Traffic Control sheet (#258, #2529).
struct LinkRouteListTests {
    @Test(arguments: [
        (0, 2, "bcad"), (0, 3, "bcda"), (3, 0, "dabc"), (2, 1, "acbd"), (1, 1, "abcd"),
        (1, 99, "acdb"), (2, -5, "cabd"),
    ])
    func moves(from: Int, to: Int, order: String) {
        let routes = "abcd".map { LinkRoute(text: String($0)) }
        #expect(LinkRouteList.moved(routes, id: routes[from].id, to: to).map(\.text).joined() == order)
    }

    @Test func movingAnUnknownRouteChangesNothing() {
        let routes = [LinkRoute(text: "a"), LinkRoute(text: "b")]
        #expect(LinkRouteList.moved(routes, id: UUID(), to: 0) == routes)
        #expect(LinkRouteList.moved([], id: UUID(), to: 0).isEmpty)
    }

    /// Rows of 40, 100, 40 and 60 points: their centres are at 20, 90, 160 and 210.
    @Test(arguments: [
        (0, 0, 0),
        (0, 70, 0), (0, 71, 1), (0, 140, 1), (0, 141, 2), (0, 191, 3), (0, 5000, 3),
        (0, -500, 0),
        (1, 70, 1), (1, 71, 2), (1, -70, 1), (1, -71, 0),
        (2, -70, 2), (2, -71, 1), (2, -141, 0), (2, 51, 3),
        (3, -50, 3), (3, -51, 2), (3, -5000, 0), (3, 500, 3),
    ] as [(Int, CGFloat, Int)])
    func drops(from: Int, translation: CGFloat, at index: Int) {
        #expect(LinkRouteList.dropIndex(from: from, translation: translation, heights: [40, 100, 40, 60]) == index)
    }

    @Test func dropsWithoutThatRow() {
        #expect(LinkRouteList.dropIndex(from: 0, translation: 50, heights: []) == 0)
        #expect(LinkRouteList.dropIndex(from: 3, translation: -50, heights: [40]) == 3)
        #expect(LinkRouteList.dropIndex(from: 0, translation: 50, heights: [40]) == 0)
    }

    /// The row let go slides from under the pointer to exactly where the new order puts it.
    @Test(arguments: [(0, 0), (0, 1), (0, 3), (1, 0), (1, 2), (2, 0), (3, 1), (3, 0)])
    func restsWhereTheNewOrderPutsIt(from: Int, to: Int) {
        let heights: [CGFloat] = [40, 100, 40, 60]
        func top(_ i: Int, _ heights: [CGFloat]) -> CGFloat { heights[..<i].reduce(0, +) }
        var after = heights
        after.insert(after.remove(at: from), at: to)
        #expect(top(from, heights) + LinkRouteList.offset(from: from, to: to, heights: heights) == top(to, after))
    }

    @Test func noPlaceForARowThatIsGone() {
        #expect(LinkRouteList.offset(from: 2, to: 0, heights: [40]) == 0)
        #expect(LinkRouteList.offset(from: 0, to: 4, heights: [40]) == 0)
    }

    /// While a row is held over another place, the ones it passed make room for it, and only those.
    @Test(arguments: [
        (0, 2, [0, -40, -40, 0]), (3, 1, [0, 60, 60, 0]), (1, 1, [0, 0, 0, 0]), (2, 3, [0, 0, 0, -40]),
    ] as [(Int, Int, [CGFloat])])
    func passedRowsMakeRoom(from: Int, to: Int, shifts: [CGFloat]) {
        let heights: [CGFloat] = [40, 100, 40, 60]
        #expect(heights.indices.map { LinkRouteList.shift(of: $0, from: from, to: to, heights: heights) } == shifts)
    }

    @Test func noRoomForARowThatIsGone() {
        #expect(LinkRouteList.shift(of: 0, from: 3, to: 0, heights: [40]) == 0)
    }
}
