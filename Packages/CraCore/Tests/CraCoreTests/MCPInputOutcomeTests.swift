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

    @Test func approvalKeepsItsPrivateMarker() throws {
        let result = MCPInputOutcome.rejected(MCPProtocol.asking("Cra CLI"), for: "page_click", code: .authorization)
        let data = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 1, value: result))
        #expect(MCPProtocol.isAsking(reply: data))
        let structured = try #require(result["structuredContent"] as? [String: Any])
        let input = try #require(structured["input"] as? [String: Any])
        #expect(input["status"] as? String == "not_dispatched")
        #expect(input["code"] as? String == "authorization")
    }
}
