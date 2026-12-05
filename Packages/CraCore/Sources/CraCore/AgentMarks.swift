import CoreGraphics
import Foundation

/// The marks Discussion #1123 (Toni Biočić) proposed for where an agent works, each behind its own setting in
/// Settings ▸ Agents, off by default (Victor, 3 Dec 2026: "it should be as settings, so users can toggle this on and
/// off"). With every one off, Cra is as before: the face at the end of the row and on a favorite's tile.
extension MCPAgentPresence {
    /// Settings ▸ Agents ▸ Mark in the sidebar. The face on the row (and a favorite's tile) stays with every choice; the
    /// others add to it.
    public enum SidebarMark: String, CaseIterable, Sendable, Codable {
        /// The face alone, as Cra has it (Toni's A).
        case none
        /// A thin ring in Dia's gradient around the site icon on the row and the favorite's tile, with a light running
        /// around it while the agent works (B).
        case ring
        /// The row takes a light tint of Dia's gradient with Dia's shimmer crossing it; a favorite's tile a gradient rim (C).
        case tint
        /// As now, plus a small still face on the icon of each space an agent works in, its tooltip naming the agent and
        /// its tabs (D): an agent in another space stays in sight.
        case spaceFace

        public var title: String {
            switch self {
            case .none: "Face only"
            case .ring: "Ring around the icon"
            case .tint: "Tinted row"
            case .spaceFace: "Face on the space"
            }
        }

        /// A saved choice, or the face alone for a file from before the setting or a value that isn't one of them.
        public init(saved: String?) { self = saved.flatMap(SidebarMark.init(rawValue:)) ?? .none }

        /// The light runs around the ring and the shimmer crosses the row; with Reduce Motion both stay still.
        public static func moves(reduceMotion: Bool) -> Bool { !reduceMotion }
    }

    /// One tab an agent works in, for its card in the sidebar (Settings ▸ Agents ▸ Agent card in the sidebar): the
    /// agent's name, what the pill says it does there, and when it last did.
    public struct AgentCard: Equatable, Sendable {
        public let tab: UUID
        public var agent: String
        public var text: String
        public var at: Date
        public init(tab: UUID, agent: String, text: String, at: Date) {
            self.tab = tab
            self.agent = agent
            self.text = text
            self.at = at
        }
    }

    /// One card in the sidebar's stack: a playing tab's or an agent tab's.
    public enum CardItem: Equatable, Sendable {
        case media(UUID)
        case agent(UUID)
    }

    /// The sidebar's stack with agent cards, oldest first (the newest is the front card, as the player stacks): the
    /// playing tabs as the player lists them, then the agent tabs by their last step. A tab on screen (`onScreen`: its
    /// pane in the window) has no card, as a playing tab on screen has none: the pill shows there. With the setting off,
    /// no agent card.
    public static func cardStack(media: [UUID], agents: [AgentCard], onScreen: Set<UUID>, enabled: Bool) -> [CardItem] {
        let shown = enabled ? agents.filter { !onScreen.contains($0.tab) }.sorted { $0.at < $1.at } : []
        return media.map(CardItem.media) + shown.map { .agent($0.tab) }
    }

    /// The agent cards a window's sidebar holds, oldest first: a tab's card in each window that has the tab (`windowHas`),
    /// and the card of a windowless page (MCP tab_open windowless=true) in every normal window, as it is in none. Before,
    /// an agent working only in a windowless page (a download) showed nothing with "Show the pill only on pages the agent
    /// works in" on: no pill, no card, no Take Over (Toni, Discussion #1123). A private window gets no windowless card.
    public static func windowCards(_ cards: [AgentCard], windowHas: (UUID) -> Bool, windowless: Set<UUID>,
                                   privateWindow: Bool) -> [AgentCard] {
        cards.filter { windowless.contains($0.tab) ? !privateWindow : windowHas($0.tab) }.sorted { $0.at < $1.at }
    }

    /// What a click on an agent card does.
    public enum CardClick: Equatable, Sendable {
        /// Opens the tab the agent works in.
        case openPage
        /// A windowless page has nothing to open: a menu with the agent's words and Take Over (⌘.).
        case offerTakeOver
    }

    public static func cardClick(windowless: Bool) -> CardClick { windowless ? .offerTakeOver : .openPage }

    /// The tabs whose row wears the agent's face: those it works in, but not its windowless pages, which have no row.
    public static func faceTabs(working: Set<UUID>, windowless: Set<UUID>) -> Set<UUID> { working.subtracting(windowless) }

    /// An agent card's lines and height (Agent card in the sidebar): as tall as its words, not the player's open card.
    /// Folded, one line at the stack's rest height (`rest`); open, the words take up to two lines (`neededLines` is how
    /// many they would wrap to) and each line past the first adds `lineHeight`, so the words keep the rest card's margins.
    public static func agentCardLayout(neededLines: Int, opened: Bool, lineHeight: CGFloat, rest: CGFloat) -> (lines: Int, height: CGFloat) {
        let lines = opened ? min(max(neededLines, 1), 2) : 1
        return (lines, rest + CGFloat(lines - 1) * lineHeight)
    }

    /// The spaces whose icon wears the face (Mark in the sidebar ▸ Face on the space): every space with a tab an agent
    /// works in, `spaceOf` giving a tab's space (nil for one that's in none, a Little Window's).
    public static func spacesWithAgents(_ tabs: Set<UUID>, spaceOf: (UUID) -> UUID?) -> Set<UUID> {
        Set(tabs.compactMap(spaceOf))
    }

    /// The tooltip on a space's face: "Codex is working in 1 tab in Work", "Claude Code and Codex are working in 3 tabs
    /// in Work". `agents` are the names of the agents at work there, in any order (each named once, sorted).
    public static func spaceFaceTip(agents: [String], tabs: Int, space: String) -> String {
        let names = Array(Set(agents.filter { !$0.isEmpty })).sorted()
        let who: String
        switch names.count {
        case 0: who = "An agent is"
        case 1: who = "\(names[0]) is"
        case 2: who = "\(names[0]) and \(names[1]) are"
        default: who = names.dropLast().joined(separator: ", ") + " and \(names.last!) are"
        }
        let place = space.isEmpty ? "" : " in \(space)"
        return "\(who) working in \(tabs) tab\(tabs == 1 ? "" : "s")\(place)"
    }
}
