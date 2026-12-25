import Foundation

/// ⌘-click and ⇧-click over the sidebar's rows, folders with tabs (#1972). Cra picked only tabs: a folder's row opened
/// or closed on a ⌘- or ⇧-click, and a range ran over the tab rows of Pinned and Today together.
///
/// The rules are SidebarRowPicks.click's; what an action on the picks takes is `acted`.
public enum SidebarRowPicks {
    /// A row a click can pick, in sidebar order: a tab, or a folder (`folder`), in Pinned (`pinned`) or Today.
    public struct Row: Equatable, Sendable {
        public var id: UUID
        public var pinned: Bool
        public var folder: Bool

        public init(id: UUID, pinned: Bool, folder: Bool = false) {
            self.id = id
            self.pinned = pinned
            self.folder = folder
        }
    }

    /// The picks and where the next ⇧-click range starts.
    public struct State: Equatable, Sendable {
        public var picks: Set<UUID>
        public var anchor: UUID?

        public init(picks: Set<UUID> = [], anchor: UUID? = nil) {
            self.picks = picks
            self.anchor = anchor
        }
    }

    /// What a click on a folder's row does with ⌘ or ⇧ held: picks it (⇧: the range up to it), as on a tab; nil, a plain
    /// click, opens or closes it.
    public static func picks(command: Bool, shift: Bool) -> Bool? { command || shift ? shift : nil }

    /// A ⌘-click (`range` false) or ⇧-click (`range` true) on `id`, one of `rows`, with `open` the open tab.
    ///
    /// Arc 1.178.1, measured with ⌘/⇧-clicks in a real sidebar on 18 Dec 2026, read over AX and from captures:
    /// - The open tab joins the picks when they start, a ⌘-click on a folder too, the open tab in Today and the folder in
    ///   Pinned as well.
    /// - ⌘ toggles the row and makes it the anchor. (Arc's ⌘ on the open tab does nothing; Cra's lets it go, as before.)
    /// - ⇧ picks from the anchor, or the open tab, to the row, as AppKit's lists extend a selection: the run of picks
    ///   the anchor is in is let go first, so a second ⇧-click moves the range's end and an earlier pick next to the
    ///   anchor goes. The anchor stays. The open tab stays picked.
    /// - A range never crosses between Pinned and Today: a ⇧-click with the anchor or open tab in the other section
    ///   lets the anchor's run go and adds nothing (the issue thought it ran from the top of Pinned; Arc 1.178.1 picks
    ///   nothing there).
    public static func click(_ id: UUID, range: Bool, rows: [Row], state: State, open: UUID?) -> State {
        var s = state
        guard let clicked = rows.first(where: { $0.id == id }) else { return s }
        let openRow = open.flatMap { o in rows.first { $0.id == o } }
        if s.picks.isEmpty, let openRow { s.picks = [openRow.id] }
        let start = (s.anchor ?? openRow?.id).flatMap { a in rows.firstIndex { $0.id == a } }
        guard range, let start else {
            if s.picks.contains(id) { s.picks.remove(id) } else { s.picks.insert(id) }
            s.anchor = id
            return s
        }
        // The anchor's run: the picks next to it, without a break, in its section.
        let section = rows[start].pinned
        var lo = start, hi = start
        while lo > 0, rows[lo - 1].pinned == section, s.picks.contains(rows[lo - 1].id) { lo -= 1 }
        while hi < rows.count - 1, rows[hi + 1].pinned == section, s.picks.contains(rows[hi + 1].id) { hi += 1 }
        if s.picks.contains(rows[start].id) { s.picks.subtract(rows[lo...hi].map(\.id).filter { $0 != openRow?.id }) }
        guard clicked.pinned == section, let end = rows.firstIndex(where: { $0.id == id }) else { return s }
        s.picks.formUnion(rows[min(start, end)...max(start, end)].map(\.id))
        return s
    }

    /// What an action on the picks takes, in sidebar order (`order`, the rows listed): each picked row once, and a row
    /// inside a picked folder goes with its folder, not on its own. `folders` gives the folders a row sits in.
    public static func acted(_ picks: Set<UUID>, order: [UUID], folders: (UUID) -> [UUID]) -> [UUID] {
        order.filter { id in picks.contains(id) && !folders(id).contains(where: picks.contains) }
    }

    /// What an action on row `id` takes: every picked row (`acted`) when it is one of several picks, else the row alone.
    /// It never leaves the row itself out, or its folder when that is picked. A pick can still be drawn while no longer
    /// among the rows a click picks: the open tab stays under its folder when the folder closes. With every pick in
    /// there, a right-click on it found nothing to act on, and its menu asked for the first of none
    /// (crash-picked-row-not-listed, 1.0.4).
    public static func acted(on id: UUID, picks: Set<UUID>, order: [UUID], folders: (UUID) -> [UUID]) -> [UUID] {
        guard picks.count > 1, picks.contains(id) else { return [id] }
        let rows = acted(picks, order: order, folders: folders)
        return rows.contains(id) || folders(id).contains(where: rows.contains) ? rows : rows + [id]
    }

    /// How a row draws while rows are picked.
    public enum Look: Equatable, Sendable {
        /// The open tab's white (the palette's selected fill), lifted.
        case open
        /// A picked row that isn't the open tab: Arc's pick fill (`fill`).
        case picked
        /// Neither: clear, or the hover fill under the pointer.
        case plain
    }

    /// How a row draws: `picked` among the picks, `open` the open tab, `picking` while any row is picked. Arc 1.178.1
    /// draws picked rows with its pick fill and keeps the open tab white (Victor decided 18 Dec 2026 to match Arc; every
    /// pick drew the open tab's white). Cra's ⌘ on the open tab lets it go, and it then draws as a row not picked.
    public static func look(picked: Bool, open: Bool, picking: Bool) -> Look {
        guard picking else { return open ? .open : .plain }
        return picked ? (open ? .open : .picked) : .plain
    }

    /// A pick fill: black (`white` false) or white at `alpha` over the sidebar.
    public struct Fill: Equatable, Sendable {
        public var white: Bool
        public var alpha: Double

        public init(white: Bool, alpha: Double) {
            self.white = white
            self.alpha = alpha
        }
    }

    /// A picked row's fill, `dark` over a dark sidebar. Arc 1.178.1, read from the raw bytes of window captures on 18 Dec
    /// 2026 (the same pixels before and after the pick): over a light theme 10.0 % black on every channel, over a dark
    /// one about 10 % white (each channel +21 over 37/37/55, 0.096 to 0.100). The pointer over a picked row changes
    /// nothing in either; a row not picked darkens 4.7 % under it (light).
    public static func fill(dark: Bool) -> Fill { .init(white: dark, alpha: 0.1) }
}
