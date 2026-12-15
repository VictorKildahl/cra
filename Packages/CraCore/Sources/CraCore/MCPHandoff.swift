import Foundation

/// Lifecycle state for a handoff-capable background agent tab (`tab_open windowless=true handoffCapable=true`).
public enum MCPHandoffState: Equatable, Sendable {
    case background
    case waitingUser(handoffID: UUID, reason: String?)
    case returnedByUser(handoffID: UUID)
    case cancelled
    case promotedToUser
    case revoked

    public var statusName: String {
        switch self {
        case .background: return "background"
        case .waitingUser: return "waiting_user"
        case .returnedByUser: return "returned_by_user"
        case .cancelled: return "cancelled"
        case .promotedToUser: return "promoted_to_user"
        case .revoked: return "revoked"
        }
    }

    public var handoffID: UUID? {
        switch self {
        case .waitingUser(let id, _), .returnedByUser(let id): return id
        case .background, .cancelled, .promotedToUser, .revoked: return nil
        }
    }

    public var reason: String? {
        if case .waitingUser(_, let reason) = self { return reason }
        return nil
    }
}

public enum MCPHandoffError: Error, Equatable, Sendable, LocalizedError {
    case notRegistered
    case notOwnedByConnection
    case notHandoffCapable
    case cleanProfileUnsupported
    case shortLivedSessionUnsupported
    case invalidTransition(String)
    case notReturnedByUser
    case staleHandoffID
    case revoked

    public var errorDescription: String? {
        switch self {
        case .notRegistered:
            return "Tab is not a handoff-capable background page."
        case .notOwnedByConnection:
            return "Only the connection that opened this tab can manage its handoff."
        case .notHandoffCapable:
            return "This windowless tab was not opened with handoffCapable=true."
        case .cleanProfileUnsupported:
            return "Handoff cannot be used with clean=true pages."
        case .shortLivedSessionUnsupported:
            return "tab_handoff requires a persistent MCP connection; short-lived CLI sessions (_meta.craSession) are not supported."
        case .invalidTransition(let message):
            return message
        case .notReturnedByUser:
            return "The user has not explicitly returned this tab to the agent."
        case .staleHandoffID:
            return "handoffId does not match the active handoff."
        case .revoked:
            return "Agent access to this tab was revoked or stopped."
        }
    }
}

/// Pure state machine managing background ↔ user Little Window handoff ownership and tool access gating.
public struct MCPHandoffStore: Sendable {
    public struct Entry: Equatable, Sendable {
        public let tabID: UUID
        public let owner: UUID
        public let handoffCapable: Bool
        public let clean: Bool
        public let keptSession: Bool
        public var state: MCPHandoffState
        public var lastHandoffID: UUID?

        public var statusName: String { state.statusName }
    }

    private var entries: [UUID: Entry] = [:]

    public init() {}

    public mutating func register(tabID: UUID, owner: UUID, handoffCapable: Bool, clean: Bool, keptSession: Bool) {
        entries[tabID] = Entry(
            tabID: tabID,
            owner: owner,
            handoffCapable: handoffCapable,
            clean: clean,
            keptSession: keptSession,
            state: .background,
            lastHandoffID: nil
        )
    }

    public mutating func start(tabID: UUID, owner: UUID, handoffID: UUID, reason: String?, keptSession: Bool) throws {
        guard var entry = entries[tabID] else { throw MCPHandoffError.notRegistered }
        guard entry.owner == owner else { throw MCPHandoffError.notOwnedByConnection }
        guard entry.handoffCapable else { throw MCPHandoffError.notHandoffCapable }
        guard !entry.clean else { throw MCPHandoffError.cleanProfileUnsupported }
        guard !keptSession, !entry.keptSession else { throw MCPHandoffError.shortLivedSessionUnsupported }
        switch entry.state {
        case .background:
            entry.state = .waitingUser(handoffID: handoffID, reason: reason)
            entry.lastHandoffID = handoffID
            entries[tabID] = entry
        case .revoked:
            throw MCPHandoffError.revoked
        default:
            throw MCPHandoffError.invalidTransition("Cannot start handoff while tab is in state \(entry.state.statusName).")
        }
    }

    public func status(tabID: UUID, owner: UUID) -> Entry? {
        guard let entry = entries[tabID], entry.owner == owner else { return nil }
        return entry
    }

    public mutating func userReturn(tabID: UUID) throws {
        guard var entry = entries[tabID] else { throw MCPHandoffError.notRegistered }
        guard case .waitingUser(let handoffID, _) = entry.state else {
            throw MCPHandoffError.invalidTransition("Tab is not waiting for user handoff.")
        }
        entry.state = .returnedByUser(handoffID: handoffID)
        entries[tabID] = entry
    }

    public mutating func userCancel(tabID: UUID) {
        guard var entry = entries[tabID] else { return }
        if case .waitingUser = entry.state {
            entry.state = .cancelled
            entries[tabID] = entry
        }
    }

    public mutating func agentCancel(tabID: UUID, owner: UUID) throws {
        guard var entry = entries[tabID] else { throw MCPHandoffError.notRegistered }
        guard entry.owner == owner else { throw MCPHandoffError.notOwnedByConnection }
        switch entry.state {
        case .waitingUser, .returnedByUser, .background:
            entry.state = .cancelled
            entries[tabID] = entry
        case .revoked:
            throw MCPHandoffError.revoked
        case .cancelled, .promotedToUser:
            throw MCPHandoffError.invalidTransition("Tab handoff is already in terminal state \(entry.state.statusName).")
        }
    }

    public mutating func userPromote(tabID: UUID) {
        guard var entry = entries[tabID] else { return }
        guard entry.state != .revoked, entry.state != .cancelled else { return }
        entry.state = .promotedToUser
        entries[tabID] = entry
    }

    public mutating func revoke(tabID: UUID) {
        guard var entry = entries[tabID] else { return }
        guard entry.state != .promotedToUser else { return }
        entry.state = .revoked
        entries[tabID] = entry
    }

    public mutating func revokeSession(owner: UUID) -> [UUID] {
        var affected: [UUID] = []
        for (id, entry) in entries where entry.owner == owner && entry.state != .promotedToUser {
            var updated = entry
            updated.state = .revoked
            entries[id] = updated
            affected.append(id)
        }
        return affected
    }

    @discardableResult
    public mutating func resume(tabID: UUID, owner: UUID, handoffID: UUID?) throws -> UUID {
        guard var entry = entries[tabID] else { throw MCPHandoffError.notRegistered }
        guard entry.owner == owner else { throw MCPHandoffError.notOwnedByConnection }
        if case .revoked = entry.state { throw MCPHandoffError.revoked }
        guard case .returnedByUser(let currentID) = entry.state else {
            throw MCPHandoffError.notReturnedByUser
        }
        if let handoffID, handoffID != currentID {
            throw MCPHandoffError.staleHandoffID
        }
        entry.state = .background
        entries[tabID] = entry
        return currentID
    }

    public func allowsPageTool(tabID: UUID) -> Bool {
        guard let entry = entries[tabID] else { return true }
        return entry.state == .background
    }

    public func isWaitingUser(tabID: UUID) -> Bool {
        guard let entry = entries[tabID] else { return false }
        if case .waitingUser = entry.state { return true }
        return false
    }

    public func waitingTabs() -> Set<UUID> {
        Set(entries.values.compactMap { entry in
            if case .waitingUser = entry.state { return entry.tabID }
            return nil
        })
    }

    public func unpromotedTabs(for owner: UUID) -> [UUID] {
        entries.values.compactMap { entry in
            guard entry.owner == owner, entry.state != .promotedToUser else { return nil }
            return entry.tabID
        }
    }

    public mutating func remove(tabID: UUID) {
        entries.removeValue(forKey: tabID)
    }

    public mutating func removeSession(owner: UUID) {
        entries = entries.filter { $0.value.owner != owner }
    }
}

public enum MCPHandoffValidation {
    public static let maxReasonBytes = 200
    public static let allowedActions = ["start", "status", "resume", "cancel"]

    public static func problem(name: String, arguments: [String: Any]) -> String? {
        if name == "tab_open" {
            if let handoffCapable = arguments["handoffCapable"] {
                guard let flag = handoffCapable as? Bool else {
                    return "handoffCapable must be true or false."
                }
                if flag {
                    if arguments["windowless"] as? Bool != true {
                        return "handoffCapable requires windowless=true."
                    }
                    if arguments["clean"] as? Bool == true {
                        return "handoffCapable cannot be combined with clean=true."
                    }
                }
            }
            return nil
        }
        guard name == "tab_handoff" else { return nil }
        guard let action = arguments["action"] as? String, allowedActions.contains(action) else {
            return "action must be one of start, status, resume, cancel."
        }
        if let reason = arguments["reason"] {
            guard action == "start" else {
                return "reason is only allowed with action=start."
            }
            guard let text = reason as? String else {
                return "reason must be a string."
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || text.utf8.count > maxReasonBytes || text.contains(where: \.isNewline) {
                return "reason must be a single line of 1–\(maxReasonBytes) bytes."
            }
        }
        if let handoffId = arguments["handoffId"] {
            guard action == "resume" else {
                return "handoffId is only allowed with action=resume."
            }
            guard let text = handoffId as? String, text.count == 36, UUID(uuidString: text) != nil else {
                return "handoffId must be a valid UUID."
            }
        }
        return nil
    }
}
