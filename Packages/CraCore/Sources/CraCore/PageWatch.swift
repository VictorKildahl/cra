import Foundation

/// How often Notify Me checks a page. Hourly is the shortest, as in Safari: a page loads unseen in the background,
/// one at a time, and ten watches an hour is already ten page loads.
public enum PageWatchInterval: String, Codable, CaseIterable, Sendable {
    case hourly, daily, weekly

    public var seconds: TimeInterval {
        switch self {
        case .hourly: 3600
        case .daily: 86_400
        case .weekly: 604_800
        }
    }

    /// The frequency menu's row.
    public var title: String {
        switch self {
        case .hourly: L10n.tr("Every Hour")
        case .daily: L10n.tr("Every Day")
        case .weekly: L10n.tr("Every Week")
        }
    }
}

/// One line of a watch's history.
public struct PageWatchEvent: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        /// The page's text was the same as the snapshot.
        case unchanged
        /// It changed, and the model judged it to be what the person asked for: a notification went out.
        case matched
        /// It changed, but not in the way asked for (or, watching for any change, only in noise): no notification,
        /// kept so a missed alert can be found afterwards.
        case changed
        /// The page didn't load, gave no text, or the change couldn't be judged; the snapshot stays as it was.
        case failed
    }

    /// When the check ended. Checks in a row with the same `unchanged` or `failed` outcome share one event, which
    /// carries the latest of them.
    public var checkedAt: Date
    public var outcome: Outcome
    /// What changed, in one line, for `matched` and `changed`: for a watch with a sentence the page's own line that
    /// showed it, or the amounts compared ("$279.99, was $349.99"), else the change's first line; for a watch for any
    /// change the model's sentence.
    public var summary: String?
    /// Why a `failed` check failed, the latest of a run of them; nil on the others.
    public var reason: PageWatchFailure?
    /// True on a `changed` event for a change the watch had dismissed before (`PageWatch.dismissed`), which the model
    /// wasn't asked about again; nil otherwise.
    public var seenBefore: Bool?

    public init(checkedAt: Date, outcome: Outcome, summary: String? = nil, reason: PageWatchFailure? = nil, seenBefore: Bool = false) {
        self.checkedAt = checkedAt
        self.outcome = outcome
        self.summary = summary
        self.reason = outcome == .failed ? reason : nil
        self.seenBefore = outcome == .changed && seenBefore ? true : nil
    }

    private enum CodingKeys: String, CodingKey { case checkedAt, outcome, summary, reason, seenBefore }

    /// A reason this Cra doesn't know (a newer one's) loads as none: the event still says the check failed.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(checkedAt: try c.decode(Date.self, forKey: .checkedAt), outcome: try c.decode(Outcome.self, forKey: .outcome),
                  summary: try c.decodeIfPresent(String.self, forKey: .summary),
                  reason: try? c.decodeIfPresent(PageWatchFailure.self, forKey: .reason),
                  seenBefore: (try? c.decodeIfPresent(Bool.self, forKey: .seenBefore)) ?? false)
    }
}

/// Why a check failed. The watch's row and the notice of a watch that keeps failing say it, so a page that signed the
/// person out doesn't read as one that is down.
public enum PageWatchFailure: String, Codable, Sendable, CaseIterable {
    /// The page didn't load in time, wasn't HTML or had no readable text.
    case load
    /// It redirected to a sign-in page (`PageWatchPolicy.LoadRefusal.signIn`).
    case signIn
    /// The server answered 400 or above.
    case errorStatus
    /// It led to the local network or to no web page.
    case notAllowed
    /// The page loaded, but the model couldn't judge it.
    case model
    /// The check ran past the service's limit.
    case timeout
}

/// What a check found, for `PageWatches.recording(_:for:at:)`.
public enum PageWatchCheck: Equatable, Sendable {
    /// The page wasn't read, or couldn't be judged: the snapshot stays as it was.
    case failed(PageWatchFailure)
    /// The page's snapshot (`PageWatchDiff.lines(from:)`), and the model's answer when the page changed. A changed page
    /// recorded without an answer counts as a failed check and keeps the old snapshot, so the change is judged at the
    /// next try instead of being lost. A model that refused to answer should be recorded with an empty answer instead
    /// (`PageWatchAnswer(matches: false, summary: "")`), which moves the snapshot on. A change the watch has dismissed
    /// before (`PageWatchComparison.dismissed`) needs no answer. At the baseline, and on an unchanged page whose
    /// sentence was read at this check, the answer is whether the page already shows what was asked for
    /// (`PageWatchJudging.judgeBaseline`).
    case loaded(lines: [String], answer: PageWatchAnswer?)
}

/// A page's text set against a watch's snapshot (`PageWatch.comparing`).
public enum PageWatchComparison: Equatable, Sendable {
    /// No snapshot yet: these lines become it, and nothing is judged.
    case baseline
    case unchanged
    /// The page changed: ask the model about this diff.
    case changed(PageWatchDiff)
    /// The page changed in exactly a way judged before not to be what was asked for (`PageWatch.dismissed`): a page
    /// flipping between two states (an A/B test, a rotating banner) is asked about once per state, not at every check.
    case dismissed(PageWatchDiff)
}

/// Notify Me: a page Cra checks on a schedule for what the person described (Safari's Notify Me; Cra's own, Arc
/// had none). The page loads unseen in `profileID`'s profile, so a page behind a sign-in can be watched.
public struct PageWatch: Codable, Equatable, Sendable, Identifiable {
    /// What a person can write about what to look for.
    public static let maximumLookForLength = 300
    public static let maximumTitleLength = 120
    /// The history keeps the last 20 events. Unchanged and failed checks in a row share one, so these are mostly
    /// changes: at hourly checks of a page that changes daily, about three weeks of them.
    public static let maximumHistory = 20
    /// A failed check is tried again after 5 minutes, then 10, 20, 40 and so on, never later than 6 hours nor
    /// later than the watch's own interval: a page that's down for a moment is checked again soon, and one that
    /// stays down isn't loaded every few minutes.
    public static let firstRetryDelay: TimeInterval = 300
    public static let maximumRetryDelay: TimeInterval = 6 * 3600
    /// Failed checks in a row before the person is told the watch is broken (`PageWatchNotification.broken`): on the
    /// backoff that is over two hours of failing, so a site down for a moment says nothing.
    public static let failuresBeforeTelling = 6
    /// How many dismissed changes a watch remembers (`dismissed`).
    public static let maximumDismissed = 8

    public let id: UUID
    public var url: String
    /// The page's title when it was watched, for the list and the notification.
    public var title: String
    /// The profile the page loads in, as `Space.profileID`: nil is the Default profile. The app finds its folder with
    /// `SidebarStore.profilePath(profile:)`; a watch whose profile is gone loads in the Default one, as a space's does.
    public var profileID: UUID?
    /// What the person asked to be told about, in their words; empty means any change that isn't noise.
    public var lookFor: String
    public var interval: PageWatchInterval
    public var createdAt: Date
    /// When the last check ended, whatever it found.
    public var lastCheckedAt: Date?
    /// The page's text at the last check that loaded it (`PageWatchDiff.lines(from:)`); nil before the first.
    public var snapshot: [String]?
    /// Failed checks since the last one that loaded the page.
    public var failures: Int
    /// Oldest first, at most `maximumHistory`.
    public var history: [PageWatchEvent]
    /// What `lookFor` asks for, read from it by the model (`PageWatchJudging.condition(for:calls:)`); nil until then,
    /// for a watch for any change, and again once the sentence changes.
    public var condition: PageWatchCondition?
    /// The changes last judged not to be what was asked for, as `PageWatchDiff.signature`, oldest first, at most
    /// `maximumDismissed`. Only whole changes, never single lines: the same lines coming and going is the same answer,
    /// while a line seen before can mean something new beside different ones (a price that returns from above is a
    /// drop). Emptied when the sentence changes.
    public var dismissed: [String]
    /// The line of the page the number asked about was last read from (`PageWatchJudging.Result.reading`); nil until
    /// one was, for a watch not about a number, and again once the sentence changes. While that line is still on the
    /// page the number hasn't changed, whatever other amount appeared beside it (`PageWatchJudging.decide`).
    public var reading: String?

    public init(id: UUID = UUID(), url: String, title: String, profileID: UUID? = nil, lookFor: String = "",
                interval: PageWatchInterval = .daily, createdAt: Date, lastCheckedAt: Date? = nil, snapshot: [String]? = nil,
                failures: Int = 0, history: [PageWatchEvent] = [], condition: PageWatchCondition? = nil,
                dismissed: [String] = [], reading: String? = nil) {
        self.id = id
        self.url = url
        self.title = Self.cleanTitle(title)
        self.profileID = profileID
        self.lookFor = Self.cleanLookFor(lookFor)
        self.interval = interval
        self.createdAt = createdAt
        self.lastCheckedAt = lastCheckedAt
        self.snapshot = snapshot.map(PageWatchDiff.snapshot)
        self.failures = max(0, failures)
        self.history = Array(history.suffix(Self.maximumHistory))
        self.condition = self.lookFor.isEmpty ? nil : condition
        self.dismissed = Array(dismissed.suffix(Self.maximumDismissed))
        self.reading = self.condition?.isNumeric == true ? reading.map(Self.cleanReading) : nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, title, profileID, lookFor, interval, createdAt, lastCheckedAt, snapshot, failures, history, condition, dismissed
        case reading
    }

    /// Only `id` and `url` are needed; anything else missing or unreadable (an interval a newer Cra added) loads as
    /// the default, so one odd field never costs the watch.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        url = try c.decode(String.self, forKey: .url)
        title = Self.cleanTitle((try? c.decodeIfPresent(String.self, forKey: .title)) ?? "")
        profileID = try? c.decodeIfPresent(UUID.self, forKey: .profileID)
        lookFor = Self.cleanLookFor((try? c.decodeIfPresent(String.self, forKey: .lookFor)) ?? "")
        interval = (try? c.decodeIfPresent(PageWatchInterval.self, forKey: .interval)) ?? .daily
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? .distantPast
        lastCheckedAt = try? c.decodeIfPresent(Date.self, forKey: .lastCheckedAt)
        snapshot = (try? c.decodeIfPresent([String].self, forKey: .snapshot)).map(PageWatchDiff.snapshot)
        failures = max(0, (try? c.decodeIfPresent(Int.self, forKey: .failures)) ?? 0)
        let events = (try? c.decodeIfPresent([Lossy<PageWatchEvent>].self, forKey: .history)) ?? []
        history = Array(events.compactMap(\.value).suffix(Self.maximumHistory))
        // Absent before Notify Me read sentences ahead of judging, and unreadable from a newer Cra: read again.
        condition = lookFor.isEmpty ? nil : try? c.decodeIfPresent(PageWatchCondition.self, forKey: .condition)
        dismissed = Array(((try? c.decodeIfPresent([String].self, forKey: .dismissed)) ?? []).suffix(Self.maximumDismissed))
        reading = condition?.isNumeric == true ? (try? c.decodeIfPresent(String.self, forKey: .reading)).map(Self.cleanReading) : nil
    }

    /// Whether `url` is this watch's page: the same address without its #fragment, scheme and host in any case (as
    /// `PageWatches.watch(url:profileID:)` matches). A tab showing it is the one a notification goes to.
    public func isPage(_ url: String) -> Bool {
        PageWatches.address(url) == PageWatches.address(self.url)
    }

    /// Whether the person asked for any change rather than something in particular.
    public var watchesAnyChange: Bool { lookFor.isEmpty }

    /// The last event, if any.
    public var lastEvent: PageWatchEvent? { history.last }

    /// Whether it has failed often enough in a row that the person is told (`failuresBeforeTelling`).
    public var isBroken: Bool { failures >= Self.failuresBeforeTelling }

    /// One line, without surrounding whitespace, at most `maximumLookForLength` characters.
    public static func cleanLookFor(_ text: String) -> String {
        String(oneLine(text).prefix(maximumLookForLength))
    }

    /// One line, bounded like a snapshot's.
    static func cleanReading(_ line: String) -> String {
        String(oneLine(line).prefix(PageWatchDiff.maximumLineLength))
    }

    static func cleanTitle(_ text: String) -> String {
        String(oneLine(text).prefix(maximumTitleLength))
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Scheduling

    /// How long after `failures` failed checks in a row the page is tried again (`firstRetryDelay` doubling, at
    /// most `maximumRetryDelay` and the interval).
    public static func retryDelay(failures: Int, interval: PageWatchInterval) -> TimeInterval {
        guard failures > 0 else { return interval.seconds }
        // 2^7 * 5 minutes is already past the ceiling; stopping there keeps the power from overflowing.
        let doubled = firstRetryDelay * pow(2, Double(min(failures - 1, 7)))
        return min(doubled, maximumRetryDelay, interval.seconds)
    }

    /// When the next check is owed: at once for a page never checked, else one interval (or retry delay) after the
    /// last check. Counted from the last check rather than from a timetable, so a Mac that slept through several
    /// intervals owes one check when it wakes, not one per interval missed.
    public func dueDate() -> Date {
        guard let lastCheckedAt else { return .distantPast }
        return lastCheckedAt.addingTimeInterval(Self.retryDelay(failures: failures, interval: interval))
    }

    /// Due at `dueDate` itself. A last check later than `now` (the clock was set back) makes the watch due, else it
    /// would wait for the old clock to come round again.
    public func isDue(now: Date) -> Bool {
        if let lastCheckedAt, lastCheckedAt > now { return true }
        return now.isAtOrAfter(dueDate())
    }

    // MARK: Checking

    /// `lines` set against the snapshot. `lines` is held to a snapshot's bounds first, the way `recording` stores it,
    /// so a page longer than the cap compares its kept part.
    public func comparing(_ lines: [String]) -> PageWatchComparison {
        guard let snapshot else { return .baseline }
        let diff = PageWatchDiff(old: snapshot, new: PageWatchDiff.snapshot(lines))
        if diff.isEmpty { return .unchanged }
        return dismissed.contains(diff.signature) ? .dismissed(diff) : .changed(diff)
    }

    /// The watch after a check that ended at `now`.
    public func recording(_ check: PageWatchCheck, at now: Date) -> PageWatch {
        var w = self
        w.lastCheckedAt = now
        switch check {
        case .failed(let reason):
            w.fail(reason, at: now)
        case .loaded(let lines, let answer):
            let comparison = comparing(lines)
            if case .changed = comparison, answer == nil {
                w.fail(.model, at: now)
                return w
            }
            w.snapshot = PageWatchDiff.snapshot(lines)
            w.failures = 0
            switch comparison {
            case .baseline:
                // Already so when the watch began: said once, here. Anything else at the baseline is no event.
                if let a = answer?.cleaned(), a.matches {
                    w.append(PageWatchEvent(checkedAt: now, outcome: .matched, summary: a.summary))
                }
            case .unchanged:
                // The same page, but a sentence read since (it was edited) that the page already meets.
                if let a = answer?.cleaned(), a.matches {
                    w.append(PageWatchEvent(checkedAt: now, outcome: .matched, summary: a.summary))
                } else {
                    w.append(PageWatchEvent(checkedAt: now, outcome: .unchanged))
                }
            case .changed(let diff):
                let a = (answer ?? PageWatchAnswer(matches: false, summary: "")).cleaned()
                w.append(PageWatchEvent(checkedAt: now, outcome: a.matches ? .matched : .changed, summary: a.summary))
                if !a.matches { w.dismiss(diff.signature) }
            case .dismissed(let diff):
                // Judged before; whatever answer came with it, the earlier one stands. Checks like this in a row
                // share one event, or a page flipping hourly would fill the history with its two states.
                let summary = PageWatchJudging.noMatch(diff).cleaned().summary
                if w.history.last?.outcome == .changed, w.history.last?.seenBefore == true {
                    w.history[w.history.count - 1].checkedAt = now
                    w.history[w.history.count - 1].summary = summary
                } else {
                    w.append(PageWatchEvent(checkedAt: now, outcome: .changed, summary: summary, seenBefore: true))
                }
                w.dismiss(diff.signature)
            }
        }
        return w
    }

    /// `signature` as the latest dismissed change.
    private mutating func dismiss(_ signature: String) {
        dismissed.removeAll { $0 == signature }
        dismissed.append(signature)
        if dismissed.count > Self.maximumDismissed { dismissed.removeFirst(dismissed.count - Self.maximumDismissed) }
    }

    private mutating func fail(_ reason: PageWatchFailure, at now: Date) {
        failures += 1
        append(PageWatchEvent(checkedAt: now, outcome: .failed, reason: reason))
    }

    private mutating func append(_ event: PageWatchEvent) {
        if let last = history.last, last.outcome == event.outcome, event.outcome == .unchanged || event.outcome == .failed {
            history[history.count - 1].checkedAt = event.checkedAt
            history[history.count - 1].reason = event.reason
        } else {
            history.append(event)
            if history.count > Self.maximumHistory { history.removeFirst(history.count - Self.maximumHistory) }
        }
    }
}

/// An element that is nil when it can't be decoded, so one bad entry doesn't fail its list.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
