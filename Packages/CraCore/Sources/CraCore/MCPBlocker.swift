import Foundation

/// A non-JavaScript browser prompt or external app block surfaced read-only to MCP callers.
public struct MCPBlocker: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case externalApp = "external_app"
        case permission
        case bubble
    }

    public enum State: String, Equatable, Sendable {
        case blocked, waiting, denied, ignored, cancelled
    }

    public let id: UUID
    public let kind: Kind
    public let state: State
    public let scheme: String?
    public let origin: String?
    public let detail: String?

    public init(
        id: UUID = UUID(),
        kind: Kind,
        state: State,
        scheme: String? = nil,
        origin: String? = nil,
        detail: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.state = state
        self.scheme = scheme.flatMap(Self.sanitizeScheme)
        self.origin = origin
        self.detail = detail
    }

    /// Each kind CraEngine's permission bits name (PermissionPrompt's list, plus camera, microphone and location), as a
    /// fixed word an agent reads: never the page's own text.
    public static let permissionNames: [(kind: UInt, name: String)] = [
        (1, "camera"), (2, "microphone"), (4, "location"), (8, "notifications"),
        (1 << 5, "clipboard"), (1 << 6, "window_management"), (1 << 7, "local_network"), (1 << 8, "local_apps"),
        (1 << 9, "storage_access"), (1 << 10, "top_level_storage_access"), (1 << 11, "local_fonts"),
        (1 << 12, "idle_detection"), (1 << 13, "midi"), (1 << 14, "multiple_downloads"), (1 << 15, "keyboard_lock"),
        (1 << 16, "pointer_lock"), (1 << 17, "protected_media"), (1 << 18, "protocol_handler"), (1 << 19, "ar"),
        (1 << 20, "vr"), (1 << 21, "hand_tracking"), (1 << 22, "motion_sensors"), (1 << 23, "persistent_storage"),
        (1 << 24, "identity_provider"), (1 << 25, "captured_surface_control"), (1 << 26, "web_app_installation"),
        (1 << 27, "file_system"), (1 << 28, "auto_sign_in"),
    ]

    /// What a permission request with CraEngine's `kinds` asks for, as permissionNames' words joined by commas
    /// ("browser_permission" for a kind CraEngine can't name).
    public static func permissionDetail(kinds: UInt) -> String {
        let names = permissionNames.filter { kinds & $0.kind != 0 }.map(\.name)
        let unnamed = kinds & ~permissionNames.reduce(0) { $0 | $1.kind } != 0
        return (names + (unnamed || names.isEmpty ? ["browser_permission"] : [])).joined(separator: ",")
    }

    /// Resolves a unique owner matching `hostID`; returns nil on zero or ambiguous multiple matches.
    public static func resolveUniqueHostOwner<Owner>(
        hostID: ObjectIdentifier,
        candidates: [(owner: Owner, hostID: ObjectIdentifier?)]
    ) -> Owner? {
        let matches = candidates.compactMap { $0.hostID == hostID ? $0.owner : nil }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Extracts and validates an RFC 3986 scheme without leaking any target path, address, or query.
    public static func sanitizeScheme(_ raw: String) -> String? {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let head = raw[..<colon].lowercased()
        guard let first = head.unicodeScalars.first,
              (first.value >= 97 && first.value <= 122),
              head.unicodeScalars.allSatisfy({ s in
                  let v = s.value
                  return (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || v == 43 || v == 45 || v == 46
              }) else { return nil }
        return head + ":"
    }

    public var dictionary: [String: Any] {
        var dict: [String: Any] = ["kind": kind.rawValue, "state": state.rawValue]
        if let scheme { dict["scheme"] = scheme }
        if let origin { dict["origin"] = origin }
        if let detail { dict["detail"] = detail }
        return dict
    }
}

/// FIFO queue + terminal blocker state per page, token-guarded so overlapping prompts never overwrite the head
/// prompt and late/stale callbacks after withdrawal, navigation, or page close never clear or replay state.
public struct MCPBlockerStore<Key: Hashable & Sendable>: Sendable {
    private struct PageState: Sendable {
        var queue: [MCPBlocker] = []
        var terminal: MCPBlocker?
    }

    private var pages: [Key: PageState] = [:]

    public init() {}

    public func current(for key: Key) -> MCPBlocker? {
        guard let state = pages[key] else { return nil }
        return state.queue.first ?? state.terminal
    }

    @discardableResult
    public mutating func set(_ blocker: MCPBlocker, for key: Key) -> UUID {
        var state = pages[key] ?? PageState()
        if blocker.state == .waiting {
            state.queue.append(blocker)
            state.terminal = nil
        } else {
            state.terminal = blocker
        }
        pages[key] = state
        return blocker.id
    }

    public mutating func clear(for key: Key, token: UUID? = nil) {
        guard let token else {
            pages.removeValue(forKey: key)
            return
        }
        guard var state = pages[key] else { return }
        if let idx = state.queue.firstIndex(where: { $0.id == token }) {
            state.queue.remove(at: idx)
        } else if state.terminal?.id == token {
            state.terminal = nil
        } else {
            return
        }
        if state.queue.isEmpty && state.terminal == nil {
            pages.removeValue(forKey: key)
        } else {
            pages[key] = state
        }
    }

    public mutating func finish(for key: Key, token: UUID, state newState: MCPBlocker.State) {
        guard var page = pages[key], let idx = page.queue.firstIndex(where: { $0.id == token }) else { return }
        let current = page.queue.remove(at: idx)
        if page.queue.isEmpty, newState != .waiting {
            page.terminal = MCPBlocker(
                id: token,
                kind: current.kind,
                state: newState,
                scheme: current.scheme,
                origin: current.origin,
                detail: current.detail
            )
        }
        if page.queue.isEmpty && page.terminal == nil {
            pages.removeValue(forKey: key)
        } else {
            pages[key] = page
        }
    }

    public mutating func didNavigate(for key: Key, isMainFrame: Bool) {
        guard isMainFrame else { return }
        pages.removeValue(forKey: key)
    }

    public mutating func remove(for key: Key) {
        pages.removeValue(forKey: key)
    }

    public mutating func removeAll() {
        pages.removeAll()
    }
}

/// Tracks bubble windows with weak owner references and deterministic NotificationCenter observer removal.
@MainActor
public final class MCPBubbleBlockerTracker<Owner: AnyObject> {
    private struct Entry {
        weak var owner: Owner?
        let token: UUID
        let observer: NSObjectProtocol?
    }

    private nonisolated(unsafe) var entries: [ObjectIdentifier: Entry] = [:]
    private nonisolated(unsafe) var windowObservers: [ObjectIdentifier: [NSObjectProtocol]] = [:]
    private let center: NotificationCenter
    private let onRelease: @MainActor (Owner, UUID) -> Void

    public init(center: NotificationCenter = .default, onRelease: @escaping @MainActor (Owner, UUID) -> Void) {
        self.center = center
        self.onRelease = onRelease
    }

    deinit {
        for entry in entries.values {
            if let observer = entry.observer { center.removeObserver(observer) }
        }
        for observers in windowObservers.values {
            for observer in observers { center.removeObserver(observer) }
        }
    }

    public var activeCount: Int { entries.count }

    public func isTracking(windowID: ObjectIdentifier) -> Bool {
        entries[windowID] != nil
    }

    public func hasObservers(windowID: ObjectIdentifier) -> Bool {
        windowObservers[windowID] != nil
    }

    public func track(
        windowID: ObjectIdentifier,
        owner: Owner,
        token: UUID,
        closeNotificationName: Notification.Name? = nil,
        closeObject: AnyObject? = nil
    ) {
        releaseBlockerEntry(windowID: windowID)
        let observer = closeNotificationName.map { name in
            center.addObserver(forName: name, object: closeObject, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.release(windowID: windowID) }
            }
        }
        entries[windowID] = Entry(owner: owner, token: token, observer: observer)
    }

    @discardableResult
    public func attachObservers(
        windowID: ObjectIdentifier,
        closeNotificationName: Notification.Name? = nil,
        closeObject: AnyObject? = nil,
        register: () -> [NSObjectProtocol]
    ) -> Bool {
        guard windowObservers[windowID] == nil else { return false }
        var tokens = register()
        if let name = closeNotificationName {
            let closeToken = center.addObserver(forName: name, object: closeObject, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.release(windowID: windowID) }
            }
            tokens.append(closeToken)
        }
        windowObservers[windowID] = tokens
        return true
    }

    public func release(windowID: ObjectIdentifier) {
        releaseBlockerEntry(windowID: windowID)
        if let observers = windowObservers.removeValue(forKey: windowID) {
            for observer in observers { center.removeObserver(observer) }
        }
    }

    private func releaseBlockerEntry(windowID: ObjectIdentifier) {
        guard let entry = entries.removeValue(forKey: windowID) else { return }
        if let observer = entry.observer { center.removeObserver(observer) }
        if let owner = entry.owner { onRelease(owner, entry.token) }
    }
}
