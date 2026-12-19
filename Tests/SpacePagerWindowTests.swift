import CoreGraphics
import Foundation

@main
enum SpacePagerWindowTests {
    private static var checks = 0

    static func main() {
        lazyLifecycleNeverShowsBlankColumnOnJumpOrSwipe()
        immediateNeighborsStaySyncedAtRestWhileBeyondDefer()
        nonStaleMountedColumnSkipsRelayoutDuringSwipe()
        print("space-pager-window-tests: \(checks) checks passed")
    }

    /// Mirrors SpacePagerView.materializeColumns + SpaceListView deferral to verify no visible
    /// column is ever unmounted, stale, or unlaid-out during jumps or fast swipes.
    private struct SimulatedColumn {
        var pagerVisible = true
        var synced = true
        var stale = false
        var width: CGFloat = 0
        var layoutCount = 0

        var isReady: Bool { synced && !stale && width > 0 }
    }

    private final class SimulatedPager {
        let count: Int
        let width: CGFloat = 240
        var columns: [Int: SimulatedColumn] = [:]

        init(count: Int) {
            self.count = count
            materialize(index: 0, origin: 0, moving: false)
        }

        func materialize(index: Int, origin: CGFloat, moving: Bool) {
            let needed = SpacePagerWindow.materializedRange(count: count, index: index, origin: origin)
            let visible = SpacePagerWindow.visiblePages(count: count, index: index, origin: origin, moving: moving)
            for i in 0..<count {
                let fresh: Bool
                if columns[i] == nil {
                    guard needed.contains(i) else { continue }
                    columns[i] = SimulatedColumn()
                    fresh = true
                } else {
                    fresh = false
                }
                let isVisible = visible.contains(i)
                columns[i]!.pagerVisible = isVisible
                var caughtUp = false
                if isVisible && columns[i]!.stale {
                    columns[i]!.stale = false
                    columns[i]!.synced = true
                    caughtUp = true
                }
                let resized = columns[i]!.width != width
                if resized { columns[i]!.width = width }
                if fresh || caughtUp || (resized && isVisible) {
                    columns[i]!.layoutCount += 1
                }
            }
        }

        func mutateOffscreen(_ indices: ClosedRange<Int>) {
            for i in indices where columns[i] != nil && !columns[i]!.pagerVisible {
                columns[i]!.stale = true
            }
        }

        func finishSettle(at index: Int) {
            let visible = SpacePagerWindow.visiblePages(count: count, index: index, origin: CGFloat(index), moving: false)
            for i in 0..<count where columns[i] != nil {
                let isVisible = visible.contains(i)
                columns[i]!.pagerVisible = isVisible
                if isVisible && columns[i]!.stale {
                    columns[i]!.stale = false
                    columns[i]!.synced = true
                    columns[i]!.layoutCount += 1
                }
            }
        }

        func assertReady(fromPage: CGFloat, toIndex: Int, _ label: String) {
            guard let crossed = SpacePagerWindow.crossedRange(count: count, fromPage: fromPage, toIndex: toIndex) else {
                expect(false, "\(label): expected crossed range")
                return
            }
            for i in crossed {
                guard let c = columns[i] else {
                    expect(false, "\(label): column \(i) is unmounted (blank)")
                    return
                }
                expect(c.isReady, "\(label): column \(i) is not ready (stale=\(c.stale) synced=\(c.synced) width=\(c.width))")
            }
        }
    }

    private static func immediateNeighborsStaySyncedAtRestWhileBeyondDefer() {
        let pager = SimulatedPager(count: 8)
        expect(pager.columns.count == 3, "only 3 of 8 spaces mounted at launch")
        expect(pager.columns[0]!.pagerVisible && pager.columns[1]!.pagerVisible,
               "focused space 0 and immediate neighbor 1 stay visible at rest")
        expect(!pager.columns[2]!.pagerVisible, "space 2 defers rebuilds while resting on space 0")

        pager.mutateOffscreen(0...2)
        expect(!pager.columns[0]!.stale && !pager.columns[1]!.stale,
               "focused space and immediate neighbor do not go stale")
        expect(pager.columns[2]!.stale, "space beyond immediate neighbor goes stale")

        let neighborLayouts = pager.columns[1]!.layoutCount
        pager.materialize(index: 0, origin: 0.25, moving: true)
        expect(pager.columns[1]!.layoutCount == neighborLayouts,
               "first swipe into immediate neighbor does not re-layout")

        pager.materialize(index: 3, origin: 0, moving: true)
        pager.finishSettle(at: 3)
        expect(pager.columns[2]!.pagerVisible && pager.columns[3]!.pagerVisible && pager.columns[4]!.pagerVisible,
               "middle space keeps both immediate neighbors visible after settle")
        expect(!pager.columns[0]!.pagerVisible && !pager.columns[1]!.pagerVisible,
               "columns beyond immediate neighbors defer after settle")
    }

    private static func lazyLifecycleNeverShowsBlankColumnOnJumpOrSwipe() {
        let pager = SimulatedPager(count: 5)
        expect(pager.columns.count == 3, "only 3 of 5 spaces mounted at launch")
        pager.assertReady(fromPage: 0, toIndex: 0, "launch")

        // Changes while offscreen mark space 2 stale while keeping immediate neighbor 1 synced.
        pager.mutateOffscreen(1...2)
        expect(!pager.columns[1]!.stale && pager.columns[2]!.stale,
               "neighbor stays synced while space beyond defers rebuilds")

        // Jump 0 -> 4 (across 4 spaces): mounts 3 and 4, catches up 2, lays out every one.
        pager.materialize(index: 4, origin: 0, moving: true)
        expect(pager.columns.count == 5, "jump 0->4 mounts all 5 spaces")
        pager.assertReady(fromPage: 0, toIndex: 4, "jump 0->4 start")
        for frame: CGFloat in [0.0, 0.7, 1.5, 2.4, 3.2, 4.0] {
            pager.assertReady(fromPage: frame, toIndex: 4, "jump 0->4 frame \(frame)")
        }
        pager.finishSettle(at: 4)
        expect(pager.columns[3]!.pagerVisible && pager.columns[4]!.pagerVisible
               && !pager.columns[0]!.pagerVisible && !pager.columns[2]!.pagerVisible,
               "landing column and immediate neighbor stay visible after settle")

        // Mutate all offscreen columns while on 4, then jump back 4 -> 0.
        pager.mutateOffscreen(0...3)
        pager.materialize(index: 0, origin: 4, moving: true)
        for frame: CGFloat in [4.0, 3.1, 2.0, 1.2, 0.3, 0.0] {
            pager.assertReady(fromPage: frame, toIndex: 0, "jump 4->0 frame \(frame)")
        }
        pager.finishSettle(at: 0)

        // Fresh 6-space pager: fast swipe across all 6 spaces with abrupt jumps and mid-swipe reversal.
        let swipePager = SimulatedPager(count: 6)
        expect(swipePager.columns.count == 3, "6-space pager mounts 3 initially")
        swipePager.mutateOffscreen(1...2)
        for target: CGFloat in [0.6, 2.7, 4.8, 5.0, 3.1, 1.4, 0.0] {
            swipePager.materialize(index: 0, origin: target, moving: target != 0)
            swipePager.assertReady(fromPage: target, toIndex: 0, "swipe \(target)")
        }
        swipePager.finishSettle(at: 0)
        expect(swipePager.columns.count == 6, "full swipe mounted all 6 spaces")
    }

    private static func nonStaleMountedColumnSkipsRelayoutDuringSwipe() {
        let pager = SimulatedPager(count: 5)
        let initialLayouts = pager.columns.mapValues(\.layoutCount)
        pager.materialize(index: 0, origin: 0.5, moving: true)
        pager.materialize(index: 0, origin: 1.0, moving: true)
        pager.materialize(index: 0, origin: 1.5, moving: true)
        for i in 0...2 {
            expect(pager.columns[i]!.layoutCount == initialLayouts[i],
                   "non-stale column \(i) is not laid out again during swipe")
        }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
