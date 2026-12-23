import CoreGraphics
@testable import CraCore
import Foundation
import Testing

/// Links ▸ Split View ▸ "Stack panes in a split" (not in Arc, off by default): a tab dropped on a split
/// pane's top or bottom edge stacks with it, so a split can hold two panes in one column beside a third
/// at full height (after a split Joyce sent on X, 7 Dec 2026).
struct SplitStackLayoutTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    let area = CGSize(width: 1200, height: 800)

    /// "x,y,wxh" per pane, y from the top.
    func frames(_ stacks: SplitStacks, _ ids: [UUID], _ orientation: SplitOrientation = .horizontal) -> [String] {
        let result = SplitStackLayout(ids: ids, stacks: stacks, orientation: orientation, containerSize: area).compute()
        return ids.map { id in
            let f = result.frames[id]!
            return "\(Int(f.minX)),\(Int(area.height - f.maxY)),\(Int(f.width))x\(Int(f.height))"
        }
    }

    /// Two panes stacked on the left, one at full height on the right, each half with Arc's 10 pt gap.
    @Test func twoStackedBesideOne() {
        let stacks = SplitStacks(lines: [[a, c], [b]])
        #expect(frames(stacks, [a, c, b]) == ["0,0,595x395", "0,405,595x395", "605,0,595x800"])
        // Flipped, the lines are rows: two side by side on top, one across the bottom.
        #expect(frames(stacks, [a, c, b], .vertical) == ["0,0,595x395", "605,0,595x395", "0,405,1200x395"])
    }

    /// One divider between the lines, across the area, and one between the stacked panes, inside their line.
    @Test func dividersNameTheirLine() {
        let r = SplitStackLayout(ids: [a, c, b], stacks: SplitStacks(lines: [[a, c], [b]]), orientation: .horizontal, containerSize: area).compute()
        #expect(r.dividers == [.init(axis: .horizontal, index: 0), .init(axis: .vertical, index: 0, line: 0)])
        #expect(r.gaps == [CGRect(x: 595, y: 0, width: 10, height: 800), CGRect(x: 0, y: 395, width: 595, height: 10)])
    }

    /// Dragging the line divider sizes the lines; dragging the one in a stack sizes that stack's panes only.
    @Test func dragsSizeLinesAndStacks() {
        let layout = SplitStackLayout(ids: [a, c, b], stacks: SplitStacks(lines: [[a, c], [b]]), orientation: .horizontal, containerSize: area)
        let wider = layout.dragging(.init(axis: .horizontal, index: 0), by: 100)
        #expect(wider.lineFactors.count == 2)
        #expect(abs(wider.lineFactors[0] - 695.0 / 1190) < 0.001)
        #expect(wider.paneFactors.isEmpty)
        let taller = layout.dragging(.init(axis: .vertical, index: 0, line: 0), by: 100)
        #expect(abs((taller.paneFactors[a] ?? 0) - 495.0 / 790) < 0.001)
        #expect(abs((taller.paneFactors[c] ?? 0) - 295.0 / 790) < 0.001)
        #expect(taller.paneFactors[b] == nil && taller.lineFactors.isEmpty)
        #expect(frames(taller, [a, c, b]) == ["0,0,595x495", "0,505,595x295", "605,0,595x800"])
        // A stack keeps Arc's 220 pt minimum.
        let squeezed = layout.dragging(.init(axis: .vertical, index: 0, line: 0), by: 1000)
        #expect(frames(squeezed, [a, c, b])[1] == "0,580,595x220")
    }

    /// A double-click on a divider between lines evens those two lines, one in a stack the two panes beside it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aDividersDoubleClickEvensOnlyItsTwoSides() {
        let e = UUID()
        let stacks = SplitStacks(lines: [[a], [b, c, d], [e]], lineFactors: [0.25, 0.45, 0.3], paneFactors: [b: 0.3, c: 0.4, d: 0.3])
        let layout = SplitStackLayout(ids: [a, b, c, d, e], stacks: stacks, orientation: .horizontal, containerSize: CGSize(width: 1200, height: 1020))
        func shares(_ v: [Double?]) -> [Double] { v.map { (($0 ?? -1) * 1000).rounded() / 1000 } }

        let lines = layout.dragging(.init(axis: .horizontal, index: 0), by: nil)
        #expect(lines.lines == stacks.lines)
        #expect(shares(lines.lineFactors) == [0.35, 0.35, 0.3])
        #expect(lines.paneFactors == stacks.paneFactors)

        let inner = layout.dragging(.init(axis: .vertical, index: 0, line: 1), by: nil)
        #expect(shares([b, c, d].map { inner.paneFactors[$0] }) == [0.35, 0.35, 0.3])
        #expect(inner.lineFactors == stacks.lineFactors)
        #expect(layout.dragging(.init(axis: .vertical, index: 0, line: 7), by: nil) == layout.stacks, "no such line")
    }

    /// A tab dropped on a pane's edge shares that pane's place: half each, the rest of the line keeps its sizes.
    @Test func stackingSplitsThePanesShare() {
        let flat = SplitStacks.lines(of: [a, b], widthFactors: [a: 0.7, b: 0.3])
        #expect(!flat.isStacked && flat.lines == [[a], [b]])
        #expect(flat.lineFactors.map { ($0 * 10).rounded() } == [7, 3])
        let below = flat.stacking(c, with: a, after: true)
        #expect(below.lines == [[a, c], [b]] && below.isStacked && below.order == [a, c, b])
        #expect(below.paneFactors == [a: 0.5, c: 0.5])
        #expect(below.lineFactors == flat.lineFactors, "the column keeps its width")
        let above = below.stacking(d, with: c, after: false)
        #expect(above.lines == [[a, d, c], [b]])
        #expect(above.paneFactors == [a: 0.5, d: 0.25, c: 0.25])
        // A pane already in the split moves to its new place.
        let moved = above.stacking(b, with: a, after: false)
        #expect(moved.lines == [[b, a, d, c]] && moved.lineFactors == [flat.lineFactors[0]])
    }

    /// A side of a stacked split opens a line of its own; replacing a pane keeps its place and share.
    @Test func linesAndReplacing() {
        let s = SplitStacks(lines: [[a, c], [b]], lineFactors: [0.5, 0.5], paneFactors: [a: 0.6, c: 0.4])
        let wide = s.insertingLine(d, at: 1)
        #expect(wide.lines == [[a, c], [d], [b]])
        #expect(wide.lineFactors.map { ($0 * 300).rounded() } == [100, 100, 100])
        #expect(s.insertingLine(d, at: 9).lines.last == [d])
        let swapped = s.replacing(c, with: d)
        #expect(swapped.lines == [[a, d], [b]] && swapped.paneFactors == [a: 0.6, d: 0.4])
        #expect(s.line(startingAt: 0) == 0 && s.line(startingAt: 2) == 1 && s.line(startingAt: 3) == 2)
        #expect(s.bounds(ofLine: 0) == 0..<2 && s.bounds(ofLine: 1) == 2..<3)
    }

    /// The split's panes decide: a closed pane leaves its stack (and an empty line goes with its share), a pane
    /// added some other way gets a line at the end. One pane per line is Arc's split again.
    @Test func prunedToTheSplitsPanes() {
        let s = SplitStacks(lines: [[a, c], [b]], lineFactors: [0.6, 0.4], paneFactors: [a: 0.5, c: 0.5])
        let closed = s.pruned(to: [a, b])
        #expect(closed.lines == [[a], [b]] && !closed.isStacked && closed.paneFactors == [a: 0.5])
        #expect(!SplitStacks.applies(s, ids: [a, b], enabled: true))
        let gone = s.pruned(to: [a, c])
        #expect(gone.lines == [[a, c]] && gone.lineFactors == [0.6])
        let added = s.pruned(to: [a, c, b, d])
        #expect(added.lines == [[a, c], [b], [d]])
        #expect(added.lineFactors.map { ($0 * 300).rounded() } == [120, 80, 100])
        #expect(SplitStacks(lines: [[a, a, c]]).pruned(to: [a, c]).lines == [[a, c]], "a pane shows once")
        #expect(SplitStacks.applies(s, ids: [a, b, c], enabled: true))
        #expect(!SplitStacks.applies(s, ids: [a, b, c], enabled: false), "off: Arc's row")
        #expect(!SplitStacks.applies(nil, ids: [a, b, c], enabled: true))
    }

    @Test func fullScreenPaneTakesTheArea() {
        var layout = SplitStackLayout(ids: [a, c, b], stacks: SplitStacks(lines: [[a, c], [b]]), orientation: .horizontal, containerSize: area)
        layout.fullscreenPane = c
        let r = layout.compute()
        #expect(r.frames[c] == CGRect(origin: .zero, size: area))
        #expect(r.hidden == [a, b] && r.gaps.isEmpty && r.dividers.isEmpty)
    }

    /// 0.1.68 saved the switch off for everyone who never touched it, by the old default: a file without the mark turns
    /// it on once, and one saved after that keeps what it says, so a switch turned off stays off.
    @Test func theSwitchTurnsOnOnceForSettingsSavedWhileItWasOffByDefault() throws {
        let decoder = ModelFixtureTests.decoder
        let saved0168 = try decoder.decode(AppSettings.self, from: Data(#"{"splitStacks": false}"#.utf8))
        #expect(saved0168.splitStacks && saved0168.splitStacksDefaultMigrated)
        let chosenOff = try decoder.decode(AppSettings.self, from: Data(#"{"splitStacks": false, "splitStacksDefaultMigrated": true}"#.utf8))
        #expect(!chosenOff.splitStacks)
        #expect(AppSettings().splitStacksDefaultMigrated)
        // Settings from another Mac never undo this Mac's mark.
        #expect(AppSettings().applyingSynced(chosenOff).splitStacksDefaultMigrated)
    }

    /// On by default (Victor, 8 Dec 2026); the stacks are kept with the split, a split from before (or from an older Cra)
    /// has none, and a broken `stacks` value doesn't lose the split.
    @Test func settingAndStacksAreSaved() throws {
        let decoder = ModelFixtureTests.decoder, encoder = ModelFixtureTests.encoder
        #expect(AppSettings().splitStacks)
        #expect(try decoder.decode(AppSettings.self, from: Data("{}".utf8)).splitStacks)
        var off = AppSettings()
        off.splitStacks = false
        #expect(try !decoder.decode(AppSettings.self, from: encoder.encode(off)).splitStacks)
        #expect(UsageStats.reportedSettings.contains("splitStacks"))
        #expect(UsageStats.unreportedSettings.contains("splitStacksDefaultMigrated"))

        #expect(try decoder.decode(SplitData.self, from: Data("{}".utf8)).stacks == nil)
        #expect(!String(decoding: try encoder.encode(SplitData()), as: UTF8.self).contains("stacks"), "nothing new in a split without them")
        var split = SplitData()
        split.stacks = SplitStacks(lines: [[a, c], [b]], lineFactors: [0.6, 0.4], paneFactors: [a: 0.3, c: 0.7])
        #expect(try decoder.decode(SplitData.self, from: encoder.encode(split)).stacks == split.stacks)
        let broken = try decoder.decode(SplitData.self, from: Data(#"{"orientation": "vertical", "stacks": 3}"#.utf8))
        #expect(broken.stacks == nil && broken.orientation == .vertical)
        let bare = try decoder.decode(SplitStacks.self, from: Data("{\"lines\": [[\"\(a.uuidString)\"]], \"lineFactors\": \"x\"}".utf8))
        #expect(bare.lines == [[a]] && bare.lineFactors.isEmpty && bare.paneFactors.isEmpty)
    }
}

/// Where a drop stacks a page with a pane, and where a stacked split's sides take one.
struct SplitStackDropTests {
    typealias T = SplitDropProposalTests
    let area = SplitDropProposalTests.area
    let a = SplitDropProposalTests.a, b = SplitDropProposalTests.b, c = SplitDropProposalTests.c, d = SplitDropProposalTests.d

    func propose(_ x: CGFloat, _ y: CGFloat, ids: [UUID], frames: [UUID: CGRect], orientation: SplitOrientation = .horizontal,
                 stacking: Bool = true, lines: [[UUID]]? = nil, link: Bool = false, limit: Int = SplitPaneLimit.arc) -> SplitDropProposal.Target? {
        SplitDropProposal.propose(at: CGPoint(x: x, y: y), ids: ids, frames: frames, orientation: orientation, area: area, region: nil,
                                  current: nil, sidebarSide: false, link: link, paneLimit: limit, stacking: stacking, lines: lines)
    }

    /// Side by side: a pane's bottom quarter stacks the page below it, its top quarter above; the middle still
    /// replaces it and its sides still open a pane beside it, as in Arc. Off, the top and bottom replace (Arc).
    @Test func topAndBottomStack() {
        let ids = [a, b], pair = T.pair
        #expect(propose(250, 40, ids: ids, frames: pair) == .stack(.init(index: 0, after: true)))
        #expect(propose(250, 560, ids: ids, frames: pair) == .stack(.init(index: 0, after: false)))
        #expect(propose(750, 40, ids: ids, frames: pair) == .stack(.init(index: 1, after: true)))
        #expect(propose(250, 300, ids: ids, frames: pair) == T.r(0))
        #expect(propose(30, 40, ids: ids, frames: pair) == T.h(0), "a corner is the side's")
        #expect(propose(250, 40, ids: ids, frames: pair, stacking: false) == T.r(0))
        #expect(propose(250, 40, ids: ids, frames: pair, limit: 2) == nil, "a full split takes no pane")
        // A link stacks only near the edge, as it splits only near one.
        #expect(propose(250, 100, ids: ids, frames: pair, link: true) == nil)
        #expect(propose(250, 30, ids: ids, frames: pair, link: true) == .stack(.init(index: 0, after: true)))
    }

    /// A stacked split (one column): a pane's sides stack beside it.
    @Test func stackedSplitStacksSideways() {
        #expect(propose(950, 450, ids: [a, b], frames: T.stacked, orientation: .vertical) == .stack(.init(index: 0, after: true)))
        #expect(propose(50, 150, ids: [a, b], frames: T.stacked, orientation: .vertical) == .stack(.init(index: 1, after: false)))
    }

    /// A lone page has no stack to join: its edges make a split, as in Arc.
    @Test func lonePageSplits() {
        #expect(propose(500, 20, ids: [a], frames: T.lone) == T.v(1))
    }

    /// In `[[a, c], [b]]` a side of a stacked pane opens a column beside the whole stack, and the gap
    /// between the stacked panes stacks the page between them.
    @Test func stackedLines() {
        let frames: [UUID: CGRect] = [a: CGRect(x: 0, y: 305, width: 495, height: 295), c: CGRect(x: 0, y: 0, width: 495, height: 295),
                                      b: CGRect(x: 505, y: 0, width: 495, height: 600)]
        let ids = [a, c, b], lines = [[a, c], [b]]
        #expect(propose(480, 100, ids: ids, frames: frames, lines: lines) == T.h(2), "right of c: after the left column")
        #expect(propose(20, 500, ids: ids, frames: frames, lines: lines) == T.h(0))
        #expect(propose(520, 300, ids: ids, frames: frames, lines: lines) == T.h(2))
        #expect(propose(990, 300, ids: ids, frames: frames, lines: lines) == T.h(3))
        #expect(propose(250, 280, ids: ids, frames: frames, lines: lines) == .stack(.init(index: 1, after: false)))
        #expect(propose(250, 150, ids: ids, frames: frames, lines: lines) == T.r(1))
        _ = d
    }
}
