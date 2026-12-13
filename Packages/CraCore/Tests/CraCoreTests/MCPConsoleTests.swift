import CraCore
import Foundation
import Testing

struct MCPConsoleTests {
    private func api(_ type: String = "log", args: [[String: Any]], stack: [String: Any]? = nil, ctx: Int = 1) -> [String: Any] {
        var params: [String: Any] = ["type": type, "args": args, "executionContextId": ctx]
        if let stack { params["stackTrace"] = stack }
        return params
    }

    private func frame(_ fn: String = "fn", url: String = "https://example.com/app.js", line: Int = 0, col: Int = 0) -> [String: Any] {
        ["functionName": fn, "url": url, "lineNumber": line, "columnNumber": col]
    }

    private func obj(
        id: String? = nil, desc: String = "Object", cls: String? = nil, subtype: String? = nil,
        props: [[String: Any]] = [], entries: [[String: Any]] = [], overflow: Bool = false
    ) -> [String: Any] {
        var preview: [String: Any] = ["type": "object", "description": desc, "overflow": overflow, "properties": props]
        if let subtype { preview["subtype"] = subtype }
        if !entries.isEmpty { preview["entries"] = entries }
        var arg: [String: Any] = ["type": "object", "description": desc, "preview": preview]
        if let cls { arg["className"] = cls }
        if let subtype { arg["subtype"] = subtype }
        if let id { arg["objectId"] = id }
        return arg
    }

    private func prop(_ name: String, value: [String: Any], enumerable: Bool = true) -> [String: Any] {
        ["name": name, "value": value, "enumerable": enumerable, "isOwn": true]
    }

    @Test func previewsRenderStructuredTypesAndPrimitives() throws {
        var log = MCPConsoleLog()
        _ = log.recordConsoleAPI(api(args: [
            ["type": "string", "value": "state"],
            ["type": "boolean", "value": true],
            ["type": "boolean", "value": false],
            ["type": "number", "value": 42],
            ["type": "object", "subtype": "null", "value": NSNull()],
            ["type": "undefined"],
            ["type": "number", "unserializableValue": "NaN"],
            ["type": "bigint", "unserializableValue": "99n"],
            obj(id: "obj-1", props: [
                ["name": "id", "type": "number", "value": "7"],
                ["name": "name", "type": "string", "value": "ada"],
                ["name": "nested", "type": "object", "value": "Object"],
                ["name": "secret", "type": "accessor"],
            ], overflow: true),
        ]))
        _ = log.recordConsoleAPI(api(args: [
            obj(id: "arr-1", desc: "Array(3)", subtype: "array", props: [
                ["name": "0", "type": "number", "value": "1"],
                ["name": "1", "type": "string", "value": "two"],
            ], overflow: true),
            obj(id: "map-1", desc: "Map(1)", subtype: "map", entries: [
                ["key": ["type": "string", "description": "k"], "value": ["type": "number", "description": "5"]],
            ]),
            obj(id: "set-1", desc: "Set(2)", subtype: "set", entries: [
                ["value": ["type": "number", "description": "1"]],
                ["value": ["type": "string", "description": "x"]],
            ]),
            ["type": "object", "subtype": "regexp", "description": "/foo/gi"],
            ["type": "object", "subtype": "date", "description": "2026-01-02T03:04:05.000Z"],
        ]))

        let entries = try #require(log.list(level: "all", clear: false, note: nil).payload["entries"] as? [[String: Any]])
        #expect(entries.count == 2)
        #expect(entries[0]["id"] as? Int == 1 && entries[1]["id"] as? Int == 2)
        #expect(entries[0]["text"] as? String == #"state true false 42 null undefined NaN 99n {id: 7, name: "ada", nested: {…}, secret: [Getter], …}"#)
        #expect(entries[1]["text"] as? String == #"[1, "two", …] Map(1) {"k" => 5} Set(2) {1, "x"} /foo/gi 2026-01-02T03:04:05.000Z"#)
        #expect(entries[0]["hasMore"] as? Bool == true && entries[1]["hasMore"] as? Bool == true)
    }

    @Test func hasMoreReflectsTruncationNestingAndStackDepth() throws {
        var log = MCPConsoleLog()
        _ = log.recordConsoleAPI(api(args: [["type": "string", "value": "plain"]], stack: ["callFrames": [frame("top", line: 4, col: 2)]]))
        _ = log.recordConsoleAPI(api(args: [["type": "string", "value": "deep"]], stack: ["callFrames": [frame("a", line: 1), frame("b", line: 2)]]))
        _ = log.recordConsoleAPI(api(args: [["type": "string", "value": String(repeating: "a", count: 700)]]))

        let entries = try #require(log.list(level: "all", clear: false, note: nil).payload["entries"] as? [[String: Any]])
        #expect(entries[0]["hasMore"] == nil && entries[0]["line"] as? Int == 5)
        #expect(entries[1]["hasMore"] as? Bool == true && entries[2]["hasMore"] as? Bool == true)
    }

    @Test func exceptionAndLogEntryCaptureStacksAndThrownObjects() throws {
        var log = MCPConsoleLog()
        _ = log.recordException(["exceptionDetails": [
            "text": "Uncaught", "url": "https://example.com/bundle.js", "lineNumber": 19, "columnNumber": 8, "executionContextId": 3,
            "exception": obj(id: "exc-obj", props: [["name": "code", "type": "number", "value": "503"], ["name": "detail", "type": "object", "value": "Object"]]),
            "stackTrace": [
                "callFrames": [frame("inner", url: "https://example.com/bundle.js", line: 19, col: 8)],
                "parent": ["description": "Promise.then", "callFrames": [frame("outer", url: "https://example.com/main.js", line: 4, col: 1)]],
            ],
        ] as [String: Any]])
        _ = log.recordLogEntry(["entry": [
            "level": "warning", "text": "Blocked mixed content", "url": "https://example.com/page", "lineNumber": 11, "source": "security",
            "stackTrace": ["callFrames": [frame("load", url: "https://example.com/page", line: 11, col: 3)]],
        ] as [String: Any]])

        let entries = try #require(log.list(level: "warning", clear: false, note: nil).payload["entries"] as? [[String: Any]])
        #expect(entries.count == 2)
        #expect(entries[0]["text"] as? String == "Uncaught {code: 503, detail: {…}}")
        #expect(entries[0]["line"] as? Int == 20 && entries[0]["hasMore"] as? Bool == true)
        #expect(entries[1]["source"] as? String == "security" && entries[1]["line"] as? Int == 12)

        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected entry 1"); return }
        #expect(plan.liveObjects.count == 1 && plan.liveObjects[0].objectId == "exc-obj")
        let detail = plan.buildPayload(expanded: [0: (["code": 503, "detail": ["retry": true]], false)], liveFailed: false)
        #expect(detail["line"] as? Int == 20 && detail["column"] as? Int == 9 && detail["note"] == nil)
        let stack = try #require(detail["stack"] as? [[String: Any]])
        #expect(stack.count == 2)
        #expect(stack[0]["function"] as? String == "inner" && stack[0]["asyncDescription"] == nil)
        #expect(stack[1]["function"] as? String == "outer" && stack[1]["line"] as? Int == 5 && stack[1]["column"] as? Int == 2 && stack[1]["asyncDescription"] as? String == "Promise.then")
        #expect(((detail["args"] as? [Any])?.first as? [String: Any])?["code"] as? Int == 503)
    }

    @Test func stackFramesCapAt25AndTruncateLongMetadata() throws {
        var log = MCPConsoleLog()
        let frames = (0..<30).map { frame(String(repeating: "f", count: 250) + "\($0)", url: "https://example.com/" + String(repeating: "u", count: 600), line: $0, col: $0) }
        _ = log.recordConsoleAPI(api(args: [["type": "string", "value": "trace"]], stack: ["callFrames": frames]))

        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected entry 1"); return }
        let detail = plan.buildPayload(expanded: [:], liveFailed: false)
        let stack = try #require(detail["stack"] as? [[String: Any]])
        #expect(stack.count == MCPConsoleLog.maxStackFrames && detail["stackTruncated"] as? Bool == true)
        #expect((stack[0]["function"] as? String)?.utf8.count ?? 999 <= MCPConsoleLog.functionNameByteLimit)
        #expect((stack[0]["url"] as? String)?.utf8.count ?? 999 <= MCPConsoleLog.urlByteLimit)
        #expect(detail["args"] == nil)
    }

    @Test func clearPreservesDroppedCountAndMonotonicIDs() throws {
        var log = MCPConsoleLog()
        for i in 1...310 {
            _ = log.recordConsoleAPI(api(args: [
                ["type": "string", "value": "msg-\(i)"],
                obj(id: "o-\(i)", props: [["name": "n", "type": "number", "value": "\(i)"]]),
            ]))
        }

        let (payload, toRelease) = log.list(level: "all", clear: true, note: "first")
        #expect(payload["dropped"] as? Int == 10 && payload["count"] as? Int == 300)
        #expect(payload["truncated"] as? String == "Showing the last 100." && payload["note"] as? String == "first")
        #expect(payload["contentTrust"] as? String == "untrusted" && toRelease.count == MCPConsoleLog.liveEntryWindow)
        let entries = try #require(payload["entries"] as? [[String: Any]])
        #expect(entries.count == 100 && entries.first?["id"] as? Int == 211 && entries.last?["id"] as? Int == 310)

        let (empty, secondRelease) = log.list(level: "all", clear: false, note: nil)
        #expect(empty["count"] as? Int == 0 && empty["dropped"] == nil && secondRelease.isEmpty)
        if case .missing(let m) = log.detailPlan(id: 310) { #expect(m.contains("no longer in the buffer") && m.contains("empty")) } else { Issue.record("Expected missing 310") }
        if case .missing(let m) = log.detailPlan(id: 999) { #expect(m.contains("No console entry with id 999")) } else { Issue.record("Expected missing 999") }

        _ = log.recordConsoleAPI(api(args: [["type": "string", "value": "fresh"]]))
        let fresh = try #require(log.list(level: "all", clear: false, note: nil).payload["entries"] as? [[String: Any]])
        #expect(fresh.first?["id"] as? Int == 311)
        if case .missing(let m) = log.detailPlan(id: 310) { #expect(m.contains("oldest available is 311")) } else { Issue.record("Expected missing 310") }
    }

    @Test func liveObjectWindowFIFOCapAndLifecycleFallbacks() throws {
        var log = MCPConsoleLog()
        var evicted: [String] = []
        for i in 1...25 {
            evicted += log.recordConsoleAPI(api(args: (0..<3).map { obj(id: "e\(i)-a\($0)", props: [["name": "v", "type": "number", "value": "\($0)"]]) }))
        }
        // 75 - 64 = 11 oldest handles evicted FIFO.
        #expect(evicted.count == 11 && evicted.prefix(4) == ["e1-a0", "e1-a1", "e1-a2", "e2-a0"] && evicted.last == "e4-a1")
        if case .found(let p) = log.detailPlan(id: 1) {
            #expect(p.liveObjects.isEmpty && (p.buildPayload(expanded: [:], liveFailed: false)["note"] as? String)?.contains("evicted") == true)
        } else { Issue.record("Expected entry 1") }

        #expect(log.releaseAllLiveObjects().count == MCPConsoleLog.liveObjectLimit && log.releaseAllLiveObjects().isEmpty)
        if case .found(let p) = log.detailPlan(id: 25) {
            #expect(p.liveObjects.isEmpty && (p.buildPayload(expanded: [:], liveFailed: false)["note"] as? String)?.contains("released") == true)
        } else { Issue.record("Expected entry 25") }

        // Context destruction, liveFailed, and navigation fallback notes.
        var navLog = MCPConsoleLog()
        _ = navLog.recordConsoleAPI(api(args: [obj(id: "c1", props: [["name": "a", "type": "number", "value": "1"]])], ctx: 1))
        _ = navLog.recordConsoleAPI(api(args: [obj(id: "c2", props: [["name": "b", "type": "number", "value": "2"]])], ctx: 2))
        navLog.executionContextDestroyed(1)
        guard case .found(let p1) = navLog.detailPlan(id: 1), case .found(let p2) = navLog.detailPlan(id: 2) else { Issue.record("Expected 1 & 2"); return }
        #expect(p1.liveObjects.isEmpty && p2.liveObjects.count == 1)
        #expect((p1.buildPayload(expanded: [:], liveFailed: false)["note"] as? String)?.contains("Execution context") == true)
        #expect((p2.buildPayload(expanded: [:], liveFailed: true)["note"] as? String)?.contains("failed") == true)

        navLog.didNavigate()
        guard case .found(let navP2) = navLog.detailPlan(id: 2) else { Issue.record("Expected 2"); return }
        let navPayload = navP2.buildPayload(expanded: [:], liveFailed: false)
        #expect(navP2.liveObjects.isEmpty && (navPayload["note"] as? String)?.contains("navigated") == true)
        #expect((navPayload["args"] as? [String]) == ["{b: 2}"])
    }

    @Test func utf8ByteLimitsKeepWorstCaseListUnder200KBAndArgsUnder16KB() throws {
        var log = MCPConsoleLog()
        let longCJK = String(repeating: "日志😀", count: 5_000)
        let longURL = "https://example.com/" + String(repeating: "路径/", count: 200)
        for _ in 0..<120 {
            _ = log.recordConsoleAPI(api("error", args: [["type": "string", "value": longCJK]], stack: ["callFrames": [frame("render", url: longURL, line: 9, col: 4)]]))
        }

        let (payload, _) = log.list(level: "all", clear: false, note: nil)
        let entries = try #require(payload["entries"] as? [[String: Any]])
        #expect(entries.count == 100)
        for entry in entries {
            let text = try #require(entry["text"] as? String), url = try #require(entry["url"] as? String)
            #expect(text.utf8.count <= MCPConsoleLog.listTextByteLimit && text.hasSuffix("…"))
            #expect(url.utf8.count <= MCPConsoleLog.urlByteLimit && entry["hasMore"] as? Bool == true)
        }
        let encoded = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        #expect(encoded.count < 200_000)
        #expect(MCPProtocol.content(String(decoding: encoded, as: UTF8.self))["isError"] as? Bool == false)

        guard case .found(let plan) = log.detailPlan(id: 120) else { Issue.record("Expected 120"); return }
        let detail = plan.buildPayload(expanded: [:], liveFailed: false)
        let detailText = try #require(detail["text"] as? String)
        #expect(detailText.utf8.count <= MCPConsoleLog.detailTextByteLimit && detailText.hasSuffix("…") && detail["textTruncated"] as? Bool == true)

        // Combined expanded args budget stays <= 16,384 UTF-8 bytes.
        var bigLog = MCPConsoleLog()
        _ = bigLog.recordConsoleAPI(api(args: [obj(id: "b1"), obj(id: "b2")]))
        guard case .found(let bigPlan) = bigLog.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        let huge = Dictionary(uniqueKeysWithValues: (0..<100).map { ("key_\($0)", String(repeating: "v", count: 300)) })
        let bigDetail = bigPlan.buildPayload(expanded: [0: (huge, false), 1: (huge, false)], liveFailed: false)
        let args = try #require(bigDetail["args"] as? [Any])
        #expect(bigDetail["argsTruncated"] as? Bool == true && !args.isEmpty)
        #expect(try JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]).count <= MCPConsoleLog.maxExpandBytes)
    }

    @Test func expanderWalksDepth3TracksIntermediatesAndSkipsProto() throws {
        var log = MCPConsoleLog()
        _ = log.recordConsoleAPI(api(args: [obj(id: "root-0")]))
        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        var expander = plan.makeExpander()
        let responses: [String: [String: Any]] = [
            "root-0": ["result": [
                prop("l1", value: ["type": "object", "objectId": "c-1", "description": "Object"]),
                prop("__proto__", value: ["type": "object", "objectId": "proto-0", "description": "Object"], enumerable: false),
            ]],
            "c-1": ["result": [prop("l2", value: ["type": "object", "objectId": "c-2", "description": "Object"])]],
            "c-2": ["result": [
                prop("leaf", value: ["type": "string", "value": "ok"]),
                prop("deep", value: ["type": "object", "objectId": "c-3", "description": "Object"]),
            ]],
        ]
        var called: [String] = []
        while let oid = expander.nextObjectID() { called.append(oid); expander.recordResponse(for: oid, response: responses[oid] ?? ["result": []]) }

        #expect(called == ["root-0", "c-1", "c-2"])
        #expect(Set(expander.intermediateObjectIDs) == Set(["c-1", "proto-0", "c-2", "c-3"]))
        let payload = expander.buildPayload(liveFailed: false)
        #expect(payload["argsTruncated"] as? Bool == true && payload["note"] == nil)
        let root = try #require((payload["args"] as? [Any])?.first as? [String: Any])
        #expect(root["__proto__"] == nil)
        let l2 = try #require((root["l1"] as? [String: Any])?["l2"] as? [String: Any])
        #expect(l2["leaf"] as? String == "ok" && l2["deep"] as? String == "[Object]")
    }

    @Test func expanderHandlesAccessorsArraysErrorsMapsSetsAndLeaves() throws {
        var log = MCPConsoleLog()
        _ = log.recordConsoleAPI(api(args: [
            obj(id: "acc"),
            obj(id: "arr", desc: "Array(55)", subtype: "array"),
            obj(id: "err", desc: "TypeError: boom\n    at f (app.js:1:1)", cls: "TypeError", subtype: "error"),
            obj(id: "map", desc: "Map(1)", subtype: "map"),
            obj(id: "set", desc: "Set(2)", subtype: "set"),
            obj(id: "map-fb", desc: "Map(1)", subtype: "map", entries: [["key": ["type": "string", "description": "fk"], "value": ["type": "number", "description": "9"]]]),
            obj(id: "leaves"),
        ]))
        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        var expander = plan.makeExpander()

        let arrProps: [[String: Any]] = [
            prop("0", value: ["type": "number", "value": 10]),
            ["name": "1", "get": ["type": "function", "objectId": "arr-g"], "set": ["type": "undefined"], "enumerable": true],
            prop("length", value: ["type": "number", "value": 55], enumerable: false),
        ] + (3..<55).map { prop("\($0)", value: ["type": "number", "value": $0]) }

        let responses: [String: [String: Any]] = [
            "acc": ["result": [
                prop("ok", value: ["type": "boolean", "value": true]),
                prop("hidden", value: ["type": "string", "value": "skip"], enumerable: false),
                ["name": "g", "get": ["type": "function", "objectId": "g1"], "set": ["type": "undefined"], "enumerable": true],
                ["name": "s", "get": ["type": "undefined"], "set": ["type": "function", "objectId": "s1"], "enumerable": true],
                ["name": "gs", "get": ["type": "function", "objectId": "g2"], "set": ["type": "function", "objectId": "s2"], "enumerable": true],
            ]],
            "arr": ["result": arrProps],
            "err": ["result": [
                prop("message", value: ["type": "string", "value": "boom"], enumerable: false),
                ["name": "stack", "get": ["type": "function", "objectId": "err-g"], "enumerable": false],
                prop("cause", value: ["type": "string", "value": "root"], enumerable: false),
                prop("code", value: ["type": "number", "value": 500]),
            ]],
            "map": ["result": [], "internalProperties": [["name": "[[Entries]]", "value": ["type": "object", "subtype": "array", "description": "Array(1)", "objectId": "map-e"]]]],
            "map-e": ["result": [prop("0", value: ["type": "object", "objectId": "me0", "preview": ["properties": [["name": "key", "type": "string", "value": "k"], ["name": "value", "type": "number", "value": "42"]]]])]],
            "me0": ["result": [prop("key", value: ["type": "string", "value": "k"]), prop("value", value: ["type": "number", "value": 42])]],
            "set": ["result": [], "internalProperties": [["name": "[[Entries]]", "value": ["type": "object", "subtype": "array", "description": "Array(2)", "objectId": "set-e"]]]],
            "set-e": ["result": [
                prop("0", value: ["type": "object", "objectId": "se0", "preview": ["properties": [["name": "value", "type": "string", "value": "a"]]]]),
                prop("1", value: ["type": "object", "objectId": "se1", "preview": ["properties": [["name": "value", "type": "number", "value": "7"]]]]),
            ]],
            "se0": ["result": [prop("value", value: ["type": "string", "value": "a"])]],
            "se1": ["result": [prop("value", value: ["type": "number", "value": 7])]],
            "map-fb": ["result": []],
            "leaves": ["result": [
                prop("p", value: ["type": "object", "subtype": "proxy", "description": "Proxy(Object)", "objectId": "l-proxy"]),
                prop("el", value: ["type": "object", "subtype": "node", "description": "div#app.main", "objectId": "l-el"]),
                prop("d", value: ["type": "object", "subtype": "date", "description": "2026-01-02T03:04:05.000Z", "objectId": "l-d"]),
                prop("re", value: ["type": "object", "subtype": "regexp", "description": "/abc/i", "objectId": "l-re"]),
                prop("wm", value: ["type": "object", "subtype": "weakmap", "description": "WeakMap", "objectId": "l-wm"]),
                prop("ws", value: ["type": "object", "subtype": "weakset", "description": "WeakSet", "objectId": "l-ws"]),
                prop("fn", value: ["type": "function", "description": "function onClick() {}", "objectId": "l-fn"]),
            ]],
        ]

        var called: [String] = []
        while let oid = expander.nextObjectID() { called.append(oid); expander.recordResponse(for: oid, response: responses[oid] ?? ["result": []]) }
        #expect(!called.contains("l-proxy") && !called.contains("l-el") && called.contains("me0"))
        let ids = Set(expander.intermediateObjectIDs)
        for expected in ["g1", "s1", "g2", "s2", "arr-g", "err-g", "map-e", "me0", "set-e", "se0", "se1", "l-proxy", "l-el", "l-d", "l-re", "l-wm", "l-ws", "l-fn"] {
            #expect(ids.contains(expected))
        }

        let payload = expander.buildPayload(liveFailed: false)
        let args = try #require(payload["args"] as? [Any])
        let acc = try #require(args[0] as? [String: Any])
        #expect(acc["ok"] as? Bool == true && acc["hidden"] == nil && acc["g"] as? String == "[Getter]" && acc["s"] as? String == "[Setter]" && acc["gs"] as? String == "[Getter/Setter]")
        let arr = try #require(args[1] as? [Any])
        #expect(arr.count == MCPConsoleLog.maxExpandPropertiesPerObject && arr[0] as? Int == 10 && arr[1] as? String == "[Getter]" && arr[2] as? String == "[Empty]")
        let err = try #require(args[2] as? [String: Any])
        #expect(err["name"] as? String == "TypeError" && err["message"] as? String == "boom" && (err["stack"] as? String)?.contains("app.js:1:1") == true && err["cause"] as? String == "root" && err["code"] as? Int == 500)
        let map = try #require(args[3] as? [String: Any])
        #expect(map["$type"] as? String == "Map" && map["size"] as? Int == 1 && ((map["entries"] as? [[Any]])?[0][1] as? Int) == 42)
        let set = try #require(args[4] as? [String: Any])
        #expect(set["$type"] as? String == "Set" && set["size"] as? Int == 2 && ((set["values"] as? [Any])?[1] as? Int) == 7)
        let mapFB = try #require(args[5] as? [String: Any])
        #expect(((mapFB["entries"] as? [[Any]])?[0][0] as? String) == "fk" && ((mapFB["entries"] as? [[Any]])?[0][1] as? Int) == 9)
        let leaves = try #require(args[6] as? [String: Any])
        #expect(leaves["p"] as? String == "Proxy(Object)" && leaves["el"] as? String == "<div#app.main>" && leaves["fn"] as? String == "[Function: onClick]")
    }

    @Test func expanderHandlesCyclesSharedSiblingsCallCapAndFailures() throws {
        var log = MCPConsoleLog()
        _ = log.recordConsoleAPI(api(args: [obj(id: "cyc")]))
        _ = log.recordConsoleAPI(api(args: [obj(id: "v8-0")]))
        _ = log.recordConsoleAPI(api(args: [obj(id: "wide")]))
        _ = log.recordConsoleAPI(api(args: [obj(id: "dag")]))
        _ = log.recordConsoleAPI(api(args: [obj(id: "fail-root")]))

        // Reused ID cycle -> [Circular] in 1 call.
        guard case .found(let p1) = log.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        var e1 = p1.makeExpander()
        #expect(e1.nextObjectID() == "cyc")
        e1.recordResponse(for: "cyc", response: ["result": [prop("self", value: ["type": "object", "objectId": "cyc", "description": "Object"])]])
        #expect(e1.nextObjectID() == nil && e1.intermediateObjectIDs.isEmpty)
        #expect(((e1.buildPayload(liveFailed: false)["args"] as? [Any])?.first as? [String: Any])?["self"] as? String == "[Circular]")

        // Fresh monotonic V8 IDs -> terminates at maxExpandDepth (3).
        guard case .found(let p2) = log.detailPlan(id: 2) else { Issue.record("Expected 2"); return }
        var e2 = p2.makeExpander(), v8Calls = 0
        while let oid = e2.nextObjectID() { v8Calls += 1; e2.recordResponse(for: oid, response: ["result": [prop("self", value: ["type": "object", "objectId": "v8-\(v8Calls)", "description": "Object"])]]) }
        #expect(v8Calls == MCPConsoleLog.maxExpandDepth && e2.intermediateObjectIDs == ["v8-1", "v8-2", "v8-3"])
        #expect(e2.buildPayload(liveFailed: false)["argsTruncated"] as? Bool == true)

        // Wide object -> caps at maxExpandCalls (16) and releases all 20 child IDs.
        guard case .found(let p3) = log.detailPlan(id: 3) else { Issue.record("Expected 3"); return }
        var e3 = p3.makeExpander(), wideCalls = 0
        while let oid = e3.nextObjectID() {
            wideCalls += 1
            e3.recordResponse(for: oid, response: ["result": oid == "wide"
                ? (0..<20).map { prop("c\($0)", value: ["type": "object", "objectId": "k-\($0)", "description": "Object"]) }
                : [prop("v", value: ["type": "number", "value": 1])]])
        }
        #expect(wideCalls == MCPConsoleLog.maxExpandCalls && e3.intermediateObjectIDs.count == 20)
        let wideObj = try #require((e3.buildPayload(liveFailed: false)["args"] as? [Any])?.first as? [String: Any])
        #expect((wideObj["c0"] as? [String: Any])?["v"] as? Int == 1 && wideObj["c19"] as? String == "[Object]")

        // Shared non-circular DAG sibling expands in both places without false [Circular].
        guard case .found(let p4) = log.detailPlan(id: 4) else { Issue.record("Expected 4"); return }
        var e4 = p4.makeExpander(), dagSeen: [String] = []
        while let oid = e4.nextObjectID() {
            dagSeen.append(oid)
            e4.recordResponse(for: oid, response: ["result": oid == "dag"
                ? [prop("a", value: ["type": "object", "objectId": "s1"]), prop("b", value: ["type": "object", "objectId": "s1"])]
                : [prop("n", value: ["type": "number", "value": 7])]])
        }
        #expect(dagSeen == ["dag", "s1"])
        let dagObj = try #require((e4.buildPayload(liveFailed: false)["args"] as? [Any])?.first as? [String: Any])
        #expect((dagObj["a"] as? [String: Any])?["n"] as? Int == 7 && (dagObj["b"] as? [String: Any])?["n"] as? Int == 7)

        // Partial child failure preserves root and emits explanatory note.
        guard case .found(let p5) = log.detailPlan(id: 5) else { Issue.record("Expected 5"); return }
        var e5 = p5.makeExpander()
        #expect(e5.nextObjectID() == "fail-root")
        e5.recordResponse(for: "fail-root", response: ["result": [prop("ok", value: ["type": "number", "value": 1]), prop("sub", value: ["type": "object", "objectId": "sub-f", "description": "Object"])]])
        #expect(e5.nextObjectID() == "sub-f")
        e5.recordFailure(for: "sub-f")
        let failPayload = e5.buildPayload(liveFailed: true)
        #expect(failPayload["argsTruncated"] as? Bool == true && (failPayload["note"] as? String)?.contains("Some nested") == true)
    }

    @Test func unretainedRootObjectIDsReleaseImmediatelyWithoutProbing() throws {
        var log = MCPConsoleLog()
        let consoleRelease = log.recordConsoleAPI(api(args: [
            ["type": "object", "subtype": "proxy", "description": "Proxy(Object)", "objectId": "u-proxy"],
            ["type": "object", "subtype": "node", "description": "div#app", "objectId": "u-node"],
            ["type": "object", "subtype": "date", "description": "2026-01-01", "objectId": "u-date"],
            ["type": "object", "subtype": "regexp", "description": "/a/", "objectId": "u-re"],
            ["type": "object", "subtype": "weakmap", "description": "WeakMap", "objectId": "u-wm"],
            ["type": "object", "subtype": "weakset", "description": "WeakSet", "objectId": "u-ws"],
            ["type": "function", "description": "function f() {}", "objectId": "u-fn"],
            ["type": "symbol", "description": "Symbol(x)", "objectId": "u-sym"],
            obj(id: "kept-obj", props: [["name": "a", "type": "number", "value": "1"]]),
        ]))
        #expect(consoleRelease == ["u-proxy", "u-node", "u-date", "u-re", "u-wm", "u-ws", "u-fn", "u-sym"])
        #expect(log.recordException(["exceptionDetails": ["text": "Uncaught", "exception": ["type": "function", "description": "function bad() {}", "objectId": "e-fn"]] as [String: Any]]) == ["e-fn"])
        #expect(log.recordException(["exceptionDetails": ["text": "Uncaught", "exception": ["type": "object", "subtype": "proxy", "description": "Proxy(Object)", "objectId": "e-proxy"]] as [String: Any]]) == ["e-proxy"])

        // Root Proxy entry never triggers Runtime.getProperties and has no spurious fallback note.
        guard case .found(let proxyPlan) = log.detailPlan(id: 3) else { Issue.record("Expected 3"); return }
        var proxyExp = proxyPlan.makeExpander()
        #expect(proxyExp.nextObjectID() == nil)
        let proxyPayload = proxyExp.buildPayload(liveFailed: false)
        #expect((proxyPayload["args"] as? [String]) == ["Proxy(Object)"] && proxyPayload["note"] == nil)
        #expect(log.releaseAllLiveObjects() == ["kept-obj"])
    }

    @Test func nonCanonicalArrayIndicesAndIntBoundaryNumbersDoNotTrap() throws {
        var log = MCPConsoleLog()
        // Array with non-canonical keys ("00", Int64.max, UInt32.max) alongside valid "0" and "1".
        _ = log.recordConsoleAPI(api(args: [
            obj(id: "weird-arr", desc: "Array(2)", subtype: "array", props: [
                ["name": "0", "type": "number", "value": "10"],
                ["name": "00", "type": "number", "value": "20"],
                ["name": "1", "type": "number", "value": "30"],
            ]),
            // Set preview with 2^63 and -(2^63 + 1) that previously trapped Int(Double(Int.max)).
            obj(id: "big-set", desc: "Set(2)", subtype: "set", entries: [
                ["value": ["type": "number", "description": "9223372036854775808"]],
                ["value": ["type": "number", "description": "-9223372036854775809"]],
            ]),
        ]))

        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        var exp = plan.makeExpander()
        while let oid = exp.nextObjectID() {
            if oid == "weird-arr" {
                exp.recordResponse(for: oid, response: ["result": [
                    prop("0", value: ["type": "number", "value": 10]),
                    prop("00", value: ["type": "number", "value": 20]),
                    prop("9223372036854775807", value: ["type": "number", "value": 99]),
                    prop("4294967295", value: ["type": "number", "value": 88]),
                    prop("1", value: ["type": "number", "value": 30]),
                    prop("length", value: ["type": "number", "value": 2], enumerable: false),
                ]])
            } else {
                exp.recordResponse(for: oid, response: ["result": []])
            }
        }
        let payload = exp.buildPayload(liveFailed: false)
        let args = try #require(payload["args"] as? [Any])
        let arr = try #require(args[0] as? [Int])
        #expect(arr == [10, 30])
        let setObj = try #require(args[1] as? [String: Any])
        let values = try #require(setObj["values"] as? [Any])
        #expect(values.count == 2)
        #expect((values[0] as? NSNumber)?.doubleValue == 9223372036854775808.0)
    }

    @Test func jsonEscapedControlCharsStayUnder200KBWithClearTrue() throws {
        var log = MCPConsoleLog()
        let ctrl = String(repeating: "\u{0001}", count: 600)
        for _ in 0..<100 {
            _ = log.recordConsoleAPI(api(args: [["type": "string", "value": ctrl]]))
        }
        let (payload, _) = log.list(level: "all", clear: true, note: nil)
        let encoded = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        #expect(encoded.count <= 200_000)
        #expect(MCPProtocol.content(String(decoding: encoded, as: UTF8.self))["isError"] as? Bool == false)
        let entries = try #require(payload["entries"] as? [[String: Any]])
        #expect(entries.count == 100)
        #expect(entries[0]["hasMore"] as? Bool == true)
    }

    @Test func collectionEntriesExpandNestedObjectsAndReportOverflowTruncation() throws {
        var log = MCPConsoleLog()
        // Set containing a nested object -> expands through [[Entries]] -> entry -> object.
        _ = log.recordConsoleAPI(api(args: [obj(id: "set-nested", desc: "Set(1)", subtype: "set")]))
        // Map falling back to overflowing preview -> sets argsTruncated: true.
        _ = log.recordConsoleAPI(api(args: [
            obj(id: "map-ov", desc: "Map(10)", subtype: "map", entries: [
                ["key": ["type": "string", "description": "a"], "value": ["type": "object", "description": "Object"]],
            ], overflow: true),
        ]))

        guard case .found(let p1) = log.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        var e1 = p1.makeExpander()
        let r1: [String: [String: Any]] = [
            "set-nested": ["result": [], "internalProperties": [["name": "[[Entries]]", "value": ["type": "object", "subtype": "array", "description": "Array(1)", "objectId": "sn-arr"]]]],
            "sn-arr": ["result": [prop("0", value: ["type": "object", "subtype": "internal#entry", "objectId": "sn-e0"])]],
            "sn-e0": ["result": [prop("value", value: ["type": "object", "objectId": "sn-obj", "description": "Object"])]],
            "sn-obj": ["result": [prop("nested", value: ["type": "object", "objectId": "sn-inner", "description": "Object"])]],
            "sn-inner": ["result": [prop("ok", value: ["type": "boolean", "value": true])]],
        ]
        while let oid = e1.nextObjectID() { e1.recordResponse(for: oid, response: r1[oid] ?? ["result": []]) }
        let d1 = e1.buildPayload(liveFailed: false)
        #expect(d1["argsTruncated"] == nil)
        let setValues = try #require(((d1["args"] as? [Any])?.first as? [String: Any])?["values"] as? [Any])
        let inner = try #require(((setValues.first as? [String: Any])?["nested"] as? [String: Any]))
        #expect(inner["ok"] as? Bool == true)

        guard case .found(let p2) = log.detailPlan(id: 2) else { Issue.record("Expected 2"); return }
        var e2 = p2.makeExpander()
        while let oid = e2.nextObjectID() { e2.recordResponse(for: oid, response: ["result": []]) }
        let d2 = e2.buildPayload(liveFailed: false)
        #expect(d2["argsTruncated"] as? Bool == true)
    }

    @Test func largeArgumentsAreBoundedAtRecordTime() throws {
        var log = MCPConsoleLog()
        let huge = String(repeating: "z", count: 200_000)
        // Primitive-only entry drops stored args completely while keeping truncated detailText.
        _ = log.recordConsoleAPI(api(args: [["type": "string", "value": huge]]))
        // Mixed entry bounds stored string arg at record time and flags argsTruncated.
        _ = log.recordConsoleAPI(api(args: [
            ["type": "string", "value": huge],
            obj(id: "mix-obj", props: [["name": "k", "type": "number", "value": "1"]]),
        ]))

        guard case .found(let p1) = log.detailPlan(id: 1), case .found(let p2) = log.detailPlan(id: 2) else {
            Issue.record("Expected entries 1 & 2"); return
        }
        let d1 = p1.buildPayload(expanded: [:], liveFailed: false)
        #expect(d1["args"] == nil && d1["textTruncated"] as? Bool == true)
        #expect((d1["text"] as? String)?.utf8.count ?? 999_999 <= MCPConsoleLog.detailTextByteLimit)

        var e2 = p2.makeExpander()
        while let oid = e2.nextObjectID() { e2.recordResponse(for: oid, response: ["result": [prop("k", value: ["type": "number", "value": 1])]]) }
        let d2 = e2.buildPayload(liveFailed: false)
        #expect(d2["argsTruncated"] as? Bool == true)
        let args = try #require(d2["args"] as? [Any])
        #expect((args[0] as? String)?.utf8.count ?? 999_999 <= MCPConsoleLog.maxExpandBytes)
        #expect((args[1] as? [String: Any])?["k"] as? Int == 1)

        // Exhausting storage budget stops at the first omitted arg (preserving positional prefix)
        // and immediately returns omitted tail objectIds for Runtime.releaseObject.
        let tenKB = String(repeating: "a", count: 10_000)
        let released = log.recordConsoleAPI(api(args: [
            obj(id: "head-obj", props: [["name": "n", "type": "number", "value": "1"]]),
            ["type": "string", "value": tenKB],
            ["type": "string", "value": tenKB],
            ["type": "string", "value": "omitted-prim"],
            obj(id: "tail-obj-1", props: [["name": "x", "type": "number", "value": "2"]]),
            obj(id: "tail-obj-2", props: [["name": "y", "type": "number", "value": "3"]]),
        ]))
        #expect(released == ["tail-obj-1", "tail-obj-2"])

        guard case .found(let p3) = log.detailPlan(id: 3) else { Issue.record("Expected entry 3"); return }
        #expect(p3.liveObjects.count == 1 && p3.liveObjects[0].argIndex == 0 && p3.liveObjects[0].objectId == "head-obj")
        var e3 = p3.makeExpander()
        while let oid = e3.nextObjectID() { e3.recordResponse(for: oid, response: ["result": [prop("n", value: ["type": "number", "value": 1])]]) }
        let d3 = e3.buildPayload(liveFailed: false)
        #expect(d3["argsTruncated"] as? Bool == true)
        let prefixArgs = try #require(d3["args"] as? [Any])
        #expect((prefixArgs[0] as? [String: Any])?["n"] as? Int == 1)
        // Tail objects were omitted rather than shifting past "omitted-prim".
        #expect(prefixArgs.count <= 3)
        #expect(prefixArgs.dropFirst().allSatisfy { $0 is String })
    }

    @Test func sinceIdFiltersBatchesCombinesWithLevelAndKeepsOldObjectsExpandable() throws {
        var log = MCPConsoleLog()
        _ = log.recordConsoleAPI(api("log", args: [
            ["type": "string", "value": "batch1-obj"],
            obj(id: "old-obj", props: [["name": "tag", "type": "string", "value": "kept"]]),
        ]))
        _ = log.recordConsoleAPI(api("warning", args: [["type": "string", "value": "batch1-warn"]]))

        let (fromZero, rel0) = log.list(level: "all", clear: false, sinceId: 0, note: nil)
        #expect(rel0.isEmpty && fromZero["count"] as? Int == 2)
        #expect(Set(fromZero.keys) == ["entries", "count", "contentTrust"])
        let zeroEntries = try #require(fromZero["entries"] as? [[String: Any]])
        #expect(zeroEntries.compactMap { $0["id"] as? Int } == [1, 2])

        let (caughtUp, _) = log.list(level: "all", clear: false, sinceId: 2, note: nil)
        #expect(caughtUp["count"] as? Int == 0 && (caughtUp["entries"] as? [[String: Any]])?.isEmpty == true)
        #expect(Set(caughtUp.keys) == ["entries", "count", "contentTrust"])

        let (future, _) = log.list(level: "all", clear: false, sinceId: 999, note: nil)
        #expect(future["count"] as? Int == 0 && (future["entries"] as? [[String: Any]])?.isEmpty == true)

        _ = log.recordConsoleAPI(api("log", args: [["type": "string", "value": "batch2-log"]]))
        _ = log.recordConsoleAPI(api("warning", args: [["type": "string", "value": "batch2-warn"]]))
        _ = log.recordConsoleAPI(api("error", args: [["type": "string", "value": "batch2-err"]]))

        let (allNew, _) = log.list(level: "all", clear: false, sinceId: 2, note: nil)
        #expect(allNew["count"] as? Int == 3)
        #expect((allNew["entries"] as? [[String: Any]])?.compactMap { $0["id"] as? Int } == [3, 4, 5])

        let (warnNew, _) = log.list(level: "warning", clear: false, sinceId: 2, note: nil)
        #expect(warnNew["count"] as? Int == 2)
        #expect((warnNew["entries"] as? [[String: Any]])?.compactMap { $0["id"] as? Int } == [4, 5])

        let (errNew, _) = log.list(level: "error", clear: false, sinceId: 2, note: nil)
        #expect(errNew["count"] as? Int == 1)
        #expect((errNew["entries"] as? [[String: Any]])?.compactMap { $0["id"] as? Int } == [5])

        // Filtering with sinceId leaves older entries and live handles intact for id detail expansion.
        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected entry 1"); return }
        #expect(plan.liveObjects.count == 1 && plan.liveObjects[0].objectId == "old-obj")
    }

    @Test func sinceIdPreservesTruncationByteCapAndEvictionSemantics() throws {
        var log = MCPConsoleLog()
        for i in 1...350 {
            let level = i % 2 == 0 ? "error" : "log"
            _ = log.recordConsoleAPI(api(level, args: [["type": "string", "value": "msg-\(i)"]]))
        }

        // Entries 1...50 were evicted (bufferLimit 300), leaving 51...350 with dropped == 50.
        let (beforeEvicted, _) = log.list(level: "all", clear: false, sinceId: 20, note: nil)
        #expect(beforeEvicted["count"] as? Int == 300 && beforeEvicted["dropped"] as? Int == 50)
        #expect(beforeEvicted["truncated"] as? String == "Showing the last 100.")
        let beforeEntries = try #require(beforeEvicted["entries"] as? [[String: Any]])
        #expect(beforeEntries.count == 100 && beforeEntries.first?["id"] as? Int == 251 && beforeEntries.last?["id"] as? Int == 350)

        // Retained sinceId with >100 newer matching entries truncates to the last 100.
        let (truncatedNew, _) = log.list(level: "all", clear: false, sinceId: 200, note: nil)
        #expect(truncatedNew["count"] as? Int == 150 && truncatedNew["dropped"] as? Int == 50)
        #expect(truncatedNew["truncated"] as? String == "Showing the last 100.")
        let truncEntries = try #require(truncatedNew["entries"] as? [[String: Any]])
        #expect(truncEntries.count == 100 && truncEntries.first?["id"] as? Int == 251 && truncEntries.last?["id"] as? Int == 350)

        // Combined with level="error" after 200: 75 even ids (202, 204, ..., 350) fit without truncation.
        let (errorsNew, _) = log.list(level: "error", clear: false, sinceId: 200, note: nil)
        #expect(errorsNew["count"] as? Int == 75 && errorsNew["truncated"] == nil && errorsNew["dropped"] as? Int == 50)
        let errEntries = try #require(errorsNew["entries"] as? [[String: Any]])
        #expect(errEntries.count == 75 && errEntries.first?["id"] as? Int == 202 && errEntries.last?["id"] as? Int == 350)

        // Tail slice within limit has no truncation while still surfacing buffer dropped count.
        let (tailNew, _) = log.list(level: "all", clear: false, sinceId: 345, note: nil)
        #expect(tailNew["count"] as? Int == 5 && tailNew["truncated"] == nil && tailNew["dropped"] as? Int == 50)
        #expect((tailNew["entries"] as? [[String: Any]])?.compactMap { $0["id"] as? Int } == [346, 347, 348, 349, 350])

        // Caught up after eviction returns empty entries while preserving dropped count.
        let (caughtUp, _) = log.list(level: "all", clear: false, sinceId: 350, note: nil)
        #expect(caughtUp["count"] as? Int == 0 && (caughtUp["entries"] as? [[String: Any]])?.isEmpty == true)
        #expect(caughtUp["truncated"] == nil && caughtUp["dropped"] as? Int == 50)

        // Oversized entries after sinceId stay under the 200 KB reply budget while preserving count.
        var bigLog = MCPConsoleLog()
        let ctrl = String(repeating: "\u{0001}", count: 600)
        for _ in 0..<110 {
            _ = bigLog.recordConsoleAPI(api(args: [["type": "string", "value": ctrl]]))
        }
        let (bigPayload, bigRel) = bigLog.list(level: "all", clear: false, sinceId: 5, note: "kept")
        let bigData = try JSONSerialization.data(withJSONObject: bigPayload, options: [.sortedKeys])
        let bigEntries = try #require(bigPayload["entries"] as? [[String: Any]])
        #expect(bigRel.isEmpty && bigData.count <= 200_000 && bigPayload["count"] as? Int == 105)
        #expect(bigEntries.count == 100 && bigEntries.first?["id"] as? Int == 11 && bigEntries.last?["id"] as? Int == 110)
        #expect(bigPayload["truncated"] as? String == "Showing the last 100." && bigPayload["note"] as? String == "kept")

        // Clearing zeroes dropped while ids keep increasing monotonically.
        _ = log.clearAll()
        _ = log.recordConsoleAPI(api("log", args: [["type": "string", "value": "post-clear"]]))
        let (afterClear, _) = log.list(level: "all", clear: false, sinceId: 350, note: nil)
        #expect(afterClear["count"] as? Int == 1 && afterClear["dropped"] == nil)
        #expect((afterClear["entries"] as? [[String: Any]])?.compactMap { $0["id"] as? Int } == [351])
    }
}
