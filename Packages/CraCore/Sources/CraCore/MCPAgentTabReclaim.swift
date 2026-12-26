import Foundation

/// Pure reclamation policy and bounded eviction registry for windowless MCP agent tabs.
/// Keeps all pressure, idle, and runaway decisions out of `MCPServer` (and away from `Perf*` symbols).
public enum MCPAgentTabReclaim {
    public enum Pressure: String, Equatable, Sendable {
        case normal
        case warning
        case critical
    }

    public struct Protection: OptionSet, Equatable, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// Active tool call (`busyTabs`), multi-step `page_batch` execution (`batchTabs`), or active `browser_repl` run.
        public static let busy = Protection(rawValue: 1 << 0)
        /// Non-terminal handoff (`waitingUser`/`returnedByUser`), live handoff window, or active waiter.
        public static let handoff = Protection(rawValue: 1 << 1)
        /// Running download, settling download cancellation, or upload staging in flight.
        public static let transfer = Protection(rawValue: 1 << 2)
        /// Session is shutting down (`stoppedSessions`).
        public static let sessionStopping = Protection(rawValue: 1 << 3)
        /// Soft protection: active `page_mock` rules/Fetch interception, network capture, console capture, or `browser_headers` rules.
        public static let observing = Protection(rawValue: 1 << 4)

        public static func resolve(
            isBusy: Bool = false,
            hasActiveReplRun: Bool = false,
            hasHandoff: Bool = false,
            hasTransfer: Bool = false,
            isSessionStopping: Bool = false,
            isObserving: Bool = false,
            hasHeaderRules: Bool = false
        ) -> Protection {
            var flags: Protection = []
            if isBusy || hasActiveReplRun { flags.insert(.busy) }
            if hasHandoff { flags.insert(.handoff) }
            if hasTransfer { flags.insert(.transfer) }
            if isSessionStopping { flags.insert(.sessionStopping) }
            if isObserving || hasHeaderRules { flags.insert(.observing) }
            return flags
        }

        public var isHardProtected: Bool {
            !intersection([.busy, .handoff, .transfer, .sessionStopping]).isEmpty
        }
    }

    public struct Candidate: Equatable, Sendable {
        public let id: UUID
        public let owner: UUID
        public let lastActivityAt: Date
        public let isKeptSession: Bool
        public let protection: Protection

        public init(id: UUID, owner: UUID, lastActivityAt: Date, isKeptSession: Bool, protection: Protection) {
            self.id = id
            self.owner = owner
            self.lastActivityAt = lastActivityAt
            self.isKeptSession = isKeptSession
            self.protection = protection
        }
    }

    public enum Scope: Hashable, Sendable {
        case owner(UUID)
        case session(MCPSessionKeeper.SessionKey)
    }

    public static let idleAfter: TimeInterval = 30 * 60
    public static let idleLimit = MCPProtocol.windowlessLimit
    /// Aligned with `TabSleepPolicy.memoryPressure` (5 minutes).
    public static let pressureIdleAfter: TimeInterval = 5 * 60
    public static let warningLimit = 3
    public static let criticalLimit = 9
    public static let criticalKeptSessionIdleAfter: TimeInterval = 5 * 60

    public static func sweepsForPressure(_ pressure: Pressure, enabled: Bool, lastSweep: Date?, lastLevel: Pressure?, now: Date) -> Bool {
        TabSleepPolicy.sweepsForPressure(perfPressure(pressure), enabled: enabled, lastSweep: lastSweep,
                                         lastLevel: lastLevel.map(perfPressure), now: now)
    }

    private static func perfPressure(_ pressure: Pressure) -> PerfSystemSample.Pressure {
        switch pressure {
        case .normal: return .normal
        case .warning: return .warning
        case .critical: return .critical
        }
    }

    /// Selects idle connected (non-kept) windowless tabs to reclaim.
    /// Kept sessions remain governed by `MCPSessionKeeper` TTL unless memory pressure hits.
    public static func idleVictims(from candidates: [Candidate], now: Date) -> [UUID] {
        candidates
            .filter { !$0.isKeptSession && !$0.protection.isHardProtected && now.timeIntervalSince($0.lastActivityAt) >= idleAfter }
            .sorted { lhs, rhs in
                let lhsObserving = lhs.protection.contains(.observing)
                let rhsObserving = rhs.protection.contains(.observing)
                if lhsObserving != rhsObserving { return !lhsObserving }
                if lhs.lastActivityAt != rhs.lastActivityAt { return lhs.lastActivityAt < rhs.lastActivityAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            .prefix(idleLimit)
            .map(\.id)
    }

    /// Selects windowless tabs to reclaim under macOS memory pressure.
    public static func pressureVictims(from candidates: [Candidate], pressure: Pressure, now: Date) -> [UUID] {
        guard pressure != .normal else { return [] }
        let limit = pressure == .critical ? criticalLimit : warningLimit
        return candidates
            .filter { candidate in
                guard !candidate.protection.isHardProtected,
                      now.timeIntervalSince(candidate.lastActivityAt) >= pressureIdleAfter else { return false }
                return pressure == .critical || !candidate.protection.contains(.observing)
            }
            .sorted { lhs, rhs in
                let lhsObserving = lhs.protection.contains(.observing)
                let rhsObserving = rhs.protection.contains(.observing)
                if lhsObserving != rhsObserving { return !lhsObserving }
                if lhs.lastActivityAt != rhs.lastActivityAt { return lhs.lastActivityAt < rhs.lastActivityAt }
                if lhs.isKeptSession != rhs.isKeptSession { return lhs.isKeptSession }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            .prefix(limit)
            .map(\.id)
    }

    public static func canReclaimRunaway(_ protection: Protection) -> Bool {
        !protection.isHardProtected
    }

    /// Whether closing an agent's windowless tab takes the window's pill with it. A tab Cra reclaims (`reason`, idle,
    /// memory or runaway) does, as nobody acts in it any more. The agent's own tab_close doesn't: the pill says "closing a
    /// tab" and the agent's next step follows within moments, so a pill taken away there came straight back as a new one,
    /// outside MCPAgentPresence.pillHold.
    public static func closeTakesWindowPill(reason: MCPError.Reason?) -> Bool { reason != nil }

    public static func errorMessage(for reason: MCPError.Reason) -> String? {
        switch reason {
        case .reclaimedIdle:
            return "This windowless tab was closed after being idle. Open a new tab with tab_open."
        case .reclaimedMemoryPressure:
            return "This windowless tab was closed due to memory pressure. Open a new tab with tab_open."
        case .reclaimedRunaway:
            return "This windowless tab was closed because its process exceeded the memory limit. Open a new tab with tab_open."
        default:
            return nil
        }
    }

    /// Bounded FIFO registry mapping recently evicted windowless tab IDs to their scope and reason.
    public struct EvictedTabRegistry: Sendable {
        public static let maxEntries = 64

        private struct Entry: Sendable {
            let tabID: UUID
            let scope: Scope
            let reason: MCPError.Reason
        }

        private var order: [UUID] = []
        private var entries: [UUID: Entry] = [:]

        public init() {}

        public mutating func record(_ tabID: UUID, scope: Scope, reason: MCPError.Reason) {
            if entries[tabID] != nil {
                order.removeAll { $0 == tabID }
            }
            entries[tabID] = Entry(tabID: tabID, scope: scope, reason: reason)
            order.append(tabID)
            while order.count > Self.maxEntries {
                let oldest = order.removeFirst()
                entries.removeValue(forKey: oldest)
            }
        }

        public func reason(for tabID: UUID, scope: Scope) -> MCPError.Reason? {
            guard let entry = entries[tabID], entry.scope == scope else { return nil }
            return entry.reason
        }

        public mutating func removeScope(_ scope: Scope) {
            order.removeAll { entries[$0]?.scope == scope }
            entries = entries.filter { $0.value.scope != scope }
        }

        public mutating func remove(_ tabID: UUID) {
            entries.removeValue(forKey: tabID)
            order.removeAll { $0 == tabID }
        }

        public mutating func removeAll() {
            order.removeAll()
            entries.removeAll()
        }
    }
}
