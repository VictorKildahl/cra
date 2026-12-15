import CraCore
import Foundation
import Testing

struct BrowserHeadersTests {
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
    }

    @Test func securityGuardrailsBlockTransportAndCredentialHeaders() {
        #expect(BrowserHeaders.problem(arguments: [
            "action": "set",
            "domains": ["*"],
            "requestHeaders": ["x-canary-env": "canary-alpha", "x-old": NSNull()],
            "responseHeaders": ["x-resp": "ok"],
        ]) == nil)

        for reqHeader in ["Host", "Content-Length", "Cookie", "Authorization", "Proxy-Authorization"] {
            let err = BrowserHeaders.problem(arguments: [
                "action": "set",
                "domains": ["*"],
                "requestHeaders": [reqHeader: "bad"],
            ])
            #expect(err != nil, "Expected \(reqHeader) to be blocked")
        }

        for respHeader in ["Transfer-Encoding", "Connection", "Set-Cookie"] {
            let err = BrowserHeaders.problem(arguments: [
                "action": "set",
                "domains": ["*"],
                "responseHeaders": [respHeader: "bad"],
            ])
            #expect(err != nil, "Expected \(respHeader) to be blocked")
        }
    }

    @Test func dnrCompilationSupportsGlobalWildcardAndOmitsValueOnRemove() throws {
        var store = BrowserHeaders.Store()
        let owner = UUID()
        let res1 = store.set(arguments: [
            "id": "global",
            "domains": ["*"],
            "requestHeaders": ["x-canary-env": "canary-all", "x-drop": NSNull()],
            "responseHeaders": ["x-resp-debug": "on"],
        ], ownerID: owner, agentName: "Claude Code")
        guard case .success = res1 else { Issue.record("Expected global rule set"); return }

        let res2 = store.set(arguments: [
            "id": "tld",
            "domains": ["*.com"],
            "urlFilter": "/api/",
            "requestHeaders": ["x-route-tag": "staging-1"],
        ], ownerID: owner, agentName: "Claude Code")
        guard case .success = res2 else { Issue.record("Expected tld rule set"); return }

        let compiled = BrowserHeaders.compileDNR(rules: store.rules)
        #expect(compiled.count == 2)
        #expect(compiled[0].id == BrowserHeaders.dnrRuleIDStart)
        #expect(compiled[0].condition.requestDomains == nil)
        #expect(compiled[1].condition.requestDomains == ["com"])
        #expect(compiled[1].condition.urlFilter == "/api/")

        let encoded = try JSONEncoder().encode(compiled[0])
        let json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let cond = try #require(json["condition"] as? [String: Any])
        #expect(cond["requestDomains"] == nil)
        let action = try #require(json["action"] as? [String: Any])
        let reqs = try #require(action["requestHeaders"] as? [[String: Any]])
        let drop = try #require(reqs.first { ($0["header"] as? String) == "x-drop" })
        #expect(drop["operation"] as? String == "remove")
        #expect(drop["value"] == nil)

        #expect(store.visibleHeaderNames(forURL: "https://app.example.com/api/v1") == ["x-canary-env", "x-resp-debug", "x-route-tag"])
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
    }
}
