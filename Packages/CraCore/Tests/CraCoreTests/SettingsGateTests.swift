import CraCore
import Foundation
import Testing

/// Settings decluttered (Victor, 10 Dec 2026): rows that do nothing unless another setting is on show only then,
/// two-switch pairs became one menu, Margin and Edge to edge one slider, and General keeps what people change.
struct SettingsGateTests {
    private func state(_ change: (inout AppSettings) -> Void = { _ in }, agents: Bool = false) -> SettingsGate.State {
        var s = AppSettings()
        change(&s)
        return SettingsGate.State(settings: s, localAgents: agents)
    }

    /// Each gated row is a real row in the index, and what it hangs on is a row or section on the same tab, so a
    /// search can light it.
    @Test(arguments: SettingsGate.allCases)
    func gatesNameRealRows(gate: SettingsGate) throws {
        let row = try #require(SettingsIndex.entries.first { $0.title == gate.title && $0.marked }, "\(gate.title) is a row")
        let sameTab = SettingsIndex.entries.filter { $0.tab == row.tab }
        #expect(sameTab.contains { $0.target == gate.parent || $0.section == gate.parent },
                "\(gate.parent) is on \(row.tab) with \(gate.title)")
    }

    /// With defaults, the rows whose setting is on by default show, the others wait.
    @Test func defaults() {
        let open = Set(SettingsGate.allCases.filter { $0.isOpen(state()) })
        #expect(open == [.peekInEveryTab, .playerTint, .playerArtwork])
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
        #expect(SettingsGate.agentGlow.isOpen(state(agents: true)))
        #expect(!SettingsGate.agentGlow.isOpen(state(agents: false)))
    }

    /// A search for a hidden row lights the one it hangs on; shown, it lights itself; rows with no gate are as before.
    @Test func searchLightsTheParentOfAHiddenRow() {
        let row = SettingsEntry(tab: .general, section: "Folders", title: "Site icons on folders", detail: "", marked: true)
        #expect(SettingsGate.target(for: row, in: state { $0.folderCards = false }) == "Open folders on cards")
        #expect(SettingsGate.target(for: row, in: state { $0.folderCards = true }) == "Site icons on folders")
        let plain = SettingsEntry(tab: .general, section: "Memory", title: "Free memory when the Mac runs short", detail: "", marked: true)
        #expect(SettingsGate.target(for: plain, in: state()) == plain.title)
    }

    /// "edge" (settings-search-focus.scenario types it) finds the one slider Margin and Edge to edge became.
    @Test func edgeFindsPageEdges() {
        #expect(SettingsSearch.results(for: "edge").first?.title == "Page edges")
        #expect(SettingsSearch.results(for: "margin").first?.title == "Page edges")
    }

    /// General stays short: Arc's rows plus what people change (about a fifth of the rows it had). A new row there
    /// should come with usage that earns it; Advanced takes the rest.
    @Test func generalStaysShort() {
        // Rows, not their section headers (a header is a marked entry with no section of its own).
        let rows = SettingsIndex.entries.filter { $0.tab == .general && $0.marked && !$0.section.isEmpty }
        #expect(rows.count <= 24, "General has \(rows.count) rows: \(rows.map(\.title))")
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
        #expect(UnloadedTabFadeChoice(AppSettings()) == .off)
        for choice in UnloadedTabFadeChoice.allCases {
            #expect(UnloadedTabFadeChoice(choice.applied(to: AppSettings())) == choice)
        }
        let both = UnloadedTabFadeChoice.pinnedAndToday.applied(to: AppSettings())
        #expect(both.fadeUnloadedPinnedTabs && both.fadeUnloadedTodayTabs)
        let today = UnloadedTabFadeChoice.today.applied(to: both)
        #expect(!today.fadeUnloadedPinnedTabs && today.fadeUnloadedTodayTabs)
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
