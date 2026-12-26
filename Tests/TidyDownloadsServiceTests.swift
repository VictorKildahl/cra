import AppKit
import CraEngine
import Foundation

/// Inference deliberately ignores cancellation and can finish in any order.
@MainActor
private final class SuspendedDownloadsModel {
    private(set) var requests: [TidyDownloads.Request] = []
    private var pending: [Int: CheckedContinuation<String?, Never>] = [:]
    private var waiter: (Int, CheckedContinuation<Void, Never>)?

    func answer(_ request: TidyDownloads.Request) async -> String? {
        let index = requests.count
        requests.append(request)
        return await withCheckedContinuation { continuation in
            pending[index] = continuation
            if let (count, continuation) = waiter, requests.count >= count {
                waiter = nil
                continuation.resume()
            }
        }
    }

    func waitForRequests(_ count: Int = 1) async {
        if requests.count >= count { return }
        await withCheckedContinuation { waiter = (count, $0) }
    }

    func complete(_ index: Int = 0, with answer: String?) {
        precondition(pending[index] != nil, "complete an actually suspended request")
        pending.removeValue(forKey: index)?.resume(returning: answer)
    }
}

@MainActor
private final class DownloadFixture {
    let store = SidebarStore(clock: ManualScheduler())
    let model = SuspendedDownloadsModel()
    let folder: URL
    let tabID = UUID()
    var available = true
    var ownerPresent = true
    var moveFile: TidyDownloadsService.MoveFile = { await TidyDownloadFiles.shared.move(from: $0, name: $1, identity: $2, eligible: $3) }
    private(set) var moved: [UInt32: String] = [:]
    lazy var service = TidyDownloadsService(modelAvailable: { [weak self] in self?.available == true }, generate: model.answer, moveFile: moveFile)

    init(_ root: URL, moveFile: TidyDownloadsService.MoveFile? = nil) throws {
        if let moveFile { self.moveFile = moveFile }
        folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store.settings.tidyDownloads = true
        let service = service
        store.tidyDownloadsChanged = { [weak service] enabled in if !enabled { service?.cancelAll() } }
    }

    func file(_ name: String = "report_123.pdf") throws -> String {
        let path = folder.appendingPathComponent(name).path
        try Data("original bytes: \(name)".utf8).write(to: URL(fileURLWithPath: path))
        return path
    }

    @discardableResult
    func finish(_ id: UInt32 = 1, path: String, window: UUID? = nil) -> Task<Void, Never>? {
        DownloadHistory.shared.add(path: path)
        return service.finished(id, path: path, downloadURL: "https://example.test/report", window: window ?? store.activeWindowID,
                         store: store, ownerEligible: { [weak self] in self?.ownerPresent == true }) { [weak self] path in
            self?.moved[id] = path
        }
    }

    func capture(_ title: String, id: UInt32 = 1, window: UUID? = nil) {
        service.noteSource(id, window: window ?? store.activeWindowID, tabID: tabID,
                           tab: TabData(url: "https://source.test/file", title: title), referrer: nil)
    }

    func unchanged(_ path: String) throws {
        let contents = try String(contentsOfFile: path, encoding: .utf8)
        precondition(contents == "original bytes: \((path as NSString).lastPathComponent)",
                     "discarded inference preserves the original file bytes and location")
        precondition(moved.isEmpty && service.card == nil, "discarded inference publishes neither path nor card")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        precondition(files.count == 1,
                     "discarded inference creates no destination")
    }

    func renamed(_ id: UInt32 = 1, from path: String, to name: String) throws {
        let destination = folder.appendingPathComponent(name).path
        precondition(!FileManager.default.fileExists(atPath: path), "successful rename consumes the source")
        let contents = try String(contentsOfFile: destination, encoding: .utf8)
        precondition(contents == "original bytes: \((path as NSString).lastPathComponent)",
                     "successful rename preserves bytes")
        precondition(moved[id] == destination && service.card?.newPath == destination, "publication follows the actual destination")
    }

}

/// Suspends at the actual filesystem seam, without sleeps or fake move outcomes.
@MainActor
private final class MoveGate {
    let afterMove: Bool
    private var entered = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var resumeMove: CheckedContinuation<Void, Never>?

    init(afterMove: Bool) { self.afterMove = afterMove }

    func move(_ path: String, _ name: String, _ identity: TidyDownloadFiles.Identity?, _ eligible: @escaping @MainActor @Sendable () -> Bool) async -> TidyDownloadFiles.Move? {
        if !afterMove { await pause() }
        let result = await TidyDownloadFiles.shared.move(from: path, name: name, identity: identity, eligible: eligible)
        if afterMove { await pause() }
        return result
    }

    private func pause() async {
        await withCheckedContinuation { continuation in
            resumeMove = continuation
            entered = true
            waiter?.resume()
            waiter = nil
        }
    }

    func wait() async {
        if entered { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func release() { resumeMove?.resume(); resumeMove = nil }
}

@MainActor
@main
enum TidyDownloadsServiceTests {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-download-lifecycle-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        setenv("CRA_DATA_DIR", root.appendingPathComponent("profile").path, 1)
        setenv("CRA_TIDY_FAKE_MODEL", "off", 1)
        try downloadWatchdog(root)
        pausedBins()
        if CommandLine.arguments.contains("--watchdog") { return }
        try await replacementDuringEligibility(root)
        try await replacementDuringInference(root)
        try await destinationCallbackOwnership(root)
        try await extensionFoldersAreMade(root)
        try await engineAsksWithSaveAs(root)
        await savePanelGoesOnTheLittleWindow()
        try await replacementBeforeSnapshot(root)
        try await missingSnapshotCanRetry(root)
        try await replacementAtMove(root)
        try await replacementOfRenamedFile(root)
        try await replacementDuringUndo(root)
        try await replacementFailureAndRetry(root)
        try await sourceMovesBetweenWindows(root)
        try await hiddenHistoryMustNotMoveNewerRow(root)
        try await undoHiddenHistoryPathReuse(root)
        try await failedUndoKeepsCard(root)
        try await filesystemOutcomes(root)
        try await casingOnlyRename(root)
        try await cancellationAtMove(root)
        try await undoConsistency(root)
        try await undoInFlight(root)
        try await optOut(root)
        try await offThenOn(root)
        try await unavailable(root)
        try await availabilityRefresh(root)
        try await cancellation(root)
        try await ownerTeardown(root)
        try await missingOwner(root)
        try await obsoleteCompletion(root)
        try await independentDownloads(root)
        try await separateOwners(root)
        try await sourceRetirement(root)
        try await sourceTabCloses(root)
        try await rejectedAnswers(root)
        try await storeLifetime(root)
        stalledDownloadTimeLeft()
        quietRowKeepsAddress()
        print("Tidy Downloads lifecycle/filesystem/undo: 38 cases passed")
    }

    private static func downloadWatchdog(_ root: URL) throws {
        let clock = ManualScheduler(now: Date(timeIntervalSince1970: 1_800_000_000))
        let history = DownloadHistory(clock: clock)
        let file = root.appendingPathComponent("quiet.txt")
        try Data("hello".utf8).write(to: file)
        var finished: [UInt32] = []
        func watch() -> DownloadWatchdog {
            DownloadWatchdog(history: history) { row, ending, size in
                precondition(ending == .complete && size == 5 && row.url == "data:text/plain,hello")
                finished.append(row.id)
                history.removedByChrome(id: row.id, now: clock.now)
            }
        }
        let old = watch(), next = watch()
        func report(_ id: UInt32, to owner: DownloadWatchdog, paused: Bool) {
            history.report(id: id, name: "quiet.txt", path: file.path, received: 1, total: 5, percent: 20,
                           complete: false, cancelled: false, failed: false, paused: paused, url: "data:text/plain,hello", now: clock.now)
            owner.report(id, active: !paused)
        }
        report(1, to: old, paused: false)
        report(1, to: old, paused: true)
        clock.advance(by: 60)
        precondition(history.hasRunningDownloads && finished.isEmpty && clock.pendingCount == 0,
                     "a paused file must neither poll nor finish from disk")
        next.adopt([1], from: old)
        precondition(clock.pendingCount == 0, "adopting a paused download doesn't wake either window")
        report(1, to: next, paused: false)
        report(2, to: next, paused: true)
        clock.advance(by: 4)
        precondition(finished.isEmpty, "resume starts a fresh quiet interval")
        old.adopt([1], from: next)
        precondition(clock.pendingCount == 1, "only the new owner watches the running download")
        next.tearDown()
        next.adopt([1], from: old)
        report(3, to: next, paused: false)
        let partial = file.appendingPathExtension("crdownload")
        try Data().write(to: partial)
        clock.advance(by: 8)
        precondition(finished.isEmpty, "a partial file beside the destination prevents a false completion")
        try FileManager.default.removeItem(at: partial)
        clock.advance(by: 2)
        precondition(finished == [1] && clock.pendingCount == 0, "a late report cannot revive a torn-down window")
        report(4, to: old, paused: false)
        old.tearDown()
        precondition(clock.pendingCount == 0, "teardown stops the active watchdog immediately")
        var orphan: DownloadWatchdog? = watch()
        report(5, to: orphan!, paused: false)
        orphan = nil
        clock.advance(by: 60)
        precondition(finished == [1] && clock.pendingCount == 0, "the run loop must not keep an orphaned watchdog firing")
        print("Download watchdog: pause, resume, transfer and teardown passed")
    }

    private static func pausedBins() {
        let clock = ManualScheduler(now: Date(timeIntervalSince1970: 1_800_000_000))
        let history = DownloadHistory(clock: clock)
        var hidden = 0
        func pause(_ paused: Bool) {
            history.report(id: 1, name: "a", path: "", received: 1, total: 5, percent: 20,
                           complete: false, cancelled: false, failed: false, paused: paused, now: clock.now)
        }
        pause(true)
        let closed = UUID()
        history.whenBinCanHide(window: closed) { hidden += 1 }
        history.whenBinCanHide(window: UUID()) { hidden += 1 }
        history.whenBinCanHide(window: UUID()) { hidden += 1 }
        history.cancelBin(window: closed)
        clock.advance(by: 60)
        precondition(hidden == 0 && clock.pendingCount == 0, "paused downloads hold the bins without polling every window")
        pause(false)
        precondition(clock.pendingCount == 1, "all bins wait on the same check")
        clock.advance(by: 10)
        pause(true)
        precondition(clock.pendingCount == 0, "pausing again cancels the outstanding check")
        history.removedByChrome(id: 1, now: clock.now)
        clock.advance(by: 29)
        precondition(hidden == 0)
        clock.advance(by: 1)
        precondition(hidden == 2 && clock.pendingCount == 0, "only open windows hide their bins 30 seconds after removal")
        print("Download bin: pause, removal and shared expiry passed")
    }

    // promise: #1948
    /// A running row keeps the address Chromium reported, for the watchdog's ending of a download Chromium went quiet
    /// about: under an engine build's load that ending came first, with no address, so Tidy Downloads had none and the
    /// window logged "Download finished from a unknown: address" (download-finish-late-keeps-address.scenario).
    private static func quietRowKeepsAddress() {
        let history = DownloadHistory.shared
        let id: UInt32 = 0x1948
        func report(url: String) {
            history.report(id: id, name: "a.txt", path: "/tmp/a.txt", received: 5, total: 5, percent: 100,
                           complete: false, cancelled: false, failed: false, url: url)
        }
        report(url: "data:text/plain,hello")
        report(url: "")
        let row = history.live.first { $0.id == id }
        precondition(row?.url == "data:text/plain,hello", "a running row keeps its address: \(row?.url ?? "no row")")
        history.report(id: id, name: "a.txt", path: "/tmp/a.txt", received: 5, total: 5, percent: 100,
                       complete: true, cancelled: false, failed: false)
    }

    // promise: crash-download-stalled-time-left
    /// 0.1.60 crashed in the downloads tray: a download that stopped moving got a speed of 0 at each of Chromium's
    /// reports, the steadied speed shrank toward 0 without reaching it, and the row's time left outgrew a whole number
    /// of seconds. Minutes of reports later its line still reads, with no time left.
    private static func stalledDownloadTimeLeft() {
        let history = DownloadHistory.shared
        let id: UInt32 = 0xC0FFEE
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func report(_ received: Int64, after seconds: Double) {
            history.report(id: id, name: "big.iso", path: "", received: received, total: 1_000_000_000, percent: 0,
                           complete: false, cancelled: false, failed: false, now: start.addingTimeInterval(seconds))
        }
        report(1_000_000, after: 0)
        report(3_000_000, after: 1)
        func line() -> String {
            let row = history.live.first { $0.id == id }!.row
            return DownloadRow.subtitle(row, now: start)
        }
        precondition(line().hasPrefix("0.0/1.0 GB · "), "a moving download shows its time left: \(line())")
        for i in 0..<600 { report(3_000_000, after: 1.5 + Double(i) * 0.5) }
        precondition(line() == "0.0/1.0 GB", "a stalled download shows its sizes alone: \(line())")
        report(3_000_000, after: 400)
        history.report(id: id, name: "big.iso", path: "", received: 3_000_000, total: 1_000_000_000, percent: 0,
                       complete: true, cancelled: false, failed: false, now: start.addingTimeInterval(401))
    }

    private static func replacementDuringEligibility(_ root: URL) async throws {
        let folder = root.appendingPathComponent("eligibility-reentry")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("Renamed.pdf").path
        try Data("original download".utf8).write(to: URL(fileURLWithPath: source))
        let files = TidyDownloadFiles()
        let identity = await files.identity(at: source)!
        let eligibilityEntered = AsyncStream<Void>.makeStream()
        let preparationFinished = DispatchSemaphore(value: 0)
        let writer = Task.detached {
            var entered = eligibilityEntered.stream.makeAsyncIterator()
            _ = await entered.next()
            let prepared = await files.prepareDestination(source, replacing: false, removeExisting: { _ in
                preconditionFailure("CEF replaces after preparation, not in the preparation action")
            })
            precondition(prepared.ready && prepared.previous == identity)
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: source))
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data("replacement writer bytes".utf8))
            try handle.close()
            let replacementIdentity = await files.identity(at: source)
            precondition(replacementIdentity == identity, "an in-place replacement retains the original inode")
            preparationFinished.signal()
        }
        let moved = await files.move(from: source, name: "Original.pdf", identity: identity, eligible: {
            let admitted = true // The old MainActor decision was sampled before the reservation.
            eligibilityEntered.continuation.yield(())
            preparationFinished.wait()
            return admitted
        })
        try await writer.value
        let bytes = try? String(contentsOfFile: source, encoding: .utf8)
        precondition(moved == nil && bytes == "replacement writer bytes",
                     "a destination reservation must revoke an admitted move across the actor's eligibility suspension, even when replacement retains its inode and undo task is not cancelled")
    }

    private static func replacementDuringInference(_ root: URL) async throws {
        for completed in [false, true] {
            let f = try DownloadFixture(root), path = try f.file()
            f.capture("Original report")
            let task = f.finish(path: path)
            await f.model.waitForRequests()
            let original = DownloadHistory.shared.entries.last!
            // The supported WebKit Save/Replace path removes the previous destination
            // before starting the replacement. A replacement may not have finished yet.
            let retired = f.folder.appendingPathComponent("retired.pdf").path
            let ready = await f.service.prepareDestination(path, replacing: true, removeExisting: {
                try FileManager.default.moveItem(atPath: $0, toPath: retired)
            }).value
            precondition(ready)
            try Data("replacement download bytes".utf8).write(to: URL(fileURLWithPath: path))
            let replacementTask = completed ? f.finish(2, path: path) : nil
            if completed { await f.model.waitForRequests(2) }
            let replacement = completed ? DownloadHistory.shared.entries.last : nil
            f.model.complete(with: "Old Report.pdf")
            await task?.value
            let bytes = try? String(contentsOfFile: path, encoding: .utf8)
            precondition(bytes == "replacement download bytes", "an older inference must never rename a replacement download, including before its completion/history entry")
            precondition(f.moved.isEmpty && f.service.card == nil)
            precondition(DownloadHistory.shared.entries.contains(original))
            if let replacement { precondition(DownloadHistory.shared.entries.contains(replacement)) }
            if completed {
                f.model.complete(1, with: "Replacement Report.pdf")
                await replacementTask?.value
                let destination = f.folder.appendingPathComponent("Replacement Report.pdf").path
                let moved = try String(contentsOfFile: destination, encoding: .utf8)
                precondition(moved == "replacement download bytes" && f.service.card?.download == 2)
                precondition(f.service.card?.historyID == replacement?.id)
            }
        }
    }

    /// A titled panel that takes main, as a Little Window does (LittleWindow).
    private final class MainPanel: NSPanel {
        override var canBecomeMain: Bool { true }
    }

    // promise: #1459
    /// The save panel of a profile that asks where to save goes on a window of Cra's on the Space in front, a Little
    /// Window too: NSApp.orderedWindows leaves panels out, so with Cra in the background (a click in a Little Window
    /// doesn't bring it forward) the sheet went on the browser window, full screen on its own Space, and that Space came
    /// forward (#1459). A page's window is a child: the sheet goes on the window it belongs to. No window: a panel of
    /// its own.
    @MainActor private static func savePanelGoesOnTheLittleWindow() {
        _ = NSApplication.shared
        precondition(DownloadDestinations.sheetWindow() == nil, "no window of Cra's on screen: the panel opens on its own")
        let little = MainPanel(contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 300),
                               styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        little.isReleasedWhenClosed = false
        let page = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 260),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        page.isReleasedWhenClosed = false
        little.orderFront(nil)
        little.addChildWindow(page, ordered: .above)
        defer {
            little.removeChildWindow(page)
            page.orderOut(nil)
            little.orderOut(nil)
        }
        precondition(DownloadDestinations.sheetWindow() === little, "the Little Window, a panel, takes the save panel")
    }

    private static func destinationCallbackOwnership(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file(), old = f.finish(path: path)
        await f.model.waitForRequests()
        // The exact production boundary both save-panel handlers use releases the destination
        // only after retirement/barrier. Chromium performs its own approved replacement afterward.
        let chosen: URL? = await withCheckedContinuation { continuation in
            DownloadDestinations.prepare(URL(fileURLWithPath: path), replacing: false, service: f.service) { continuation.resume(returning: $0) }
        }
        precondition(chosen?.path == path)
        let retired = f.folder.appendingPathComponent("cef-retired.pdf").path
        try FileManager.default.moveItem(atPath: path, toPath: retired)
        try Data("CEF replacement writer".utf8).write(to: chosen!)
        f.model.complete(with: "Obsolete.pdf")
        await old?.value
        let bytes = try String(contentsOfFile: path, encoding: .utf8)
        precondition(bytes == "CEF replacement writer" && f.service.card == nil && f.moved.isEmpty)
        let cancelled: URL? = await withCheckedContinuation { continuation in
            DownloadDestinations.prepare(nil, replacing: true, service: f.service) { continuation.resume(returning: $0) }
        }
        precondition(cancelled == nil, "cancelling a destination must not release a writer")
    }

    /// GitHub #1982: an extension's chrome.downloads.download({ filename: "Pins/Board/01.jpg" }) is saved in those
    /// folders below the download folder, made for it, as in Chrome and Arc. A folder that can't be made (a file has its
    /// name) leaves the file in the download folder, as before.
    // promise: #1982
    private static func extensionFoldersAreMade(_ root: URL) async throws {
        let downloads = root.appendingPathComponent("extension-downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let saved = ProcessInfo.processInfo.environment["CRA_TEST_DOWNLOADS_DIR"]
        setenv("CRA_TEST_DOWNLOADS_DIR", downloads.path, 1)
        defer { if let saved { setenv("CRA_TEST_DOWNLOADS_DIR", saved, 1) } else { unsetenv("CRA_TEST_DOWNLOADS_DIR") } }
        func destination(_ name: String) async -> URL? {
            await withCheckedContinuation { continuation in
                DownloadDestinations.destination(profilePath: nil, suggestedName: name) { continuation.resume(returning: $0) }
            }
        }
        let pin = await destination("Pins/Board 2026/01.jpg")
        precondition(pin?.path == downloads.appendingPathComponent("Pins/Board 2026/01.jpg").path, "saved in the extension's folders (#1982): \(pin?.path ?? "nil")")
        var dir: ObjCBool = false
        precondition(FileManager.default.fileExists(atPath: downloads.appendingPathComponent("Pins/Board 2026").path, isDirectory: &dir) && dir.boolValue,
                     "and the folders are made (#1982)")
        try Data().write(to: downloads.appendingPathComponent("Blocked"))
        let blocked = await destination("Blocked/02.jpg")
        precondition(blocked?.path == downloads.appendingPathComponent("02.jpg").path, "a folder that can't be made leaves it in the download folder: \(blocked?.path ?? "nil")")
        let plain = await destination("report.pdf")
        precondition(plain?.path == downloads.appendingPathComponent("report.pdf").path, "a plain name is saved as before")
    }

    /// GitHub #2321: an engine that says which downloads asked a place for themselves (Save Image As…) gets the handler
    /// that takes it, instead of the one that doesn't; a download that didn't ask still goes to the download folder.
    private static func engineAsksWithSaveAs(_ root: URL) async throws {
        let downloads = root.appendingPathComponent("save-as-downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let saved = ProcessInfo.processInfo.environment["CRA_TEST_DOWNLOADS_DIR"]
        setenv("CRA_TEST_DOWNLOADS_DIR", downloads.path, 1)
        defer { if let saved { setenv("CRA_TEST_DOWNLOADS_DIR", saved, 1) } else { unsetenv("CRA_TEST_DOWNLOADS_DIR") } }
        let f = try DownloadFixture(root)
        CraEngineRuntime.destinationHandler = nil
        DownloadDestinations.install(store: f.store)
        precondition(CraEngineRuntime.destinationHandler == nil, "an engine with the Save As handler gets only that one (#2321)")
        guard let handler = CraEngineRuntime.saveAsDestinationHandler else { preconditionFailure("the Save As handler is installed (#2321)") }
        let path: String? = await withCheckedContinuation { continuation in
            handler(nil, "photo.jpg", false) { continuation.resume(returning: $0) }
        }
        precondition(path == downloads.appendingPathComponent("photo.jpg").path, "a download that didn't ask goes to the folder: \(path ?? "nil")")
    }

    private static func replacementBeforeSnapshot(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let old = f.finish(path: path)
        let retired = f.folder.appendingPathComponent("before-snapshot.pdf").path
        let preparation = f.service.prepareDestination(path, replacing: true, removeExisting: {
            try FileManager.default.moveItem(atPath: $0, toPath: retired)
        })
        let ready = await preparation.value
        precondition(ready)
        try Data("new writer".utf8).write(to: URL(fileURLWithPath: path))
        await old?.value
        precondition(f.model.requests.isEmpty && f.service.card == nil && f.moved.isEmpty,
                     "replacement before the first actor snapshot must retire the old request without asking about the new file")
        let bytes = try String(contentsOfFile: path, encoding: .utf8)
        precondition(bytes == "new writer")
    }

    private static func missingSnapshotCanRetry(_ root: URL) async throws {
        let f = try DownloadFixture(root)
        let path = f.folder.appendingPathComponent("missing.pdf").path
        let missing = f.finish(7, path: path)
        await missing?.value
        precondition(f.model.requests.isEmpty && f.service.card == nil, "a missing original resource starts no inference")
        _ = try f.file("missing.pdf")
        let retry = f.finish(7, path: path)
        precondition(retry != nil, "failed resource capture must retire its request and permit retry")
        await f.model.waitForRequests()
        f.model.complete(with: "Found Report.pdf")
        await retry?.value
        try f.renamed(7, from: path, to: "Found Report.pdf")
    }

    private static func replacementAtMove(_ root: URL) async throws {
        for movedFirst in [false, true] {
            let gate = MoveGate(afterMove: movedFirst)
            let f = try DownloadFixture(root, moveFile: { await gate.move($0, $1, $2, $3) })
            let path = try f.file(), old = f.finish(path: path)
            let original = DownloadHistory.shared.entries.last!
            await f.model.waitForRequests()
            f.model.complete(with: "Earlier Report.pdf")
            await gate.wait()
            let retired = f.folder.appendingPathComponent("before-writer.pdf").path
            let ready = await f.service.prepareDestination(path, replacing: true, removeExisting: {
                try FileManager.default.moveItem(atPath: $0, toPath: retired)
            }).value
            precondition(ready)
            try Data("new writer".utf8).write(to: URL(fileURLWithPath: path))
            let replacement = DownloadHistory.shared.add(path: path)
            gate.release()
            await old?.value
            let bytes = try String(contentsOfFile: path, encoding: .utf8)
            precondition(bytes == "new writer" && f.service.card == nil && DownloadHistory.shared.entries.contains(replacement))
            let expected = movedFirst ? f.folder.appendingPathComponent("Earlier Report.pdf").path : path
            precondition(DownloadHistory.shared.entries.contains(where: { $0.id == original.id && $0.path == expected }),
                         "a completed earlier physical move reconciles only its own history; a queued obsolete move never consumes the new writer")
            if movedFirst {
                let earlier = try String(contentsOfFile: expected, encoding: .utf8)
                precondition(earlier == "original bytes: report_123.pdf")
            } else { precondition(f.moved.isEmpty) }
        }
    }

    private static func replacementOfRenamedFile(_ root: URL) async throws {
        let gate = MoveGate(afterMove: true)
        let f = try DownloadFixture(root, moveFile: { await gate.move($0, $1, $2, $3) })
        let path = try f.file(), old = f.finish(path: path)
        await f.model.waitForRequests()
        f.model.complete(with: "Earlier Report.pdf")
        await gate.wait()
        let renamed = f.folder.appendingPathComponent("Earlier Report.pdf").path
        let retired = f.folder.appendingPathComponent("retired-renamed.pdf").path
        let ready = await f.service.prepareDestination(renamed, replacing: true, removeExisting: {
            try FileManager.default.moveItem(atPath: $0, toPath: retired)
        }).value
        precondition(ready)
        try Data("new writer at renamed destination".utf8).write(to: URL(fileURLWithPath: renamed))
        gate.release()
        await old?.value
        let bytes = try String(contentsOfFile: renamed, encoding: .utf8)
        precondition(bytes == "new writer at renamed destination" && f.service.card == nil,
                     "reserving the actual moved resource must retire its pending card even before the old move publishes its new path")
        // Even without a reservation callback, a resource mismatch must not authorize an undo.
        let identity = await TidyDownloadFiles.shared.identity(at: renamed)!
        let retiredAgain = f.folder.appendingPathComponent("retired-again.pdf").path
        try FileManager.default.moveItem(atPath: renamed, toPath: retiredAgain)
        try Data("different resource".utf8).write(to: URL(fileURLWithPath: renamed))
        let move = await TidyDownloadFiles.shared.move(from: renamed, name: "Wrong.pdf", identity: identity, eligible: { true })
        precondition(move == nil && FileManager.default.fileExists(atPath: renamed), "a stored identity never authorizes another file at the same path")
    }

    private static func replacementDuringUndo(_ root: URL) async throws {
        for movedFirst in [false, true] {
            let gate = MoveGate(afterMove: movedFirst)
            let f = try DownloadFixture(root, moveFile: { path, name, identity, eligible in
                if name == "report_123.pdf" { return await gate.move(path, name, identity, eligible) }
                return await TidyDownloadFiles.shared.move(from: path, name: name, identity: identity, eligible: eligible)
            })
            let path = try f.file(), old = f.finish(path: path)
            await f.model.waitForRequests()
            f.model.complete(with: "Earlier Report.pdf")
            await old?.value
            let card = f.service.card!
            let undo = Task { await f.service.revert(card) { _, _ in } }
            await gate.wait()
            let replacementPath = movedFirst ? path : card.newPath
            let retired = f.folder.appendingPathComponent("retired-undo.pdf").path
            let ready = await f.service.prepareDestination(replacementPath, replacing: true, removeExisting: {
                try FileManager.default.moveItem(atPath: $0, toPath: retired)
            }).value
            precondition(ready)
            try Data("new writer during undo".utf8).write(to: URL(fileURLWithPath: replacementPath))
            let replacement = DownloadHistory.shared.add(path: replacementPath)
            gate.release()
            let restored = await undo.value
            let bytes = try String(contentsOfFile: replacementPath, encoding: .utf8)
            precondition(restored == movedFirst && bytes == "new writer during undo" && f.service.card == nil)
            precondition(DownloadHistory.shared.entries.contains(replacement), "undo reconciliation cannot rewrite the new writer's history")
        }
    }

    private static func replacementFailureAndRetry(_ root: URL) async throws {
        enum Refused: Error { case replacement }
        let f = try DownloadFixture(root), path = try f.file(), old = f.finish(path: path)
        await f.model.waitForRequests()
        let failed = await f.service.prepareDestination(path, replacing: true, removeExisting: { _ in throw Refused.replacement }).value
        precondition(!failed, "failed replacement must not release a destination to the new writer")
        f.model.complete(with: "Obsolete.pdf")
        await old?.value
        try f.unchanged(path)
        let retired = f.folder.appendingPathComponent("retry-retired.pdf").path
        let ready = await f.service.prepareDestination(path, replacing: true, removeExisting: {
            try FileManager.default.moveItem(atPath: $0, toPath: retired)
        }).value
        precondition(ready)
        try Data("retry writer".utf8).write(to: URL(fileURLWithPath: path))
        let current = f.finish(2, path: path)
        await f.model.waitForRequests(2)
        f.model.complete(1, with: "Retry.pdf")
        await current?.value
        let bytes = try String(contentsOfFile: f.folder.appendingPathComponent("Retry.pdf").path, encoding: .utf8)
        precondition(bytes == "retry writer" && f.service.card?.download == 2)
    }

    private static func sourceMovesBetweenWindows(_ root: URL) async throws {
        for progressFirst in [false, true] {
            let f = try DownloadFixture(root), path = try f.file()
            let oldWindow = f.store.activeWindowID
            let newWindow = f.store.addWindow(spaceID: f.store.focusedSpaceID, frame: nil).id
            f.capture("Original initiating page", window: oldWindow)
            f.service.noteSource(2, window: oldWindow, tabID: UUID(), tab: TabData(url: "https://other.test", title: "Other tab"), referrer: nil)
            let transferred = f.service.transferSources(tab: f.tabID, from: oldWindow, to: newWindow)
            precondition(transferred == [1] && f.service.transferSources(tab: f.tabID, from: oldWindow, to: newWindow).isEmpty,
                         "adoption transfers only this tab and retires every old owner key")
            f.service.cancel(window: oldWindow)
            if progressFirst {
                f.service.noteSource(1, window: newWindow, tabID: f.tabID,
                                     tab: TabData(url: "https://later.test", title: "Later navigation must not be recaptured"), referrer: nil)
            }
            let task = f.finish(path: path, window: newWindow)
            await f.model.waitForRequests()
            precondition(f.model.requests[0].sourceTitle == "Original initiating page" && f.model.requests[0].sourceDomain == "source.test",
                         "runtime adoption must preserve the initiating page snapshot for the new owner")
            f.service.cancel(window: oldWindow)
            f.model.complete(with: "Initiating Page.pdf")
            await task?.value
            try f.renamed(from: path, to: "Initiating Page.pdf")
            precondition(f.service.card?.window == newWindow, "old-owner teardown cannot cancel or misroute the new owner's rename")
            // Completion consumed the transferred source. Reusing the old owner's ID cannot
            // revive it; cancellation in the new owner retires a newly transferred source too.
            let otherPath = try f.file("other.pdf")
            let next = f.finish(path: otherPath, window: oldWindow)
            await f.model.waitForRequests(2)
            precondition(f.model.requests[1].sourceTitle.isEmpty)
            f.model.complete(1, with: nil)
            await next?.value
            f.capture("Cancelled transfer", id: 3, window: oldWindow)
            precondition(f.service.transferSources(tab: f.tabID, from: oldWindow, to: newWindow) == [3])
            f.service.cancel(window: newWindow)
            let cancelled = f.finish(3, path: otherPath, window: newWindow)
            await f.model.waitForRequests(3)
            precondition(f.model.requests[2].sourceTitle.isEmpty)
            f.model.complete(2, with: nil)
            await cancelled?.value
        }
    }

    private static func hiddenHistoryMustNotMoveNewerRow(_ root: URL) async throws {
        let gate = MoveGate(afterMove: true)
        let f = try DownloadFixture(root, moveFile: { await gate.move($0, $1, $2, $3) }), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        let original = DownloadHistory.shared.entries.last!
        DownloadHistory.shared.hide(.finished(original))
        f.model.complete(with: "Annual Report.pdf")
        await gate.wait()
        try Data("new download bytes".utf8).write(to: URL(fileURLWithPath: path))
        let newer = DownloadHistory.shared.add(path: path)
        gate.release()
        await task?.value
        let actual = DownloadHistory.shared.entries.first(where: { $0.id == newer.id })!
        precondition(actual.path == path,
                     "a completed move without its history row must not rename a newer row at the reused source path")
        let newerBytes = try String(contentsOfFile: path, encoding: .utf8)
        precondition(newerBytes == "new download bytes")
        let destination = f.folder.appendingPathComponent("Annual Report.pdf").path
        let movedBytes = try String(contentsOfFile: destination, encoding: .utf8)
        precondition(movedBytes == "original bytes: report_123.pdf" && f.moved[1] == destination,
                     "a completed move still reconciles its actual destination without a history row")
        let card = f.service.card!
        let undo = await f.service.revert(card) { _, _ in preconditionFailure("absent history cannot authorize undo") }
        precondition(!undo && f.service.card == card && FileManager.default.fileExists(atPath: destination))
    }

    private static func failedUndoKeepsCard(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        let card = f.service.card!
        try FileManager.default.removeItem(atPath: card.newPath)
        let success = await f.service.revert(card) { _, _ in preconditionFailure("failed undo cannot publish") }
        precondition(!success && f.service.card == card, "failed undo must preserve the current rename card")
    }

    private static func filesystemOutcomes(_ root: URL) async throws {
        let f = try DownloadFixture(root)
        let a = try f.file("first.pdf"), b = try f.file("second.pdf")
        let occupied = try f.file("Report.pdf")
        async let first = TidyDownloadFiles.shared.move(from: a, name: "Report.pdf", eligible: { true })
        async let second = TidyDownloadFiles.shared.move(from: b, name: "Report.pdf", eligible: { true })
        let results = await [first, second].compactMap { $0 }
        precondition(Set(results.map { ($0.to as NSString).lastPathComponent }) == ["Report (1).pdf", "Report (2).pdf"], "serial concurrent moves choose distinct actual destinations")
        for result in results {
            let bytes = try String(contentsOfFile: result.to, encoding: .utf8)
            precondition(bytes == "original bytes: \((result.from as NSString).lastPathComponent)")
            precondition(!FileManager.default.fileExists(atPath: result.from))
        }
        let collisionBytes = try String(contentsOfFile: occupied, encoding: .utf8)
        precondition(collisionBytes == "original bytes: Report.pdf", "colliding file is untouched")
        let missing = await TidyDownloadFiles.shared.move(from: a, name: "Missing.pdf", eligible: { true })
        precondition(missing == nil)
        let source = try f.file("source.pdf")
        let failed = await TidyDownloadFiles.shared.move(from: source, name: "nonexistent/Report.pdf", eligible: { true })
        precondition(failed == nil && FileManager.default.fileExists(atPath: source), "move error preserves source")
        for index in 0...100 { _ = try f.file(index == 0 ? "Full.pdf" : "Full (\(index)).pdf") }
        let full = await TidyDownloadFiles.shared.move(from: source, name: "Full.pdf", eligible: { true })
        precondition(full == nil && FileManager.default.fileExists(atPath: source), "101 occupied candidates return no move")
        try FileManager.default.removeItem(atPath: f.folder.appendingPathComponent("Full (100).pdf").path)
        let last = await TidyDownloadFiles.shared.move(from: source, name: "Full.pdf", eligible: { true })
        precondition(last?.to == f.folder.appendingPathComponent("Full (100).pdf").path)
    }

    private static func casingOnlyRename(_ root: URL) async throws {
        // (a) Forward casing-only rename through TidyDownloadsService + real TidyDownloadFiles.shared.move.
        let f = try DownloadFixture(root), path = try f.file("REPORT.pdf")
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        let entry = DownloadHistory.shared.entries.last!
        f.model.complete(with: "Report.pdf")
        await task?.value
        let renamed = f.folder.appendingPathComponent("Report.pdf").path
        let afterForward = try FileManager.default.contentsOfDirectory(atPath: f.folder.path)
        precondition(afterForward == ["Report.pdf"], "casing-only rename updates on-disk filename casing without adding a suffix: \(afterForward)")
        precondition(f.moved[1] == renamed && f.service.card?.newPath == renamed, "service publishes the casing-renamed path")
        precondition(DownloadHistory.shared.entries.contains(where: { $0.id == entry.id && $0.path == renamed }), "history records the casing-renamed path")
        let forwardBytes = try String(contentsOfFile: renamed, encoding: .utf8)
        precondition(forwardBytes == "original bytes: REPORT.pdf", "casing-only rename preserves bytes")

        // (b) Undo back to the original casing.
        let card = f.service.card!
        var published: (String, String)?
        let undone = await f.service.revert(card) { published = ($0, $1) }
        let afterUndo = try FileManager.default.contentsOfDirectory(atPath: f.folder.path)
        precondition(undone && published?.0 == renamed && published?.1 == path && f.service.card == nil, "undo restores the original path and dismisses the card")
        precondition(afterUndo == ["REPORT.pdf"], "undo restores on-disk filename casing without adding a suffix: \(afterUndo)")
        precondition(DownloadHistory.shared.entries.contains(where: { $0.id == entry.id && $0.path == path }), "history records the reverted path")
        let undoBytes = try String(contentsOfFile: path, encoding: .utf8)
        precondition(undoBytes == "original bytes: REPORT.pdf", "undo preserves bytes")

        // (c) Sibling collisions stay protected: a hardlink sharing the source inode under a
        // different name, and a distinct file with the requested name.
        let hardlink = f.folder.appendingPathComponent("Other.pdf").path
        try FileManager.default.linkItem(atPath: path, toPath: hardlink)
        let hardlinkMove = await TidyDownloadFiles.shared.move(from: path, name: "Other.pdf", eligible: { true })
        let hardlinkDest = f.folder.appendingPathComponent("Other (1).pdf").path
        precondition(hardlinkMove?.to == hardlinkDest, "a differently named hardlink to the same inode is still treated as occupied: \(hardlinkMove?.to ?? "nil")")
        let hardlinkBytes = try String(contentsOfFile: hardlink, encoding: .utf8)
        let movedHardlinkBytes = try String(contentsOfFile: hardlinkDest, encoding: .utf8)
        precondition(hardlinkBytes == "original bytes: REPORT.pdf", "hardlink target stays intact")
        precondition(movedHardlinkBytes == "original bytes: REPORT.pdf", "moved file preserves bytes")

        let distinctFolder = try DownloadFixture(root)
        let distinctSource = try distinctFolder.file("DRAFT.pdf")
        let existingTarget = try distinctFolder.file("Final.pdf")
        let distinctMove = await TidyDownloadFiles.shared.move(from: distinctSource, name: "Final.pdf", eligible: { true })
        let distinctDest = distinctFolder.folder.appendingPathComponent("Final (1).pdf").path
        precondition(distinctMove?.to == distinctDest, "a distinct existing file with the target name still forces a numbered suffix: \(distinctMove?.to ?? "nil")")
        let existingBytes = try String(contentsOfFile: existingTarget, encoding: .utf8)
        let distinctBytes = try String(contentsOfFile: distinctDest, encoding: .utf8)
        precondition(existingBytes == "original bytes: Final.pdf", "existing distinct file stays untouched")
        precondition(distinctBytes == "original bytes: DRAFT.pdf", "moved file preserves bytes")

        // Case-folding parity with APFS (e.g. ß vs SS, where lowercased() disagrees).
        let deFolder = try DownloadFixture(root)
        let deSource = try deFolder.file("Stra\u{00DF}e.pdf")
        let deMove = await TidyDownloadFiles.shared.move(from: deSource, name: "STRASSE.pdf", eligible: { true })
        let deAfter = try FileManager.default.contentsOfDirectory(atPath: deFolder.folder.path)
        precondition(deMove?.to == deFolder.folder.appendingPathComponent("STRASSE.pdf").path && deAfter == ["STRASSE.pdf"],
                     "case-folding rename matches APFS without adding a suffix: \(deAfter)")

        // When Report.pdf is occupied and Report (1).pdf gets proposal "Report.pdf", unique picks
        // the source's own name; move must return nil so no bogus rename card is published.
        let noopFolder = try DownloadFixture(root)
        let occupiedReport = try noopFolder.file("Report.pdf")
        let numberedSource = try noopFolder.file("Report (1).pdf")
        let noopTask = noopFolder.finish(path: numberedSource)
        await noopFolder.model.waitForRequests()
        let noopEntry = DownloadHistory.shared.entries.last!
        noopFolder.model.complete(with: "Report.pdf")
        await noopTask?.value
        let noopContents = Set(try FileManager.default.contentsOfDirectory(atPath: noopFolder.folder.path))
        let occupiedBytes = try String(contentsOfFile: occupiedReport, encoding: .utf8)
        let numberedBytes = try String(contentsOfFile: numberedSource, encoding: .utf8)
        precondition(noopContents == ["Report.pdf", "Report (1).pdf"] && noopFolder.moved.isEmpty && noopFolder.service.card == nil,
                     "proposal resolving back to the source's exact name must not move or show a card: \(noopContents)")
        precondition(DownloadHistory.shared.entries.contains(where: { $0.id == noopEntry.id && $0.path == numberedSource }),
                     "history keeps the unchanged source path")
        precondition(occupiedBytes == "original bytes: Report.pdf" && numberedBytes == "original bytes: Report (1).pdf",
                     "both files stay untouched")
    }

    private static func cancellationAtMove(_ root: URL) async throws {
        for afterMove in [false, true] {
            let gate = MoveGate(afterMove: afterMove)
            let f = try DownloadFixture(root, moveFile: { await gate.move($0, $1, $2, $3) }), path = try f.file()
            let task = f.finish(path: path)
            await f.model.waitForRequests()
            f.model.complete(with: "Annual Report.pdf")
            await gate.wait()
            // Synchronous preference invalidation cancels even when disk work is queued/running.
            f.store.settings.tidyDownloads = false
            gate.release()
            await task?.value
            if afterMove {
                let destination = f.folder.appendingPathComponent("Annual Report.pdf").path
                precondition(!FileManager.default.fileExists(atPath: path) && FileManager.default.fileExists(atPath: destination))
                precondition(DownloadHistory.shared.entries.last?.path == destination && f.moved[1] == destination,
                             "cancellation after physical move must still reconcile real history and recent publication")
                precondition(f.service.card == nil, "cancelled move suppresses stale card only")
            } else {
                try f.unchanged(path)
                precondition(DownloadHistory.shared.entries.last?.path == path)
            }
        }
    }

    private static func undoConsistency(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let unrelated = DownloadHistory.shared.add(path: try f.file("unrelated.pdf"))
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        let card = f.service.card!
        let history = DownloadHistory.shared.entries.last!
        let duplicate = DownloadHistory.shared.add(path: card.newPath)
        _ = try f.file() // The original path was reused: undo must choose the next Arc candidate.
        var published: (String, String)?
        let success = await f.service.revert(card) { published = ($0, $1) }
        let back = f.folder.appendingPathComponent("report_123 (1).pdf").path
        precondition(success && published?.0 == card.newPath && published?.1 == back && f.service.card == nil)
        let restored = try String(contentsOfFile: back, encoding: .utf8)
        precondition(restored == "original bytes: report_123.pdf")
        precondition(DownloadHistory.shared.entries.contains(where: { $0.id == history.id && $0.path == back }))
        precondition(DownloadHistory.shared.entries.contains(duplicate), "undo updates its recorded history ID, not a newer row at the same path")
        precondition(DownloadHistory.shared.entries.contains(unrelated), "undo preserves unrelated real history entries")
        let repeated = await f.service.revert(card) { _, _ in preconditionFailure("repeated undo cannot publish") }
        precondition(!repeated && FileManager.default.fileExists(atPath: path))
        let next = f.finish(2, path: try f.file("other.pdf"))
        await f.model.waitForRequests(2)
        f.model.complete(1, with: "Other Report.pdf")
        await next?.value
        let current = f.service.card!
        let stale = await f.service.revert(card) { _, _ in preconditionFailure("stale undo cannot publish") }
        precondition(!stale && f.service.card == current)
        DownloadHistory.shared.move(from: current.newPath, to: "different-recorded-path")
        let mismatched = await f.service.revert(current) { _, _ in preconditionFailure("mismatched history cannot publish") }
        precondition(!mismatched && f.service.card == current && FileManager.default.fileExists(atPath: current.newPath))
    }

    private static func undoInFlight(_ root: URL) async throws {
        let gate = MoveGate(afterMove: true)
        let f = try DownloadFixture(root, moveFile: { path, name, identity, eligible in
            if name == "report_123.pdf" { return await gate.move(path, name, identity, eligible) }
            return await TidyDownloadFiles.shared.move(from: path, name: name, identity: identity, eligible: eligible)
        })
        let path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        let card = f.service.card!
        let undo = Task { await f.service.revert(card) { _, back in
            precondition(back == path)
        } }
        await gate.wait()
        let repeated = await f.service.revert(card) { _, _ in preconditionFailure("parallel undo cannot publish") }
        precondition(!repeated)
        let nextPath = try f.file("another.pdf")
        let next = f.finish(2, path: nextPath)
        await f.model.waitForRequests(2)
        f.model.complete(1, with: "Newer Report.pdf")
        await next?.value
        let newer = f.service.card!
        undo.cancel()
        gate.release()
        let success = await undo.value
        precondition(success && f.service.card == newer
                     && DownloadHistory.shared.entries.contains(where: { $0.id == card.historyID && $0.path == path }),
                     "completed undo reconciles despite cancellation and preserves a newer card")
    }

    private static func undoHiddenHistoryPathReuse(_ root: URL) async throws {
        let gate = MoveGate(afterMove: true)
        let f = try DownloadFixture(root, moveFile: { path, name, identity, eligible in
            if name == "report_123.pdf" { return await gate.move(path, name, identity, eligible) }
            return await TidyDownloadFiles.shared.move(from: path, name: name, identity: identity, eligible: eligible)
        })
        let path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        let card = f.service.card!
        var published: String?
        let undo = Task { await f.service.revert(card) { _, back in published = back } }
        await gate.wait()
        let original = DownloadHistory.shared.entries.first(where: { $0.id == card.historyID })!
        DownloadHistory.shared.hide(.finished(original))
        try Data("new download bytes".utf8).write(to: URL(fileURLWithPath: card.newPath))
        let newer = DownloadHistory.shared.add(path: card.newPath)
        gate.release()
        let success = await undo.value
        precondition(success && published == path && f.service.card == nil,
                     "a completed undo still reconciles its actual destination after its history is hidden")
        precondition(DownloadHistory.shared.entries.contains(newer), "completed undo must preserve newer history at the reused source path")
        let newerBytes = try String(contentsOfFile: card.newPath, encoding: .utf8)
        let restoredBytes = try String(contentsOfFile: path, encoding: .utf8)
        precondition(newerBytes == "new download bytes" && restoredBytes == "original bytes: report_123.pdf")
    }

    private static func optOut(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        precondition(task != nil)
        await f.model.waitForRequests()
        f.store.settings.tidyDownloads = false
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        try f.unchanged(path)
    }

    private static func offThenOn(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        // Observation delivery coalesces these; the production store callback must be synchronous.
        f.store.settings.tidyDownloads = false
        f.store.settings.tidyDownloads = true
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        try f.unchanged(path)
    }

    private static func unavailable(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        f.available = false // No refresh notification: completion still must re-read availability.
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        try f.unchanged(path)
    }

    private static func availabilityRefresh(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        let service = f.service
        TidyTabsService.shared.downloadsUnavailable = { [weak service] in service?.cancelAll() }
        // Real refresh reads the process's fixed unavailable model state. Even if the state was
        // already cached as off, refresh must invalidate before a later available response.
        TidyTabsService.shared.refresh()
        TidyTabsService.shared.downloadsUnavailable = {}
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        try f.unchanged(path)
    }

    private static func cancellation(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        task?.cancel()
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        try f.unchanged(path)
    }

    private static func ownerTeardown(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        f.service.cancel(window: f.store.activeWindowID)
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        try f.unchanged(path)
    }

    private static func missingOwner(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        f.ownerPresent = false
        f.model.complete(with: "Annual Report.pdf")
        await task?.value
        try f.unchanged(path)
        // Store window ownership is independent of the weak controller eligibility callback.
        f.ownerPresent = true
        let other = f.store.addWindow(spaceID: f.store.focusedSpaceID, frame: nil).id
        let removed = f.finish(2, path: path, window: other)
        await f.model.waitForRequests(2)
        f.store.removeWindow(other)
        f.model.complete(1, with: "Annual Report.pdf")
        await removed?.value
        try f.unchanged(path)
    }

    private static func obsoleteCompletion(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        f.capture("Old source")
        let old = f.finish(path: path)
        await f.model.waitForRequests()
        f.service.cancel(1, window: f.store.activeWindowID)
        f.capture("New source")
        let current = f.finish(path: path)
        await f.model.waitForRequests(2)
        f.model.complete(with: "Obsolete.pdf")
        await old?.value
        precondition(f.finish(path: path) == nil, "old cleanup cannot remove the newer in-flight duplicate guard")
        precondition(f.model.requests[1].sourceTitle == "New source", "old source retires with its request")
        f.model.complete(1, with: "Current.pdf")
        await current?.value
        precondition(f.model.requests.count == 2, "duplicate finish starts no extra inference")
        try f.renamed(from: path, to: "Current.pdf")
    }

    private static func independentDownloads(_ root: URL) async throws {
        let f = try DownloadFixture(root), a = try f.file("a_123.pdf"), b = try f.file("b_123.pdf")
        let first = f.finish(1, path: a)
        await f.model.waitForRequests()
        let second = f.finish(2, path: b)
        await f.model.waitForRequests(2)
        f.model.complete(1, with: "Beta.pdf")
        await second?.value
        try f.renamed(2, from: b, to: "Beta.pdf")
        f.model.complete(with: "Alpha.pdf")
        await first?.value
        try f.renamed(1, from: a, to: "Alpha.pdf")
    }

    private static func separateOwners(_ root: URL) async throws {
        let f = try DownloadFixture(root), a = try f.file("a_123.pdf"), b = try f.file("b_123.pdf")
        let other = f.store.addWindow(spaceID: f.store.focusedSpaceID, frame: nil).id
        f.capture("Owner one")
        f.capture("Owner two", window: other)
        let first = f.finish(path: a)
        await f.model.waitForRequests()
        let second = f.finish(path: b, window: other)
        await f.model.waitForRequests(2)
        precondition(f.model.requests.map(\.sourceTitle) == ["Owner one", "Owner two"], "same numeric ID has owner-specific context")
        f.service.cancel(window: f.store.activeWindowID)
        f.model.complete(with: "Discarded.pdf")
        await first?.value
        precondition(FileManager.default.fileExists(atPath: a))
        f.model.complete(1, with: "Other Owner.pdf")
        await second?.value
        try f.renamed(from: b, to: "Other Owner.pdf")
    }

    private static func sourceRetirement(_ root: URL) async throws {
        for disabled in [true, false] {
            let f = try DownloadFixture(root), path = try f.file()
            f.capture("Retired source")
            if disabled { f.store.settings.tidyDownloads = false } else { f.available = false }
            precondition(f.finish(path: path) == nil, "ineligible terminal completion starts no request")
            f.store.settings.tidyDownloads = true
            f.available = true
            let task = f.finish(path: path)
            await f.model.waitForRequests()
            precondition(f.model.requests[0].sourceTitle.isEmpty, "disabled/unavailable completion retires source context")
            f.model.complete(with: nil)
            await task?.value
            try f.unchanged(path)
        }
        for closeWindow in [false, true] {
            let f = try DownloadFixture(root), path = try f.file()
            f.capture("Retired source")
            if closeWindow { f.service.cancel(window: f.store.activeWindowID) }
            else { f.service.cancel(1, window: f.store.activeWindowID) } // Cancel and interruption share this path.
            let task = f.finish(path: path)
            await f.model.waitForRequests()
            precondition(f.model.requests[0].sourceTitle.isEmpty, "cancel/interruption/owner teardown retires source context")
            f.model.complete(with: nil)
            await task?.value
            try f.unchanged(path)
        }
        let f = try DownloadFixture(root), path = try f.file()
        f.capture("Empty-path source")
        precondition(f.finish(path: "") == nil)
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        precondition(f.model.requests[0].sourceTitle.isEmpty, "empty-path completion retires source context")
        f.model.complete(with: nil)
        await task?.value
        try f.unchanged(path)
    }

    private static func sourceTabCloses(_ root: URL) async throws {
        let f = try DownloadFixture(root), path = try f.file()
        let tab = f.store.createTab(url: "https://source.test", title: "Captured page")
        f.service.noteSource(1, window: f.store.activeWindowID, tabID: tab.id, tab: tab.tab!, referrer: nil)
        f.store.archiveTab(tab.id, reason: .manual)
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        precondition(f.model.requests[0].sourceTitle == "Captured page")
        f.model.complete(with: "Captured.pdf")
        await task?.value
        try f.renamed(from: path, to: "Captured.pdf")
    }

    private static func rejectedAnswers(_ root: URL) async throws {
        let answers: [String?] = [nil, ".pdf", "report_123.pdf"]
        for answer in answers {
            let f = try DownloadFixture(root), path = try f.file()
            let task = f.finish(path: path)
            await f.model.waitForRequests()
            f.model.complete(with: answer)
            await task?.value
            try f.unchanged(path)
            // A retired inference has no global lifetime numeric-ID tombstone.
            let next = f.finish(path: path)
            precondition(next != nil)
            await f.model.waitForRequests(2)
            f.model.complete(1, with: nil)
            await next?.value
        }
        let f = try DownloadFixture(root), path = try f.file()
        let task = f.finish(path: path)
        await f.model.waitForRequests()
        try FileManager.default.removeItem(atPath: path)
        f.model.complete(with: "Missing.pdf")
        await task?.value
        precondition(f.moved.isEmpty && f.service.card == nil && !FileManager.default.fileExists(atPath: f.folder.appendingPathComponent("Missing.pdf").path))
    }

    private static func storeLifetime(_ root: URL) async throws {
        let model = SuspendedDownloadsModel()
        let service = TidyDownloadsService(modelAvailable: { true }, generate: model.answer)
        var store: SidebarStore? = SidebarStore(clock: ManualScheduler())
        store!.settings.tidyDownloads = true
        let storeIsReleased = { [weak store] in store == nil }
        let path = root.appendingPathComponent("lifetime_123.pdf").path
        try Data("unchanged".utf8).write(to: URL(fileURLWithPath: path))
        let task = service.finished(1, path: path, downloadURL: "https://example.test", window: store!.activeWindowID,
                                    store: store!, ownerEligible: { true }) { _ in preconditionFailure("released store cannot publish") }
        await model.waitForRequests()
        store = nil
        precondition(storeIsReleased(), "suspended inference must not retain the production store")
        model.complete(with: "Should Not Move.pdf")
        await task?.value
        let contents = try String(contentsOfFile: path, encoding: .utf8)
        precondition(contents == "unchanged" && service.card == nil)
    }
}
