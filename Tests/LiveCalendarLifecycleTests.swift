import AppKit
import CraEngine
import Foundation

/// Compiles production LiveCalendarClient.swift and HiddenPage against the deterministic CraEngine
/// test double: verifies that closing a hidden page triggers the memory-reclaim hook once, and
/// that background polling and Join follow the current favorites and respect idle time.
@MainActor
@main
struct LiveCalendarLifecycleTests {
    static func main() {
        var failed = 0
        func check(_ ok: Bool, _ label: String) {
            if ok {
                print("ok - \(label)")
            } else {
                fputs("FAIL - \(label)\n", stderr)
                failed += 1
            }
        }

        // 1. HiddenPage.close() fires onClose once (and stays quiet on a second close).
        var reclaims = 0
        HiddenPage.onClose = { reclaims += 1 }
        let page = HiddenPage(url: "https://calendar.google.com/calendar/u/0/embed", profilePath: nil, script: "Promise.resolve('{}')") { _ in }
        check(reclaims == 0, "hidden page does not trigger reclaim before closing")
        page.close()
        check(reclaims == 1, "closing a hidden page triggers the memory-reclaim hook")
        page.close()
        check(reclaims == 1, "closing an already-closed hidden page does not trigger reclaim twice")

        // 2. LiveCalendarClient skips background polling while idle and catches up on return.
        let client = LiveCalendarClient.shared
        let favorite = "https://calendar.google.com/calendar/u/0/r"
        let sameAccount = "https://calendar.google.com/calendar/u/0/r/week"
        let other = "https://calendar.google.com/calendar/u/1/r"
        let now = Date()
        let meeting = CalendarPreview.Event(title: "Home", start: now, end: now.addingTimeInterval(600), meetingURL: "https://meet.google.com/home")
        let earlier = CalendarPreview.Event(title: "Work", start: now.addingTimeInterval(-60), end: now.addingTimeInterval(600),
                                            meetingURL: "https://meet.google.com/work")
        var favorites: [(String, String?)] = [(favorite, nil), (sameAccount, nil), (other, nil)]
        var enabled = true
        client.favoriteKeys = {
            guard enabled else { return [] }
            return Set(favorites.map { LiveCalendarClient.key(CalendarPreview.embedURL(for: $0.0)!, $0.1) })
        }
        // Seed fresh states so watch() registers the favorites without starting an immediate fetch.
        client.setDemo([meeting], favorite: favorite, profilePath: nil)
        client.setDemo([earlier], favorite: other, profilePath: nil)
        for (url, profile) in favorites { client.watch(favorite: url, profilePath: profile) }
        client.watch(favorite: favorite, profilePath: nil)  // a second window
        check(client.runningCount == 0, "watched calendar starts with no in-flight hidden page")

        let later = Date().addingTimeInterval(CalendarPreview.pollInterval + 60)
        client.pollWatchedIfDue(now: later, secondsSinceInput: CalendarPreview.idleThreshold)
        check(client.runningCount == 0, "background poll skips spawning a hidden page while idle")

        client.windowSeen = { false }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        client.pollWatchedIfDue(now: later, secondsSinceInput: 1)
        check(client.runningCount == 0, "covered windows skip even an overdue poll")
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        check(client.runningCount == 0, "activation does not re-read fresh calendars")
        client.windowSeen = { true }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)

        // A favorite on the same account in another space keeps its watch, not the removed account's.
        favorites = [(sameAccount, nil)]
        client.pollWatchedIfDue(now: later, secondsSinceInput: 1)
        check(client.runningCount == 1, "on return only the remaining account starts a hidden page")
        check(client.nextCall(now: now) == meeting, "Join skips the removed account's earlier call")

        // 3. Join must notice a change even before another poll.
        favorites.append((other, nil))
        client.watch(favorite: other, profilePath: nil)
        check(client.nextCall(now: now) == earlier, "adding the favorite back restores its call")
        favorites = [(sameAccount, nil), (other, "Work")]
        check(client.nextCall(now: now) == meeting, "moving profiles drops the old profile's call immediately")
        client.setDemo([earlier], favorite: other, profilePath: "Work")
        client.watch(favorite: other, profilePath: "Work")
        favorites = [(sameAccount, nil), (favorite, "Work")]
        check(client.nextCall(now: now) == meeting, "changing Google accounts drops the old account's call immediately")

        client.setDemo([earlier], favorite: favorite, profilePath: "Work")
        client.watch(favorite: favorite, profilePath: "Work")
        enabled = false
        client.pollWatchedIfDue(now: later, secondsSinceInput: 1)
        check(client.runningCount == 1 && client.nextCall(now: now) == nil, "disabled calendars neither poll nor offer Join")
        enabled = true
        for (url, profile) in favorites { client.watch(favorite: url, profilePath: profile) }
        client.pollWatchedIfDue(now: later, secondsSinceInput: 1)
        check(client.runningCount == 2 && client.nextCall(now: now) == earlier, "re-enabling resumes both profiles without stale watches")

        client.windowSeen = { false }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        favorites.append((other, "New"))
        client.watch(favorite: other, profilePath: "New")
        check(client.runningCount == 2, "registering a favorite off screen does not load a hidden page")
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        check(client.runningCount == 3, "activation catches up before window visibility changes")

        // Added before its window is on screen and with nobody at the Mac: its first read waits for the window only.
        favorites.append((favorite, "New"))
        client.watch(favorite: favorite, profilePath: "New")
        client.windowSeen = { true }
        client.pollWatchedIfDue(now: now, secondsSinceInput: CalendarPreview.idleThreshold)
        check(client.runningCount == 4, "a calendar never read is read once a window shows, even while idle")

        @discardableResult
        func pumpRunLoop(until condition: () -> Bool, timeout: TimeInterval = 0.5) -> Bool {
            let end = Date().addingTimeInterval(timeout)
            while !condition() && Date() < end {
                RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.01)))
            }
            return condition()
        }

        func pumpBrief(_ duration: TimeInterval = 0.05) {
            let end = Date().addingTimeInterval(duration)
            while Date() < end {
                RunLoop.main.run(mode: .default, before: end)
            }
        }

        // 4. Google HiddenPage times out if Runtime.evaluate hangs, ignores late completion, and closes cleanly.
        do {
            var answers: [String?] = []
            var closeCount = 0
            HiddenPage.onClose = { closeCount += 1 }
            let googlePage = HiddenPage(url: "https://calendar.google.com/calendar/u/0/embed",
                                        profilePath: nil,
                                        script: "Promise.resolve('{}')",
                                        timeout: 0.25,
                                        pollInterval: 0.01) { answers.append($0) }
            let evalIssued = pumpRunLoop(until: { googlePage.browser?.hasPending("Runtime.evaluate") == true }, timeout: 1.0)
            check(evalIssued, "google hidden page reaches Runtime.evaluate")
            let lateCompletion = googlePage.browser?.replies.first(where: { $0.method == "Runtime.evaluate" })?.completion
            let timedOut = pumpRunLoop(until: { !answers.isEmpty }, timeout: 1.0)
            check(timedOut && answers.count == 1 && answers[0] == nil, "google hidden page times out with nil when Runtime.evaluate hangs")
            lateCompletion?(#"{"result":{"value":"{\"items\":[]}"}}"#, nil)
            pumpBrief(0.05)
            check(answers == [nil], "google hidden page ignores late Runtime.evaluate completion after timeout")
            googlePage.close()
            googlePage.close()
            check(closeCount == 1, "google hidden page triggers onClose once after eval timeout")
        }

        // 5. Google HiddenPage happy path, malformed result, pre-eval timeout, and close-before-timeout.
        do {
            var answers: [String?] = []
            let happy = HiddenPage(url: "https://calendar.google.com/calendar/u/0/embed",
                                   profilePath: nil,
                                   script: "Promise.resolve('{}')",
                                   timeout: 0.25,
                                   pollInterval: 0.01) { answers.append($0) }
            let issued = pumpRunLoop(until: { happy.browser?.hasPending("Runtime.evaluate") == true }, timeout: 1.0)
            check(issued, "google happy path issues Runtime.evaluate")
            happy.browser?.reply(to: "Runtime.evaluate", with: #"{"result":{"value":"{\"items\":[]}"}}"#)
            let answered = pumpRunLoop(until: { !answers.isEmpty }, timeout: 1.0)
            check(answered && answers == [#"{"items":[]}"#], "google happy path returns Runtime.evaluate value")
            pumpBrief(0.3)
            check(answers.count == 1, "google happy path cancels deadline after reply")
            happy.close()

            var badAnswers: [String?] = []
            let malformed = HiddenPage(url: "https://calendar.google.com/calendar/u/0/embed",
                                       profilePath: nil,
                                       script: "Promise.resolve('{}')",
                                       timeout: 0.25,
                                       pollInterval: 0.01) { badAnswers.append($0) }
            _ = pumpRunLoop(until: { malformed.browser?.hasPending("Runtime.evaluate") == true }, timeout: 1.0)
            malformed.browser?.reply(to: "Runtime.evaluate", with: "{not valid json")
            let badAnswered = pumpRunLoop(until: { !badAnswers.isEmpty }, timeout: 1.0)
            check(badAnswered && badAnswers.count == 1 && badAnswers[0] == nil, "malformed Runtime.evaluate JSON replies nil once")
            malformed.close()

            var preEvalAnswers: [String?] = []
            let preEval = HiddenPage(url: "https://calendar.google.com/calendar/u/0/embed",
                                     profilePath: nil,
                                     script: "Promise.resolve('{}')",
                                     timeout: 0.1,
                                     pollInterval: 0.01) { preEvalAnswers.append($0) }
            preEval.browser?.isCreated = false
            let preEvalTimedOut = pumpRunLoop(until: { !preEvalAnswers.isEmpty }, timeout: 1.0)
            check(preEvalTimedOut && preEvalAnswers.count == 1 && preEvalAnswers[0] == nil, "google hidden page times out before Runtime.evaluate when never created")
            preEval.close()

            var closedAnswers: [String?] = []
            var closedReclaims = 0
            HiddenPage.onClose = { closedReclaims += 1 }
            let closedEarly = HiddenPage(url: "https://calendar.google.com/calendar/u/0/embed",
                                         profilePath: nil,
                                         script: "Promise.resolve('{}')",
                                         timeout: 0.1,
                                         pollInterval: 0.02) { closedAnswers.append($0) }
            closedEarly.close()
            pumpBrief(0.18)
            check(closedAnswers.isEmpty && closedReclaims == 1, "closing google hidden page before deadline suppresses timeout callback")
        }

        // 6. Outlook HiddenPage (watch:) times out if Runtime.evaluate hangs after request match,
        //    and preserves ExtraInfo, sign-in redirect, and pre-eval timeout behavior.
        do {
            var answers: [String?] = []
            var closeCount = 0
            HiddenPage.onClose = { closeCount += 1 }
            let outlook = HiddenPage(url: "https://outlook.office.com/mail/",
                                     profilePath: nil,
                                     watch: { url, headers in
                                         url.contains("service.svc") && headers["authorization"] != nil ? "Promise.resolve('ok')" : nil
                                     },
                                     isSignIn: { $0.contains("login.microsoftonline.com") },
                                     timeout: 0.25,
                                     pollInterval: 0.01) { answers.append($0) }
            let netEnabled = pumpRunLoop(until: { outlook.browser?.hasPending("Network.enable") == true }, timeout: 1.0)
            check(netEnabled, "outlook hidden page enables Network domain")
            outlook.browser?.reply(to: "Network.enable", with: "{}")
            let loaded = pumpRunLoop(until: { outlook.browser?.loads.contains("https://outlook.office.com/mail/") == true }, timeout: 1.0)
            check(loaded, "outlook hidden page loads target URL after Network.enable")
            outlook.browser?.devToolsEventHandler?(
                "Network.requestWillBeSent",
                #"{"requestId":"1","request":{"url":"https://outlook.office.com/owa/service.svc","headers":{"authorization":"Bearer tok"}}}"#
            )
            let evalIssued = outlook.browser?.hasPending("Runtime.evaluate") == true
            check(evalIssued && outlook.browser?.devToolsEventHandler == nil, "outlook hidden page reaches Runtime.evaluate and detaches event handler")
            let lateCompletion = outlook.browser?.replies.first(where: { $0.method == "Runtime.evaluate" })?.completion
            let timedOut = pumpRunLoop(until: { !answers.isEmpty }, timeout: 1.0)
            check(timedOut && answers.count == 1 && answers[0] == nil, "outlook hidden page times out with nil when Runtime.evaluate hangs")
            lateCompletion?(#"{"result":{"value":"{\"mail\":{},\"calendar\":{}}"}}"#, nil)
            pumpBrief(0.05)
            check(answers == [nil], "outlook hidden page ignores late Runtime.evaluate completion after timeout")
            outlook.close()
            outlook.close()
            check(closeCount == 1, "outlook hidden page triggers onClose once after eval timeout")

            // ExtraInfo happy path
            var extraAnswers: [String?] = []
            let extra = HiddenPage(url: "https://outlook.office.com/mail/",
                                   profilePath: nil,
                                   watch: { url, headers in
                                       url.contains("service.svc") && headers["authorization"] == "Bearer extra" ? "Promise.resolve('ok')" : nil
                                   },
                                   isSignIn: { $0.contains("login.microsoftonline.com") },
                                   timeout: 0.25,
                                   pollInterval: 0.01) { extraAnswers.append($0) }
            _ = pumpRunLoop(until: { extra.browser?.hasPending("Network.enable") == true }, timeout: 1.0)
            extra.browser?.reply(to: "Network.enable", with: "{}")
            _ = pumpRunLoop(until: { extra.browser?.loads.isEmpty == false }, timeout: 1.0)
            extra.browser?.devToolsEventHandler?(
                "Network.requestWillBeSent",
                #"{"requestId":"2","request":{"url":"https://outlook.office.com/owa/service.svc","headers":{}}}"#
            )
            extra.browser?.devToolsEventHandler?(
                "Network.requestWillBeSentExtraInfo",
                #"{"requestId":"2","headers":{"authorization":"Bearer extra"}}"#
            )
            check(extra.browser?.hasPending("Runtime.evaluate") == true, "outlook ExtraInfo triggers Runtime.evaluate")
            extra.browser?.reply(to: "Runtime.evaluate", with: #"{"result":{"value":"{\"ok\":true}"}}"#)
            let extraAnswered = pumpRunLoop(until: { !extraAnswers.isEmpty }, timeout: 1.0)
            check(extraAnswered && extraAnswers == [#"{"ok":true}"#], "outlook ExtraInfo happy path returns value once")
            extra.close()

            // Pre-eval timeout when no watched request matches
            var unmatchedAnswers: [String?] = []
            let unmatched = HiddenPage(url: "https://outlook.office.com/mail/",
                                       profilePath: nil,
                                       watch: { _, _ in nil },
                                       isSignIn: { $0.contains("login.microsoftonline.com") },
                                       timeout: 0.1,
                                       pollInterval: 0.01) { unmatchedAnswers.append($0) }
            let unmatchedTimedOut = pumpRunLoop(until: { !unmatchedAnswers.isEmpty }, timeout: 1.0)
            check(unmatchedTimedOut && unmatchedAnswers == [nil], "outlook hidden page times out before Runtime.evaluate when watch never matches")
            unmatched.close()

            // Sign-in redirect
            var signInAnswers: [String?] = []
            let signIn = HiddenPage(url: "https://outlook.office.com/mail/",
                                    profilePath: nil,
                                    watch: { _, _ in nil },
                                    isSignIn: { $0.contains("login.microsoftonline.com") },
                                    timeout: 0.25,
                                    pollInterval: 0.01) { signInAnswers.append($0) }
            _ = pumpRunLoop(until: { signIn.browser?.hasPending("Network.enable") == true }, timeout: 1.0)
            signIn.browser?.navigate(to: "https://login.microsoftonline.com/common/oauth2")
            signIn.browser?.reply(to: "Network.enable", with: "{}")
            pumpBrief(0.05)
            check(signInAnswers == [#"{"status":401}"#], "outlook sign-in redirect replies 401 once")
            check(signIn.browser?.loads.isEmpty == true, "outlook Network.enable completion after sign-in reply does not load URL")
            pumpBrief(0.3)
            check(signInAnswers.count == 1, "outlook sign-in redirect cancels deadline")
            signIn.close()
        }

        // 7. End-to-end LiveCalendarClient.refresh timeout drains waiting[k], closes browser once,
        //    marks failed, and leaves subsequent refresh unblocked.
        do {
            let savedTimeout = client.pageTimeout
            let savedPoll = client.pagePollInterval
            defer {
                client.pageTimeout = savedTimeout
                client.pagePollInterval = savedPoll
            }
            client.pageTimeout = 0.25
            client.pagePollInterval = 0.01
            let baselineRunning = client.runningCount
            let timeoutFavorite = "https://calendar.google.com/calendar/u/9/r"
            let timeoutKey = LiveCalendarClient.key(CalendarPreview.embedURL(for: timeoutFavorite)!, "TimeoutTest")
            var reclaims = 0
            HiddenPage.onClose = { reclaims += 1 }
            var thenCalls = 0
            client.refresh(favorite: timeoutFavorite, profilePath: "TimeoutTest") { thenCalls += 1 }
            let firstBrowser = client.running[timeoutKey]?.browser
            check(firstBrowser != nil, "LiveCalendarClient.refresh spawns a hidden page")
            let evalIssued = pumpRunLoop(until: { firstBrowser?.hasPending("Runtime.evaluate") == true }, timeout: 1.0)
            check(evalIssued, "LiveCalendarClient.refresh reaches Runtime.evaluate")
            // Attach a second waiter while the first request is hung.
            client.refresh(favorite: timeoutFavorite, profilePath: "TimeoutTest") { thenCalls += 1 }
            let drained = pumpRunLoop(until: { thenCalls == 2 }, timeout: 1.0)
            check(drained, "LiveCalendarClient.refresh fires all waiting callbacks on eval timeout")
            check(client.running[timeoutKey] == nil && client.runningCount == baselineRunning,
                  "LiveCalendarClient.refresh clears running[k] after eval timeout")
            check(firstBrowser?.closeRequested == true && reclaims == 1,
                  "LiveCalendarClient.refresh closes hung browser and triggers onClose once")
            check(client.state(for: timeoutFavorite, profilePath: "TimeoutTest")?.failed == true,
                  "LiveCalendarClient.refresh marks state failed on eval timeout")

            // A follow-up refresh must not be wedged.
            var secondThen = 0
            client.refresh(favorite: timeoutFavorite, profilePath: "TimeoutTest") { secondThen += 1 }
            let secondBrowser = client.running[timeoutKey]?.browser
            check(secondBrowser != nil && secondBrowser !== firstBrowser,
                  "subsequent LiveCalendarClient.refresh after timeout is not wedged")
            let secondEval = pumpRunLoop(until: { secondBrowser?.hasPending("Runtime.evaluate") == true }, timeout: 1.0)
            check(secondEval, "subsequent LiveCalendarClient.refresh reaches Runtime.evaluate")
            secondBrowser?.reply(to: "Runtime.evaluate", with: #"{"result":{"value":"{\"items\":[]}"}}"#)
            let secondDone = pumpRunLoop(until: { secondThen == 1 }, timeout: 1.0)
            check(secondDone && client.running[timeoutKey] == nil && client.runningCount == baselineRunning,
                  "subsequent LiveCalendarClient.refresh completes and clears running[k]")
            let recovered = client.state(for: timeoutFavorite, profilePath: "TimeoutTest")
            check(recovered?.failed == false && recovered?.fetched != nil && reclaims == 2,
                  "subsequent LiveCalendarClient.refresh recovers state and triggers onClose again")
        }

        HiddenPage.onClose = nil
        if failed > 0 { exit(1) }
        print("LiveCalendarLifecycleTests: all passed")
    }
}
