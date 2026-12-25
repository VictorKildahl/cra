import Foundation

/// Tracks the pre-navigation main frame so `page_wait` cannot match the old document
/// before a requested `page_navigate` or `page_history` commits, while clearing stale
/// state on navigation, detach, observation pause, or a dismissed `beforeunload` dialog.
public struct MCPPendingNavigation: Sendable, Equatable {
    public struct State: Sendable, Equatable {
        public let document: String
        public let url: String

        public init(document: String, url: String) {
            self.document = document
            self.url = url
        }
    }

    public private(set) var current: State?

    public init(current: State? = nil) {
        self.current = current
    }

    public mutating func begin(loaderID: String?, url: String?) {
        current = State(document: loaderID ?? "", url: url ?? "")
    }

    public mutating func clear() {
        current = nil
    }

    /// Returns `true` when there is no pending navigation, or when the observed frame's
    /// loader ID or URL differs from the pre-navigation frame.
    /// Deliberately preserves `nil != ""` semantics so missing CDP fields never stall `page_wait`,
    /// and never expires by timeout so same-fragment no-op navigations report `unmet == "navigation"`.
    public func isReady(loaderID: String?, url: String?) -> Bool {
        guard let current else { return true }
        return Self.hasChanged(from: current, loaderID: loaderID, url: url)
    }

    /// Clears pending state on a main-frame `Page.frameNavigated` event only when the
    /// committed frame's loader ID or full URL (including optional `urlFragment`) differs
    /// from the pre-navigation frame. Never clears for subframes or identical frame state.
    public mutating func didNavigateFrame(
        isMainFrame: Bool,
        loaderID: String?,
        url: String?,
        urlFragment: String? = nil
    ) {
        guard isMainFrame, let current else { return }
        let fullURL = url.map { $0 + (urlFragment ?? "") }
        if Self.hasChanged(from: current, loaderID: loaderID, url: fullURL) {
            self.current = nil
        }
    }

    /// Clears pending state only when a `beforeunload` dialog is dismissed, which cancels
    /// the navigation. Never clears on accept or for other dialog types.
    public mutating func didHandleDialog(accept: Bool, type: String?) {
        guard !accept, type == "beforeunload" else { return }
        current = nil
    }

    private static func hasChanged(from pending: State, loaderID: String?, url: String?) -> Bool {
        loaderID != pending.document || url != pending.url
    }
}
