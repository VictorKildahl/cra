import CraCore
import Foundation
import Testing

/// Notify Me's watches: when each is checked, what a check leaves behind, and page-watches.json's list.
struct PageWatchTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let kettle = "https://shop.example.com/kettle"

    func watch(_ url: String = "https://shop.example.com/kettle", profile: UUID? = nil, lookFor: String = "the price drops below $100",
               interval: PageWatchInterval = .hourly) -> PageWatch {
        PageWatch(url: url, title: "Kettle | Example Shop", profileID: profile, lookFor: lookFor, interval: interval, createdAt: t0)
    }

    /// A watch whose first load (the baseline) ended at `at`.
    func checked(_ w: PageWatch, at: Date, lines: [String] = ["Kettle", "Price: $120"]) -> PageWatch {
        w.recording(.loaded(lines: lines, answer: nil), at: at)
    }

    // MARK: When a watch is due

    @Test func aNewWatchIsDueAtOnce() {
        #expect(watch().isDue(now: t0))
        #expect(watch().dueDate() == .distantPast)
    }

    @Test(arguments: PageWatchInterval.allCases)
    func aCheckedWatchIsDueOneIntervalLater(interval: PageWatchInterval) {
        let w = checked(watch(interval: interval), at: t0)
        #expect(w.dueDate() == t0.addingTimeInterval(interval.seconds))
        #expect(!w.isDue(now: t0.addingTimeInterval(interval.seconds - 1)))
        #expect(w.isDue(now: t0.addingTimeInterval(interval.seconds)), "due exactly at the boundary")
    }

    @Test func hourlyIsTheShortestInterval() {
        #expect(PageWatchInterval.allCases.map(\.seconds).min() == 3600)
        #expect(PageWatchInterval.allCases.map(\.title) == ["Every Hour", "Every Day", "Every Week"])
    }

    /// Counted from the last check, not a timetable: three days asleep owe one hourly check, then the next is an hour
    /// after it.
    @Test func aMacThatSleptOwesOneCheck() {
        let w = checked(watch(), at: t0)
        let awake = t0.addingTimeInterval(3 * 86_400)
        #expect(w.isDue(now: awake))
        let after = w.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), at: awake)
        #expect(!after.isDue(now: awake.addingTimeInterval(3599)))
        #expect(after.isDue(now: awake.addingTimeInterval(3600)))
        #expect(after.history == [PageWatchEvent(checkedAt: awake, outcome: .unchanged)])
    }

    @Test func aClockSetBackMakesTheWatchDue() {
        let w = checked(watch(interval: .weekly), at: t0)
        #expect(w.isDue(now: t0.addingTimeInterval(-60)), "it would otherwise wait for the old clock")
    }

    @Test func failedChecksBackOffToACeiling() {
        let daily = (1...10).map { PageWatch.retryDelay(failures: $0, interval: .daily) }
        #expect(daily == [300, 600, 1200, 2400, 4800, 9600, 19_200, 21_600, 21_600, 21_600])
        let hourly = (1...6).map { PageWatch.retryDelay(failures: $0, interval: .hourly) }
        #expect(hourly == [300, 600, 1200, 2400, 3600, 3600], "never later than the interval")
        #expect(PageWatch.retryDelay(failures: 0, interval: .weekly) == 604_800)
        #expect(PageWatch.retryDelay(failures: 1_000_000, interval: .weekly) == PageWatch.maximumRetryDelay)
    }

    @Test func aFailingWatchIsRetriedOnTheBackoffUntilItLoads() {
        var w = checked(watch(interval: .daily), at: t0)
        let t1 = t0.addingTimeInterval(86_400)
        w = w.recording(.failed, at: t1)
        #expect(w.failures == 1 && w.dueDate() == t1.addingTimeInterval(300))
        let t2 = t1.addingTimeInterval(300)
        w = w.recording(.failed, at: t2)
        #expect(w.failures == 2 && w.dueDate() == t2.addingTimeInterval(600))
        #expect(w.history.map(\.outcome) == [.failed] && w.history.last?.checkedAt == t2, "failures in a row share one event")
        #expect(w.snapshot == ["Kettle", "Price: $120"], "a failed check keeps the snapshot")
        let t3 = t2.addingTimeInterval(600)
        w = w.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), at: t3)
        #expect(w.failures == 0 && w.dueDate() == t3.addingTimeInterval(86_400))
    }

    @Test func theMostOverdueWatchIsCheckedFirst() {
        let a = checked(watch("https://a.example.com/"), at: t0)
        let b = checked(watch("https://b.example.com/", interval: .daily), at: t0.addingTimeInterval(-2 * 86_400))
        let c = watch("https://c.example.com/")
        var list = PageWatches(watches: [a, b, c])
        let now = t0.addingTimeInterval(3600)
        #expect(list.next(now: now)?.id == c.id, "never checked")
        list = list.recording(.loaded(lines: ["c"], answer: nil), for: c.id, at: now)
        #expect(list.next(now: now)?.id == b.id, "a day overdue")
        list = list.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), for: b.id, at: now)
        #expect(list.next(now: now)?.id == a.id, "due just now")
        list = list.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), for: a.id, at: now)
        #expect(list.next(now: now) == nil)
        #expect(list.next(now: now.addingTimeInterval(3600))?.id == a.id, "a and c are due together: the earlier added")
    }

    // MARK: What a check leaves behind

    @Test func theFirstLoadIsTheBaselineAndJudgesNothing() {
        let w = watch()
        #expect(w.comparing(["Kettle"]) == .baseline)
        let after = w.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), at: t0)
        #expect(after.snapshot == ["Kettle", "Price: $120"] && after.history.isEmpty && after.lastCheckedAt == t0)
    }

    @Test func unchangedChecksInARowShareOneEvent() {
        var w = checked(watch(), at: t0)
        #expect(w.comparing(["  kettle ", "PRICE:  $120"]) == .unchanged)
        let t1 = t0.addingTimeInterval(3600), t2 = t0.addingTimeInterval(7200)
        w = w.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), at: t1)
        w = w.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), at: t2)
        #expect(w.history == [PageWatchEvent(checkedAt: t2, outcome: .unchanged)])
    }

    @Test func aChangeIsRecordedAsMatchedOrNot() {
        let w = checked(watch(), at: t0)
        let t1 = t0.addingTimeInterval(3600)
        guard case .changed(let diff) = w.comparing(["Kettle", "Price: $95"]) else { Issue.record("not a change"); return }
        #expect(diff.added == ["Price: $95"] && diff.removed == ["Price: $120"])
        let matched = w.recording(.loaded(lines: ["Kettle", "Price: $95"], answer: PageWatchAnswer(matches: true, summary: "  \"The price dropped to $95.\" ")), at: t1)
        #expect(matched.history == [PageWatchEvent(checkedAt: t1, outcome: .matched, summary: "The price dropped to $95.")])
        #expect(matched.snapshot == ["Kettle", "Price: $95"])
        let other = w.recording(.loaded(lines: ["Kettle", "Price: $120", "Now in green"], answer: PageWatchAnswer(matches: false, summary: "")), at: t1)
        #expect(other.history == [PageWatchEvent(checkedAt: t1, outcome: .changed, summary: PageWatchAnswer.changedSummary)])
        #expect(other.snapshot == ["Kettle", "Price: $120", "Now in green"])
    }

    /// The model couldn't answer: the change waits for the next try instead of becoming the snapshot unjudged.
    @Test func aChangeWithoutAnAnswerIsJudgedAtTheNextTry() {
        let w = checked(watch(), at: t0)
        let t1 = t0.addingTimeInterval(3600)
        let unjudged = w.recording(.loaded(lines: ["Kettle", "Price: $95"], answer: nil), at: t1)
        #expect(unjudged.snapshot == ["Kettle", "Price: $120"] && unjudged.failures == 1)
        #expect(unjudged.history.map(\.outcome) == [.failed])
        #expect(unjudged.isDue(now: t1.addingTimeInterval(PageWatch.firstRetryDelay)))
        guard case .changed = unjudged.comparing(["Kettle", "Price: $95"]) else { Issue.record("the change was lost"); return }
    }

    @Test func theHistoryKeepsTheLatestEvents() {
        var w = checked(watch(), at: t0)
        for i in 1...30 {
            w = w.recording(.loaded(lines: ["Kettle", "Price: $\(100 + i)"], answer: PageWatchAnswer(matches: false, summary: "Price \(i)")),
                            at: t0.addingTimeInterval(Double(i) * 3600))
        }
        #expect(w.history.count == PageWatch.maximumHistory)
        #expect(w.history.first?.summary == "Price 11" && w.history.last?.summary == "Price 30")
    }

    @Test func whatToLookForIsOneBoundedLine() {
        let w = watch(lookFor: "  when\nregistration\topens  ")
        #expect(w.lookFor == "when registration opens" && !w.watchesAnyChange)
        #expect(watch(lookFor: String(repeating: "a", count: 1000)).lookFor.count == PageWatch.maximumLookForLength)
        #expect(watch(lookFor: " \n ").watchesAnyChange)
    }

    // MARK: The list

    @Test func addingStopsAtTenAndSaysWhy() throws {
        var list = PageWatches()
        for i in 0..<PageWatches.maximumWatches {
            list = try list.adding(watch("https://shop.example.com/\(i)"), incognito: false).get()
        }
        #expect(!list.canAdd)
        #expect(list.adding(watch("https://shop.example.com/eleven"), incognito: false) == .failure(.limitReached))
        #expect(PageWatchAddRefusal.limitReached.message.contains("10"))
        #expect(try list.removing(id: list.watches[3].id).adding(watch("https://shop.example.com/eleven"), incognito: false).get().watches.count == 10)
    }

    @Test func aPageIsWatchedOncePerProfile() throws {
        let work = UUID()
        let list = try PageWatches().adding(watch(), incognito: false).get()
        #expect(list.adding(watch("HTTPS://Shop.Example.com/kettle#reviews"), incognito: false) == .failure(.alreadyWatched))
        #expect(list.watch(url: "https://shop.example.com/kettle#top", profileID: nil)?.id == list.watches[0].id)
        #expect(list.adding(list.watches[0], incognito: false) == .failure(.alreadyWatched))
        #expect(try list.adding(watch(profile: work), incognito: false).get().watches.count == 2, "another profile is another page")
        #expect(try list.adding(watch("https://shop.example.com/kettle?colour=green"), incognito: false).get().watches.count == 2)
    }

    /// The tab a notification goes to shows the watch's page by the same rule.
    @Test func aWatchKnowsItsPageAsTheListMatchesIt() {
        let w = watch()
        #expect(w.isPage("HTTPS://Shop.Example.com/kettle#reviews"))
        #expect(!w.isPage("https://shop.example.com/kettle?colour=green"))
        #expect(!w.isPage("https://shop.example.com/kettles"))
    }

    @Test func addingRefusesWhatThePolicyRefuses() {
        #expect(PageWatches().adding(watch(), incognito: true) == .failure(.notAllowed(.incognito)))
        #expect(PageWatches().adding(watch("http://192.168.1.1/"), incognito: false) == .failure(.notAllowed(.localNetwork)))
        #expect(PageWatchAddRefusal.notAllowed(.localNetwork).message == PageWatchPolicy.Refusal.localNetwork.message)
    }

    @Test func editingChangesTheSentenceAndInterval() throws {
        let list = try PageWatches().adding(checked(watch(), at: t0), incognito: false).get()
        let id = list.watches[0].id
        let edited = list.editing(id: id, lookFor: " it's back\nin stock ", interval: .daily)
        let w = try #require(edited.watch(id: id))
        #expect(w.lookFor == "it's back in stock" && w.interval == .daily)
        #expect(w.snapshot == list.watches[0].snapshot, "the page's snapshot stays")
        #expect(w.dueDate() == t0.addingTimeInterval(86_400))
        #expect(list.editing(id: UUID(), lookFor: "x", interval: .weekly) == list)
        #expect(edited.removing(id: id).watches.isEmpty)
    }

    /// The sentence's reading belongs to the sentence: a new one drops it, the same one (or only a new interval) keeps it.
    @Test func editingTheSentenceDropsItsReading() throws {
        let read = PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is the price below $100?")
        let list = try PageWatches().adding(watch(), incognito: false).get().keeping(read, for: watch().id, sentence: "x")
        let id = list.watches[0].id
        let kept = list.keeping(read, for: id, sentence: " the price drops  below $100")
        #expect(kept.watch(id: id)?.condition == read)
        #expect(kept.editing(id: id, lookFor: "the price drops below $100 ", interval: .weekly).watch(id: id)?.condition == read)
        #expect(kept.editing(id: id, lookFor: "the price drops below $90", interval: .hourly).watch(id: id)?.condition == nil)
        #expect(list.watch(id: id)?.condition == nil, "another watch's id keeps nothing here")
    }

    /// A reading that finished after the sentence was edited is about the old sentence.
    @Test func aStaleReadingIsNotKept() throws {
        let list = try PageWatches().adding(watch(), incognito: false).get()
        let id = list.watches[0].id
        let read = PageWatchCondition(kind: .other, question: "Is it in stock?")
        #expect(list.keeping(read, for: id, sentence: "it is back in stock").watch(id: id)?.condition == nil)
        let anyChange = try PageWatches().adding(watch(lookFor: ""), incognito: false).get()
        #expect(anyChange.keeping(read, for: anyChange.watches[0].id, sentence: "").watches[0].condition == nil, "nothing to read without a sentence")
        #expect(PageWatch(url: kettle, title: "", lookFor: " ", createdAt: t0, condition: read).condition == nil)
    }

    @Test func aCheckOfARemovedWatchIsDropped() throws {
        let list = try PageWatches().adding(watch(), incognito: false).get()
        let id = list.watches[0].id
        #expect(list.removing(id: id).recording(.failed, for: id, at: t0) == PageWatches())
    }

    // MARK: The file

    @Test func anOlderFileMissingKeysStillLoads() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(PageWatches.self, from: Data("{}".utf8)) == PageWatches())
        let file = #"{"watches":[{"id":"E0000000-0000-0000-0000-000000000001","url":"https://a.example.com/"},{"url":"https://b.example.com/"}]}"#
        let list = try decoder.decode(PageWatches.self, from: Data(file.utf8))
        let w = try #require(list.watches.first)
        #expect(list.watches.count == 1, "a watch without an id is left out, not the file")
        #expect(w.url == "https://a.example.com/" && w.title.isEmpty && w.lookFor.isEmpty && w.interval == .daily)
        #expect(w.profileID == nil && w.snapshot == nil && w.lastCheckedAt == nil && w.failures == 0 && w.history.isEmpty)
        #expect(w.condition == nil)
        #expect(w.isDue(now: t0))
    }

    @Test func aWatchSavesAndLoadsUnchanged() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var w = checked(watch(profile: UUID()), at: t0)
        w.condition = PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is the price below $100?")
        w = w.recording(.loaded(lines: ["Kettle", "Price: $95"], answer: PageWatchAnswer(matches: true, summary: "Down to $95.")), at: t0.addingTimeInterval(3600))
        let list = PageWatches(watches: [w])
        #expect(try decoder.decode(PageWatches.self, from: encoder.encode(list)) == list)
    }

    // MARK: The switch

    /// settings.json from before the switch loads with it off; usage reports may name it.
    @Test func theSwitchIsOffUntilTurnedOn() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"tidyGroupNames": true}"#.utf8))
        #expect(!old.notifyMe)
        #expect(!AppSettings().notifyMe)
        var on = AppSettings()
        on.notifyMe = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        #expect(back.notifyMe)
        #expect(UsageStats.reportedSettings.contains("notifyMe"))
    }
}
