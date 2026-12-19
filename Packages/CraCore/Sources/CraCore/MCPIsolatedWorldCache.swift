import Foundation

/// Per-page cache of the `cra-mcp-input` isolated execution world shared across tool calls.
/// Keeps the cached context valid only for the same `(frameID, loaderID)` and clears it on
/// main-frame navigation, context destruction, stale-context errors, or detach.
public struct MCPIsolatedWorldCache: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let frameID: String
        public let loaderID: String
        public let contextID: Int

        public init(frameID: String, loaderID: String, contextID: Int) {
            self.frameID = frameID
            self.loaderID = loaderID
            self.contextID = contextID
        }
    }

    public private(set) var current: Entry?

    public init(current: Entry? = nil) {
        self.current = current
    }

    public mutating func store(frameID: String, loaderID: String, contextID: Int) {
        current = Entry(frameID: frameID, loaderID: loaderID, contextID: contextID)
    }

    public func contextID(frameID: String, loaderID: String) -> Int? {
        guard let current, current.frameID == frameID, current.loaderID == loaderID else { return nil }
        return current.contextID
    }

    public mutating func invalidate() {
        current = nil
    }

    /// Invalidates on `Page.frameNavigated` for the main frame only (`parentId` absent or null).
    public mutating func didNavigateFrame(isMainFrame: Bool) {
        if isMainFrame { current = nil }
    }

    /// Invalidates on `Runtime.executionContextsCleared`.
    public mutating func didClearExecutionContexts() {
        current = nil
    }

    /// Invalidates on `Runtime.executionContextDestroyed` only when the destroyed context is the cached one.
    public mutating func didDestroyExecutionContext(_ contextID: Int) {
        if current?.contextID == contextID { current = nil }
    }

    /// Returns `true` and clears the cache when a CDP `Runtime.evaluate` failure indicates a gone execution context.
    @discardableResult
    public mutating func invalidateIfStaleContextError(_ message: String) -> Bool {
        guard message.contains("Cannot find context") || message.contains("Execution context was destroyed") else {
            return false
        }
        current = nil
        return true
    }

    /// Whether `changes()` is quiet with respect to network traffic after an action:
    /// skip any quiet wait when no network events occurred since the action began; otherwise wait 120 ms.
    public static func isNetworkQuiet(hasEventsAfterBaseline: Bool, quietMilliseconds: Int) -> Bool {
        !hasEventsAfterBaseline || quietMilliseconds > 120
    }
}
