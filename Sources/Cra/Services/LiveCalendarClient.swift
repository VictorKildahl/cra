import AppKit
import CraEngine

/// Arc's LiveCalendarClient for a Google Calendar favorite: a hidden page in the favorite's own
/// profile reads today's events (CalendarPreview.fetchScript), then closes ("Live Calendar
/// timeout reached; tearing down" after 25 s). The card, the tile's countdown and the Join link
/// read `state(for:)`; `changed` tells them when it moves.
@MainActor
final class LiveCalendarClient {
    static let shared = LiveCalendarClient()
    static let changed = Notification.Name("CraLiveCalendarChanged")

    struct State: Equatable {
        var events: [CalendarPreview.Event] = []
        var signedOut = false
        var failed = false
        var fetched: Date?
    }

    private(set) var states: [String: State] = [:]
    /// Meetings whose Join link was closed (CalendarPreview.key).
    private(set) var dismissed: Set<String> = []
    private(set) var running: [String: HiddenPage] = [:]
    var runningCount: Int { running.count }
    var pageTimeout: TimeInterval = 25
    var pagePollInterval: TimeInterval = 0.25
    private var waiting: [String: [() -> Void]] = [:]
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var occlusionObserver: NSObjectProtocol?
    /// Whether any browser window is on screen, not just a Little Window or a web app.
    var windowSeen: () -> Bool = { true }
    /// The store's current Calendar favorites, across all spaces. Read only for a due poll or Join.
    var favoriteKeys: () -> Set<String> = { [] }
    /// Calendar favorites seen in a sidebar (key → favorite URL and profile), refreshed by the timer.
    private var watched: [String: (favorite: String, profile: String?)] = [:]
    /// When each watched calendar last started a fetch, so background polling skips while idle
    /// and catches up once the user returns without hammering on failures.
    private var lastAttempt: [String: Date] = [:]

    static func key(_ embed: String, _ profile: String?) -> String { embed + "|" + (profile ?? "") }

    func state(for favorite: String, profilePath: String?) -> State? {
        CalendarPreview.embedURL(for: favorite).flatMap { states[Self.key($0, profilePath)] }
    }

    /// A Calendar favorite is in a sidebar: keep its events fresh (every 5 minutes, as the
    /// countdown and Join link need them without a hover).
    func watch(favorite: String, profilePath: String?) {
        guard let embed = CalendarPreview.embedURL(for: favorite) else { return }
        let k = Self.key(embed, profilePath)
        guard watched[k] == nil else { return }
        watched[k] = (favorite, profilePath)
        if watched.count == 1 {
            let center = NotificationCenter.default
            activationObserver = center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LiveCalendarClient.shared.tick(force: true) }
            }
            occlusionObserver = center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LiveCalendarClient.shared.updateTimer() }
            }
            updateTimer()
        }
        if timer != nil { refresh(favorite: favorite, profilePath: profilePath, ifOlderThan: 60) }
    }

    /// Stop countdown ticks entirely while covered. Fire on the first turn back on screen,
    /// including when another app uncovers Cra without activating it.
    private func updateTimer() {
        guard !watched.isEmpty, windowSeen() else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let t = Timer(fire: Date(), interval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { LiveCalendarClient.shared.tick() }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick(force: Bool = false) {
        pollWatchedIfDue(force: force)
        if !watched.isEmpty, force || NSApp.isActive {
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
    }

    private func pruneWatches() {
        let current = favoriteKeys()
        for k in watched.keys where !current.contains(k) {
            watched[k] = nil
            lastAttempt[k] = nil
        }
        guard watched.isEmpty else { return }
        updateTimer()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        activationObserver = nil
        occlusionObserver = nil
    }

    func pollWatchedIfDue(now: Date = Date(), secondsSinceInput: TimeInterval? = nil, force: Bool = false) {
        let seen = force || windowSeen()
        let idle = force || !seen ? 0 : secondsSinceInput ?? CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        func due(_ k: String) -> Bool {
            let last = lastAttempt[k] ?? states[k]?.fetched
            // A calendar never read yet waits for a window on screen, not for input too.
            return CalendarPreview.shouldPoll(secondsSinceInput: last == nil ? 0 : idle, lastAttempt: last,
                                              now: now, windowSeen: seen, force: force)
        }
        guard watched.keys.contains(where: due) else { return }
        pruneWatches()
        for (k, w) in watched where due(k) {
            refresh(favorite: w.favorite, profilePath: w.profile)
        }
    }

    /// Arc's "Join next video conference" command: the call on now, else the next one today,
    /// from any watched Calendar favorite.
    func nextCall(now: Date = Date()) -> CalendarPreview.Event? {
        guard !watched.isEmpty else { return nil }
        pruneWatches()
        let all = watched.keys.compactMap { states[$0]?.events }.flatMap { $0 }
        return CalendarPreview.nextCall(in: all, now: now)
    }

    func dismiss(_ e: CalendarPreview.Event) {
        dismissed.insert(CalendarPreview.key(e))
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// Reads the favorite's calendar unless it was read within `age` seconds; `then` runs once
    /// there is an answer (or none in 25 s).
    func refresh(favorite: String, profilePath: String?, ifOlderThan age: TimeInterval = 0, then: (() -> Void)? = nil) {
        guard let embed = CalendarPreview.embedURL(for: favorite) else { then?(); return }
        let k = Self.key(embed, profilePath)
        if age > 0, let f = states[k]?.fetched, Date().timeIntervalSince(f) < age { then?(); return }
        if let then { waiting[k, default: []].append(then) }
        guard running[k] == nil else { return }
        let now = Date(), cal = Calendar.current
        lastAttempt[k] = now
        let from = cal.startOfDay(for: now)
        let to = cal.date(byAdding: .day, value: 2, to: from) ?? now.addingTimeInterval(2 * 86400)
        CraLog.note("live calendar fetch begins (\(profilePath == nil ? "default profile" : "space profile"))")
        running[k] = HiddenPage(url: embed, profilePath: profilePath, script: CalendarPreview.fetchScript(from: from, to: to),
                                timeout: pageTimeout, pollInterval: pagePollInterval) { [weak self] answer in
            self?.finish(k, answer.map(CalendarPreview.parse) ?? .failed)
        }
    }

    private func finish(_ k: String, _ fetch: CalendarPreview.Fetch) {
        running[k]?.close()
        running[k] = nil
        var s = states[k] ?? State()
        switch fetch {
        case .events(let events): s = State(events: events, fetched: Date())
        case .signedOut: s.signedOut = true; s.failed = false; s.events = []; s.fetched = Date()
        case .failed: s.failed = true
        }
        states[k] = s
        CraLog.note("live calendar fetch complete: \(s.signedOut ? "signed out" : s.failed ? "failed" : "\(s.events.count) events")")
        NotificationCenter.default.post(name: Self.changed, object: nil)
        for run in waiting.removeValue(forKey: k) ?? [] { run() }
    }

    /// Testing without a sign-in (cra://debug?calendarPreview=…): the events as if fetched.
    func setDemo(_ events: [CalendarPreview.Event], favorite: String, profilePath: String?) {
        guard let embed = CalendarPreview.embedURL(for: favorite) else { return }
        states[Self.key(embed, profilePath)] = State(events: events, fetched: Date())
        dismissed = []
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}

/// A page no one sees: loads `url` in the profile, runs `script` (a promise of a string) once the
/// page committed, answers once, and is closed by its owner. Outlook's reader watches instead:
/// the page's own requests go to `watch` until it returns the script to run (it needs the
/// sign-in they carry), and a landing on a sign-in page answers `{"status":401}`.
@MainActor
final class HiddenPage: NSObject, @preconcurrency CraBrowserDelegate {
    /// Called when a hidden page closes its browser, so Chromium's browser process returns the
    /// pages it freed once closing has settled (MemoryReclaim). Set by AppDelegate at bootstrap.
    static var onClose: (@MainActor () -> Void)?

    private(set) var browser: CraBrowser?
    private var script: String?
    private var answer: ((String?) -> Void)?
    private var poll: Timer?
    private var deadline: Timer?
    private var evaluating = false
    private var watch: ((String, [String: String]) -> String?)?
    private var isSignIn: (String) -> Bool = { _ in false }
    private var requestURLs: [String: String] = [:]
    /// When the page's main frame committed, as the engine tells its delegate (#817): what the script waits for, not
    /// `hasCommittedLoad`, which an engine before -9 cleared when a frame of the page loaded after it.
    private var committedAt: Date?
    /// A page still loading this long after it committed gets its script anyway: the scripts wait for what they
    /// need themselves (Calendar's for its client), and a page that keeps a load going never stops loading (#817).
    static let runWhileLoadingAfter: TimeInterval = 5

    init(url: String, profilePath: String?, script: String,
         timeout: TimeInterval = 25, pollInterval: TimeInterval = 0.25,
         answer: @escaping (String?) -> Void) {
        self.script = script
        self.answer = answer
        super.init()
        browser = CraBrowser(frame: NSRect(x: 0, y: 0, width: 800, height: 600), url: url, delegate: self, incognito: false, profilePath: profilePath)
        if let w = browser?.hostWindow { hide(w) }
        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let b = self.browser else { timer.invalidate(); return }
                guard b.isCreated, let committed = self.committedAt ?? (b.hasCommittedLoad ? Date() : nil) else { return }
                if self.committedAt == nil { self.committedAt = committed }
                guard !b.isLoading || Date().timeIntervalSince(committed) > Self.runWhileLoadingAfter else { return }
                timer.invalidate()
                self.poll = nil
                self.run(in: b)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        poll = t
        startDeadline(timeout: timeout)
    }

    init(url: String, profilePath: String?, watch: @escaping (String, [String: String]) -> String?, isSignIn: @escaping (String) -> Bool,
         timeout: TimeInterval = 30, pollInterval: TimeInterval = 0.25, answer: @escaping (String?) -> Void) {
        self.watch = watch
        self.isSignIn = isSignIn
        self.answer = answer
        super.init()
        browser = CraBrowser(frame: NSRect(x: 0, y: 0, width: 800, height: 600), url: "about:blank", delegate: self, incognito: false, profilePath: profilePath)
        if let w = browser?.hostWindow { hide(w) }
        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let b = self.browser else { timer.invalidate(); return }
                guard b.isCreated else { return }
                timer.invalidate()
                self.poll = nil
                b.devToolsEventHandler = { [weak self] method, params in
                    MainActor.assumeIsolated { self?.networkEvent(method, params) }
                }
                b.sendDevToolsMethod("Network.enable", params: "{}") { [weak self, weak b] _, _ in
                    DispatchQueue.main.async {
                        guard let self, let b, self.browser === b, self.answer != nil else { return }
                        b.loadURL(url)
                    }
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        poll = t
        startDeadline(timeout: timeout)
    }

    private func startDeadline(timeout: TimeInterval) {
        let t = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.answer != nil else { return }
                if let b = self.browser {
                    CraLog.note("hidden page gave up: created=\(b.isCreated ? 1 : 0) committed=\(self.committedAt != nil || b.hasCommittedLoad ? 1 : 0) loading=\(b.isLoading ? 1 : 0) evaluating=\(self.evaluating ? 1 : 0)")
                }
                self.reply(nil)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        deadline = t
    }

    /// A request the page made: its address (from requestWillBeSent) and its headers (from
    /// either event; the extra-info one has the ones Chromium adds).
    private func networkEvent(_ method: String, _ params: String) {
        guard let watch, script == nil, let b = browser,
              let p = (try? JSONSerialization.jsonObject(with: Data(params.utf8))) as? [String: Any], let id = p["requestId"] as? String else { return }
        var url: String?
        var headers: [String: String] = [:]
        switch method {
        case "Network.requestWillBeSent":
            let request = p["request"] as? [String: Any]
            url = request?["url"] as? String
            headers = request?["headers"] as? [String: String] ?? [:]
            if let url { requestURLs[id] = url }
        case "Network.requestWillBeSentExtraInfo":
            url = requestURLs[id]
            headers = p["headers"] as? [String: String] ?? [:]
        default: return
        }
        guard let url, let s = watch(url, headers) else { return }
        script = s
        poll?.invalidate()
        poll = nil
        b.devToolsEventHandler = nil
        b.sendDevToolsMethod("Network.disable", params: "{}") { _, _ in }
        run(in: b)
    }

    private func run(in b: CraBrowser) {
        guard let script else { return }
        evaluating = true
        let body = try? JSONSerialization.data(withJSONObject: ["expression": script, "awaitPromise": true, "returnByValue": true])
        b.sendDevToolsMethod("Runtime.evaluate", params: body.flatMap { String(data: $0, encoding: .utf8) } ?? "{}") { [weak self] result, _ in
            let value = result.flatMap { r -> String? in
                guard let json = try? JSONSerialization.jsonObject(with: Data(r.utf8)) as? [String: Any] else { return nil }
                return (json["result"] as? [String: Any])?["value"] as? String
            }
            DispatchQueue.main.async { self?.reply(value) }
        }
    }

    private func reply(_ value: String?) {
        poll?.invalidate()
        poll = nil
        deadline?.invalidate()
        deadline = nil
        browser?.devToolsEventHandler = nil
        let a = answer
        answer = nil
        a?(value)
    }

    func close() {
        poll?.invalidate()
        poll = nil
        deadline?.invalidate()
        deadline = nil
        answer = nil
        browser?.devToolsEventHandler = nil
        if let w = browser?.hostWindow { w.orderOut(nil) }
        let hadBrowser = browser != nil
        browser?.close()
        browser = nil
        if hadBrowser { Self.onClose?() }
    }

    private func hide(_ w: NSWindow) {
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.orderOut(nil)
    }

    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) { committedAt = committed ? Date() : nil }
    func browser(_ browser: CraBrowser, didChangeTitle title: String) {}
    func browser(_ browser: CraBrowser, didChangeURL url: String) {
        if watch != nil, script == nil, isSignIn(url) { reply(#"{"status":401}"#) }
    }
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {}
    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) {}
    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {}
    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) {}
    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {}
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {}
    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {}
    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {}
    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? { nil }
    func devToolsHostView(for browser: CraBrowser) -> NSView? { nil }
    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {}
    func browserDidCloseDevTools(_ browser: CraBrowser) {}
    func browser(_ browser: CraBrowser, didCreateHostWindow window: NSWindow) { hide(window) }
    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {}
    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {}
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool { false }
    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool { false }
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) {}
    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) { completion(false) }
    func browserDidReceiveFocus(_ browser: CraBrowser) {}
    func browserDidClose(_ browser: CraBrowser) {}
}
