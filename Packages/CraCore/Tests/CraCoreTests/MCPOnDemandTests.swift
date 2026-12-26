import CraCore
import Foundation
import Testing

@MainActor
struct MCPOnDemandTests {
    private func line(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func reply(_ step: MCPOnDemand.Step) throws -> [String: Any] {
        guard case .answered(let data?) = step else { Issue.record("not answered: \(step)"); return [:] }
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private let initialize: [String: Any] = ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
        "protocolVersion": "2025-06-18", "capabilities": [:] as [String: Any],
        "clientInfo": ["name": "claude-code", "version": "2.1.332"]]]
    private let initialized: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/initialized"]

    /// Claude Code starts every MCP server with each session: the handshake is answered without Cra, as Cra answers it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1570")) func handshakeIsAnsweredWithoutCra() throws {
        let bridge = MCPOnDemand(disabledTools: ["page_evaluate"])
        let hello = try reply(bridge.receive(line(initialize)))
        let result = try #require(hello["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "cra")
        #expect(bridge.receive(line(initialized)) == .answered(nil))
        #expect(try reply(bridge.receive(line(["jsonrpc": "2.0", "id": 1, "method": "ping"])))["result"] != nil)
        let list = try reply(bridge.receive(line(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])))
        let names = ((list["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        #expect(names.contains("tab_open"))
        #expect(!names.contains("page_evaluate"))
        #expect(names.count == MCPProtocol.tools.count - 1)
    }

    /// The first tool call needs Cra: the session's initialize and notification go first, and Cra's answer to that
    /// initialize is the one left out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1570")) func toolCallReplaysTheHandshake() throws {
        let bridge = MCPOnDemand(disabledTools: [])
        _ = bridge.receive(line(initialize))
        _ = bridge.receive(line(initialized))
        _ = bridge.receive(line(["jsonrpc": "2.0", "id": 1, "method": "ping"]))
        _ = bridge.receive(line(["jsonrpc": "2.0", "id": 2, "method": "tools/list"]))
        let call = line(["jsonrpc": "2.0", "id": "c", "method": "tools/call", "params": ["name": "tabs_list", "arguments": [:] as [String: Any]]])
        #expect(bridge.receive(call) == .needsCra(replay: [line(initialize), line(initialized)], replayAnswers: ["0"]))
        #expect(MCPOnDemand.answerID(line(["jsonrpc": "2.0", "id": 0, "result": [:] as [String: Any]])) == "0")
        #expect(MCPOnDemand.answerID(line(["jsonrpc": "2.0", "id": "c", "result": [:] as [String: Any]])) == "\"c\"")
        #expect(MCPOnDemand.answerID(line(["jsonrpc": "2.0", "method": "notifications/progress", "id": 0])) == nil)
    }

    /// Cra restarted into an update: the lines that went to the old Cra are replayed to the new one, once each, and
    /// nothing that was about the old one's calls (Claude's desktop app never starts an ended bridge again).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2567")) func aConnectedSessionIsReplayedToTheNextCra() throws {
        let bridge = MCPOnDemand(disabledTools: [])
        let call = line(["jsonrpc": "2.0", "id": "c", "method": "tools/call", "params": ["name": "tabs_list", "arguments": [:] as [String: Any]]])
        bridge.passed(line(initialize))
        bridge.passed(line(initialized))
        bridge.passed(call)
        bridge.passed(line(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": "c"]]))
        bridge.passed(line(initialized))
        let replayed = MCPOnDemand.Step.needsCra(replay: [line(initialize), line(initialized)], replayAnswers: ["0"])
        #expect(try reply(bridge.receive(line(["jsonrpc": "2.0", "id": 4, "method": "tools/list"])))["result"] != nil)
        #expect(bridge.receive(line(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": "c"]])) == .answered(nil))
        #expect(bridge.receive(call) == replayed)
        #expect(bridge.receive(call) == replayed, "a second restart")
    }

    /// The new Cra is offered what the old one granted: compact mode only when the old Cra's own answer had it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2567")) func theReplayFollowsCrasOwnAnswer() throws {
        let compact: [String: Any] = ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
            "protocolVersion": "2025-11-25", "capabilities": ["experimental": ["cra.replOnly": [:] as [String: Any]]],
            "clientInfo": ["name": "claude-code", "version": "2.1.332"]]]
        let call = line(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "tabs_list"]])
        func replayedInitialize(granted: Bool) throws -> String {
            let bridge = MCPOnDemand(disabledTools: [])
            bridge.passed(line(compact))
            let capabilities: [String: Any] = granted ? ["experimental": ["cra.replOnly": [:] as [String: Any]]] : [:]
            bridge.craAnswered(initialize: line(["jsonrpc": "2.0", "id": 0, "result": ["protocolVersion": "2025-11-25", "capabilities": capabilities]]))
            guard case .needsCra(let replay, _) = bridge.receive(call) else { Issue.record("expected needsCra"); return "" }
            return String(decoding: try #require(replay.first), as: UTF8.self)
        }
        #expect(try replayedInitialize(granted: true).contains("cra.replOnly"))
        #expect(try !replayedInitialize(granted: false).contains("cra.replOnly"))
    }

    /// tools/list after a restart follows the settings as they are then, not as they were when the bridge started.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2567")) func turnedOffToolsAreReadForEachAnswer() throws {
        var off: Set<String> = ["history_search"]
        let bridge = MCPOnDemand(disabledTools: { off })
        _ = bridge.receive(line(initialize))
        _ = bridge.receive(line(initialized))
        func names() throws -> [String] {
            let list = try reply(bridge.receive(line(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])))
            return ((list["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        let before = try names()
        #expect(before.contains("tab_open") && !before.contains("history_search"))
        off = []
        #expect(try names().contains("history_search"))
    }

    /// What Cra left unanswered when it closed gets an answer under its own id: a call says it may have run.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2567")) func requestsCraLeftAreAnswered() throws {
        let first = line(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "tab_close"]])
        let second = line(["jsonrpc": "2.0", "id": "two", "method": "tools/call", "params": ["name": "page_click"]])
        let list = line(["jsonrpc": "2.0", "id": 3, "method": "tools/list"])
        var unanswered = MCPUnanswered()
        for sent in [first, line(initialized), second, list] { unanswered.sent(sent) }
        unanswered.answered("1")
        let (tookList, tookFirst) = (unanswered.takeBack(list), unanswered.takeBack(first))
        #expect(tookList)
        #expect(!tookFirst, "answered already")
        let (left, after) = (unanswered.takeAll(), unanswered.takeAll())
        #expect(left == [second])
        #expect(after.isEmpty)

        let closed = try #require(MCPOnDemand.closedReply(to: second).flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(closed["id"] as? String == "two")
        let result = try #require(closed["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == true)
        #expect(((result["content"] as? [[String: Any]])?.first?["text"] as? String)?.contains("may or may not have happened") == true)
        let other = try #require(MCPOnDemand.closedReply(to: list).flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(other["id"] as? Int == 3)
        #expect((other["error"] as? [String: Any])?["code"] as? Int == -32000)
    }

    /// An answer's id is found the same way whether or not the rest is read (a screenshot's answer is up to 1 MB).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2567")) func answerIDsAreFoundWithoutReadingTheRest() {
        let big = String(repeating: "A", count: 1_000_000)
        #expect(MCPOnDemand.answerID(Data(#"{"id":12,"jsonrpc":"2.0","result":{"data":"\#(big)"}}"#.utf8)) == "12")
        #expect(MCPOnDemand.answerID(Data(#"{"id":"a-1","jsonrpc":"2.0","result":{}}"#.utf8)) == MCPOnDemand.requestID(line(["jsonrpc": "2.0", "id": "a-1", "method": "ping"])))
        #expect(MCPOnDemand.answerID(Data(#"{"id":"a\"1","jsonrpc":"2.0","result":{}}"#.utf8)) == MCPOnDemand.requestID(line(["jsonrpc": "2.0", "id": "a\"1", "method": "ping"])))
        #expect(MCPOnDemand.requestID(line(initialized)) == nil)
        #expect(MCPOnDemand.isInitialize(line(initialize)))
        #expect(!MCPOnDemand.isInitialize(line(initialized)))
    }

    /// A call Cra can't take fails with the reason, under the call's id, and the session goes on.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1570")) func unreachableCallFails() throws {
        let call = line(["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "tabs_list"]])
        let data = try #require(MCPOnDemand.failedCall(call, message: "Cra didn't open."))
        let answer = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(answer["id"] as? Int == 7)
        let result = try #require(answer["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == true)
    }

    @Test func failedCallAttachesStructuredError() throws {
        let call = line(["jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "tabs_list"]])
        let data = try #require(MCPOnDemand.failedCall(call, message: "Cra didn't open."))
        let answer = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try #require(answer["result"] as? [String: Any])
        let structured = try #require(result["structuredContent"] as? [String: Any])
        #expect((structured["error"] as? [String: String]) == ["code": "failed"])
    }

    @Test func disabledToolsCapabilityIsAnsweredWithoutCra() throws {
        let bridge = MCPOnDemand(disabledTools: ["page_evaluate", "history_search"])
        let initWithDisabled: [String: Any] = ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
            "protocolVersion": "2025-06-18",
            "capabilities": ["experimental": ["cra.disabledTools": [:] as [String: Any]]],
            "clientInfo": ["name": "claude-code", "version": "2.1.332"]]]
        let hello = try reply(bridge.receive(line(initWithDisabled)))
        let caps = try #require((hello["result"] as? [String: Any])?["capabilities"] as? [String: Any])
        let exp = try #require(caps["experimental"] as? [String: Any])
        let advertised = try #require(exp["cra.disabledTools"] as? [String: [[String: String]]])
        #expect(advertised["tools"] == [
            ["name": "history_search", "setting": "allowsHistory"],
            ["name": "page_evaluate", "setting": "allowsScripts"],
        ])
    }

    /// tools/list leaves out what that Cra's mcp.json turns off, and turns off by default what it does with none.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1570")) func turnedOffToolsFollowTheSettingsFile() {
        #expect(MCPOnDemand.disabledTools(settings: nil) == ["page_evaluate", "page_mock", "browser_headers", "history_search", "browser_repl"])
        let scriptsAndHistory = Data(#"{"allowsScripts":true,"allowsHistory":true}"#.utf8)
        #expect(MCPOnDemand.disabledTools(settings: scriptsAndHistory) == ["browser_repl"])
        let allAllowed = Data(#"{"allowsScripts":true,"allowsHistory":true,"allowsRepl":true}"#.utf8)
        #expect(MCPOnDemand.disabledTools(settings: allAllowed).isEmpty)
    }

    @Test func replOnlyCompactHandshakeAnsweredWithoutCra() throws {
        let initCompact: [String: Any] = ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
            "protocolVersion": "2025-11-25",
            "capabilities": ["experimental": ["cra.replOnly": [:] as [String: Any]]],
            "clientInfo": ["name": "claude-code", "version": "2.1.332"],
        ]]

        // When allowsRepl is enabled (browser_repl not disabled), cold-start answers compact handshake without Cra.
        let enabledBridge = MCPOnDemand(disabledTools: ["history_search"])
        let hello = try reply(enabledBridge.receive(line(initCompact)))
        let exp = try #require(((hello["result"] as? [String: Any])?["capabilities"] as? [String: Any])?["experimental"] as? [String: Any])
        let replOnly = try #require(exp["cra.replOnly"] as? [String: Any])
        #expect(replOnly.isEmpty)
        #expect(enabledBridge.receive(line(initialized)) == .answered(nil))
        let compactList = try reply(enabledBridge.receive(line(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])))
        let compactNames = ((compactList["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        #expect(compactNames == ["browser_repl"])
        let call = line(["jsonrpc": "2.0", "id": "r1", "method": "tools/call", "params": ["name": "browser_repl", "arguments": ["code": "return 1;"]]])
        #expect(enabledBridge.receive(call) == .needsCra(replay: [line(initCompact), line(initialized)], replayAnswers: ["0"]))

        // When allowsRepl is off (default), cold-start does NOT advertise cra.replOnly, omits browser_repl from
        // tools/list, and strips cra.replOnly from the replayed initialize so enabling allowsRepl before first
        // tools/call cannot silently activate compact mode in Cra without client negotiation.
        let disabledBridge = MCPOnDemand(disabledTools: MCPOnDemand.disabledTools(settings: nil))
        let disabledHello = try reply(disabledBridge.receive(line(initCompact)))
        #expect(((disabledHello["result"] as? [String: Any])?["capabilities"] as? [String: Any])?["experimental"] == nil)
        #expect(disabledBridge.receive(line(initialized)) == .answered(nil))
        let defaultList = try reply(disabledBridge.receive(line(["jsonrpc": "2.0", "id": 3, "method": "tools/list"])))
        let defaultNames = ((defaultList["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        #expect(defaultNames.count == 37)
        #expect(!defaultNames.contains("browser_repl"))

        guard case .needsCra(let replayedLines, let replayIDs) = disabledBridge.receive(call) else {
            Issue.record("expected .needsCra for first tools/call")
            return
        }
        #expect(replayIDs == ["0"])
        // Simulate Cra waking up later with allowsRepl now ON: replaying into a live MCPSession must NOT enter compact mode.
        let liveSession = MCPSession()
        liveSession.disabledTools = { [] }
        for replayed in replayedLines {
            liveSession.receive(replayed, perform: { _, _, _ in }, completion: { _ in })
        }
        var liveListReply: Data?
        liveSession.receive(line(["jsonrpc": "2.0", "id": 4, "method": "tools/list"]), perform: { _, _, _ in }, completion: { liveListReply = $0 })
        let liveListObj = try #require(liveListReply.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let liveNames = ((liveListObj["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        #expect(liveNames.count == MCPProtocol.tools.count)
        #expect(liveNames.contains("browser_repl") && liveNames.contains("tabs_list"))
    }

    @Test func injectReplOnlyCapabilityHandlesValidEdgeCasesAndMalformedInitialize() throws {
        let plain = line(initialize)
        let injected = MCPOnDemand.injectReplOnlyCapability(into: plain)
        #expect(injected.handledInitialize)
        let injectedObj = try #require(JSONSerialization.jsonObject(with: injected.line) as? [String: Any])
        let injectedExp = try #require(((injectedObj["params"] as? [String: Any])?["capabilities"] as? [String: Any])?["experimental"] as? [String: Any])
        #expect((injectedExp["cra.replOnly"] as? [String: Any])?.isEmpty == true)

        let withPayload = line(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
            "protocolVersion": MCPProtocol.version,
            "capabilities": ["roots": ["listChanged": true], "experimental": ["cra.payload": [:] as [String: Any]]],
            "clientInfo": ["name": "codex", "version": "1.0"],
        ]])
        let merged = MCPOnDemand.injectReplOnlyCapability(into: withPayload)
        #expect(merged.handledInitialize)
        let mergedObj = try #require(JSONSerialization.jsonObject(with: merged.line) as? [String: Any])
        let mergedCaps = try #require((mergedObj["params"] as? [String: Any])?["capabilities"] as? [String: Any])
        #expect((mergedCaps["roots"] as? [String: Bool]) == ["listChanged": true])
        let mergedExp = try #require(mergedCaps["experimental"] as? [String: Any])
        #expect(mergedExp["cra.payload"] != nil)
        #expect((mergedExp["cra.replOnly"] as? [String: Any])?.isEmpty == true)

        let existingRepl = line(["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": [
            "protocolVersion": MCPProtocol.version,
            "capabilities": ["experimental": ["cra.replOnly": ["custom": 1]]],
            "clientInfo": ["name": "codex", "version": "1.0"],
        ]])
        let preservedExisting = MCPOnDemand.injectReplOnlyCapability(into: existingRepl)
        #expect(preservedExisting.handledInitialize && preservedExisting.line == existingRepl)

        let existingNonObjRepl = line(["jsonrpc": "2.0", "id": 3, "method": "initialize", "params": [
            "protocolVersion": MCPProtocol.version,
            "capabilities": ["experimental": ["cra.replOnly": false]],
            "clientInfo": ["name": "codex", "version": "1.0"],
        ]])
        let preservedNonObjRepl = MCPOnDemand.injectReplOnlyCapability(into: existingNonObjRepl)
        #expect(preservedNonObjRepl.handledInitialize && preservedNonObjRepl.line == existingNonObjRepl)

        for badExp: Any in [[1], true, NSNull(), "nope"] {
            let raw = line(["jsonrpc": "2.0", "id": 4, "method": "initialize", "params": [
                "protocolVersion": MCPProtocol.version,
                "capabilities": ["experimental": badExp],
                "clientInfo": ["name": "codex", "version": "1.0"],
            ]])
            let out = MCPOnDemand.injectReplOnlyCapability(into: raw)
            #expect(out.handledInitialize && out.line == raw)
        }

        let ping = line(["jsonrpc": "2.0", "id": 5, "method": "ping"])
        let pingOut = MCPOnDemand.injectReplOnlyCapability(into: ping)
        #expect(!pingOut.handledInitialize && pingOut.line == ping)
        let broken = Data("{not-json".utf8)
        let brokenOut = MCPOnDemand.injectReplOnlyCapability(into: broken)
        #expect(!brokenOut.handledInitialize && brokenOut.line == broken)

        let malformedCases: [[String: Any]] = [
            ["jsonrpc": "2.0", "id": 10, "method": "initialize"],
            ["jsonrpc": "2.0", "id": 11, "method": "initialize", "params": ["protocolVersion": MCPProtocol.version, "clientInfo": ["name": "a", "version": "1"]]],
            ["jsonrpc": "2.0", "id": 12, "method": "initialize", "params": ["protocolVersion": MCPProtocol.version, "capabilities": "bad", "clientInfo": ["name": "a", "version": "1"]]],
            ["jsonrpc": "2.0", "id": 13, "method": "initialize", "params": ["capabilities": [:] as [String: Any], "clientInfo": ["name": "a", "version": "1"]]],
            ["jsonrpc": "2.0", "id": 14, "method": "initialize", "params": ["protocolVersion": MCPProtocol.version, "capabilities": [:] as [String: Any]]],
            ["jsonrpc": "2.0", "id": 15, "method": "initialize", "params": "not-an-object"],
        ]
        let session = MCPSession()
        for bad in malformedCases {
            let raw = line(bad)
            let out = MCPOnDemand.injectReplOnlyCapability(into: raw)
            #expect(!out.handledInitialize && out.line == raw)
            var replyData: Data?
            session.receive(out.line, perform: { _, _, _ in }, completion: { replyData = $0 })
            let replyObj = try #require(replyData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
            #expect((replyObj["error"] as? [String: Any])?["code"] as? Int == -32602)
        }
        let notifInit = line(["jsonrpc": "2.0", "method": "initialize", "params": [
            "protocolVersion": MCPProtocol.version, "capabilities": [:] as [String: Any], "clientInfo": ["name": "a", "version": "1"],
        ]])
        let notifOut = MCPOnDemand.injectReplOnlyCapability(into: notifInit)
        #expect(!notifOut.handledInitialize && notifOut.line == notifInit)

        let paddedBase = line(["jsonrpc": "2.0", "id": 20, "method": "initialize", "params": [
            "protocolVersion": MCPProtocol.version,
            "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "codex", "version": "1.0"],
            "_meta": ["pad": ""],
        ]])
        let padCount = MCPProtocol.messageLimit - paddedBase.count - 5
        let nearLimit = line(["jsonrpc": "2.0", "id": 20, "method": "initialize", "params": [
            "protocolVersion": MCPProtocol.version,
            "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "codex", "version": "1.0"],
            "_meta": ["pad": String(repeating: "a", count: padCount)],
        ]])
        #expect(nearLimit.count <= MCPProtocol.messageLimit)
        let limitOut = MCPOnDemand.injectReplOnlyCapability(into: nearLimit)
        #expect(limitOut.handledInitialize && limitOut.line == nearLimit)
    }

    @Test func onDemandInstructionsMatchSessionAcrossAllModesAndReplayConsistently() throws {
        let initCompact: [String: Any] = ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
            "protocolVersion": MCPProtocol.version,
            "capabilities": ["experimental": ["cra.replOnly": [:] as [String: Any]]],
            "clientInfo": ["name": "claude-code", "version": "2.1.332"],
        ]]
        let call = line(["jsonrpc": "2.0", "id": "c1", "method": "tools/call", "params": ["name": "tabs_list", "arguments": [:] as [String: Any]]])

        let offBridge = MCPOnDemand(disabledTools: MCPOnDemand.disabledTools(settings: nil))
        let offHello = try reply(offBridge.receive(line(initCompact)))
        #expect((offHello["result"] as? [String: Any])?["instructions"] as? String == MCPSession.instructions(allowsRepl: false, replOnly: false))
        _ = offBridge.receive(line(initialized))
        guard case .needsCra(let offReplay, _) = offBridge.receive(call) else {
            Issue.record("expected .needsCra for offBridge")
            return
        }
        let lateLive = MCPSession()
        lateLive.disabledTools = { [] }
        var lateInitReply: Data?
        for item in offReplay {
            lateLive.receive(item, perform: { _, _, _ in }, completion: { if lateInitReply == nil { lateInitReply = $0 } })
        }
        let lateInitObj = try #require(lateInitReply.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect((lateInitObj["result"] as? [String: Any])?["instructions"] as? String == MCPSession.instructions(allowsRepl: true, replOnly: false))

        let stdBridge = MCPOnDemand(disabledTools: [])
        let stdHello = try reply(stdBridge.receive(line(initialize)))
        #expect((stdHello["result"] as? [String: Any])?["instructions"] as? String == MCPSession.instructions(allowsRepl: true, replOnly: false))

        let compactBridge = MCPOnDemand(disabledTools: ["history_search"])
        let compactHello = try reply(compactBridge.receive(line(initCompact)))
        #expect((compactHello["result"] as? [String: Any])?["instructions"] as? String == MCPSession.instructions(allowsRepl: true, replOnly: true))
        _ = compactBridge.receive(line(initialized))
        guard case .needsCra(let compactReplay, _) = compactBridge.receive(call) else {
            Issue.record("expected .needsCra for compactBridge")
            return
        }
        let compactLive = MCPSession()
        compactLive.disabledTools = { ["history_search"] }
        var compactLiveInit: Data?
        for item in compactReplay {
            compactLive.receive(item, perform: { _, _, _ in }, completion: { if compactLiveInit == nil { compactLiveInit = $0 } })
        }
        let compactLiveObj = try #require(compactLiveInit.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect((compactLiveObj["result"] as? [String: Any])?["instructions"] as? String == MCPSession.instructions(allowsRepl: true, replOnly: true))
    }

    /// Cra gives a cancelled request no answer when it runs out of time, so the bridge can't wait for one.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2715")) func aCancelledRequestIsNoLongerUnanswered() {
        var unanswered = MCPUnanswered()
        let first = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"page_wait"}}"#.utf8)
        let named = Data(#"{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"tabs_list"}}"#.utf8)
        unanswered.sent(first)
        unanswered.sent(named)
        unanswered.sent(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#.utf8))
        #expect(unanswered.takeAll() == [named])
    }

    @Test func slashIDsMatchAcrossFastPathFallbackReplayAndUnanswered() throws {
        let padding = String(repeating: "A", count: MCPLines.kept + 128)
        let longID = String(repeating: "x", count: 110) + "/" + String(repeating: "y", count: 110)

        for id in ["req/1", "a/b/c", longID] {
            let escaped = id.replacingOccurrences(of: "/", with: #"\/"#)
            let expected = "\"\(id)\""
            let fastResult = Data(#"{"id":"\#(id)","jsonrpc":"2.0","result":{}}"#.utf8)
            let largeFastResult = Data(#"{"id":"\#(id)","jsonrpc":"2.0","result":{"data":"\#(padding)"}}"#.utf8)
            let escapedResult = Data(#"{"id":"\#(escaped)","jsonrpc":"2.0","result":{}}"#.utf8)
            let errorReply = Data(#"{"id":"\#(id)","jsonrpc":"2.0","error":{"code":-32000,"message":"boom"}}"#.utf8)
            let unescapedRequest = Data(#"{"jsonrpc":"2.0","id":"\#(id)","method":"ping"}"#.utf8)
            let escapedRequest = Data(#"{"jsonrpc":"2.0","id":"\#(escaped)","method":"ping"}"#.utf8)

            #expect(MCPOnDemand.answerID(fastResult) == expected)
            #expect(MCPOnDemand.answerID(largeFastResult) == expected)
            #expect(MCPOnDemand.answerID(escapedResult) == expected)
            #expect(MCPOnDemand.answerID(errorReply) == expected)
            #expect(MCPOnDemand.requestID(unescapedRequest) == expected)
            #expect(MCPOnDemand.requestID(escapedRequest) == expected)
        }

        // End-to-end replayAnswers matching for both receive (cold start) and passed (reconnect).
        let slashInit = Data(#"{"jsonrpc":"2.0","id":"init/1","method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1.332"}}}"#.utf8)
        let call = line(["jsonrpc": "2.0", "id": "call/1", "method": "tools/call", "params": ["name": "tabs_list", "arguments": [:] as [String: Any]]])
        let unescapedInitReply = Data(#"{"id":"init/1","jsonrpc":"2.0","result":{"data":"\#(padding)"}}"#.utf8)
        let escapedInitReply = Data(#"{"id":"init\/1","jsonrpc":"2.0","result":{}}"#.utf8)

        let coldBridge = MCPOnDemand(disabledTools: [])
        _ = try reply(coldBridge.receive(slashInit))
        _ = coldBridge.receive(line(initialized))
        guard case .needsCra(_, let coldReplayAnswers) = coldBridge.receive(call) else {
            Issue.record("expected .needsCra for coldBridge with slash initialize id")
            return
        }
        #expect(coldReplayAnswers == ["\"init/1\""])
        #expect(coldReplayAnswers.contains(try #require(MCPOnDemand.answerID(unescapedInitReply))))
        #expect(coldReplayAnswers.contains(try #require(MCPOnDemand.answerID(escapedInitReply))))

        let warmBridge = MCPOnDemand(disabledTools: [])
        warmBridge.passed(slashInit)
        warmBridge.passed(line(initialized))
        guard case .needsCra(_, let warmReplayAnswers) = warmBridge.receive(call) else {
            Issue.record("expected .needsCra for warmBridge with slash initialize id")
            return
        }
        #expect(warmReplayAnswers == ["\"init/1\""])
        #expect(warmReplayAnswers.contains(try #require(MCPOnDemand.answerID(unescapedInitReply))))
        #expect(warmReplayAnswers.contains(try #require(MCPOnDemand.answerID(escapedInitReply))))

        // MCPUnanswered matching across sent, answered (unescaped + escaped), and notifications/cancelled.
        let reqA = Data(#"{"jsonrpc":"2.0","id":"req/a","method":"tools/call","params":{"name":"tabs_list"}}"#.utf8)
        let reqB = Data(#"{"jsonrpc":"2.0","id":"req\/b","method":"tools/call","params":{"name":"page_wait"}}"#.utf8)
        let reqC = Data(#"{"jsonrpc":"2.0","id":"req/c","method":"tools/call","params":{"name":"tab_close"}}"#.utf8)
        let reqD = Data(#"{"jsonrpc":"2.0","id":"req\/d","method":"tools/call","params":{"name":"tabs_list"}}"#.utf8)
        var unanswered = MCPUnanswered()
        for sent in [reqA, reqB, reqC, reqD] { unanswered.sent(sent) }
        unanswered.answered(try #require(MCPOnDemand.answerID(Data(#"{"id":"req/a","jsonrpc":"2.0","result":{"data":"\#(padding)"}}"#.utf8))))
        unanswered.answered(try #require(MCPOnDemand.answerID(Data(#"{"id":"req\/b","jsonrpc":"2.0","result":{}}"#.utf8))))
        unanswered.sent(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"req/c"}}"#.utf8))
        unanswered.sent(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"req\/d"}}"#.utf8))
        #expect(unanswered.takeAll().isEmpty)

        // Ensure cancelling a slash ID doesn't drop a different request ID.
        let keepMe = Data(#"{"jsonrpc":"2.0","id":"req/keep","method":"tools/call","params":{"name":"tabs_list"}}"#.utf8)
        unanswered.sent(reqA)
        unanswered.sent(keepMe)
        unanswered.sent(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"req\/a"}}"#.utf8))
        #expect(unanswered.takeAll() == [keepMe])
    }

    @Test func onDemandServerInfoVersionDefaultsToUnknown() throws {
        let bridge = MCPOnDemand(disabledTools: [])
        let hello = try reply(bridge.receive(line(initialize)))
        let info = try #require((hello["result"] as? [String: Any])?["serverInfo"] as? [String: Any])
        #expect(info["name"] as? String == "cra")
        #expect(info["version"] as? String == "unknown")
    }

    @Test func onDemandServerInfoVersionPropagatesAndNormalizes() throws {
        let cases: [(String, String)] = [
            ("0.9.42", "0.9.42"),
            ("  1.2.3 \n", "1.2.3"),
            ("", MCPSession.defaultServerVersion),
            ("   \t", MCPSession.defaultServerVersion),
            ("__VERSION__", MCPSession.defaultServerVersion),
        ]
        for (raw, expected) in cases {
            let setBridge = MCPOnDemand(disabledTools: Set<String>(), serverVersion: raw)
            let setHello = try reply(setBridge.receive(line(initialize)))
            let setInfo = try #require((setHello["result"] as? [String: Any])?["serverInfo"] as? [String: Any])
            #expect(setInfo["name"] as? String == "cra")
            #expect(setInfo["version"] as? String == expected)

            let closureBridge = MCPOnDemand(disabledTools: { [] }, serverVersion: raw)
            let closureHello = try reply(closureBridge.receive(line(initialize)))
            let closureInfo = try #require((closureHello["result"] as? [String: Any])?["serverInfo"] as? [String: Any])
            #expect(closureInfo["name"] as? String == "cra")
            #expect(closureInfo["version"] as? String == expected)
        }
    }
}
