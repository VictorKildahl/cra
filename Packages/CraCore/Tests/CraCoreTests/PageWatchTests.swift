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
        w = w.recording(.failed(.load), at: t1)
        #expect(w.failures == 1 && w.dueDate() == t1.addingTimeInterval(300))
        let t2 = t1.addingTimeInterval(300)
        w = w.recording(.failed(.load), at: t2)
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

    /// A limit read after the baseline (the sentence edited, or its first reading failed) is asked about the page as it
    /// stands; an unchanged page that already meets it is a match, said once.
    @Test func anUnchangedPageThatMeetsANewlyReadLimitIsAMatch() {
        let w = checked(watch(), at: t0)
        let t1 = t0.addingTimeInterval(3600)
        let lines = ["Kettle", "Price: $120"]
        let met = w.recording(.loaded(lines: lines, answer: PageWatchAnswer(matches: true, summary: " Price: $120 ")), at: t1)
        #expect(met.history == [PageWatchEvent(checkedAt: t1, outcome: .matched, summary: "Price: $120")])
        #expect(met.snapshot == lines && met.failures == 0)
        let notMet = w.recording(.loaded(lines: lines, answer: PageWatchAnswer(matches: false, summary: "")), at: t1)
        #expect(notMet.history == [PageWatchEvent(checkedAt: t1, outcome: .unchanged)])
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

    @Test func aWatchDistinguishesSpacesFromLiteralPercentEscapes() {
        let saved = watch(kettle + "?filter[]=red%20blue")
        let list = PageWatches(watches: [saved])
        #expect(list.watch(url: kettle + "?filter%5B%5D=red%20blue#top", profileID: nil)?.id == saved.id)
        #expect(list.watch(url: kettle + "?filter%5B%5D=red%2520blue", profileID: nil) == nil)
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
        #expect(list.removing(id: id).recording(.failed(.load), for: id, at: t0) == PageWatches())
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

    // MARK: Already so when the watch began

    /// Watched with the price already under the amount: the baseline says so, once.
    @Test func aBaselineThatAlreadyMatchesIsAnEvent() {
        let met = watch().recording(.loaded(lines: ["Kettle", "Price: $95"], answer: PageWatchAnswer(matches: true, summary: "Price: $95")), at: t0)
        #expect(met.snapshot == ["Kettle", "Price: $95"] && met.failures == 0)
        #expect(met.history == [PageWatchEvent(checkedAt: t0, outcome: .matched, summary: "Price: $95")])
        let notMet = watch().recording(.loaded(lines: ["Kettle", "Price: $120"], answer: PageWatchAnswer(matches: false, summary: "Kettle")), at: t0)
        #expect(notMet.snapshot == ["Kettle", "Price: $120"] && notMet.history.isEmpty, "a baseline that doesn't match is no event")
    }

    @Test func onlyALimitIsJudgedAtTheBaseline() {
        let limit = PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is the price below $100?")
        #expect(limit.judgedAtBaseline && PageWatchCondition(kind: .above, limit: 5, quantity: "stock", question: "?").judgedAtBaseline)
        for kind in [PageWatchCondition.Kind.decreases, .increases, .other] {
            #expect(!PageWatchCondition(kind: kind, quantity: "price", question: "Did it?").judgedAtBaseline, "\(kind)")
        }
    }

    // MARK: A watch that keeps failing

    @Test func aFailedCheckKeepsItsReason() {
        var w = checked(watch(), at: t0)
        let t1 = t0.addingTimeInterval(3600), t2 = t1.addingTimeInterval(300)
        w = w.recording(.failed(.load), at: t1)
        #expect(w.history == [PageWatchEvent(checkedAt: t1, outcome: .failed, reason: .load)])
        w = w.recording(.failed(.signIn), at: t2)
        #expect(w.history == [PageWatchEvent(checkedAt: t2, outcome: .failed, reason: .signIn)], "a run of failures says the latest reason")
        let unjudged = checked(watch(), at: t0).recording(.loaded(lines: ["Kettle", "Price: $95"], answer: nil), at: t1)
        #expect(unjudged.lastEvent?.reason == .model, "a change nobody could judge is the model's failure, not the page's")
        #expect(PageWatchEvent(checkedAt: t0, outcome: .unchanged, reason: .load).reason == nil, "only a failed event has one")
    }

    /// Told once, at the sixth failure in a row, with why; a check that loads starts the count again.
    @Test func aWatchThatKeepsFailingIsSaidOnce() {
        var w = checked(watch(), at: t0)
        var now = t0
        for n in 1...8 {
            now = now.addingTimeInterval(PageWatch.retryDelay(failures: n - 1, interval: .hourly))
            w = w.recording(.failed(.signIn), at: now)
            let notice = PageWatchNotification.broken(for: w)
            #expect((notice != nil) == (n == PageWatch.failuresBeforeTelling), "failure \(n)")
            #expect(w.isBroken == (n >= PageWatch.failuresBeforeTelling))
            if let notice {
                #expect(notice.title == "Kettle | Example Shop" && notice.body.contains("sign in"), "\(notice.body)")
            }
        }
        w = w.recording(.loaded(lines: ["Kettle", "Price: $120"], answer: nil), at: now.addingTimeInterval(3600))
        #expect(!w.isBroken && PageWatchNotification.broken(for: w) == nil)
        // On the backoff that failure comes over two hours after the first, whatever the interval.
        for interval in PageWatchInterval.allCases {
            let waits = (1..<PageWatch.failuresBeforeTelling).map { PageWatch.retryDelay(failures: $0, interval: interval) }
            #expect(waits.reduce(0, +) >= 2 * 3600, "\(interval)")
        }
    }

    @Test func everyReasonHasItsOwnNotice() {
        var bodies = Set<String>()
        for reason in PageWatchFailure.allCases {
            var w = checked(watch(), at: t0)
            for n in 1...PageWatch.failuresBeforeTelling { w = w.recording(.failed(reason), at: t0.addingTimeInterval(Double(n) * 7200)) }
            let body = PageWatchNotification.broken(for: w)?.body ?? ""
            #expect(!body.isEmpty && body.count <= PageWatchAnswer.maximumSummaryLength, "\(reason): \(body)")
            bodies.insert(body)
        }
        #expect(bodies.count == PageWatchFailure.allCases.count)
    }

    // MARK: A change judged before

    /// A page flipping between two states: each way is judged once, then known.
    @Test func aDismissedChangeIsKnownWhenItComesAgain() {
        let a = ["Kettle", "Price: $120", "Free delivery over $50"], b = ["Kettle", "Price: $120", "Free delivery over $40"]
        let no = PageWatchAnswer(matches: false, summary: "")
        var w = checked(watch(), at: t0, lines: a)
        var now = t0
        func next() -> Date { now = now.addingTimeInterval(3600); return now }
        guard case .changed(let there) = w.comparing(b) else { Issue.record("not a change"); return }
        w = w.recording(.loaded(lines: b, answer: no), at: next())
        #expect(w.dismissed == [there.signature])
        guard case .changed(let back) = w.comparing(a) else { Issue.record("the way back is another change"); return }
        #expect(back.signature != there.signature)
        w = w.recording(.loaded(lines: a, answer: no), at: next())
        #expect(w.comparing(b) == .dismissed(there), "the same change again")
        #expect(w.comparing(["Kettle", "Price: $95", "Free delivery over $40"]) != .dismissed(there), "not one with more in it")
        // Recorded without an answer: none was asked for. The snapshot follows the page.
        w = w.recording(.loaded(lines: b, answer: nil), at: next())
        #expect(w.snapshot == b && w.failures == 0)
        #expect(w.lastEvent == PageWatchEvent(checkedAt: now, outcome: .changed, summary: "Free delivery over $40", seenBefore: true))
        w = w.recording(.loaded(lines: a, answer: nil), at: next())
        #expect(w.history.count == 3 && w.lastEvent?.checkedAt == now && w.lastEvent?.summary == "Free delivery over $50",
                "repeats in a row share one event: \(w.history)")
        #expect(w.dismissed == [there.signature, back.signature], "the latest last")
    }

    @Test func aMatchIsNeverDismissed() {
        let a = ["Kettle", "Sold out"], b = ["Kettle", "In stock"]
        var w = checked(watch(lookFor: "it is in stock"), at: t0, lines: a)
        w = w.recording(.loaded(lines: b, answer: PageWatchAnswer(matches: true, summary: "In stock")), at: t0.addingTimeInterval(3600))
        w = w.recording(.loaded(lines: a, answer: PageWatchAnswer(matches: false, summary: "")), at: t0.addingTimeInterval(7200))
        guard case .changed = w.comparing(b) else { Issue.record("a restock seen before must be judged again"); return }
        #expect(w.dismissed.count == 1)
    }

    @Test func aWatchRemembersItsLastEightDismissedChanges() throws {
        var w = checked(watch(), at: t0, lines: ["Kettle", "0"])
        for n in 1...12 {
            w = w.recording(.loaded(lines: ["Kettle", "\(n)"], answer: PageWatchAnswer(matches: false, summary: "")), at: t0.addingTimeInterval(Double(n) * 3600))
        }
        #expect(w.dismissed.count == PageWatch.maximumDismissed)
        let list = try PageWatches().adding(w, incognito: false).get()
        #expect(list.editing(id: w.id, lookFor: w.lookFor, interval: .daily).watches[0].dismissed == w.dismissed, "the interval alone keeps them")
        #expect(list.editing(id: w.id, lookFor: "it is in stock", interval: .hourly).watches[0].dismissed.isEmpty, "a new sentence is a new question")
        let saved = try JSONDecoder().decode(PageWatch.self, from: JSONEncoder().encode(w))
        #expect(saved == w)
    }

    @Test func aReasonFromANewerCraLoadsAsNone() throws {
        let json = #"{"id":"E0000000-0000-0000-0000-000000000001","url":"https://shop.example.com/kettle","failures":2,"history":[{"checkedAt":0,"outcome":"failed","reason":"captcha"},{"checkedAt":60,"outcome":"failed","reason":"signIn"}]}"#
        let w = try JSONDecoder().decode(PageWatch.self, from: Data(json.utf8))
        #expect(w.history.map(\.reason) == [nil, .signIn] && w.dismissed.isEmpty)
    }

    // MARK: Where the number stands

    @Test func aReadingIsKeptForANumberAndDroppedWithTheSentence() throws {
        let limit = PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is the price below $100?")
        let w = watch()
        var list = try PageWatches().adding(w, incognito: false).get()
        #expect(list.keepingReading("Price: $120", for: w.id, sentence: w.lookFor).watches[0].reading == nil, "no number is watched before the sentence is read")
        list = list.keeping(limit, for: w.id, sentence: w.lookFor).keepingReading("  Price:   $120 ", for: w.id, sentence: w.lookFor)
        #expect(list.watches[0].reading == "Price: $120", "kept as a snapshot holds the line")
        #expect(list.keepingReading("Price: $95", for: w.id, sentence: "another sentence").watches[0].reading == "Price: $120", "a stale one is not")
        #expect(list.editing(id: w.id, lookFor: w.lookFor, interval: .daily).watches[0].reading == "Price: $120")
        #expect(list.editing(id: w.id, lookFor: "it is in stock", interval: .hourly).watches[0].reading == nil)
        let saved = try JSONDecoder().decode(PageWatches.self, from: JSONEncoder().encode(list))
        #expect(saved == list)
        let question = PageWatch(url: kettle, title: "", lookFor: "it is in stock", createdAt: t0,
                                 condition: PageWatchCondition(kind: .other, question: "Is it in stock?"), reading: "In stock")
        #expect(question.reading == nil, "a question has no number to stand anywhere")
    }

    // MARK: A sentence read on a page already watched

    /// The sentence was edited to a limit the unchanged page already meets: the check that read it says so.
    @Test func anUnchangedPageThatAlreadyMatchesIsAnEvent() {
        let w = checked(watch(), at: t0, lines: ["Kettle", "Price: $95"])
        let t1 = t0.addingTimeInterval(3600)
        let met = w.recording(.loaded(lines: ["Kettle", "Price: $95"], answer: PageWatchAnswer(matches: true, summary: "Price: $95")), at: t1)
        #expect(met.history == [PageWatchEvent(checkedAt: t1, outcome: .matched, summary: "Price: $95")] && met.failures == 0)
        let notMet = w.recording(.loaded(lines: ["Kettle", "Price: $95"], answer: PageWatchAnswer(matches: false, summary: "")), at: t1)
        #expect(notMet.history == [PageWatchEvent(checkedAt: t1, outcome: .unchanged)])
    }

    // MARK: Where a notification's click opens the page

    @Test func aClickOpensInASpaceOfTheWatchsProfile() {
        let work = UUID(), a = UUID(), b = UUID(), c = UUID(), private1 = UUID()
        let spaces = [PageWatchOpening.Space(id: a, profileID: nil), PageWatchOpening.Space(id: b, profileID: work),
                      PageWatchOpening.Space(id: c, profileID: work), PageWatchOpening.Space(id: private1, profileID: work, incognito: true)]
        #expect(PageWatchOpening.space(profileID: work, front: c, spaces: spaces) == c, "the one in front when it has the profile")
        #expect(PageWatchOpening.space(profileID: work, front: a, spaces: spaces) == b, "else the first that has it")
        #expect(PageWatchOpening.space(profileID: work, front: private1, spaces: spaces) == b, "never an incognito one")
        #expect(PageWatchOpening.space(profileID: nil, front: b, spaces: spaces) == a)
        // No space uses the profile any more: none of another account's, and the app makes one.
        #expect(PageWatchOpening.space(profileID: work, front: a, spaces: [spaces[0], spaces[3]]) == nil)
        #expect(PageWatchOpening.space(profileID: nil, front: b, spaces: [spaces[1]]) == nil)
    }
}
