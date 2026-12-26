import CraCore
import CraEngine
import Foundation

@main
struct MCPHandoffServiceTests {
    static var failures = 0
    static var passed = 0

    static func main() async {
        await run("start_waits_for_header_rule_removal_before_mounting_window") { try await testStartWaitsForSync() }
        await run("start_fast_path_without_active_rules_is_synchronous") { try await testStartFastPath() }
        await run("start_cancel_during_sync_skips_mount_and_keeps_cancelled") { try await testStartCancelDuringSync() }
        await run("start_revoke_during_sync_skips_mount_and_keeps_revoked") { try await testStartRevokeDuringSync() }
        await run("start_promote_during_sync_returns_already_terminal") { try await testStartPromoteDuringSync() }
        await run("start_disallowed_tab_during_sync_revokes_and_cleans_up") { try await testStartDisallowedTabDuringSync() }
        await run("start_browser_closed_during_sync_revokes_and_cleans_up") { try await testStartBrowserClosedDuringSync() }
        await run("start_browser_replaced_during_sync_does_not_close_replacement") { try await testStartBrowserReplacedDuringSync() }
        await run("start_kept_session_or_disconnected_during_sync_revokes") { try await testStartOwnerInvalidDuringSync() }
        await run("start_server_disabled_during_sync_skips_mount") { try await testStartServerDisabledDuringSync() }
        await run("start_reply_cancelled_during_sync_revokes_and_cleans_up") { try await testStartReplyCancelledDuringSync() }
        await run("start_reply_finished_during_sync_revokes_and_cleans_up") { try await testStartReplyFinishedDuringSync() }
        await run("start_non_applied_outcomes_fail_closed_and_clean_up") { try await testStartNonAppliedOutcomesFailClosed() }
        await run("start_wait_registered_during_sync_sets_waiting_banner_state") { try await testStartWaitArrivesDuringSync() }
        await run("start_existing_handoff_window_during_sync_fails_cleanly") { try await testStartExistingWindowDuringSync() }
        await run("start_app_deallocated_during_sync_revokes_and_skips_mount") { try await testStartAppDeallocatedDuringSync() }
        await run("start_sync_updates_waiter_and_cleans_waiter_on_failure") { try await testStartWaiterClearedOnFailure() }
        await run("start_waits_while_a_header_change_is_in_flight") { try await testStartWaitsForChangeInFlight() }
        await run("start_returns_error_when_already_waiting") { try await testStartDuplicateRejected() }
        await run("resume_waits_for_header_rule_sync_before_returning_background") { try await testResumeWaitsForSync() }
        await run("resume_fast_path_without_active_rules_is_synchronous") { try await testResumeFastPath() }
        await run("resume_timed_out_still_completes_background") { try await testResumeTimedOutStillCompletes() }
        await run("resume_cancel_during_sync_returns_already_terminal") { try await testResumeCancelDuringSync() }
        await run("resume_revoked_or_closed_or_replaced_during_sync_fails") { try await testResumeInvalidatedDuringSync() }
        await run("resume_restarted_during_sync_returns_invalid_transition") { try await testResumeRestartedDuringSync() }
        await run("resume_reply_cancelled_during_sync_returns_error") { try await testResumeReplyCancelledDuringSync() }
        await run("resume_server_disabled_during_sync_returns_revoked") { try await testResumeServerDisabledDuringSync() }
        await run("resume_rejects_non_owner_pre_await") { try await testResumeNonOwnerRejected() }

        print("MCPHandoffServiceTests: \(passed) passed, \(failures) failed")
        if failures > 0 { exit(1) }
    }

    static func run(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            passed += 1
        } catch {
            failures += 1
            fputs("FAIL \(name): \(error)\n", stderr)
        }
    }

    struct CheckFailure: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor
    final class ResultSignal {
        private(set) var value: [String: Any]?
        private var waiters: [CheckedContinuation<[String: Any], Never>] = []

        func complete(_ result: [String: Any]) {
            value = result
            let pending = waiters
            waiters.removeAll()
            pending.forEach { $0.resume(returning: result) }
        }

        func wait() async -> [String: Any] {
            if let value { return value }
            return await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }
    }

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() {
            throw CheckFailure(description: message)
        }
    }

    static func decodePayload(_ content: [String: Any]) throws -> (isError: Bool, text: String, json: [String: Any]?) {
        let isError = content["isError"] as? Bool ?? false
        let items = content["content"] as? [[String: Any]] ?? []
        let text = items.first?["text"] as? String ?? ""
        let json = text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return (isError, text, json)
    }

    @MainActor
    static func makeFixture(activeRules: Bool) -> (server: MCPServer, app: AppDelegate, owner: UUID, tab: UUID, browser: CraBrowser, page: MCPPage) {
        BrowserHeadersService.shared.reset()
        BrowserHeadersService.shared.hasActiveRules = activeRules
        let app = AppDelegate()
        let server = MCPServer()
        server.app = app
        let owner = UUID()
        let tab = UUID()
        let browser = CraBrowser(url: "https://example.com/auth", title: "Auth")
        let page = MCPPage()
        server.liveOwners.insert(owner)
        server.agentTabs[tab] = AgentTabEntry(owner: owner, browser: browser)
        server.pages[tab] = page
        server.handoffs.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        return (server, app, owner, tab, browser, page)
    }

    // --- startHandoff tests ---

    @MainActor
    static func testStartWaitsForSync() async throws {
        let (server, app, owner, tab, _, page) = makeFixture(activeRules: true)
        let startResult = ResultSignal()
        let reply = MCPReply()

        server.handleTabHandoff(tab, arguments: ["action": "start", "reason": "Sign in"], owner: owner, reply: reply, app: app) {
            startResult.complete($0)
        }
        await BrowserHeadersService.shared.waitForSyncStart()

        try check(server.handoffs.isWaitingUser(tabID: tab), "handoffs must enter waiting_user before sync so DNR excludes the tab")
        try check(page.clearAndPauseCalls == 1, "observation must pause before sync")
        try check(BrowserHeadersService.shared.noteTabAttachmentsChangedCalls == 1, "tab attachment change must be noted before sync")
        try check(server.handoffWindows[tab] == nil, "Little Window MUST NOT mount while header rule removal is still pending")
        try check(app.madeWindows.isEmpty, "makeHandoffLittleWindow MUST NOT run while header rule removal is still pending")
        try check(server.handoffCardTexts[tab] == nil, "sidebar card MUST NOT appear while header rule removal is still pending")
        try check(startResult.value == nil, "waiting_user reply MUST NOT be sent while header rule removal is still pending")

        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()
        let payload = try decodePayload(result)
        try check(!payload.isError, "expected success, got: \(payload.text)")
        try check(payload.json?["state"] as? String == "waiting_user", "expected waiting_user state, got: \(payload.text)")
        try check(payload.json?["shownToUser"] as? Bool == false, "expected shownToUser=false")
        try check(payload.json?["needsUserOpen"] as? Bool == true, "expected needsUserOpen=true")
        try check(server.handoffWindows[tab] != nil, "Little Window must mount after sync applies")
        try check(server.handoffWindows[tab]?.handoff?.waiterState == .connectedNotWaiting, "expected connectedNotWaiting banner state")
        try check(server.handoffCardTexts[tab] != nil, "sidebar card must be set after sync applies")
    }

    /// An aborted or first header change: the store is empty, but Chromium may still hold rules for the tab.
    @MainActor
    static func testStartWaitsForChangeInFlight() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: false)
        BrowserHeadersService.shared.hasChangeInFlight = true
        BrowserHeadersService.shared.immediateOutcome = nil
        let startResult = ResultSignal()
        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        try check(server.handoffWindows[tab] == nil, "Little Window MUST NOT mount while a header change is in flight")
        await BrowserHeadersService.shared.waitForSyncStart()
        try check(startResult.value == nil, "start MUST NOT answer while a header change is in flight")
        BrowserHeadersService.shared.finishNextSync(.applied)
        let payload = try decodePayload(await startResult.wait())
        try check(!payload.isError && server.handoffWindows[tab] != nil, "Little Window must mount once the change is confirmed, got: \(payload.text)")
    }

    @MainActor
    static func testStartFastPath() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: false)
        var completionResult: [String: Any]?
        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) {
            completionResult = $0
        }
        try check(BrowserHeadersService.shared.syncCalls == 0, "fast path must not call syncSessionRules when no rules are active")
        try check(server.handoffWindows[tab] != nil, "fast path must mount Little Window synchronously")
        let result = try checkUnwrap(completionResult, "fast path must complete synchronously")
        let payload = try decodePayload(result)
        try check(!payload.isError && payload.json?["state"] as? String == "waiting_user", "expected waiting_user, got: \(payload.text)")
    }

    @MainActor
    static func testStartCancelDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()
        var cancelResult: [String: Any]?

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.handleTabHandoff(tab, arguments: ["action": "cancel"], owner: owner, app: app) { cancelResult = $0 }
        let cancelPayload = try decodePayload(try checkUnwrap(cancelResult, "cancel must complete synchronously"))
        try check(!cancelPayload.isError && cancelPayload.json?["state"] as? String == "cancelled", "expected cancelled")
        try check(server.agentTabs[tab] == nil && browser.isClosed, "cancel must remove and close agent tab")

        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "cancelled handoff MUST NOT mount a zombie Little Window")
        try check(server.handoffCardTexts[tab] == nil, "cancelled handoff MUST NOT publish a sidebar card")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "cancelled", "state must stay cancelled")
        let startPayload = try decodePayload(result)
        try check(startPayload.isError, "start must fail after cancel during sync")
        let structured = result["structuredContent"] as? [String: Any]
        let errorObj = structured?["error"] as? [String: Any]
        try check(errorObj?["code"] as? String == MCPError.Code.failed.rawValue, "expected failed error code for terminal cancel")
        try check(errorObj?["reason"] as? String == MCPError.Reason.handoffTerminal.rawValue,
                  "expected handoff_terminal reason, got: \(String(describing: errorObj))")
    }

    @MainActor
    static func testStartRevokeDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.revokeHandoffs(for: owner)
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "revoked handoff MUST NOT mount Little Window")
        try check(browser.isClosed && server.agentTabs[tab] == nil, "revoked tab must remain closed and removed")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "state must stay revoked")
        let payload = try decodePayload(result)
        try check(payload.isError, "start must fail after revoke")
    }

    @MainActor
    static func testStartPromoteDuringSync() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.handoffs.userPromote(tabID: tab)
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "promoted handoff MUST NOT mount Little Window")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "promoted_to_user", "must not overwrite promoted_to_user")
        let payload = try decodePayload(result)
        try check(payload.isError && payload.text.contains("promoted_to_user"), "expected alreadyTerminal error, got: \(payload.text)")
    }

    @MainActor
    static func testStartDisallowedTabDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.disallowedTabs.insert(tab)
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "disallowed tab MUST NOT mount Little Window")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "must revoke stuck waitingUser state")
        try check(browser.isClosed && server.agentTabs[tab] == nil, "must clean up unpromoted handoff tab")
        let payload = try decodePayload(result)
        try check(payload.isError, "expected error for disallowed tab")
    }

    @MainActor
    static func testStartBrowserClosedDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        browser.isClosed = true
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "closed browser MUST NOT mount Little Window")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "must revoke stuck waitingUser")
        try check(server.agentTabs[tab] == nil, "must remove dead agent tab")
        let payload = try decodePayload(result)
        try check(payload.isError, "expected error for closed browser")
    }

    @MainActor
    static func testStartBrowserReplacedDuringSync() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        let replacement = CraBrowser(url: "https://example.com/new", title: "New")
        server.agentTabs[tab] = AgentTabEntry(owner: owner, browser: replacement)
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "replaced browser MUST NOT mount Little Window")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "must revoke stale handoff")
        try check(server.agentTabs[tab]?.browser === replacement && !replacement.isClosed, "MUST NOT close replacement browser")
        let payload = try decodePayload(result)
        try check(payload.isError, "expected error when browser changed")
    }

    @MainActor
    static func testStartOwnerInvalidDuringSync() async throws {
        for mode in ["kept", "disconnected"] {
            let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
            let startResult = ResultSignal()
            server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
            await BrowserHeadersService.shared.waitForSyncStart()

            if mode == "kept" {
                server.keptSessionOwners.insert(owner)
            } else {
                server.liveOwners.remove(owner)
            }
            BrowserHeadersService.shared.finishNextSync(.applied)
            let result = await startResult.wait()

            try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "\(mode): MUST NOT mount Little Window")
            try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "\(mode): must revoke")
            try check(browser.isClosed && server.agentTabs[tab] == nil, "\(mode): must destroy tab")
            let payload = try decodePayload(result)
            try check(payload.isError, "\(mode): expected error")
        }
    }

    @MainActor
    static func testStartServerDisabledDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.enabled = false
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "disabled server MUST NOT mount Little Window")
        try check(!browser.isClosed, "disabled server path must not mutate browser outside stop()")
        let payload = try decodePayload(result)
        try check(payload.isError, "expected error when server disabled")
    }

    @MainActor
    static func testStartReplyCancelledDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let reply = MCPReply()
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, reply: reply, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        reply.cancel()
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "cancelled reply MUST NOT mount Little Window")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "must clean up waitingUser")
        try check(browser.isClosed && server.agentTabs[tab] == nil, "must clean up unpromoted tab")
        let payload = try decodePayload(result)
        try check(payload.isError && payload.text.contains("cancelled"), "expected cancelled error, got: \(payload.text)")
    }

    @MainActor
    static func testStartReplyFinishedDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let reply = MCPReply()
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, reply: reply, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        reply.finish(nil)
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "finished reply MUST NOT mount Little Window")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "must revoke waitingUser")
        try check(browser.isClosed && server.agentTabs[tab] == nil, "must clean up tab")
        let payload = try decodePayload(result)
        try check(payload.isError && payload.text.contains("cancelled"), "expected cancelled error, got: \(payload.text)")
    }

    @MainActor
    static func testStartNonAppliedOutcomesFailClosed() async throws {
        let outcomes: [(ChromiumFilterLists.HeaderApplyOutcome, String)] = [
            (.failed("DNR rejected"), "DNR rejected"),
            (.failed(nil), "Could not remove active header rules"),
            (.timedOut, "Timed out"),
            (.superseded, "superseded")
        ]
        for (outcome, expectedSnippet) in outcomes {
            let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
            let startResult = ResultSignal()

            server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
            await BrowserHeadersService.shared.waitForSyncStart()
            BrowserHeadersService.shared.finishNextSync(outcome)
            let result = await startResult.wait()

            try check(server.handoffWindows[tab] == nil && app.madeWindows.isEmpty, "\(expectedSnippet): MUST NOT mount Little Window")
            try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "\(expectedSnippet): must revoke")
            try check(browser.isClosed && server.agentTabs[tab] == nil, "\(expectedSnippet): must destroy unpromoted tab")
            let payload = try decodePayload(result)
            try check(payload.isError && payload.text.contains(expectedSnippet),
                      "\(expectedSnippet): expected error containing snippet, got: \(payload.text)")
        }
    }

    @MainActor
    static func testStartWaitArrivesDuringSync() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.handleTabHandoff(tab, arguments: ["action": "wait", "timeoutMs": 5000], owner: owner, app: app) { _ in }
        try check(server.handoffWaiters.hasActiveWaiter(tabID: tab), "waiter must register during sync")

        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        let payload = try decodePayload(result)
        try check(!payload.isError, "expected start success")
        try check(server.handoffWindows[tab]?.handoff?.waiterState == .waiting, "waiterState must reflect waiter registered during await")
    }

    @MainActor
    static func testStartExistingWindowDuringSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        let existingSession = AgentHandoffSession(
            tabID: tab, handoffID: UUID(), agentName: "Other", reason: nil, url: browser.currentURL,
            waiterState: .connectedNotWaiting, onReturn: { _ in }, onCancel: {}, onPromote: {}, onTakeOver: {}, onURLChange: { _ in }
        )
        let existing = LittleWindowController(browser: browser, handoff: existingSession, space: nil)
        server.handoffWindows[tab] = existing

        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] === existing, "must not overwrite an unexpected existing handoffWindow")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "must revoke stale waitingUser")
        let payload = try decodePayload(result)
        try check(payload.isError, "expected error when handoffWindow already exists")
    }

    @MainActor
    static func testStartAppDeallocatedDuringSync() async throws {
        BrowserHeadersService.shared.reset()
        BrowserHeadersService.shared.hasActiveRules = true
        let server = MCPServer()
        let owner = UUID()
        let tab = UUID()
        let browser = CraBrowser(url: "https://example.com/auth", title: "Auth")
        server.liveOwners.insert(owner)
        server.agentTabs[tab] = AgentTabEntry(owner: owner, browser: browser)
        server.pages[tab] = MCPPage()
        server.handoffs.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        let startResult = ResultSignal()

        do {
            let scopedApp = AppDelegate()
            server.app = scopedApp
            server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: scopedApp) { startResult.complete($0) }
        }
        await BrowserHeadersService.shared.waitForSyncStart()

        try check(server.app == nil, "test setup must release AppDelegate before sync finishes")
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await startResult.wait()

        try check(server.handoffWindows[tab] == nil, "must not mount Little Window after AppDelegate deallocates")
        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "revoked", "must revoke stuck waitingUser")
        try check(browser.isClosed && server.agentTabs[tab] == nil, "must clean up tab")
        let payload = try decodePayload(result)
        try check(payload.isError, "expected error after app deallocation")
    }

    @MainActor
    static func testStartWaiterClearedOnFailure() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let waitResult = ResultSignal()
        let startResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.handleTabHandoff(tab, arguments: ["action": "wait", "timeoutMs": 5000], owner: owner, app: app) { waitResult.complete($0) }
        BrowserHeadersService.shared.finishNextSync(.failed("boom"))
        let sResult = await startResult.wait()
        let wResult = await waitResult.wait()

        try check(!server.handoffWaiters.hasActiveWaiter(tabID: tab), "waiter must be released on sync failure")
        let waitPayload = try decodePayload(wResult)
        try check(waitPayload.json?["state"] as? String == "revoked", "waiter must receive revoked, got: \(waitPayload.text)")
        let startPayload = try decodePayload(sResult)
        try check(startPayload.isError, "start must fail")
    }

    @MainActor
    static func testStartDuplicateRejected() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let firstResult = ResultSignal()
        var dupResult: [String: Any]?

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { firstResult.complete($0) }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { dupResult = $0 }
        let payload = try decodePayload(try checkUnwrap(dupResult, "duplicate start must complete immediately"))
        try check(payload.isError, "duplicate start must fail while first start is waiting on sync")

        BrowserHeadersService.shared.finishNextSync(.applied)
        _ = await firstResult.wait()
    }

    // --- resumeHandoff tests ---

    @MainActor
    static func prepareReturned(_ server: MCPServer, app: AppDelegate, owner: UUID, tab: UUID) throws -> UUID {
        BrowserHeadersService.shared.hasActiveRules = false
        var startResult: [String: Any]?
        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { startResult = $0 }
        let payload = try decodePayload(try checkUnwrap(startResult, "setup start must succeed"))
        let hid = try checkUnwrap((payload.json?["handoffId"] as? String).flatMap(UUID.init(uuidString:)), "missing handoffId")
        server.handoffWindows[tab]?.returnHandoffToAgent()
        BrowserHeadersService.shared.hasActiveRules = true
        return hid
    }

    @MainActor
    static func testResumeWaitsForSync() async throws {
        let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        let resumeResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, app: app) {
            resumeResult.complete($0)
        }
        await BrowserHeadersService.shared.waitForSyncStart()

        try check(server.handoffs.status(tabID: tab, owner: owner)?.statusName == "background", "resume transitions to background before sync")
        try check(resumeResult.value == nil, "resume MUST NOT return background before header sync completes")

        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await resumeResult.wait()

        let payload = try decodePayload(result)
        try check(!payload.isError, "expected success, got: \(payload.text)")
        try check(payload.json?["state"] as? String == "background", "expected background")
        try check(payload.json?["handoffId"] as? String == hid.uuidString, "expected matching handoffId")
        try check(payload.json?["url"] as? String == browser.currentURL, "expected current URL")
    }

    @MainActor
    static func testResumeFastPath() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: false)
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        BrowserHeadersService.shared.hasActiveRules = false
        var resumeResult: [String: Any]?

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, app: app) {
            resumeResult = $0
        }
        try check(BrowserHeadersService.shared.syncCalls == 0, "resume fast path must not call syncSessionRules")
        let payload = try decodePayload(try checkUnwrap(resumeResult, "resume fast path must complete synchronously"))
        try check(!payload.isError && payload.json?["state"] as? String == "background", "expected background")
    }

    @MainActor
    static func testResumeTimedOutStillCompletes() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        let resumeResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, app: app) {
            resumeResult.complete($0)
        }
        await BrowserHeadersService.shared.waitForSyncStart()
        BrowserHeadersService.shared.finishNextSync(.timedOut)
        let result = await resumeResult.wait()

        let payload = try decodePayload(result)
        try check(!payload.isError && payload.json?["state"] as? String == "background", "resume must not wedge on .timedOut")
    }

    @MainActor
    static func testResumeCancelDuringSync() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        let resumeResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, app: app) {
            resumeResult.complete($0)
        }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.handleTabHandoff(tab, arguments: ["action": "cancel"], owner: owner, app: app) { _ in }
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await resumeResult.wait()

        let payload = try decodePayload(result)
        try check(payload.isError && payload.text.contains("cancelled"), "expected cancelled terminal error, got: \(payload.text)")
    }

    @MainActor
    static func testResumeInvalidatedDuringSync() async throws {
        for mode in ["revoked", "closed", "replaced", "disconnected", "disallowed"] {
            let (server, app, owner, tab, browser, _) = makeFixture(activeRules: true)
            let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
            let resumeResult = ResultSignal()

            server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, app: app) {
                resumeResult.complete($0)
            }
            await BrowserHeadersService.shared.waitForSyncStart()

            switch mode {
            case "revoked": server.revokeHandoffs(for: owner)
            case "closed": browser.isClosed = true
            case "replaced": server.agentTabs[tab] = AgentTabEntry(owner: owner, browser: CraBrowser(url: "https://other.test"))
            case "disconnected": server.liveOwners.remove(owner)
            case "disallowed": server.disallowedTabs.insert(tab)
            default: break
            }
            BrowserHeadersService.shared.finishNextSync(.applied)
            let result = await resumeResult.wait()

            let payload = try decodePayload(result)
            try check(payload.isError, "\(mode): resume must fail after invalidation during sync")
        }
    }

    @MainActor
    static func testResumeRestartedDuringSync() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        let resumeResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, app: app) {
            resumeResult.complete($0)
        }
        await BrowserHeadersService.shared.waitForSyncStart()

        // A second start flips state out of background with a new handoffId.
        BrowserHeadersService.shared.hasActiveRules = false
        server.handleTabHandoff(tab, arguments: ["action": "start"], owner: owner, app: app) { _ in }
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await resumeResult.wait()

        let payload = try decodePayload(result)
        try check(payload.isError && payload.text.contains("waiting_user"), "expected invalidTransition error, got: \(payload.text)")
    }

    @MainActor
    static func testResumeReplyCancelledDuringSync() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        let reply = MCPReply()
        let resumeResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, reply: reply, app: app) {
            resumeResult.complete($0)
        }
        await BrowserHeadersService.shared.waitForSyncStart()

        reply.cancel()
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await resumeResult.wait()

        let payload = try decodePayload(result)
        try check(payload.isError && payload.text.contains("cancelled"), "expected cancelled error, got: \(payload.text)")
    }

    @MainActor
    static func testResumeServerDisabledDuringSync() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        let resumeResult = ResultSignal()

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: owner, app: app) {
            resumeResult.complete($0)
        }
        await BrowserHeadersService.shared.waitForSyncStart()

        server.enabled = false
        BrowserHeadersService.shared.finishNextSync(.applied)
        let result = await resumeResult.wait()

        let payload = try decodePayload(result)
        try check(payload.isError, "expected error when server disabled")
    }

    @MainActor
    static func testResumeNonOwnerRejected() async throws {
        let (server, app, owner, tab, _, _) = makeFixture(activeRules: true)
        let other = UUID()
        let hid = try prepareReturned(server, app: app, owner: owner, tab: tab)
        var resumeResult: [String: Any]?

        server.handleTabHandoff(tab, arguments: ["action": "resume", "handoffId": hid.uuidString], owner: other, app: app) {
            resumeResult = $0
        }
        let payload = try decodePayload(try checkUnwrap(resumeResult, "non-owner resume must fail immediately"))
        try check(payload.isError, "expected error for non-owner resume")
        try check(BrowserHeadersService.shared.syncCalls == 0, "must not sync headers for rejected resume")
    }

    static func checkUnwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw CheckFailure(description: message) }
        return value
    }
}
