import Foundation

/// Sessions that outlive their connection. A `cra` command is one MCP connection, and a connection's session owns its
/// windowless pages, the split panes it opened and, while any session lasts, the pages' console and network logs. A
/// session the client names in `initialize` (`_meta.craSession`, which `cra` always sends) is kept for `grace` after
/// its last connection ends, and the next connection naming it gets it back, so `cra tab_open windowless=true` and
/// then `cra page_read` work as two commands. Ardia's `ardia browse` keeps a daemon per session for the same reason.
///
/// The key is who runs the command, from the socket's peer (`key(clientName:signer:launcher:session:)`), plus the name,
/// so another program can't take over an agent's session by naming it.
public struct MCPSessionKeeper {
    public static let grace: TimeInterval = 30
    /// Sessions kept at once. Past it a closing session ends at once, so a program reconnecting all the time can't
    /// pile up kept sessions (and their windowless pages) beyond what agents' connections could hold.
    public static let keptLimit = MCPProtocol.clientLimit

    public enum Closing: Equatable {
        /// The session is over: its pages and panes go.
        case end
        /// Kept until then, unless a connection names it again.
        case keep(until: Date)
        /// Another connection still uses it.
        case stillOpen
    }

    private var owners: [String: UUID] = [:]
    private var keys: [UUID: String] = [:]
    private var connected: [UUID: Int] = [:]
    private var kept: [UUID: Date] = [:]

    public init() {}

    /// A session name: what `ardia browse --session` takes, so it never names a path or carries a separator.
    public static func isValidName(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"#, options: .regularExpression) != nil
    }

    /// The session's key, nil when the connection can't have a kept session (no launcher, or a bad name).
    public static func key(clientName: String, signer: String, launcher: String, session: String) -> String? {
        guard !launcher.isEmpty, session.isEmpty || isValidName(session) else { return nil }
        return [clientName.lowercased(), signer, launcher, session].joined(separator: "\u{1F}")
    }

    /// A new connection's session, its own until it names one.
    public mutating func open() -> UUID {
        let owner = UUID()
        connected[owner] = 1
        return owner
    }

    /// The connection that opened as `owner` named the session `key`: the session it uses from now on.
    public mutating func join(_ owner: UUID, key: String) -> UUID {
        guard let existing = owners[key], existing != owner else {
            if keys[owner] == nil { owners[key] = owner; keys[owner] = key }
            return owner
        }
        if let count = connected[owner] {
            if count > 1 { connected[owner] = count - 1 } else { connected.removeValue(forKey: owner) }
        }
        connected[existing, default: 0] += 1
        kept.removeValue(forKey: existing)
        return existing
    }

    /// One of the session's connections ended. `stopped`: the user stopped it (the pill's Stop, Take Over).
    public mutating func close(_ owner: UUID, stopped: Bool, now: Date, grace: TimeInterval = MCPSessionKeeper.grace) -> Closing {
        // A stopped session ends with its last connection; Stop closes them all.
        let count = (connected[owner] ?? 1) - 1
        if count > 0 { connected[owner] = count; return .stillOpen }
        connected.removeValue(forKey: owner)
        guard !stopped, keys[owner] != nil, grace > 0, kept.count < Self.keptLimit else { end(owner); return .end }
        let until = now.addingTimeInterval(grace)
        kept[owner] = until
        return .keep(until: until)
    }

    /// A kept session's time came: true when it ends now (no connection named it again meanwhile).
    public mutating func expire(_ owner: UUID, now: Date) -> Bool {
        guard connected[owner] == nil, let until = kept[owner], now.isAtOrAfter(until) else { return false }
        end(owner)
        return true
    }

    /// Forgets the session at once (the user stopped it between two commands).
    public mutating func end(_ owner: UUID) {
        if let key = keys.removeValue(forKey: owner) { owners.removeValue(forKey: key) }
        kept.removeValue(forKey: owner)
        connected.removeValue(forKey: owner)
    }

    public mutating func removeAll() {
        owners.removeAll(); keys.removeAll(); connected.removeAll(); kept.removeAll()
    }

    /// Whether a session is kept without a connection.
    public func isKept(_ owner: UUID) -> Bool { kept[owner] != nil }

    /// Whether any session is kept: its pages keep their logs though no agent is connected.
    public var isHolding: Bool { !kept.isEmpty }
}
