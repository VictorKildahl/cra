import CraEngine
import Foundation

/// The page a Notify Me check reads: a windowless agent page (as MCP's windowless tabs, Instant Links' search and the
/// easel's live cards) in the watch's profile, so its sign-ins count, read with `PageWatchContent.script` once it has
/// loaded, then closed. An agent page never has a window and is muted by the engine; its permission requests are
/// refused unasked, its popups, external app links and file pickers are refused, the site's downloads are cancelled
/// and it has no extensions (docs/mcp.md, Windowless pages). A JavaScript dialog would otherwise hold the page until
/// someone answered it: this page dismisses each one as it opens.
///
/// The page starts empty and is sent to the watched address only once DevTools pauses its document requests, so
/// each one (a redirect, a frame) is put to `PageWatchPolicy.pausedRequest` before it leaves: a public page can't
/// send the check to a host on the Mac or the local network.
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
    private var target = ""
    private var stoppedAt: String?
    private var cancelled = false
    private var started = Date.distantPast
    private var committedAt: Date?
    private var prepared = false
    private var navigated = false
    private var mainFrame: String?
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
        // Stopped on its way to an address it may not load: a page there, which `PageWatchPolicy.loadRefusal`
        // refuses by its address, so the watch says why instead of "didn't load".
        if let stopped = page.stoppedAt { return PageWatchContent.Page(url: stopped, title: "", text: "") }
        return PageWatchContent.page(answer)
    }

    private func start(url: String, profilePath: String?, done: @escaping (String?) -> Void) {
        if cancelled { done(nil); return }
        self.done = done
        target = url
        let b = CraBrowser(agentURL: "about:blank", profilePath: profilePath)
        // The engine mutes agent pages already; the page's own mute is set too.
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
        if !prepared {
            prepared = true
            prepare(b)
        }
        // The empty page it started on has committed too.
        guard navigated, b.hasCommittedLoad, b.currentURL != "about:blank" else { committedAt = nil; return }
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

    private func prepare(_ b: CraBrowser) {
        b.devToolsEventHandler = { [weak self, weak b] method, params in
            MainActor.assumeIsolated {
                switch method {
                case "Page.javascriptDialogOpening":
                    b?.sendDevToolsMethod("Page.handleJavaScriptDialog", params: #"{"accept":false}"#) { _, _ in }
                case "Fetch.requestPaused":
                    self?.answer(paused: params)
                default: break
                }
            }
        }
        b.sendDevToolsMethod("Page.enable", params: "{}") { _, _ in }
        b.sendDevToolsMethod("Page.getFrameTree", params: "{}") { [weak self] result, _ in
            let frame = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                .flatMap { ($0["frameTree"] as? [String: Any])?["frame"] as? [String: Any] }?["id"] as? String
            DispatchQueue.main.async { self?.mainFrame = frame }
        }
        b.sendDevToolsMethod("Fetch.enable", params: #"{"patterns":[{"urlPattern":"*","resourceType":"Document"}]}"#) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self, let b = self.browser, self.done != nil else { return }
                // Without the pause nothing would stop a redirect, so the page isn't loaded at all.
                if error != nil {
                    CraLog.note("Notify Me: a check's requests couldn't be watched, the page wasn't loaded")
                    self.finish(nil)
                    return
                }
                self.navigated = true
                b.loadURL(self.target)
            }
        }
    }

    private func answer(paused params: String) {
        guard let b = browser, let request = PageWatchPolicy.pausedRequest(params) else { return }
        let id = (try? JSONSerialization.data(withJSONObject: ["requestId": request.id])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        if request.isAllowed {
            b.sendDevToolsMethod("Fetch.continueRequest", params: id) { _, _ in }
            return
        }
        b.sendDevToolsMethod("Fetch.failRequest", params: String(id.dropLast()) + #","errorReason":"BlockedByClient"}"#) { _, _ in }
        CraLog.note("Notify Me: stopped a watched page's request to the local network")
        // A frame's document is only left out. The page's own: the check ends here, saying where it was sent.
        guard request.frameID == mainFrame || mainFrame == nil else { return }
        stoppedAt = request.url
        finish(nil)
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
