import Foundation

/// `page_wait event=…`: the next console message, response, dialog, finished download or closing of a tab, so an agent
/// waits for one instead of polling page_console and page_network.
///
/// A tab runs one action at a time, so an agent clicks first and waits second. An event therefore counts from the start
/// of the agent's last action on the tab (`Window`), not from the start of the wait, and is reported once.
public enum MCPEventWait {
    public enum Kind: String, CaseIterable, Sendable {
        case console, response, dialog, download, closed
    }

    /// Tools that act on the page. Each starts a new window: what happened before it no longer counts.
    public static func startsWindow(_ tool: String) -> Bool {
        MCPProtocol.inputTools.contains(tool)
            || ["page_navigate", "page_history", "page_evaluate", "page_dialog", "page_download"].contains(tool)
    }

    public static func kind(_ arguments: [String: Any]) -> Kind? {
        (arguments["event"] as? String).flatMap(Kind.init(rawValue:))
    }

    public static let matchLimit = 512

    /// What's wrong with a page_wait's event arguments, nil when nothing is.
    public static func problem(arguments: [String: Any]) -> String? {
        guard let kind = kind(arguments) else {
            if arguments["match"] != nil { return "match needs event." }
            if arguments["level"] != nil { return "level needs event=console." }
            return nil
        }
        if ["selector", "state", "text", "notText", "title", "url", "urlPrefix"].contains(where: { arguments[$0] != nil }) {
            return "event doesn't go with selector, state, text, notText, title, url or urlPrefix."
        }
        if arguments["level"] != nil, kind != .console { return "level needs event=console." }
        if let match = arguments["match"] as? String {
            guard kind == .console || kind == .response || kind == .dialog else {
                return "match goes with event=console, response or dialog."
            }
            if match.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "match must not be empty." }
            if match.utf8.count > matchLimit { return "match must be at most \(matchLimit) bytes." }
        }
        return nil
    }

    static func matches(_ text: String, _ match: String?) -> Bool {
        guard let match else { return true }
        return text.range(of: match.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive) != nil
    }

    /// The dialog open now, when it is the one waited for.
    public static func matches(dialog: [String: Any], match: String?) -> Bool {
        matches(dialog["message"] as? String ?? "", match)
    }

    /// What a wait that ended without its event says. Capture that this wait itself turned on can't have seen what came
    /// before it, and an agent told only "timed out" would repeat a click that worked.
    public static func timeoutMessage(_ kind: Kind, captureStarted: Bool) -> String {
        let what = switch kind {
        case .console: "no matching console message came"
        case .response: "no matching response arrived"
        case .dialog: "no matching dialog opened"
        case .download: "no download ended"
        case .closed: "the tab is still open"
        }
        var text = "Wait timed out; \(what)."
        if kind == .response, captureStarted {
            text += " Capture started with this wait, so an earlier response wasn't seen. It is on now. Check the page before repeating an action."
        }
        return text
    }

    public static func timedOut(_ kind: Kind, captureStarted: Bool) -> [String: Any] {
        timedOut(timeoutMessage(kind, captureStarted: captureStarted), unmet: "event")
    }

    /// Every page_wait that ends without what it waited for.
    public static func timedOut(_ message: String, unmet: String) -> [String: Any] {
        var result = MCPProtocol.content(message, failed: true)
        result["structuredContent"] = ["wait": ["unmet": unmet], "error": MCPError.payload(code: .timedOut)]
        return result
    }

    /// Since when events count for one agent on one tab, and which it has already been told about.
    public struct Window: Equatable, Sendable {
        public let since: Date
        private var reported: [Kind: Set<Int>] = [:]

        public init(since: Date) { self.since = since }

        public func excluded(_ kind: Kind) -> Set<Int> { reported[kind] ?? [] }
        public mutating func report(_ kind: Kind, id: Int) { reported[kind, default: []].insert(id) }
    }
}

/// How the downloads a sidebar tab started ended. Only that they did: the file's name, address and place are the
/// user's, and stay out of an agent's answers as in an action's change report (MCPDownloadObservation).
public struct MCPDownloadEndings: Equatable, Sendable {
    public static let limit = 100

    public struct Ending: Equatable, Sendable {
        public let id: Int
        public let status: String
        public let at: Date
    }

    private var endings: [Ending] = []

    public init() {}

    public mutating func record(id: UInt32, state: MCPDownloadObservation.State, at date: Date) {
        let status: String
        switch state {
        case .complete: status = "completed"
        case .cancelled: status = "cancelled"
        case .interrupted: status = "failed"
        case .inProgress:
            // A failed download can be resumed: it hasn't ended after all.
            endings.removeAll { $0.id == Int(id) }
            return
        case .removed: return
        }
        // Chromium reports a finished download more than once.
        guard !endings.contains(where: { $0.id == Int(id) && $0.status == status }) else { return }
        endings.removeAll { $0.id == Int(id) }
        endings.append(Ending(id: Int(id), status: status, at: date))
        if endings.count > Self.limit { endings.removeFirst(endings.count - Self.limit) }
    }

    public func first(in window: MCPEventWait.Window) -> Ending? {
        let seen = window.excluded(.download)
        return endings.first { $0.at.isAtOrAfter(window.since) && !seen.contains($0.id) }
    }
}
