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
    case alreadyTerminal(String)
    case notReturnedByUser
    case staleHandoffID
    case waitAlreadyActive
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
        case .invalidTransition(let message), .alreadyTerminal(let message):
            return message
        case .notReturnedByUser:
            return "The user has not explicitly returned this tab to the agent."
        case .staleHandoffID:
            return "handoffId does not match the active handoff."
        case .waitAlreadyActive:
            return "A tab_handoff wait is already active for this tab."
        case .revoked:
            return "Agent access to this tab was revoked or stopped."
        }
    }

    public var mcpErrorCode: MCPError.Code {
        switch self {
        case .notRegistered, .notOwnedByConnection, .revoked:
            return .tabUnavailable
        case .waitAlreadyActive:
            return .tabBusy
        case .notHandoffCapable, .cleanProfileUnsupported, .shortLivedSessionUnsupported, .staleHandoffID:
            return .invalidArgument
        case .invalidTransition, .alreadyTerminal, .notReturnedByUser:
            return .failed
        }
    }

    public var mcpErrorReason: MCPError.Reason? {
        if case .alreadyTerminal = self { return .handoffTerminal }
        return nil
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

    public enum WaitDecision: Equatable, Sendable {
        case wait(handoffID: UUID)
        case immediate(state: MCPHandoffState, handoffID: UUID?)
    }

    public mutating func start(tabID: UUID, owner: UUID, handoffID: UUID, reason: String?, keptSession: Bool) throws {
        guard var entry = entries[tabID] else { throw MCPHandoffError.notRegistered }
        guard entry.owner == owner else { throw MCPHandoffError.notOwnedByConnection }
        guard entry.handoffCapable else { throw MCPHandoffError.notHandoffCapable }
        guard !entry.clean else { throw MCPHandoffError.cleanProfileUnsupported }
        guard !keptSession, !entry.keptSession else { throw MCPHandoffError.shortLivedSessionUnsupported }
        switch entry.state {
        case .background:
            let sanitizedReason = reason.map(MCPProtocol.label).flatMap { $0.isEmpty ? nil : $0 }
            entry.state = .waitingUser(handoffID: handoffID, reason: sanitizedReason)
            entry.lastHandoffID = handoffID
            entries[tabID] = entry
        case .revoked:
            throw MCPHandoffError.revoked
        case .cancelled, .promotedToUser:
            throw MCPHandoffError.alreadyTerminal("Cannot start handoff while tab is in state \(entry.state.statusName).")
        default:
            throw MCPHandoffError.invalidTransition("Cannot start handoff while tab is in state \(entry.state.statusName).")
        }
    }

    /// Decides whether `tab_handoff(action="wait")` should park on an active `waiting_user` handoff
    /// or answer immediately with the tab's current state (eliminating the start-vs-wait race).
    public func evaluateWait(tabID: UUID, owner: UUID, handoffID: UUID?, keptSession: Bool) throws -> WaitDecision {
        guard !keptSession else { throw MCPHandoffError.shortLivedSessionUnsupported }
        guard let entry = entries[tabID] else { throw MCPHandoffError.notRegistered }
        guard entry.owner == owner else { throw MCPHandoffError.notOwnedByConnection }
        guard !entry.keptSession else { throw MCPHandoffError.shortLivedSessionUnsupported }
        switch entry.state {
        case .waitingUser(let currentID, _):
            if let handoffID, handoffID != currentID {
                throw MCPHandoffError.staleHandoffID
            }
            return .wait(handoffID: currentID)
        case .returnedByUser, .cancelled, .promotedToUser, .revoked, .background:
            let currentID = entry.state.handoffID ?? entry.lastHandoffID
            if let handoffID, handoffID != currentID {
                throw MCPHandoffError.staleHandoffID
            }
            return .immediate(state: entry.state, handoffID: currentID)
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
            throw MCPHandoffError.alreadyTerminal("Tab handoff is already in terminal state \(entry.state.statusName).")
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

    public func isActive(tabID: UUID) -> Bool {
        guard let entry = entries[tabID] else { return false }
        switch entry.state {
        case .waitingUser, .returnedByUser: return true
        case .background, .cancelled, .promotedToUser, .revoked: return false
        }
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

/// Tracks active `tab_handoff(action="wait")` listeners (strictly at most one per tab) so every
/// lifecycle transition, timeout, cancel, and client EOF cleans up deterministically without leaking slots.
public struct MCPHandoffWaiterRegistry: Sendable {
    public struct Waiter: Equatable, Sendable {
        public let waiterID: UUID
        public let tabID: UUID
        public let owner: UUID
        public let handoffID: UUID
        public let clientID: Int32

        public init(waiterID: UUID, tabID: UUID, owner: UUID, handoffID: UUID, clientID: Int32) {
            self.waiterID = waiterID
            self.tabID = tabID
            self.owner = owner
            self.handoffID = handoffID
            self.clientID = clientID
        }
    }

    private var byTab: [UUID: Waiter] = [:]

    public init() {}

    public var count: Int { byTab.count }

    public func hasActiveWaiter(tabID: UUID) -> Bool { byTab[tabID] != nil }

    public func waiter(forTab tabID: UUID) -> Waiter? { byTab[tabID] }

    @discardableResult
    public mutating func register(waiterID: UUID = UUID(), tabID: UUID, owner: UUID,
                                  handoffID: UUID, clientID: Int32) throws -> Waiter {
        guard byTab[tabID] == nil else { throw MCPHandoffError.waitAlreadyActive }
        let entry = Waiter(waiterID: waiterID, tabID: tabID, owner: owner, handoffID: handoffID, clientID: clientID)
        byTab[tabID] = entry
        return entry
    }

    @discardableResult
    public mutating func remove(waiterID: UUID) -> Waiter? {
        guard let (tabID, entry) = byTab.first(where: { $0.value.waiterID == waiterID }) else { return nil }
        byTab.removeValue(forKey: tabID)
        return entry
    }

    @discardableResult
    public mutating func takeForTab(_ tabID: UUID) -> Waiter? {
        byTab.removeValue(forKey: tabID)
    }

    public mutating func takeForClient(_ clientID: Int32) -> [Waiter] {
        let matched = byTab.values.filter { $0.clientID == clientID }
        for waiter in matched { byTab.removeValue(forKey: waiter.tabID) }
        return matched
    }

    public mutating func takeForOwner(_ owner: UUID) -> [Waiter] {
        let matched = byTab.values.filter { $0.owner == owner }
        for waiter in matched { byTab.removeValue(forKey: waiter.tabID) }
        return matched
    }

    public mutating func takeAll() -> [Waiter] {
        let all = Array(byTab.values)
        byTab.removeAll()
        return all
    }
}

/// Whether an agent is actively parked on `tab_handoff(action="wait")`, connected without waiting,
/// or no longer connected for this handoff tab.
public enum MCPHandoffWaiterState: Equatable, Sendable {
    case waiting
    case connectedNotWaiting
    case disconnected
}

/// Anti-phishing display rules for the handoff Little Window banner and sidebar card.
public enum MCPHandoffBanner {
    public struct Presentation: Equatable, Sendable {
        public let origin: String
        public let agentName: String
        public let reason: String?
        public let warningText: String
        public let quotedReason: String?
        public let buttonTitle: String?
        public let buttonVisible: Bool
        public let buttonProminent: Bool
        public let buttonToolTip: String?
        public let bannerToolTip: String
        public let waiterState: MCPHandoffWaiterState

        public var fullText: String {
            origin + warningText + (quotedReason ?? "")
        }
    }

    /// Extracts a canonical, unspoofable origin display string from `urlString`,
    /// stripping userinfo and default ports, and sanitizing through `MCPProtocol.label(_:)`.
    public static func originDisplay(for urlString: String?) -> String {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return L10n.tr("this page")
        }
        // Strip invisible bidi marks before prefix checks and Foundation parsing so a bidi char
        // never hides a scheme label or the real origin by falling back to "this page".
        let cleanedScalars = raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            return !(0x202A...0x202E).contains(v) && !(0x2066...0x2069).contains(v)
                && v != 0x061C && v != 0x200E && v != 0x200F
        }
        let cleaned = String(String.UnicodeScalarView(cleanedScalars))
        let lower = cleaned.lowercased()
        if lower.hasPrefix("about:") { return L10n.tr("this page") }
        if lower.hasPrefix("file:") { return "local file" }
        if lower.hasPrefix("data:") { return "data page" }
        guard let components = URLComponents(string: cleaned),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty else {
            return L10n.tr("this page")
        }
        let host = rawHost.contains(":") && !rawHost.hasPrefix("[") ? "[\(rawHost)]" : rawHost
        let portSuffix: String
        if let port = components.port,
           !((scheme == "http" && port == 80) || (scheme == "https" && port == 443)) {
            portSuffix = ":\(port)"
        } else {
            portSuffix = ""
        }
        let display = MCPProtocol.label("\(scheme)://\(host)\(portSuffix)")
        return display.isEmpty ? L10n.tr("this page") : display
    }

    public static func presentation(agentName: String, url: String?, reason: String?,
                                    waiterState: MCPHandoffWaiterState) -> Presentation {
        let cleanAgent = MCPProtocol.label(agentName)
        let displayAgent = cleanAgent.isEmpty ? L10n.tr("Agent") : cleanAgent
        let cleanReason = reason.map(MCPProtocol.label).flatMap { $0.isEmpty ? nil : $0 }
        let origin = originDisplay(for: url)
        let warningText = " — " + L10n.tr("\(displayAgent) earlier (not isolated for sensitive passwords)")
        let quotedReason = cleanReason.map { " “\($0)”" }
        let buttonTitle: String?
        let buttonVisible: Bool
        let buttonProminent: Bool
        let buttonToolTip: String?
        switch waiterState {
        case .waiting:
            buttonVisible = true
            buttonProminent = true
            buttonTitle = L10n.tr("Return to Agent")
            buttonToolTip = L10n.tr("Return this tab to the waiting agent now.")
        case .connectedNotWaiting:
            buttonVisible = true
            buttonProminent = false
            buttonTitle = L10n.tr("Return (Not Waiting)")
            buttonToolTip = L10n.tr("No agent is actively waiting on tab_handoff(wait). Click only to mark the tab returned for an agent polling status.")
        case .disconnected:
            buttonVisible = false
            buttonProminent = false
            buttonTitle = nil
            buttonToolTip = nil
        }
        let tipBase = "\(origin)\(warningText)\(quotedReason ?? "")"
        return Presentation(
            origin: origin,
            agentName: displayAgent,
            reason: cleanReason,
            warningText: warningText,
            quotedReason: quotedReason,
            buttonTitle: buttonTitle,
            buttonVisible: buttonVisible,
            buttonProminent: buttonProminent,
            buttonToolTip: buttonToolTip,
            bannerToolTip: tipBase,
            waiterState: waiterState
        )
    }

    public static func sidebarCardText(agentName: String, url: String?, reason: String?) -> String {
        let cleanAgent = MCPProtocol.label(agentName)
        let displayAgent = cleanAgent.isEmpty ? L10n.tr("Agent") : cleanAgent
        let cleanReason = reason.map(MCPProtocol.label).flatMap { $0.isEmpty ? nil : $0 }
        let origin = originDisplay(for: url)
        if let cleanReason {
            return MCPProtocol.label("\(origin) — \(displayAgent): “\(cleanReason)”")
        }
        return MCPProtocol.label("\(origin) — " + L10n.tr("\(displayAgent) needs a hand"))
    }
}

public enum MCPHandoffValidation {
    public static let maxReasonBytes = 200
    public static let minWaitTimeoutMs = 1_000
    public static let defaultWaitTimeoutMs = 30_000
    public static let maxWaitTimeoutMs = 120_000
    public static let waitResponseTimeoutMarginSeconds: Double = 5
    public static let allowedActions = ["start", "status", "wait", "resume", "cancel"]

    public static func waitTimeoutMs(from arguments: [String: Any]) -> Int {
        guard let number = arguments["timeoutMs"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,
              number.doubleValue.rounded() == number.doubleValue else {
            return defaultWaitTimeoutMs
        }
        let clamped = min(max(number.doubleValue, Double(minWaitTimeoutMs)), Double(maxWaitTimeoutMs))
        return Int(clamped)
    }

    public static func waitResponseTimeout(arguments: [String: Any]) -> Double {
        Double(waitTimeoutMs(from: arguments)) / 1000.0 + waitResponseTimeoutMarginSeconds
    }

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
            return "action must be one of start, status, wait, resume, cancel."
        }
        if let reason = arguments["reason"] {
            guard action == "start" else {
                return "reason is only allowed with action=start."
            }
            guard let text = reason as? String else {
                return "reason must be a string."
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || text.utf8.count > maxReasonBytes || text.contains(where: \.isNewline)
                || MCPProtocol.label(text).isEmpty {
                return "reason must be a single line of 1–\(maxReasonBytes) bytes."
            }
        }
        if let handoffId = arguments["handoffId"] {
            guard action == "resume" || action == "wait" else {
                return "handoffId is only allowed with action=resume or action=wait."
            }
            guard let text = handoffId as? String, text.count == 36, UUID(uuidString: text) != nil else {
                return "handoffId must be a valid UUID."
            }
        }
        if let timeoutMs = arguments["timeoutMs"] {
            guard action == "wait" else {
                return "timeoutMs is only allowed with action=wait."
            }
            guard let number = timeoutMs as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite,
                  number.doubleValue.rounded() == number.doubleValue else {
                return "timeoutMs must be a whole number."
            }
            if number.doubleValue < Double(minWaitTimeoutMs) || number.doubleValue > Double(maxWaitTimeoutMs) {
                return "timeoutMs must be between \(minWaitTimeoutMs) and \(maxWaitTimeoutMs)."
            }
        }
        return nil
    }
}
