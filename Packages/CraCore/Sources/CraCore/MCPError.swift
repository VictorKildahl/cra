import Foundation

/// Structured error envelope attached at `structuredContent.error` when a tool call returns `isError: true`.
/// Error payloads never repeat untrusted page text, selectors, URLs, or secrets.
public enum MCPError {
    public enum Code: String, Equatable, Sendable, CaseIterable {
        case toolDisabled = "tool_disabled"
        case authorization
        case tabUnavailable = "tab_unavailable"
        case tabBusy = "tab_busy"
        case pageUnavailable = "page_unavailable"
        case referenceUnavailable = "reference_unavailable"
        case inputFailed = "input_failed"
        case invalidArgument = "invalid_argument"
        case timedOut = "timed_out"
        case failed

        public init(_ failure: MCPInputOutcome.Failure) {
            switch failure {
            case .toolDisabled: self = .toolDisabled
            case .authorization: self = .authorization
            case .tabUnavailable: self = .tabUnavailable
            case .tabBusy: self = .tabBusy
            case .pageUnavailable: self = .pageUnavailable
            case .referenceUnavailable: self = .referenceUnavailable
            case .inputFailed: self = .inputFailed
            }
        }
    }

    public enum Reason: String, Equatable, Sendable {
        case handedOff = "handed_off"
        case handoffTerminal = "handoff_terminal"
        case reclaimedIdle = "reclaimed_idle"
        case reclaimedMemoryPressure = "reclaimed_memory_pressure"
        case reclaimedRunaway = "reclaimed_runaway"
    }

    public static func payload(code: Code, setting: String? = nil, reason: Reason? = nil) -> [String: Any] {
        var error: [String: Any] = ["code": code.rawValue]
        if code == .toolDisabled, let setting {
            error["setting"] = setting
        }
        if let reason {
            error["reason"] = reason.rawValue
        }
        return error
    }

    /// Attaches `structuredContent.error` to an `isError: true` tool result while preserving
    /// `content`, `_meta`, and sibling `structuredContent` keys. No-op on non-error results.
    public static func adding(to result: [String: Any], code: Code, setting: String? = nil,
                              reason: Reason? = nil, overwrite: Bool = false) -> [String: Any] {
        guard result["isError"] as? Bool == true else { return result }
        var structured = result["structuredContent"] as? [String: Any] ?? [:]
        if !overwrite && structured["error"] != nil { return result }
        structured["error"] = payload(code: code, setting: setting, reason: reason)
        var updated = result
        updated["structuredContent"] = structured
        return updated
    }

    public static func content(_ text: String, code: Code, setting: String? = nil, reason: Reason? = nil) -> [String: Any] {
        adding(to: MCPProtocol.content(text, failed: true), code: code, setting: setting, reason: reason)
    }
}
