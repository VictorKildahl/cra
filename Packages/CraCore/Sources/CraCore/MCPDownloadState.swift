import Foundation

/// Bounds for agent file downloads (`page_download`).
public enum MCPDownloadLimits {
    public static let maxBytes: Int64 = 64 * 1024 * 1024
    public static let maxPerTab: Int = 8
    public static let timeoutSeconds: Int = 60
}

/// Safe, path-free failure reasons reported by `download_status` when a download fails.
public enum MCPDownloadFailure: Equatable, Sendable {
    case openFailed
    case statFailed
    case notRegularFile
    case tooLarge
    case chmodFailed
    case interrupted

    public var message: String {
        switch self {
        case .openFailed:
            return "Downloaded file could not be opened (missing or symlink refused)."
        case .statFailed:
            return "Downloaded file metadata could not be inspected."
        case .notRegularFile:
            return "Downloaded path is not a regular file."
        case .tooLarge:
            return "Download exceeded the 64 MiB limit."
        case .chmodFailed:
            return "Downloaded file permissions could not be restricted."
        case .interrupted:
            return "Download was interrupted before completing."
        }
    }
}

/// Inputs used to compute `canStartNext`, `error`, and `recovery` for a download response.
public struct MCPDownloadStatusContext: Equatable, Sendable {
    public let status: String
    public let usesOwnedHelper: Bool
    public let failure: MCPDownloadFailure?
    public let transferClosed: Bool
    public let hostBrowserClosed: Bool
    public let downloadsCount: Int
    public let hasRunningDownloads: Bool
    public let helperExpired: Bool
    public let downloadBrowserIsCurrent: Bool
    public let downloadBrowserClosed: Bool
    public let downloadBrowserReady: Bool
    public let currentDownloadBrowserClosed: Bool
    public let currentDownloadBrowserReady: Bool

    public init(
        status: String,
        usesOwnedHelper: Bool,
        failure: MCPDownloadFailure?,
        transferClosed: Bool,
        hostBrowserClosed: Bool,
        downloadsCount: Int,
        hasRunningDownloads: Bool,
        helperExpired: Bool,
        downloadBrowserIsCurrent: Bool,
        downloadBrowserClosed: Bool,
        downloadBrowserReady: Bool,
        currentDownloadBrowserClosed: Bool,
        currentDownloadBrowserReady: Bool
    ) {
        self.status = status
        self.usesOwnedHelper = usesOwnedHelper
        self.failure = failure
        self.transferClosed = transferClosed
        self.hostBrowserClosed = hostBrowserClosed
        self.downloadsCount = downloadsCount
        self.hasRunningDownloads = hasRunningDownloads
        self.helperExpired = helperExpired
        self.downloadBrowserIsCurrent = downloadBrowserIsCurrent
        self.downloadBrowserClosed = downloadBrowserClosed
        self.downloadBrowserReady = downloadBrowserReady
        self.currentDownloadBrowserClosed = currentDownloadBrowserClosed
        self.currentDownloadBrowserReady = currentDownloadBrowserReady
    }
}

/// Pure presentation decisions for `download_status` / `download_cancel` / `page_download`.
public struct MCPDownloadPresentation: Equatable, Sendable {
    public let canStartNext: Bool
    public let error: String?
    public let recovery: String?

    public init(canStartNext: Bool, error: String? = nil, recovery: String? = nil) {
        self.canStartNext = canStartNext
        self.error = error
        self.recovery = recovery
    }
}

public enum MCPDownloadState {
    /// Strict `>` matching `bridge.mm`: exact 64 MiB is allowed, unknown `totalBytes` (`-1`) is allowed while streaming.
    public static func isOverLimit(receivedBytes: Int64, totalBytes: Int64) -> Bool {
        receivedBytes > MCPDownloadLimits.maxBytes || totalBytes > MCPDownloadLimits.maxBytes
    }

    /// Validates a completed download file before `fchmod(fd, 0o600)`.
    public static func validateCompletedFile(
        opened: Bool,
        statted: Bool,
        isRegularFile: Bool,
        size: Int64
    ) -> MCPDownloadFailure? {
        guard opened else { return .openFailed }
        guard statted, size >= 0 else { return .statFailed }
        guard isRegularFile else { return .notRegularFile }
        guard size <= MCPDownloadLimits.maxBytes else { return .tooLarge }
        return nil
    }

    /// Maps a Chromium `.cancelled` update received while `in_progress`.
    /// `bridge.mm` cancels oversize downloads in progress and emits `.cancelled`.
    public static func terminalStateForCancelled(
        receivedBytes: Int64,
        totalBytes: Int64
    ) -> (status: String, failure: MCPDownloadFailure?) {
        if isOverLimit(receivedBytes: receivedBytes, totalBytes: totalBytes) {
            return ("failed", .tooLarge)
        }
        return ("cancelled", nil)
    }

    /// Error message when `page_download` is rejected because a previous cancel is still settling.
    public static func settlingRejectionMessage(usesOwnedHelper: Bool) -> String {
        if usesOwnedHelper {
            return "Previous download cancellation is still settling. Poll download_status, or wait up to 60 seconds for the stalled download helper to close."
        }
        return "Previous download cancellation is still settling. Poll download_status or close this agent tab and open another. A 60-second timeout closes a stalled tab."
    }

    /// Computes `canStartNext`, `error`, and `recovery` from live `MCPTransfers` state.
    public static func presentation(for context: MCPDownloadStatusContext) -> MCPDownloadPresentation {
        let underLimit = context.downloadsCount < MCPDownloadLimits.maxPerTab
        let tabOpen = !context.transferClosed && !context.hostBrowserClosed
        let canStartNext: Bool
        if !tabOpen || context.hasRunningDownloads || !underLimit {
            canStartNext = false
        } else if context.usesOwnedHelper {
            if context.helperExpired || context.currentDownloadBrowserClosed {
                canStartNext = true
            } else {
                canStartNext = context.currentDownloadBrowserReady
            }
        } else {
            canStartNext = !context.currentDownloadBrowserClosed && context.currentDownloadBrowserReady
        }

        let error: String? = (context.status == "failed") ? context.failure?.message : nil

        let recovery: String?
        if context.status == "timed_out" {
            if !context.usesOwnedHelper {
                recovery = "This agent tab timed out. Call tab_close on this tabId to release its slot, then open a new windowless tab."
            } else if !tabOpen {
                recovery = "The background download helper timed out and this tab is closed. Open a new windowless tab to download again."
            } else if !underLimit {
                recovery = "The background download helper timed out and was closed, and this tab reached its 8-download limit. Open a new windowless tab to download again."
            } else if context.hasRunningDownloads {
                recovery = "The background download helper timed out and was closed. Another download is currently in progress on this tab."
            } else if !context.helperExpired, !context.currentDownloadBrowserClosed, !context.currentDownloadBrowserReady {
                recovery = "The background download helper timed out and was closed. A newer download cancellation is still settling on this tab."
            } else {
                recovery = "The background download helper timed out and was closed. This tab is still open; call page_download again on this tabId to retry with a new helper."
            }
        } else if context.status == "cancelled",
                  context.downloadBrowserIsCurrent,
                  !context.helperExpired,
                  !context.downloadBrowserClosed,
                  !context.downloadBrowserReady {
            if !context.usesOwnedHelper {
                recovery = "Cancellation is settling. Poll canStartNext or close this tab and open another."
            } else if !underLimit {
                recovery = "Cancellation is settling, and this tab reached its 8-download limit. Wait for cancellation or open a new windowless tab."
            } else {
                recovery = "Cancellation is settling. Poll canStartNext; a stalled download helper closes after 60 seconds."
            }
        } else {
            recovery = nil
        }

        return MCPDownloadPresentation(canStartNext: canStartNext, error: error, recovery: recovery)
    }
}
