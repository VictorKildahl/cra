import CraCore
import Foundation
import Testing

struct BrowserHeadersTests {
    @Test func handoffWaitsWhileHeaderRulesAreOnTheirWay() {
        #expect(!BrowserHeaders.handoffNeedsSync(hasRules: false, hasPushedRules: false, isSyncing: false))
        #expect(BrowserHeaders.handoffNeedsSync(hasRules: true, hasPushedRules: true, isSyncing: false))
        // Cleared or aborted: the store is empty, Chromium still has the rules.
        #expect(BrowserHeaders.handoffNeedsSync(hasRules: false, hasPushedRules: true, isSyncing: false))
        // The first `set`: Chromium is getting the rules, the store has none yet.
        #expect(BrowserHeaders.handoffNeedsSync(hasRules: false, hasPushedRules: false, isSyncing: true))
    }

    @Test func domainNormalizationAllowsGlobalWildcardsTLDsAndExactHosts() {
        if case .failure = BrowserHeaders.normalizeDomains(nil) {} else { Issue.record("Expected nil domains rejection") }
        if case .failure = BrowserHeaders.normalizeDomains([]) {} else { Issue.record("Expected empty domains rejection") }
        #expect(BrowserHeaders.problem(arguments: ["action": "set", "requestHeaders": ["x-test": "1"]]) == BrowserHeaders.missingDomainsMessage)
        #expect(BrowserHeaders.normalizeDomains(["*"]) == .success([]))
        #expect(BrowserHeaders.normalizeDomains(["https://*/*"]) == .success([]))
        #expect(BrowserHeaders.normalizeDomains(["*.com"]) == .success(["com"]))
        #expect(BrowserHeaders.normalizeDomains(["*.Example.COM", "https://api.example.com:8443/v1", "localhost:3000"]) == .success(["example.com", "api.example.com", "localhost"]))

        if case .failure = BrowserHeaders.normalizeDomains(["foo.*.com"]) {} else { Issue.record("Expected middle wildcard rejection") }
        if case .failure = BrowserHeaders.normalizeDomains(["user@example.com"]) {} else { Issue.record("Expected userinfo rejection") }
        if case .failure = BrowserHeaders.normalizeDomains(["*", "bad domain!"]) {} else { Issue.record("Expected invalid domain rejection alongside wildcard") }
    }

    @Test func securityGuardrailsBlockTransportAndCredentialHeaders() {
        #expect(BrowserHeaders.problem(arguments: [
            "action": "set",
            "domains": ["*"],
            "requestHeaders": ["x-canary-env": "canary-alpha", "x-old": NSNull()],
            "responseHeaders": ["x-resp": "ok"],
        ]) == nil)

        for reqHeader in [
            "Host", "Content-Length", "Cookie", "Authorization", "Proxy-Authorization",
            "Origin", "Referer", "Sec-Fetch-Site", "Sec-Fetch-Mode", "sec-ch-ua", "Sec-WebSocket-Key",
        ] {
            let errSet = BrowserHeaders.problem(arguments: [
                "action": "set",
                "domains": ["*"],
                "requestHeaders": [reqHeader: "bad"],
            ])
            let errRemove = BrowserHeaders.problem(arguments: [
                "action": "set",
                "domains": ["*"],
                "requestHeaders": [reqHeader: NSNull()],
            ])
            #expect(errSet?.contains("blocked") == true, "Expected setting \(reqHeader) to be blocked")
            #expect(errRemove?.contains("blocked") == true, "Expected removing \(reqHeader) to be blocked")
        }

        for respHeader in [
            "Transfer-Encoding", "Connection", "Set-Cookie",
            "Content-Security-Policy", "Content-Security-Policy-Report-Only",
            "Access-Control-Allow-Origin", "Access-Control-Allow-Credentials", "Access-Control-Allow-Headers",
            "Access-Control-Expose-Headers", "X-Frame-Options", "X-Content-Type-Options", "Permissions-Policy",
            "Strict-Transport-Security",
            "Cross-Origin-Opener-Policy", "Cross-Origin-Embedder-Policy", "Cross-Origin-Resource-Policy",
            "Clear-Site-Data", "Location", "Refresh",
        ] {
            let errSet = BrowserHeaders.problem(arguments: [
                "action": "set",
                "domains": ["*"],
                "responseHeaders": [respHeader: "bad"],
            ])
            let errRemove = BrowserHeaders.problem(arguments: [
                "action": "set",
                "domains": ["*"],
                "responseHeaders": [respHeader: NSNull()],
            ])
            #expect(errSet?.contains("blocked") == true, "Expected setting \(respHeader) to be blocked")
            #expect(errRemove?.contains("blocked") == true, "Expected removing \(respHeader) to be blocked")
        }
    }

    @Test func dnrCompilationScopesToOwnerTabsAndSideSpecificUnredaction() throws {
        var store = BrowserHeaders.Store()
        let ownerA = UUID()
        let ownerB = UUID()
        let res1 = store.set(arguments: [
            "id": "global",
            "domains": ["*"],
            "requestHeaders": ["x-canary-env": "canary-all", "x-drop": NSNull(), "x-server-secret": "dummy"],
            "responseHeaders": ["x-resp-debug": "on"],
        ], ownerID: ownerA, agentName: "Claude Code")
        guard case .success = res1 else { Issue.record("Expected global rule set"); return }

        let res2 = store.set(arguments: [
            "id": "tld",
            "domains": ["*.com"],
            "urlFilter": "/api/",
            "requestHeaders": ["x-route-tag": "staging-1"],
        ], ownerID: ownerA, agentName: "Claude Code")
        guard case .success = res2 else { Issue.record("Expected tld rule set"); return }

        let resB = store.set(arguments: [
            "id": "global",
            "domains": ["*"],
            "requestHeaders": ["x-other-agent": "b"],
        ], ownerID: ownerB, agentName: "Other")
        guard case .success = resB else { Issue.record("Expected ownerB rule set"); return }

        #expect(BrowserHeaders.compileDNR(rules: store.rules, tabIDsByOwner: [:]).isEmpty)

        let compiled = BrowserHeaders.compileDNR(rules: store.rules, tabIDsByOwner: [ownerA: [21, 9, 21, -1]])
        #expect(compiled.count == 2)
        #expect(compiled[0].id == BrowserHeaders.dnrRuleIDStart)
        #expect(compiled[0].condition.tabIds == [9, 21])
        #expect(compiled[0].condition.requestDomains == nil)
        #expect(compiled[1].condition.tabIds == [9, 21])
        #expect(compiled[1].condition.requestDomains == ["com"])
        #expect(compiled[1].condition.urlFilter == "/api/")

        let encoded = try JSONEncoder().encode(compiled[0])
        let json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let cond = try #require(json["condition"] as? [String: Any])
        #expect(cond["tabIds"] as? [Int] == [9, 21])
        #expect(cond["requestDomains"] == nil)
        let action = try #require(json["action"] as? [String: Any])
        let reqs = try #require(action["requestHeaders"] as? [[String: Any]])
        let drop = try #require(reqs.first { ($0["header"] as? String) == "x-drop" })
        #expect(drop["operation"] as? String == "remove")
        #expect(drop["value"] == nil)

        let visA = store.visibleHeaders(forURL: "https://app.example.com/api/v1", owners: [ownerA])
        #expect(visA.request == ["x-canary-env", "x-server-secret", "x-route-tag"])
        #expect(visA.response == ["x-resp-debug"])
        #expect(!visA.response.contains("x-server-secret"))
        #expect(store.visibleHeaders(forURL: "https://app.example.com/api/v1", owners: []) == .empty)

        #expect(store.clearOwner(ownerA) == 2)
        #expect(store.rules(for: ownerA).isEmpty)
        #expect(store.rules(for: ownerB).count == 1)
    }

    @Test func wireConflictDetectionAndNoticesWorkWithoutExtensionLists() {
        var store = BrowserHeaders.Store()
        let owner = UUID()
        _ = store.set(arguments: [
            "id": "canary",
            "domains": ["staging.example.com"],
            "requestHeaders": ["x-canary-env": "canary_expected", "x-drop-me": NSNull()],
            "responseHeaders": ["x-resp-tag": "expected_resp"],
        ], ownerID: owner, agentName: "Codex")

        // Exact match and OWS-padded wire match -> zero conflicts.
        let cleanReq = BrowserHeaders.detectConflicts(
            target: .request,
            wireHeaders: ["X-Canary-Env": "  canary_expected\t ", ":method": "GET"],
            url: "https://staging.example.com/api/echo?token=secret",
            rules: store.rules
        )
        #expect(cleanReq.isEmpty)

        // Overwritten value + non-removed header -> conflicts detected, URL redacted.
        let badReq = BrowserHeaders.detectConflicts(
            target: .request,
            wireHeaders: ["x-canary-env": "overwritten_by_modheader", "x-drop-me": "still_here"],
            url: "https://staging.example.com/api/echo?token=secret",
            rules: store.rules
        )
        #expect(badReq.count == 2)
        #expect(badReq.contains { $0.headerName == "x-canary-env" && $0.actual == "overwritten_by_modheader" })
        #expect(badReq.contains { $0.headerName == "x-drop-me" && $0.actual == "still_here" })
        #expect(!badReq[0].url.contains("secret"))

        // Missing response header -> conflict detected.
        let badResp = BrowserHeaders.detectConflicts(
            target: .response,
            wireHeaders: ["content-type": "application/json"],
            url: "https://staging.example.com/api/echo",
            rules: store.rules
        )
        #expect(badResp.count == 1 && badResp[0].actual == nil)

        let summary = store.bannerSummary(conflicts: badReq)
        #expect(summary?.ruleCount == 1)
        #expect(summary?.agentName == "Codex")
        #expect(summary?.hasConflict == true)

        let conflictText = BrowserHeaders.formatNotice(.conflict(badReq, networkExtensions: ["ModHeader"]))
        #expect(conflictText.contains("overwritten_by_modheader") && conflictText.contains("ModHeader"))
        #expect(BrowserHeaders.formatNotice(.abortedByUser).contains("Abort"))

        let otherOwner = UUID()
        let listForOwner = store.listPayload(for: owner, conflicts: badReq)
        let listForOther = store.listPayload(for: otherOwner, conflicts: badReq)
        #expect((listForOwner["conflicts"] as? [[String: Any]])?.count == 2)
        #expect(listForOther["conflicts"] == nil)
    }

    @Test func compiledMappingAndTargetedRollbackPreserveValidRules() {
        var store = BrowserHeaders.Store()
        let owner = UUID()
        _ = store.set(arguments: ["id": "good", "domains": ["*"], "requestHeaders": ["X-Good": "1"]], ownerID: owner, agentName: "A")
        _ = store.set(arguments: ["id": "bad", "domains": ["*"], "urlFilter": "||*", "requestHeaders": ["X-Bad": "1"]], ownerID: owner, agentName: "A")

        let mapped = BrowserHeaders.compileDNRWithMapping(rules: store.rules, tabIDsByOwner: [owner: [42]])
        #expect(mapped.count == 2)
        #expect(mapped[0].dnrRule.id == BrowserHeaders.dnrRuleIDStart && mapped[0].ruleID == "good")
        #expect(mapped[1].dnrRule.id == BrowserHeaders.dnrRuleIDStart + 1 && mapped[1].ruleID == "bad")

        let errMsg = "Rule with id \(BrowserHeaders.dnrRuleIDStart + 1) specifies an incorrect value for the \"urlFilter\" key."
        let badID = BrowserHeaders.failingDNRRuleID(from: errMsg)
        #expect(badID == BrowserHeaders.dnrRuleIDStart + 1)
        #expect(BrowserHeaders.failingDNRRuleID(from: "unrelated error") == nil)

        let victim = mapped.first { $0.dnrRule.id == badID }?.ruleID
        #expect(victim == "bad")
        #expect(store.removeRule(id: "bad", ownerID: owner) == true)
        #expect(store.rules(for: owner).map(\.id) == ["good"])
    }

    /// 22 Dec: the rules were back 2.7 s after Resume, and the requests in between were listed as conflicts for good.
    @Test func resumedSessionIsCheckedOnlyOnceItsRulesAreBack() {
        let resumed = UUID(), other = UUID()
        var watch = BrowserHeaders.ConflictWatch()
        #expect(watch.checked([resumed, other], paused: [resumed]) == [other])

        let first = watch.resumed([resumed])
        #expect(watch.checked([resumed, other], paused: []) == [other])

        let second = watch.resumed([resumed])
        watch.rulesAreBack(after: first)
        #expect(watch.checked([resumed], paused: []).isEmpty, "paused and resumed again: the newer answer counts")

        watch.rulesAreBack(after: second)
        #expect(watch.checked([resumed, other], paused: []) == [resumed, other])
        #expect(watch.checked([resumed], paused: [resumed]).isEmpty)
    }

    @Test func scopedBannerSummaryAndPauseStateIsolateOwnersAndFormatCompactCopy() {
        var store = BrowserHeaders.Store()
        let ownerA = UUID()
        let ownerB = UUID()
        let ownerUnrelated = UUID()

        _ = store.set(
            arguments: [
                "id": "staging",
                "domains": ["api.example.com"],
                "requestHeaders": ["x-env": "staging", "x-region": "us"],
            ],
            ownerID: ownerA,
            agentName: "Cra CLI",
            sessionName: "s1"
        )
        _ = store.set(
            arguments: [
                "id": "canary",
                "domains": ["*"],
                "requestHeaders": ["x-canary": "1", "x-debug": "on", "x-trace": "abc"],
            ],
            ownerID: ownerB,
            agentName: "Cra CLI",
            sessionName: "s2"
        )

        // Unrelated tabs / empty owner set never get a banner summary.
        #expect(store.bannerSummary(for: [], pausedOwners: [], conflicts: []) == nil)
        #expect(store.bannerSummary(for: [ownerUnrelated], pausedOwners: [], conflicts: []) == nil)

        // Scoped to ownerA only sees ownerA's rules and session name.
        let sumA = store.bannerSummary(for: [ownerA], pausedOwners: [ownerB], conflicts: [])
        #expect(sumA?.ownerIDs == [ownerA])
        #expect(sumA?.ruleCount == 1)
        #expect(sumA?.sessionNames == ["s1"])
        #expect(sumA?.agentDisplayLabel == "Cra CLI (s1)")
        #expect(sumA?.compactScopeLabel == "s1")
        #expect(sumA?.isPaused == false)
        #expect(sumA?.headerNames == ["x-env", "x-region"])
        #expect(sumA?.bannerText(for: .full) == "Headers modified on this tab: x-env, x-region · Cra CLI (s1)")
        #expect(sumA?.bannerText(for: .compactDismiss) == "Headers: x-env, x-region · s1")
        #expect(sumA?.bannerText(for: .compactAll) == "x-env +1")
        #expect(sumA?.bannerToolTip.contains("Status: Active") == true)
        #expect(sumA?.stripToolTip.contains("Active header overrides") == true)

        // Scoped to paused ownerB suppresses conflicts, hides from activeRules and visibleHeaders, and formats paused copy.
        let conflictB = BrowserHeaders.Conflict(
            target: .request,
            headerName: "x-canary",
            expected: .set("1"),
            actual: nil,
            url: "https://example.com/",
            ruleID: "canary",
            ownerID: ownerB
        )
        let pausedB = store.bannerSummary(for: [ownerB], pausedOwners: [ownerB], conflicts: [conflictB])
        #expect(pausedB?.ownerIDs == [ownerB])
        #expect(pausedB?.isPaused == true)
        #expect(pausedB?.hasConflict == false)
        #expect(pausedB?.conflictSummary == nil)
        #expect(pausedB?.bannerText(for: .full) == "Headers paused on this tab: x-canary, x-debug, x-trace · Cra CLI (s2)")
        #expect(pausedB?.bannerText(for: .compactDismiss) == "Paused: x-canary, x-debug +1 · s2")
        #expect(pausedB?.bannerText(for: .compactAll) == "x-canary +2")
        #expect(pausedB?.bannerToolTip.contains("Status: Paused") == true)
        #expect(pausedB?.stripToolTip.contains("Paused — header overrides suspended") == true)

        // Resumed ownerB surfaces conflict again.
        let resumedB = store.bannerSummary(for: [ownerB], pausedOwners: [], conflicts: [conflictB])
        #expect(resumedB?.isPaused == false)
        #expect(resumedB?.hasConflict == true)
        #expect(resumedB?.bannerText(for: .full).contains("Header conflict") == true)
        #expect(resumedB?.bannerText(for: .compactDismiss) == "Conflict: x-canary, x-debug +1 · s2")
        #expect(resumedB?.bannerText(for: .compactAll) == "Conflict: x-canary +2")
        #expect(resumedB?.bannerToolTip.contains("Conflict:") == true)

        // activeRules, hasActiveRules, visibleHeaders, listPayload, and prunedOwners respect pausedOwners.
        #expect(store.activeRules(excludingPaused: [ownerB]).map(\.id) == ["staging"])
        #expect(store.activeRules(excludingPaused: [ownerA, ownerB]).isEmpty)
        #expect(store.hasActiveRules(forAny: [ownerB], excludingPaused: [ownerB]) == false)
        #expect(store.hasActiveRules(forAny: [ownerA, ownerB], excludingPaused: [ownerB]) == true)
        #expect(store.visibleHeaders(forURL: "https://api.example.com/v1", owners: [ownerB], excludingPaused: [ownerB]) == .empty)
        #expect(store.visibleHeaders(forURL: "https://api.example.com/v1", owners: [ownerA], excludingPaused: [ownerB]).request == ["x-env", "x-region"])

        let pausedList = store.listPayload(for: ownerB, conflicts: [conflictB], isPaused: true)
        #expect(pausedList["paused"] as? Bool == true)
        #expect(pausedList["conflicts"] == nil)
        let activeList = store.listPayload(for: ownerB, conflicts: [conflictB], isPaused: false)
        #expect(activeList["paused"] == nil)
        #expect((activeList["conflicts"] as? [[String: Any]])?.count == 1)

        #expect(store.prunedOwners([ownerA, ownerB, ownerUnrelated]) == [ownerA, ownerB])

        // Layout tiers and pause/resume notices.
        #expect(BrowserHeaders.bannerLayoutTier(width: 500) == .full)
        #expect(BrowserHeaders.bannerLayoutTier(width: 420) == .full)
        #expect(BrowserHeaders.bannerLayoutTier(width: 320) == .compactDismiss)
        #expect(BrowserHeaders.bannerLayoutTier(width: 260) == .compactDismiss)
        #expect(BrowserHeaders.bannerLayoutTier(width: 200) == .compactAll)
        #expect(BrowserHeaders.formatNotice(.pausedByUser).contains("paused"))
        #expect(BrowserHeaders.formatNotice(.resumedByUser).contains("resumed"))
    }

    /// Chromium's MV3 filter worker can take more than 5 s to confirm `updateSessionRules` on cold start or behind a
    /// queued snapshot update; keep the wait at 10 s while preserving headroom inside MCP's 20 s default tool timeout.
    @Test func dnrApplyTimeoutAbsorbsSlowConfirmationWithMCPHeadroom() {
        #expect(
            BrowserHeaders.dnrApplyTimeout > 5.0,
            "dnrApplyTimeout must exceed 5.0 s to avoid flaky >5 s Chromium DNR confirmation timeouts"
        )
        #expect(BrowserHeaders.dnrApplyTimeout == 10.0)

        for action in ["set", "clear"] {
            let mcpTimeout = MCPProtocol.responseTimeout(parsed: [
                "method": "tools/call",
                "params": ["name": "browser_headers", "arguments": ["action": action]],
            ])
            #expect(
                mcpTimeout - BrowserHeaders.dnrApplyTimeout >= 5.0,
                "browser_headers \(action) needs >=5 s headroom inside MCP's \(mcpTimeout) s response timeout"
            )
        }

        #expect(BrowserHeaders.dnrApplyTimeout <= Double(MCPReplLimits.defaultTimeoutMs) / 1000.0)
    }

    @Test func zeroScopedTabWarningAndListScopedTabCountContract() {
        var zeroPayload: [String: Any] = ["ruleCount": 1]
        BrowserHeaders.decorateAppliedSetPayload(&zeroPayload, scopedTabCount: 0)
        #expect(zeroPayload["applied"] as? Bool == true)
        #expect(zeroPayload["scopedTabCount"] as? Int == 0)
        #expect(zeroPayload["warning"] as? String == BrowserHeaders.zeroScopedTabsWarning)

        var negativePayload: [String: Any] = ["ruleCount": 1]
        BrowserHeaders.decorateAppliedSetPayload(&negativePayload, scopedTabCount: -1)
        #expect(negativePayload["applied"] as? Bool == true)
        #expect(negativePayload["scopedTabCount"] as? Int == 0)
        #expect(negativePayload["warning"] as? String == BrowserHeaders.zeroScopedTabsWarning)

        var oneTabPayload: [String: Any] = ["ruleCount": 1, "warning": "stale warning"]
        BrowserHeaders.decorateAppliedSetPayload(&oneTabPayload, scopedTabCount: 1)
        #expect(oneTabPayload["applied"] as? Bool == true)
        #expect(oneTabPayload["scopedTabCount"] as? Int == 1)
        #expect(oneTabPayload["warning"] == nil)

        var twoTabPayload: [String: Any] = ["ruleCount": 1, "warning": "stale warning"]
        BrowserHeaders.decorateAppliedSetPayload(&twoTabPayload, scopedTabCount: 2)
        #expect(twoTabPayload["applied"] as? Bool == true)
        #expect(twoTabPayload["scopedTabCount"] as? Int == 2)
        #expect(twoTabPayload["warning"] == nil)

        var store = BrowserHeaders.Store()
        let owner = UUID()
        _ = store.set(arguments: ["id": "r1", "domains": ["*"], "requestHeaders": ["x-test": "1"]], ownerID: owner, agentName: "Agent")

        let omitted = store.listPayload(for: owner)
        #expect(omitted["scopedTabCount"] == nil)

        let zeroList = store.listPayload(for: owner, scopedTabCount: 0)
        #expect(zeroList["scopedTabCount"] as? Int == 0)

        let threeList = store.listPayload(for: owner, scopedTabCount: 3)
        #expect(threeList["scopedTabCount"] as? Int == 3)

        let negList = store.listPayload(for: owner, scopedTabCount: -2)
        #expect(negList["scopedTabCount"] as? Int == 0)

        let pausedList = store.listPayload(for: owner, isPaused: true, scopedTabCount: 2)
        #expect(pausedList["paused"] as? Bool == true)
        #expect(pausedList["scopedTabCount"] as? Int == 2)
    }
}
