import CraCore
import Foundation
import Testing

@MainActor
struct MCPPayloadTests {
    @Test func validation() {
        let id = UUID().uuidString
        #expect(!MCPProtocol.validate(name: "page_read", arguments: ["tabId": id, "maxChars": 1]))
        #expect(!MCPProtocol.validate(name: "page_read", arguments: ["tabId": id, "ref": "e1", "links": false]))
    }

    @Test func compactBatchPreservesFailureAndExplicitReports() async throws {
        let steps: [[String: Any]] = [
            ["tool": "page_fill", "arguments": ["selector": "#q", "text": "book"]],
            ["tool": "page_press", "arguments": ["key": "Enter", "changes": true]],
            ["tool": "page_wait"], ["tool": "page_read"]
        ]
        let result = await MCPBatch.run(steps, on: UUID(), compact: true, disabledTools: { [] }, canContinue: { true }) { tool, args in
            if tool == "page_fill" { #expect(args["changes"] as? Bool == false) }
            if tool == "page_press" { #expect(args["changes"] as? Bool == true) }
            #expect(tool != "page_read")
            return MCPProtocol.content(tool, failed: tool == "page_wait")
        }
        let content = try #require(result["content"] as? [[String: String]])
        #expect(content.compactMap { $0["text"] } == ["2. page_press: page_press", "3. page_wait failed: page_wait"])
        #expect(result["isError"] as? Bool == true)
    }
}
