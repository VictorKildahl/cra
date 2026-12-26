import CraEngine
import Darwin
import Foundation

@main
@MainActor
enum MCPTransfersTests {
    private static var passed = 0
    private static var failed = 0

    static func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("FAIL: \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
    }

    static func decode(_ result: [String: Any]) -> [String: Any] {
        guard let content = result["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String,
              let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        return object
    }

    static func makeRoot() -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cra-mcp-transfers-test-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        AppPaths.root = dir
        return dir
    }

    static func makeInfo(state: CraDownloadState, received: Int64 = 0, total: Int64 = -1, suggestedName: String = "report.bin") -> CraDownloadInfo {
        let info = CraDownloadInfo()
        info.state = state
        info.receivedBytes = received
        info.totalBytes = total
        info.suggestedName = suggestedName
        return info
    }

    final class ManualTimeoutQueue {
        private var entries: [(id: Int, cancelled: Bool, action: @MainActor () -> Void)] = []
        private var nextID = 0

        var schedule: (@MainActor @escaping () -> Void) -> (() -> Void) {
            { [weak self] action in
                guard let self else { return {} }
                let id = self.nextID
                self.nextID += 1
                self.entries.append((id: id, cancelled: false, action: action))
                return { [weak self] in
                    guard let self, let index = self.entries.firstIndex(where: { $0.id == id }) else { return }
                    self.entries[index].cancelled = true
                }
            }
        }

        @MainActor func fireAll() {
            let snapshot = entries
            entries.removeAll()
            for entry in snapshot where !entry.cancelled {
                entry.action()
            }
        }

        var liveCount: Int {
            entries.filter { !$0.cancelled }.count
        }
    }

    static func main() {
        testCompletedValidationAndErrors()
        testCancelledAndInterrupted()
        testDirectWindowlessTimeout()
        testOwnedHelperTimeoutAsyncCloseAndReattach()
        testUploadBeforeDownloadInitOrder()
        testReattachCancelsOldTimeoutAndTracksLiveHelper()
        testOwnedHelperEightDownloadLimit()
        testSettlingCancellationAndPostClose()
        testLatestDownloadForPageWait()
        print("MCPTransfersTests: \(passed) passed, \(failed) failed")
        if failed > 0 { exit(1) }
    }

    /// page_wait event=download on a windowless tab: running until the last page_download ends, then what download_status says.
    static func testLatestDownloadForPageWait() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let browser = CraBrowser(isAgent: true)
        let transfers = MCPTransfers(browser)
        defer { transfers.close() }
        check("nothing to wait for before a page_download", transfers.latest == nil)
        let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/latest"]))
        let id = started["downloadId"] as? String
        check("a started download is waited for", transfers.latest?.running == true && transfers.latest?.result["downloadId"] as? String == id)
        browser.emit(makeInfo(state: .interrupted, received: 5, total: 10))
        let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id ?? ""]))
        let ended = transfers.latest
        check("a failed one ends the wait with download_status' answer, error included",
              ended?.running == false && ended?.result["status"] as? String == "failed"
                  && ended?.result["error"] as? String != nil
                  && ended?.result["error"] as? String == status["error"] as? String, "\(String(describing: ended)) \(status)")
    }

    static func testCompletedValidationAndErrors() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        // Exact 64 MiB succeeds and mode becomes 0600
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/exact"]))
            let id = started["downloadId"] as! String
            let filePath = browser.startedPaths.last!
            let fd = open(filePath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            ftruncate(fd, 64 * 1024 * 1024)
            Darwin.close(fd)
            browser.emit(makeInfo(state: .complete, received: 64 * 1024 * 1024, total: 64 * 1024 * 1024))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            var metadata = stat()
            check("exact 64 MiB completes with path and mode 0600",
                  status["status"] as? String == "completed"
                      && status["path"] as? String == filePath
                      && status["error"] == nil
                      && stat(filePath, &metadata) == 0
                      && (metadata.st_mode & 0o777) == 0o600,
                  "\(status)")
            transfers.close()
        }

        // Complete >64 MiB fails with 64 MiB error, no path, no leak, folder removed
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/big"]))
            let id = started["downloadId"] as! String
            let filePath = browser.startedPaths.last!
            let folderPath = URL(fileURLWithPath: filePath).deletingLastPathComponent().path
            let fd = open(filePath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            ftruncate(fd, 64 * 1024 * 1024 + 1)
            Darwin.close(fd)
            browser.emit(makeInfo(state: .complete, received: 64 * 1024 * 1024 + 1, total: 64 * 1024 * 1024 + 1, suggestedName: "../../escape.bin"))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            let error = status["error"] as? String ?? ""
            check("complete >64 MiB fails with 64 MiB error and removes folder",
                  status["status"] as? String == "failed"
                      && error.contains("64 MiB")
                      && !error.contains(root.path)
                      && !error.contains("escape.bin")
                      && status["path"] == nil
                      && !FileManager.default.fileExists(atPath: folderPath),
                  "\(status)")
            transfers.close()
        }

        // Missing file
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/missing"]))
            let id = started["downloadId"] as! String
            browser.emit(makeInfo(state: .complete, received: 0, total: 0))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            let error = status["error"] as? String ?? ""
            check("complete missing file fails with open error",
                  status["status"] as? String == "failed" && error.contains("opened") && !error.contains(root.path),
                  "\(status)")
            transfers.close()
        }

        // Symlink refused
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let target = root.appendingPathComponent("real-target.txt")
            try! "hi".write(to: target, atomically: true, encoding: .utf8)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/symlink"]))
            let id = started["downloadId"] as! String
            let filePath = browser.startedPaths.last!
            try! FileManager.default.createSymbolicLink(atPath: filePath, withDestinationPath: target.path)
            browser.emit(makeInfo(state: .complete, received: 2, total: 2))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            let error = status["error"] as? String ?? ""
            check("complete symlink fails with symlink error",
                  status["status"] as? String == "failed" && error.contains("symlink") && !error.contains(root.path),
                  "\(status)")
            transfers.close()
        }

        // Non-regular file (directory)
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/dir"]))
            let id = started["downloadId"] as! String
            let filePath = browser.startedPaths.last!
            try! FileManager.default.createDirectory(atPath: filePath, withIntermediateDirectories: false)
            browser.emit(makeInfo(state: .complete, received: 0, total: 0))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            let error = status["error"] as? String ?? ""
            check("complete directory fails with regular-file error",
                  status["status"] as? String == "failed" && error.contains("regular file") && !error.contains(root.path),
                  "\(status)")
            transfers.close()
        }

        // fchmod failure (UF_IMMUTABLE)
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/immutable"]))
            let id = started["downloadId"] as! String
            let filePath = browser.startedPaths.last!
            try! Data("abc".utf8).write(to: URL(fileURLWithPath: filePath))
            let flagSet = chflags(filePath, UInt32(UF_IMMUTABLE)) == 0
            defer { _ = chflags(filePath, 0) }
            if flagSet {
                browser.emit(makeInfo(state: .complete, received: 3, total: 3))
                let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
                let error = status["error"] as? String ?? ""
                check("complete fchmod failure fails with permission error",
                      status["status"] as? String == "failed" && error.contains("permissions") && !error.contains(root.path),
                      "\(status)")
            }
            transfers.close()
        }
    }

    static func testCancelledAndInterrupted() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        // Unknown total (-1) while streaming stays in_progress without error
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/stream"]))
            let id = started["downloadId"] as! String
            browser.emit(makeInfo(state: .inProgress, received: 1024, total: -1))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            check("streaming with totalBytes -1 stays in_progress without error",
                  status["status"] as? String == "in_progress" && status["error"] == nil && status["path"] == nil,
                  "\(status)")
            transfers.close()
        }

        // Cancelled by bridge.mm due to Content-Length > 64 MiB
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/oversize-total"]))
            let id = started["downloadId"] as! String
            browser.emit(makeInfo(state: .cancelled, received: 1, total: 64 * 1024 * 1024 + 1))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            check("cancelled >64 MiB by totalBytes fails with 64 MiB error",
                  status["status"] as? String == "failed"
                      && status["error"] as? String == "Download exceeded the 64 MiB limit."
                      && status["path"] == nil,
                  "\(status)")
            transfers.close()
        }

        // Cancelled by bridge.mm due to receivedBytes > 64 MiB with unknown total
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/oversize-received"]))
            let id = started["downloadId"] as! String
            browser.emit(makeInfo(state: .cancelled, received: 64 * 1024 * 1024 + 1, total: -1))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            check("cancelled >64 MiB by receivedBytes fails with 64 MiB error",
                  status["status"] as? String == "failed"
                      && status["error"] as? String == "Download exceeded the 64 MiB limit."
                      && status["path"] == nil,
                  "\(status)")
            transfers.close()
        }

        // Explicit user download_cancel stays cancelled with no error even if late callback carries oversize total
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/user-cancel"]))
            let id = started["downloadId"] as! String
            let cancelled = decode(try! transfers.run("download_cancel", arguments: ["downloadId": id]))
            browser.emit(makeInfo(state: .cancelled, received: 1, total: 64 * 1024 * 1024 + 1))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            check("explicit user cancel remains cancelled with no error",
                  cancelled["status"] as? String == "cancelled"
                      && status["status"] as? String == "cancelled"
                      && status["error"] == nil,
                  "\(status)")
            transfers.close()
        }

        // Interrupted
        do {
            let browser = CraBrowser(isAgent: true)
            let transfers = MCPTransfers(browser)
            let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/drop"]))
            let id = started["downloadId"] as! String
            browser.emit(makeInfo(state: .interrupted, received: 12, total: 100))
            let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
            check("interrupted download fails with error detail",
                  status["status"] as? String == "failed"
                      && status["error"] as? String == "Download was interrupted before completing.",
                  "\(status)")
            transfers.close()
        }
    }

    static func testDirectWindowlessTimeout() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let browser = CraBrowser(isAgent: true)
        let queue = ManualTimeoutQueue()
        let transfers = MCPTransfers(browser)
        transfers.scheduleTimeout = queue.schedule
        let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/hang"]))
        let id = started["downloadId"] as! String
        queue.fireAll()
        let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
        let recovery = status["recovery"] as? String ?? ""
        check("direct windowless timeout keeps tab_close recovery and canStartNext false",
              status["status"] as? String == "timed_out"
                  && status["canStartNext"] as? Bool == false
                  && status["error"] == nil
                  && recovery.contains("tab_close")
                  && browser.isClosed,
              "\(status)")
        transfers.close()
    }

    static func testOwnedHelperTimeoutAsyncCloseAndReattach() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let host = CraBrowser(isAgent: false)
        let helper1 = CraBrowser(isAgent: true)
        helper1.autoCloseOnClose = false // Simulate bridge.mm async close where isClosed stays false briefly.
        let queue = ManualTimeoutQueue()
        let transfers = MCPTransfers(host, downloadBrowser: helper1)
        transfers.scheduleTimeout = queue.schedule

        let started1 = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/hang-helper"]))
        let id1 = started1["downloadId"] as! String
        queue.fireAll()

        check("owned helper async close immediately clears hasDownloadBrowser",
              !transfers.hasDownloadBrowser && helper1.closeCount == 1 && !helper1.isClosed && !host.isClosed)

        let status1 = decode(try! transfers.run("download_status", arguments: ["downloadId": id1]))
        let recovery1 = status1["recovery"] as? String ?? ""
        check("owned helper timeout stays queryable, retryable, and never suggests tab_close",
              status1["status"] as? String == "timed_out"
                  && status1["canStartNext"] as? Bool == true
                  && status1["error"] == nil
                  && recovery1.contains("page_download")
                  && !recovery1.contains("tab_close"),
              "\(status1)")

        // Re-passing the same expired helper must NOT un-expire hasDownloadBrowser.
        transfers.attachDownloadBrowser(helper1)
        check("re-attaching same expired helper keeps hasDownloadBrowser false", !transfers.hasDownloadBrowser)

        // Attaching a fresh helper restores hasDownloadBrowser and allows retrying page_download.
        let helper2 = CraBrowser(isAgent: true)
        transfers.attachDownloadBrowser(helper2)
        check("attaching fresh helper restores hasDownloadBrowser", transfers.hasDownloadBrowser)
        let started2 = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/retry"]))
        let id2 = started2["downloadId"] as! String
        let status1While2Runs = decode(try! transfers.run("download_status", arguments: ["downloadId": id1]))
        let recovery1While2Runs = status1While2Runs["recovery"] as? String ?? ""
        check("old timed_out download reflects active retry as canStartNext false without stale retry prompt",
              status1While2Runs["canStartNext"] as? Bool == false
                  && recovery1While2Runs.contains("currently in progress")
                  && !recovery1While2Runs.contains("page_download"),
              "\(status1While2Runs)")

        let filePath = helper2.startedPaths.last!
        try! Data("ok".utf8).write(to: URL(fileURLWithPath: filePath))
        helper2.emit(makeInfo(state: .complete, received: 2, total: 2))
        let status2 = decode(try! transfers.run("download_status", arguments: ["downloadId": id2]))
        check("retry download completes cleanly on fresh helper",
              status2["status"] as? String == "completed" && status2["canStartNext"] as? Bool == true,
              "\(status2)")
        transfers.close()
    }

    static func testUploadBeforeDownloadInitOrder() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let host = CraBrowser(isAgent: false)
        let transfers = MCPTransfers(host) // Matches MCPServer.swift:1461 (upload created transfers without helper).
        let helper = CraBrowser(isAgent: true)
        let queue = ManualTimeoutQueue()
        transfers.scheduleTimeout = queue.schedule
        transfers.attachDownloadBrowser(helper)

        let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/after-upload"]))
        let id = started["downloadId"] as! String
        queue.fireAll()
        let status = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
        let recovery = status["recovery"] as? String ?? ""
        check("upload-before-download captures usesOwnedHelper per download",
              status["status"] as? String == "timed_out"
                  && status["canStartNext"] as? Bool == true
                  && recovery.contains("page_download")
                  && !recovery.contains("tab_close"),
              "\(status)")
        transfers.close()
    }

    static func testReattachCancelsOldTimeoutAndTracksLiveHelper() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let host = CraBrowser(isAgent: false)
        let helper1 = CraBrowser(isAgent: true)
        let queue = ManualTimeoutQueue()
        let transfers = MCPTransfers(host, downloadBrowser: helper1)
        transfers.scheduleTimeout = queue.schedule

        let started1 = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/settling-1"]))
        let id1 = started1["downloadId"] as! String
        _ = decode(try! transfers.run("download_cancel", arguments: ["downloadId": id1]))
        check("settling download keeps timeout armed", queue.liveCount == 1)

        // Attach a fresh helper (e.g., after helper1 closed). helper1's lingering timeout must be cancelled.
        helper1.finishClose()
        let helper2 = CraBrowser(isAgent: true)
        transfers.attachDownloadBrowser(helper2)
        check("attachDownloadBrowser cancels old helper lingering timeout", queue.liveCount == 0)

        let status1AfterReplace = decode(try! transfers.run("download_status", arguments: ["downloadId": id1]))
        check("replaced cancelled download drops settling recovery and tracks new ready helper",
              status1AfterReplace["canStartNext"] as? Bool == true && status1AfterReplace["recovery"] == nil,
              "\(status1AfterReplace)")

        // Firing the queue now must not affect helper2.
        queue.fireAll()
        check("stale timeout cannot expire or close new helper", transfers.hasDownloadBrowser && helper2.closeCount == 0)
        transfers.close()
    }

    static func testOwnedHelperEightDownloadLimit() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let host = CraBrowser(isAgent: false)
        let helper = CraBrowser(isAgent: true)
        let queue = ManualTimeoutQueue()
        let transfers = MCPTransfers(host, downloadBrowser: helper)
        transfers.scheduleTimeout = queue.schedule

        for i in 0..<7 {
            _ = try! transfers.run("page_download", arguments: ["url": "https://example.test/file-\(i)"])
            let filePath = helper.startedPaths.last!
            try! Data("x".utf8).write(to: URL(fileURLWithPath: filePath))
            helper.emit(makeInfo(state: .complete, received: 1, total: 1))
        }
        let eighth = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/file-7"]))
        let id8 = eighth["downloadId"] as! String
        queue.fireAll()
        let status8 = decode(try! transfers.run("download_status", arguments: ["downloadId": id8]))
        let recovery8 = status8["recovery"] as? String ?? ""
        check("owned helper timeout at 8-download limit disables retry and avoids tab_close",
              status8["status"] as? String == "timed_out"
                  && status8["canStartNext"] as? Bool == false
                  && recovery8.contains("8-download limit")
                  && !recovery8.contains("tab_close"),
              "\(status8)")
        transfers.close()
    }

    static func testSettlingCancellationAndPostClose() {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let host = CraBrowser(isAgent: false)
        let helper = CraBrowser(isAgent: true)
        helper.autoCloseOnClose = false
        let queue = ManualTimeoutQueue()
        let transfers = MCPTransfers(host, downloadBrowser: helper)
        transfers.scheduleTimeout = queue.schedule

        let started = decode(try! transfers.run("page_download", arguments: ["url": "https://example.test/settle"]))
        let id = started["downloadId"] as! String
        let cancelled = decode(try! transfers.run("download_cancel", arguments: ["downloadId": id]))
        let cancelRecovery = cancelled["recovery"] as? String ?? ""
        check("owned helper settling recovery references download helper",
              cancelled["status"] as? String == "cancelled"
                  && cancelled["canStartNext"] as? Bool == false
                  && cancelRecovery.contains("download helper")
                  && !cancelRecovery.contains("close this tab"),
              "\(cancelled)")

        var rejection = ""
        do {
            _ = try transfers.run("page_download", arguments: ["url": "https://example.test/blocked"])
        } catch {
            rejection = error.localizedDescription
        }
        check("owned helper settling rejection does not claim timeout closes tab",
              rejection.contains("download helper") && !rejection.contains("closes a stalled tab"),
              rejection)

        // Timeout while settling closes helper and marks retryable.
        queue.fireAll()
        let timedOut = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
        check("owned helper settling timeout marks timed_out and retryable",
              timedOut["status"] as? String == "timed_out" && timedOut["canStartNext"] as? Bool == true,
              "\(timedOut)")

        // Host closed blocks retry even when helper expired.
        host.isClosed = true
        let hostClosed = decode(try! transfers.run("download_status", arguments: ["downloadId": id]))
        check("host closed blocks retry and avoids tab_close",
              hostClosed["canStartNext"] as? Bool == false
                  && (hostClosed["recovery"] as? String ?? "").contains("closed")
                  && !(hostClosed["recovery"] as? String ?? "").contains("tab_close"),
              "\(hostClosed)")

        // Deallocated host browser also blocks retry (weak browser == nil).
        do {
            var ephemeralHost: CraBrowser? = CraBrowser(isAgent: false)
            let ephemeralHelper = CraBrowser(isAgent: true)
            let ephemeralQueue = ManualTimeoutQueue()
            let ephemeralTransfers = MCPTransfers(ephemeralHost!, downloadBrowser: ephemeralHelper)
            ephemeralTransfers.scheduleTimeout = ephemeralQueue.schedule
            let startedEphemeral = decode(try! ephemeralTransfers.run("page_download", arguments: ["url": "https://example.test/dealloc"]))
            let ephemeralID = startedEphemeral["downloadId"] as! String
            ephemeralQueue.fireAll()
            ephemeralHost = nil
            let deallocStatus = decode(try! ephemeralTransfers.run("download_status", arguments: ["downloadId": ephemeralID]))
            check("deallocated host browser blocks retry and reports closed",
                  deallocStatus["canStartNext"] as? Bool == false
                      && (deallocStatus["recovery"] as? String ?? "").contains("closed"),
                  "\(deallocStatus)")
            ephemeralTransfers.close()
        }

        // Post-close() always reports canStartNext false.
        host.isClosed = false
        let helper2 = CraBrowser(isAgent: true)
        transfers.attachDownloadBrowser(helper2)
        transfers.close()
        check("close() leaves helper closed", helper2.isClosed)
    }
}
