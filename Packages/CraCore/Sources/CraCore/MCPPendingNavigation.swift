import Foundation

/// Tracks the pre-navigation main frame so `page_wait` cannot match the old document
/// before a requested `page_navigate` or `page_history` commits, while clearing stale
/// state on navigation, same-document commit, detach, observation pause, or a dismissed
/// `beforeunload` dialog.
public struct MCPPendingNavigation: Sendable, Equatable {
    public struct State: Sendable, Equatable {
        public let frameID: String
        public let document: String
        public let url: String

        public init(frameID: String = "", document: String, url: String) {
            self.frameID = frameID
            self.document = document
            self.url = url
        }
    }

    public private(set) var current: State?

    public init(current: State? = nil) {
        self.current = current
    }

    public mutating func begin(frameID: String? = nil, loaderID: String?, url: String?) {
        current = State(frameID: frameID ?? "", document: loaderID ?? "", url: url ?? "")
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

    /// Clears pending state on a main-frame `Page.navigatedWithinDocument` event only when
    /// `frameID` matches the captured non-empty main frame ID and the committed URL differs
    /// from the pre-navigation URL. Never clears for subframes, unknown frame IDs, or
    /// same-fragment no-op navigations.
    public mutating func didNavigateWithinDocument(frameID: String?, url: String?) {
        guard let current, !current.frameID.isEmpty, frameID == current.frameID, let url else { return }
        if url != current.url {
            self.current = nil
        }
    }

    /// Clears pending state only when a `beforeunload` dialog is explicitly dismissed
    /// (`accept == false`), which cancels the navigation. Never clears on accept, missing
    /// result, or other dialog types.
    public mutating func didHandleDialog(accept: Bool?, type: String?) {
        guard accept == false, type == "beforeunload" else { return }
        current = nil
    }

    private static func hasChanged(from pending: State, loaderID: String?, url: String?) -> Bool {
        loaderID != pending.document || url != pending.url
    }
}
