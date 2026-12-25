import CraEngine
import Darwin
import Foundation

/// Private, bounded file transfers. Upload copies stay alive while Chromium's File objects
/// can read them; completed downloads are explicit exports and remain after disconnect.
@MainActor
final class MCPTransfers {
    private var uploads: [URL: Int64] = [:]
    private var uploadBytes: Int64 = 0
    private var staging: [UUID: Task<Staged, Error>] = [:]
    /// Writes every upload copy out, as for a file on another disk (`cra://debug?mcpUploadsWrite=1`, for tests).
    static var writesUploads = false
    private var closed = false
    private var helperExpired = false
    private var downloads: [UUID: Download] = [:]
    private weak var lastDownload: Download?
    /// The download page_download started last, for page_wait event=download.
    var latest: (result: [String: Any], running: Bool)? { lastDownload.map { (result(for: $0), $0.state == "in_progress") } }
    private weak var browser: CraBrowser?
    private var ownedDownloadBrowser: CraBrowser?
    private var downloadBrowser: CraBrowser? { ownedDownloadBrowser ?? browser }
    /// Schedules the 60-second download timeout and returns a cancel handle; tests substitute a manual queue.
    var scheduleTimeout: (@MainActor @escaping () -> Void) -> (() -> Void) = { action in
        let task = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(MCPDownloadLimits.timeoutSeconds))
                guard !Task.isCancelled else { return }
                action()
            } catch {}
        }
        return { task.cancel() }
    }
    var hasDownloadBrowser: Bool {
        if ownedDownloadBrowser != nil && helperExpired { return false }
        return downloadBrowser?.isAgent == true && downloadBrowser?.isClosed == false
    }
    init(_ browser: CraBrowser, downloadBrowser: CraBrowser? = nil) {
        self.browser = browser
        self.ownedDownloadBrowser = downloadBrowser
    }

    func attachDownloadBrowser(_ helper: CraBrowser) {
        if let previous = ownedDownloadBrowser, previous !== helper {
            for download in downloads.values where download.browser === previous {
                download.stopTimeout()
            }
            previous.close()
            helperExpired = false
        } else if ownedDownloadBrowser == nil {
            helperExpired = false
        }
        ownedDownloadBrowser = helper
    }

    func close() {
        closed = true
        for copying in staging.values { copying.cancel() }
        downloadBrowser?.cancelAgentDownload()
        for download in downloads.values { download.cancel(); download.stopTimeout() }
        ownedDownloadBrowser?.close()
        ownedDownloadBrowser = nil
        helperExpired = false
        for folder in uploads.keys { try? FileManager.default.removeItem(at: folder) }
        uploads.removeAll(); uploadBytes = 0
    }

    /// `canContinue` is asked while the copies are written: a cancelled request doesn't cancel the task it runs in.
    func stage(_ paths: [String], canContinue: @escaping () -> Bool) async throws -> [String] {
        guard !closed, uploads.count < 16 else { throw failure("Upload staging limit reached or tab closed.", code: closed ? .pageUnavailable : .failed) }
        let held = uploadBytes, clones = !Self.writesUploads
        // File reads/copies can block on storage. Keep them off the browser's main thread.
        let copying = Task.detached(priority: .utility) { try Self.copyFiles(paths, held: held, clones: clones) }
        let id = UUID()
        staging[id] = copying
        let watching = Task { @MainActor in
            while !Task.isCancelled {
                if !canContinue() { copying.cancel(); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { watching.cancel(); staging.removeValue(forKey: id) }
        let staged = try await copying.value
        guard !closed else {
            try? FileManager.default.removeItem(at: staged.directory)
            throw failure("Tab closed while staging upload files.", code: .pageUnavailable)
        }
        uploads[staged.directory] = staged.bytes; uploadBytes += staged.bytes
        return staged.paths
    }

    var isEmpty: Bool { uploads.isEmpty && downloads.isEmpty }
    var hasRunningUploads: Bool { !staging.isEmpty }
    var hasRunningDownloads: Bool { downloads.values.contains { $0.state == "in_progress" } }
    func discard(_ paths: [String]) {
        guard let first = paths.first else { return }
        let folder = URL(fileURLWithPath: first).deletingLastPathComponent().deletingLastPathComponent()
        guard let bytes = uploads.removeValue(forKey: folder) else { return }
        uploadBytes -= bytes
        try? FileManager.default.removeItem(at: folder)
    }

    private struct Staged: Sendable { let directory: URL; let paths: [String]; let bytes: Int64 }
    nonisolated private static func copyFiles(_ paths: [String], held: Int64, clones: Bool) throws -> Staged {
        let directory = try Self.directory(kind: "upload")
        do {
            var staged: [String] = [], bytes: Int64 = 0
            for (index, path) in paths.enumerated() {
                guard path.hasPrefix("/"), !path.contains("\0") else { throw failure("Upload paths must be absolute local file paths.", code: .invalidArgument) }
                let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                guard fd >= 0 else { throw failure("Cannot open upload file (symlinks are refused).", code: .failed) }
                defer { Darwin.close(fd) }
                var stat = stat()
                guard fstat(fd, &stat) == 0, stat.st_mode & S_IFMT == S_IFREG,
                      MCPUploadLimits.allows(bytes: Int64(stat.st_size), staged: held + bytes) else {
                    throw failure("Uploads require regular files, at most 2 GiB each and 8 GiB staged per tab.", code: .invalidArgument)
                }
                // Separate directories preserve duplicate filenames without overwriting.
                let parent = directory.appendingPathComponent(String(index), isDirectory: true)
                guard mkdir(parent.path, 0o700) == 0 else { throw failure("Cannot create upload staging directory.") }
                let destination = parent.appendingPathComponent(URL(fileURLWithPath: path).lastPathComponent)
                do { _ = try MCPUploadCopy.make(from: fd, size: Int64(stat.st_size), to: destination.path, clones: clones, isCancelled: { Task.isCancelled }) }
                catch let error as MCPUploadCopy.Failure { throw failure(Self.message(for: error)) }
                guard !Task.isCancelled else { throw failure(Self.message(for: .cancelled)) }
                bytes += Int64(stat.st_size); staged.append(destination.path)
            }
            return Staged(directory: directory, paths: staged, bytes: bytes)
        } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }

    nonisolated private static func message(for failure: MCPUploadCopy.Failure) -> String {
        switch failure {
        case .create: "Cannot create private upload copy."
        case .read: "Upload file could not be read."
        case .write: "Cannot write upload copy."
        case .changed: "Upload file changed while copying. Inspect it before retrying."
        case .cancelled: "Upload stopped while copying: the request was cancelled, its tab closed, or it took over \(Int(MCPInputPlan.uploadBudget)) seconds."
        case .diskFull: "Not enough free disk space for a private copy of the upload."
        }
    }

    func run(_ name: String, arguments: [String: Any]) throws -> [String: Any] {
        guard let downloadBrowser, downloadBrowser.isAgent else { throw failure("Download tools require a windowless tab opened by this connection.", code: .tabUnavailable) }
        let usesOwnedHelper = ownedDownloadBrowser != nil
        if name == "page_download" {
            guard downloads.count < MCPDownloadLimits.maxPerTab, !downloads.values.contains(where: { $0.state == "in_progress" }) else {
                throw failure("One download at a time and eight downloads per agent tab are supported.")
            }
            guard downloadBrowser.agentDownloadReady else {
                throw failure(MCPDownloadState.settlingRejectionMessage(usesOwnedHelper: usesOwnedHelper))
            }
            guard let text = arguments["url"] as? String, MCPProtocol.navigable(text),
                  var components = URLComponents(string: text) else { throw failure("Download requires an HTTP(S) URL.", code: .invalidArgument) }
            components.fragment = nil
            guard let url = components.url?.absoluteString else { throw failure("Invalid download URL.", code: .invalidArgument) }
            let download = Download(
                folder: try Self.directory(kind: "download"),
                browser: downloadBrowser,
                usesOwnedHelper: usesOwnedHelper,
                onExpire: { [weak self] expiredBrowser in
                    guard let self, let expiredBrowser, expiredBrowser === self.ownedDownloadBrowser else { return }
                    self.helperExpired = true
                }
            )
            downloads[download.id] = download
            guard downloadBrowser.startAgentDownload(url, path: download.file.path, update: { [weak download] info in
                download?.update(info)
            }) else { downloads.removeValue(forKey: download.id); download.cancel(); throw failure("Download could not start.") }
            lastDownload = download
            download.startTimeout(using: scheduleTimeout)
            return try MCPCDP.content(result(for: download))
        }
        guard let id = (arguments["downloadId"] as? String).flatMap(UUID.init(uuidString:)), let download = downloads[id] else {
            throw failure("Download ID does not belong to this tab.", code: .invalidArgument)
        }
        if name == "download_cancel" { download.cancel() }
        return try MCPCDP.content(result(for: download))
    }

    private func result(for download: Download) -> [String: Any] {
        let currentBrowser = downloadBrowser
        let context = MCPDownloadStatusContext(
            status: download.state,
            usesOwnedHelper: download.usesOwnedHelper,
            failure: download.failure,
            transferClosed: closed,
            hostBrowserClosed: browser?.isClosed != false,
            downloadsCount: downloads.count,
            hasRunningDownloads: hasRunningDownloads,
            helperExpired: helperExpired,
            downloadBrowserIsCurrent: download.browser != nil && download.browser === currentBrowser,
            downloadBrowserClosed: download.browser?.isClosed != false,
            downloadBrowserReady: download.browser?.agentDownloadReady == true,
            currentDownloadBrowserClosed: currentBrowser?.isClosed != false,
            currentDownloadBrowserReady: currentBrowser?.agentDownloadReady == true
        )
        let presentation = MCPDownloadState.presentation(for: context)
        var result: [String: Any] = [
            "downloadId": download.id.uuidString,
            "status": download.state,
            "canStartNext": presentation.canStartNext,
            "receivedBytes": download.bytes,
            "totalBytes": download.total,
            "suggestedName": download.suggestedName,
        ]
        if download.state == "completed" { result["path"] = download.file.path }
        if let error = presentation.error { result["error"] = error }
        if let recovery = presentation.recovery { result["recovery"] = recovery }
        return result
    }

    nonisolated static func directory(kind: String) throws -> URL {
        let root = AppPaths.file("mcp-transfers")
        guard mkdir(root.path, 0o700) == 0 || errno == EEXIST else { throw failure("Cannot create transfer directory.") }
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw failure("Transfer directory is not a safe directory.") }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else { throw failure("Transfer directory must be owned by you with mode 0700.") }
        let name = kind + "-" + UUID().uuidString
        guard mkdirat(fd, name, 0o700) == 0 else { throw failure("Cannot create private transfer directory.") }
        return root.appendingPathComponent(name, isDirectory: true)
    }

    /// Called only after acquiring the exclusive MCP listener lock. Completed downloads are
    /// exports; only upload copies from a crashed/previous server are disposable.
    nonisolated static func removeAbandonedUploads() {
        let root = AppPaths.file("mcp-transfers")
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700,
              let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders where folder.lastPathComponent.hasPrefix("upload-") && UUID(uuidString: String(folder.lastPathComponent.dropFirst(7))) != nil {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    nonisolated private static func failure(_ message: String, code: MCPError.Code = .failed) -> MCPCDP.Failure { MCPCDP.Failure(message: message, code: code) }
    private func failure(_ message: String, code: MCPError.Code = .failed) -> MCPCDP.Failure { Self.failure(message, code: code) }

    private final class Download {
        let id = UUID()
        let folder: URL
        var file: URL { folder.appendingPathComponent("download") }
        weak var browser: CraBrowser?
        let usesOwnedHelper: Bool
        private let onExpire: (CraBrowser?) -> Void
        var state = "in_progress", suggestedName = ""
        var failure: MCPDownloadFailure?
        var bytes: Int64 = 0, total: Int64 = -1
        private var cancelTimeout: (() -> Void)?
        init(folder: URL, browser: CraBrowser, usesOwnedHelper: Bool, onExpire: @escaping (CraBrowser?) -> Void) {
            self.folder = folder
            self.browser = browser
            self.usesOwnedHelper = usesOwnedHelper
            self.onExpire = onExpire
        }
        func stopTimeout() {
            cancelTimeout?()
            cancelTimeout = nil
        }
        func startTimeout(using schedule: (@MainActor @escaping () -> Void) -> (() -> Void)) {
            cancelTimeout = schedule { [weak self] in
                guard let self else { return }
                self.cancelTimeout = nil
                if self.state == "in_progress" || self.state == "cancelled" && self.browser?.agentDownloadReady == false {
                    self.cancel(expired: true)
                }
            }
        }
        func update(_ info: CraDownloadInfo) {
            guard state == "in_progress" else { return }
            bytes = info.receivedBytes; total = info.totalBytes; suggestedName = info.suggestedName
            switch info.state {
            case .complete:
                let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                var metadata = stat()
                let statted = fd >= 0 && fstat(fd, &metadata) == 0
                let isRegular = statted && (metadata.st_mode & S_IFMT == S_IFREG)
                let size = statted ? Int64(metadata.st_size) : -1
                if let reason = MCPDownloadState.validateCompletedFile(opened: fd >= 0, statted: statted, isRegularFile: isRegular, size: size) {
                    state = "failed"
                    failure = reason
                } else if fchmod(fd, 0o600) == 0 {
                    state = "completed"
                    failure = nil
                } else {
                    state = "failed"
                    failure = .chmodFailed
                }
                if fd >= 0 { Darwin.close(fd) }
            case .cancelled:
                let mapped = MCPDownloadState.terminalStateForCancelled(receivedBytes: info.receivedBytes, totalBytes: info.totalBytes)
                state = mapped.status
                failure = mapped.failure
            case .interrupted:
                state = "failed"
                failure = .interrupted
            default: break
            }
            if state != "in_progress" { stopTimeout() }
            if state == "cancelled" || state == "failed" { try? FileManager.default.removeItem(at: folder) }
        }
        func cancel(expired: Bool = false) {
            guard state == "in_progress" || expired && state == "cancelled" else { return }
            state = expired ? "timed_out" : "cancelled"
            if expired { failure = nil }
            browser?.cancelAgentDownload()
            // StartDownload has no cancellable item before response headers arrive. Closing
            // the owned windowless browser bounds that otherwise unabortable request.
            if expired {
                browser?.close()
                onExpire(browser)
            }
            if expired || browser?.agentDownloadReady == true { stopTimeout() }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
