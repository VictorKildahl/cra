import Foundation

/// Tracks which tabs an MCP agent works or lingers in, their sidebar cards, and the agent
/// names and identities needed while marks stay visible after a short-lived connection closes (#1833).
public struct MCPAgentWorking: Sendable, Equatable {
    private struct Entry: Sendable, Equatable {
        var until: Date
        var sequence: UInt64
    }

    private struct AgentMeta: Sendable, Equatable {
        var name: String
        var agentID: String?
    }

    private var tabs: [UUID: [UUID: Entry]] = [:]
    public private(set) var cards: [UUID: MCPAgentPresence.AgentCard] = [:]
    private var cardSessions: [UUID: UUID] = [:]
    private var agentInfo: [UUID: AgentMeta] = [:]
    private var nextSequence: UInt64 = 0

    public init() {}

    public var isEmpty: Bool { tabs.isEmpty }
    public var tabIDs: Set<UUID> { Set(tabs.keys) }

    public func contains(tab: UUID) -> Bool {
        tabs[tab]?.isEmpty == false
    }

    public func session(for tab: UUID) -> UUID? {
        tabs[tab]?.max { $0.value.sequence < $1.value.sequence }?.key
    }

    public func hasWorking(session: UUID) -> Bool {
        tabs.values.contains { $0[session] != nil }
    }

    public func agentName(for session: UUID) -> String? {
        guard let name = agentInfo[session]?.name, !name.isEmpty else { return nil }
        return name
    }

    public func agentID(for session: UUID) -> String? {
        agentInfo[session]?.agentID
    }

    public func sessions(matchingAgentID agentID: String) -> Set<UUID> {
        Set(agentInfo.compactMap { $0.value.agentID == agentID ? $0.key : nil })
    }

    public func faceTabs(windowless: Set<UUID>) -> Set<UUID> {
        MCPAgentPresence.faceTabs(working: tabIDs, windowless: windowless)
    }

    public var namesByTab: [UUID: String] {
        var result: [UUID: String] = [:]
        for (tab, entries) in tabs {
            let ordered = entries.sorted { $0.value.sequence > $1.value.sequence }
            if let name = ordered.compactMap({ agentName(for: $0.key) }).first {
                result[tab] = name
            }
        }
        return result
    }

    public var nextDeadline: Date? {
        tabs.values.flatMap(\.values).map(\.until).filter { $0 < .distantFuture }.min()
    }

    public mutating func recordAgent(session: UUID, name: String, agentID: String? = nil) {
        let existingID = agentInfo[session]?.agentID
        agentInfo[session] = AgentMeta(name: name, agentID: agentID ?? existingID)
    }

    public mutating func noteWorking(tab: UUID, session: UUID, name: String? = nil, agentID: String? = nil, until: Date) {
        if let name {
            recordAgent(session: session, name: name, agentID: agentID)
        } else if let agentID {
            let existingName = agentInfo[session]?.name ?? ""
            agentInfo[session] = AgentMeta(name: existingName, agentID: agentID)
        }
        nextSequence &+= 1
        let existingUntil = tabs[tab]?[session]?.until
        let effectiveUntil = existingUntil.map { $0 > until ? $0 : until } ?? until
        tabs[tab, default: [:]][session] = Entry(until: effectiveUntil, sequence: nextSequence)
    }

    public mutating func setCard(_ card: MCPAgentPresence.AgentCard, session: UUID) {
        guard contains(tab: card.tab) else { return }
        cards[card.tab] = card
        cardSessions[card.tab] = session
    }

    public mutating func removeTab(_ tab: UUID) {
        tabs.removeValue(forKey: tab)
        cards.removeValue(forKey: tab)
        cardSessions.removeValue(forKey: tab)
    }

    /// Ends `session`: explicit stops (`stopped == true`) clear all of its tabs at once, while
    /// natural disconnects (`stopped == false`) destroy only its closed windowless pages and let
    /// regular sidebar tabs linger until their deadline.
    @discardableResult
    public mutating func endSession(_ session: UUID, stopped: Bool, destroyedWindowlessTabs: Set<UUID>,
                                    isLive: (UUID) -> Bool) -> Set<UUID> {
        var removed: Set<UUID> = []
        for tab in destroyedWindowlessTabs {
            if tabs[tab] != nil { removed.insert(tab) }
            removeTab(tab)
        }
        if stopped {
            removed.formUnion(removeSession(session))
        }
        pruneAgents(isLive: isLive)
        return removed
    }

    /// Take Over from the pill: removes `session` immediately, along with any already-disconnected
    /// lingering read/step entries from the same agent identity on that pill's tab so a later
    /// short-lived `page_screenshot` connection cannot keep the face stuck after Take Over.
    @discardableResult
    public mutating func stopFromPill(session: UUID, tab: UUID?, agentID: String? = nil,
                                      isLive: (UUID) -> Bool) -> Set<UUID> {
        let targetAgentID = agentID ?? agentInfo[session]?.agentID
        var removed = removeSession(session)
        if let targetAgentID {
            let scope = tab.map { [$0] } ?? Array(tabs.keys)
            for targetTab in scope {
                guard var entries = tabs[targetTab] else { continue }
                let stale = entries.keys.filter { !isLive($0) && agentInfo[$0]?.agentID == targetAgentID }
                for staleSession in stale {
                    entries.removeValue(forKey: staleSession)
                    if cardSessions[targetTab] == staleSession {
                        cards.removeValue(forKey: targetTab)
                        cardSessions.removeValue(forKey: targetTab)
                    }
                }
                if entries.isEmpty {
                    removeTab(targetTab)
                    removed.insert(targetTab)
                } else {
                    tabs[targetTab] = entries
                }
            }
        }
        pruneAgents(isLive: isLive)
        return removed
    }

    /// Settings ▸ Forget or Permission Denied: immediately clears every active or lingering session
    /// belonging to `agentID`.
    @discardableResult
    public mutating func stopAgent(agentID: String, isLive: (UUID) -> Bool) -> Set<UUID> {
        let targets = sessions(matchingAgentID: agentID)
        var removed: Set<UUID> = []
        for session in targets {
            removed.formUnion(removeSession(session))
        }
        pruneAgents(isLive: isLive)
        return removed
    }

    /// Drops expired entries (unless waiting on human handoff) and tabs that are no longer valid.
    @discardableResult
    public mutating func sweep(now: Date, isTabValid: (UUID) -> Bool = { _ in true },
                               isWaitingHandoff: (UUID) -> Bool = { _ in false },
                               isLive: (UUID) -> Bool = { _ in false }) -> Set<UUID> {
        var removed: Set<UUID> = []
        for tab in Array(tabs.keys) {
            if !isTabValid(tab) {
                removeTab(tab)
                removed.insert(tab)
                continue
            }
            let waiting = isWaitingHandoff(tab)
            guard var entries = tabs[tab] else { continue }
            entries = entries.filter { $0.value.until > now || waiting }
            if entries.isEmpty {
                removeTab(tab)
                removed.insert(tab)
            } else {
                tabs[tab] = entries
                if let cardOwner = cardSessions[tab], entries[cardOwner] == nil {
                    cards.removeValue(forKey: tab)
                    cardSessions.removeValue(forKey: tab)
                }
            }
        }
        for tab in Array(cards.keys) where tabs[tab] == nil {
            cards.removeValue(forKey: tab)
            cardSessions.removeValue(forKey: tab)
        }
        pruneAgents(isLive: isLive)
        return removed
    }

    public mutating func removeAll() {
        tabs.removeAll()
        cards.removeAll()
        cardSessions.removeAll()
        agentInfo.removeAll()
    }

    private mutating func removeSession(_ session: UUID) -> Set<UUID> {
        var removed: Set<UUID> = []
        for tab in Array(tabs.keys) {
            guard var entries = tabs[tab], entries.removeValue(forKey: session) != nil else { continue }
            if entries.isEmpty {
                removeTab(tab)
                removed.insert(tab)
            } else {
                tabs[tab] = entries
                if cardSessions[tab] == session {
                    cards.removeValue(forKey: tab)
                    cardSessions.removeValue(forKey: tab)
                }
            }
        }
        return removed
    }

    private mutating func pruneAgents(isLive: (UUID) -> Bool) {
        agentInfo = agentInfo.filter { isLive($0.key) || hasWorking(session: $0.key) }
    }
}
