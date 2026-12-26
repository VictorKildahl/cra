import Foundation

/// What MCPTransfers.swift takes from CraEngine, for scripts/test-mcp-transfers.sh.
public enum CraDownloadState: Int {
    case inProgress = 0
    case complete = 1
    case cancelled = 2
    case interrupted = 3
}

public final class CraDownloadInfo {
    public var identifier: UInt32 = 1
    public var url: String = ""
    public var fullPath: String = ""
    public var suggestedName: String = ""
    public var receivedBytes: Int64 = 0
    public var totalBytes: Int64 = -1
    public var percent: Int = 0
    public var state: CraDownloadState = .inProgress
    public init() {}
}

public final class CraBrowser {
    public var isAgent: Bool
    public var isClosed = false
    /// Mirrors bridge.mm's async close(): close() sets _closeRequested without immediately flipping isClosed.
    public var autoCloseOnClose = true
    public var agentDownloadReady = true
    public var closeCount = 0
    public var cancelCount = 0
    public var startedURLs: [String] = []
    public var startedPaths: [String] = []
    private var updateHandler: ((CraDownloadInfo) -> Void)?

    public init(isAgent: Bool = true) {
        self.isAgent = isAgent
    }

    public func startAgentDownload(_ url: String, path: String, update: @escaping (CraDownloadInfo) -> Void) -> Bool {
        guard isAgent, !isClosed, agentDownloadReady else { return false }
        agentDownloadReady = false
        startedURLs.append(url)
        startedPaths.append(path)
        updateHandler = update
        return true
    }

    public func cancelAgentDownload() {
        guard !isClosed else { return }
        cancelCount += 1
    }

    public func close() {
        if isAgent { cancelAgentDownload() }
        guard !isClosed else { return }
        closeCount += 1
        if autoCloseOnClose { isClosed = true }
    }

    /// Fires a simulated Chromium download update and optionally frees the slot afterwards (matching bridge.mm:4679-4684).
    public func emit(_ info: CraDownloadInfo, clearActiveWhenTerminal: Bool = true) {
        let handler = updateHandler
        handler?(info)
        if clearActiveWhenTerminal, info.state != .inProgress {
            agentDownloadReady = true
            updateHandler = nil
        }
    }

    /// Finishes an async close started by close().
    public func finishClose() {
        isClosed = true
    }
}
