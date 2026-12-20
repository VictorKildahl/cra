import CraCore
import Foundation
import Testing

struct MCPErrorTests {
    @Test func allCodesMapCleanlyAndKeepExactRawValues() {
        #expect(MCPError.Code.allCases.map(\.rawValue) == [
            "tool_disabled",
            "authorization",
            "tab_unavailable",
            "tab_busy",
            "page_unavailable",
            "reference_unavailable",
            "input_failed",
            "invalid_argument",
            "timed_out",
            "failed",
        ])
        let failures: [(MCPInputOutcome.Failure, MCPError.Code)] = [
            (.toolDisabled, .toolDisabled),
            (.authorization, .authorization),
            (.tabUnavailable, .tabUnavailable),
            (.tabBusy, .tabBusy),
            (.pageUnavailable, .pageUnavailable),
            (.referenceUnavailable, .referenceUnavailable),
            (.inputFailed, .inputFailed),
        ]
        for (failure, expected) in failures {
            #expect(MCPError.Code(failure) == expected)
            #expect(failure.rawValue == expected.rawValue)
        }
    }

    @Test func payloadScopesSettingAndReason() {
        let disabled = MCPError.payload(code: .toolDisabled, setting: "allowsScripts")
        #expect(disabled["code"] as? String == "tool_disabled")
        #expect(disabled["setting"] as? String == "allowsScripts")
        #expect(disabled["reason"] == nil)
        #expect(disabled["retryable"] == nil)
        #expect(disabled["message"] == nil)

        // Setting is ignored for non-toolDisabled codes.
        let nonDisabled = MCPError.payload(code: .authorization, setting: "allowsScripts")
        #expect(nonDisabled["code"] as? String == "authorization")
        #expect(nonDisabled["setting"] == nil)

        let handedOff = MCPError.payload(code: .tabUnavailable, reason: .handedOff)
        #expect(handedOff["code"] as? String == "tab_unavailable")
        #expect(handedOff["reason"] as? String == "handed_off")

        let terminal = MCPError.payload(code: .failed, reason: .handoffTerminal)
        #expect(terminal["code"] as? String == "failed")
        #expect(terminal["reason"] as? String == "handoff_terminal")
    }

    @Test func addingIsNoOpOnSuccessPreservesSiblingsAndRespectsOverwrite() throws {
        let ok = MCPProtocol.content("done", failed: false)
        let unchanged = MCPError.adding(to: ok, code: .failed)
        #expect(unchanged["structuredContent"] == nil)

        var err = MCPProtocol.content("timed out", failed: true)
        err["_meta"] = ["cra/asking": true]
        err["structuredContent"] = ["wait": ["unmet": "selector"]]

        let tagged = MCPError.adding(to: err, code: .timedOut)
        #expect((tagged["_meta"] as? [String: Bool])?["cra/asking"] == true)
        let structured = try #require(tagged["structuredContent"] as? [String: Any])
        #expect((structured["wait"] as? [String: String])?["unmet"] == "selector")
        #expect((structured["error"] as? [String: String])?["code"] == "timed_out")

        let kept = MCPError.adding(to: tagged, code: .failed)
        let keptSC = try #require(kept["structuredContent"] as? [String: Any])
        #expect((keptSC["error"] as? [String: String])?["code"] == "timed_out")

        let overwritten = MCPError.adding(to: tagged, code: .tabBusy, overwrite: true)
        let overSC = try #require(overwritten["structuredContent"] as? [String: Any])
        #expect((overSC["error"] as? [String: String])?["code"] == "tab_busy")
    }

    @Test func oversizeContentIncludesFailedErrorWithoutRecursing() throws {
        let result = MCPProtocol.content(String(repeating: "x", count: 200_001), failed: false)
        #expect(result["isError"] as? Bool == true)
        let structured = try #require(result["structuredContent"] as? [String: Any])
        #expect((structured["error"] as? [String: String]) == ["code": "failed"])
    }

    @Test func disabledToolSettingLookupMatchesMCPSettings() {
        #expect(MCPSettings.setting(forDisabledTool: "page_evaluate") == "allowsScripts")
        #expect(MCPSettings.setting(forDisabledTool: "page_mock") == "allowsScripts")
        #expect(MCPSettings.setting(forDisabledTool: "browser_headers") == "allowsScripts")
        #expect(MCPSettings.setting(forDisabledTool: "history_search") == "allowsHistory")
        #expect(MCPSettings.setting(forDisabledTool: "page_read") == nil)
        #expect(MCPSettings.setting(forDisabledTool: "page_click") == nil)
    }
}
