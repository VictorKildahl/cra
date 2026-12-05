import CraCEF
import Foundation

/// The page a Notify Me check reads: a windowless agent page (as MCP's windowless tabs, Instant Links' search and the
/// easel's live cards) in the watch's profile, so its sign-ins count, read with `PageWatchContent.script` once it has
/// loaded, then closed. An agent page never has a window and is muted by the engine; its permission requests are
/// refused unasked, its popups, external app links and file pickers are refused, the site's downloads are cancelled
/// and it has no extensions (docs/mcp.md, Windowless pages). A JavaScript dialog would otherwise hold the page until
/// someone answered it: this page dismisses each one as it opens.
///
/// Not `HiddenPage`: that is a normal page in a hidden Chrome window, with its prompts, downloads and popups going to
/// a delegate that answers some of them.
@MainActor
final class PageWatchPage {
    /// The whole load and read. A page that keeps loading is read anyway `runWhileLoadingAfter` its commit.
    static let timeout: TimeInterval = 45
    static let runWhileLoadingAfter = HiddenPage.runWhileLoadingAfter
    static let pollInterval: TimeInterval = 0.25
    /// An evaluation that found no document (the page navigated under it) is tried again after this.
    static let retryAfter: TimeInterval = 0.5

    private let clock: Scheduler
    private var browser: CraBrowser?
    private var poll: ScheduledWork?
    private var done: ((String?) -> Void)?
    private var cancelled = false
    private var started = Date.distantPast
    private var committedAt: Date?
    private var dialogsWatched = false
    private var inFlight = false
    private var retryAt = Date.distantPast

    private init(clock: Scheduler) { self.clock = clock }

    /// `url` read in the profile at `profilePath` (nil: Default), or nil when it didn't load in time, wasn't HTML or
    /// had too little text. Cancelling the task closes the page at once and answers nil.
    static func load(url: String, profilePath: String?, clock: Scheduler? = nil) async -> PageWatchContent.Page? {
        let page = PageWatchPage(clock: clock ?? LiveScheduler.shared)
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
                page.start(url: url, profilePath: profilePath) { value in
                    page.close()
                    c.resume(returning: value)
                }
            }
        } onCancel: {
            Task { @MainActor in page.cancel() }
        }
        return PageWatchContent.page(answer)
    }

    private func start(url: String, profilePath: String?, done: @escaping (String?) -> Void) {
        if cancelled { done(nil); return }
        self.done = done
        let b = CraBrowser(agentURL: url, profilePath: profilePath)
        // The engine mutes agent pages already; CEF's bridge is told too.
        b.setAudioMuted(true)
        browser = b
        started = clock.now
        poll = clock.every(Self.pollInterval) { [weak self] in self?.step() }
    }

    private func step() {
        guard let b = browser else { return }
        let now = clock.now
        if now.timeIntervalSince(started) > Self.timeout || b.isClosed || b.closedByPage { finish(nil); return }
        guard b.isCreated else { return }
        if !dialogsWatched {
            dialogsWatched = true
            b.devToolsEventHandler = { [weak b] method, _ in
                guard method == "Page.javascriptDialogOpening" else { return }
                MainActor.assumeIsolated {
                    b?.sendDevToolsMethod("Page.handleJavaScriptDialog", params: #"{"accept":false}"#) { _, _ in }
                }
            }
            b.sendDevToolsMethod("Page.enable", params: "{}") { _, _ in }
        }
        guard b.hasCommittedLoad else { committedAt = nil; return }
        let committed = committedAt ?? now
        committedAt = committed
        guard !inFlight, now.isAtOrAfter(retryAt),
              !b.isLoading || now.timeIntervalSince(committed) > Self.runWhileLoadingAfter else { return }
        inFlight = true
        let body = try? JSONSerialization.data(withJSONObject: ["expression": PageWatchContent.script, "returnByValue": true])
        b.sendDevToolsMethod("Runtime.evaluate", params: body.flatMap { String(data: $0, encoding: .utf8) } ?? "{}") { [weak self] result, _ in
            let value = result.flatMap { r -> String? in
                guard let json = try? JSONSerialization.jsonObject(with: Data(r.utf8)) as? [String: Any], json["exceptionDetails"] == nil else { return nil }
                return (json["result"] as? [String: Any])?["value"] as? String
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let value { self.finish(value); return }
                self.inFlight = false
                self.retryAt = self.clock.now.addingTimeInterval(Self.retryAfter)
            }
        }
    }

    private func cancel() {
        cancelled = true
        finish(nil)
    }

    private func finish(_ value: String?) {
        poll?.cancel()
        poll = nil
        let d = done
        done = nil
        d?(value)
    }

    private func close() {
        poll?.cancel()
        poll = nil
        browser?.devToolsEventHandler = nil
        browser?.close()
        browser = nil
    }
}
