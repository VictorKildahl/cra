import Foundation

/// Max ▸ Notify Me with the production service and notifier, a manual clock, a scripted site and a scripted model: what
/// each check leaves in page-watches.json and which notifications go out, never the wall clock or a real page.
@main
enum PageWatchServiceTests {
    private static var checks = 0

    @MainActor
    static func main() async {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-page-watch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        setenv("CRA_DATA_DIR", data.path, 1)
        await nothingRunsWhileOffOrWithoutTheModel()
        await theFirstCheckIsABaselineThatOnlyReadsTheSentence()
        await anUnchangedPageAsksNothing()
        await aMatchNotifiesOnceAndMovesTheSnapshot()
        await aChangeThatDoesNotMatchIsKeptQuietly()
        await aLineThatAnswersTheQuestionNotifiesInThePagesWords()
        await aLineThatCannotTellAsksAboutAllTheLines()
        await aWatchForAnyChangeAsksOnce()
        await aPageThatFailsIsTriedAgainOnTheBackoff()
        await aModelErrorKeepsTheSnapshotForTheNextTry()
        await aFailureAtAnyStageKeepsTheSnapshot()
        await aRefusalMovesOn()
        await aCheckCancelledBetweenStagesRecordsNothing()
        await oneCheckAtATime()
        await aWatchRemovedMidCheckStaysRemoved()
        await anEditedSentenceDropsTheStaleAnswer()
        await theModelGoingAwayMidCheckRecordsNothing()
        await aRedirectAwayFromThePageIsAFailure()
        await checkNowChecksAPageNotDue()
        await aStuckCheckTimesOut()
        await addingAsksForPermissionOnceAndRefusesWhatCraCoreRefuses()
        await theWatchesSurviveARelaunch()
        print("Page watch: \(checks) checks passed")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    static let kettle = "https://shop.example.com/kettle"
    static let before = ["Kettle", "Price: $120", "Free delivery over $50"]
    static let after = ["Kettle", "Price: $95", "Free delivery over $50"]

    /// The web as the checks see it: each address's text, or nil for a page that doesn't load. `hold` keeps a load
    /// going until `release`.
    @MainActor
    final class Site {
        var pages: [String: PageWatchContent.Page] = [:]
        var loads: [(url: String, profilePath: String?)] = []
        var hold = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func serve(_ lines: [String], at url: String = kettle, finalURL: String? = nil, status: Int = 200) {
            pages[url] = PageWatchContent.Page(url: finalURL ?? url, title: "Kettle", text: lines.joined(separator: "\n"), status: status)
        }
        func load(_ url: String, _ profilePath: String?) async -> PageWatchContent.Page? {
            loads.append((url, profilePath))
            if hold { await withCheckedContinuation { waiting.append($0) } }
            return pages[url]
        }
        func release() { waiting.forEach { $0.resume() }; waiting.removeAll() }
    }

    /// The model, scripted stage by stage: by default it reads "the price drops below $100" as a limit of 100 and
    /// copies $120 and $95 as the price, so the kettle's drop matches by comparison. `hold` keeps every call waiting
    /// until `release`, `holdStage` only that stage's.
    @MainActor
    final class Model {
        var condition = PageWatchReply.answer(PageWatchConditionReply(number: "price", direction: .fallsBelow, amount: "$100"))
        var question = PageWatchReply.answer("Is the price below $100?")
        var amounts = PageWatchReply.answer(PageWatchAmountsReply(before: "$120", after: "$95"))
        var evidence = PageWatchReply.answer(0)
        var line = PageWatchReply.answer(PageWatchLineAnswer.no)
        var lines = PageWatchReply.answer(PageWatchLineAnswer.no)
        var anyChange = PageWatchReply.answer(PageWatchAnswer(matches: true, summary: "  **A new kettle is listed.**  "))
        var asked: [PageWatchModelRequest] = []
        var available = true
        var hold = false
        var holdStage: PageWatchPrompt.Stage?
        private var waiting: [CheckedContinuation<Void, Never>] = []

        var calls: PageWatchModelCalls {
            PageWatchModelCalls(condition: { await self.reply($0, self.condition) }, question: { await self.reply($0, self.question) },
                                amounts: { await self.reply($0, self.amounts) }, evidence: { await self.reply($0, self.evidence) },
                                line: { await self.reply($0, self.line) }, lines: { await self.reply($0, self.lines) },
                                anyChange: { await self.reply($0, self.anyChange) })
        }

        /// The stages asked, in order.
        var stages: [PageWatchPrompt.Stage] { asked.map(\.stage) }

        private func reply<Value>(_ request: PageWatchModelRequest, _ scripted: @autoclosure () -> PageWatchReply<Value>) async -> PageWatchReply<Value> {
            asked.append(request)
            if hold || holdStage == request.stage { await withCheckedContinuation { waiting.append($0) } }
            return scripted()
        }

        func release() { waiting.forEach { $0.resume() }; waiting.removeAll() }
    }

    /// Notification Center as macOS would hold it.
    @MainActor
    final class Center: PageWatchNotificationCenter {
        var answer = PageWatchNotificationPermission.allowed
        var state = PageWatchNotificationPermission.notAsked
        var prompts = 0
        var posted: [(title: String, body: String, info: [String: String])] = []
        func permission() async -> PageWatchNotificationPermission { state }
        func requestPermission() async -> PageWatchNotificationPermission {
            prompts += 1
            state = answer
            return state
        }
        func post(identifier: String, title: String, body: String, userInfo: [String: String]) { posted.append((title, body, userInfo)) }
    }

    @MainActor
    final class Fixture {
        let clock = ManualScheduler(now: Date(timeIntervalSince1970: 1_800_000_000))
        let site = Site()
        let model = Model()
        let center = Center()
        var enabled = true
        let fileName: String
        let notifier: PageWatchNotifier
        var service: PageWatchService!
        /// What Cra showed of each match (the unread dot and toast).
        var shown: [PageWatchNotification.Content] = []

        init(fileName: String = "page-watches-\(UUID().uuidString).json") {
            self.fileName = fileName
            var shownBox: (PageWatchNotification.Content) -> Void = { _ in }
            notifier = PageWatchNotifier(center: center) { _, content in shownBox(content) }
            shownBox = { [unowned self] in self.shown.append($0) }
            makeService()
        }

        /// A service on the same file, as Cra relaunched.
        func makeService() {
            let site = self.site, model = self.model, notifier = self.notifier
            service = PageWatchService(clock: clock, file: JSONStore(fileName), load: { await site.load($0, $1) },
                                       model: model.calls, notify: { notifier.deliver($0, answer: $1) },
                                       watchAdded: { notifier.requestPermissionIfNeeded() },
                                       modelAvailable: { model.available }, enabled: { [unowned self] in self.enabled },
                                       profilePath: { $0.map { "/profiles/\($0.uuidString)" } }, language: { "English" })
            service.start()
        }

        @discardableResult
        func watch(_ url: String = kettle, lookFor: String = "the price drops below $100", profile: UUID? = nil) -> PageWatch {
            guard case .success(let w) = service.add(url: url, title: "Kettle | Example Shop", profileID: profile, lookFor: lookFor,
                                                      interval: .hourly, incognito: false) else { fatalError("not added") }
            return w
        }

        func current(_ id: UUID) -> PageWatch? { service.watches.watch(id: id) }

        /// Lets the service's tasks run to where they wait.
        func settle() async { for _ in 0..<50 { await Task.yield() } }

        func advance(_ seconds: TimeInterval) async {
            clock.advance(by: seconds)
            await settle()
        }

        /// To the tick after the watch's next check is owed.
        func untilDue(_ id: UUID) async {
            guard let due = current(id)?.dueDate() else { return }
            await advance(max(0, due.timeIntervalSince(clock.now)) + PageWatchService.tickInterval)
        }
    }

    @MainActor
    private static func nothingRunsWhileOffOrWithoutTheModel() async {
        let f = Fixture()
        f.enabled = false
        f.site.serve(before)
        let w = f.watch()
        await f.advance(3 * PageWatchService.tickInterval)
        expect(f.site.loads.isEmpty && f.current(w.id)?.lastCheckedAt == nil, "the setting off loads nothing")
        expect(!f.service.isOn, "off is off")
        f.enabled = true
        f.model.available = false
        await f.advance(3 * PageWatchService.tickInterval)
        expect(f.site.loads.isEmpty && f.current(w.id)?.snapshot == nil, "without the model nothing loads")
        f.model.available = true
        await f.advance(PageWatchService.tickInterval)
        expect(f.site.loads.count == 1 && f.current(w.id)?.snapshot == before, "the next tick once both are there takes the baseline")
    }

    @MainActor
    private static func theFirstCheckIsABaselineThatOnlyReadsTheSentence() async {
        let f = Fixture()
        f.site.serve(before)
        let profile = UUID()
        let w = f.watch(profile: profile)
        await f.settle()
        let now = f.current(w.id)
        expect(f.site.loads.count == 1, "a new watch is checked at once, without waiting for a tick")
        expect(f.site.loads.first?.profilePath == "/profiles/\(profile.uuidString)", "in the watch's profile")
        expect(now?.snapshot == before && now?.lastCheckedAt == f.clock.now && now?.history.isEmpty == true, "the baseline is the snapshot, no event")
        expect(f.model.stages == [.condition, .question], "the baseline reads the sentence: \(f.model.stages)")
        expect(f.model.asked.allSatisfy { $0.text == "the price drops below $100" && $0.lines.isEmpty && $0.diff.isEmpty
            && !$0.fitted.prompt.contains("Kettle") }, "from the sentence alone, without the page")
        expect(now?.condition == PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is the price below $100?"),
               "and keeps what it read: \(String(describing: now?.condition))")
        expect(f.center.posted.isEmpty && f.service.checkingID == nil, "judging nothing")
        // Read once: the next check asks nothing about the sentence.
        await f.untilDue(w.id)
        expect(f.model.asked.count == 2, "a sentence is read once")
    }

    @MainActor
    private static func anUnchangedPageAsksNothing() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        // Reflowed and re-cased: the same text.
        f.site.serve(["  KETTLE ", "Price:   $120", "", "Free delivery over $50"])
        await f.untilDue(w.id)
        expect(f.site.loads.count == 2, "loaded again an hour later")
        expect(f.current(w.id)?.lastEvent?.outcome == .unchanged && f.current(w.id)?.snapshot?.count == 3, "recorded as unchanged")
        expect(f.model.stages == [.condition, .question] && f.center.posted.isEmpty, "with no call about the page and no notification")
    }

    @MainActor
    private static func aMatchNotifiesOnceAndMovesTheSnapshot() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(after)
        await f.untilDue(w.id)
        expect(f.model.stages == [.condition, .question, .amounts], "a price watch asks only for the amounts: \(f.model.stages)")
        let request = f.model.asked.last
        expect(request?.diff.added == ["Price: $95"] && request?.diff.removed == ["Price: $120"], "with the changed lines only")
        expect(request?.text == "price" && request?.fitted.prompt.contains("Price: $95") == true, "and what the number is")
        expect(f.center.posted.count == 1, "one notification")
        expect(f.center.posted.first?.title == "Kettle | Example Shop" && f.center.posted.first?.body == "$95, was $120",
               "titled by the page, the amounts compared: \(f.center.posted.first.map { "\($0.title) / \($0.body)" } ?? "none")")
        expect(f.center.posted.first?.info[PageWatchNotifier.urlKey] == kettle, "a click opens the page")
        expect(f.shown.map(\.body) == ["$95, was $120"], "Cra shows it too")
        let now = f.current(w.id)
        expect(now?.snapshot == after && now?.lastEvent?.outcome == .matched && now?.lastEvent?.summary == "$95, was $120",
               "the snapshot moves on and the history says what matched")
        await f.untilDue(w.id)
        expect(f.center.posted.count == 1 && f.model.asked.count == 3, "the same page an hour later notifies nothing more")
    }

    /// The model copies $95 as the price, but no added line has it: the price didn't change, and the line asked about
    /// next shows nothing either.
    @MainActor
    private static func aChangeThatDoesNotMatchIsKeptQuietly() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(["Kettle", "Price: $120", "Free delivery over $40"])
        await f.untilDue(w.id)
        let now = f.current(w.id)
        expect(f.model.stages.suffix(2) == [.amounts, .evidence], "an amount not on the page goes to the question: \(f.model.stages)")
        expect(now?.lastEvent?.outcome == .changed && now?.lastEvent?.summary == "Free delivery over $40", "recorded as changed, in the page's words")
        expect(now?.snapshot?.last == "Free delivery over $40", "the snapshot moves on")
        expect(f.center.posted.isEmpty && f.shown.isEmpty, "nothing notified")
    }

    static let soldOut = ["Kettle", "Price: $120", "Sold out"]
    static let restocked = ["Kettle", "Price: $120", "In stock - ships today", "Add to basket"]

    /// A watch whose sentence isn't about a number, read at the baseline as a question.
    @MainActor
    private static func questionWatch(_ f: Fixture) async -> PageWatch {
        f.model.condition = .answer(PageWatchConditionReply(number: "", direction: .none, amount: ""))
        f.model.question = .answer("Is it in stock?")
        f.site.serve(soldOut)
        let w = f.watch(lookFor: "it is back in stock")
        await f.settle()
        return w
    }

    @MainActor
    private static func aLineThatAnswersTheQuestionNotifiesInThePagesWords() async {
        let f = Fixture()
        let w = await questionWatch(f)
        expect(f.current(w.id)?.condition?.kind == .other && f.current(w.id)?.condition?.question == "Is it in stock?", "read as a question")
        f.site.serve(restocked)
        f.model.evidence = .answer(1)
        f.model.line = .answer(.yes)
        await f.untilDue(w.id)
        expect(f.model.stages.suffix(2) == [.evidence, .line], "the line picked, then asked about alone: \(f.model.stages)")
        let picked = f.model.asked.last
        expect(picked?.lines == ["In stock - ships today"] && picked?.text == "Is it in stock?", "the one line and the question")
        expect(f.model.asked.dropLast().last?.fitted.prompt.contains("1. In stock - ships today") == true, "the lines were numbered")
        expect(f.center.posted.map(\.body) == ["In stock - ships today"], "the notification is the page's line")
        // A number past the lines shown is no line of the change.
        f.site.serve(soldOut)
        f.model.evidence = .answer(9)
        await f.untilDue(w.id)
        expect(f.model.stages.last == .evidence && f.current(w.id)?.lastEvent?.outcome == .changed, "a made-up line number matches nothing")
        expect(f.center.posted.count == 1, "and notifies nothing")
    }

    @MainActor
    private static func aLineThatCannotTellAsksAboutAllTheLines() async {
        let f = Fixture()
        let w = await questionWatch(f)
        f.site.serve(restocked)
        f.model.evidence = .answer(2)
        f.model.line = .answer(.doesNotSay)
        f.model.lines = .answer(.yes)
        await f.untilDue(w.id)
        expect(f.model.stages.suffix(3) == [.evidence, .line, .lines], "one line that can't tell, then all of them: \(f.model.stages)")
        expect(f.model.asked.last?.fitted.prompt.contains("Add to basket") == true && f.model.asked.last?.diff.removed == ["Sold out"],
               "with the whole change")
        expect(f.center.posted.map(\.body) == ["Add to basket"], "the notification is the line picked")
    }

    @MainActor
    private static func aWatchForAnyChangeAsksOnce() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch(lookFor: "")
        await f.settle()
        expect(f.model.asked.isEmpty, "nothing to read without a sentence")
        f.site.serve(after)
        await f.untilDue(w.id)
        expect(f.model.stages == [.anyChange], "one call about the whole change")
        expect(f.center.posted.map(\.body) == ["A new kettle is listed."], "with the model's sentence, cleaned")
        expect(f.current(w.id)?.condition == nil, "and no condition")
    }

    @MainActor
    private static func aPageThatFailsIsTriedAgainOnTheBackoff() async {
        let f = Fixture()
        let w = f.watch()
        await f.settle()
        expect(f.current(w.id)?.failures == 1 && f.current(w.id)?.lastEvent?.outcome == .failed, "a page that doesn't load is a failed check")
        let retry = PageWatch.retryDelay(failures: 1, interval: .hourly)
        await f.advance(retry - PageWatchService.tickInterval)
        expect(f.site.loads.count == 1, "not tried again before the backoff")
        await f.advance(PageWatchService.tickInterval)
        expect(f.site.loads.count == 2 && f.current(w.id)?.failures == 2, "tried at the backoff, failing again")
        await f.advance(PageWatch.retryDelay(failures: 2, interval: .hourly) - PageWatchService.tickInterval)
        expect(f.site.loads.count == 2, "the second wait is longer")
        f.site.serve(before)
        await f.advance(PageWatchService.tickInterval)
        let now = f.current(w.id)
        expect(f.site.loads.count == 3 && now?.failures == 0 && now?.snapshot == before, "once it loads the count clears and the baseline is taken")
        expect(f.model.stages == [.condition, .question], "a baseline after failures asks only about the sentence")
    }

    @MainActor
    private static func aModelErrorKeepsTheSnapshotForTheNextTry() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(after)
        f.model.amounts = .failed
        await f.untilDue(w.id)
        var now = f.current(w.id)
        expect(f.model.stages.last == .amounts && now?.snapshot == before && now?.failures == 1 && now?.lastEvent?.outcome == .failed,
               "a model error keeps the old snapshot, so the change isn't lost")
        expect(f.center.posted.isEmpty, "and notifies nothing")
        f.model.amounts = .answer(PageWatchAmountsReply(before: "$120", after: "$95"))
        await f.untilDue(w.id)
        now = f.current(w.id)
        expect(f.model.stages.filter { $0 == .amounts }.count == 2 && f.model.asked.last?.diff.added == ["Price: $95"], "the same change is judged at the retry")
        expect(now?.snapshot == after && now?.lastEvent?.outcome == .matched && f.center.posted.map(\.body) == ["$95, was $120"], "and notifies then")
    }

    /// Whichever call fails, the change waits for the retry; a sentence that failed to be read is read with it.
    @MainActor
    private static func aFailureAtAnyStageKeepsTheSnapshot() async {
        for stage in [PageWatchPrompt.Stage.condition, .question, .evidence, .line, .lines] {
            let f = Fixture()
            let w = await questionWatch(f)
            if stage == .condition || stage == .question {
                // Not read at the baseline: the change brings the reading with it.
                f.service.edit(id: w.id, lookFor: "it is in stock again", interval: .hourly)
            }
            f.site.serve(restocked)
            f.model.evidence = .answer(1)
            f.model.line = .answer(.doesNotSay)
            switch stage {
            case .condition: f.model.condition = .failed
            case .question: f.model.question = .failed
            case .evidence: f.model.evidence = .failed
            case .line: f.model.line = .failed
            default: f.model.lines = .failed
            }
            await f.untilDue(w.id)
            let now = f.current(w.id)
            expect(f.model.stages.last == stage && now?.snapshot == soldOut && now?.lastEvent?.outcome == .failed && now?.failures == 1,
                   "a failure at \(stage.rawValue) keeps the old snapshot: \(f.model.stages)")
            expect(stage == .condition || stage == .question ? now?.condition == nil : now?.condition != nil, "a reading is kept whole or not at all (\(stage.rawValue))")
            expect(f.center.posted.isEmpty, "and nothing is notified (\(stage.rawValue))")
        }
    }

    @MainActor
    private static func aRefusalMovesOn() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(after)
        f.model.amounts = .refused
        await f.untilDue(w.id)
        let now = f.current(w.id)
        expect(now?.snapshot == after && now?.failures == 0, "a refused change moves the snapshot on")
        expect(now?.lastEvent?.outcome == .changed && now?.lastEvent?.summary == PageWatchAnswer.changedSummary, "recorded as a plain change")
        expect(f.center.posted.isEmpty, "without a notification")
        await f.untilDue(w.id)
        expect(f.model.asked.count == 3, "and the same diff isn't asked about again")
    }

    /// Cancelled while the model answers about the one line: the check stops there and records nothing.
    @MainActor
    private static func aCheckCancelledBetweenStagesRecordsNothing() async {
        let f = Fixture()
        let w = await questionWatch(f)
        let baseline = f.current(w.id)
        f.site.serve(restocked)
        f.model.evidence = .answer(1)
        f.model.line = .answer(.doesNotSay)
        f.model.lines = .answer(.yes)
        f.model.holdStage = .line
        await f.untilDue(w.id)
        expect(f.model.stages.last == .line && f.service.checkingID == w.id, "waiting on the second stage")
        f.service.cancelAll()
        f.model.release()
        await f.settle()
        expect(f.current(w.id) == baseline && f.service.checkingID == nil, "a check cancelled between stages records nothing")
        expect(f.model.stages.last == .line && f.center.posted.isEmpty, "asks nothing after it and notifies nothing")
    }

    @MainActor
    private static func oneCheckAtATime() async {
        let f = Fixture()
        f.site.hold = true
        let pages = ["https://a.example.com/", "https://b.example.com/", "https://c.example.com/"]
        for p in pages { f.site.serve(before, at: p) }
        let ids = pages.map { f.watch($0).id }
        await f.settle()
        expect(f.site.loads.map(\.url) == [pages[0]], "three due, one loading")
        expect(f.service.checkingID == ids[0], "the list shows which")
        await f.advance(2 * PageWatchService.tickInterval)
        expect(f.site.loads.count == 1, "ticks don't start another while it runs")
        f.site.release()
        await f.settle()
        expect(f.site.loads.map(\.url) == Array(pages.prefix(2)) && f.service.checkingID == ids[1], "the next starts when one ends")
        f.site.hold = false
        f.site.release()
        await f.settle()
        expect(f.site.loads.map(\.url) == pages && ids.allSatisfy { f.current($0)?.snapshot == before }, "until all are checked")
        expect(f.service.checkingID == nil, "and none is shown checking")
    }

    @MainActor
    private static func aWatchRemovedMidCheckStaysRemoved() async {
        let f = Fixture()
        f.site.serve(before)
        f.site.hold = true
        let w = f.watch()
        let other = f.watch("https://b.example.com/")
        f.site.serve(before, at: "https://b.example.com/")
        await f.settle()
        f.service.remove(id: w.id)
        f.site.hold = false
        f.site.release()
        await f.settle()
        expect(f.current(w.id) == nil && f.service.watches.watches.map(\.id) == [other.id], "the removed watch doesn't come back")
        expect(f.current(other.id)?.snapshot == before, "and the next watch is checked")
    }

    @MainActor
    private static func anEditedSentenceDropsTheStaleAnswer() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(after)
        f.model.hold = true
        await f.untilDue(w.id)
        expect(f.model.stages == [.condition, .question, .amounts], "the change is with the model")
        f.service.edit(id: w.id, lookFor: "free delivery changes", interval: .daily)
        expect(f.current(w.id)?.condition == nil, "the old sentence's reading is dropped")
        f.model.condition = .answer(PageWatchConditionReply(number: "", direction: .none, amount: ""))
        f.model.question = .answer("Did free delivery change?")
        f.model.hold = false
        f.model.release()
        await f.settle()
        expect(f.model.stages.suffix(3) == [.condition, .question, .evidence] && f.model.asked.suffix(3).first?.text == "free delivery changes",
               "judged again with the new sentence, read first: \(f.model.stages)")
        let now = f.current(w.id)
        expect(now?.history.count == 1 && now?.lastEvent?.outcome == .changed && now?.lastEvent?.summary == "Price: $95", "only the new judgement is recorded")
        expect(now?.condition?.question == "Did free delivery change?", "with the new sentence's reading kept")
        expect(now?.interval == .daily && now?.snapshot == after && f.center.posted.isEmpty, "the stale match notified nothing")
    }

    @MainActor
    private static func theModelGoingAwayMidCheckRecordsNothing() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        let baseline = f.current(w.id)
        f.site.serve(after)
        f.model.hold = true
        await f.untilDue(w.id)
        // Apple Intelligence turned off: TidyTabsService's notifyMeUnavailable cancels the check.
        f.model.available = false
        f.service.cancelAll()
        f.model.release()
        await f.settle()
        expect(f.current(w.id) == baseline && f.service.checkingID == nil, "a cancelled check records nothing")
        expect(f.center.posted.isEmpty, "and notifies nothing")
        // Gone while the page loaded, before the model was asked: the change waits too.
        f.model.available = true
        f.model.hold = false
        f.site.hold = true
        await f.advance(PageWatchService.tickInterval)
        expect(f.site.loads.count == 3, "checked again once the model is back")
        f.model.available = false
        f.site.hold = false
        f.site.release()
        await f.settle()
        expect(f.current(w.id) == baseline && f.model.stages == [.condition, .question, .amounts], "nothing recorded and nothing asked without the model")
        f.model.available = true
        await f.advance(PageWatchService.tickInterval)
        expect(f.current(w.id)?.snapshot == after && f.center.posted.count == 1, "the change is judged once it's back")
    }

    @MainActor
    private static func aRedirectAwayFromThePageIsAFailure() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        for (final, status) in [("http://192.168.1.1/", 200), ("https://shop.example.com/login?next=kettle", 200), (kettle, 503)] {
            f.site.serve(["Sign in", "Email", "Password", "Router admin"], finalURL: final, status: status)
            let failures = f.current(w.id)?.failures ?? 0
            await f.untilDue(w.id)
            let now = f.current(w.id)
            expect(now?.failures == failures + 1 && now?.snapshot == before, "\(final) \(status) is a failed check, the snapshot kept")
        }
        expect(f.model.stages == [.condition, .question] && f.center.posted.isEmpty, "and nothing judged")
    }

    @MainActor
    private static func checkNowChecksAPageNotDue() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(after)
        f.service.checkNow(id: w.id)
        await f.settle()
        expect(f.site.loads.count == 2 && f.current(w.id)?.lastEvent?.outcome == .matched, "Check Now loads at once")
    }

    @MainActor
    private static func aStuckCheckTimesOut() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(after)
        f.model.hold = true
        // Due on a tick: the check starts then.
        let started = f.current(w.id)!.dueDate()
        await f.untilDue(w.id)
        expect(f.service.checkingID == w.id, "the check waits on the model")
        await f.advance(PageWatchService.checkTimeout)
        let now = f.current(w.id)
        expect(now?.lastEvent?.outcome == .failed && now?.lastCheckedAt == started.addingTimeInterval(PageWatchService.checkTimeout),
               "a model that never answers fails the check")
        expect(now?.snapshot == before && f.service.checkingID == nil, "keeping the snapshot and freeing the queue")
        f.model.release()
        await f.settle()
        expect(f.current(w.id) == now && f.center.posted.isEmpty, "the late answer is dropped")
    }

    @MainActor
    private static func addingAsksForPermissionOnceAndRefusesWhatCraCoreRefuses() async {
        let f = Fixture()
        f.center.answer = .denied
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        expect(f.center.prompts == 1 && f.notifier.permission == .denied, "the first watch asks")
        f.watch("https://b.example.com/")
        await f.settle()
        expect(f.center.prompts == 1, "only once")
        let refusals = [
            f.service.add(url: "HTTPS://Shop.Example.com/kettle#reviews", title: "", profileID: nil, lookFor: "", interval: .daily, incognito: false),
            f.service.add(url: "http://localhost:3000/", title: "", profileID: nil, lookFor: "", interval: .daily, incognito: false),
            f.service.add(url: "https://c.example.com/", title: "", profileID: nil, lookFor: "", interval: .daily, incognito: true),
        ].map { result -> PageWatchAddRefusal? in if case .failure(let r) = result { return r } else { return nil } }
        expect(refusals == [.alreadyWatched, .notAllowed(.localNetwork), .notAllowed(.incognito)], "CraCore's refusals: \(refusals)")
        expect(f.service.watches.watches.count == 2 && f.service.watch(url: kettle, profileID: nil)?.id == w.id, "nothing more added")
        // Denied: matches still show in Cra.
        f.site.serve(after)
        await f.untilDue(w.id)
        expect(f.shown.count == 1, "in Cra without permission")
        let target = PageWatchNotifier.target(of: f.center.posted.last?.info ?? [:])
        expect(target?.url == kettle && target?.profileID == nil, "a click finds the page")
        expect(PageWatchNotifier.target(of: ["pageWatchURL": "file:///etc/passwd"]) == nil, "and only a web page")
    }

    @MainActor
    private static func theWatchesSurviveARelaunch() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch(profile: UUID())
        await f.settle()
        f.site.serve(after)
        await f.untilDue(w.id)
        let saved = f.service.watches
        f.service.stop()
        f.service.flush()
        f.makeService()
        expect(f.service.watches == saved && saved.watches.first?.history.count == 1, "page-watches.json loads what was saved")
        expect(FileManager.default.fileExists(atPath: AppPaths.file(f.fileName).path), "in the data folder")
    }
}
