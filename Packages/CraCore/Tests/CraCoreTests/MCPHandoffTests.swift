import CraCore
import Foundation
import Testing

struct MCPHandoffTests {
    @Test func startRequiresHandoffCapableNonCleanLongLivedSession() {
        var store = MCPHandoffStore()
        let owner = UUID(), regular = UUID(), cleanTab = UUID(), cliTab = UUID(), capable = UUID()
        store.register(tabID: regular, owner: owner, handoffCapable: false, clean: false, keptSession: false)
        store.register(tabID: cleanTab, owner: owner, handoffCapable: true, clean: true, keptSession: false)
        store.register(tabID: cliTab, owner: owner, handoffCapable: true, clean: false, keptSession: true)
        store.register(tabID: capable, owner: owner, handoffCapable: true, clean: false, keptSession: false)

        #expect(throws: MCPHandoffError.self) {
            try store.start(tabID: regular, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        }
        #expect(throws: MCPHandoffError.self) {
            try store.start(tabID: cleanTab, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        }
        #expect(throws: MCPHandoffError.shortLivedSessionUnsupported) {
            try store.start(tabID: cliTab, owner: owner, handoffID: UUID(), reason: nil, keptSession: true)
        }

        let hid = UUID()
        try? store.start(tabID: capable, owner: owner, handoffID: hid, reason: "Sign in", keptSession: false)
        let snap = store.status(tabID: capable, owner: owner)
        #expect(snap?.state == .waitingUser(handoffID: hid, reason: "Sign in"))
        #expect(snap?.statusName == "waiting_user")
        #expect(!store.allowsPageTool(tabID: capable))
    }

    @Test func statusIsReadOnlyAndResumeSucceedsOnceForOriginalOwner() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), otherOwner = UUID(), tab = UUID(), hid = UUID(), staleHid = UUID()
        store.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: tab, owner: owner, handoffID: hid, reason: "Captcha", keptSession: false)

        // Cannot resume while still waiting for user.
        #expect(throws: MCPHandoffError.notReturnedByUser) {
            try store.resume(tabID: tab, owner: owner, handoffID: hid)
        }
        // Page tools blocked while waitingUser.
        #expect(!store.allowsPageTool(tabID: tab))

        // User explicitly clicks Return to Agent.
        try store.userReturn(tabID: tab)
        // Page tools remain blocked until explicit resume!
        #expect(!store.allowsPageTool(tabID: tab))

        // status is read-only and retryable: calling multiple times never consumes returnedByUser.
        let s1 = try #require(store.status(tabID: tab, owner: owner))
        let s2 = try #require(store.status(tabID: tab, owner: owner))
        #expect(s1.statusName == "returned_by_user")
        #expect(s2.statusName == "returned_by_user")
        #expect(store.status(tabID: tab, owner: otherOwner) == nil)

        // Wrong owner and stale handoffId are rejected.
        #expect(throws: MCPHandoffError.notOwnedByConnection) {
            try store.resume(tabID: tab, owner: otherOwner, handoffID: hid)
        }
        #expect(throws: MCPHandoffError.staleHandoffID) {
            try store.resume(tabID: tab, owner: owner, handoffID: staleHid)
        }

        // First resume by original owner succeeds and re-enables page tools.
        let resumed = try store.resume(tabID: tab, owner: owner, handoffID: hid)
        #expect(resumed == hid)
        #expect(store.allowsPageTool(tabID: tab))
        #expect(store.status(tabID: tab, owner: owner)?.statusName == "background")

        // Duplicate resume fails.
        #expect(throws: MCPHandoffError.notReturnedByUser) {
            try store.resume(tabID: tab, owner: owner, handoffID: hid)
        }
    }

    @Test func cancelByUserOrAgentIsTerminalAndNeverRestoresBackground() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), tab1 = UUID(), tab2 = UUID()
        store.register(tabID: tab1, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        store.register(tabID: tab2, owner: owner, handoffCapable: true, clean: false, keptSession: false)

        try store.start(tabID: tab1, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        store.userCancel(tabID: tab1)
        #expect(store.status(tabID: tab1, owner: owner)?.statusName == "cancelled")
        #expect(!store.allowsPageTool(tabID: tab1))
        #expect(throws: MCPHandoffError.self) {
            try store.resume(tabID: tab1, owner: owner, handoffID: nil)
        }
        #expect(throws: MCPHandoffError.self) {
            try store.start(tabID: tab1, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        }

        try store.start(tabID: tab2, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        try store.agentCancel(tabID: tab2, owner: owner)
        #expect(store.status(tabID: tab2, owner: owner)?.statusName == "cancelled")
        #expect(!store.allowsPageTool(tabID: tab2))
        #expect(throws: MCPHandoffError.self) {
            try store.resume(tabID: tab2, owner: owner, handoffID: nil)
        }
    }

    @Test func promoteAndRevokeAreTerminalAndRevokeOverridesReturned() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), promotedTab = UUID(), revokedTab = UUID()
        store.register(tabID: promotedTab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        store.register(tabID: revokedTab, owner: owner, handoffCapable: true, clean: false, keptSession: false)

        try store.start(tabID: promotedTab, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        store.userPromote(tabID: promotedTab)
        #expect(store.status(tabID: promotedTab, owner: owner)?.statusName == "promoted_to_user")
        #expect(!store.allowsPageTool(tabID: promotedTab))
        #expect(!store.unpromotedTabs(for: owner).contains(promotedTab))
        #expect(throws: MCPHandoffError.self) {
            try store.resume(tabID: promotedTab, owner: owner, handoffID: nil)
        }

        // Revocation overrides even a pending returnedByUser state.
        let hid = UUID()
        try store.start(tabID: revokedTab, owner: owner, handoffID: hid, reason: nil, keptSession: false)
        try store.userReturn(tabID: revokedTab)
        store.revoke(tabID: revokedTab)
        #expect(store.status(tabID: revokedTab, owner: owner)?.statusName == "revoked")
        #expect(!store.allowsPageTool(tabID: revokedTab))
        #expect(throws: MCPHandoffError.revoked) {
            try store.resume(tabID: revokedTab, owner: owner, handoffID: hid)
        }
    }

    @Test func protocolValidatesTabHandoffAndHandoffCapable() {
        let tabID = UUID().uuidString
        let hid = UUID().uuidString
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "start", "reason": "Log in"]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "status"]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait"]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait", "handoffId": hid, "timeoutMs": 1_000]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait", "timeoutMs": 120_000]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "resume", "handoffId": hid]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "cancel"]))

        // timeoutMs bounds and action scoping (must NOT be clamped to page_wait's 0...10000).
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait", "timeoutMs": 999]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait", "timeoutMs": 120_001]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait", "timeoutMs": true]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait", "timeoutMs": 1500.5]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "status", "timeoutMs": 5_000]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "start", "timeoutMs": 5_000]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "resume", "timeoutMs": 5_000]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "cancel", "timeoutMs": 5_000]) != nil)

        // handoffId allowed only on resume and wait.
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "start", "handoffId": hid]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "status", "handoffId": hid]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "cancel", "handoffId": hid]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "wait", "handoffId": "not-a-uuid"]) != nil)

        // Pure bidi / control-char reasons are rejected.
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "start", "reason": "\u{202E}\u{2066}\u{200F}\u{061C}"]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "start", "reason": "\u{001B}\u{200E}"]) != nil)

        // Schema min/max for tab_handoff.timeoutMs vs page_wait.timeoutMs.
        let handoffSchema = MCPProtocol.tools.first { $0["name"] as? String == "tab_handoff" }?["inputSchema"] as? [String: Any]
        let handoffProps = handoffSchema?["properties"] as? [String: [String: Any]]
        #expect(handoffProps?["timeoutMs"]?["minimum"] as? Int == 1_000)
        #expect(handoffProps?["timeoutMs"]?["maximum"] as? Int == 120_000)

        let waitSchema = MCPProtocol.tools.first { $0["name"] as? String == "page_wait" }?["inputSchema"] as? [String: Any]
        let waitProps = waitSchema?["properties"] as? [String: [String: Any]]
        #expect(waitProps?["timeoutMs"]?["minimum"] as? Int == 0)
        #expect(waitProps?["timeoutMs"]?["maximum"] as? Int == MCPProtocol.waitTimeoutLimitMs)

        // waitTimeoutMs and waitResponseTimeout helpers.
        #expect(MCPHandoffValidation.waitTimeoutMs(from: [:]) == 30_000)
        #expect(MCPHandoffValidation.waitTimeoutMs(from: ["timeoutMs": 500]) == 1_000)
        #expect(MCPHandoffValidation.waitTimeoutMs(from: ["timeoutMs": 999_999]) == 120_000)
        #expect(MCPHandoffValidation.waitTimeoutMs(from: ["timeoutMs": 1e30]) == 120_000)
        #expect(MCPHandoffValidation.waitTimeoutMs(from: ["timeoutMs": -1e30]) == 1_000)
        #expect(MCPHandoffValidation.waitTimeoutMs(from: ["timeoutMs": true]) == 30_000)
        #expect(MCPHandoffValidation.waitResponseTimeout(arguments: [:]) == 35.0)
        #expect(MCPHandoffValidation.waitResponseTimeout(arguments: ["timeoutMs": 1_000]) == 6.0)
        #expect(MCPHandoffValidation.waitResponseTimeout(arguments: ["timeoutMs": 120_000]) == 125.0)

        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "bogus"]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "status", "reason": "x"]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "resume", "handoffId": "not-a-uuid"]) != nil)

        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "handoffCapable": true]))
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "handoffCapable": true])
            == "handoffCapable requires windowless=true.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "clean": true, "handoffCapable": true])
            == "handoffCapable cannot be combined with clean=true.")
    }

    @Test func startSanitizesReasonInStore() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), tab = UUID(), hid = UUID()
        store.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: tab, owner: owner, handoffID: hid, reason: "\u{202E}Sign in\u{200F}\u{061C}", keptSession: false)
        #expect(store.status(tabID: tab, owner: owner)?.state.reason == "Sign in")

        let tab2 = UUID(), hid2 = UUID()
        store.register(tabID: tab2, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: tab2, owner: owner, handoffID: hid2, reason: "\u{202E}\u{200E}", keptSession: false)
        #expect(store.status(tabID: tab2, owner: owner)?.state.reason == nil)
    }

    @Test func evaluateWaitCoversAllStatesAndErrors() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), other = UUID(), tab = UUID(), cliTab = UUID(), unknownTab = UUID()
        store.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        store.register(tabID: cliTab, owner: owner, handoffCapable: true, clean: false, keptSession: true)

        #expect(throws: MCPHandoffError.notRegistered) {
            try store.evaluateWait(tabID: unknownTab, owner: owner, handoffID: nil, keptSession: false)
        }
        #expect(throws: MCPHandoffError.notOwnedByConnection) {
            try store.evaluateWait(tabID: tab, owner: other, handoffID: nil, keptSession: false)
        }
        #expect(throws: MCPHandoffError.shortLivedSessionUnsupported) {
            try store.evaluateWait(tabID: tab, owner: owner, handoffID: nil, keptSession: true)
        }
        #expect(throws: MCPHandoffError.shortLivedSessionUnsupported) {
            try store.evaluateWait(tabID: cliTab, owner: owner, handoffID: nil, keptSession: false)
        }

        // Background returns immediately.
        #expect(try store.evaluateWait(tabID: tab, owner: owner, handoffID: nil, keptSession: false)
            == .immediate(state: .background, handoffID: nil))

        // Waiting returns .wait with current ID; stale ID throws.
        let hid = UUID(), stale = UUID()
        try store.start(tabID: tab, owner: owner, handoffID: hid, reason: "2FA", keptSession: false)
        #expect(try store.evaluateWait(tabID: tab, owner: owner, handoffID: nil, keptSession: false)
            == .wait(handoffID: hid))
        #expect(try store.evaluateWait(tabID: tab, owner: owner, handoffID: hid, keptSession: false)
            == .wait(handoffID: hid))
        #expect(throws: MCPHandoffError.staleHandoffID) {
            try store.evaluateWait(tabID: tab, owner: owner, handoffID: stale, keptSession: false)
        }

        // Returned returns immediately (eliminates start-vs-wait race); stale ID throws.
        try store.userReturn(tabID: tab)
        #expect(try store.evaluateWait(tabID: tab, owner: owner, handoffID: hid, keptSession: false)
            == .immediate(state: .returnedByUser(handoffID: hid), handoffID: hid))
        #expect(throws: MCPHandoffError.staleHandoffID) {
            try store.evaluateWait(tabID: tab, owner: owner, handoffID: stale, keptSession: false)
        }

        // Cancelled, promoted, and revoked all return immediately with lastHandoffID.
        let cTab = UUID(), cHid = UUID()
        store.register(tabID: cTab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: cTab, owner: owner, handoffID: cHid, reason: nil, keptSession: false)
        store.userCancel(tabID: cTab)
        #expect(try store.evaluateWait(tabID: cTab, owner: owner, handoffID: cHid, keptSession: false)
            == .immediate(state: .cancelled, handoffID: cHid))
        #expect(throws: MCPHandoffError.staleHandoffID) {
            try store.evaluateWait(tabID: cTab, owner: owner, handoffID: stale, keptSession: false)
        }

        let pTab = UUID(), pHid = UUID()
        store.register(tabID: pTab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: pTab, owner: owner, handoffID: pHid, reason: nil, keptSession: false)
        store.userPromote(tabID: pTab)
        #expect(try store.evaluateWait(tabID: pTab, owner: owner, handoffID: pHid, keptSession: false)
            == .immediate(state: .promotedToUser, handoffID: pHid))

        let rTab = UUID(), rHid = UUID()
        store.register(tabID: rTab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: rTab, owner: owner, handoffID: rHid, reason: nil, keptSession: false)
        store.revoke(tabID: rTab)
        #expect(try store.evaluateWait(tabID: rTab, owner: owner, handoffID: rHid, keptSession: false)
            == .immediate(state: .revoked, handoffID: rHid))
    }

    @Test func waiterRegistryEnforcesSingleWaiterPerTabAndCleansAllPaths() throws {
        var registry = MCPHandoffWaiterRegistry()
        let o1 = UUID(), o2 = UUID()
        let t1 = UUID(), t2 = UUID(), t3 = UUID(), t4 = UUID()
        let h1 = UUID(), h2 = UUID(), h3 = UUID(), h4 = UUID()

        let w1 = try registry.register(tabID: t1, owner: o1, handoffID: h1, clientID: 10)
        #expect(registry.count == 1)
        #expect(registry.hasActiveWaiter(tabID: t1))
        #expect(registry.waiter(forTab: t1) == w1)
        #expect(registry.waiter(forTab: t2) == nil)
        #expect(throws: MCPHandoffError.waitAlreadyActive) {
            try registry.register(tabID: t1, owner: o1, handoffID: h1, clientID: 10)
        }

        _ = try registry.register(tabID: t2, owner: o1, handoffID: h2, clientID: 11)
        _ = try registry.register(tabID: t3, owner: o1, handoffID: h3, clientID: 11)
        _ = try registry.register(tabID: t4, owner: o2, handoffID: h4, clientID: 12)
        #expect(registry.count == 4)

        // remove by waiterID
        #expect(registry.remove(waiterID: w1.waiterID) == w1)
        #expect(registry.remove(waiterID: w1.waiterID) == nil)
        #expect(!registry.hasActiveWaiter(tabID: t1))

        // takeForClient removes all waiters bound to that client fd
        let clientWaiters = registry.takeForClient(11)
        #expect(Set(clientWaiters.map(\.tabID)) == [t2, t3])
        #expect(registry.count == 1)

        // takeForOwner removes waiters for that owner
        let ownerWaiters = registry.takeForOwner(o2)
        #expect(ownerWaiters.map(\.tabID) == [t4])
        #expect(registry.count == 0)

        // takeForTab and takeAll
        _ = try registry.register(tabID: t1, owner: o1, handoffID: h1, clientID: 20)
        _ = try registry.register(tabID: t2, owner: o2, handoffID: h2, clientID: 21)
        #expect(registry.takeForTab(t1)?.tabID == t1)
        #expect(registry.takeForTab(t1) == nil)
        let remaining = registry.takeAll()
        #expect(remaining.map(\.tabID) == [t2])
        #expect(registry.count == 0)
    }

    @Test func bannerOriginDisplayTable() {
        let cases: [(input: String?, expected: String)] = [
            ("https://GitHub.COM/login?next=/home", "https://github.com"),
            ("https://github.com:443/login", "https://github.com"),
            ("http://example.com:80/a", "http://example.com"),
            ("https://example.com:8443/a", "https://example.com:8443"),
            ("http://127.0.0.1:3000/app", "http://127.0.0.1:3000"),
            ("https://github.com@evil.test/login", "https://evil.test"),
            ("https://user:pass@evil.test:9443/phish", "https://evil.test:9443"),
            ("http://[::1]:8080/path", "http://[::1]:8080"),
            ("file:///var/tmp/example/index.html", "local file"),
            ("\u{202E}file:///var/tmp/example/a.html", "local file"),
            ("data:text/html;base64,PGh1PkhpPC9odT4=", "data page"),
            ("about:blank", "this page"),
            ("", "this page"),
            (nil, "this page"),
            ("not a url", "this page"),
            ("javascript:alert(1)", "this page"),
            ("https://example.com\u{202E}/login", "https://example.com"),
        ]
        for testCase in cases {
            #expect(MCPHandoffBanner.originDisplay(for: testCase.input) == testCase.expected,
                    "originDisplay(\(String(describing: testCase.input)))")
        }
    }

    @Test func bannerPresentationAndSidebarCardText() {
        let waiting = MCPHandoffBanner.presentation(
            agentName: "\u{202E}Codex\u{200F}",
            url: "https://github.com@evil.test/login",
            reason: "\u{202E}Sign in to github.com\u{061C}",
            waiterState: .waiting
        )
        #expect(waiting.origin == "https://evil.test")
        #expect(waiting.agentName == "Codex")
        #expect(waiting.reason == "Sign in to github.com")
        #expect(waiting.fullText.hasPrefix("https://evil.test"))
        #expect(waiting.quotedReason == " “Sign in to github.com”")
        #expect(waiting.buttonVisible)
        #expect(waiting.buttonProminent)
        #expect(waiting.buttonTitle == "Return to Agent")

        let notWaiting = MCPHandoffBanner.presentation(
            agentName: "",
            url: "https://app.example.com/2fa",
            reason: "\u{200E}\u{200F}",
            waiterState: .connectedNotWaiting
        )
        #expect(notWaiting.agentName == "Agent")
        #expect(notWaiting.reason == nil)
        #expect(notWaiting.quotedReason == nil)
        #expect(notWaiting.buttonVisible)
        #expect(!notWaiting.buttonProminent)
        #expect(notWaiting.buttonTitle == "Return (Not Waiting)")

        let disconnected = MCPHandoffBanner.presentation(
            agentName: "Claude",
            url: "https://app.example.com/2fa",
            reason: "Captcha",
            waiterState: .disconnected
        )
        #expect(!disconnected.buttonVisible)
        #expect(!disconnected.buttonProminent)
        #expect(disconnected.buttonTitle == nil)

        let card = MCPHandoffBanner.sidebarCardText(
            agentName: "\u{202E}Codex",
            url: "https://github.com@evil.test/login",
            reason: "Verify\u{061C}\naccount"
        )
        #expect(card.hasPrefix("https://evil.test"))
        #expect(!card.contains("\u{202E}"))
        #expect(!card.contains("\u{061C}"))
        #expect(!card.contains("\n"))
        #expect(card.contains("“Verify account”"))

        let cardNoReason = MCPHandoffBanner.sidebarCardText(
            agentName: "Claude",
            url: "https://example.com/login",
            reason: nil
        )
        #expect(cardNoReason == "https://example.com — Claude needs a hand")
    }

    @Test func errorCodesAndTerminalReasonMatchContract() throws {
        #expect(MCPHandoffError.notRegistered.mcpErrorCode == .tabUnavailable)
        #expect(MCPHandoffError.notOwnedByConnection.mcpErrorCode == .tabUnavailable)
        #expect(MCPHandoffError.revoked.mcpErrorCode == .tabUnavailable)
        #expect(MCPHandoffError.waitAlreadyActive.mcpErrorCode == .tabBusy)
        #expect(MCPHandoffError.notHandoffCapable.mcpErrorCode == .invalidArgument)
        #expect(MCPHandoffError.cleanProfileUnsupported.mcpErrorCode == .invalidArgument)
        #expect(MCPHandoffError.shortLivedSessionUnsupported.mcpErrorCode == .invalidArgument)
        #expect(MCPHandoffError.staleHandoffID.mcpErrorCode == .invalidArgument)
        #expect(MCPHandoffError.notReturnedByUser.mcpErrorCode == .failed)
        #expect(MCPHandoffError.notReturnedByUser.mcpErrorReason == nil)
        #expect(MCPHandoffError.invalidTransition("x").mcpErrorCode == .failed)
        #expect(MCPHandoffError.invalidTransition("x").mcpErrorReason == nil)

        var store = MCPHandoffStore()
        let owner = UUID(), tab = UUID(), handoff = UUID()
        store.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: tab, owner: owner, handoffID: handoff, reason: nil, keptSession: false)
        try store.agentCancel(tabID: tab, owner: owner)

        do {
            try store.agentCancel(tabID: tab, owner: owner)
            Issue.record("Expected alreadyTerminal")
        } catch let error as MCPHandoffError {
            #expect(error.mcpErrorCode == .failed)
            #expect(error.mcpErrorReason == .handoffTerminal)
            #expect(error.errorDescription == "Tab handoff is already in terminal state cancelled.")
        }
        do {
            try store.start(tabID: tab, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
            Issue.record("Expected alreadyTerminal")
        } catch let error as MCPHandoffError {
            #expect(error.mcpErrorCode == .failed)
            #expect(error.mcpErrorReason == .handoffTerminal)
            #expect(error.errorDescription == "Cannot start handoff while tab is in state cancelled.")
        }
    }
}
