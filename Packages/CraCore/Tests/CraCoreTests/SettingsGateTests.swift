import CraCore
import Foundation
import Testing

/// Settings decluttered (Victor, 10 Dec 2026): rows that do nothing unless another setting is on show only then,
/// two-switch pairs became one menu, Margin and Edge to edge one slider, and since Pacct's layout (11 Dec 2026) no
/// page is a wall of switches.
struct SettingsGateTests {
    private func state(_ change: (inout AppSettings) -> Void = { _ in }, agents: Bool = false) -> SettingsGate.State {
        var s = AppSettings()
        change(&s)
        return SettingsGate.State(settings: s, localAgents: agents)
    }

    /// Each gated row is a real row in the index, and what it hangs on is a row or section on the page a search
    /// goes to while the row is hidden (its own, or the gate's parentPlace), so the search can light it.
    @Test(arguments: SettingsGate.allCases)
    func gatesNameRealRows(gate: SettingsGate) throws {
        let row = try #require(SettingsIndex.entries.first { $0.title == gate.title && $0.marked }, "\(gate.title) is a row")
        let place = gate.parentPlace ?? row.place
        let there = SettingsIndex.entries.filter { $0.place == place }
        #expect(there.contains { $0.target == gate.parent || $0.section == gate.parent },
                "\(gate.parent) is on \(place.name) for \(gate.title)")
    }

    /// With defaults, the rows whose setting is on by default show, the others wait.
    @Test func defaults() {
        let open = Set(SettingsGate.allCases.filter { $0.isOpen(state()) })
        #expect(open == [.peekInEveryTab, .playerTint, .playerArtwork, .playerGradient, .blockLists])
    }

    @Test func eachGateFollowsItsSetting() {
        #expect(SettingsGate.siteIconsOnFolders.isOpen(state { $0.folderCards = true }))
        #expect(!SettingsGate.siteIconsOnFolders.isOpen(state { $0.folderCards = false }))
        #expect(SettingsGate.roundedCorners.isOpen(state { $0.edgeToEdgeContent = true }))
        #expect(!SettingsGate.roundedCorners.isOpen(state { $0.edgeToEdgeContent = false }))
        for gate in [SettingsGate.toolbarFullURL, .toolbarSuggestions, .toolbarAutoHide] {
            #expect(gate.isOpen(state { $0.addressBarPlacement = .toolbar }))
            #expect(!gate.isOpen(state { $0.addressBarPlacement = .sidebar }))
        }
        #expect(SettingsGate.sitesKeptLight.isOpen(state { $0.darkenWebsites = true }))
        #expect(!SettingsGate.sitesKeptLight.isOpen(state { $0.darkenWebsites = false }))
        #expect(!SettingsGate.peekInEveryTab.isOpen(state { $0.peekLinksToOtherSites = false }))
        #expect(!SettingsGate.playerTint.isOpen(state { $0.sidebarPlayer = false }))
        #expect(!SettingsGate.playerArtwork.isOpen(state { $0.sidebarPlayer = false }))
        #expect(!SettingsGate.playerGradient.isOpen(state { $0.sidebarPlayer = false }))
        #expect(SettingsGate.agentGlow.isOpen(state(agents: true)))
        #expect(!SettingsGate.agentGlow.isOpen(state(agents: false)))
        #expect(SettingsGate.agentShowsWork.isOpen(state(agents: true)))
        #expect(!SettingsGate.agentShowsWork.isOpen(state(agents: false)))
    }

    /// Every row under "What agents may do" hides when local agents are off, so each must have a gate.
    @Test func everyAgentAccessRowHasAGate() throws {
        let rows = SettingsIndex.entries.filter { $0.page == .agents && $0.section == "What agents may do" && $0.marked }
        #expect(!rows.isEmpty)
        for row in rows {
            let gate = try #require(SettingsGate.gate(titled: row.title), "\(row.title) needs a SettingsGate")
            #expect(gate.parent == "What agents may do")
            #expect(!gate.isOpen(state(agents: false)))
            #expect(gate.isOpen(state(agents: true)))
            #expect(SettingsGate.target(for: row, in: state(agents: false)).highlight == "What agents may do")
        }
    }

    /// A search for a hidden row lights the one it hangs on; shown, it lights itself; rows with no gate are as before.
    @Test func searchLightsTheParentOfAHiddenRow() {
        let row = SettingsEntry(tab: .design, page: .sidebar, section: "Folders", title: "Site icons on folders", detail: "", marked: true)
        #expect(SettingsGate.target(for: row, in: state { $0.folderCards = false }).highlight == "Open folders on cards")
        #expect(SettingsGate.target(for: row, in: state { $0.folderCards = false }).place == SettingsPlace(.sidebar))
        #expect(SettingsGate.target(for: row, in: state { $0.folderCards = true }).highlight == "Site icons on folders")
        let plain = SettingsEntry(tab: .system, page: .environment, section: "Memory", title: "Free memory when the Mac runs short", detail: "", marked: true)
        #expect(SettingsGate.target(for: plain, in: state()).highlight == plain.title)
        #expect(SettingsGate.target(for: plain, in: state()).place == SettingsPlace(.environment))
    }

    /// The rows behind Block lists ▸ Advanced… are on a sheet: picking one in a search opens it, as nothing on the
    /// Privacy page itself could be lit (found with Duro's report on Discord, 23 Dec 2026).
    @Test(arguments: ["Built-in lists", "AdAway", "Anudeep’s Blacklist", "Filter lists", "Manage lists", "Add List…",
                      "Custom filters", "Use my filters", "My filters"])
    func aRowOnTheBlockListsSheetOpensTheSheet(title: String) throws {
        let row = try #require(SettingsIndex.entries.first { $0.tab == .privacy && $0.title == title })
        #expect(row.sheet == .blockLists)
        let found = SettingsGate.target(for: row, in: state())
        #expect(found.place == SettingsPlace(.privacy) && found.sheet == .blockLists)
        #expect(found.highlight == row.target && found.highlight != nil)
        // With uBlock Origin chosen there is no Advanced…: the search lights the choice instead.
        let ublock = SettingsGate.target(for: row, in: state { $0.adBlocker = .uBlockOrigin })
        #expect(ublock.place == SettingsPlace(.privacy) && ublock.sheet == nil && ublock.highlight == "Ad blocker")
    }

    /// Only that sheet's rows open it: everything else on Privacy, DNS over HTTPS below it in the file too, is on the page.
    @Test func rowsOnThePageOpenNoSheet() throws {
        for title in ["Ad blocker", "Block lists", "DNS over HTTPS", "Crash reports"] {
            let row = try #require(SettingsIndex.entries.first { $0.tab == .privacy && $0.title == title }, "\(title)")
            #expect(row.sheet == nil, "\(title)")
            #expect(SettingsGate.target(for: row, in: state()).sheet == nil, "\(title)")
        }
        #expect(SettingsIndex.entries.first { $0.title == "DNS over HTTPS" }?.section == "Connection security")
        #expect(SettingsIndex.entries.allSatisfy { $0.sheet == nil || $0.tab == .privacy })
    }

    /// Block lists shows with Cra's own blocker only, and Your lists once there is one.
    @Test func blockListRowsFollowTheirSettings() throws {
        #expect(!SettingsGate.blockLists.isOpen(state { $0.adBlocker = .uBlockOrigin }))
        let yours = try #require(SettingsIndex.entries.first { $0.title == "Your lists" })
        #expect(SettingsGate.target(for: yours, in: state()).highlight == "Manage lists")
        #expect(SettingsGate.target(for: yours, in: state()).sheet == .blockLists)
        let added = state { $0.setFilterList("https://example.org/list.txt", enabled: true) }
        #expect(SettingsGate.target(for: yours, in: added).highlight == "Your lists")
    }

    /// Hide the toolbar until you need it is on Design ▸ Pages; hidden, a search for it goes to General's Address bar,
    /// where the toolbar is turned on.
    @Test func aHiddenRowsParentCanBeOnAnotherPage() {
        let row = SettingsEntry(tab: .design, page: .pages, section: "", title: "Hide the toolbar until you need it", detail: "", marked: true)
        let hidden = SettingsGate.target(for: row, in: state { $0.addressBarPlacement = .sidebar })
        #expect(hidden.place == SettingsPlace(.general) && hidden.highlight == "Address bar")
        let shown = SettingsGate.target(for: row, in: state { $0.addressBarPlacement = .toolbar })
        #expect(shown.place == SettingsPlace(.pages) && shown.highlight == row.title)
    }

    /// "edge" (settings-search-focus.scenario types it) finds the one slider Margin and Edge to edge became.
    @Test func edgeFindsPageEdges() {
        #expect(SettingsSearch.results(for: "edge").first?.title == "Page edges")
        #expect(SettingsSearch.results(for: "margin").first?.title == "Page edges")
    }

    /// No page is a wall: General had about 50 rows on one page (10 Dec 2026). A page that grows past this splits
    /// in two, as Design's and Tabs & Links' did.
    @Test(arguments: SettingsTab.allCases.flatMap { tab in tab.pages.isEmpty ? [SettingsPlace(tab)] : tab.pages.map(SettingsPlace.init) })
    func noPageIsAWall(place: SettingsPlace) {
        // Rows and section headers alike: both are lines a reader goes past.
        let rows = SettingsIndex.entries.filter { $0.place == place && $0.marked }
        #expect(rows.count <= 30, "\(place.name) has \(rows.count) rows: \(rows.map(\.title))")
    }

    @Test func spaceHeaderChoice() {
        #expect(SpaceHeaderChoice(AppSettings()) == .always)
        for choice in SpaceHeaderChoice.allCases {
            #expect(SpaceHeaderChoice(choice.applied(to: AppSettings())) == choice)
        }
        let arc = SpaceHeaderChoice.withTwoOrMoreSpaces.applied(to: AppSettings())
        #expect(arc.showSpaceHeader && !arc.showSpaceHeaderOnSingleSpace)
        // Never keeps the lone space icon as it was.
        var s = AppSettings()
        s.showSpaceHeaderOnSingleSpace = false
        let never = SpaceHeaderChoice.never.applied(to: s)
        #expect(!never.showSpaceHeader && !never.showSpaceHeaderOnSingleSpace)
        #expect(SpaceHeaderChoice(never) == .never)
    }

    @Test func unloadedTabFadeChoice() {
        #expect(UnloadedTabFadeChoice(AppSettings()).kinds.isEmpty)
        #expect(UnloadedTabFadeChoice(AppSettings()).title == "Off")
        var all = AppSettings()
        all.fadeUnloadedFavorites = true
        all.fadeUnloadedPinnedTabs = true
        all.fadeUnloadedTodayTabs = true
        #expect(UnloadedTabFadeChoice(all).kinds == Set(UnloadedTabFadeChoice.Kind.allCases))
        #expect(UnloadedTabFadeChoice(all).title == "Favorites, Pinned and Today")
        // Every set of ticks is kept as it is.
        for mask in 0..<8 {
            let kinds = Set(UnloadedTabFadeChoice.Kind.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
            #expect(UnloadedTabFadeChoice(UnloadedTabFadeChoice(kinds).applied(to: AppSettings())).kinds == kinds)
        }
        // The two-switch menu's names stay as they were.
        #expect(UnloadedTabFadeChoice([.pinned]).title == "Pinned tabs")
        #expect(UnloadedTabFadeChoice([.today]).title == "Today tabs")
        #expect(UnloadedTabFadeChoice([.pinned, .today]).title == "Pinned and Today")
        #expect(UnloadedTabFadeChoice([.favorites]).title == "Favorites")
        #expect(UnloadedTabFadeChoice([.favorites, .today]).title == "Favorites and Today")
        // A tick turns only its own switch.
        let both = UnloadedTabFadeChoice([.pinned, .today]).applied(to: AppSettings())
        let plus = UnloadedTabFadeChoice(both).toggling(.favorites).applied(to: both)
        #expect(plus.fadeUnloadedFavorites && plus.fadeUnloadedPinnedTabs && plus.fadeUnloadedTodayTabs)
        let today = UnloadedTabFadeChoice(plus).toggling(.pinned).toggling(.favorites).applied(to: plus)
        #expect(!today.fadeUnloadedFavorites && !today.fadeUnloadedPinnedTabs && today.fadeUnloadedTodayTabs)
    }

    @Test func pageEdges() {
        let arc = AppSettings()
        #expect(PageEdges.value(arc) == 10)
        #expect(PageEdges.label(arc) == "10 pt")
        let edge = PageEdges.applied(0, to: arc)
        #expect(edge.edgeToEdgeContent)
        #expect(edge.pageMargin == 10, "the margin waits for coming back")
        #expect(PageEdges.value(edge) == 0)
        #expect(PageEdges.label(edge) == "Edge to edge")
        let back = PageEdges.applied(4.4, to: edge)
        #expect(!back.edgeToEdgeContent && back.pageMargin == 4)
        #expect(PageEdges.applied(.nan, to: edge).pageMargin == 10)
        #expect(PageEdges.range == 0...10)
    }
}
