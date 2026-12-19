import CoreGraphics

/// Folder cards (GitHub #971, after Dia), Cra's own and off by default (Settings ▸ Tabs ▸ Sidebar ▸ "Open folders on
/// cards"): an open folder and everything listed under it sit on a rounded card (Dia's tab group card: a faint fill and
/// a hairline edge), and a folder open inside it on a card of its own. Arc draws open folders flat.
///
/// The plan says, for the sidebar's rows in order, where each card starts and ends, how far in each row sits (a pad
/// per card it is on) and the room added above a folder that opens a card and below the last row of one, so a card's
/// edge never touches the row next to it, and `between` more where one card ends and the next starts.
public enum SidebarFolderCards {
    /// Between a card's edge and the rows on it, on each side, in points.
    public static let pad: CGFloat = 4
    /// A card's corner radius at the outside; a card inside another rounds `pad` less, so the curves stay parallel.
    public static let radius: CGFloat = 10
    /// Room added under a card that a card starts right after, on top of the rows' spacing, so two open folders one
    /// after the other (or side by side on a card) are two cards and not one long one. With the rows' 1 pt, the two
    /// cards' edges are 6 pt apart, Dia 1.60.1's room between two tab group cards (12 px at 2x, Discussion #1511).
    public static let between: CGFloat = 5

    public struct Card: Equatable, Sendable {
        /// The folder's row and the last row on the card.
        public var first: Int
        public var last: Int
        /// 0 for a card on the sidebar, 1 for one on that card, and so on.
        public var level: Int
        /// How many pads under `last` the card's bottom edge is: 1, plus one per card inside it ending on the same row.
        public var bottomPads: Int

        public init(first: Int, last: Int, level: Int, bottomPads: Int) {
            self.first = first; self.last = last; self.level = level; self.bottomPads = bottomPads
        }

        public var cornerRadius: CGFloat { SidebarFolderCards.cornerRadius(level: level) }
    }

    /// The corner radius of a card `level` cards deep: `pad` less per level, so the curves stay parallel, and never
    /// under 4 pt. `roundness` (Settings ▸ Design ▸ Sidebar ▸ Tab size ▸ Corners) scales the outside card's corner and that floor;
    /// the cards inside stay concentric with it.
    public static func cornerRadius(level: Int, roundness: CornerRoundness = .arc) -> CGFloat {
        max(roundness.radius(arc: 4), CornerRoundness.concentric(outer: roundness.radius(arc: radius), inset: CGFloat(level) * pad))
    }

    /// A folder's or a group's row, for `opens`: open or closed, and the color saved on it, nil for none.
    public struct Folder: Equatable, Sendable {
        public var expanded: Bool
        public var color: GroupColor?

        public init(expanded: Bool, color: GroupColor?) {
            self.expanded = expanded; self.color = color
        }
    }

    /// Per row, whether it opens a card (`plan`'s `open`), as Dia 1.60 draws its tab groups (GitHub #2055, the reporter's
    /// captures): a group on no card opens one when it is open, and when it is closed with a loaded tab in sight under
    /// it, which then sits on the card with it; closed with none it is a plain row. A group on a card opens one of its
    /// own only when it has a color of its own other than that card's; else it is a plain row on its parent's card.
    /// `folders[i]` is nil for a row that is no folder or group; rows under a group are the ones after it that are deeper.
    public static func opens(depths: [Int?], folders: [Folder?]) -> [Bool] {
        let n = depths.count
        var out = Array(repeating: false, count: n)
        var cards: [(depth: Int, color: GroupColor)] = []
        for i in 0..<n {
            guard let d = depths[i] else { cards.removeAll(); continue }
            while let top = cards.last, top.depth >= d { cards.removeLast() }
            guard i < folders.count, let f = folders[i] else { continue }
            let tabInSight = i + 1 < n && (depths[i + 1].map { $0 > d } ?? false)
            guard f.expanded || tabInSight else { continue }
            if let around = cards.last?.color {
                guard let own = f.color, own != around else { continue }
            }
            out[i] = true
            cards.append((d, f.color ?? .neutral))
        }
        return out
    }

    public struct Plan: Equatable, Sendable {
        public var cards: [Card] = []
        /// Per row: room added above it, below it, and how far in it sits on each side.
        public var above: [CGFloat] = []
        public var below: [CGFloat] = []
        public var inset: [CGFloat] = []

        public init(cards: [Card] = [], above: [CGFloat] = [], below: [CGFloat] = [], inset: [CGFloat] = []) {
            self.cards = cards; self.above = above; self.below = below; self.inset = inset
        }
    }

    /// `depths[i]`: row i's nesting in the list (0 at the top level), nil for a row that belongs to no folder (the
    /// divider, New Tab). `open[i]`: row i is a folder whose rows follow it. Rows under a folder are the ones after it
    /// that are deeper than it; `opens` says which rows open one.
    public static func plan(depths: [Int?], open: [Bool]) -> Plan {
        let n = depths.count
        var plan = Plan(cards: [], above: Array(repeating: 0, count: n), below: Array(repeating: 0, count: n),
                        inset: Array(repeating: 0, count: n))
        var stack: [(first: Int, depth: Int)] = []

        @discardableResult
        func close(while ends: (Int) -> Bool, at last: Int) -> Int {
            var closed = 0
            while let top = stack.last, ends(top.depth) {
                stack.removeLast()
                closed += 1
                plan.cards.append(Card(first: top.first, last: last, level: stack.count, bottomPads: closed))
            }
            if closed > 0, last >= 0 { plan.below[last] += pad * CGFloat(closed) }
            return closed
        }

        for i in 0..<n {
            guard let d = depths[i] else {
                close(while: { _ in true }, at: i - 1)
                continue
            }
            let ended = close(while: { $0 >= d }, at: i - 1)
            if i < open.count, open[i] {
                // A card ended on the row above, at the level this one takes: keep the two apart.
                if ended > 0 { plan.below[i - 1] += between }
                stack.append((i, d))
                plan.above[i] += pad
            }
            plan.inset[i] = pad * CGFloat(stack.count)
        }
        close(while: { _ in true }, at: n - 1)
        plan.cards.sort { ($0.first, $0.level) < ($1.first, $1.level) }
        return plan
    }

    /// A card's frame from its rows' laid-out frames (y down, as the sidebar's list): `area` is the rows' full width,
    /// `indent` a nested row's step in. A card inside another starts where its parent's rows start their fill, a pad
    /// and an indent further in per level, so the cards step in as the folders' rows do; on the right it ends a pad in
    /// per level, with its rows. Dia 1.58.1 starts a group inside a group the same way: under its parent's tabs, one
    /// level in, and a little inside on the right (a 2x capture, 3 Dec 2026).
    public static func frame(of card: Card, rows: [CGRect], area: CGRect, indent: CGFloat) -> CGRect {
        guard rows.indices.contains(card.first), rows.indices.contains(card.last) else { return .zero }
        let left = CGFloat(card.level) * (pad + indent)
        let right = CGFloat(card.level) * pad
        let top = rows[card.first].minY - pad
        let bottom = rows[card.last].maxY + CGFloat(card.bottomPads) * pad
        return CGRect(x: area.minX + left, y: top, width: max(0, area.width - left - right), height: max(0, bottom - top))
    }
}
