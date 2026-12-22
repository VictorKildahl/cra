import CoreGraphics
import CraCore
import Foundation
import Testing

/// Dia's drag on Open folders on cards (#971): which rows leave, where the gap opens for a drop target, how tall it is,
/// and the box that grows around it. Dia 1.60.1, measured 5 Dec 2026: the gap is one row pitch (41 pt) between loose
/// tabs, inside an open group, after it and inside a closed group; an open group's box grows by it, past the group's
/// last tab the box shrinks back and the gap goes below it, and a closed group's box opens around it.
struct SidebarDragGapTests {
    typealias Gap = SidebarDragGap
    let today = UUID(), a = UUID(), b = UUID(), c = UUID(), d = UUID()
    let group = UUID(), g1 = UUID(), g2 = UUID()
    let rowHeight: CGFloat = 40, spacing: CGFloat = 1, pad = SidebarFolderCards.pad
    var pitch: CGFloat { rowHeight + spacing }

    func rows(_ list: [(UUID?, Int?)]) -> [Gap.Row] { list.map { Gap.Row(item: $0.0, depth: $0.1) } }

    /// The list laid out as SpaceListView.layoutRows lays it out on cards: 1 pt above each row, a card's pad above its
    /// folder's row and below its last row, each row a pad in per card it is on.
    func layout(depths: [Int?], open: [Bool], heights: [CGFloat]) -> (frames: [CGRect], plan: SidebarFolderCards.Plan) {
        let plan = SidebarFolderCards.plan(depths: depths, open: open)
        var y: CGFloat = 0
        var frames: [CGRect] = []
        for i in depths.indices {
            y += spacing + plan.above[i]
            frames.append(CGRect(x: 8 + plan.inset[i], y: y, width: 312 - 2 * plan.inset[i], height: heights[i]))
            y += heights[i] + plan.below[i]
        }
        return (frames, plan)
    }

    /// The list as drawn while the drag is over it: the rows in `order`, the gap `height` tall at `place`.
    func drawn(_ rows: [Gap.Row], open: [Bool], order: [Int?], place: Gap.Place, height: CGFloat)
        -> (frames: [CGRect], plan: SidebarFolderCards.Plan) {
        layout(depths: order.map { $0.map { rows[$0].depth } ?? place.depth },
               open: order.map { $0.map { open[$0] } ?? false },
               heights: order.map { $0 == nil ? height : rowHeight })
    }

    func box(_ plan: SidebarFolderCards.Plan, _ frames: [CGRect]) -> CGRect? {
        plan.cards.first.map { SidebarFolderCards.frame(of: $0, rows: frames, area: CGRect(x: 8, y: 0, width: 312, height: 0), indent: 16) }
    }

    /// A tab dragged down between loose tabs: it leaves, the rows behind it close up, and a gap one pitch tall opens
    /// before the row it will land above. Dia: GitHub, Google and Notion each 41 pt up, the slot below Notion free.
    @Test func betweenLooseTabsTheRowsCloseUpAndTheGapIsOnePitch() {
        let list = rows([(a, 0), (b, 0), (c, 0), (d, 0)])
        let lifted = Gap.lifted([b], rows: list)
        #expect(lifted == [1])
        let place = Gap.place(insertAt: 3, children: [a, b, c, d], parent: today, rows: list)
        #expect(place == Gap.Place(before: 3, depth: 0))
        guard let place else { return }
        let order = Gap.order(count: list.count, lifted: lifted, place: place)
        #expect(order == [0, 2, nil, 3])

        let rest = layout(depths: [0, 0, 0, 0], open: [false, false, false, false], heights: [40, 40, 40, 40])
        let height = Gap.height(lifted: lifted, frames: rest.frames, plan: rest.plan, spacing: spacing, row: rowHeight)
        #expect(height == rowHeight)
        let now = drawn(list, open: [false, false, false, false], order: order, place: place, height: height)
        // C slides up into B's place, the gap takes C's, and D stays where it was.
        #expect(now.frames[1].minY == rest.frames[2].minY - pitch)
        #expect(now.frames[2].minY == rest.frames[2].minY)
        #expect(now.frames[3].minY == rest.frames[3].minY)
        #expect(now.frames[3].minY - now.frames[1].maxY == pitch + spacing)
    }

    /// Before the drag goes anywhere the gap is where the row was: the list looks as it did at rest.
    @Test func atItsOwnPlaceTheGapLeavesTheListAsItWas() {
        let list = rows([(a, 0), (b, 0), (c, 0)])
        let lifted = Gap.lifted([b], rows: list)
        let own = Gap.ownPlace(lifted: lifted, rows: list)
        #expect(own == Gap.Place(before: 1, depth: 0))
        guard let own else { return }
        let order = Gap.order(count: list.count, lifted: lifted, place: own)
        #expect(order == [0, nil, 2])
        let rest = layout(depths: [0, 0, 0], open: [false, false, false], heights: [40, 40, 40])
        let height = Gap.height(lifted: lifted, frames: rest.frames, plan: rest.plan, spacing: spacing, row: rowHeight)
        let now = drawn(list, open: [false, false, false], order: order, place: own, height: height)
        #expect(now.frames == rest.frames)
        // A drag from another list lifts nothing here, so it has no place of its own.
        #expect(Gap.ownPlace(lifted: [], rows: list) == nil)
    }

    /// Over an open group the gap opens inside its box, one level in, and the box grows by one pitch; past the group's
    /// last tab the box shrinks back and the gap goes below it, at the group's own level.
    @Test func insideAnOpenGroupItsBoxGrowsByOnePitchAndPastItTheGapGoesBelowIt() {
        // A, Group (open), g1, g2, B
        let list = rows([(a, 0), (group, 0), (g1, 1), (g2, 1), (b, 0)])
        let open = [false, true, false, false, false]
        #expect(Gap.place(insertAt: 0, children: [g1, g2], parent: group, rows: list) == Gap.Place(before: 2, depth: 1))
        #expect(Gap.place(insertAt: 2, children: [g1, g2], parent: group, rows: list) == Gap.Place(before: 4, depth: 1))
        #expect(Gap.place(insertAt: 2, children: [a, group, b], parent: today, rows: list) == Gap.Place(before: 4, depth: 0))
        #expect(Gap.place(insertAt: 3, children: [a, group, b], parent: today, rows: list) == Gap.Place(before: 5, depth: 0))

        let rest = layout(depths: list.map(\.depth), open: open, heights: Array(repeating: rowHeight, count: 5))
        let lifted = Gap.lifted([a], rows: list)
        let height = Gap.height(lifted: lifted, frames: rest.frames, plan: rest.plan, spacing: spacing, row: rowHeight)
        guard let atRest = box(rest.plan, rest.frames) else { Issue.record("no box at rest"); return }
        #expect(atRest.height == pad + 3 * rowHeight + 2 * spacing + pad)

        let inside = Gap.Place(before: 4, depth: 1)
        let inOrder = Gap.order(count: list.count, lifted: lifted, place: inside)
        #expect(inOrder == [1, 2, 3, nil, 4])
        let grown = drawn(list, open: open, order: inOrder, place: inside, height: height)
        #expect(box(grown.plan, grown.frames)?.height == atRest.height + pitch)
        // The gap sits one level in: a pad in on each side, on the group's card.
        #expect(grown.frames[3].minX == 8 + pad)

        let below = Gap.Place(before: 4, depth: 0)
        let belowOrder = Gap.order(count: list.count, lifted: lifted, place: below)
        let after = drawn(list, open: open, order: belowOrder, place: below, height: height)
        #expect(box(after.plan, after.frames)?.height == atRest.height)
        #expect(after.frames[3].minY == (box(after.plan, after.frames)?.maxY ?? 0) + spacing)
        #expect(after.frames[3].minX == 8)
    }

    /// A drop into a group goes to its top (SidebarStore.dropIntoFolder): an open group takes the gap above its first
    /// tab; under a closed group the gap opens one level in, and the box its row shows under the pointer grows down by
    /// the gap and the 1 pt above it, so no card opens and no other row moves. Dia: the closed group's box grows by
    /// 41 pt and the tab goes in one level deeper.
    @Test func intoAGroupTheGapOpensAtItsTopAndAClosedGroupsBoxGrowsOverIt() {
        let openList = rows([(a, 0), (group, 0), (g1, 1), (b, 0)])
        #expect(Gap.place(into: group, open: true, rows: openList) == Gap.Place(before: 2, depth: 1))
        // A closed group's open tab peeks under it; the drop goes in above it.
        let peeking = rows([(a, 0), (group, 0), (g1, 1), (b, 0)])
        #expect(Gap.place(into: group, open: false, rows: peeking) == Gap.Place(before: 2, depth: 1, opens: 1))

        let closed = rows([(a, 0), (group, 0), (b, 0)])
        let place = Gap.place(into: group, open: false, rows: closed)
        #expect(place == Gap.Place(before: 2, depth: 1, opens: 1))
        guard let place else { return }
        let open = [false, false, false]
        let rest = layout(depths: [0, 0, 0], open: open, heights: [40, 40, 40])
        #expect(rest.plan.cards.isEmpty)
        let lifted = Gap.lifted([a], rows: closed)
        let height = Gap.height(lifted: lifted, frames: rest.frames, plan: rest.plan, spacing: spacing, row: rowHeight)
        let order = Gap.order(count: closed.count, lifted: lifted, place: place)
        #expect(order == [1, nil, 2])
        let now = drawn(closed, open: open, order: order, place: place, height: height)
        #expect(now.plan.cards.isEmpty)
        // The group's row slides up into A's place, the gap under it, and B stays where it was.
        #expect(now.frames[0].minY == rest.frames[0].minY && now.frames[2].minY == rest.frames[2].minY)
        let growth = Gap.boxGrowth(gap: height, spacing: spacing)
        #expect(growth == pitch)
        // The box a closed row shows is its fill, 2 pt in from the row's top and bottom: grown, it ends 2 pt above the
        // gap's bottom, as a row's fill does.
        let fill = now.frames[0].insetBy(dx: 0, dy: 2)
        #expect(fill.maxY + growth == now.frames[1].maxY - 2)
    }

    /// An open group leaves with its rows, a closed folder with the tab peeking under it; picked tabs leave together.
    /// A drop into an empty open folder opens the gap under its row; an empty section has no row to open it at.
    @Test func aGroupLeavesWithItsRowsAndEmptyPlaces() {
        let list = rows([(a, 0), (group, 0), (g1, 1), (g2, 1), (b, 0)])
        #expect(Gap.lifted([group], rows: list) == [1, 2, 3])
        #expect(Gap.lifted([a, b], rows: list) == [0, 4])
        #expect(Gap.lifted([g2], rows: list) == [3])
        #expect(Gap.ownPlace(lifted: [1, 2, 3], rows: list) == Gap.Place(before: 1, depth: 0))
        #expect(Gap.order(count: 5, lifted: [1, 2, 3], place: Gap.Place(before: 5, depth: 0)) == [0, 4, nil])

        let empty = rows([(a, 0), (group, 0), (b, 0)])
        #expect(Gap.place(insertAt: 0, children: [], parent: group, rows: empty) == Gap.Place(before: 2, depth: 1))
        #expect(Gap.place(insertAt: 0, children: [], parent: today, rows: empty) == nil)
        // The divider and New Tab hold no item: a drop at the end of Today opens after the last tab, before them.
        let withDivider = rows([(nil, nil), (a, 0), (b, 0), (nil, nil)])
        #expect(Gap.place(insertAt: 2, children: [a, b], parent: today, rows: withDivider) == Gap.Place(before: 3, depth: 0))
    }

    /// A tab dragged into an empty section opens the gap in that section, where its first row will go: an empty Today
    /// after the divider and the New Tab row that leads it. Neither section has a row of its own, so with no start the
    /// gap stayed where the tab was, in the other section, while the empty one lit up and took the drop. An empty
    /// Pinned shows its Drop to Pin box there, and the box is the room: no gap opens. A gap above the box pushed it a
    /// row down, and the drop, found on the rows at rest, then went to Today under a pointer that aimed at the box.
    @Test func anEmptySectionOpensTheGapWhereItsFirstRowWillGo() {
        let pinned = UUID()
        // Pinned: A, B; the divider; New Tab; Today empty. A goes to Today.
        let list = rows([(a, 0), (b, 0), (nil, nil), (nil, nil)])
        let place = Gap.place(insertAt: 0, children: [], parent: today, rows: list, start: 4)
        #expect(place == Gap.Place(before: 4, depth: 0))
        guard let place else { return }
        #expect(Gap.order(count: list.count, lifted: Gap.lifted([a], rows: list), place: place) == [1, 2, 3, nil])

        // Pinned empty, its Drop to Pin box at the top; the divider; New Tab; Today: C, D. D goes to Pinned: it leaves
        // Today, and the box takes it where the box stands, with no gap above it.
        let unpinned = [Gap.Row(item: nil, depth: nil, box: true)] + rows([(nil, nil), (nil, nil), (c, 0), (d, 0)])
        let top = Gap.place(insertAt: 0, children: [], parent: pinned, rows: unpinned, start: 0)
        #expect(top == Gap.Place(before: 0, depth: 0, box: true))
        guard let top else { return }
        #expect(Gap.order(count: unpinned.count, lifted: Gap.lifted([d], rows: unpinned), place: top) == [0, 1, 2, 3])

        // A section with rows keeps the places its rows give; the start is for an empty one.
        #expect(Gap.place(insertAt: 1, children: [c, d], parent: today, rows: unpinned, start: 3) == Gap.Place(before: 4, depth: 0))
    }

    /// The gap is as tall as the room the lifted rows took: a tab's row (with the 1 pt above it, Dia's 41 pt pitch),
    /// an open group's whole box with its pads, two picked tabs apart two rows. The last tab of an open group leaves
    /// the group's pad with the group. A drag from another list lifts nothing here and opens one row.
    @Test func theGapIsAsTallAsWhatLeft() {
        let depths: [Int?] = [0, 0, 1, 1, 0]
        let open = [false, true, false, false, false]
        let rest = layout(depths: depths, open: open, heights: Array(repeating: rowHeight, count: 5))
        func height(_ lifted: [Int]) -> CGFloat {
            Gap.height(lifted: lifted, frames: rest.frames, plan: rest.plan, spacing: spacing, row: rowHeight)
        }
        #expect(height([0]) == rowHeight)
        #expect(height([1, 2, 3]) == pad + 3 * rowHeight + 2 * spacing + pad)
        #expect(height([3]) == rowHeight)
        #expect(height([0, 4]) == 2 * rowHeight + spacing)
        #expect(height([]) == rowHeight)
    }

    /// Up to 4 picked tabs drag as Dia's do, with a gap as tall as all of them. 5 or more fold into one stack, as Arc's
    /// do, and the gap is one row: with a gap as tall as all the picks, a drag of a hundred tabs moved the list by a
    /// hundred rows each time the gap passed a row.
    @Test func fiveOrMorePickedTabsFoldIntoOneStackAndTheGapIsOneRow() {
        #expect(!Gap.folds(1) && !Gap.folds(4))
        #expect(Gap.folds(5) && Gap.folds(100))
        // A, B to M picked (12), N, O.
        let items = (0..<15).map { _ in UUID() }
        let list = rows(items.map { ($0, 0) })
        let picks = Set(items[1...12])
        let lifted = Gap.lifted(picks, rows: list)
        #expect(lifted == Array(1...12))
        let rest = layout(depths: list.map(\.depth), open: Array(repeating: false, count: 15),
                          heights: Array(repeating: rowHeight, count: 15))
        func height(_ n: Int, _ lifted: [Int]) -> CGFloat {
            Gap.height(lifted: lifted, frames: rest.frames, plan: rest.plan, spacing: spacing, row: rowHeight, items: n)
        }
        #expect(height(3, [1, 2, 3]) == 3 * rowHeight + 2 * spacing)
        #expect(height(4, [1, 2, 3, 4]) == 4 * rowHeight + 3 * spacing)
        #expect(height(5, [1, 2, 3, 4, 5]) == rowHeight)
        #expect(height(12, lifted) == rowHeight)

        // Folded where the picks were: A, the gap, N, O.
        guard let own = Gap.ownPlace(lifted: lifted, rows: list) else { Issue.record("no own place"); return }
        let ownOrder = Gap.order(count: list.count, lifted: lifted, place: own)
        #expect(ownOrder == [0, nil, 13, 14])
        let folded = drawn(list, open: Array(repeating: false, count: 15), order: ownOrder, place: own, height: height(12, lifted))
        // Past N, the gap moves by one row, and N moves up by one row only.
        let past = Gap.Place(before: 14, depth: 0)
        let pastOrder = Gap.order(count: list.count, lifted: lifted, place: past)
        #expect(pastOrder == [0, 13, nil, 14])
        let now = drawn(list, open: Array(repeating: false, count: 15), order: pastOrder, place: past, height: height(12, lifted))
        #expect(now.frames[1].minY == folded.frames[2].minY - pitch)
        #expect(now.frames[3].minY == folded.frames[3].minY)
    }

    /// A drag of several picked tabs floats them as one stack with their count, as Arc and Dia show it: the row in
    /// front, one card behind it, two once 5 or more fold, and the count in a badge on the row's top right corner. One
    /// tab floats its row alone, with no count.
    @Test func severalPickedTabsFloatAsOneStackWithTheirCount() {
        let row = CGSize(width: 304, height: 38)
        #expect(Gap.stack(row: row, count: 1, label: 7) == nil)

        let two = Gap.stack(row: row, count: 2, label: 7)
        #expect(two?.cards == [CGRect(x: 4, y: 4, width: 304, height: 38)])

        // Three tabs: one card behind, 4 pt further right and down.
        guard let three = Gap.stack(row: row, count: 3, label: 7) else { Issue.record("no stack"); return }
        #expect(three.cards == two?.cards)
        // One digit: a round badge, 6 pt past the row's top right corner.
        #expect(three.badge == CGRect(x: 304 + 6 - 18, y: -6, width: 18, height: 18))
        #expect(three.frame == CGRect(x: 0, y: -6, width: 310, height: 48))
        #expect(Gap.stack(row: row, count: 4, label: 7) == three)

        // Five fold: two cards behind, back first, each 4 pt further right and down.
        guard let five = Gap.stack(row: row, count: 5, label: 7) else { Issue.record("no stack"); return }
        #expect(five.cards == [CGRect(x: 8, y: 8, width: 304, height: 38), CGRect(x: 4, y: 4, width: 304, height: 38)])
        #expect(five.badge == three.badge)
        #expect(five.frame == CGRect(x: 0, y: -6, width: 312, height: 52))

        // Twelve tabs show two cards behind, as five do, and a badge wide enough for "12".
        guard let twelve = Gap.stack(row: row, count: 12, label: 13.4) else { Issue.record("no stack"); return }
        #expect(twelve.cards == five.cards)
        #expect(twelve.badge.width == 24 && twelve.badge.maxX == three.badge.maxX)
        #expect(twelve.frame == five.frame)
    }

    /// Off "Open folders on cards" the sidebar is Arc's list, and a drag of picked tabs looks as Arc 1.177's does: the
    /// same stack with the count and the words floats, the rows stay in place, and no gap opens. Before, the stack and
    /// its count showed on cards only, and off them the pressed tab's row floated alone.
    @Test func offCardsPickedTabsFloatAsTheStackWithTheCountAndTheRowsStayInPlace() {
        // On cards: Dia's gap, and the stack from 2 items on.
        #expect(Gap.look(count: 1, cards: true) == Gap.Look(gap: true, stack: false))
        #expect(Gap.look(count: 3, cards: true) == Gap.Look(gap: true, stack: true))
        #expect(Gap.look(count: 12, cards: true) == Gap.Look(gap: true, stack: true))
        // Off cards: Arc's line with the rows in place, and the same stack with its count.
        #expect(Gap.look(count: 1, cards: false) == Gap.Look(gap: false, stack: false))
        #expect(Gap.look(count: 3, cards: false) == Gap.Look(gap: false, stack: true))
        #expect(Gap.look(count: 12, cards: false) == Gap.Look(gap: false, stack: true))
        // A link dragged in from a page keeps Arc's line on cards too, and floats alone.
        #expect(Gap.look(count: 1, cards: true, link: true) == Gap.Look(gap: false, stack: false))
        #expect(Gap.look(count: 1, cards: false, link: true) == Gap.Look(gap: false, stack: false))

        // Off cards the stack is around the row at its own size: one card behind for 3 picks, two once 12 fold, and
        // the count's badge on the row's top right corner.
        let row = CGSize(width: 304, height: rowHeight)
        guard let three = Gap.stack(row: row, count: 3, label: 7),
              let twelve = Gap.stack(row: row, count: 12, label: 13.4) else { Issue.record("no stack"); return }
        #expect(three.cards == [CGRect(x: 4, y: 4, width: 304, height: rowHeight)])
        #expect(three.badge == CGRect(x: 304 + 6 - 18, y: -6, width: 18, height: 18))
        #expect(twelve.cards == [CGRect(x: 8, y: 8, width: 304, height: rowHeight), CGRect(x: 4, y: 4, width: 304, height: rowHeight)])
        #expect(twelve.frame == CGRect(x: 0, y: -6, width: 312, height: rowHeight + 14))
        #expect(Gap.stackTitle("BCD".map(String.init)) == "B, C, D")
        #expect(Gap.stackTitle("BCDEFGHIJKLM".map(String.init)) == "B and 11 more")
    }

    /// The stack's row names what it carries, not only the pressed tab: the picked tabs in list order, the order they
    /// land in. Up to 4 by their titles, "B, C, D"; 5 or more fold, and it names the first and counts the rest, "B and
    /// 11 more". One tab shows its own title.
    @Test func theStackNamesItsPickedTabsAndFoldedNamesTheFirstAndCountsTheRest() {
        #expect(Gap.stackTitle([]) == nil)
        #expect(Gap.stackTitle(["B"]) == nil)
        #expect(Gap.stackTitle(["B", "C"]) == "B, C")
        #expect(Gap.stackTitle(["B", "C", "D"]) == "B, C, D")
        #expect(Gap.stackTitle(["B", "C", "D", "G"]) == "B, C, D, G")
        #expect(Gap.stackTitle(["B", "C", "D", "G", "H"]) == "B and 4 more")
        #expect(Gap.stackTitle("BCDEFGHIJKLM".map(String.init)) == "B and 11 more")
    }

    /// Dia's floating row: the row's fill at rest, its middle 9 pt above the pointer, in the width and indent of the
    /// level where it will land, so it starts where that level's rows start their fill.
    @Test func theFloatingRowTakesTheLevelOfTheGapAndRidesAboveThePointer() {
        let gap = CGRect(x: 12, y: 200, width: 304, height: 40)
        let top = Gap.floatingFrame(gap: gap, depth: 0, indent: 16, height: 36, pointerY: 300)
        #expect(top == CGRect(x: 12, y: 300 - Gap.lift - 18, width: 304, height: 36))
        let inside = Gap.floatingFrame(gap: gap, depth: 1, indent: 16, height: 36, pointerY: 300)
        #expect(inside.minX == 28 && inside.maxX == gap.maxX && inside.midY == 300 - Gap.lift)
        #expect(Gap.lift == 9)
    }

    /// Dia's floating row is 38 pt high, as tall as its row's fill at rest on its 41 pt pitch: on Cra's 40 pt row that
    /// is 2 pt more than Cra's own 36 pt fill, and it scales with Settings ▸ Tabs ▸ Tab height.
    @Test func theFloatingRowIsDias38PointsHigh() {
        #expect(Gap.floatingHeight(row: rowHeight) == 38)
        #expect(Gap.floatingHeight(row: 32) == 30)
        let frame = Gap.floatingFrame(gap: CGRect(x: 8, y: 0, width: 312, height: 40), depth: 0, indent: 16,
                                      height: Gap.floatingHeight(row: rowHeight), pointerY: 300)
        #expect(frame.height == 38 && frame.midY == 300 - Gap.lift)
    }

    /// The floating row takes the width of the level where it will land, as Dia's does (261, 243 and 226 pt there):
    /// the gap's fill, at the top level, inside an open group and inside a closed folder. The row is drawn at every
    /// such width when the drag starts, so each gap's width is one of them.
    @Test func theFloatingRowTakesTheWidthOfEachLevelItCanLandAt() {
        // A, Group (open), g1, Folder (closed), B
        let list = rows([(a, 0), (group, 0), (g1, 1), (c, 0), (b, 0)])
        let open = [false, true, false, false, false]
        let lifted = Gap.lifted([a], rows: list)
        let widths = Gap.fillWidths(width: 312, maxDepth: 1, indent: 16)
        #expect(widths == [312, 296, 288, 272, 264])

        let places = [Gap.Place(before: 5, depth: 0), Gap.Place(before: 3, depth: 1), Gap.Place(before: 4, depth: 1, opens: 3)]
        var drawnWidths: [CGFloat] = []
        for place in places {
            let order = Gap.order(count: list.count, lifted: lifted, place: place)
            let now = drawn(list, open: open, order: order, place: place, height: rowHeight)
            guard let g = order.firstIndex(where: { $0 == nil }) else { Issue.record("no gap"); continue }
            let float = Gap.floatingFrame(gap: now.frames[g], depth: place.depth, indent: 16, height: 38, pointerY: 0)
            #expect(widths.contains(float.width))
            drawnWidths.append(float.width)
            if place == places[1] {
                // Inside the open group it starts where g1's fill starts, a pad and an indent in, and ends a pad in.
                guard let r = order.firstIndex(of: 2) else { Issue.record("no g1"); continue }
                #expect(float.minX == now.frames[r].minX + 16 && float.maxX == now.frames[r].maxX)
            }
        }
        // Top level, one level in on the group's card, one level in under the closed folder.
        #expect(drawnWidths == [312, 288, 296])
        #expect(Gap.fillWidths(width: 312, maxDepth: 0, indent: 16) == [312, 296, 288])
    }

    /// A drag goes on into another list: another Space's at the sidebar's edge (#499), or another window's. That list
    /// floats the row at the level of its own gap, so the row is drawn at the widths of every list when the drag starts:
    /// the list it began in, loose tabs only; another Space's, with a folder in a folder; another window's narrower
    /// sidebar. With the widths of the list it began in alone, the row had no picture two cards in or at the other
    /// window's top level, and kept the width it had.
    @Test func theFloatingRowIsDrawnAtTheWidthsOfEveryListTheDragCanGoOnInto() {
        let widths = Gap.fillWidths(lists: [(width: 312, maxDepth: 0), (width: 312, maxDepth: 2), (width: 280, maxDepth: 0)],
                                    indent: 16)
        #expect(widths == [312, 296, 288, 280, 272, 264, 256, 248, 240])
        // Two levels in, on two cards in the other Space: a pad on each side per card, and two indents in.
        #expect(widths.contains(312 - 2 * 2 * pad - 2 * 16))
        // The other window's top level.
        #expect(widths.contains(280))
        // One list alone gives its own widths.
        #expect(Gap.fillWidths(lists: [(width: 312, maxDepth: 1)], indent: 16) == Gap.fillWidths(width: 312, maxDepth: 1, indent: 16))
    }

    /// The row at rest a drop's place is found on (SpaceListView.resolve): each row takes the 1 pt between it and the
    /// next, half each, and nothing else. nil on a card's pad.
    func rowAtRest(_ y: CGFloat, _ frames: [CGRect]) -> Int? {
        frames.firstIndex { y >= $0.minY - spacing / 2 && y < $0.maxY + spacing / 2 }
    }

    func keep(_ y: CGFloat, _ list: (frames: [CGRect], plan: SidebarFolderCards.Plan), items: [UUID?],
              placeOn: @escaping (UUID) -> Bool = { _ in false }) -> Gap.Kept? {
        Gap.keep(pointerY: y, plan: list.plan, frames: list.frames, items: items, inside: placeOn)
    }

    /// Dia: the gap goes into an open group's box as soon as the pointer is on the box, and stays in it while the
    /// pointer moves on it. The place is found on the rows at rest, where a tab dragged up from below reached the
    /// group's end only on the lower half of its last tab: the box's pad holds no row, and the box, grown by the gap,
    /// is drawn over what is the next row at rest. A pointer on the pad went to the end of Today, and one 10 pt into
    /// the gap went out of the group to the place before that next row.
    @Test func aTabDraggedUpIntoAnOpenGroupStaysInItOnItsPadAndInItsGap() {
        // Group (open), g1, g2, D, B. B is dragged up.
        let list = rows([(group, 0), (g1, 1), (g2, 1), (d, 0), (b, 0)])
        let open = [true, false, false, false, false]
        let rest = layout(depths: list.map(\.depth), open: open, heights: Array(repeating: rowHeight, count: 5))
        let lifted = Gap.lifted([b], rows: list)
        func items(_ order: [Int?]) -> [UUID?] { order.map { $0.flatMap { list[$0].item } } }

        // The gap under the box, before D: the box is as it was at rest. On its pad, 2 pt under g2, no row holds the pointer.
        let under = Gap.Place(before: 3, depth: 0)
        let underOrder = Gap.order(count: list.count, lifted: lifted, place: under)
        let beforeD = drawn(list, open: open, order: underOrder, place: under, height: rowHeight)
        let onPad = rest.frames[2].maxY + 2
        #expect(rowAtRest(onPad, rest.frames) == nil)
        #expect(keep(onPad, beforeD, items: items(underOrder)) == Gap.Kept(folder: group, end: .bottom))

        // The gap at the group's end: the box grows by it, over D's row at rest.
        let end = Gap.place(insertAt: 2, children: [g1, g2], parent: group, rows: list)
        #expect(end == Gap.Place(before: 3, depth: 1))
        guard let end else { return }
        let order = Gap.order(count: list.count, lifted: lifted, place: end)
        #expect(order == [0, 1, 2, nil, 3])
        let now = drawn(list, open: open, order: order, place: end, height: rowHeight)
        let gap = now.frames[3]
        for y in [gap.minY + 10, gap.midY, gap.maxY - 2] {
            #expect(rowAtRest(y, rest.frames) == 3)
            #expect(keep(y, now, items: items(order), placeOn: { $0 == today }) == Gap.Kept(folder: group, end: .bottom))
        }
        // On g2's upper half the place found is before g2, in the group: it stands.
        #expect(keep(now.frames[2].minY + 5, now, items: items(order), placeOn: { $0 == group }) == nil)
        // Under the grown box the pointer is off it, and the place found at rest stands.
        guard let box = box(now.plan, now.frames) else { Issue.record("no box"); return }
        #expect(box.maxY == gap.maxY + pad)
        #expect(keep(box.maxY + 1, now, items: items(order)) == nil)
    }

    /// The same at a group's top: a tab dragged down from above it leaves its row, so with the gap in the group the box
    /// is drawn a row higher than at rest. The pointer near the top of the gap is on the group's own row at rest, in its
    /// top quarter, which is the place before the group; on the box's pad above its row no row at rest holds it.
    @Test func aTabDraggedDownIntoAnOpenGroupStaysInItAtItsTop() {
        // A, Group (open), g1, g2, D. A is dragged down.
        let list = rows([(a, 0), (group, 0), (g1, 1), (g2, 1), (d, 0)])
        let open = [false, true, false, false, false]
        let rest = layout(depths: list.map(\.depth), open: open, heights: Array(repeating: rowHeight, count: 5))
        let lifted = Gap.lifted([a], rows: list)
        func items(_ order: [Int?]) -> [UUID?] { order.map { $0.flatMap { list[$0].item } } }

        // The gap where A was: the list is as it was at rest. On the box's pad above the group's row, no row holds it.
        guard let own = Gap.ownPlace(lifted: lifted, rows: list) else { Issue.record("no own place"); return }
        let ownOrder = Gap.order(count: list.count, lifted: lifted, place: own)
        let still = drawn(list, open: open, order: ownOrder, place: own, height: rowHeight)
        let onPad = rest.frames[1].minY - 2
        #expect(rowAtRest(onPad, rest.frames) == nil)
        #expect(keep(onPad, still, items: items(ownOrder)) == Gap.Kept(folder: group, end: .top))

        // The gap at the group's top: the box slid up a row.
        guard let top = Gap.place(into: group, open: true, rows: list) else { Issue.record("no place"); return }
        let order = Gap.order(count: list.count, lifted: lifted, place: top)
        #expect(order == [1, nil, 2, 3, 4])
        let now = drawn(list, open: open, order: order, place: top, height: rowHeight)
        let y = now.frames[1].minY + 4
        #expect(rowAtRest(y, rest.frames) == 1)
        #expect((y - rest.frames[1].minY) / rowHeight < 0.25)
        #expect(keep(y, now, items: items(order), placeOn: { $0 == today }) == Gap.Kept(folder: group, end: .top))
        // Above the box as drawn the pointer is off it, and the place found at rest stands.
        guard let box = box(now.plan, now.frames) else { Issue.record("no box"); return }
        #expect(keep(box.minY - 1, now, items: items(order)) == nil)
    }

    /// The innermost card that holds the pointer takes the drop. Off every card, or with the place found already on
    /// the folder, the place found at rest stands.
    @Test func theInnermostCardTakesTheDropAndOffTheCardsThePlaceStands() {
        let inner = UUID()
        // Group (open), g1, Inner (open), c, D
        let list = rows([(group, 0), (g1, 1), (inner, 1), (c, 2), (d, 0)])
        let rest = layout(depths: list.map(\.depth), open: [true, false, true, false, false], heights: Array(repeating: rowHeight, count: 5))
        let items = list.map(\.item)
        // Inner's card ends a pad under c, Group's a pad further.
        let onInnerPad = rest.frames[3].maxY + pad / 2
        #expect(keep(onInnerPad, rest, items: items, placeOn: { $0 == group }) == Gap.Kept(folder: inner, end: .bottom))
        let onOuterPad = rest.frames[3].maxY + pad * 1.5
        #expect(keep(onOuterPad, rest, items: items, placeOn: { $0 == group }) == nil)
        #expect(keep(onOuterPad, rest, items: items) == Gap.Kept(folder: group, end: .bottom))
        #expect(keep(rest.frames[4].midY, rest, items: items) == nil)
    }

    /// The space between two consecutive open cards (GitHub #2051): dragging a loose tab from below into the 6 pt room
    /// between the two cards opens a gap between them (before the second folder) and keeps the gap there while the
    /// pointer moves across it, even where the second folder's row sat at rest. On either card's pad the drop still
    /// goes into that card.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2051"))
    func aTabDraggedUpBetweenTwoOpenCardsOpensAndKeepsTheGapBetweenThem() {
        let second = UUID(), s1 = UUID()
        // Group (open: g1, g2), Second (open: s1), B (dragged up)
        let list = rows([(group, 0), (g1, 1), (g2, 1), (second, 0), (s1, 1), (b, 0)])
        let open = [true, false, false, true, false, false]
        let rest = layout(depths: list.map(\.depth), open: open, heights: Array(repeating: rowHeight, count: 6))
        let lifted = Gap.lifted([b], rows: list)
        func items(_ order: [Int?]) -> [UUID?] { order.map { $0.flatMap { list[$0].item } } }
        func cardFrame(_ i: Int, _ drawn: (frames: [CGRect], plan: SidebarFolderCards.Plan)) -> CGRect {
            SidebarFolderCards.frame(of: drawn.plan.cards[i], rows: drawn.frames, area: CGRect(x: 8, y: 0, width: 312, height: 0), indent: 16)
        }
        func restTop(_ id: UUID) -> CGFloat? {
            list.firstIndex { $0.item == id }.map { rest.frames[$0].minY - pad }
        }

        // Before the gap opens between them (gap at B's own place): 6 pt separate the two cards.
        guard let own = Gap.ownPlace(lifted: lifted, rows: list) else { Issue.record("no own place"); return }
        let ownOrder = Gap.order(count: list.count, lifted: lifted, place: own)
        let still = drawn(list, open: open, order: ownOrder, place: own, height: rowHeight)
        let stillItems = items(ownOrder)
        let cardA = cardFrame(0, still), cardB = cardFrame(1, still)
        #expect(cardB.minY - cardA.maxY == spacing + SidebarFolderCards.between)

        // On Group's bottom pad: inside Group, not between.
        let onPadA = cardA.maxY - 2
        #expect(Gap.between(pointerY: onPadA, plan: still.plan, frames: still.frames, items: stillItems, gap: ownOrder.firstIndex(of: nil), restTop: restTop) == nil)
        #expect(keep(onPadA, still, items: stillItems) == Gap.Kept(folder: group, end: .bottom))

        // In the 6 pt space between the two cards: no row at rest, no card holds it, `between` picks Second.
        for y in [cardA.maxY, (cardA.maxY + cardB.minY) / 2, cardB.minY - 0.5] {
            #expect(rowAtRest(y, rest.frames) == nil)
            #expect(keep(y, still, items: stillItems) == nil)
            #expect(Gap.between(pointerY: y, plan: still.plan, frames: still.frames, items: stillItems, gap: ownOrder.firstIndex(of: nil), restTop: restTop) == second)
        }

        // On Second's top pad: inside Second, not between.
        let onPadB = cardB.minY + 2
        #expect(Gap.between(pointerY: onPadB, plan: still.plan, frames: still.frames, items: stillItems, gap: ownOrder.firstIndex(of: nil), restTop: restTop) == nil)
        #expect(keep(onPadB, still, items: stillItems) == Gap.Kept(folder: second, end: .top))

        // Once the gap opens between the two cards (before Second, depth 0), it covers Second's row at rest.
        guard let betweenPlace = Gap.place(insertAt: 1, children: [group, second, b], parent: today, rows: list) else {
            Issue.record("no between place"); return
        }
        #expect(betweenPlace == Gap.Place(before: 3, depth: 0))
        let order = Gap.order(count: list.count, lifted: lifted, place: betweenPlace)
        #expect(order == [0, 1, 2, nil, 3, 4])
        let now = drawn(list, open: open, order: order, place: betweenPlace, height: rowHeight)
        let nowItems = items(order)
        let gapIdx = order.firstIndex(of: nil)
        let drawnA = cardFrame(0, now), drawnB = cardFrame(1, now)
        let gapFrame = now.frames[3]
        #expect(drawnA.maxY + spacing == gapFrame.minY && gapFrame.maxY + spacing == drawnB.minY)

        // Anywhere in the opened gap (even over Second's middle at rest): stays before Second, down to Dia's 4 pt band
        // above Second's card, which goes into Second.
        for y in [drawnA.maxY, gapFrame.minY + 2, gapFrame.midY] {
            #expect(Gap.between(pointerY: y, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == second)
        }
        for y in [gapFrame.maxY - 2, drawnB.minY - 0.5] {
            #expect(Gap.between(pointerY: y, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == nil)
        }
        #expect(rowAtRest(gapFrame.midY, rest.frames) == 3)
        // Above Group's bottom edge or on Second's top edge: leaves the space between them for that card.
        #expect(Gap.between(pointerY: drawnA.maxY - 1, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == nil)
        #expect(Gap.between(pointerY: drawnB.minY, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == nil)
    }

    /// Dragging a tab down from above the first open card (or out of the first open card) into the 6 pt space between
    /// two open cards removes `SidebarFolderCards.between` (5 pt) under the first card when the gap opens there, pulling
    /// the second card up by 5 pt. A pointer left in the lower part of that 6 pt space must stay between the cards and
    /// not immediately snap into the second card on the next tick.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2051"))
    func aTabDraggedDownBetweenTwoOpenCardsDoesNotSnapIntoTheLowerCard() {
        let second = UUID(), s1 = UUID()
        // A (dragged down), Group (open: g1), Second (open: s1)
        let list = rows([(a, 0), (group, 0), (g1, 1), (second, 0), (s1, 1)])
        let open = [false, true, false, true, false]
        let rest = layout(depths: list.map(\.depth), open: open, heights: Array(repeating: rowHeight, count: 5))
        let lifted = Gap.lifted([a], rows: list)
        func items(_ order: [Int?]) -> [UUID?] { order.map { $0.flatMap { list[$0].item } } }
        func cardFrame(_ i: Int, _ drawn: (frames: [CGRect], plan: SidebarFolderCards.Plan)) -> CGRect {
            SidebarFolderCards.frame(of: drawn.plan.cards[i], rows: drawn.frames, area: CGRect(x: 8, y: 0, width: 312, height: 0), indent: 16)
        }
        func restTop(_ id: UUID) -> CGFloat? {
            list.firstIndex { $0.item == id }.map { rest.frames[$0].minY - pad }
        }

        // First, with the gap at Group's end, the pointer enters the middle of the 6 pt space between Group and Second.
        let inGroup = Gap.Place(before: 3, depth: 1)
        let inGroupOrder = Gap.order(count: list.count, lifted: lifted, place: inGroup)
        let grown = drawn(list, open: open, order: inGroupOrder, place: inGroup, height: rowHeight)
        let beforeA = cardFrame(0, grown), beforeB = cardFrame(1, grown)
        let entryY = (beforeA.maxY + beforeB.minY) / 2
        #expect(Gap.between(pointerY: entryY, plan: grown.plan, frames: grown.frames, items: items(inGroupOrder), gap: inGroupOrder.firstIndex(of: nil), restTop: restTop) == second)

        // The gap opens between Group and Second: Group shrinks up and Second shifts up by `between` (5 pt).
        let betweenPlace = Gap.Place(before: 3, depth: 0)
        let order = Gap.order(count: list.count, lifted: lifted, place: betweenPlace)
        let now = drawn(list, open: open, order: order, place: betweenPlace, height: rowHeight)
        let nowItems = items(order)
        let gapIdx = order.firstIndex(of: nil)
        let drawnA = cardFrame(0, now), drawnB = cardFrame(1, now)
        #expect(beforeB.minY - drawnB.minY == SidebarFolderCards.between)
        #expect(entryY >= drawnB.minY && entryY < beforeB.minY)

        // On the next tick at the very same pointerY, it stays between the cards instead of snapping into Second.
        #expect(Gap.between(pointerY: entryY, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == second)
        // Moving up into the opened gap (over g1 at rest) stays between the cards too.
        let gapMid = now.frames[2].midY
        #expect(rowAtRest(gapMid, rest.frames) == 2)
        #expect(Gap.between(pointerY: gapMid, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == second)
        // Moving up onto Group, or down past where Second's top sat, leaves the space between them.
        #expect(Gap.between(pointerY: drawnA.maxY - 1, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == nil)
        #expect(Gap.between(pointerY: beforeB.minY, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: restTop) == nil)

        // Dragging a tab out of Group (g2) down between Group and Second works the same way, including over g2's rest frame.
        let fromTop = rows([(group, 0), (g1, 1), (g2, 1), (second, 0), (s1, 1)])
        let fromTopOpen = [true, false, false, true, false]
        let fromTopRest = layout(depths: fromTop.map(\.depth), open: fromTopOpen, heights: Array(repeating: rowHeight, count: 5))
        let liftedG2 = Gap.lifted([g2], rows: fromTop)
        let g2Between = Gap.Place(before: 3, depth: 0)
        let g2Order = Gap.order(count: fromTop.count, lifted: liftedG2, place: g2Between)
        let g2Drawn = drawn(fromTop, open: fromTopOpen, order: g2Order, place: g2Between, height: rowHeight)
        let g2RestTop: (UUID) -> CGFloat? = { id in fromTop.firstIndex { $0.item == id }.map { fromTopRest.frames[$0].minY - pad } }
        let g2RestSpaceMid = (cardFrame(0, fromTopRest).maxY + cardFrame(1, fromTopRest).minY) / 2
        #expect(Gap.between(pointerY: g2RestSpaceMid, plan: g2Drawn.plan, frames: g2Drawn.frames, items: g2Order.map { $0.flatMap { fromTop[$0].item } }, gap: g2Order.firstIndex(of: nil), restTop: g2RestTop) == second)
        #expect(Gap.between(pointerY: g2Drawn.frames[2].midY, plan: g2Drawn.plan, frames: g2Drawn.frames, items: g2Order.map { $0.flatMap { fromTop[$0].item } }, gap: g2Order.firstIndex(of: nil), restTop: g2RestTop) == second)

        // Even when a card sits far above its rest top, the hold is capped at one `between` (5 pt) so it does not
        // eat further into Second's header.
        let drawnBTop = drawnB.minY
        let farRest: (UUID) -> CGFloat? = { _ in drawnBTop + 20 }
        #expect(Gap.between(pointerY: drawnBTop + SidebarFolderCards.between - 0.5, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: farRest) == second)
        #expect(Gap.between(pointerY: drawnBTop + SidebarFolderCards.between, plan: now.plan, frames: now.frames, items: nowItems, gap: gapIdx, restTop: farRest) == nil)
    }

    /// Dropping between nested open cards, empty open cards, across the Pinned/Today divider, and with non-adjacent cards
    /// (a loose tab or closed folder between them).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2051"))
    func betweenCardsRespectsNestingEmptyFoldersDividersAndNonAdjacentCards() {
        let outer = UUID(), innerA = UUID(), innerB = UUID(), ia = UUID(), ib = UUID(), second = UUID(), s1 = UUID()
        func cardFrame(_ card: SidebarFolderCards.Card, _ frames: [CGRect]) -> CGRect {
            SidebarFolderCards.frame(of: card, rows: frames, area: CGRect(x: 8, y: 0, width: 312, height: 0), indent: 16)
        }

        // 1. Nested: Outer (open) holds InnerA (open: ia) and InnerB (open: ib), followed by top-level Second (open: s1).
        let nested = rows([(outer, 0), (innerA, 1), (ia, 2), (innerB, 1), (ib, 2), (second, 0), (s1, 1)])
        let nestedOpen = [true, true, false, true, false, true, false]
        let nestedRest = layout(depths: nested.map(\.depth), open: nestedOpen, heights: Array(repeating: rowHeight, count: 7))
        let nestedItems = nested.map(\.item)
        let cardOuter = cardFrame(nestedRest.plan.cards[0], nestedRest.frames)
        let cardInnerA = cardFrame(nestedRest.plan.cards[1], nestedRest.frames)
        let cardInnerB = cardFrame(nestedRest.plan.cards[2], nestedRest.frames)
        let cardSecond = cardFrame(nestedRest.plan.cards[3], nestedRest.frames)

        // Between InnerA and InnerB (inside Outer): picks InnerB, not Outer.
        let betweenInner = (cardInnerA.maxY + cardInnerB.minY) / 2
        #expect(Gap.between(pointerY: betweenInner, plan: nestedRest.plan, frames: nestedRest.frames, items: nestedItems) == innerB)
        // On Outer's bottom pad (between InnerB.maxY and Outer.maxY): not between cards; `keep` handles Outer.
        let onOuterPad = (cardInnerB.maxY + cardOuter.maxY) / 2
        #expect(Gap.between(pointerY: onOuterPad, plan: nestedRest.plan, frames: nestedRest.frames, items: nestedItems) == nil)
        #expect(keep(onOuterPad, nestedRest, items: nestedItems) == Gap.Kept(folder: outer, end: .bottom))
        // Between Outer and Second (level 0, even though level-1 cards appear between them in plan.cards): picks Second.
        let betweenOuterAndSecond = (cardOuter.maxY + cardSecond.minY) / 2
        #expect(Gap.between(pointerY: betweenOuterAndSecond, plan: nestedRest.plan, frames: nestedRest.frames, items: nestedItems) == second)

        // 2. Two empty open folders back to back: space between them picks the second.
        let empty = rows([(group, 0), (second, 0)])
        let emptyRest = layout(depths: [0, 0], open: [true, true], heights: [rowHeight, rowHeight])
        let emptyA = cardFrame(emptyRest.plan.cards[0], emptyRest.frames)
        let emptyB = cardFrame(emptyRest.plan.cards[1], emptyRest.frames)
        #expect(Gap.between(pointerY: (emptyA.maxY + emptyB.minY) / 2, plan: emptyRest.plan, frames: emptyRest.frames, items: empty.map(\.item)) == second)

        // 3. Pinned open folder, divider (nil item/depth), Today open folder: never treated as adjacent cards.
        let divided = rows([(group, 0), (g1, 1), (nil, nil), (second, 0), (s1, 1)])
        let divRest = layout(depths: divided.map(\.depth), open: [true, false, false, true, false], heights: [rowHeight, rowHeight, 18, rowHeight, rowHeight])
        #expect(Gap.between(pointerY: divRest.frames[2].midY, plan: divRest.plan, frames: divRest.frames, items: divided.map(\.item)) == nil)

        // 4. Loose tab between two open cards: not adjacent (unless that tab is lifted and replaced by the gap).
        let spaced = rows([(group, 0), (g1, 1), (c, 0), (second, 0), (s1, 1)])
        let spacedRest = layout(depths: spaced.map(\.depth), open: [true, false, false, true, false], heights: Array(repeating: rowHeight, count: 5))
        #expect(Gap.between(pointerY: spacedRest.frames[2].midY, plan: spacedRest.plan, frames: spacedRest.frames, items: spaced.map(\.item)) == nil)

        // When C (already between Group and Second) is lifted at its own place, Second did not shift up, so touching
        // Second's drawn top enters Second immediately (no extra 5 pt hold).
        let liftedC = Gap.lifted([c], rows: spaced)
        guard let ownC = Gap.ownPlace(lifted: liftedC, rows: spaced) else { Issue.record("no own place"); return }
        let ownCOrder = Gap.order(count: spaced.count, lifted: liftedC, place: ownC)
        let ownCDrawn = drawn(spaced, open: [true, false, false, true, false], order: ownCOrder, place: ownC, height: rowHeight)
        let ownCSecondTop = cardFrame(ownCDrawn.plan.cards[1], ownCDrawn.frames).minY
        let spacedRestTop: (UUID) -> CGFloat? = { id in spaced.firstIndex { $0.item == id }.map { spacedRest.frames[$0].minY - pad } }
        #expect(Gap.between(pointerY: ownCDrawn.frames[2].midY, plan: ownCDrawn.plan, frames: ownCDrawn.frames, items: ownCOrder.map { $0.flatMap { spaced[$0].item } }, gap: ownCOrder.firstIndex(of: nil), restTop: spacedRestTop) == second)
        #expect(Gap.between(pointerY: ownCSecondTop, plan: ownCDrawn.plan, frames: ownCDrawn.frames, items: ownCOrder.map { $0.flatMap { spaced[$0].item } }, gap: ownCOrder.firstIndex(of: nil), restTop: spacedRestTop) == nil)

        // 5. Open folder followed by a closed folder: only one card, so `between` returns nil.
        let closedSecond = rows([(group, 0), (g1, 1), (second, 0)])
        let closedRest = layout(depths: [0, 1, 0], open: [true, false, false], heights: [rowHeight, rowHeight, rowHeight])
        let closedCardA = cardFrame(closedRest.plan.cards[0], closedRest.frames)
        #expect(Gap.between(pointerY: closedCardA.maxY + 0.5, plan: closedRest.plan, frames: closedRest.frames, items: closedSecond.map(\.item)) == nil)
    }

    /// Dia 1.62.2: a closed group dragged down out of the end of an open group, with the gap open between that card and
    /// the next one. The 6 pt under the upper card as drawn go into the upper group's end, for a group and for a tab:
    /// here that is Home's own row at rest. Under them the drop is between the two cards, down to where the lower card's
    /// top was at rest, which holds as before, so no band above the lower card shows from above.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2051"))
    func fromAboveTheSixPointsUnderTheUpperCardGoIntoItsEnd() {
        let home = UUID(), second = UUID(), s1 = UUID()
        // Group (open: g1, g2, Home, a closed group), Second (open: s1), D
        let list = rows([(group, 0), (g1, 1), (g2, 1), (home, 1), (second, 0), (s1, 1), (d, 0)])
        let open = [true, false, false, false, true, false, false]
        let rest = layout(depths: list.map(\.depth), open: open, heights: Array(repeating: rowHeight, count: list.count))
        let place = Gap.Place(before: 4, depth: 0)
        let order = Gap.order(count: list.count, lifted: Gap.lifted([home], rows: list), place: place)
        #expect(order == [0, 1, 2, nil, 4, 5, 6])
        let now = drawn(list, open: open, order: order, place: place, height: rowHeight)
        let upper = SidebarFolderCards.frame(of: now.plan.cards[0], rows: now.frames, area: .zero, indent: 0)
        let lower = SidebarFolderCards.frame(of: now.plan.cards[1], rows: now.frames, area: .zero, indent: 0)
        let restTop = rest.frames[4].minY - pad
        #expect(restTop == lower.minY + SidebarFolderCards.between)
        func at(_ y: CGFloat, group: Bool) -> UUID? {
            Gap.between(pointerY: y, plan: now.plan, frames: now.frames, items: order.map { $0.flatMap { list[$0].item } },
                        gap: 3, group: group, restTop: { $0 == second ? restTop : nil })
        }

        for y in [upper.maxY, upper.maxY + 3, upper.maxY + Gap.intoAbove - 0.5] {
            #expect(at(y, group: true) == nil)
            #expect(at(y, group: false) == nil)
            #expect(rowAtRest(y, rest.frames) == 3)
        }
        #expect(at(upper.maxY + Gap.intoAbove, group: true) == second)
        #expect(at(now.frames[3].midY, group: true) == second)
        #expect(at(lower.minY - 0.5, group: true) == second)
        #expect(at(restTop - 0.5, group: true) == second)
        #expect(at(restTop, group: true) == nil)
    }

    /// Dia 1.62.2: with the gap open between two cards, the band above the lower card as drawn goes into the lower group
    /// at its top, 4 pt for a tab and 6 pt for a group. From below the upper card stays where it was, so the 6 pt under
    /// it are the room at rest, where the still pointer opened the gap, and they stay between.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2051"))
    func fromBelowDiasBandAboveTheLowerCardGoesIntoIt() {
        let second = UUID(), s1 = UUID()
        // Group (open: g1), Second (open: s1), D (dragged up)
        let list = rows([(group, 0), (g1, 1), (second, 0), (s1, 1), (d, 0)])
        let open = [true, false, true, false, false]
        let rest = layout(depths: list.map(\.depth), open: open, heights: Array(repeating: rowHeight, count: list.count))
        let place = Gap.Place(before: 2, depth: 0)
        let order = Gap.order(count: list.count, lifted: Gap.lifted([d], rows: list), place: place)
        #expect(order == [0, 1, nil, 2, 3])
        let now = drawn(list, open: open, order: order, place: place, height: rowHeight)
        let upper = SidebarFolderCards.frame(of: now.plan.cards[0], rows: now.frames, area: .zero, indent: 0)
        let lower = SidebarFolderCards.frame(of: now.plan.cards[1], rows: now.frames, area: .zero, indent: 0)
        let restTop = rest.frames[2].minY - pad
        #expect(restTop == upper.maxY + spacing + SidebarFolderCards.between)
        func at(_ y: CGFloat, group: Bool) -> UUID? {
            Gap.between(pointerY: y, plan: now.plan, frames: now.frames, items: order.map { $0.flatMap { list[$0].item } },
                        gap: 2, group: group, restTop: { $0 == second ? restTop : nil })
        }

        for y in [upper.maxY, upper.maxY + 3, restTop - 0.5, now.frames[2].midY] {
            #expect(at(y, group: false) == second)
            #expect(at(y, group: true) == second)
        }
        #expect(at(lower.minY - Gap.intoBelow(group: false) - 0.5, group: false) == second)
        for y in [lower.minY - Gap.intoBelow(group: false), lower.minY - 0.5] {
            #expect(at(y, group: false) == nil)
            #expect(rowAtRest(y, rest.frames) == 2)
        }
        #expect(at(lower.minY - Gap.intoBelow(group: true) - 0.5, group: true) == second)
        #expect(at(lower.minY - Gap.intoBelow(group: true), group: true) == nil)
        #expect(Gap.intoBelow(group: true) == 6 && Gap.intoBelow(group: false) == 4 && Gap.intoAbove == 6)
    }
}
