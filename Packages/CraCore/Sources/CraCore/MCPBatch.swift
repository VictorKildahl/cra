import Foundation

/// Each step runs against the same tab with its own permission checks and lease.
@MainActor
public enum MCPBatch {
    public static func run(_ steps: [[String: Any]], on id: UUID, compact: Bool = false, disabledTools: () -> Set<String>,
                           canContinue: () -> Bool, perform: (String, [String: Any]) async -> [String: Any]) async -> [String: Any] {
        var content: [[String: Any]] = []
        var rows: [[String: Any]] = []
        var failed = false
        var failedError: [String: Any]?
        for (index, step) in steps.enumerated() {
            let tool = step["tool"] as? String ?? ""
            let intermediate = compact && index < steps.count - 1
            let start = content.count
            var row: [String: Any] = ["step": index + 1, "tool": tool, "contentStart": start]
            defer {
                row["contentCount"] = content.count - start
                rows.append(row)
            }
            guard !failed, canContinue() else {
                row["status"] = "not_run"
                if compact && !failed {
                    failed = true
                    content.append(["type": "text", "text": "Stopped before step \(index + 1). Inspect the preceding outcomes before continuing."])
                }
                if !compact { content.append(["type": "text", "text": "\(index + 1). \(tool): not run"]) }
                continue
            }
            var stepArguments = step["arguments"] as? [String: Any] ?? [:]
            // A step naming another tab would act on this one: an agent that thought a batch spans tabs would type
            // into the wrong page. It is refused, not retargeted.
            let otherTab = (stepArguments["tabId"] as? String).map { UUID(uuidString: $0) != id } ?? (stepArguments["tabId"] != nil)
            stepArguments["tabId"] = id.uuidString
            let result: [String: Any]
            var ran = false
            let disabled = disabledTools().contains(tool)
            if otherTab {
                result = MCPError.content("This step names another tab. A batch runs on its own tab only: leave tabId out of its steps, or batch the other tab separately.", code: .invalidArgument)
            } else if disabled {
                result = MCPError.content("\(tool) can't run in a batch (it is turned off): only this tab's page_ tools.", code: .toolDisabled, setting: MCPSettings.setting(forDisabledTool: tool))
            } else if !tool.hasPrefix("page_") || tool == "page_batch" {
                result = MCPError.content("\(tool) can't run in a batch: only this tab's page_ tools.", code: .invalidArgument)
            } else if let problem = MCPProtocol.problem(name: tool, arguments: stepArguments) {
                result = MCPError.content(problem, code: .invalidArgument)
            } else {
                if intermediate, MCPProtocol.changeTools.contains(tool), stepArguments["changes"] == nil {
                    stepArguments["changes"] = false
                }
                ran = true
                result = await perform(tool, stepArguments)
            }
            failed = result["isError"] as? Bool == true
            let structured = result["structuredContent"] as? [String: Any]
            row["structuredContent"] = structured
            let input = structured?["input"] as? [String: Any]
            // A cancelled call may have acted before returning an error. Keep the error and stop.
            if failed {
                failedError = (structured?["error"] as? [String: Any]) ?? MCPError.payload(code: .failed)
                let unknown = input?["status"] as? String == "unknown" || (ran && input == nil && !canContinue())
                row["status"] = unknown ? "unknown" : "failed"
            } else {
                row["status"] = "succeeded"
            }
            if intermediate && !failed && stepArguments["changes"] as? Bool != true && structured?["blocker"] == nil {
                continue
            }
            for item in result["content"] as? [[String: Any]] ?? [] {
                if item["type"] as? String == "text" { content.append(["type": "text", "text": "\(index + 1). \(tool)\(failed ? " failed" : ""): " + (item["text"] as? String ?? "")]) }
                else { content.append(item) }
            }
        }
        var structured: [String: Any] = ["steps": rows]
        if failed {
            structured["error"] = failedError ?? MCPError.payload(code: .failed)
        }
        return ["content": content, "isError": failed, "structuredContent": structured]
    }
}
