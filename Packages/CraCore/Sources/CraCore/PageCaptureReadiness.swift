import Foundation

/// Whether a browser page is ready to ask Chromium for `Page.captureScreenshot` (#1554).
///
/// Chromium's `PageHandler::CaptureScreenshot` acquires `IncrementCapturerCount(..., stay_awake=true)` and moves that
/// blocker into its async visual-state / surface-copy callback. On a page that has never committed a document (such as
/// an initial `Content-Disposition: attachment` download, an HTTP 204 response, or a pre-commit load), Chromium never
/// replies and keeps macOS `NoDisplaySleepAssertion "Capturing"` active until the tab closes or navigates to a
/// committed page.
public enum PageCaptureReadiness: Sendable {
    public enum Rejection: Equatable, Sendable {
        case notCreated
        case closed
        case uncommitted
    }

    /// Background/automatic captures (toolbar colour sampling and tab thumbnails) only capture a settled committed load.
    public static func automaticProblem(
        isCreated: Bool,
        isClosed: Bool,
        isLoading: Bool,
        hasCommittedLoad: Bool
    ) -> Rejection? {
        if let problem = explicitProblem(
            isCreated: isCreated,
            isClosed: isClosed,
            hasCommittedLoad: hasCommittedLoad,
            hasCommittedDocument: false,
            allowsPriorDocument: false
        ) {
            return problem
        }
        return isLoading ? .uncommitted : nil
    }

    /// Explicit or user-initiated captures (`CraBrowser.captureScreenshot`, MCP `page_screenshot`) require a committed
    /// load or, when `allowsPriorDocument` is true, an earlier committed document in the same web view (such as a
    /// committed page after clicking a download link).
    public static func explicitProblem(
        isCreated: Bool,
        isClosed: Bool,
        hasCommittedLoad: Bool,
        hasCommittedDocument: Bool,
        allowsPriorDocument: Bool = true
    ) -> Rejection? {
        if !isCreated { return .notCreated }
        if isClosed { return .closed }
        if hasCommittedLoad || (allowsPriorDocument && hasCommittedDocument) { return nil }
        return .uncommitted
    }

    public static func message(for rejection: Rejection) -> String {
        switch rejection {
        case .notCreated: L10n.tr("The page is not ready.")
        case .closed: L10n.tr("The page is closed.")
        case .uncommitted: L10n.tr("The page has no committed document to capture.")
        }
    }
}
