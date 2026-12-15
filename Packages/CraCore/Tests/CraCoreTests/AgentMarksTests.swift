import CraCore
import Foundation
import Testing

/// Discussion #1123's agent card and sidebar marks, each behind its own setting (MCPAgentPresence, AgentMarks).
struct AgentMarksTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// The card stack: the playing tabs as the player lists them, then the agent tabs by their last step (the newest
    /// is the front card, last). An agent tab on screen has no card, as its pill shows there; with the setting off, none.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1123"))
    func agentCardsJoinThePlayersStackForTabsOutOfSight() {
        let song = UUID(), pulls = UUID(), flights = UUID(), docs = UUID()
        let cards = [MCPAgentPresence.AgentCard(tab: pulls, agent: "Claude Code", text: "Claude Code is clicking “Merge”", at: t0.addingTimeInterval(30)),
                     MCPAgentPresence.AgentCard(tab: flights, agent: "Claude Code", text: "Claude Code is typing", at: t0.addingTimeInterval(10)),
                     MCPAgentPresence.AgentCard(tab: docs, agent: "Codex", text: "Codex is scrolling", at: t0.addingTimeInterval(20))]
        // On the bank's page: every agent tab has a card, newest in front, after the song.
        #expect(MCPAgentPresence.cardStack(media: [song], agents: cards, onScreen: [], enabled: true)
            == [.media(song), .agent(flights), .agent(docs), .agent(pulls)])
        // On the pull request: its pill is on the page, so no card for it.
        #expect(MCPAgentPresence.cardStack(media: [song], agents: cards, onScreen: [pulls], enabled: true)
            == [.media(song), .agent(flights), .agent(docs)])
        // A split with two agent tabs: neither has a card.
        #expect(MCPAgentPresence.cardStack(media: [], agents: cards, onScreen: [pulls, docs], enabled: true) == [.agent(flights)])
        // The setting off: the player as it was.
        #expect(MCPAgentPresence.cardStack(media: [song], agents: cards, onScreen: [], enabled: false) == [.media(song)])
    }

    /// An agent working only in a windowless page (tab_open windowless=true, e.g. a download) showed nothing with "Show
    /// the pill only on pages the agent works in" on: its card was kept only in a window holding the tab, and a windowless
    /// page is in none (Toni, Discussion #1123). Its card goes to every normal window; a tab's card stays with the windows
    /// that have the tab, and a private window gets no windowless card.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1123"))
    func aWindowlessPagesCardShowsInEveryNormalWindow() {
        let pulls = UUID(), download = UUID()
        let cards = [MCPAgentPresence.AgentCard(tab: download, agent: "Claude Code", text: "Claude Code is downloading", at: t0.addingTimeInterval(20)),
                     MCPAgentPresence.AgentCard(tab: pulls, agent: "Claude Code", text: "Claude Code is clicking", at: t0.addingTimeInterval(10))]
        // A window with the pull request: both cards, oldest first.
        #expect(MCPAgentPresence.windowCards(cards, windowHas: { $0 == pulls }, windowless: [download], privateWindow: false).map { $0.tab }
            == [pulls, download])
        // A window without it: the windowless page's card all the same.
        #expect(MCPAgentPresence.windowCards(cards, windowHas: { _ in false }, windowless: [download], privateWindow: false).map { $0.tab }
            == [download])
        // A private window: only what it holds.
        #expect(MCPAgentPresence.windowCards(cards, windowHas: { _ in false }, windowless: [download], privateWindow: true).isEmpty)
        // Before: a card for a tab no window holds went nowhere.
        #expect(MCPAgentPresence.windowCards(cards, windowHas: { _ in false }, windowless: [], privateWindow: false).isEmpty)
    }

    /// A windowless page has no row in the sidebar for the face, and nothing to open: a click on its card offers Take Over
    /// instead of opening its page.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1123"))
    func aWindowlessPagesCardOffersTakeOver() {
        let pulls = UUID(), download = UUID()
        #expect(MCPAgentPresence.cardClick(windowless: true) == .offerTakeOver)
        #expect(MCPAgentPresence.cardClick(windowless: true, waitingHandoff: true) == .openHandoffWindow)
        #expect(MCPAgentPresence.cardClick(windowless: false) == .openPage)
        #expect(MCPAgentPresence.cardStack(media: [], agents: [.init(tab: download, agent: "Agent", text: "Needs a hand", at: Date())], onScreen: [], enabled: false, alwaysShow: [download]) == [.agent(download)])
        #expect(MCPAgentPresence.faceTabs(working: [pulls, download], windowless: [download]) == [pulls])
    }

    /// An agent card is as tall as its words, not the player's open card: at rest and in the open stack one line fills
    /// the rest height (33 pt in Arc's player), with the words centred; open, words that wrap take a second line and the
    /// card grows by one line only. Victor, 4 Dec: the open cards were 65.5 pt with one line at the top.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1123"))
    func anAgentCardIsAsTallAsItsWords() {
        let one = MCPAgentPresence.agentCardLayout(neededLines: 1, opened: true, lineHeight: 15, rest: 33)
        #expect(one.lines == 1)
        #expect(one.height == 33)
        let two = MCPAgentPresence.agentCardLayout(neededLines: 2, opened: true, lineHeight: 15, rest: 33)
        #expect(two.lines == 2)
        #expect(two.height == 48)
        // More than two lines: two, truncated.
        #expect(MCPAgentPresence.agentCardLayout(neededLines: 4, opened: true, lineHeight: 15, rest: 33).height == 48)
        // At rest the stack is folded: one line at the rest height, whatever the words.
        let rest = MCPAgentPresence.agentCardLayout(neededLines: 2, opened: false, lineHeight: 15, rest: 33)
        #expect(rest.lines == 1)
        #expect(rest.height == 33)
        // The island's taller rest card keeps its height.
        #expect(MCPAgentPresence.agentCardLayout(neededLines: 1, opened: true, lineHeight: 15, rest: 40).height == 40)
    }

    /// Face on the space: every space with a tab an agent works in, and a tip that names who and how many.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1123"))
    func aSpaceWearsTheFaceWhileAnAgentWorksInOneOfItsTabs() {
        let work = UUID(), home = UUID(), a = UUID(), b = UUID(), loose = UUID()
        let space: [UUID: UUID] = [a: work, b: work]
        #expect(MCPAgentPresence.spacesWithAgents([a, b, loose], spaceOf: { space[$0] }) == [work])
        #expect(!MCPAgentPresence.spacesWithAgents([a], spaceOf: { space[$0] }).contains(home))
        #expect(MCPAgentPresence.spacesWithAgents([], spaceOf: { space[$0] }).isEmpty)
        #expect(MCPAgentPresence.spaceFaceTip(agents: ["Codex"], tabs: 1, space: "Work") == "Codex is working in 1 tab in Work")
        #expect(MCPAgentPresence.spaceFaceTip(agents: ["Codex", "Claude Code", "Codex"], tabs: 3, space: "Work")
            == "Claude Code and Codex are working in 3 tabs in Work")
        #expect(MCPAgentPresence.spaceFaceTip(agents: ["C", "A", "B"], tabs: 3, space: "") == "A, B and C are working in 3 tabs")
        #expect(MCPAgentPresence.spaceFaceTip(agents: [], tabs: 2, space: "Home") == "An agent is working in 2 tabs in Home")
    }

    /// The marks: the face alone unless chosen; a saved value that isn't one is the face alone; with Reduce Motion the
    /// glow's pulse and the row's shimmer stay still.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1123"))
    func theSidebarMarkIsTheFaceAloneUnlessChosen() {
        #expect(MCPAgentPresence.SidebarMark(saved: nil) == .none)
        #expect(MCPAgentPresence.SidebarMark(saved: "halo") == .none)
        #expect(MCPAgentPresence.SidebarMark(saved: "glow") == .glow)
        #expect(MCPAgentPresence.SidebarMark.allCases.map(\.title) == ["Face only", "Glow around the row", "Tinted row", "Face on the space"])
        #expect(MCPAgentPresence.SidebarMark.moves(reduceMotion: false))
        #expect(!MCPAgentPresence.SidebarMark.moves(reduceMotion: true))
    }

    /// Glow around the row replaced Ring around the icon (Discussion #1227, Victor's pick of Toni's E): a saved ring is the
    /// glow, so whoever picked a mark on the tab keeps one, and it saves as the glow from then on.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1227"))
    func aSavedRingIsTheGlowNow() {
        let mark = MCPAgentPresence.SidebarMark(saved: "ring")
        #expect(mark == .glow)
        #expect(mark.rawValue == "glow")
        #expect(!MCPAgentPresence.SidebarMark.allCases.map(\.rawValue).contains("ring"))
    }

    /// The glow, from Toni's mockup: a 1 pt edge, a halo from 3 to 6 pt of blur, brighter at its height, 2.4 s each way,
    /// on a layer 12 pt past the row; with Reduce Motion it stays between rest and height.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1227"))
    func theGlowReachesPastTheRowAndPulses() {
        typealias G = MCPAgentPresence.RowGlow
        let row = CGRect(x: 8, y: 40, width: 220, height: 36)
        #expect(G.frame(around: row) == CGRect(x: -4, y: 28, width: 244, height: 60))
        #expect(G.frame(around: row).contains(row))
        #expect(G.restRadius < G.peakRadius && G.restOpacity < G.peakOpacity)
        #expect(G.peakRadius * 2 <= G.outset)
        #expect(G.halfPeriod == 2.4)
        #expect(G.stillRadius() == 4.5)
        // Blue at the left to orange at the right, no white or cream.
        #expect(G.colours.count == 4)
        #expect(G.colours.first! == (0x41 / 255.0, 0x60 / 255.0, 1))
        #expect(G.colours.last! == (0xF0 / 255.0, 0xA7 / 255.0, 0x75 / 255.0))
        #expect(!G.colours.contains { $0 == (1, 1, 1) })
        #expect(G.haloSource > G.edgeWidth)
    }
}
