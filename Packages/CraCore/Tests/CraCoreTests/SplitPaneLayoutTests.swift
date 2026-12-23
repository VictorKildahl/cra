import CoreGraphics
import CraCore
import Foundation
import Testing

/// Split pane layout and Arc's View ▸ Expand Current Split, measured on Arc 1.172.2 (11 Nov 2026) in a
/// window 1728 pt wide with the sidebar hidden: the panes share a 1708 pt content area, 10 pt apart.
struct SplitPaneLayoutTests {
    let a = UUID(), b = UUID(), c = UUID()

    func lengths(_ ids: [UUID], factors: [UUID: CGFloat], width: CGFloat = 1708, orientation: SplitOrientation = .horizontal) -> [CGFloat] {
        let size = orientation == .horizontal ? CGSize(width: width, height: 1032) : CGSize(width: 1708, height: width)
        let layout = SplitPaneLayout(panes: ids.map { .init(id: $0, factor: factors[$0] ?? 0) }, orientation: orientation, containerSize: size)
        let frames = layout.compute().frames
        return ids.map { orientation == .horizontal ? frames[$0]!.width : frames[$0]!.height }
    }

    @Test func equalPanesShareTheContent() {
        // Arc: two 849 pt panes.
        #expect(lengths([a, b], factors: [a: 0.5, b: 0.5]) == [849, 849])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1668"))
    func stackedPanesShareAnOddHeightInWholePoints() {
        // A page given half a point of height at 2x drew a point higher after each window resize, while its
        // clicks stayed where they were (#1668, found and measured by JYDAG). Stacked rows end on whole points.
        let panes = [a, b].map { SplitPaneLayout.Pane(id: $0, factor: 0.5) }
        let size = CGSize(width: 829, height: 829)
        let rows = SplitPaneLayout(panes: panes, orientation: .vertical, containerSize: size).compute()
        #expect(rows.frames[a] == CGRect(x: 0, y: 419, width: 829, height: 410))
        #expect(rows.gaps == [CGRect(x: 0, y: 409, width: 829, height: 10)])
        #expect(rows.frames[b] == CGRect(x: 0, y: 0, width: 829, height: 409))

        // Side by side keeps its pixel alignment: a page's width isn't what drifts.
        let columns = SplitPaneLayout(panes: panes, orientation: .horizontal, containerSize: size).compute()
        #expect(columns.frames[a]?.width == 409.5)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1668"))
    func everyStackedRowIsWholePointsWhateverTheHeightOrDivider() {
        // Window heights a point apart and divider positions anywhere, with two and three rows.
        for ids in [[a, b], [a, b, c]] {
            for height in stride(from: CGFloat(700), through: 760, by: 1) {
                for first in stride(from: CGFloat(0.2), through: 0.6, by: 0.037) {
                    var factors: [UUID: CGFloat] = [:]
                    for (i, id) in ids.enumerated() { factors[id] = i == 0 ? first : (1 - first) / CGFloat(ids.count - 1) }
                    let layout = SplitPaneLayout(panes: ids.map { .init(id: $0, factor: factors[$0]!) }, orientation: .vertical,
                                                 containerSize: CGSize(width: 900, height: height))
                    let result = layout.compute()
                    let rects: [CGRect] = ids.map { result.frames[$0]! } + result.gaps
                    for rect in rects {
                        let whole: Bool = rect.minY == rect.minY.rounded() && rect.height == rect.height.rounded()
                        #expect(whole, "\(ids.count) rows, height \(height), first \(first): \(rect)")
                    }
                    let filled: CGFloat = rects.reduce(0) { $0 + $1.height }
                    #expect(filled == height)
                }
            }
        }
    }

    @Test func expandGivesTheOtherPanesTheMinimumAndTheFocusedOneTheRest() {
        // Arc: the focused right pane 1478 pt, the left one 220 pt.
        let f = SplitPaneLayout.expanding(b, in: [a, b])
        #expect(f == [a: 0, b: 1])
        #expect(lengths([a, b], factors: f) == [220, 1478])
        // Three panes: 220 + 1248 + 220, whichever is focused.
        #expect(lengths([a, b, c], factors: SplitPaneLayout.expanding(b, in: [a, b, c])) == [220, 1248, 220])
        #expect(lengths([a, b, c], factors: SplitPaneLayout.expanding(c, in: [a, b, c])) == [220, 220, 1248])
    }

    @Test func expandingAgainChangesNothingAndAnotherPaneSwaps() {
        // Arc keeps one menu title and no toggle: a second Expand leaves the panes where they are.
        let once = SplitPaneLayout.expanding(b, in: [a, b])
        #expect(SplitPaneLayout.expanding(b, in: [a, b]) == once)
        // Expanding the small pane makes it the big one.
        #expect(lengths([a, b], factors: SplitPaneLayout.expanding(a, in: [a, b])) == [1478, 220])
    }

    @Test func anExpandedSplitKeepsTheMinimumWhenTheWindowNarrows() {
        // Arc at a 1200 pt window: the focused pane 950, the other still 220 (not its share of the width).
        #expect(lengths([a, b], factors: SplitPaneLayout.expanding(a, in: [a, b]), width: 1180) == [950, 220])
    }

    @Test func expandInAVerticalSplitCountsTheDividerBelowAPaneInItsMinimum() {
        // Arc, stacked in a 1064 pt high content area with the middle pane focused: 210 | 614 | 220.
        // A pane above a divider keeps 220 with it, the bottom pane 220 of its own.
        let three = SplitPaneLayout.expanding(b, in: [a, b, c])
        #expect(lengths([a, b, c], factors: three, width: 1064, orientation: .vertical) == [210, 614, 220])
        #expect(lengths([a, b], factors: SplitPaneLayout.expanding(a, in: [a, b]), width: 1064, orientation: .vertical) == [834, 220])
        #expect(lengths([a, b], factors: SplitPaneLayout.expanding(b, in: [a, b]), width: 1064, orientation: .vertical) == [210, 844])
    }

    @Test func storedFactorsOfAnExpandedSplitSurviveNormalizing() {
        // sidebar.json keeps 1 and 0, as Arc's itemWidthFactors do; the layout applies the minimum.
        let n = SplitPaneLayout.normalizedFactors(ids: [a, b, c], stored: [a: 0, b: 1, c: 0])
        #expect(n == [a: 0, b: 1, c: 0])
    }

    @Test func aDividerDragFromAnExpandedSplitStartsWhereThePanesAre() {
        // Dragging the divider 30 pt right from 220 | 1478 gives 250 | 1448, not a jump.
        let layout = SplitPaneLayout(panes: [.init(id: a, factor: 0), .init(id: b, factor: 1)], orientation: .horizontal,
                                     containerSize: CGSize(width: 1708, height: 1032))
        let dragged = layout.dragging(dividerAfter: 0, by: 30).factors
        #expect(lengths([a, b], factors: dragged) == [250, 1448])
        // Dragging it left stops at the minimum.
        let left = layout.dragging(dividerAfter: 0, by: -100).factors
        #expect(lengths([a, b], factors: left) == [220, 1478])
    }

    /// A double-click on a divider shares the room of the two panes beside it equally; Arc leaves the third where it is.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aDividersDoubleClickEvensOnlyItsTwoPanes() {
        let ids = [a, b, c]
        func evened(_ factors: [CGFloat], _ divider: Int, _ orientation: SplitOrientation = .horizontal) -> [CGFloat] {
            let size = orientation == .horizontal ? CGSize(width: 1020, height: 800) : CGSize(width: 800, height: 1020)
            let layout = SplitPaneLayout(panes: zip(ids, factors).map { .init(id: $0, factor: $1) }, orientation: orientation, containerSize: size)
            return lengths(ids, factors: layout.dragging(dividerAfter: divider, by: nil).factors, width: 1020, orientation: orientation)
        }
        #expect(evened([0.25, 0.45, 0.3], 0) == [350, 350, 300])
        #expect(evened([0.25, 0.45, 0.3], 1) == [250, 375, 375])
        #expect(evened([0.25, 0.45, 0.3], 0, .vertical) == [350, 350, 300])
        #expect(evened([0.25, 0.45, 0.3], 2) == [250, 450, 300], "no such divider")
        // From the sizes on screen: an expanded split stores 0 for the panes it shows at the minimum.
        #expect(evened([0, 1, 0], 0) == [390, 390, 220])
        // Stacked, 210 above a divider and 220 at the bottom are both the minimum: nothing to share, and the
        // top pane doesn't pay for it.
        #expect(evened([1, 0, 0], 1, .vertical) == [570, 210, 220])
    }

    @Test func aPaneWithNoRoomForTheMinimumGetsAnEqualShare() {
        // Four panes in 700 pt: each gets 167.5 pt, below Arc's 220 minimum.
        let ids = [a, b, c, UUID()]
        let f = SplitPaneLayout.expanding(a, in: ids)
        #expect(lengths(ids, factors: f, width: 700).allSatisfy { abs($0 - 167.5) <= 0.5 })
    }

    /// A page in a split that goes full screen (a video's full-screen button) takes the whole content area, as Chrome and
    /// Arc show only the page that asked; the other panes are kept out of sight with their frames and factors as they
    /// were, so the split comes back unchanged on exit (#1111: every pane stayed side by side in full screen).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1111"))
    func aPaneInFullScreenTakesTheWholeArea() {
        let ids = [UUID(), UUID(), UUID()]
        let size = CGSize(width: 1512, height: 982)
        for orientation in [SplitOrientation.horizontal, .vertical] {
            var layout = SplitPaneLayout(panes: ids.map { .init(id: $0, factor: 1 / 3) }, orientation: orientation, containerSize: size)
            let split = layout.compute()
            layout.fullscreenPane = ids[1]
            let full = layout.compute()
            #expect(full.frames[ids[1]] == CGRect(origin: .zero, size: size), "the page in full screen fills the area")
            #expect(full.hidden == [ids[0], ids[2]], "the other panes are out of sight")
            #expect(full.gaps.isEmpty, "no dividers")
            #expect(full.frames[ids[0]] == split.frames[ids[0]] && full.frames[ids[2]] == split.frames[ids[2]],
                    "the others keep their places for the way back")
            #expect(full.factors == split.factors, "the split's factors are untouched")
            layout.fullscreenPane = nil
            #expect(layout.compute() == split, "out of full screen, the split as it was")
            layout.fullscreenPane = UUID()
            #expect(layout.compute() == split, "a page in full screen that isn't a pane changes nothing")
        }
    }
}

/// A tab dragged over the page opens room for itself by sliding the panes aside, and gives it back the same way,
/// as Arc 1.177 does (#1828).
struct SplitDropSlotMotionTests {
    /// giladgd's 44 fps recording: nine frames, 0.2 s, each time the room opened or closed, easing out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1828"))
    func theRoomSlidesOverArcs200Milliseconds() {
        #expect(SplitPaneLayout.Constants.dropSlotDuration == 0.2)
        #expect(SplitPaneLayout.Constants.dropSlotCurve == [0, 0, 0.58, 1])
    }
}
