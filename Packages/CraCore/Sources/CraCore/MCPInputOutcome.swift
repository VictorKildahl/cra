import Foundation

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

    /// Only a failed target check can supply a reason. Text in a page error is untrusted.
    public enum TargetFailure: LocalizedError {
        public enum Reason: String {
            case disabled, detached, covered, moved
            case notVisible = "not_visible"
            case notEditable = "not_editable"
            case readOnly = "read_only"
            case focusChanged = "focus_changed"
            case noHitArea = "no_hit_area"
        }

        public static let candidateLimit = 5
        public static let tags = ["a", "button", "div", "input", "label", "li", "option", "select", "span", "textarea"]
        case selector(count: Int, tags: [String])
        case inspection(Reason, String)

        public var errorDescription: String? {
            switch self {
            case let .selector(count, _): return "Error: Selector must match exactly one element; found \(count)"
            case let .inspection(_, message): return message
            }
        }

        fileprivate func add(to input: inout [String: Any]) {
            switch self {
            case let .selector(count, tags):
                input["reason"] = count == 0 ? "no_match" : "ambiguous_selector"
                input["matchCount"] = count
                if count > 1 {
                    input["candidates"] = tags.prefix(Self.candidateLimit).map { ["tag": Self.tags.contains($0) ? $0 : "other"] }
                }
            case let .inspection(reason, _): input["reason"] = reason.rawValue
            }
        }
    }

    /// Called only on paths that return before MCPInput runs.
    public static func rejected(_ result: [String: Any], for tool: String, code: Failure,
                                setting: String? = nil, reason: MCPError.Reason? = nil) -> [String: Any] {
        guard MCPProtocol.inputTools.contains(tool) else {
            return MCPError.adding(to: result, code: MCPError.Code(code), setting: setting, reason: reason)
        }
        return adding(to: result, dispatched: false, code: code, setting: setting, reason: reason)
    }

    public static func adding(to result: [String: Any], dispatched: Bool, observed: MCPInputOutcome? = nil,
                              code: Failure = .inputFailed, target: TargetFailure? = nil,
                              setting: String? = nil, reason: MCPError.Reason? = nil) -> [String: Any] {
        var result = result
        var structured = result["structuredContent"] as? [String: Any] ?? [:]
        let status = observed?.rawValue ?? (dispatched ? "unknown" : "not_dispatched")
        var input: [String: Any] = ["status": status, "dispatchAttempted": dispatched]
        if result["isError"] as? Bool == true {
            input["code"] = code.rawValue
            if code == .inputFailed { target?.add(to: &input) }
        }
        structured["input"] = input
        result["structuredContent"] = structured
        if result["isError"] as? Bool == true {
            return MCPError.adding(to: result, code: MCPError.Code(code), setting: setting, reason: reason,
                                   overwrite: setting != nil || reason != nil)
        }
        return result
    }
}
