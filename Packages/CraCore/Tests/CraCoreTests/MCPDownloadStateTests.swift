import CraCore
import Testing

struct MCPDownloadStateTests {
    @Test func limitBoundaryAllowsExact64MiBAndUnknownTotal() {
        let exact = MCPDownloadLimits.maxBytes
        #expect(!MCPDownloadState.isOverLimit(receivedBytes: 0, totalBytes: -1))
        #expect(!MCPDownloadState.isOverLimit(receivedBytes: exact, totalBytes: -1))
        #expect(!MCPDownloadState.isOverLimit(receivedBytes: exact, totalBytes: exact))
        #expect(MCPDownloadState.isOverLimit(receivedBytes: exact + 1, totalBytes: -1))
        #expect(MCPDownloadState.isOverLimit(receivedBytes: 1, totalBytes: exact + 1))
    }

    @Test func validateCompletedFileChecksInOrder() {
        #expect(MCPDownloadState.validateCompletedFile(opened: false, statted: false, isRegularFile: false, size: -1) == .openFailed)
        #expect(MCPDownloadState.validateCompletedFile(opened: true, statted: false, isRegularFile: true, size: 10) == .statFailed)
        #expect(MCPDownloadState.validateCompletedFile(opened: true, statted: true, isRegularFile: true, size: -1) == .statFailed)
        #expect(MCPDownloadState.validateCompletedFile(opened: true, statted: true, isRegularFile: false, size: 10) == .notRegularFile)
        #expect(MCPDownloadState.validateCompletedFile(opened: true, statted: true, isRegularFile: true, size: MCPDownloadLimits.maxBytes + 1) == .tooLarge)
        #expect(MCPDownloadState.validateCompletedFile(opened: true, statted: true, isRegularFile: true, size: MCPDownloadLimits.maxBytes) == nil)
        #expect(MCPDownloadState.validateCompletedFile(opened: true, statted: true, isRegularFile: true, size: 0) == nil)
    }

    @Test func cancelledMapsOversizeToFailedWithLimitError() {
        let oversizeByTotal = MCPDownloadState.terminalStateForCancelled(receivedBytes: 1, totalBytes: MCPDownloadLimits.maxBytes + 1)
        #expect(oversizeByTotal.status == "failed")
        #expect(oversizeByTotal.failure == .tooLarge)

        let oversizeByReceived = MCPDownloadState.terminalStateForCancelled(receivedBytes: MCPDownloadLimits.maxBytes + 1, totalBytes: -1)
        #expect(oversizeByReceived.status == "failed")
        #expect(oversizeByReceived.failure == .tooLarge)

        let userCancelled = MCPDownloadState.terminalStateForCancelled(receivedBytes: MCPDownloadLimits.maxBytes, totalBytes: MCPDownloadLimits.maxBytes)
        #expect(userCancelled.status == "cancelled")
        #expect(userCancelled.failure == nil)
    }

    @Test func failureMessagesStayDistinctAndNonEmpty() {
        let cases: [MCPDownloadFailure] = [.openFailed, .statFailed, .notRegularFile, .tooLarge, .chmodFailed, .interrupted]
        let messages = cases.map(\.message)
        #expect(Set(messages).count == cases.count)
        #expect(messages.allSatisfy { !$0.isEmpty && !$0.contains("/") })
        #expect(MCPDownloadFailure.tooLarge.message.contains("64 MiB"))
    }

    private func makeContext(
        status: String = "timed_out",
        usesOwnedHelper: Bool = false,
        failure: MCPDownloadFailure? = nil,
        transferClosed: Bool = false,
        hostBrowserClosed: Bool = false,
        downloadsCount: Int = 1,
        hasRunningDownloads: Bool = false,
        helperExpired: Bool = false,
        downloadBrowserIsCurrent: Bool = true,
        downloadBrowserClosed: Bool = true,
        downloadBrowserReady: Bool = false,
        currentDownloadBrowserClosed: Bool = true,
        currentDownloadBrowserReady: Bool = false
    ) -> MCPDownloadStatusContext {
        MCPDownloadStatusContext(
            status: status,
            usesOwnedHelper: usesOwnedHelper,
            failure: failure,
            transferClosed: transferClosed,
            hostBrowserClosed: hostBrowserClosed,
            downloadsCount: downloadsCount,
            hasRunningDownloads: hasRunningDownloads,
            helperExpired: helperExpired,
            downloadBrowserIsCurrent: downloadBrowserIsCurrent,
            downloadBrowserClosed: downloadBrowserClosed,
            downloadBrowserReady: downloadBrowserReady,
            currentDownloadBrowserClosed: currentDownloadBrowserClosed,
            currentDownloadBrowserReady: currentDownloadBrowserReady
        )
    }

    @Test func directWindowlessTimeoutKeepsTabCloseRecoveryAndCannotStartNext() {
        let p = MCPDownloadState.presentation(for: makeContext(status: "timed_out", usesOwnedHelper: false))
        #expect(!p.canStartNext)
        #expect(p.error == nil)
        #expect(p.recovery == "This agent tab timed out. Call tab_close on this tabId to release its slot, then open a new windowless tab.")
    }

    @Test func ownedHelperTimeoutIsRetryableWhenUnderLimitAndTabOpen() {
        let p = MCPDownloadState.presentation(for: makeContext(
            status: "timed_out",
            usesOwnedHelper: true,
            helperExpired: true,
            downloadBrowserClosed: false,
            currentDownloadBrowserClosed: false
        ))
        #expect(p.canStartNext)
        #expect(p.error == nil)
        #expect(p.recovery?.contains("page_download") == true)
        #expect(p.recovery?.contains("tab_close") == false)
    }

    @Test func ownedHelperTimeoutAtLimitOrClosedBlocksRetryAndNeverSuggestsTabClose() {
        let atLimit = MCPDownloadState.presentation(for: makeContext(
            status: "timed_out",
            usesOwnedHelper: true,
            downloadsCount: MCPDownloadLimits.maxPerTab,
            helperExpired: true
        ))
        #expect(!atLimit.canStartNext)
        #expect(atLimit.recovery?.contains("8-download limit") == true)
        #expect(atLimit.recovery?.contains("tab_close") == false)

        let hostClosed = MCPDownloadState.presentation(for: makeContext(
            status: "timed_out",
            usesOwnedHelper: true,
            hostBrowserClosed: true,
            helperExpired: true
        ))
        #expect(!hostClosed.canStartNext)
        #expect(hostClosed.recovery?.contains("closed") == true)
        #expect(hostClosed.recovery?.contains("tab_close") == false)

        let transferClosed = MCPDownloadState.presentation(for: makeContext(
            status: "timed_out",
            usesOwnedHelper: true,
            transferClosed: true,
            helperExpired: true
        ))
        #expect(!transferClosed.canStartNext)
        #expect(transferClosed.recovery?.contains("tab_close") == false)
    }

    @Test func ownedHelperOldDownloadReflectsLiveHelperState() {
        let running = MCPDownloadState.presentation(for: makeContext(
            status: "timed_out",
            usesOwnedHelper: true,
            downloadsCount: 2,
            hasRunningDownloads: true,
            helperExpired: false,
            downloadBrowserIsCurrent: false,
            downloadBrowserClosed: true,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: false
        ))
        #expect(!running.canStartNext)
        #expect(running.recovery?.contains("currently in progress") == true)
        #expect(running.recovery?.contains("page_download") == false)

        let newSettling = MCPDownloadState.presentation(for: makeContext(
            status: "timed_out",
            usesOwnedHelper: true,
            downloadsCount: 2,
            hasRunningDownloads: false,
            helperExpired: false,
            downloadBrowserIsCurrent: false,
            downloadBrowserClosed: true,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: false
        ))
        #expect(!newSettling.canStartNext)
        #expect(newSettling.recovery?.contains("still settling") == true)
        #expect(newSettling.recovery?.contains("page_download") == false)

        let newReady = MCPDownloadState.presentation(for: makeContext(
            status: "timed_out",
            usesOwnedHelper: true,
            downloadsCount: 2,
            hasRunningDownloads: false,
            helperExpired: false,
            downloadBrowserIsCurrent: false,
            downloadBrowserClosed: true,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: true
        ))
        #expect(newReady.canStartNext)
    }

    @Test func settlingRecoveryOnlyShowsOnCurrentLiveUnexpiredHelper() {
        let direct = MCPDownloadState.presentation(for: makeContext(
            status: "cancelled",
            usesOwnedHelper: false,
            downloadBrowserClosed: false,
            downloadBrowserReady: false,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: false
        ))
        #expect(!direct.canStartNext)
        #expect(direct.recovery == "Cancellation is settling. Poll canStartNext or close this tab and open another.")

        let owned = MCPDownloadState.presentation(for: makeContext(
            status: "cancelled",
            usesOwnedHelper: true,
            downloadBrowserClosed: false,
            downloadBrowserReady: false,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: false
        ))
        #expect(!owned.canStartNext)
        #expect(owned.recovery?.contains("download helper") == true)
        #expect(owned.recovery?.contains("close this tab") == false)

        let ownedAtLimit = MCPDownloadState.presentation(for: makeContext(
            status: "cancelled",
            usesOwnedHelper: true,
            downloadsCount: MCPDownloadLimits.maxPerTab,
            downloadBrowserClosed: false,
            downloadBrowserReady: false,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: false
        ))
        #expect(!ownedAtLimit.canStartNext)
        #expect(ownedAtLimit.recovery?.contains("8-download limit") == true)

        let replaced = MCPDownloadState.presentation(for: makeContext(
            status: "cancelled",
            usesOwnedHelper: true,
            downloadBrowserIsCurrent: false,
            downloadBrowserClosed: false,
            downloadBrowserReady: false,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: true
        ))
        #expect(replaced.canStartNext)
        #expect(replaced.recovery == nil)

        let expired = MCPDownloadState.presentation(for: makeContext(
            status: "cancelled",
            usesOwnedHelper: true,
            helperExpired: true,
            downloadBrowserClosed: false,
            downloadBrowserReady: false,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: false
        ))
        #expect(expired.canStartNext)
        #expect(expired.recovery == nil)
    }

    @Test func errorFieldOnlyAppearsOnFailedStatus() {
        let failed = MCPDownloadState.presentation(for: makeContext(
            status: "failed",
            failure: .tooLarge,
            downloadBrowserClosed: false,
            downloadBrowserReady: true,
            currentDownloadBrowserClosed: false,
            currentDownloadBrowserReady: true
        ))
        #expect(failed.error == MCPDownloadFailure.tooLarge.message)
        #expect(failed.canStartNext)

        for status in ["in_progress", "completed", "cancelled", "timed_out"] {
            let p = MCPDownloadState.presentation(for: makeContext(
                status: status,
                failure: .tooLarge,
                downloadBrowserClosed: false,
                downloadBrowserReady: true,
                currentDownloadBrowserClosed: false,
                currentDownloadBrowserReady: true
            ))
            #expect(p.error == nil)
        }
    }

    @Test func settlingRejectionMessagesDistinguishOwnedHelper() {
        #expect(MCPDownloadState.settlingRejectionMessage(usesOwnedHelper: false).contains("closes a stalled tab"))
        let owned = MCPDownloadState.settlingRejectionMessage(usesOwnedHelper: true)
        #expect(owned.contains("download helper"))
        #expect(!owned.contains("closes a stalled tab"))
    }
}
