import Foundation

/// Sessions that outlive their connection. A `cra` command is one MCP connection, and a connection's session owns its
/// windowless pages, the split panes it opened and, while any session lasts, the pages' console and network logs. A
/// session the client names in `initialize` (`_meta.craSession`, which `cra` always sends) is kept for `grace` after
/// its last connection ends (or what `--keep` asked for, up to `maxGrace`), and the next connection naming it gets it
/// back, so `cra tab_open windowless=true` and then `cra page_read` work as two commands. Ardia's `ardia browse` keeps
/// a daemon per session for the same reason.
///
/// The key is who runs the command, from the socket's peer (`key(clientName:signer:launcher:session:)`), plus the name,
/// so another program can't take over an agent's session by naming it, nor push one out by keeping sessions of its own.
public struct MCPSessionKeeper {
    public static let grace: TimeInterval = 30
    /// Maximum optional `--keep` / `CRA_SESSION_KEEP` duration a command may request (server-enforced cap).
    public static let maxGrace: TimeInterval = 1800
    /// Maximum kept sessions one caller may hold at once before evicting its own LRU kept session.
    public static let perCallerKeptLimit = 16
    /// Maximum kept sessions across all callers. Past it a new caller ends immediately rather than evicting others.
    public static let keptLimit = MCPProtocol.clientLimit

    public struct CallerScope: Hashable, Sendable {
        public let clientName: String
        public let signer: String
        public let launcher: String

        public init(clientName: String, signer: String, launcher: String) {
            self.clientName = clientName.lowercased()
            self.signer = signer
            self.launcher = launcher
        }
    }

    public struct SessionKey: Hashable, Sendable {
        public let caller: CallerScope
        public let session: String

        public init(caller: CallerScope, session: String) {
            self.caller = caller
            self.session = session
        }
    }

    public enum Closing: Equatable {
        /// The session is over: its pages and panes go.
        case end
        /// Kept until then, unless a connection names it again.
        case keep(until: Date)
        /// Another connection still uses it.
        case stillOpen
    }

    public struct JoinOutcome: Equatable, Sendable {
        public let owner: UUID
        public let expired: UUID?

        public init(owner: UUID, expired: UUID?) {
            self.owner = owner
            self.expired = expired
        }
    }

    public struct CloseOutcome: Equatable {
        public let closing: Closing
        public let leaseID: UUID?
        public let evicted: [UUID]

        public init(closing: Closing, leaseID: UUID?, evicted: [UUID]) {
            self.closing = closing
            self.leaseID = leaseID
            self.evicted = evicted
        }
    }

    public struct SessionInfo: Equatable, Sendable {
        public let owner: UUID
        public let session: String
        public let state: String
        public let connections: Int
        public let until: Date?
        public let lastUsed: Date

        public init(owner: UUID, session: String, state: String, connections: Int, until: Date?, lastUsed: Date) {
            self.owner = owner
            self.session = session
            self.state = state
            self.connections = connections
            self.until = until
            self.lastUsed = lastUsed
        }
    }

    public enum KeepaliveResult: Equatable, Sendable {
        case notFound
        case open(grace: TimeInterval)
        case kept(until: Date, leaseID: UUID)
    }

    public enum CloseControlResult: Equatable, Sendable {
        case notFound
        case activeConnection
        case closed
    }

    private struct KeptEntry {
        let until: Date
        let lastUsed: Date
        let leaseID: UUID
    }

    private var owners: [SessionKey: UUID] = [:]
    private var keys: [UUID: SessionKey] = [:]
    private var connected: [UUID: Int] = [:]
    private var lastActivity: [UUID: Date] = [:]
    private var kept: [UUID: KeptEntry] = [:]

    public init() {}

    public static func clampedGrace(_ seconds: TimeInterval, defaultGrace: TimeInterval = grace) -> TimeInterval {
        guard seconds.isFinite else { return defaultGrace }
        return min(max(0, seconds), maxGrace)
    }

    /// A session name: what `ardia browse --session` takes, so it never names a path or carries a separator.
    public static func isValidName(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"#, options: .regularExpression) != nil
    }

    /// The session's key, nil when the connection can't have a kept session (no launcher, or a bad name).
    public static func key(clientName: String, signer: String, launcher: String, session: String) -> SessionKey? {
        guard !launcher.isEmpty, session.isEmpty || isValidName(session) else { return nil }
        return SessionKey(caller: CallerScope(clientName: clientName, signer: signer, launcher: launcher), session: session)
    }

    /// A new connection's provisional session, before its initialize tells whether it names a kept one.
    public mutating func open() -> UUID {
        let owner = UUID()
        connected[owner] = 1
        return owner
    }

    /// The connection that opened as `owner` named the session `key`: the session it uses from now on.
    /// If the previous kept lease has already expired before its timer ran, ends it and starts a fresh session.
    public mutating func join(_ owner: UUID, key: SessionKey, now: Date = Date()) -> JoinOutcome {
        guard let existing = owners[key], existing != owner else {
            if keys[owner] == nil { owners[key] = owner; keys[owner] = key }
            lastActivity[owner] = now
            return JoinOutcome(owner: owner, expired: nil)
        }
        if connected[existing] == nil, let entry = kept[existing], now.isAtOrAfter(entry.until) {
            end(existing)
            owners[key] = owner
            keys[owner] = key
            lastActivity[owner] = now
            return JoinOutcome(owner: owner, expired: existing)
        }
        if let count = connected[owner] {
            if count > 1 { connected[owner] = count - 1 } else { connected.removeValue(forKey: owner) }
        }
        connected[existing, default: 0] += 1
        kept.removeValue(forKey: existing)
        lastActivity[existing] = now
        return JoinOutcome(owner: existing, expired: nil)
    }

    /// One of the session's connections ended. `stopped`: the user stopped it (the pill's Stop, Take Over).
    public mutating func close(_ owner: UUID, stopped: Bool, now: Date, grace: TimeInterval = MCPSessionKeeper.grace) -> Closing {
        closeSession(owner, stopped: stopped, now: now, grace: grace).closing
    }

    /// Closes a connection and returns both the lease ID and any expired or caller-scoped LRU-evicted sessions.
    public mutating func closeSession(_ owner: UUID, stopped: Bool, now: Date,
                                      grace: TimeInterval = MCPSessionKeeper.grace,
                                      canEvict: (UUID) -> Bool = { _ in true }) -> CloseOutcome {
        let count = (connected[owner] ?? 1) - 1
        if count > 0 { connected[owner] = count; return CloseOutcome(closing: .stillOpen, leaseID: nil, evicted: []) }
        connected.removeValue(forKey: owner)
        var evicted = expireDue(now: now)
        let effectiveGrace = Self.clampedGrace(grace, defaultGrace: Self.grace)
        guard !stopped, let sessionKey = keys[owner], effectiveGrace > 0 else {
            end(owner)
            return CloseOutcome(closing: .end, leaseID: nil, evicted: evicted)
        }
        func evictCallerLRU() -> UUID? {
            let victim = kept.filter { keys[$0.key]?.caller == sessionKey.caller && canEvict($0.key) }.min { lhs, rhs in
                if lhs.value.lastUsed != rhs.value.lastUsed { return lhs.value.lastUsed < rhs.value.lastUsed }
                return lhs.key.uuidString < rhs.key.uuidString
            }?.key
            guard let victim else { return nil }
            end(victim)
            evicted.append(victim)
            return victim
        }
        while kept.keys.count(where: { keys[$0]?.caller == sessionKey.caller }) >= Self.perCallerKeptLimit {
            if evictCallerLRU() == nil {
                end(owner)
                return CloseOutcome(closing: .end, leaseID: nil, evicted: evicted)
            }
        }
        if kept.count >= Self.keptLimit, evictCallerLRU() == nil {
            end(owner)
            return CloseOutcome(closing: .end, leaseID: nil, evicted: evicted)
        }
        let until = now.addingTimeInterval(effectiveGrace)
        let leaseID = UUID()
        kept[owner] = KeptEntry(until: until, lastUsed: now, leaseID: leaseID)
        lastActivity[owner] = now
        return CloseOutcome(closing: .keep(until: until), leaseID: leaseID, evicted: evicted)
    }

    /// A kept session's time came: true when it ends now (no connection named it again meanwhile, and leaseID matches if supplied).
    public mutating func expire(_ owner: UUID, leaseID: UUID? = nil, now: Date) -> Bool {
        guard connected[owner] == nil, let entry = kept[owner] else { return false }
        if let leaseID, entry.leaseID != leaseID { return false }
        guard now.isAtOrAfter(entry.until) else { return false }
        end(owner)
        return true
    }

    /// Sweeps every kept session whose deadline passed (e.g. after system sleep).
    public mutating func expireDue(now: Date) -> [UUID] {
        let due = kept.compactMap { owner, entry -> UUID? in
            guard connected[owner] == nil, now.isAtOrAfter(entry.until) else { return nil }
            return owner
        }
        for owner in due { end(owner) }
        return due
    }

    /// Evicts idle kept sessions (no open connections) older than `olderThan` under memory pressure,
    /// oldest `lastUsed` first, skipping sessions where `canEvict` returns false.
    public mutating func evictIdleKept(olderThan: TimeInterval, now: Date, limit: Int? = nil, canEvict: (UUID) -> Bool) -> [UUID] {
        var evicted = expireDue(now: now)
        var remaining = kept.compactMap { owner, entry -> (owner: UUID, lastUsed: Date)? in
            guard connected[owner] == nil,
                  now.timeIntervalSince(entry.lastUsed) >= olderThan,
                  canEvict(owner) else { return nil }
            return (owner, entry.lastUsed)
        }
        remaining.sort { lhs, rhs in
            if lhs.lastUsed != rhs.lastUsed { return lhs.lastUsed < rhs.lastUsed }
            return lhs.owner.uuidString < rhs.owner.uuidString
        }
        let targets = limit.map { Array(remaining.prefix(max(0, $0))) } ?? remaining
        for target in targets {
            end(target.owner)
            evicted.append(target.owner)
        }
        return evicted
    }

    /// Forgets the session at once (the user stopped it between two commands).
    public mutating func end(_ owner: UUID) {
        if let key = keys.removeValue(forKey: owner) { owners.removeValue(forKey: key) }
        kept.removeValue(forKey: owner)
        connected.removeValue(forKey: owner)
        lastActivity.removeValue(forKey: owner)
    }

    /// Ends all kept idle sessions matching `predicate` and returns their owner UUIDs.
    public mutating func endAll(matching predicate: (SessionKey) -> Bool) -> [UUID] {
        let targets = kept.keys.filter { owner in
            guard connected[owner] == nil, let key = keys[owner] else { return false }
            return predicate(key)
        }
        for owner in targets { end(owner) }
        return targets
    }

    public mutating func removeAll() {
        owners.removeAll(); keys.removeAll(); connected.removeAll(); lastActivity.removeAll(); kept.removeAll()
    }

    public func resolveOwned(clientName: String, signer: String, launcher: String, session: String, now: Date = Date()) -> UUID? {
        guard let key = Self.key(clientName: clientName, signer: signer, launcher: launcher, session: session),
              let owner = owners[key] else { return nil }
        if (connected[owner] ?? 0) > 0 { return owner }
        if let entry = kept[owner], !now.isAtOrAfter(entry.until) { return owner }
        return nil
    }

    public func listSessions(clientName: String, signer: String, launcher: String, now: Date = Date()) -> [SessionInfo] {
        guard !clientName.isEmpty, !launcher.isEmpty else { return [] }
        let caller = CallerScope(clientName: clientName, signer: signer, launcher: launcher)
        var result: [SessionInfo] = []
        for (owner, key) in keys where key.caller == caller {
            let count = connected[owner] ?? 0
            if count > 0 {
                result.append(SessionInfo(owner: owner, session: key.session, state: "open", connections: count,
                                          until: nil, lastUsed: lastActivity[owner] ?? now))
            } else if let entry = kept[owner], !now.isAtOrAfter(entry.until) {
                result.append(SessionInfo(owner: owner, session: key.session, state: "kept", connections: 0,
                                          until: entry.until, lastUsed: entry.lastUsed))
            }
        }
        return result.sorted {
            if $0.state != $1.state { return $0.state == "open" }
            if $0.session != $1.session { return $0.session < $1.session }
            return $0.owner.uuidString < $1.owner.uuidString
        }
    }

    public mutating func keepalive(_ owner: UUID, now: Date, grace: TimeInterval) -> KeepaliveResult {
        guard keys[owner] != nil, grace.isFinite, grace > 0 else { return .notFound }
        let effectiveGrace = min(grace, Self.maxGrace)
        if (connected[owner] ?? 0) > 0 {
            lastActivity[owner] = now
            return .open(grace: effectiveGrace)
        }
        guard let existing = kept[owner], !now.isAtOrAfter(existing.until) else { return .notFound }
        let proposed = now.addingTimeInterval(effectiveGrace)
        if existing.until > proposed {
            kept[owner] = KeptEntry(until: existing.until, lastUsed: now, leaseID: existing.leaseID)
            lastActivity[owner] = now
            return .kept(until: existing.until, leaseID: existing.leaseID)
        }
        let leaseID = UUID()
        kept[owner] = KeptEntry(until: proposed, lastUsed: now, leaseID: leaseID)
        lastActivity[owner] = now
        return .kept(until: proposed, leaseID: leaseID)
    }

    public mutating func closeOwned(_ owner: UUID, now: Date = Date()) -> CloseControlResult {
        guard keys[owner] != nil else { return .notFound }
        if (connected[owner] ?? 0) > 0 { return .activeConnection }
        guard let entry = kept[owner], !now.isAtOrAfter(entry.until) else { return .notFound }
        end(owner)
        return .closed
    }

    /// Whether a session is kept without a connection.
    public func isKept(_ owner: UUID) -> Bool { kept[owner] != nil }

    /// The named CLI session (`--session`) associated with `owner`, or `nil` for unnamed/default sessions.
    public func sessionName(for owner: UUID) -> String? {
        guard let session = keys[owner]?.session, !session.isEmpty else { return nil }
        return session
    }

    /// The caller-scoped session key associated with `owner`, or `nil` when unnamed/unregistered.
    public func sessionKey(for owner: UUID) -> SessionKey? {
        keys[owner]
    }

    /// Whether any session is kept: its pages keep their logs though no agent is connected.
    public var isHolding: Bool { !kept.isEmpty }
}
