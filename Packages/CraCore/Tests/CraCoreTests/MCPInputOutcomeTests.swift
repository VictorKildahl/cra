import CraCore
import Foundation
import Testing

struct MCPInputOutcomeTests {
    @Test func dispatchAndOutcomeAreIndependent() throws {
        let cases: [(Bool, Bool, MCPInputOutcome?, String)] = [
            (false, false, .completed, "completed"), // An option already selected.
            (true, false, .completed, "completed"),
            (true, false, .navigationObserved, "navigation_observed"),
            (true, false, .dialogOpened, "dialog_opened"),
            (false, true, nil, "not_dispatched"),
            (true, true, nil, "unknown")
        ]
        for (dispatched, failed, outcome, status) in cases {
            // A page can put misleading words in the text. Only the input path knows what ran.
            let text = "No input was sent. Private draft"
            var result = MCPProtocol.content(text, failed: failed)
            result["structuredContent"] = ["changes": ["available": false]]
            let reported = MCPInputOutcome.adding(to: result, dispatched: dispatched, observed: outcome)
            let structured = try #require(reported["structuredContent"] as? [String: Any])
            #expect(structured["changes"] as? [String: Bool] == ["available": false])
            let input = try #require(structured["input"] as? [String: Any])
            #expect(input.count == (failed ? 3 : 2))
            #expect(input["code"] as? String == (failed ? "input_failed" : nil))
            #expect(input["status"] as? String == status)
            #expect(input["dispatchAttempted"] as? Bool == dispatched)
            let data = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 1, value: reported))
            let printed = MCPCommandLine.output(for: data, command: .call("page_fill", arguments: "{}"))
            #expect(printed.outputs == [.text(text)] && printed.failed == failed)
        }
    }

    @Test func ambiguousTargetOnlyListsSafeTags() throws {
        let error = MCPInputOutcome.TargetFailure.selector(count: 9, tags: ["button", "private-marker", "a", "input", "div", "select"])
        let result = MCPProtocol.content(error.localizedDescription, failed: true)
        let reported = MCPInputOutcome.adding(to: result, dispatched: false, target: error)
        let structured = try #require(reported["structuredContent"] as? [String: Any])
        let input = try #require(structured["input"] as? [String: Any])
        #expect(input["reason"] as? String == "ambiguous_selector")
        #expect(input["matchCount"] as? Int == 9)
        #expect(input["candidates"] as? [[String: String]] == [
            ["tag": "button"], ["tag": "other"], ["tag": "a"], ["tag": "input"], ["tag": "div"]
        ])
        #expect(input["status"] as? String == "not_dispatched")
        #expect(input["code"] as? String == "input_failed")
        let data = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 1, value: reported))
        let printed = MCPCommandLine.output(for: data, command: .call("page_click", arguments: "{}"))
        #expect(printed.outputs == [.text(error.localizedDescription)] && printed.failed)
    }

    @Test func targetReasonDoesNotDecideDispatch() throws {
        let result = MCPProtocol.content("Selector must match exactly one element", failed: true)
        let reported = MCPInputOutcome.adding(to: result, dispatched: true, target: .inspection(.covered, "Covered"))
        let structured = try #require(reported["structuredContent"] as? [String: Any])
        let input = try #require(structured["input"] as? [String: Any])
        #expect(input["reason"] as? String == "covered")
        #expect(input["dispatchAttempted"] as? Bool == true)
        #expect(input["status"] as? String == "unknown")
        #expect(input["matchCount"] == nil && input["candidates"] == nil)
    }

    @Test func approvalKeepsItsPrivateMarker() throws {
        let result = MCPInputOutcome.rejected(MCPProtocol.asking("Cra CLI"), for: "page_click", code: .authorization)
        let data = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 1, value: result))
        #expect(MCPProtocol.isAsking(reply: data))
        let structured = try #require(result["structuredContent"] as? [String: Any])
        let input = try #require(structured["input"] as? [String: Any])
        #expect(input["status"] as? String == "not_dispatched")
        #expect(input["code"] as? String == "authorization")
        #expect((structured["error"] as? [String: String]) == ["code": "authorization"])

        // Non-input rejected adds structuredContent.error without structuredContent.input.
        let nonInput = MCPInputOutcome.rejected(MCPProtocol.content("off", failed: true), for: "history_search",
                                                code: .toolDisabled, setting: "allowsHistory")
        let nonInputSC = try #require(nonInput["structuredContent"] as? [String: Any])
        #expect(nonInputSC["input"] == nil)
        #expect((nonInputSC["error"] as? [String: String]) == ["code": "tool_disabled", "setting": "allowsHistory"])

        // Existing structuredContent.error is preserved unless setting/reason is explicitly supplied.
        let preTagged = MCPError.content("Timed out", code: .timedOut)
        let kept = MCPInputOutcome.adding(to: preTagged, dispatched: false, code: .inputFailed)
        let keptSC = try #require(kept["structuredContent"] as? [String: Any])
        #expect((keptSC["input"] as? [String: Any])?["code"] as? String == "input_failed")
        #expect((keptSC["error"] as? [String: String]) == ["code": "timed_out"])
    }
}
