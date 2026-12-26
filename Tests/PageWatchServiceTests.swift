import Foundation
@preconcurrency import UserNotifications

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
        await removingActiveWatchKeepsQueuedCheckNowRequests()
        await anEditedSentenceDropsTheStaleAnswer()
        await theModelGoingAwayMidCheckRecordsNothing()
        await aRedirectAwayFromThePageIsAFailure()
        await checkNowChecksAPageNotDue()
        await aStuckCheckTimesOut()
        await addingAsksForPermissionOnceAndRefusesWhatCraCoreRefuses()
        await theWatchesSurviveARelaunch()
        await aLimitAlreadyMetIsSaidWhenTheWatchBegins()
        await onlyALimitIsAskedAboutAtTheBaseline()
        await aBaselineThatCouldNotBeJudgedIsTakenLater()
        await aLimitReadAfterTheBaselineIsAskedOfThePageAsItStands()
        await aWatchThatKeepsFailingSaysSoOnceWithWhy()
        await aPageDownForAMomentSaysNothing()
        await aChangeJudgedBeforeIsNotAskedAboutAgain()
        await thePriceThePageStatesIsWatchedWithItsText()
        await anAmountThatAppearsBesideThePriceIsNotThePrice()
        await aDiscountBadgeWithAMinusIsTheDiscount()
        await aSentenceThatCouldNotBeReadTakesNoBaseline()
        await anEditWhileThePageLoadsIsCheckedAgain()
        await aSentenceEditedToALimitAsksThePageAsItStands()
        await theTimerRunsOnlyWhileWatchesExist()
        await notifyMeAndPageBannersShareOneCenter()
        print("Page watch: \(checks) checks passed")
    }

    // promise: #1310
    /// Notify Me posts on Cra's UNUserNotificationCenter, the one Chromium's page banners go through from Cra's process
    /// (CraModernNotifications): macOS refuses an app's NSUserNotificationCenter banners for good once it has used the
    /// newer center (#1310). The relay stays that center's delegate whoever sets one, hands Chromium its notifications,
    /// and keeps Notify Me's to itself.
    @MainActor
    static func notifyMeAndPageBannersShareOneCenter() async {
        let alloc = (UNUserNotificationCenter.self as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject
        let made = alloc?.perform(NSSelectorFromString("initWithBundleIdentifier:"), with: "dk.kildahl.cra.harness")
        guard let center = made?.takeUnretainedValue() as? UNUserNotificationCenter else {
            return expect(false, "a notification center for the harness")
        }
        let first = ChromiumDelegate()
        center.delegate = first
        let relay = NotificationCenterRelay.install(on: center)
        expect(center.delegate === relay && relay.chromium === first, "the relay takes the delegate already set as Chromium's")
        expect(NotificationCenterRelay.install(on: center) === relay, "installing again gives the same relay")

        // Chromium's banner service starts again and sets its delegate: the relay stays, with the new one behind it.
        let chromium = ChromiumDelegate()
        center.delegate = chromium
        expect(center.delegate === relay && relay.chromium === chromium, "Chromium setting its delegate keeps the relay in place")

        var opened: [[String: String]] = []
        var active = true
        relay.own = { opened.append($0) }
        relay.ownBanner = { !active }
        guard let page = notification(["notificationId": "slack-1"]),
              let own = notification([PageWatchNotifier.urlKey: kettle, PageWatchNotifier.watchKey: "w"]),
              let pageClick = response(page), let ownClick = response(own) else {
            return expect(false, "notifications and clicks for the harness")
        }

        relay.userNotificationCenter(center, didReceive: pageClick) {}
        relay.userNotificationCenter(center, didReceive: ownClick) {}
        try? await Task.sleep(nanoseconds: 20_000_000)
        expect(chromium.clicked == ["slack-1"], "a page's click goes to Chromium, not Notify Me's: \(chromium.clicked)")
        expect(opened.map { $0[PageWatchNotifier.urlKey] } == [kettle], "Notify Me's click opens its page: \(opened)")

        func presented(_ note: UNNotification) async -> UNNotificationPresentationOptions {
            await withCheckedContinuation { done in relay.userNotificationCenter(center, willPresent: note) { done.resume(returning: $0) } }
        }
        expect(await presented(page) == ChromiumDelegate.options, "a page's banner shows as Chromium says, Cra in front or not")
        expect(chromium.presented == ["slack-1"], "Chromium is asked about its own banner only: \(chromium.presented)")
        expect(await presented(own) == [.list], "no Notify Me banner while Cra is in front (the toast says it)")
        active = false
        expect(await presented(own).contains(.banner), "a Notify Me banner while Cra is behind")
        expect(relay.debugState.hasSuffix("page banners presented 1"), "macOS presenting a page's banner is counted: \(relay.debugState)")

        // Its service goes: nothing to hand on to, and the relay still answers.
        center.delegate = nil
        expect(center.delegate === relay && relay.chromium == nil, "Chromium clearing its delegate leaves the relay")
        relay.userNotificationCenter(center, didReceive: pageClick) {}
        expect(chromium.clicked.count == 1, "nothing goes to a delegate Chromium let go of")
        expect(await presented(page).contains(.banner), "a page's banner still shows with no Chromium delegate")
    }

    /// A delivered notification with `userInfo`, as the center hands its delegate one.
    private static func notification(_ userInfo: [String: String]) -> UNNotification? {
        let content = UNMutableNotificationContent()
        content.userInfo = userInfo
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        return (UNNotification.self as AnyObject).perform(NSSelectorFromString("notificationWithRequest:date:"), with: request, with: Date())?
            .takeUnretainedValue() as? UNNotification
    }

    /// A click on `note` itself.
    private static func response(_ note: UNNotification) -> UNNotificationResponse? {
        (UNNotificationResponse.self as AnyObject).perform(NSSelectorFromString("responseWithNotification:actionIdentifier:"),
                                                          with: note, with: UNNotificationDefaultActionIdentifier)?
            .takeUnretainedValue() as? UNNotificationResponse
    }

    /// Chromium's AlertUNNotificationCenterDelegate as the relay sees it.
    final class ChromiumDelegate: NSObject, UNUserNotificationCenterDelegate {
        static let options: UNNotificationPresentationOptions = [.banner, .list]
        var clicked: [String] = []
        var presented: [String] = []
        private func id(_ note: UNNotification) -> String { note.request.content.userInfo["notificationId"] as? String ?? "?" }
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            presented.append(id(notification))
            completionHandler(Self.options)
        }
        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                    withCompletionHandler completionHandler: @escaping () -> Void) {
            clicked.append(id(response.notification))
            completionHandler()
        }
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    /// What a new watch for a limit asks at its baseline: the sentence's reading, then whether the page already shows it.
    static let baseline: [PageWatchPrompt.Stage] = [.condition, .question, .amounts]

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
        func serve(_ lines: [String], at url: String = kettle, finalURL: String? = nil, status: Int = 200, structured: [String] = []) {
            pages[url] = PageWatchContent.Page(url: finalURL ?? url, title: "Kettle", text: lines.joined(separator: "\n"), status: status,
                                               structured: structured)
        }
        func load(_ url: String, _ profilePath: String?) async -> PageWatchContent.Page? {
            loads.append((url, profilePath))
            if hold { await withCheckedContinuation { waiting.append($0) } }
            return pages[url]
        }
        func release() { waiting.forEach { $0.resume() }; waiting.removeAll() }
        /// A call this test is keeping waiting (`hold`).
        var isHolding: Bool { !waiting.isEmpty }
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
        /// A call this test is keeping waiting (`hold`).
        var isHolding: Bool { !waiting.isEmpty }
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
                                       tellBroken: { notifier.tellBroken($0, content: $1) },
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

        /// Lets the service's tasks run to where they wait. A baseline is a load and up to three model calls, each
        /// several hops; fifty yields were sometimes one short of that. The calls' closures aren't on the main actor, so
        /// each goes through the shared threads and back: on a loaded machine (CI) that outlasts any count of yields, and
        /// a stage was missing. So it also waits, up to 2 s, while a check is running and none of its calls is held here.
        func settle() async {
            for _ in 0..<200 { await Task.yield() }
            let deadline = Date().addingTimeInterval(2)
            while service.checkingID != nil, !site.isHolding, !model.isHolding, Date() < deadline {
                try? await Task.sleep(nanoseconds: 1_000_000)
                for _ in 0..<20 { await Task.yield() }
            }
        }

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
        expect(f.model.stages == baseline, "the baseline reads the sentence, then asks for the number as it stands: \(f.model.stages)")
        expect(f.model.asked.last?.lines == before && f.model.asked.last?.diff.removed.isEmpty == true, "of the whole page, as lines that appeared")
        expect(f.model.asked.prefix(2).allSatisfy { $0.text == "the price drops below $100" && $0.lines.isEmpty && $0.diff.isEmpty
            && !$0.fitted.prompt.contains("Kettle") }, "from the sentence alone, without the page")
        expect(now?.condition == PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is the price below $100?"),
               "and keeps what it read: \(String(describing: now?.condition))")
        expect(f.center.posted.isEmpty && f.service.checkingID == nil, "judging nothing")
        // Read once: the next check asks nothing about the sentence.
        await f.untilDue(w.id)
        expect(f.model.asked.count == 3, "a sentence is read once, and the page asked about once")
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
        expect(f.model.stages == baseline && f.center.posted.isEmpty, "with no call about the page and no notification")
    }

    @MainActor
    private static func aMatchNotifiesOnceAndMovesTheSnapshot() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(after)
        await f.untilDue(w.id)
        expect(f.model.stages == baseline + [.amounts], "a price watch asks only for the amounts: \(f.model.stages)")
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
        expect(f.center.posted.count == 1 && f.model.asked.count == 4, "the same page an hour later notifies nothing more")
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
        expect(f.model.stages == baseline, "a baseline after failures asks what any baseline does")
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
        expect(f.model.stages.filter { $0 == .amounts }.count == 3 && f.model.asked.last?.diff.added == ["Price: $95"], "the same change is judged at the retry")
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
        expect(f.model.asked.count == 4, "and the same diff isn't asked about again")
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
    private static func removingActiveWatchKeepsQueuedCheckNowRequests() async {
        let f = Fixture()
        let urls = ["https://a.example.com/", "https://b.example.com/", "https://c.example.com/"]
        for url in urls { f.site.serve(before, at: url) }
        let a = f.watch(urls[0]), b = f.watch(urls[1]), c = f.watch(urls[2])
        await f.settle()
        f.site.loads.removeAll()
        f.site.serve(after, at: urls[0])
        f.site.hold = true
        f.service.checkNow(id: a.id)
        await f.settle()
        expect(f.service.checkingID == a.id, "A's manual check is running")
        f.service.checkNow(id: c.id)
        f.service.checkNow(id: b.id)
        f.service.remove(id: a.id)
        expect(f.service.checkingID == c.id, "removing A starts queued C at once")
        f.site.hold = false
        f.site.release()
        await f.settle()
        expect(f.current(a.id) == nil && f.service.watches.watches.map(\.id) == [b.id, c.id], "removed watch stays removed")
        expect(f.site.loads.map(\.url) == [urls[0], urls[2], urls[1]], "queued Check Now requests run in order: \(f.site.loads.map(\.url))")
        expect(f.center.posted.isEmpty && f.service.checkingID == nil, "cancelled watch notifies nothing and queue drains")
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
        expect(f.model.stages == baseline + [.amounts], "the change is with the model")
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
        expect(f.current(w.id) == baseline && f.model.stages == Self.baseline + [.amounts], "nothing recorded and nothing asked without the model")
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
        expect(f.model.stages == baseline && f.center.posted.isEmpty, "and nothing judged")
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

    /// amazon.de writes a discount as a badge with a minus, "-40 %": a watch for a discount over 30% takes it as 40,
    /// keeps that reading in page-watches.json, and says it in the page's words.
    @MainActor
    private static func aDiscountBadgeWithAMinusIsTheDiscount() async {
        let page = { (badge: String, price: String) in ["Belkin AirTag Hülle", "-\(badge) %", "\(price)€", "UVP: 19,99 €"] }
        let f = Fixture()
        f.model.condition = .answer(PageWatchConditionReply(number: "discount", direction: .risesAbove, amount: "30%", isReduction: true))
        f.model.question = .answer("Is the discount more than 30%?")
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "-25 %"))
        f.site.serve(page("25", "14,99"))
        let w = f.watch(lookFor: "the discount is more than 30%")
        await f.settle()
        expect(f.current(w.id)?.condition == PageWatchCondition(kind: .above, limit: 30, quantity: "discount", question: "Is the discount more than 30%?",
                                                                isReduction: true), "read as an amount taken off")
        expect(f.center.posted.isEmpty && f.current(w.id)?.reading == "-25 %", "25 is not over 30: \(f.center.posted.map(\.body))")
        f.site.serve(page("40", "11,99"))
        f.model.amounts = .answer(PageWatchAmountsReply(before: "-25 %", after: "-40 %"))
        await f.untilDue(w.id)
        expect(f.center.posted.map(\.body) == ["-40 %, was -25 %"], "the badge's minus is not the discount's sign: \(f.center.posted.map(\.body))")
        expect(f.current(w.id)?.lastEvent?.outcome == .matched, "and recorded as a match")
        f.service.stop()
        f.service.flush()
        f.makeService()
        expect(f.current(w.id)?.condition?.isReduction == true, "kept across a launch")
    }

    /// Watched when the price is already under the amount: nothing later would say so until it fell further.
    @MainActor
    private static func aLimitAlreadyMetIsSaidWhenTheWatchBegins() async {
        let f = Fixture()
        f.site.serve(after)
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        let w = f.watch()
        await f.settle()
        var now = f.current(w.id)
        expect(f.model.stages == baseline, "one call about the page: \(f.model.stages)")
        expect(f.center.posted.map(\.body) == ["Price: $95"] && f.shown.map(\.body) == ["Price: $95"], "said at once, in the page's line: \(f.center.posted.map(\.body))")
        expect(now?.snapshot == after && now?.failures == 0, "the baseline is taken")
        expect(now?.lastEvent?.outcome == .matched && now?.lastEvent?.summary == "Price: $95", "and the history says it matched")
        expect(PageWatchStatus.line(for: now!, now: f.clock.now) == "Matched just now: Price: $95", "as the list does")
        await f.untilDue(w.id)
        expect(f.center.posted.count == 1 && f.model.asked.count == 3, "said once: the same page an hour later asks nothing")
        // Still under the amount, but higher: not what was asked for.
        f.site.serve(["Kettle", "Price: $98", "Free delivery over $50"])
        f.model.amounts = .answer(PageWatchAmountsReply(before: "$95", after: "$98"))
        await f.untilDue(w.id)
        now = f.current(w.id)
        expect(f.center.posted.count == 1 && now?.lastEvent?.outcome == .changed, "a rise under the amount notifies nothing")
    }

    /// A direction has no earlier number to compare with, and a question can't be told from one look at a page.
    @MainActor
    private static func onlyALimitIsAskedAboutAtTheBaseline() async {
        var f = Fixture()
        let w = await questionWatch(f)
        expect(f.model.stages == [.condition, .question] && f.current(w.id)?.history.isEmpty == true, "a question asks nothing of the page: \(f.model.stages)")
        f = Fixture()
        f.model.condition = .answer(PageWatchConditionReply(number: "price", direction: .goesDown, amount: ""))
        f.site.serve(before)
        let down = f.watch(lookFor: "the price goes down")
        await f.settle()
        expect(f.model.stages == [.condition, .question] && f.current(down.id)?.condition?.kind == .decreases, "nor does a direction: \(f.model.stages)")
        f = Fixture()
        f.site.serve(before)
        let any = f.watch(lookFor: "")
        await f.settle()
        expect(f.model.asked.isEmpty && f.current(any.id)?.snapshot == before, "nor a watch for any change")
    }

    @MainActor
    private static func aBaselineThatCouldNotBeJudgedIsTakenLater() async {
        let f = Fixture()
        f.site.serve(after)
        f.model.amounts = .failed
        let w = f.watch()
        await f.settle()
        var now = f.current(w.id)
        expect(now?.snapshot == nil && now?.failures == 1 && now?.lastEvent?.reason == .model, "no baseline while the page can't be asked about")
        expect(now?.condition != nil, "the sentence's reading is kept")
        expect(PageWatchStatus.line(for: now!, now: f.clock.now) == "Couldn't judge a change just now", "and the list says why")
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        await f.untilDue(w.id)
        now = f.current(w.id)
        expect(now?.snapshot == after && now?.failures == 0 && f.center.posted.map(\.body) == ["Price: $95"], "the retry asks again and says it")
        expect(f.model.stages == [.condition, .question, .amounts, .amounts], "without reading the sentence twice: \(f.model.stages)")
        // A refusal is no answer and would be refused again: the baseline is taken without one.
        let g = Fixture()
        g.site.serve(after)
        g.model.amounts = .refused
        let r = g.watch()
        await g.settle()
        expect(g.current(r.id)?.snapshot == after && g.current(r.id)?.history.isEmpty == true && g.center.posted.isEmpty, "a refusal takes the baseline quietly")
    }

    /// The sentence read after the baseline was taken: its first reading failed, it was edited later, or it was edited
    /// while the baseline's page loaded. A limit the page already meets is said then, or it would wait for the price to
    /// move again (Greptile's review of #1225).
    @MainActor
    private static func aLimitReadAfterTheBaselineIsAskedOfThePageAsItStands() async {
        // The reading failed at the baseline.
        var f = Fixture()
        f.site.serve(after)
        f.model.condition = .failed
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        var w = f.watch()
        await f.settle()
        expect(f.current(w.id)?.condition == nil && f.center.posted.isEmpty, "a reading that failed says nothing yet")
        f.model.condition = .answer(PageWatchConditionReply(number: "price", direction: .fallsBelow, amount: "$100"))
        await f.untilDue(w.id)
        var now = f.current(w.id)
        expect(f.center.posted.map(\.body) == ["Price: $95"], "read at the next check, the limit already met is said: \(f.center.posted.map(\.body))")
        expect(now?.condition != nil && now?.lastEvent?.outcome == .matched && now?.snapshot == after, "and recorded as a match")
        await f.untilDue(w.id)
        expect(f.center.posted.count == 1, "once")
        // Edited from any change to a limit the page already meets.
        f = Fixture()
        f.site.serve(after)
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        w = f.watch(lookFor: "")
        await f.settle()
        f.service.edit(id: w.id, lookFor: "the price drops below $100", interval: .hourly)
        await f.untilDue(w.id)
        expect(f.center.posted.map(\.body) == ["Price: $95"], "an edited sentence's limit is asked of the page: \(f.center.posted.map(\.body))")
        // Edited while the baseline's page loaded.
        f = Fixture()
        f.site.serve(after)
        f.site.hold = true
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        w = f.watch(lookFor: "")
        await f.settle()
        f.service.edit(id: w.id, lookFor: "the price drops below $100", interval: .hourly)
        f.site.hold = false
        f.site.release()
        await f.settle()
        now = f.current(w.id)
        expect(f.center.posted.map(\.body) == ["Price: $95"] && now?.lastEvent?.outcome == .matched && f.site.loads.count == 2,
               "an edit during the baseline's load checks again at once and says it: \(f.center.posted.map(\.body))")
        // A reading made later that can't judge the page keeps nothing, so the next check reads and asks again.
        f = Fixture()
        f.site.serve(after)
        w = f.watch(lookFor: "")
        await f.settle()
        f.service.edit(id: w.id, lookFor: "the price drops below $100", interval: .hourly)
        f.model.amounts = .failed
        await f.untilDue(w.id)
        now = f.current(w.id)
        expect(now?.condition == nil && now?.failures == 1 && now?.snapshot == after && f.center.posted.isEmpty, "a failed judgement is tried again")
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        await f.untilDue(w.id)
        expect(f.center.posted.map(\.body) == ["Price: $95"] && f.current(w.id)?.failures == 0, "and said at the retry")
    }

    /// Signed out of the site: the watch would fail quietly for weeks while the person waits for its notification.
    @MainActor
    private static func aWatchThatKeepsFailingSaysSoOnceWithWhy() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(["Sign in", "Email", "Password"], finalURL: "https://shop.example.com/login?next=kettle")
        for n in 1..<PageWatch.failuresBeforeTelling {
            await f.untilDue(w.id)
            expect(f.current(w.id)?.failures == n && f.center.posted.isEmpty, "failure \(n) says nothing yet")
        }
        await f.untilDue(w.id)
        var now = f.current(w.id)
        expect(now?.failures == PageWatch.failuresBeforeTelling && now?.isBroken == true && now?.lastEvent?.reason == .signIn, "enough in a row, a sign-in page")
        expect(f.center.posted.count == 1 && f.center.posted.first?.title == "Kettle | Example Shop"
            && f.center.posted.first?.body.contains("sign in") == true, "says so, with why: \(f.center.posted.first?.body ?? "none")")
        expect(f.center.posted.first?.info[PageWatchNotifier.urlKey] == kettle && f.shown.count == 1, "a click opens the page, and Cra shows it")
        expect(f.notifier.brokenCount == 1 && f.notifier.deliveredCount == 0, "counted apart from matches")
        expect(PageWatchStatus.line(for: now!, now: f.clock.now).hasPrefix("The page asked to sign in"), "the list says the same")
        expect(now?.snapshot == before && now?.history.filter { $0.outcome == .failed }.count == 1, "the snapshot is kept and the failures share one event")
        await f.untilDue(w.id)
        await f.untilDue(w.id)
        expect(f.center.posted.count == 1, "said once, however long it goes on")
        // Signed in again, then the server breaks: a new run of failures is said again, with its own reason.
        f.site.serve(before)
        await f.untilDue(w.id)
        expect(f.current(w.id)?.failures == 0 && f.current(w.id)?.isBroken == false, "a check that loads clears it")
        f.site.serve(before, status: 503)
        for _ in 0..<PageWatch.failuresBeforeTelling { await f.untilDue(w.id) }
        now = f.current(w.id)
        expect(f.center.posted.count == 2 && now?.lastEvent?.reason == .errorStatus && f.center.posted.last?.body.contains("error") == true,
               "the next run says its own: \(f.center.posted.last?.body ?? "none")")
    }

    @MainActor
    private static func aPageDownForAMomentSaysNothing() async {
        let f = Fixture()
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.pages[kettle] = nil
        for _ in 1..<PageWatch.failuresBeforeTelling { await f.untilDue(w.id) }
        expect(f.current(w.id)?.failures == PageWatch.failuresBeforeTelling - 1 && f.current(w.id)?.lastEvent?.reason == .load, "four failed loads")
        f.site.serve(before)
        await f.untilDue(w.id)
        expect(f.center.posted.isEmpty && f.shown.isEmpty && f.current(w.id)?.failures == 0, "and back: nothing was said")
        // A check that runs out of time has its own reason.
        f.site.serve(after)
        f.model.hold = true
        await f.untilDue(w.id)
        await f.advance(PageWatchService.checkTimeout)
        expect(f.current(w.id)?.lastEvent?.reason == .timeout, "a stuck check is a timeout")
        f.model.hold = false
        f.model.release()
    }

    /// A page flipping between two states (an A/B test, a rotating banner): each state is asked about once.
    @MainActor
    private static func aChangeJudgedBeforeIsNotAskedAboutAgain() async {
        let f = Fixture()
        let other = ["Kettle", "Price: $120", "Free delivery over $40"]
        f.site.serve(before)
        let w = f.watch()
        await f.settle()
        f.site.serve(other)
        await f.untilDue(w.id)
        f.site.serve(before)
        await f.untilDue(w.id)
        let asked = f.model.asked.count
        expect(asked == 7 && f.current(w.id)?.dismissed.count == 2, "there and back are two changes, each judged: \(f.model.stages)")
        for lines in [other, before, other] {
            f.site.serve(lines)
            await f.untilDue(w.id)
        }
        let now = f.current(w.id)
        expect(f.model.asked.count == asked, "the same two changes again ask nothing: \(f.model.stages.dropFirst(asked))")
        expect(now?.snapshot == other && now?.failures == 0, "the snapshot still follows the page")
        expect(now?.history.map(\.outcome) == [.changed, .changed, .changed] && now?.lastEvent?.seenBefore == true
            && now?.lastEvent?.checkedAt == f.clock.now, "and the repeats share one line of history")
        expect(f.center.posted.isEmpty, "nothing notified")
        // What was asked for, from a state seen before, is still a change of its own.
        f.site.serve(["Kettle", "Price: $95", "Free delivery over $40"])
        await f.untilDue(w.id)
        expect(f.center.posted.map(\.body) == ["$95, was $120"], "a real change is still judged and said: \(f.center.posted.map(\.body))")
        // A new sentence is a new question: what was dismissed for the old one is asked about again.
        f.service.edit(id: w.id, lookFor: "delivery is free over $40", interval: .hourly)
        expect(f.current(w.id)?.dismissed.isEmpty == true, "editing the sentence forgets them")
    }

    /// The price a shop states for machines stands above the text, and changes when the price does.
    @MainActor
    private static func thePriceThePageStatesIsWatchedWithItsText() async {
        let f = Fixture()
        let text = ["Kettle", "Was $150", "Free delivery over $50"]
        f.site.serve(text, structured: ["Price: 120.00 USD", "Availability: In stock"])
        let w = f.watch()
        await f.settle()
        expect(f.current(w.id)?.snapshot == ["Price: 120.00 USD", "Availability: In stock"] + text, "the stated lines lead the snapshot")
        f.site.serve(text, structured: ["Price: 95.00 USD", "Availability: In stock"])
        f.model.amounts = .answer(PageWatchAmountsReply(before: "120.00 USD", after: "95.00 USD"))
        await f.untilDue(w.id)
        let request = f.model.asked.last
        expect(request?.diff.added == ["Price: 95.00 USD"] && request?.diff.removed == ["Price: 120.00 USD"], "a change only there is a change")
        expect(f.center.posted.map(\.body) == ["95.00 USD, was 120.00 USD"], "and matches by its amounts: \(f.center.posted.map(\.body))")
    }

    /// The baseline leaves the watch knowing the line its price stands on; an instalment appearing under it, which the
    /// model copies as the price, then notifies nobody.
    @MainActor
    private static func anAmountThatAppearsBesideThePriceIsNotThePrice() async {
        let f = Fixture()
        f.site.serve(before)
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$120"))
        let w = f.watch()
        await f.settle()
        expect(f.current(w.id)?.reading == "Price: $120" && f.center.posted.isEmpty, "over the amount: nothing said, the price's line known")
        f.site.serve(before + ["Or $10 per month for 12 months"])
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$10"))
        await f.untilDue(w.id)
        var now = f.current(w.id)
        expect(f.center.posted.isEmpty && now?.lastEvent?.outcome == .changed, "the instalment is no match: \(f.center.posted.map(\.body))")
        expect(now?.reading == "Price: $120" && f.model.stages.last == .amounts, "decided from the one call, the known line kept")
        // The price itself moves: its line goes, and the new one is known from then on.
        f.site.serve(after + ["Or $10 per month for 12 months"])
        f.model.amounts = .answer(PageWatchAmountsReply(before: "$120", after: "$95"))
        await f.untilDue(w.id)
        now = f.current(w.id)
        expect(f.center.posted.map(\.body) == ["$95, was $120"] && now?.reading == "Price: $95", "a real drop still notifies")
        f.service.edit(id: w.id, lookFor: "it is in stock", interval: .hourly)
        expect(f.current(w.id)?.reading == nil, "a new sentence forgets where the old one's number stood")
    }

    /// The sentence's reading failed at the first check: taking the baseline anyway would skip the question whether
    /// the page already meets a limit, and the notification owed at the start would never come.
    @MainActor
    private static func aSentenceThatCouldNotBeReadTakesNoBaseline() async {
        for stage in [PageWatchPrompt.Stage.condition, .question] {
            let f = Fixture()
            f.site.serve(after)
            f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
            if stage == .condition { f.model.condition = .failed } else { f.model.question = .failed }
            let w = f.watch()
            await f.settle()
            var now = f.current(w.id)
            expect(now?.snapshot == nil && now?.failures == 1 && now?.lastEvent?.reason == .model && now?.condition == nil,
                   "no baseline without the sentence's reading (\(stage.rawValue))")
            f.model.condition = .answer(PageWatchConditionReply(number: "price", direction: .fallsBelow, amount: "$100"))
            f.model.question = .answer("Is the price below $100?")
            await f.untilDue(w.id)
            now = f.current(w.id)
            expect(now?.snapshot == after && f.center.posted.map(\.body) == ["Price: $95"], "read at the retry, and the page asked about (\(stage.rawValue))")
        }
    }

    /// Watched for any change, then edited to a limit while its first page loads: that load belongs to the old
    /// sentence, with or without an answer, and the page is checked again for the new one.
    @MainActor
    private static func anEditWhileThePageLoadsIsCheckedAgain() async {
        let f = Fixture()
        f.site.serve(after)
        f.site.hold = true
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        let w = f.watch(lookFor: "")
        await f.settle()
        expect(f.service.checkingID == w.id && f.site.loads.count == 1, "the first page is loading")
        f.service.edit(id: w.id, lookFor: "the price drops below $100", interval: .hourly)
        f.site.hold = false
        f.site.release()
        await f.settle()
        let now = f.current(w.id)
        expect(f.site.loads.count == 2, "loaded again for the new sentence")
        expect(f.model.stages == baseline && now?.condition?.kind == .below, "which is read and asked about: \(f.model.stages)")
        expect(now?.snapshot == after && f.center.posted.map(\.body) == ["Price: $95"], "and says what the page already shows")
    }

    /// Edited to a limit after its baseline, on a page that already meets it and doesn't change.
    @MainActor
    private static func aSentenceEditedToALimitAsksThePageAsItStands() async {
        let f = Fixture()
        f.site.serve(after)
        let w = f.watch(lookFor: "")
        await f.settle()
        expect(f.current(w.id)?.snapshot == after && f.model.asked.isEmpty, "watched for any change")
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        f.service.edit(id: w.id, lookFor: "the price drops below $100", interval: .hourly)
        await f.untilDue(w.id)
        var now = f.current(w.id)
        expect(f.model.stages == baseline, "the check that reads the new sentence asks the page: \(f.model.stages)")
        expect(f.center.posted.map(\.body) == ["Price: $95"] && now?.lastEvent?.outcome == .matched && now?.reading == "Price: $95", "and says it")
        await f.untilDue(w.id)
        expect(f.model.asked.count == 3 && f.center.posted.count == 1, "once: the next unchanged check asks nothing")
        // The question could not be asked: the reading is dropped with it, so the next check asks again.
        f.service.edit(id: w.id, lookFor: "the price drops below $99", interval: .hourly)
        f.model.condition = .answer(PageWatchConditionReply(number: "price", direction: .fallsBelow, amount: "$99"))
        f.model.amounts = .failed
        await f.untilDue(w.id)
        now = f.current(w.id)
        expect(now?.condition == nil && now?.lastEvent?.reason == .model && now?.snapshot == after, "a failed question keeps nothing")
        f.model.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        await f.untilDue(w.id)
        expect(f.center.posted.count == 2 && f.current(w.id)?.condition != nil, "asked again at the retry")
    }

    @MainActor
    private static func theTimerRunsOnlyWhileWatchesExist() async {
        let f = Fixture()
        f.site.serve(before)
        f.site.serve(before, at: "https://b.example.com/")
        expect(f.clock.pendingCount == 0, "no tick timer runs when there are no watches")

        let first = f.watch()
        await f.settle()
        expect(f.clock.pendingCount == 1, "adding the first watch starts one tick timer")

        let second = f.watch("https://b.example.com/")
        await f.settle()
        expect(f.clock.pendingCount == 1, "adding a second watch keeps one tick timer")

        f.service.remove(id: first.id)
        expect(f.clock.pendingCount == 1, "removing one watch while another remains keeps the timer")

        f.service.remove(id: second.id)
        expect(f.clock.pendingCount == 0, "removing the last watch cancels the tick timer")

        let third = f.watch()
        await f.settle()
        expect(f.clock.pendingCount == 1, "adding a watch again restarts the tick timer")

        f.service.stop()
        expect(f.clock.pendingCount == 0, "stop cancels the tick timer")
        f.service.flush()

        f.makeService()
        expect(f.clock.pendingCount == 1, "relaunching with a persisted watch starts the tick timer")
        f.site.serve(after)
        await f.untilDue(third.id)
        expect(f.current(third.id)?.lastEvent?.outcome == .matched, "the persisted watch is checked on its schedule")

        f.service.stop()
        expect(f.clock.pendingCount == 0, "stop cancels the timer after relaunch")
        _ = f.watch("https://b.example.com/")
        await f.settle()
        expect(f.clock.pendingCount == 0, "adding a watch while stopped does not start the tick timer")
        f.service.start()
        expect(f.clock.pendingCount == 1, "start resumes the tick timer when watches exist")
    }
}
