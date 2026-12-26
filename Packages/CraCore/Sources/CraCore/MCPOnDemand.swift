import Foundation

/// An agent's bridge (`Cra --mcp`) that finds no Cra listening opens Cra only when the agent first calls a tool (GitHub
/// #1570). Claude Code starts every stdio MCP server with each session, whether the session uses Cra or not, so a bridge
/// that opened Cra at once had Cra open by itself for every agent session, all day under an agent orchestrator. Until a
/// tools/call, an MCPSession of the bridge's own answers initialize, ping and tools/list as the Cra it would open does,
/// with the tools the user turned off (`disabledTools`, from that Cra's mcp.json) left out. When a call needs Cra, the
/// lines that set up the session (initialize and the notifications) go to Cra first, then the call; Cra's answers to the
/// replayed requests are left out (`replayAnswers`), since the agent has its answers already.
///
/// The bridge comes back to this when the Cra it was connected to closes, as a restart into an update does (#2567): the
/// lines that reach Cra are followed (`passed`), so the next call finds the handshake to replay to the new Cra.
@MainActor
public final class MCPOnDemand {
    /// Cra asks for the place back (MCPIdleRelease). Only the bridge knows if a new request is already on its way.
    public nonisolated static let idleNotice = Data(#"{"jsonrpc":"2.0","method":"notifications/cra/idle"}"#.utf8)

    public enum Step: Equatable, Sendable {
        /// Answered here: the line for the agent, nil for none (a notification).
        case answered(Data?)
        /// The line needs Cra: once connected, send `replay`, then the line. `replayAnswers` are the ids (as
        /// answerID gives them) of the replayed requests, whose answers from Cra the agent doesn't get again.
        case needsCra(replay: [Data], replayAnswers: [String])
    }

    private let session: MCPSession
    private var replay: [Data] = []
    private var replayAnswers: [String] = []
    /// The agent's `initialize` as it came, for `craAnswered`.
    private var initialize: Data?

    public convenience init(disabledTools: Set<String>, serverVersion: String = MCPSession.defaultServerVersion) {
        self.init(disabledTools: { disabledTools }, serverVersion: serverVersion)
    }

    /// `disabledTools` is read for each answer: a session outlives the Cra it started with, and the user may turn tools on
    /// or off meanwhile.
    public init(disabledTools: @escaping () -> Set<String>, serverVersion: String = MCPSession.defaultServerVersion) {
        session = MCPSession(serverVersion: serverVersion)
        session.disabledTools = disabledTools
    }

    /// What the bridge does with `line` from the agent while no Cra is connected.
    public func receive(_ line: Data) -> Step {
        let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        let method = request?["method"] as? String
        if method == "tools/call" { return .needsCra(replay: replay, replayAnswers: replayAnswers) }
        var answer: Data?
        session.receive(line, perform: { _, _, _ in }, completion: { answer = $0 })
        keep(line, request: request, answer: answer)
        return .answered(answer)
    }

    /// `line` went to a connected Cra, which answers it: only the session's handshake is followed here.
    public func passed(_ line: Data) {
        // The handshake is over after a session's first lines: the rest (calls up to 1 MB) isn't read.
        guard replay.count < 2, let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              ["initialize", "notifications/initialized"].contains(request["method"] as? String) else { return }
        var answer: Data?
        session.receive(line, perform: { _, _, _ in }, completion: { answer = $0 })
        keep(line, request: request, answer: answer)
    }

    /// What a connected Cra itself answered to the agent's `initialize`: the replay offers what that answer granted.
    public func craAnswered(initialize answer: Data) {
        guard let initialize, !replay.isEmpty else { return }
        let request = (try? JSONSerialization.jsonObject(with: initialize)) as? [String: Any]
        replay[0] = Self.replayedInitialize(initialize, request: request, answer: answer)
    }

    /// Keeps a line of the handshake for the replay: the `initialize` that was accepted, and `notifications/initialized`
    /// after it. Any other notification is about the Cra it was sent to (a call cancelled there).
    private func keep(_ line: Data, request: [String: Any]?, answer: Data?) {
        switch request?["method"] as? String {
        case "initialize":
            guard replay.isEmpty, let id = request?["id"], let key = Self.key(id), Self.hasResult(answer) else { return }
            initialize = line
            replay = [Self.replayedInitialize(line, request: request, answer: answer)]
            replayAnswers = [key]
        case "notifications/initialized":
            if replay.count == 1 { replay.append(line) }
        default: break
        }
    }

    private nonisolated static func hasResult(_ answer: Data?) -> Bool {
        ((answer.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any])?["result"] != nil
    }

    /// Drops an un-advertised `cra.replOnly` from the replayed `initialize` so enabling `allowsRepl` before the first
    /// call can't turn on compact mode in Cra without the client ever receiving handshake confirmation.
    private nonisolated static func replayedInitialize(_ line: Data, request: [String: Any]?, answer: Data?) -> Data {
        if let answer,
           let reply = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any],
           let result = reply["result"] as? [String: Any],
           let caps = result["capabilities"] as? [String: Any],
           let exp = caps["experimental"] as? [String: Any],
           exp["cra.replOnly"] != nil {
            return line
        }
        guard var req = request,
              var params = req["params"] as? [String: Any],
              var caps = params["capabilities"] as? [String: Any],
              var exp = caps["experimental"] as? [String: Any],
              exp["cra.replOnly"] != nil else {
            return line
        }
        exp.removeValue(forKey: "cra.replOnly")
        if exp.isEmpty {
            caps.removeValue(forKey: "experimental")
        } else {
            caps["experimental"] = exp
        }
        params["capabilities"] = caps
        req["params"] = params
        return (try? JSONSerialization.data(withJSONObject: req, options: [.sortedKeys])) ?? line
    }

    /// Injects `params.capabilities.experimental["cra.replOnly"] = {}` into a well-formed JSON-RPC `initialize`
    /// request for `Cra --mcp --repl-only`, preserving sibling experimental keys. Non-`initialize` traffic and
    /// malformed `initialize` requests pass through unchanged so `MCPSession` still returns `-32602`; non-object
    /// `experimental`, existing `cra.replOnly`, and rewrites exceeding `MCPProtocol.messageLimit` are left intact.
    /// Returns `handledInitialize == true` only for well-formed `initialize` requests that advance `MCPSession`
    /// past `.fresh`, so callers can disable inspection after the handshake.
    public nonisolated static func injectReplOnlyCapability(into line: Data) -> (line: Data, handledInitialize: Bool) {
        guard var request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              request["jsonrpc"] as? String == "2.0",
              request["method"] as? String == "initialize",
              let id = request["id"], MCPProtocol.isValidRequestID(id),
              var params = request["params"] as? [String: Any],
              params["protocolVersion"] is String,
              var capabilities = params["capabilities"] as? [String: Any],
              let client = params["clientInfo"] as? [String: Any],
              client["name"] is String, client["version"] is String else {
            return (line, false)
        }
        var experimental: [String: Any]
        if let existing = capabilities["experimental"] {
            guard let object = existing as? [String: Any] else { return (line, true) }
            if object["cra.replOnly"] != nil { return (line, true) }
            experimental = object
        } else {
            experimental = [:]
        }
        experimental["cra.replOnly"] = [:] as [String: Any]
        capabilities["experimental"] = experimental
        params["capabilities"] = capabilities
        request["params"] = params
        guard let rewritten = try? JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]),
              rewritten.count <= MCPProtocol.messageLimit else {
            return (line, true)
        }
        return (rewritten, true)
    }

    /// The id a line from Cra answers, in the form replayAnswers holds; nil for a line that answers no request.
    public nonisolated static func answerID(_ line: Data) -> String? {
        // Cra's own results start with their id: found without reading the rest, which may be a 1 MB screenshot.
        let head = String(decoding: line.prefix(MCPLines.kept), as: UTF8.self)
        if let start = head.range(of: #"^\{"id":(-?\d{1,15}|"[^"\\]{0,200}"),"jsonrpc":"2\.0","result":"#, options: .regularExpression),
           let end = head[start].range(of: #","jsonrpc":"#) {
            return String(head[start][..<end.lowerBound].dropFirst(#"{"id":"#.count))
        }
        guard let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], reply["method"] == nil,
              let id = reply["id"], !(id is NSNull) else { return nil }
        return key(id)
    }

    /// The answer to the tool call `line` when Cra can't be reached: the call fails with `message`, and the session goes
    /// on, so the agent's next call tries again.
    public nonisolated static func failedCall(_ line: Data, message: String) -> Data? {
        let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        let id = request?["id"].flatMap { $0 is NSNull ? nil : $0 } ?? NSNull()
        return try? JSONSerialization.data(withJSONObject: MCPProtocol.result(id: id, value: MCPError.content(message, code: .failed)),
                                           options: [.sortedKeys])
    }

    /// The tools the user turned off, from the mcp.json of the Cra the bridge opens (`settings`, nil when it has none).
    public nonisolated static func disabledTools(settings: Data?) -> Set<String> {
        MCPSettings.decode(settings).disabledTools
    }

    /// The answer to the agent's request `line` when Cra closed before it answered (it quit, or restarted into an
    /// update). A call isn't sent again: Cra may have run it already, and a second click or message isn't the same as one.
    public nonisolated static func closedReply(to line: Data) -> Data? {
        let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        if request?["method"] as? String == "tools/call" { return failedCall(line, message: closedMessage) }
        return try? JSONSerialization.data(withJSONObject: MCPProtocol.error(id: request?["id"] ?? NSNull(), code: -32000, message: closedMessage),
                                           options: [.sortedKeys])
    }

    public nonisolated static let closedMessage = "Cra closed before it answered (it quit or restarted), so this may or may not have happened. The next call connects to Cra again: look at the page before you repeat it."

    public nonisolated static func isInitialize(_ line: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: line)) as? [String: Any])?["method"] as? String == "initialize"
    }

    /// The id of the agent's request `line`, in the form answerID gives; nil for a notification.
    public nonisolated static func requestID(_ line: Data) -> String? {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], request["method"] != nil,
              let id = request["id"], !(id is NSNull) else { return nil }
        return key(id)
    }

    /// The id of the request `line` cancels, in the form requestID gives; nil for any other line.
    fileprivate nonisolated static func cancelledID(_ line: Data) -> String? {
        guard let note = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              note["method"] as? String == "notifications/cancelled",
              let id = (note["params"] as? [String: Any])?["requestId"], !(id is NSNull) else { return nil }
        return key(id)
    }

    private nonisolated static func key(_ id: Any) -> String? {
        (try? JSONSerialization.data(withJSONObject: id, options: [.fragmentsAllowed, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) }
    }
}

/// The requests one connection to Cra hasn't answered yet, so the bridge can answer them when that Cra closes (#2567).
public struct MCPUnanswered: Sendable {
    private var lines: [(id: String, line: Data)] = []
    public init() {}
    public var isEmpty: Bool { lines.isEmpty }

    /// The agent's `line` goes to Cra. A request it cancels may get no answer, from Cra or from the bridge.
    public mutating func sent(_ line: Data) {
        if let id = MCPOnDemand.requestID(line) {
            lines.append((id, line))
        } else if let id = MCPOnDemand.cancelledID(line) {
            answered(id)
        }
    }

    /// Cra answered the request `id` (MCPOnDemand.answerID).
    public mutating func answered(_ id: String) {
        if let at = lines.firstIndex(where: { $0.id == id }) { lines.remove(at: at) }
    }

    /// Takes back `line`, which couldn't be sent. False when it isn't here (it was answered already).
    public mutating func takeBack(_ line: Data) -> Bool {
        guard let at = lines.lastIndex(where: { $0.line == line }) else { return false }
        lines.remove(at: at)
        return true
    }

    /// Everything still unanswered, in the order it was sent; the list is empty after it.
    public mutating func takeAll() -> [Data] {
        defer { lines = [] }
        return lines.map(\.line)
    }
}
