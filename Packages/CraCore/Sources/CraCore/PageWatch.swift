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
        case .hourly: "Every Hour"
        case .daily: "Every Day"
        case .weekly: "Every Week"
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

    public init(checkedAt: Date, outcome: Outcome, summary: String? = nil) {
        self.checkedAt = checkedAt
        self.outcome = outcome
        self.summary = summary
    }
}

/// What a check found, for `PageWatches.recording(_:for:at:)`.
public enum PageWatchCheck: Equatable, Sendable {
    /// The page didn't load or had no readable text.
    case failed
    /// The page's snapshot (`PageWatchDiff.lines(from:)`), and the model's answer when the page changed. A changed page
    /// recorded without an answer counts as a failed check and keeps the old snapshot, so the change is judged at the
    /// next try instead of being lost. A model that refused to answer should be recorded with an empty answer instead
    /// (`PageWatchAnswer(matches: false, summary: "")`), which moves the snapshot on.
    case loaded(lines: [String], answer: PageWatchAnswer?)
}

/// A page's text set against a watch's snapshot (`PageWatch.comparing`).
public enum PageWatchComparison: Equatable, Sendable {
    /// No snapshot yet: these lines become it, and nothing is judged.
    case baseline
    case unchanged
    /// The page changed: ask the model about this diff.
    case changed(PageWatchDiff)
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

    public init(id: UUID = UUID(), url: String, title: String, profileID: UUID? = nil, lookFor: String = "",
                interval: PageWatchInterval = .daily, createdAt: Date, lastCheckedAt: Date? = nil, snapshot: [String]? = nil,
                failures: Int = 0, history: [PageWatchEvent] = [], condition: PageWatchCondition? = nil) {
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
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, title, profileID, lookFor, interval, createdAt, lastCheckedAt, snapshot, failures, history, condition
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

    /// One line, without surrounding whitespace, at most `maximumLookForLength` characters.
    public static func cleanLookFor(_ text: String) -> String {
        String(oneLine(text).prefix(maximumLookForLength))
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
        return diff.isEmpty ? .unchanged : .changed(diff)
    }

    /// The watch after a check that ended at `now`.
    public func recording(_ check: PageWatchCheck, at now: Date) -> PageWatch {
        var w = self
        w.lastCheckedAt = now
        switch check {
        case .failed:
            w.fail(at: now)
        case .loaded(let lines, let answer):
            let comparison = comparing(lines)
            if case .changed = comparison, answer == nil {
                w.fail(at: now)
                return w
            }
            w.snapshot = PageWatchDiff.snapshot(lines)
            w.failures = 0
            switch comparison {
            case .baseline: break
            case .unchanged: w.append(PageWatchEvent(checkedAt: now, outcome: .unchanged))
            case .changed:
                let a = (answer ?? PageWatchAnswer(matches: false, summary: "")).cleaned()
                w.append(PageWatchEvent(checkedAt: now, outcome: a.matches ? .matched : .changed, summary: a.summary))
            }
        }
        return w
    }

    private mutating func fail(at now: Date) {
        failures += 1
        append(PageWatchEvent(checkedAt: now, outcome: .failed))
    }

    private mutating func append(_ event: PageWatchEvent) {
        if let last = history.last, last.outcome == event.outcome, event.outcome == .unchanged || event.outcome == .failed {
            history[history.count - 1].checkedAt = event.checkedAt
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
