import Foundation
import Observation

/// Max ▸ Notify Me (Cra's own, after Safari's): pages checked on a schedule for what the person described, on the
/// Mac's Apple Intelligence model. Every minute the clock asks for the watch owed a check (`PageWatches.next`); its
/// page loads unseen in the watch's profile, its text is compared with the snapshot in plain code, and only a
/// changed page goes to the model. A match notifies, and so does a watch that keeps failing, once. One check runs at
/// a time, and nothing runs with the setting off
/// or without the model. Unlike live folders this doesn't wait for Cra to be in front: watching is for while the
/// person is elsewhere.
///
/// Every decision is CraCore's (`PageWatch`, `PageWatches`, `PageWatchPolicy`, `PageWatchJudging`); this loads, saves
/// page-watches.json, and runs the checks. The app's wiring is `PageWatchService.shared` (PageWatchLive.swift).
@MainActor @Observable
final class PageWatchService {
    /// Every watch, in the order added. The list in Settings shows these.
    private(set) var watches: PageWatches

    /// The watch whose check is running, for a list's progress.
    private(set) var checkingID: UUID?

    @ObservationIgnored private let clock: Scheduler

    @ObservationIgnored private let file: JSONStore<PageWatches>

    @ObservationIgnored private let load: Load

    @ObservationIgnored private let model: PageWatchModelCalls

    @ObservationIgnored private let notify: Notify

    @ObservationIgnored private let tellBroken: TellBroken

    @ObservationIgnored private let watchAdded: @MainActor () -> Void

    @ObservationIgnored private let modelAvailable: @MainActor () -> Bool

    @ObservationIgnored private let enabled: @MainActor () -> Bool

    @ObservationIgnored private let profilePath: @MainActor (UUID?) -> String?

    @ObservationIgnored private let language: @MainActor () -> String

    @ObservationIgnored private var ticking: ScheduledWork?

    @ObservationIgnored private var started = false

    @ObservationIgnored private var check: Check?

    /// Check Now, in the order asked, ahead of whatever is due.
    @ObservationIgnored private var requested: [UUID] = []

    /// - Parameters:
    ///   - model: the model's calls and tokenizer, which `PageWatchJudging` makes.
    ///   - tellBroken: a watch has failed `PageWatch.failuresBeforeTelling` checks in a row (`PageWatchNotification.broken`).
    ///   - watchAdded: after a watch is added (the notifier asks for permission to notify the first time).
    ///   - profilePath: a profile's Chromium folder by `Space.profileID`, nil for Default and for a profile that's gone.
    init(clock: Scheduler, file: JSONStore<PageWatches> = JSONStore("page-watches.json"), load: @escaping Load,
         model: PageWatchModelCalls, notify: @escaping Notify, tellBroken: @escaping TellBroken = { _, _ in },
         watchAdded: @escaping @MainActor () -> Void = {},
         modelAvailable: @escaping @MainActor () -> Bool, enabled: @escaping @MainActor () -> Bool,
         profilePath: @escaping @MainActor (UUID?) -> String?,
         language: @escaping @MainActor () -> String = PageWatchService.preferredLanguage) {
        self.clock = clock
        self.file = file
        self.load = load
        self.model = model
        self.notify = notify
        self.tellBroken = tellBroken
        self.watchAdded = watchAdded
        self.modelAvailable = modelAvailable
        self.enabled = enabled
        self.profilePath = profilePath
        self.language = language
        watches = file.load(or: { PageWatches() })
    }
}

extension PageWatchService {
    typealias Load = @MainActor (_ url: String, _ profilePath: String?) async -> PageWatchContent.Page?

    typealias Notify = @MainActor (PageWatch, PageWatchAnswer) -> Void

    typealias TellBroken = @MainActor (PageWatch, PageWatchNotification.Content) -> Void

    /// How often the clock looks for a watch owed a check. The shortest interval is an hour, so a minute's delay is
    /// noise, and a Mac waking from sleep catches up within one.
    static let tickInterval: TimeInterval = 60

    /// A check that hasn't ended by then (a model that never answers; the page has its own limit) counts as failed,
    /// so one stuck page can't hold up the others.
    static let checkTimeout: TimeInterval = 180

    /// The setting is on and the Mac's model is available: checks run, and the command and menu rows show.
    var isOn: Bool { enabled() && modelAvailable() }

    private struct Check {
        let token = UUID()
        let id: UUID
        /// What the model is judging against: an edit of the sentence mid-check makes the answer stale.
        let lookFor: String
        var task: Task<Void, Never>?
        var deadline: ScheduledWork?
    }

    /// The model's language for the summary, as Tidy Group Names names it.
    static func preferredLanguage() -> String {
        Locale.preferredLanguages.first.flatMap { Locale(identifier: "en_US").localizedString(forLanguageCode: $0) } ?? "English"
    }

    /// Starts the minute tick once a watch exists. The first check comes a tick after launch, not during it.
    func start() {
        started = true
        updateTimer()
    }

    func stop() {
        started = false
        ticking?.cancel()
        ticking = nil
        cancelAll()
    }

    private func updateTimer() {
        if started && !watches.watches.isEmpty {
            guard ticking == nil else { return }
            ticking = clock.every(Self.tickInterval) { [weak self] in self?.tick() }
        } else {
            ticking?.cancel()
            ticking = nil
        }
    }

    /// Ends the running check without recording anything (the setting went off, Apple Intelligence went away): the
    /// watch stays due and is checked once the feature is back.
    func cancelAll() {
        requested.removeAll()
        cancelCurrentCheck()
    }

    private func cancelCurrentCheck() {
        guard let c = check else { return }
        check = nil
        checkingID = nil
        c.deadline?.cancel()
        c.task?.cancel()
        CraLog.note("Notify Me: check cancelled")
    }

    /// Writes a save still waiting, before quitting.
    func flush() { file.flush() }

    // MARK: Watches

    func watch(id: UUID) -> PageWatch? { watches.watch(id: id) }

    /// The watch on `url` in profile `profileID`, if any: the command offers to edit it instead of adding another.
    func watch(url: String, profileID: UUID?) -> PageWatch? { watches.watch(url: url, profileID: profileID) }

    /// Watches the page `url` (titled `title`) in profile `profileID` (`Space.profileID`, nil for Default), for what
    /// `lookFor` describes (empty: any change), every `interval`. Refused for a page `PageWatchPolicy` refuses (an
    /// incognito window's, a local one), one watched already in that profile, or past the cap. Its first check, the
    /// baseline, follows at once when nothing else is being checked.
    @discardableResult
    func add(url: String, title: String, profileID: UUID?, lookFor: String, interval: PageWatchInterval,
             incognito: Bool) -> Result<PageWatch, PageWatchAddRefusal> {
        let watch = PageWatch(url: url, title: title, profileID: profileID, lookFor: lookFor, interval: interval, createdAt: clock.now)
        switch watches.adding(watch, incognito: incognito) {
        case .failure(let refusal):
            return .failure(refusal)
        case .success(let next):
            watches = next
            save()
            updateTimer()
            CraLog.note("Notify Me: watching a page (\(watches.watches.count) watched, \(watch.watchesAnyChange ? "any change" : "\(watch.lookFor.count)-character sentence"), \(interval.rawValue))")
            watchAdded()
            tick()
            return .success(watch)
        }
    }

    /// Stops watching. A check of it under way is cancelled and records nothing.
    func remove(id: UUID) {
        guard watches.watch(id: id) != nil else { return }
        requested.removeAll { $0 == id }
        if check?.id == id { cancelCurrentCheck() }
        watches = watches.removing(id: id)
        save()
        updateTimer()
        CraLog.note("Notify Me: stopped watching a page (\(watches.watches.count) watched)")
        tick()
    }

    /// What to look for and how often. A check under way finishes, but an answer it got for the old sentence is
    /// dropped and the page is judged again at once; the new sentence is read at the next check.
    func edit(id: UUID, lookFor: String, interval: PageWatchInterval) {
        guard watches.watch(id: id) != nil else { return }
        watches = watches.editing(id: id, lookFor: lookFor, interval: interval)
        save()
    }

    /// Checks the page now, or as soon as the check under way ends, whether or not it is due.
    func checkNow(id: UUID) {
        guard watches.watch(id: id) != nil, check?.id != id else { return }
        if !requested.contains(id) { requested.append(id) }
        tick()
    }

    private func save() { file.save(watches) }

    // MARK: Checking

    /// Starts the check owed next, unless one is running or the feature is off.
    func tick() {
        guard check == nil, isOn else { return }
        requested.removeAll { watches.watch(id: $0) == nil }
        guard let next = requested.first.flatMap(watches.watch(id:)) ?? watches.next(now: clock.now) else { return }
        requested.removeAll { $0 == next.id }
        run(next)
    }

    private func run(_ watch: PageWatch) {
        var c = Check(id: watch.id, lookFor: watch.lookFor)
        let token = c.token
        c.deadline = clock.after(Self.checkTimeout) { [weak self] in self?.timedOut(token) }
        check = c
        checkingID = watch.id
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.perform(watch)
            self.finish(token, result)
        }
        check?.task = task
    }

    /// What a check found, and the sentence's reading if the check made one.
    private struct Outcome {
        var check: PageWatchCheck
        var condition: PageWatchCondition?
        /// The line the number asked about was read from, if the check read it (`PageWatch.reading`).
        var reading: String?
    }

    /// The check's result, or nil when it was cancelled and must record nothing.
    private func perform(_ watch: PageWatch) async -> Outcome? {
        if PageWatchPolicy.refusal(url: watch.url, incognito: false) != nil {
            CraLog.note("Notify Me: a watched page can't be loaded any more")
            return Outcome(check: .failed(.notAllowed))
        }
        let page = await load(watch.url, profilePath(watch.profileID))
        if Task.isCancelled { return nil }
        guard let page else {
            CraLog.note("Notify Me: a watched page didn't load or had no readable text")
            return Outcome(check: .failed(.load))
        }
        if let refusal = PageWatchPolicy.loadRefusal(watchedURL: watch.url, finalURL: page.url, status: page.status) {
            CraLog.note("Notify Me: a watched page wasn't read (\(Self.describe(refusal)))")
            return Outcome(check: .failed(Self.failure(refusal)))
        }
        let lines = page.lines
        guard !lines.isEmpty else { return Outcome(check: .failed(.load)) }
        let diff: PageWatchDiff
        let comparison = watch.comparing(lines)
        switch comparison {
        case .baseline, .unchanged:
            var outcome = Outcome(check: .loaded(lines: lines, answer: nil))
            var condition = watch.condition
            var isBaseline = false
            if case .baseline = comparison { isBaseline = true }
            var readNow = false
            // The sentence is read while there is nothing to judge (normally at the baseline), so a change later
            // doesn't wait for its two calls on top of judging's. A reading that fails is tried at the next check.
            if !watch.watchesAnyChange, condition == nil, isOn {
                let read = await PageWatchJudging.condition(for: watch.lookFor, calls: model)
                if Task.isCancelled { return nil }
                outcome.condition = read.condition
                condition = read.condition
                readNow = read.condition != nil
                CraLog.note("Notify Me: read what a watch looks for (\(read.condition.map { $0.isNumeric ? "a number" : "a question" } ?? "failed"))")
                // A baseline taken without the reading would never be asked whether it already meets a limit.
                if read.condition == nil, isBaseline { return Outcome(check: .failed(.model)) }
            }
            // A limit the page already meets is said now: nothing later would say it until the number moved again.
            // Asked at the baseline, and of an unchanged page by the check that read its sentence (it was edited).
            if isBaseline || readNow, let condition, condition.judgedAtBaseline, isOn {
                let result = await PageWatchJudging.judgeBaseline(condition, lines: lines, calls: model)
                if Task.isCancelled { return nil }
                outcome.reading = result.reading
                switch result.judgement {
                case .answer(let answer):
                    CraLog.note("Notify Me: asked whether a new watch's page already shows it (\(answer.matches ? "yes" : "no"))")
                    outcome.check = .loaded(lines: lines, answer: answer)
                case .refused:
                    break
                case .failed:
                    // No baseline yet, so the retry asks again instead of the question being dropped. On a page
                    // already watched the reading is dropped with it: the check that reads it again asks again.
                    CraLog.note("Notify Me: model generation failed at a page as it stands, asked again later")
                    outcome.check = .failed(.model)
                    if !isBaseline { outcome.condition = nil }
                }
            }
            return outcome
        case .dismissed(let d):
            CraLog.note("Notify Me: a change judged before came again (\(d.addedCount) added, \(d.removedCount) removed lines), not asked about")
            return Outcome(check: .loaded(lines: lines, answer: nil))
        case .changed(let d): diff = d
        }
        // The model may have gone while the page loaded: the change waits for it rather than being lost.
        guard isOn else { return nil }
        let result = await PageWatchJudging.judge(watch, diff: diff, language: language(), calls: model)
        if Task.isCancelled { return nil }
        let changed = "\(diff.addedCount) added, \(diff.removedCount) removed lines, \(result.calls) model calls"
        switch result.judgement {
        case .answer(let answer):
            CraLog.note("Notify Me: judged a change (\(changed))")
            return Outcome(check: .loaded(lines: lines, answer: answer), condition: result.condition, reading: result.reading)
        case .refused:
            CraLog.note("Notify Me: the model refused a change (\(changed)), moved past")
            return Outcome(check: .loaded(lines: lines, answer: PageWatchAnswer(matches: false, summary: "")), condition: result.condition)
        case .failed:
            CraLog.note("Notify Me: model generation failed (\(changed)), the change is judged again later")
            return Outcome(check: .loaded(lines: lines, answer: nil), condition: result.condition)
        }
    }

    private func finish(_ token: UUID, _ outcome: Outcome?) {
        guard let c = check, c.token == token else { return }
        check = nil
        checkingID = nil
        c.deadline?.cancel()
        guard let outcome else { return }
        // Any page read for the old sentence, with an answer or not: taken as it is, a first page loaded for "any
        // change" would become the baseline of a limit that was never asked about.
        if case .loaded = outcome.check, let now = watches.watch(id: c.id), now.lookFor != c.lookFor {
            CraLog.note("Notify Me: what to look for changed during a check, checking again")
            // Not due by the clock (the check never ended, and the edit may have lengthened the interval): asked for.
            requested.removeAll { $0 == c.id }
            requested.insert(c.id, at: 0)
            tick()
            return
        }
        // Kept only while the sentence it was read from is still the watch's (`keeping`).
        if let condition = outcome.condition { watches = watches.keeping(condition, for: c.id, sentence: c.lookFor) }
        if let reading = outcome.reading { watches = watches.keepingReading(reading, for: c.id, sentence: c.lookFor) }
        record(outcome.check, for: c.id)
        tick()
    }

    private func timedOut(_ token: UUID) {
        guard let c = check, c.token == token else { return }
        check = nil
        checkingID = nil
        c.task?.cancel()
        CraLog.note("Notify Me: a check took longer than \(Int(Self.checkTimeout)) s")
        record(.failed(.timeout), for: c.id)
        tick()
    }

    private func record(_ result: PageWatchCheck, for id: UUID) {
        let now = clock.now
        watches = watches.recording(result, for: id, at: now)
        save()
        guard let watch = watches.watch(id: id) else { return }
        guard let event = watch.lastEvent, event.checkedAt == now else {
            CraLog.note("Notify Me: checked a page: baseline")
            return
        }
        CraLog.note("Notify Me: checked a page: \(event.outcome.rawValue)")
        if event.outcome == .matched, case .loaded(_, let answer?) = result {
            notify(watch, answer.cleaned())
        }
        if event.outcome == .failed, let content = PageWatchNotification.broken(for: watch) {
            CraLog.note("Notify Me: a watch has failed \(watch.failures) checks in a row (\(event.reason?.rawValue ?? "unknown")), said so")
            tellBroken(watch, content)
        }
    }

    private static func failure(_ refusal: PageWatchPolicy.LoadRefusal) -> PageWatchFailure {
        switch refusal {
        case .notAllowed: .notAllowed
        case .errorStatus: .errorStatus
        case .signIn: .signIn
        }
    }

    private static func describe(_ refusal: PageWatchPolicy.LoadRefusal) -> String {
        switch refusal {
        case .notAllowed(let r): "went to \(r == .localNetwork ? "the local network" : "a page that isn't a web page")"
        case .errorStatus(let status): "status \(status)"
        case .signIn: "went to a sign-in page"
        }
    }
}
