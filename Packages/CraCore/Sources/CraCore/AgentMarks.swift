import CoreGraphics
import Foundation

/// The marks Discussion #1123 (Toni Biočić) proposed for where an agent works, each behind its own setting in
/// Settings ▸ AI ▸ Agents, off by default (Victor, 3 Dec 2026: "it should be as settings, so users can toggle this on and
/// off"). With every one off, Cra is as before: the face at the end of the row and on a favorite's tile.
extension MCPAgentPresence {
    /// Settings ▸ AI ▸ Agents ▸ Mark in the sidebar. The face on the row (and a favorite's tile) stays with every choice; the
    /// others add to it.
    public enum SidebarMark: String, CaseIterable, Sendable, Codable {
        /// The face alone, as Cra has it (Toni's A).
        case none
        /// A soft glow in Dia's gradient around the whole row and round the favorite's tile, slowly pulsing while the
        /// agent works (Toni's E, Discussion #1227). It replaced Ring around the icon (B), which looked wrong in a real
        /// sidebar (Victor, 6 Dec 2026: "go with option E as a replacement instead").
        case glow
        /// The row takes a light tint of Dia's gradient with Dia's shimmer crossing it; a favorite's tile a gradient rim (C).
        case tint
        /// As now, plus a small still face on the icon of each space an agent works in, its tooltip naming the agent and
        /// its tabs (D): an agent in another space stays in sight.
        case spaceFace

        public var title: String {
            switch self {
            case .none: L10n.tr("Face only")
            case .glow: L10n.tr("Glow around the row")
            case .tint: L10n.tr("Tinted row")
            case .spaceFace: L10n.tr("Face on the space")
            }
        }

        /// A saved choice, or the face alone for a file from before the setting or a value that isn't one of them. Ring
        /// around the icon ("ring", 0.1.64 and 0.1.65) is the glow now: whoever picked a mark on the tab keeps one.
        public init(saved: String?) {
            if saved == "ring" { self = .glow; return }
            self = saved.flatMap(SidebarMark.init(rawValue:)) ?? .none
        }

        /// The glow pulses and the shimmer crosses the row; with Reduce Motion both stay still.
        public static func moves(reduceMotion: Bool) -> Bool { !reduceMotion }
    }

    /// Glow around the row (Discussion #1227), measured on Toni's mockup (2x, a light space): a 1 pt edge in Dia's
    /// gradient, blue at the left to orange at the right, with a soft halo that reaches about 3 pt past the row at rest
    /// and 7 pt at its height, brighter there, on a 4.8 s loop (2.4 s out, 2.4 s back).
    public enum RowGlow {
        /// The page glow's colours without its white and cream, which vanish on a light sidebar, blue first: blue at the
        /// row's left, then violet and mauve, orange at its right, as in the mockup.
        public static var colours: [(red: Double, green: Double, blue: Double)] { Array(PageGlow.colours.dropFirst(2).reversed()) }
        public static let edgeWidth: CGFloat = 1
        /// The halo is the blurred shadow of a band this wide on the row's outline: the edge's 1 pt alone gave a halo too
        /// faint to see on a light sidebar.
        public static let haloSource: CGFloat = 3
        /// The halo's blur radius at rest and at the pulse's height.
        public static let restRadius: CGFloat = 3
        public static let peakRadius: CGFloat = 6
        public static let restOpacity: Float = 0.6
        public static let peakOpacity: Float = 1
        /// One way of the pulse, in seconds.
        public static let halfPeriod: Double = 2.4
        /// How far the glow's layer reaches past the row, room for the halo at its height.
        public static let outset: CGFloat = 12

        /// The glow's layer round `rect` (a row's fill or a favorite's tile).
        public static func frame(around rect: CGRect) -> CGRect { rect.insetBy(dx: -outset, dy: -outset) }

        /// With Reduce Motion it stays still, between rest and height.
        public static func stillRadius() -> CGFloat { (restRadius + peakRadius) / 2 }
    }

    /// One tab an agent works in, for its card in the sidebar (Settings ▸ AI ▸ Agents ▸ Agent card in the sidebar): the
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
    public static func cardStack(media: [UUID], agents: [AgentCard], onScreen: Set<UUID>, enabled: Bool, alwaysShow: Set<UUID> = []) -> [CardItem] {
        let shown = agents.filter { (enabled || alwaysShow.contains($0.tab)) && !onScreen.contains($0.tab) }.sorted { $0.at < $1.at }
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
        /// Opens a menu to reveal the waiting handoff Little Window or Take Over (⌘.).
        case openHandoffWindow
        /// A windowless page has nothing to open: a menu with the agent's words and Take Over (⌘.).
        case offerTakeOver
    }

    public static func cardClick(windowless: Bool, waitingHandoff: Bool = false) -> CardClick {
        if waitingHandoff { return .openHandoffWindow }
        return windowless ? .offerTakeOver : .openPage
    }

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
        // One whole sentence for each case, so a translation has its own words for each (#2405).
        let count = tabs == 1 ? L10n.tr("1 tab") : L10n.tr("\(tabs) tabs")
        let there = !space.isEmpty
        switch names.count {
        case 0:
            return there ? L10n.tr("An agent is working in \(count) in \(space)") : L10n.tr("An agent is working in \(count)")
        case 1:
            return there ? L10n.tr("\(names[0]) is working in \(count) in \(space)") : L10n.tr("\(names[0]) is working in \(count)")
        case 2:
            return there ? L10n.tr("\(names[0]) and \(names[1]) are working in \(count) in \(space)")
                : L10n.tr("\(names[0]) and \(names[1]) are working in \(count)")
        default:
            let first = names.dropLast().joined(separator: ", "), last = names.last!
            return there ? L10n.tr("\(first) and \(last) are working in \(count) in \(space)")
                : L10n.tr("\(first) and \(last) are working in \(count)")
        }
    }
}
