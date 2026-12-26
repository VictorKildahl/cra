import CraCore
import Foundation
import Testing

@MainActor
struct MCPBatchTests {
    @Test func mixedContentAndFirstFailure() async throws {
        let id = UUID()
        let steps: [[String: Any]] = [
            ["tool": "page_screenshot"],
            ["tool": "page_read", "arguments": ["tabId": id.uuidString.lowercased()]],
            ["tool": "page_click", "arguments": ["selector": "#submit"]]
        ]
        let image = ["type": "image", "mimeType": "image/png", "data": String(repeating: "A", count: 100_000)]
        let result = await MCPBatch.run(steps, on: id, disabledTools: { [] }, canContinue: { true }) { tool, arguments in
            #expect(arguments["tabId"] as? String == id.uuidString)
            switch tool {
            case "page_screenshot":
                return ["content": [image, ["type": "text", "text": "size"]], "isError": false]
            case "page_read":
                var failure = MCPProtocol.content("unknown", failed: true)
                failure["structuredContent"] = ["detail": 42]
                return failure
            default:
                Issue.record("Ran a step after the failure")
                return [:]
            }
        }
        #expect(result["isError"] as? Bool == true)
        let content = try #require(result["content"] as? [[String: String]])
        #expect(content.first == image)
        #expect(content.compactMap { $0["text"] } == ["1. page_screenshot: size", "2. page_read failed: unknown", "3. page_click: not run"])
        let structured = try #require(result["structuredContent"] as? [String: Any])
        let rows = try #require(structured["steps"] as? [[String: Any]])
        #expect(rows.compactMap { $0["step"] as? Int } == [1, 2, 3])
        #expect(rows.compactMap { $0["tool"] as? String } == ["page_screenshot", "page_read", "page_click"])
        #expect(rows.compactMap { $0["status"] as? String } == ["succeeded", "failed", "not_run"])
        #expect(rows.compactMap { $0["contentStart"] as? Int } == [0, 2, 3])
        #expect(rows.compactMap { $0["contentCount"] as? Int } == [2, 1, 1])
        #expect(rows.compactMap { $0["structuredContent"] as? [String: Int] } == [["detail": 42]])
        let data = try JSONSerialization.data(withJSONObject: structured)
        #expect(data.count < 1024 && !String(decoding: data, as: UTF8.self).contains("#submit"))
    }

    @Test func refusalStopsBeforePerform() async throws {
        let refused: [[String: Any]] = [
            ["tool": "page_read", "arguments": ["tabId": UUID().uuidString]],
            ["tool": "page_read", "arguments": ["tabId": 0]],
            ["tool": "page_batch"], ["tool": "tab_close"], ["tool": "page_evaluate"],
            ["tool": "page_fill", "arguments": ["selector": "#field"]],
            ["tool": "page_read", "arguments": ["ref": "e-1", "selector": "#article"]],
            ["tool": "page_read", "arguments": ["selector": ""]],
            ["tool": "page_read", "arguments": ["selector": String(repeating: "a", count: 2049)]]
        ]
        for step in refused {
            let result = await MCPBatch.run([step, ["tool": "page_read"]], on: UUID(), disabledTools: { ["page_evaluate"] },
                                            canContinue: { true }) { _, _ in
                Issue.record("A refused step or its successor ran")
                return [:]
            }
            #expect(result["isError"] as? Bool == true)
            #expect(try statuses(result) == ["failed", "not_run"])
        }
    }

    @Test func cancellationCannotMakeARefusalUncertain() async throws {
        var active = true
        let result = await MCPBatch.run([["tool": "page_evaluate"]], on: UUID(), disabledTools: {
            active = false
            return ["page_evaluate"]
        }, canContinue: { active }) { _, _ in
            Issue.record("A disabled tool ran")
            return [:]
        }
        #expect(try statuses(result) == ["failed"])
    }

    @Test func cancellationDoesNotTurnSkippedStepsIntoFailures() async throws {
        let steps = Array(repeating: ["tool": "page_read"], count: 3)
        for interrupted in [false, true] {
            var active = true
            let result = await MCPBatch.run(steps, on: UUID(), disabledTools: { [] }, canContinue: { active }) { _, _ in
                active = false
                return MCPProtocol.content("first", failed: interrupted)
            }
            #expect(result["isError"] as? Bool == interrupted)
            #expect(try statuses(result) == [interrupted ? "unknown" : "succeeded", "not_run", "not_run"])
            let content = try #require(result["content"] as? [[String: String]])
            #expect(content.last?["text"] == "3. page_read: not run")
        }
    }

    @Test func uncertainInputStillStopsTheBatch() async throws {
        let steps: [[String: Any]] = [["tool": "page_click", "arguments": ["selector": "#submit"]], ["tool": "page_read"]]
        let result = await MCPBatch.run(steps, on: UUID(), disabledTools: { [] }, canContinue: { true }) { _, _ in
            var failure = MCPProtocol.content("action failed", failed: true)
            failure["structuredContent"] = ["input": ["status": "unknown"]]
            return failure
        }
        #expect(result["isError"] as? Bool == true)
        #expect(try statuses(result) == ["unknown", "not_run"])
    }

    @Test func scopedPageReadForwardsSelectorAndOffset() async throws {
        let id = UUID()
        var captured: [String: Any]?
        let steps: [[String: Any]] = [
            ["tool": "page_read", "arguments": ["selector": "#article", "offset": 40]]
        ]
        let result = await MCPBatch.run(steps, on: id, disabledTools: { [] }, canContinue: { true }) { tool, arguments in
            #expect(tool == "page_read")
            captured = arguments
            return MCPProtocol.content(#"{"text":"scoped"}"#)
        }
        #expect(result["isError"] as? Bool == false)
        #expect(try statuses(result) == ["succeeded"])
        #expect(captured?["tabId"] as? String == id.uuidString)
        #expect(captured?["selector"] as? String == "#article")
        #expect(captured?["offset"] as? Int == 40)
    }

    @Test func dragTargetRefValidatedInBatch() async throws {
        let id = UUID()
        var seen: [[String: Any]] = []
        let ok = await MCPBatch.run([["tool": "page_drag", "arguments": ["ref": "e-1", "targetRef": "e-2"]]],
                                    on: id, disabledTools: { [] }, canContinue: { true }) { tool, arguments in
            #expect(tool == "page_drag")
            seen.append(arguments)
            return MCPProtocol.content(#"{"status":"completed"}"#)
        }
        #expect(ok["isError"] as? Bool == false)
        #expect(seen.count == 1 && seen[0]["targetRef"] as? String == "e-2" && seen[0]["tabId"] as? String == id.uuidString)

        let badSteps: [[String: Any]] = [
            ["tool": "page_drag", "arguments": ["ref": "e-1", "targetRef": "e-2", "targetSelector": "#drop"]],
            ["tool": "page_drag", "arguments": ["path": [["x": 1, "y": 2], ["x": 3, "y": 4]], "targetRef": "e-2"]],
            ["tool": "page_drag", "arguments": ["ref": "e-1", "targetRef": ""]],
        ]
        for step in badSteps {
            let result = await MCPBatch.run([step, ["tool": "page_read"]], on: id, disabledTools: { [] }, canContinue: { true }) { _, _ in
                Issue.record("Invalid page_drag step ran")
                return [:]
            }
            #expect(result["isError"] as? Bool == true)
            #expect(try statuses(result) == ["failed", "not_run"])
        }
    }

    @Test func pageSnapshotViewportValidatedInBatch() async throws {
        let id = UUID()
        var captured: [String: Any]?
        let ok = await MCPBatch.run([["tool": "page_snapshot", "arguments": ["viewport": true, "interactive": true, "offset": 5]]],
                                    on: id, disabledTools: { [] }, canContinue: { true }) { tool, arguments in
            #expect(tool == "page_snapshot")
            captured = arguments
            return MCPProtocol.content(#"{"elements":[]}"#)
        }
        #expect(ok["isError"] as? Bool == false)
        #expect(try statuses(ok) == ["succeeded"])
        #expect(captured?["tabId"] as? String == id.uuidString)
        #expect(captured?["viewport"] as? Bool == true)
        #expect(captured?["interactive"] as? Bool == true)
        #expect(captured?["offset"] as? Int == 5)

        let bad = await MCPBatch.run([["tool": "page_snapshot", "arguments": ["viewport": "true"]], ["tool": "page_read"]],
                                     on: id, disabledTools: { [] }, canContinue: { true }) { _, _ in
            Issue.record("Invalid page_snapshot viewport step ran")
            return [:]
        }
        #expect(bad["isError"] as? Bool == true)
        #expect(try statuses(bad) == ["failed", "not_run"])
        let badSC = try #require(bad["structuredContent"] as? [String: Any])
        #expect((badSC["error"] as? [String: String]) == ["code": "invalid_argument"])
    }

    @Test func errorCodesPropagateFromDisabledInvalidAndFailingSteps() async throws {
        let disabled = await MCPBatch.run([["tool": "page_evaluate"]], on: UUID(), disabledTools: { ["page_evaluate"] },
                                          canContinue: { true }) { _, _ in
            Issue.record("Disabled step ran")
            return [:]
        }
        let disabledSC = try #require(disabled["structuredContent"] as? [String: Any])
        #expect((disabledSC["error"] as? [String: String]) == ["code": "tool_disabled", "setting": "allowsScripts"])

        let otherTab = await MCPBatch.run([["tool": "page_read", "arguments": ["tabId": UUID().uuidString]]],
                                          on: UUID(), disabledTools: { [] }, canContinue: { true }) { _, _ in
            Issue.record("Cross-tab step ran")
            return [:]
        }
        let otherSC = try #require(otherTab["structuredContent"] as? [String: Any])
        #expect((otherSC["error"] as? [String: String]) == ["code": "invalid_argument"])

        let stepErr = await MCPBatch.run([["tool": "page_wait"], ["tool": "page_read"]],
                                         on: UUID(), disabledTools: { [] }, canContinue: { true }) { _, _ in
            MCPError.content("Timed out", code: .timedOut)
        }
        let stepSC = try #require(stepErr["structuredContent"] as? [String: Any])
        #expect((stepSC["error"] as? [String: String]) == ["code": "timed_out"])
    }

    @Test func nonPageToolsRejectedBeforeDisabledCheck() async throws {
        let disabled: Set<String> = ["history_search", "browser_headers", "browser_repl", "page_batch", "page_evaluate", "page_mock"]
        for tool in ["history_search", "browser_headers", "browser_repl", "page_batch"] {
            let result = await MCPBatch.run([["tool": tool], ["tool": "page_read"]], on: UUID(),
                                            disabledTools: { disabled }, canContinue: { true }) { _, _ in
                Issue.record("Non-page step \(tool) ran")
                return [:]
            }
            #expect(result["isError"] as? Bool == true)
            #expect(try statuses(result) == ["failed", "not_run"])
            let sc = try #require(result["structuredContent"] as? [String: Any])
            #expect((sc["error"] as? [String: String]) == ["code": "invalid_argument"])
            let rows = try #require(sc["steps"] as? [[String: Any]])
            let stepSC = try #require(rows.first?["structuredContent"] as? [String: Any])
            #expect((stepSC["error"] as? [String: String]) == ["code": "invalid_argument"])
            let content = try #require(result["content"] as? [[String: String]])
            let text = try #require(content.first?["text"])
            #expect(!text.contains("(it is turned off)"))
            #expect(text.contains("\(tool) can't run in a batch: only this tab's page_ tools."))
        }

        for tool in ["page_evaluate", "page_mock"] {
            let result = await MCPBatch.run([["tool": tool], ["tool": "page_read"]], on: UUID(),
                                            disabledTools: { disabled }, canContinue: { true }) { _, _ in
                Issue.record("Disabled page step \(tool) ran")
                return [:]
            }
            #expect(result["isError"] as? Bool == true)
            #expect(try statuses(result) == ["failed", "not_run"])
            let sc = try #require(result["structuredContent"] as? [String: Any])
            #expect((sc["error"] as? [String: String]) == ["code": "tool_disabled", "setting": "allowsScripts"])
            let rows = try #require(sc["steps"] as? [[String: Any]])
            let stepSC = try #require(rows.first?["structuredContent"] as? [String: Any])
            #expect((stepSC["error"] as? [String: String]) == ["code": "tool_disabled", "setting": "allowsScripts"])
        }

        for tool in ["history_search", "page_evaluate"] {
            let result = await MCPBatch.run([["tool": tool, "arguments": ["tabId": UUID().uuidString]], ["tool": "page_read"]],
                                            on: UUID(), disabledTools: { disabled }, canContinue: { true }) { _, _ in
                Issue.record("Cross-tab step \(tool) ran")
                return [:]
            }
            #expect(result["isError"] as? Bool == true)
            #expect(try statuses(result) == ["failed", "not_run"])
            let sc = try #require(result["structuredContent"] as? [String: Any])
            #expect((sc["error"] as? [String: String]) == ["code": "invalid_argument"])
            let rows = try #require(sc["steps"] as? [[String: Any]])
            let stepSC = try #require(rows.first?["structuredContent"] as? [String: Any])
            #expect((stepSC["error"] as? [String: String]) == ["code": "invalid_argument"])
            let content = try #require(result["content"] as? [[String: String]])
            let text = try #require(content.first?["text"])
            #expect(text.contains("This step names another tab."))
        }
    }

    private func statuses(_ result: [String: Any]) throws -> [String] {
        let structured = try #require(result["structuredContent"] as? [String: Any])
        let rows = try #require(structured["steps"] as? [[String: Any]])
        return rows.compactMap { $0["status"] as? String }
    }
}
