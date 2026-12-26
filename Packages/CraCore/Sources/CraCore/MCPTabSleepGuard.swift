import Foundation

/// Pure decision for whether `tab_update(sleep: true)` may unload a sidebar tab.
public enum MCPTabSleepGuard {
    public enum Decision: Equatable, Sendable {
        case allow
        case reject(code: MCPError.Code, message: String)
    }

    public static let shownMessage = "This tab is on screen, so it stays awake."
    public static let busyMessage = "Tab is busy with another MCP action. Inspect its result before continuing."
    public static let transferMessage = "This tab has an active file transfer, so it stays awake."

    public static func evaluate(
        isShown: Bool,
        isBusy: Bool,
        hasActiveTransfer: Bool
    ) -> Decision {
        if isShown {
            return .reject(code: .failed, message: shownMessage)
        }
        if isBusy {
            return .reject(code: .tabBusy, message: busyMessage)
        }
        if hasActiveTransfer {
            return .reject(code: .failed, message: transferMessage)
        }
        return .allow
    }
}
