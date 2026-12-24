import CoreGraphics
import Foundation

/// Dia's drag in the sidebar, on "Open folders on cards" (#971): the dragged rows leave the list, the rows behind them
/// close up, and the list opens a gap where they will land, in place of Arc's insertion line. With the setting off the
/// drag keeps Arc's line.
///
/// Dia 1.60.1, measured 5 Dec 2026: the gap is one row pitch (41 pt) between loose tabs, inside an open group, after it,
/// one level in and inside a closed group. Over an open group its box grows by the gap; past the group's last tab the
/// box is back to its size and the gap below it. Over a closed group its box grows by the gap and the tab goes in one
/// level deeper. The floating row is the selected tab's look, 83 % opaque, its middle 8 to 9 pt above the pointer.
///
/// The drop's target is found on the rows at rest, as before (SpaceListView.resolve), so a still pointer keeps its
/// target while the rows move apart. This type says where that target's gap goes, which rows leave and how tall the gap
/// is; the cards then grow around it (SidebarFolderCards).
public enum SidebarDragGap {
    /// A row of the list at rest, as the gap reads it: the item it shows (nil for a row that holds none, such as the
    /// divider or New Tab) and how deep it sits (nil for a row on no folder's card). `box`: a drop box of its own, an
    /// empty Pinned's Drop to Pin, which takes the drop where it stands.
    public struct Row: Equatable, Sendable {
        public var item: UUID?
        public var depth: Int?
        public var box: Bool

        public init(item: UUID?, depth: Int?, box: Bool = false) {
            self.item = item; self.depth = depth; self.box = box
        }
    }

    /// Where the gap opens: before the row at `before` of the list at rest (the list's count is after its last row),
    /// `depth` levels in. `opens`: the row of a closed folder whose box grows to hold the gap. `box`: the row at `before`
    /// is a drop box (Row.box), which is the room itself, so no gap opens.
    public struct Place: Equatable, Sendable {
        public var before: Int
        public var depth: Int
        public var opens: Int?
        public var box: Bool

        public init(before: Int, depth: Int, opens: Int? = nil, box: Bool = false) {
            self.before = before; self.depth = depth; self.opens = opens; self.box = box
        }
    }

    /// Dia's floating row rides with its middle this far above the pointer (8 to 9 pt in every still).
    public static let lift: CGFloat = 9
    /// The floating row's opacity: its fill lies 83 % of the way from the sidebar to the selected tab's fill.
    public static let opacity: CGFloat = 0.83

    /// A row and the rows after it that sit deeper: an open folder's rows, the tab that peeks under a closed one.
    static func block(of index: Int, rows: [Row]) -> Range<Int> {
        guard let depth = rows[index].depth else { return index..<(index + 1) }
        var end = index + 1
        while end < rows.count, let d = rows[end].depth, d > depth { end += 1 }
        return index..<end
    }

    /// The gap for a drop before the child at `index` of `parent` (its `children`, in order), where Arc's insertion
    /// line goes: before that child's row; else after the rows of the child before it; else under the parent's own row,
    /// one level in (an empty open folder); else at `start`, the row a section's first child takes, at the top level:
    /// an empty Pinned or Today has no row of its own, so the gap opens where its first row will go. An empty Pinned
    /// shows its Drop to Pin box there (Row.box), and the box takes the drop with no gap: a gap above it pushed the box
    /// a row down, so a pointer that aimed at the box was on Today at rest, and the box jumped back up. nil when none
    /// of them is there.
    public static func place(insertAt index: Int, children: [UUID], parent: UUID, rows: [Row], start: Int? = nil) -> Place? {
        func row(of id: UUID) -> Int? { rows.firstIndex { $0.item == id } }
        if index < children.count, let r = row(of: children[index]) {
            return Place(before: r, depth: rows[r].depth ?? 0)
        }
        if index > 0, index <= children.count, let r = row(of: children[index - 1]) {
            return Place(before: block(of: r, rows: rows).upperBound, depth: rows[r].depth ?? 0)
        }
        if let r = row(of: parent) {
            return Place(before: r + 1, depth: (rows[r].depth ?? 0) + 1)
        }
        return start.map { Place(before: $0, depth: 0, box: rows.indices.contains($0) && rows[$0].box) }
    }

    /// The gap for a drop into a folder: at its top, one level in, where SidebarStore.dropIntoFolder puts the item. A
    /// closed folder's box grows to hold it, above the tab that peeks under the folder.
    public static func place(into folder: UUID, open: Bool, rows: [Row]) -> Place? {
        guard let r = rows.firstIndex(where: { $0.item == folder }) else { return nil }
        return Place(before: r + 1, depth: (rows[r].depth ?? 0) + 1, opens: open ? nil : r)
    }

    /// Where a drop kept on an open folder's card goes: into `folder`, at its top or after its last row.
    public struct Kept: Equatable, Sendable {
        public enum End: Equatable, Sendable { case top, bottom }
        public var folder: UUID
        public var end: End

        public init(folder: UUID, end: End) {
            self.folder = folder; self.end = end
        }
    }

    /// Dia: a drop over an open group's box lands in that group, and its gap opens there as soon as the pointer is on
    /// the box. The place is found on the rows at rest, but the card is drawn where the gap moved it: grown by the gap
    /// at its end, or slid up a row where the dragged tab left above it. So a pointer on the grown part of a card is on
    /// the row after the group at rest, and a pointer on a card's pad is on no row at all; the place found there is
    /// outside, and the gap jumped out of the group under the pointer. This says where such a place goes: into the
    /// folder whose card holds `pointerY` as drawn (the innermost one), at the end nearer the pointer. `plan` and
    /// `frames` are the list as drawn, `items` each row's item, and `inside(folder)` says whether the place found is on
    /// that folder already (in it or in a folder in it). nil keeps the place found: no card holds the pointer, or the
    /// place is on it.
    public static func keep(pointerY y: CGFloat, plan: SidebarFolderCards.Plan, frames: [CGRect], items: [UUID?],
                            inside: (UUID) -> Bool) -> Kept? {
        var holder: (card: SidebarFolderCards.Card, frame: CGRect)?
        for card in plan.cards {
            let f = SidebarFolderCards.frame(of: card, rows: frames, area: .zero, indent: 0)
            guard f.height > 0, y >= f.minY, y < f.maxY, card.level >= (holder?.card.level ?? 0) else { continue }
            holder = (card, f)
        }
        guard let holder, items.indices.contains(holder.card.first), let folder = items[holder.card.first],
              !inside(folder) else { return nil }
        return Kept(folder: folder, end: y - holder.frame.minY < holder.frame.maxY - y ? .top : .bottom)
    }

    /// Per the Dia clip in #2051: a drop into the space between two consecutive open folders' cards lands between them
    /// at their parent's level (before the second card's folder), not inside either folder or at the end of the list.
    /// The 6 pt space between two adjacent cards holds no row at rest, and once the gap opens there it covers what was
    /// one of the folders' rows at rest; when the dragged rows came from above the second card, removing
    /// `SidebarFolderCards.between` also pulls that card up by `between` (5 pt), so a pointer left in the lower part of
    /// that space would otherwise land on the second card's top pad on the next tick.
    ///
    /// Returns the second card's folder id when `pointerY` falls in the space between two consecutive cards at the same
    /// level as drawn (adjacent, or separated only by the gap at `gap`), nil otherwise. `restTop` gives a folder's card
    /// top at rest (`restRow.minY - pad`) so a card pulled up by `between` when the gap opens above it keeps the drop
    /// between the cards until the pointer crosses where its top was.
    ///
    /// With the gap open between the two cards, Dia 1.62.2 keeps the drop between them only in the middle of that room:
    /// `intoAbove` under the upper card goes into the upper folder's end, and `intoBelow(group:)` above the lower card
    /// into the lower folder at its top (`group`: a folder is dragged). Those bands give nil, so the rows at rest and
    /// `keep` take the drop there. The room at rest keeps no band, so the still pointer that opened the gap keeps it:
    /// from above it is the gap's bottom, held up to `restTop`, and from below its top, where the upper card stays.
    public static func between(pointerY y: CGFloat, plan: SidebarFolderCards.Plan, frames: [CGRect], items: [UUID?],
                               gap: Int? = nil, group: Bool = false, restTop: (UUID) -> CGFloat? = { _ in nil }) -> UUID? {
        var prevByLevel: [Int: SidebarFolderCards.Card] = [:]
        for card in plan.cards {
            let prev = prevByLevel[card.level]
            prevByLevel[card.level] = card
            guard let prev else { continue }
            let hasGap = card.first == prev.last + 2 && gap == prev.last + 1
            guard card.first == prev.last + 1 || hasGap else { continue }
            guard items.indices.contains(card.first), let folder = items[card.first] else { continue }
            let above = SidebarFolderCards.frame(of: prev, rows: frames, area: .zero, indent: 0)
            let below = SidebarFolderCards.frame(of: card, rows: frames, area: .zero, indent: 0)
            guard above.height > 0, below.height > 0 else { continue }
            var lo = above.maxY, hi = below.minY
            if hasGap, let rest = restTop(folder), rest > below.minY {
                lo += intoAbove
                hi = min(rest, below.minY + SidebarFolderCards.between)
            } else if hasGap {
                hi -= intoBelow(group: group)
            }
            if y >= lo, y < hi { return folder }
        }
        return nil
    }

    /// Dia 1.62.2, measured 19 Dec 2026, a group dragged down out of the end of an open group to the next open group:
    /// once the gap is open between the two cards, this far under the upper card as drawn goes into the upper group's end.
    public static let intoAbove: CGFloat = 6
    /// Dia 1.62.2, measured the same day with a group and with a tab dragged down: the band above the lower card as drawn
    /// that goes into the lower group at its top, 6 pt for a dragged group and 4 pt for a tab.
    public static func intoBelow(group: Bool) -> CGFloat { group ? 6 : 4 }

    /// The rows a drag lifts out of the list, in order: each dragged item's row and the rows under it. Picked tabs
    /// leave together.
    public static func lifted(_ items: Set<UUID>, rows: [Row]) -> [Int] {
        var out: [Int] = []
        var i = 0
        while i < rows.count {
            guard let item = rows[i].item, items.contains(item) else { i += 1; continue }
            let taken = block(of: i, rows: rows)
            out.append(contentsOf: taken)
            i = taken.upperBound
        }
        return out
    }

    /// Where the gap is while the drop would leave the rows where they are: where the first lifted row was. A drag from
    /// another list lifts none here and has no place of its own.
    public static func ownPlace(lifted: [Int], rows: [Row]) -> Place? {
        guard let first = lifted.first else { return nil }
        return Place(before: first, depth: rows[first].depth ?? 0)
    }

    /// The list in the order drawn, as indexes of the list at rest, nil for the gap: the lifted rows leave, the rows
    /// after them close up, and the gap opens at `place`, unless a drop box there is the room (Place.box).
    public static func order(count: Int, lifted: [Int], place: Place) -> [Int?] {
        let gone = Set(lifted)
        var out: [Int?] = []
        out.reserveCapacity(count - gone.count + 1)
        var opened = place.box
        for i in 0..<count where !gone.contains(i) {
            if !opened && i >= place.before {
                out.append(nil)
                opened = true
            }
            out.append(i)
        }
        if !opened { out.append(nil) }
        return out
    }

    /// Up to this many picked items drag as Dia's do: they leave the list, and the gap is as tall as all of them. More
    /// fold into one stack, as Arc's do, and the gap is one row tall, so a drag of a hundred tabs moves the list by one
    /// row, not by a hundred.
    public static let foldAfter = 4

    /// Whether a drag of `count` items folds them into one stack with a gap one row tall.
    public static func folds(_ count: Int) -> Bool { count > foldAfter }

    /// How a drag over the sidebar looks. `gap`: Dia's gap opens where the drag lands and the rows move apart; else the
    /// rows stay in place and Arc's line shows where it lands. `stack`: the items float as one stack with their count
    /// (`stack(row:count:label:)`) and its words (`stackTitle`); else the row floats alone.
    public struct Look: Equatable, Sendable {
        public var gap: Bool
        public var stack: Bool

        public init(gap: Bool, stack: Bool) {
            self.gap = gap; self.stack = stack
        }
    }

    /// The look of a drag of `count` items, by Settings ▸ Tabs ▸ "Open folders on cards" (`cards`). On cards it is Dia's
    /// gap; off them the sidebar is Arc's list, so the rows stay in place under Arc's line. Picked tabs float as one
    /// stack with their count either way, as Arc's and Dia's do. A link dragged in from a page (`link`) keeps Arc's line
    /// on cards too, and floats alone.
    public static func look(count: Int, cards: Bool, link: Bool = false) -> Look {
        Look(gap: cards && !link, stack: count > 1 && !link)
    }

    /// How tall the gap is: the room the lifted rows took at rest, from the top of the first to the bottom of the last
    /// of each run, with the pads of the cards the run opens and closes (an open group's whole box). A tab's is its
    /// row, so with the 1 pt above it the gap is Dia's 41 pt pitch. The last tab of an open group leaves the group's pad
    /// with the group. A drag from another list lifts nothing here and opens one row, and so does a drag of `items`
    /// that folds into one stack.
    public static func height(lifted: [Int], frames: [CGRect], plan: SidebarFolderCards.Plan, spacing: CGFloat,
                              row: CGFloat, items: Int = 1) -> CGFloat {
        guard !lifted.isEmpty, !folds(items) else { return row }
        var runs: [ClosedRange<Int>] = []
        for i in lifted {
            if let last = runs.last, last.upperBound + 1 == i { runs[runs.count - 1] = last.lowerBound...i } else { runs.append(i...i) }
        }
        var total = spacing * CGFloat(runs.count - 1)
        for run in runs where frames.indices.contains(run.upperBound) {
            let above = plan.above.indices.contains(run.lowerBound) ? plan.above[run.lowerBound] : 0
            let closes = plan.cards.filter { run.contains($0.first) && $0.last == run.upperBound }.count
            total += frames[run.upperBound].maxY + SidebarFolderCards.pad * CGFloat(closes) - (frames[run.lowerBound].minY - above)
        }
        return total
    }

    /// How far a closed folder's box grows down while the gap is in it: the gap and the space above it, so the box
    /// ends as far above the next row as a row's own fill does. Dia's closed group's box grows by its 41 pt pitch.
    public static func boxGrowth(gap: CGFloat, spacing: CGFloat) -> CGFloat { gap + spacing }

    /// Dia's floating row, y down as in the sidebar's list: `height` tall (`floatingHeight`), its middle `lift` above
    /// the pointer, in the width and indent of the level where it will land, the gap's row `depth` levels in, so it
    /// starts where that level's rows start their fill.
    public static func floatingFrame(gap: CGRect, depth: Int, indent: CGFloat, height: CGFloat, pointerY: CGFloat) -> CGRect {
        let x = gap.minX + CGFloat(depth) * indent
        return CGRect(x: x, y: pointerY - lift - height / 2, width: max(0, gap.maxX - x), height: height)
    }

    /// How tall Dia's floating row is for rows `row` tall: Dia's is 38 pt on its 41 pt pitch, as tall as its row's fill
    /// at rest. On Cra's 40 pt row and 1 pt spacing that is the row less 1 pt at its top and bottom, 2 pt taller than
    /// Cra's own fill, which sits 2 pt in.
    public static func floatingHeight(row: CGFloat) -> CGFloat { max(0, row - 2) }

    /// A drag of several items floats them as one stack with their count, as Arc and Dia show a drag of picked tabs:
    /// the floating row in front, one card behind it, two once the items fold (`folds`), each `stackStep` further right
    /// and down, and the count in a badge on the row's top right corner, `badgeOut` past it. In points, y down, from the
    /// floating row's top left: `frame` is the whole picture around the row, `cards` the cards behind it, back first.
    public struct Stack: Equatable, Sendable {
        public var frame: CGRect
        public var cards: [CGRect]
        public var badge: CGRect

        public init(frame: CGRect, cards: [CGRect], badge: CGRect) {
            self.frame = frame; self.cards = cards; self.badge = badge
        }
    }

    public static let stackStep: CGFloat = 4
    public static let badgeHeight: CGFloat = 18
    public static let badgeOut: CGFloat = 6

    /// The stack of `count` items around a floating row `row` big, its count's digits `label` wide. A badge is round
    /// for one digit and grows for more. nil for one item, which floats its row alone.
    public static func stack(row: CGSize, count: Int, label: CGFloat) -> Stack? {
        guard count > 1 else { return nil }
        let front = CGRect(origin: .zero, size: row)
        let cards = (1...(folds(count) ? 2 : 1)).reversed().map { k in
            front.offsetBy(dx: CGFloat(k) * stackStep, dy: CGFloat(k) * stackStep)
        }
        let width = max(badgeHeight, label.rounded(.up) + 10)
        let badge = CGRect(x: row.width + badgeOut - width, y: -badgeOut, width: width, height: badgeHeight)
        return Stack(frame: cards.reduce(front.union(badge)) { $0.union($1) }, cards: cards, badge: badge)
    }

    /// The words a stack's row shows in its title's place, for the picked items' titles in list order, the order they
    /// land in: up to `foldAfter` it names each, "B, C, D"; once they fold it names the first and counts the rest,
    /// "B and 11 more", as a pull request's card counts the failing checks it leaves out. nil for one item, which shows
    /// its own title.
    public static func stackTitle(_ titles: [String]) -> String? {
        guard titles.count > 1 else { return nil }
        guard folds(titles.count) else { return titles.joined(separator: ", ") }
        return L10n.tr("\(titles[0]) and \(titles.count - 1) more")
    }

    /// The widths the floating row's fill can take while the gap moves, widest first, each once, so the row can be
    /// drawn at each when the drag starts. `width` is a top-level row's, and the list's rows go `maxDepth` levels in.
    /// A gap `depth` levels in sits a pad in on each side per open folder around it (SidebarFolderCards): `depth` of
    /// them inside open folders, one fewer under a closed folder, which opens no card. Its fill starts `depth` indents
    /// in. The gap can open one level deeper than the deepest row, in a closed or an empty folder there.
    public static func fillWidths(width: CGFloat, maxDepth: Int, indent: CGFloat) -> [CGFloat] {
        var out: [CGFloat] = []
        for depth in 0...max(0, maxDepth + 1) {
            for cards in Set([max(0, depth - 1), depth]) {
                let w = width - 2 * SidebarFolderCards.pad * CGFloat(cards) - CGFloat(depth) * indent
                if w > 0, !out.contains(w) { out.append(w) }
            }
        }
        return out.sorted(by: >)
    }

    /// The widths the floating row's fill can take in every list the drag can go on into, widest first, each once (half
    /// a point apart at least): each Space's list and each window's, `width` its top-level row's and `maxDepth` how far
    /// its rows go in (fillWidths(width:maxDepth:indent:)). The list under the pointer floats the row at its own gap's
    /// level, so the row is drawn at all of them when the drag starts.
    public static func fillWidths(lists: [(width: CGFloat, maxDepth: Int)], indent: CGFloat) -> [CGFloat] {
        var out: [CGFloat] = []
        for list in lists {
            for w in fillWidths(width: list.width, maxDepth: list.maxDepth, indent: indent) where !out.contains(where: { abs($0 - w) < 0.5 }) {
                out.append(w)
            }
        }
        return out.sorted(by: >)
    }
}
