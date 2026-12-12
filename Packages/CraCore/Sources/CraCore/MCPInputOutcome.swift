/// What the input tool observed. Even an acknowledged event says nothing about whether
/// a form was submitted or a purchase went through.
public enum MCPInputOutcome: String {
    case completed
    case navigationObserved = "navigation_observed"
    case dialogOpened = "dialog_opened"

    public enum Failure: String {
        case toolDisabled = "tool_disabled"
        case authorization
        case tabUnavailable = "tab_unavailable"
        case tabBusy = "tab_busy"
        case pageUnavailable = "page_unavailable"
        case referenceUnavailable = "reference_unavailable"
        case inputFailed = "input_failed"
    }

    /// Called only on paths that return before MCPInput runs.
    public static func rejected(_ result: [String: Any], for tool: String, code: Failure) -> [String: Any] {
        guard MCPProtocol.inputTools.contains(tool) else { return result }
        return adding(to: result, dispatched: false, code: code)
    }

    public static func adding(to result: [String: Any], dispatched: Bool, observed: MCPInputOutcome? = nil,
                              code: Failure = .inputFailed) -> [String: Any] {
        var result = result
        var structured = result["structuredContent"] as? [String: Any] ?? [:]
        let status = observed?.rawValue ?? (dispatched ? "unknown" : "not_dispatched")
        var input: [String: Any] = ["status": status, "dispatchAttempted": dispatched]
        if result["isError"] as? Bool == true { input["code"] = code.rawValue }
        structured["input"] = input
        result["structuredContent"] = structured
        return result
    }
}
