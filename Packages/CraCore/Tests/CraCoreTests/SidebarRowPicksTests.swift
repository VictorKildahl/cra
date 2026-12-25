import CraCore
import Foundation
import Testing

/// ⌘-click and ⇧-click pick folders with tabs, as in Arc (GitHub #1972). Cra picked only tabs: ⌘ or ⇧ on a folder's
/// row opened or closed it, and a range ran over Pinned and Today together. The rows are Arc 1.178.1's as measured on
/// 18 Dec 2026 in a real sidebar: pinned tabs K, P (open), U, G, then the closed folders A, D, N, T, C, App, then
/// Today's tabs T1, T2.
struct SidebarRowPicksTests {
    let k = UUID(), p = UUID(), u = UUID(), g = UUID()
    let a = UUID(), d = UUID(), n = UUID(), t = UUID(), c = UUID(), app = UUID()
    let t1 = UUID(), t2 = UUID()

    var rows: [SidebarRowPicks.Row] {
        [k, p, u, g].map { .init(id: $0, pinned: true) }
            + [a, d, n, t, c, app].map { .init(id: $0, pinned: true, folder: true) }
            + [t1, t2].map { .init(id: $0, pinned: false) }
    }

    /// Clicks in turn, from no picks: "c" ⌘, "s" ⇧.
    func clicks(_ steps: [(String, UUID)], open: UUID) -> Set<UUID> {
        var state = SidebarRowPicks.State()
        for (kind, id) in steps { state = SidebarRowPicks.click(id, range: kind == "s", rows: rows, state: state, open: open) }
        return state.picks
    }

    /// ⌘ on a folder picks it, and the open tab with it, as a tab's ⌘ does. It used to open or close the folder.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func commandPicksAFolderWithTheOpenTab() {
        #expect(clicks([("c", d)], open: p) == [p, d])
        #expect(clicks([("c", d), ("c", n)], open: p) == [p, d, n])
        #expect(clicks([("c", d), ("c", n), ("c", n)], open: p) == [p, d], "a second ⌘ lets it go")
        // The open tab in Today joins a pinned folder's pick too (Arc: Dashboard and The Internet).
        #expect(clicks([("c", d)], open: t1) == [t1, d])
    }

    /// ⇧ with nothing else picked runs from the open tab, over tabs and folders alike, up or down.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func shiftRunsFromTheOpenTabOverFolders() {
        #expect(clicks([("s", a)], open: p) == [p, u, g, a])
        #expect(clicks([("s", k)], open: p) == [k, p])
        #expect(clicks([("c", k), ("s", d)], open: t1) == [t1, k, p, u, g, a, d])
    }

    /// ⇧ after ⌘-picks runs from the last ⌘-clicked row; a pick away from that row stays (Arc: Kildash, then Dashboard,
    /// then ⇧ App keeps Kildash).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func shiftRunsFromTheAnchor() {
        #expect(clicks([("c", k), ("c", d), ("s", app)], open: p) == [k, p, d, n, t, c, app])
    }

    /// A second ⇧ moves the range's end: the rows of the first range past it go (Arc: ⇧ App, then ⇧ Netfinder).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func aSecondShiftMovesTheEnd() {
        #expect(clicks([("c", k), ("c", d), ("s", app), ("s", n)], open: p) == [k, p, d, n])
    }

    /// The run of picks the anchor is in goes before the range is picked, as in AppKit's lists, but the open tab stays
    /// (Arc: ⌘ Dashboard, ⌘ Netfinder, ⇧ App let Dashboard go; ⌘ Umami, ⇧ Github let Kildash go and kept Phantom).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func theAnchorsRunGoesFirst() {
        #expect(clicks([("c", d), ("c", n), ("s", app)], open: p) == [p, n, t, c, app])
        #expect(clicks([("c", k), ("c", d), ("c", n), ("c", u), ("s", g)], open: p) == [p, u, g, d, n])
    }

    /// A range never crosses between Pinned and Today: the anchor's run goes and nothing is added. The issue thought ⇧
    /// on a pinned folder with a Today tab open picked from the top of Pinned; Arc 1.178.1 picks nothing there.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func aRangeStaysInItsSection() {
        #expect(clicks([("s", t2)], open: p) == [p], "pinned tab open, ⇧ on a Today tab")
        #expect(clicks([("s", d)], open: t1) == [t1], "Today tab open, ⇧ on a pinned folder")
        #expect(clicks([("c", d), ("s", t2)], open: t1) == [t1], "⌘ Dashboard, ⇧ on the other Today tab")
        #expect(clicks([("c", t2), ("s", app)], open: p) == [p], "⌘ a Today tab, ⇧ on a pinned folder")
        #expect(clicks([("s", t2)], open: t1) == [t1, t2], "in Today a range runs as in Pinned")
    }

    /// A folder's ⌘ or ⇧ picks; a plain click opens or closes it and leaves the picks alone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func modifiersPickAFolder() {
        #expect(SidebarRowPicks.picks(command: true, shift: false) == false)
        #expect(SidebarRowPicks.picks(command: false, shift: true) == true)
        #expect(SidebarRowPicks.picks(command: true, shift: true) == true)
        #expect(SidebarRowPicks.picks(command: false, shift: false) == nil)
    }

    /// An action on the picks takes them in sidebar order, a tab inside a picked folder with its folder only.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func actionsTakeAFoldersTabsWithIt() {
        let inside = UUID(), deeper = UUID(), sub = UUID()
        let order = [k, p, d, inside, sub, deeper, n, t1]
        let folders: (UUID) -> [UUID] = { id in
            switch id {
            case inside, sub: [self.d]
            case deeper: [self.d, sub]
            default: []
            }
        }
        #expect(SidebarRowPicks.acted([t1, d, inside, deeper, k], order: order, folders: folders) == [k, d, t1])
        #expect(SidebarRowPicks.acted([inside, n], order: order, folders: folders) == [inside, n])
        #expect(SidebarRowPicks.acted([UUID(), p], order: order, folders: folders) == [p], "a pick no longer listed is left out")
    }

    /// crash-picked-row-not-listed (1.0.4): two tabs picked in a folder, then the folder closed. The open tab stays drawn
    /// under it, still picked, but isn't a row a click picks any more, and a right-click on it acted on nothing.
    @Test(.bug(id: "crash-picked-row-not-listed"))
    func anActionOnAPickedRowAlwaysTakesThatRow() {
        let folder = UUID(), open = UUID(), other = UUID(), today = UUID(), plain = UUID()
        let folders: (UUID) -> [UUID] = { $0 == open || $0 == other ? [folder] : [] }
        func acted(on id: UUID, _ picks: Set<UUID>, _ order: [UUID]) -> [UUID] {
            SidebarRowPicks.acted(on: id, picks: picks, order: order, folders: folders)
        }
        // The folder open: both, from either row. Closed: the row clicked, never none.
        #expect(acted(on: open, [open, other], [folder, open, other, today]) == [open, other])
        #expect(acted(on: open, [open, other], [folder, today]) == [open])
        // Another pick still listed goes along with it.
        #expect(acted(on: open, [open, other, today], [folder, today]) == [today, open])
        // The folder picked too: the row goes with it, not twice.
        #expect(acted(on: open, [open, folder], [folder, today]) == [folder])
        // Not one of several picks: the row alone.
        #expect(acted(on: plain, [open, other], [folder, open, other, plain]) == [plain])
        #expect(acted(on: open, [open], [folder, open]) == [open])
    }

    /// Picked rows other than the open tab draw Arc's pick fill and the open tab stays white, as in Arc 1.178.1; every
    /// pick drew the open tab's white. Victor decided 18 Dec to match Arc. ⌘ on the open tab still lets it go (Cra's
    /// rule, locked by sidebar-split-drop-ends-picks): it then draws as a row not picked.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func pickedRowsTakeArcsFillAndTheOpenTabStaysWhite() {
        #expect(SidebarRowPicks.look(picked: true, open: false, picking: true) == .picked)
        #expect(SidebarRowPicks.look(picked: true, open: true, picking: true) == .open)
        #expect(SidebarRowPicks.look(picked: false, open: false, picking: true) == .plain)
        #expect(SidebarRowPicks.look(picked: false, open: true, picking: true) == .plain, "the open tab let go with ⌘")
        #expect(SidebarRowPicks.look(picked: false, open: true, picking: false) == .open)
        #expect(SidebarRowPicks.look(picked: false, open: false, picking: false) == .plain)
    }

    /// Arc's pick fill, measured in Arc 1.178.1 on 18 Dec 2026: 10 % black over a light sidebar, 10 % white over a dark
    /// one, the same under the pointer. Every pick drew the open tab's white (74 % white light, 13 % white dark).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1972"))
    func aPickedRowsFillIsArcs() {
        #expect(SidebarRowPicks.fill(dark: false) == .init(white: false, alpha: 0.1))
        #expect(SidebarRowPicks.fill(dark: true) == .init(white: true, alpha: 0.1))
    }
}
