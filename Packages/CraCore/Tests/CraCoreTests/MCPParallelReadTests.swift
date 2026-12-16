import CraCore
import Foundation
import Testing

@MainActor
struct MCPParallelReadTests {
    @Test func validation() {
        let id = UUID().uuidString
        for invalid: [String: Any] in [[:], ["urls": []], ["urls": ["file:///tmp/a"]], ["tabIds": ["x"]],
            ["urls": ["https://a.test"], "tabIds": [id]], ["tabIds": [id, id.lowercased()]],
            ["urls": Array(repeating: "https://a.test", count: 9)], ["tabIds": [id], "maxChars": 4001]] {
            #expect(!MCPProtocol.validate(name: "tabs_read", arguments: invalid))
        }
        #expect(MCPProtocol.validate(name: "tabs_read", arguments: ["tabIds": [id], "maxChars": 4000]))
        #expect(MCPProtocol.validate(name: "tabs_read", arguments: ["urls": ["https://a.test"], "selector": "main"]))
        #expect(!MCPProtocol.validate(name: "page_read", arguments: ["tabId": id, "maxChars": 1]))
        #expect(!MCPProtocol.validate(name: "page_read", arguments: ["tabId": id, "ref": "e1", "links": false]))
    }

    @Test func boundedAndOrderedWithIndividualErrors() async throws {
        var live = 0, peak = 0
        let result = await MCPParallelRead.run((0..<8).map(String.init), canContinue: { true }) { target in
            live += 1
            peak = max(peak, live)
            defer { live -= 1 }
            try? await Task.sleep(for: .milliseconds(target == "0" ? 30 : 5))
            if target == "2" { return MCPProtocol.content("unavailable", failed: true) }
            return MCPProtocol.content("{\"text\":\"\(target)\"}")
        }
        let content = try #require(result["content"] as? [[String: String]])
        #expect(peak == 4 && live == 0)
        #expect(content.count == 8)
        #expect(content[0]["text"] == #"{"text":"0"}"#)
        #expect(content[2]["text"] == #"{"error":"unavailable"}"#)
        #expect(content[7]["text"] == #"{"text":"7"}"#)
        #expect(result["isError"] as? Bool == false)
    }

    @Test func stopDoesNotStartQueuedTargets() async throws {
        var active = true, started = 0
        let result = await MCPParallelRead.run(Array(repeating: "https://a.test", count: 8), canContinue: { active }) { _ in
            started += 1
            active = false
            return MCPProtocol.content("cancelled", failed: true)
        }
        #expect(started == 1)
        #expect(result["isError"] as? Bool == true)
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
