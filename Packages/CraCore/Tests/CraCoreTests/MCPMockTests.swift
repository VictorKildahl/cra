import CraCore
import Foundation
import Testing

struct MCPMockTests {
    @Test func loopbackOriginAcceptsStrictLoopbackAndFormatsCanonicalStrings() throws {
        let localDefault = try #require(LoopbackOrigin(urlString: "http://localhost/app?x=1#frag"))
        #expect(localDefault.scheme == "http" && localDefault.host == "localhost" && localDefault.port == 80)
        #expect(localDefault.originString == "http://localhost")
        #expect(localDefault == LoopbackOrigin(urlString: "HTTP://LOCALHOST:80/other"))
        #expect(localDefault.isSameOrigin(as: "http://localhost:80"))
        #expect(!localDefault.isSameOrigin(as: "https://localhost"))
        #expect(!localDefault.isSameOrigin(as: "http://127.0.0.1"))

        let tlsExplicit = try #require(LoopbackOrigin(urlString: "https://localhost:443/api"))
        #expect(tlsExplicit.port == 443 && tlsExplicit.originString == "https://localhost")
        #expect(try #require(LoopbackOrigin(urlString: "http://localhost:443")).originString == "http://localhost:443")
        #expect(try #require(LoopbackOrigin(urlString: "https://localhost:80")).originString == "https://localhost:80")

        let ipv4 = try #require(LoopbackOrigin(urlString: "http://127.0.0.1:3000"))
        #expect(ipv4.host == "127.0.0.1" && ipv4.port == 3000 && ipv4.originString == "http://127.0.0.1:3000")

        let ipv6 = try #require(LoopbackOrigin(urlString: "https://[::1]:8443/v1"))
        #expect(ipv6.scheme == "https" && ipv6.host == "::1" && ipv6.port == 8443)
        #expect(ipv6.originString == "https://[::1]:8443")
        #expect(try #require(LoopbackOrigin(urlString: "http://[::1]")).originString == "http://[::1]")
    }

    @Test func loopbackOriginRejectsNonLoopbackBypassAndMalformedInputs() {
        let rejected = [
            "",
            " http://localhost:3000",
            "http://localhost:3000 ",
            "http://localhost:3000\n/api",
            "http://localhost:3000\0/api",
            "ws://localhost:3000",
            "ftp://localhost",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "data:text/html,hi",
            "about:blank",
            "http:localhost:3000",
            "http:///localhost:3000",
            "//localhost:3000",
            "/api/items",
            "http://example.com",
            "https://example.com:3000",
            "http://0.0.0.0:3000",
            "http://127.0.0.2:3000",
            "http://127.1:3000",
            "http://0177.0.0.1:3000",
            "http://[::ffff:127.0.0.1]:3000",
            "http://[0:0:0:0:0:0:0:1]:3000",
            "http://::1:3000",
            "http://[::1]extra:3000",
            "http://[::1",
            "http://localhost.:3000",
            "http://sub.localhost:3000",
            "http://localhost.localdomain:3000",
            "http://%6cocalhost:3000",
            "http://127.0.0.%31:3000",
            "http://user@localhost:3000",
            "http://user:pass@localhost:3000",
            "http://evil.com@localhost:3000",
            "http://localhost@evil.com:3000",
            "http://localhost\\@evil.com:3000",
            "http://*.localhost:3000",
            "http://localhost:*/api",
            "http://*:3000/api",
            "*://localhost:3000/api",
            "http://localhost:",
            "http://localhost:0",
            "http://localhost:080",
            "http://localhost:65536",
            "http://localhost:+80",
            "http://localhost:abc",
            "http://localhost:80:80",
        ]
        for url in rejected {
            #expect(LoopbackOrigin(urlString: url) == nil, "Expected nil for \(url)")
        }
    }

    @Test func parseRuleURLNormalizesAndEnforcesSameOriginAndWildcardPlacement() throws {
        let origin = try #require(LoopbackOrigin(urlString: "http://localhost:3000/app"))
        let defaultPortOrigin = try #require(LoopbackOrigin(urlString: "http://localhost/app"))
        let ipv6Origin = try #require(LoopbackOrigin(urlString: "https://[::1]:8443"))

        #expect(MCPMock.parseRuleURL("/api/items", tabOrigin: origin) == "http://localhost:3000/api/items")
        #expect(MCPMock.parseRuleURL("/", tabOrigin: origin) == "http://localhost:3000/")
        #expect(MCPMock.parseRuleURL("/?page=*", tabOrigin: origin) == "http://localhost:3000/?page=*")
        #expect(MCPMock.parseRuleURL("http://localhost:3000", tabOrigin: origin) == "http://localhost:3000/")
        #expect(MCPMock.parseRuleURL("http://localhost:3000?a=1", tabOrigin: origin) == "http://localhost:3000/?a=1")
        #expect(MCPMock.parseRuleURL("HTTP://LOCALHOST:3000/Api/*", tabOrigin: origin) == "http://localhost:3000/Api/*")
        #expect(MCPMock.parseRuleURL("http://localhost:80/api", tabOrigin: defaultPortOrigin) == "http://localhost/api")
        #expect(MCPMock.parseRuleURL("/v1/*", tabOrigin: ipv6Origin) == "https://[::1]:8443/v1/*")

        let maxLenPath = "/" + String(repeating: "a", count: MCPMock.maxURLPatternBytes - 1)
        #expect(MCPMock.parseRuleURL(maxLenPath, tabOrigin: origin) == "http://localhost:3000" + maxLenPath)
        #expect(MCPMock.parseRuleURL(maxLenPath + "a", tabOrigin: origin) == nil)

        for bad in [
            "",
            " /api",
            "/api ",
            "/api\r\n",
            "/api\0",
            "/api\t",
            "/api space",
            "/api#section",
            "http://localhost:3000/api#section",
            "//localhost:3000/api",
            "//evil.com/api",
            "api/no-leading-slash",
            "https://localhost:3000/api",
            "http://localhost:3001/api",
            "http://127.0.0.1:3000/api",
            "https://example.com/api",
            "http://*.localhost:3000/api",
            "http://localhost:*/api",
            "http://localhost:3000*",
        ] {
            #expect(MCPMock.parseRuleURL(bad, tabOrigin: origin) == nil, "Expected nil for \(bad)")
        }
    }

    @Test func problemValidatesActionsMutualExclusionBudgetsContentTypeAndHeaders() {
        // Constants match specification.
        #expect(MCPMock.maxRulesPerTab == 32)
        #expect(MCPMock.maxBodyBytes == 65_536)
        #expect(MCPMock.maxTotalBodyBytesPerTab == 262_144)
        #expect(MCPMock.maxHeaderCount == 16)
        #expect(MCPMock.maxHeaderNameBytes == 128)
        #expect(MCPMock.maxHeaderValueBytes == 2048)
        #expect(MCPMock.maxURLPatternBytes == 2048)
        #expect(MCPMock.disabledReason == "page_mock is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages.")

        // Missing / bad action / unknown key.
        #expect(MCPMock.problem(arguments: [:]) == "page_mock needs action.")
        #expect(MCPMock.problem(arguments: ["action": 1]) == "action must be a string.")
        #expect(MCPMock.problem(arguments: ["action": "reset"]) == "action must be one of set, list, clear.")
        #expect(MCPMock.problem(arguments: ["action": "list", "bogus": 1]) == "page_mock has no argument bogus.")

        // list forbids all extra keys.
        #expect(MCPMock.problem(arguments: ["tabId": "t", "action": "list"]) == nil)
        #expect(MCPMock.problem(arguments: ["tabId": "t", "action": "list", "url": "/a"]) != nil)

        // clear forbids response keys and forbids method without url.
        #expect(MCPMock.problem(arguments: ["action": "clear"]) == nil)
        #expect(MCPMock.problem(arguments: ["action": "clear", "url": "/a", "method": "GET"]) == nil)
        #expect(MCPMock.problem(arguments: ["action": "clear", "method": "GET"]) == "method in clear requires url.")
        for key in ["status", "body", "contentType", "headers", "error"] {
            #expect(MCPMock.problem(arguments: ["action": "clear", key: key == "status" ? 200 : key == "headers" ? [:] : "x"]) != nil)
        }
        #expect(MCPMock.problem(arguments: ["action": "clear", "url": 123]) == "url must be a string.")
        #expect(MCPMock.problem(arguments: ["action": "clear", "method": "TRACE", "url": "/a"]) != nil)

        // set requires url and validates error mutual exclusion.
        #expect(MCPMock.problem(arguments: ["action": "set"]) == "set needs url.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": ""]) == "url must not be empty.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a\n"]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a#b"]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "//evil.com"]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "https://example.com/a"]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": String(repeating: "a", count: 2049)]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "method": 1]) == "method must be a string.")

        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "error": 1]) == "error must be a string.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "error": "Unknown"]) != nil)
        for key in ["status", "body", "contentType", "headers"] {
            #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "error": "Failed", key: key == "status" ? 200 : key == "headers" ? [:] : "x"])
                    == "error cannot be combined with status, body, contentType or headers.")
        }

        // status and body rules.
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": "200"]) == "status must be a whole number.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 200.5]) == "status must be a whole number.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 199]) == "status must be at least 200.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 600]) == "status must be at most 599.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 204, "body": ""]) == nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 204, "body": "x"]) == "HTTP 204 responses cannot have a body.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 304, "body": "x"]) == "HTTP 304 responses cannot have a body.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "body": 123]) == "body must be a string.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "body": String(repeating: "a", count: MCPMock.maxBodyBytes)]) == nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "body": String(repeating: "a", count: MCPMock.maxBodyBytes + 1)]) != nil)

        // contentType rules.
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "contentType": 1]) == "contentType must be a string.")
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "contentType": "  "]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "contentType": "text/plain\r\nX-Inject: 1"]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "contentType": "text/plain\0"]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "contentType": String(repeating: "a", count: 257)]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "contentType": "text/plain", "headers": ["content-type": "application/json"]])
                == "Give either contentType or a Content-Type header, not both.")

        // headers validation.
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Num": 42]]) == MCPMock.headersTypeError)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Bad Name": "1"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": [":status": "200"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["": "1"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": [String(repeating: "a", count: 129): "1"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Foo": "1", "x-foo": "2"]]) != nil)
        for hop in [
            "Connection", "Keep-Alive", "Proxy-Authenticate", "Proxy-Authorization",
            "Proxy-Connection", "TE", "Trailer", "Transfer-Encoding", "Upgrade",
            "Content-Length", "Host",
        ] {
            #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": [hop: "val"]]) != nil)
        }
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-OK": "a\tb"]]) == nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Bad": "a\rb"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Bad": "a\nb"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Bad": "a\0b"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Bad": "a\u{0007}b"]]) != nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": ["X-Big": String(repeating: "a", count: 2049)]]) != nil)

        var seventeen: [String: String] = [:]
        for i in 1...17 { seventeen["X-H\(i)"] = "v" }
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": seventeen]) != nil)

        // Location header syntax checks.
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 302, "headers": ["Location": "/next?ok=1"]]) == nil)
        #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 302, "headers": ["Location": "http://localhost:3000/next"]]) == nil)
        for badLocation in ["", "//evil.com/x", "/\\evil.com", "https://evil.com/x", "javascript:alert(1)", "/bad path", "/bad\tpath"] {
            #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "status": 302, "headers": ["location": badLocation]]) != nil, "Expected rejection for \(badLocation)")
        }
    }

    @Test func storeEnforcesSameOriginRedirectsBudgetsAndReplacement() throws {
        var store = MCPMockStore()
        let tab = "http://localhost:3000/dashboard"

        // Non-loopback tab URL refused.
        if case .success = store.set(arguments: ["url": "/api", "body": "{}"], tabURL: "https://example.com") {
            Issue.record("Expected non-loopback tab to be refused")
        }

        // Cross-origin rule URL refused.
        if case .success = store.set(arguments: ["url": "http://127.0.0.1:3000/api", "body": "{}"], tabURL: tab) {
            Issue.record("Expected cross-origin loopback rule URL to be refused")
        }

        // Cross-origin Location redirect refused against tabOrigin.
        if case .success = store.set(arguments: ["url": "/redir", "status": 302, "headers": ["Location": "http://127.0.0.1:3000/other"]], tabURL: tab) {
            Issue.record("Expected cross-origin loopback Location header to be refused")
        }
        if case .success = store.set(arguments: ["url": "/redir", "status": 302, "headers": ["Location": "http://localhost:3001/other"]], tabURL: tab) {
            Issue.record("Expected cross-port Location header to be refused")
        }
        _ = try store.set(arguments: ["url": "/redir", "status": 302, "headers": ["Location": "http://localhost:3000/done"]], tabURL: tab).get()
        store.clearAll()

        // Rule count limit (32) + replacing existing key works at 32.
        for i in 1...MCPMock.maxRulesPerTab {
            _ = try store.set(arguments: ["url": "/r/\(i)", "body": "{}"], tabURL: tab).get()
        }
        #expect(store.rules.count == 32)
        if case .success = store.set(arguments: ["url": "/r/33", "body": "{}"], tabURL: tab) {
            Issue.record("Expected 33rd rule to fail")
        }
        let updated = try store.set(arguments: ["url": "/r/1", "body": "{\"v\":2}"], tabURL: tab).get()
        #expect(updated["status"] as? String == "updated")
        #expect(store.rules.count == 32)
        store.clearAll()

        // Total body byte budget (262,144) deducts replaced rule's old bytes before checking.
        let chunk = String(repeating: "a", count: 65_536)
        for i in 1...4 {
            _ = try store.set(arguments: ["url": "/b/\(i)", "body": chunk], tabURL: tab).get()
        }
        #expect(store.totalBodyBytes == 262_144)
        if case .success = store.set(arguments: ["url": "/b/5", "body": "x"], tabURL: tab) {
            Issue.record("Expected total body budget overflow to fail")
        }
        // Replacing /b/1 with 65,536 bytes succeeds because its old 65,536 bytes are deducted first.
        _ = try store.set(arguments: ["url": "/b/1", "body": chunk], tabURL: tab).get()
        #expect(store.totalBodyBytes == 262_144)
    }

    @Test func storePrecedenceGlobCdpParamsClearAndNavigation() throws {
        var store = MCPMockStore()
        let tab = "http://localhost:3000/app"
        #expect(store.cdpEnableParams() == nil)
        #expect(!store.shouldClearOnNavigation(to: "https://example.com"))

        // Install rules exercising all precedence tiers:
        // 1. Exact pattern beats wildcard (even with method).
        // 2. Specific method beats nil method.
        // 3. More literal chars beats fewer literal chars.
        // 4. Newest rule beats older rule on tie.
        _ = try store.set(arguments: ["url": "/api/*", "body": "broad"], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/api/*/detail", "body": "more-literals"], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/api/*", "method": "GET", "body": "get-broad"], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/api/items/*", "body": "items-wildcard"], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/api/items/1", "body": "exact"], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/fail", "error": "ConnectionRefused"], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/empty", "status": 204], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/empty-body-200", "status": 200, "body": "", "contentType": "text/plain"], tabURL: tab).get()

        // cdpEnableParams deduplicates patterns (/api/* appears once for nil and GET).
        let enable = try #require(store.cdpEnableParams())
        let patterns = try #require(enable["patterns"] as? [[String: String]])
        #expect(patterns.count == 7)
        #expect(patterns.allSatisfy { $0["requestStage"] == "Request" })

        // Precedence checks.
        if case .fulfill(let params) = store.resolution(forURL: "http://localhost:3000/api/items/1", method: "get") {
            #expect(params["responseCode"] as? Int == 200)
            #expect(params["body"] as? String == Data("exact".utf8).base64EncodedString())
            let headers = try #require(params["responseHeaders"] as? [[String: String]])
            #expect(headers == [["name": "Content-Type", "value": "application/json; charset=utf-8"]])
        } else {
            Issue.record("Expected exact rule to win")
        }

        // Specific method GET on /api/* beats nil method /api/*/detail.
        if case .fulfill(let params) = store.resolution(forURL: "http://localhost:3000/api/users/detail", method: "GET") {
            #expect(params["body"] as? String == Data("get-broad".utf8).base64EncodedString())
        } else {
            Issue.record("Expected specific method GET to beat nil method with more literals")
        }

        // For POST (no specific method rule), /api/*/detail has more literals than /api/*.
        if case .fulfill(let params) = store.resolution(forURL: "http://localhost:3000/api/users/detail", method: "POST") {
            #expect(params["body"] as? String == Data("more-literals".utf8).base64EncodedString())
        } else {
            Issue.record("Expected more literal chars to win for POST")
        }

        // Equal exactness, method, and literal count -> newest rule wins.
        _ = try store.set(arguments: ["url": "/tie/*/end", "body": "first-tie"], tabURL: tab).get()
        _ = try store.set(arguments: ["url": "/tie/mid/*", "body": "second-tie"], tabURL: tab).get()
        if case .fulfill(let params) = store.resolution(forURL: "http://localhost:3000/tie/mid/end", method: "GET") {
            #expect(params["body"] as? String == Data("second-tie".utf8).base64EncodedString())
        } else {
            Issue.record("Expected newest rule to win tie")
        }

        // Fail resolution.
        if case .fail(let params) = store.resolution(forURL: "http://localhost:3000/fail", method: "GET") {
            #expect(params["errorReason"] as? String == "ConnectionRefused")
        } else {
            Issue.record("Expected fail resolution")
        }

        // 204 and empty 200 omit body in CDP params.
        if case .fulfill(let params) = store.resolution(forURL: "http://localhost:3000/empty", method: "GET") {
            #expect(params["responseCode"] as? Int == 204)
            #expect(params["body"] == nil)
            #expect(params["responseHeaders"] == nil)
        } else {
            Issue.record("Expected 204 fulfill")
        }
        if case .fulfill(let params) = store.resolution(forURL: "http://localhost:3000/empty-body-200", method: "GET") {
            #expect(params["body"] == nil)
            let headers = try #require(params["responseHeaders"] as? [[String: String]])
            #expect(headers == [["name": "Content-Type", "value": "text/plain"]])
        } else {
            Issue.record("Expected 200 empty body fulfill")
        }

        // Cross-origin and unmatched requests continueRequest.
        if case .continueRequest = store.resolution(forURL: "http://127.0.0.1:3000/api/items/1", method: "GET") {} else {
            Issue.record("Expected cross-origin request to continue")
        }
        if case .continueRequest = store.resolution(forURL: "http://localhost:3000/unmatched", method: "GET") {} else {
            Issue.record("Expected unmatched request to continue")
        }

        // listPayload omits large inline bodies and reports counts/bytes.
        let list = store.listPayload()
        #expect(list["origin"] as? String == "http://localhost:3000")
        #expect(list["count"] as? Int == store.rules.count)
        #expect((list["rules"] as? [[String: Any]])?.count == store.rules.count)

        // shouldClearOnNavigation is false same-origin, true cross-origin.
        #expect(!store.shouldClearOnNavigation(to: "http://localhost:3000/other?x=1"))
        #expect(store.shouldClearOnNavigation(to: "http://127.0.0.1:3000/app"))
        #expect(store.shouldClearOnNavigation(to: "https://example.com"))

        // clear with (url, method) removes only matching method, then clear with url removes remaining.
        let clearedGet = try store.clear(arguments: ["url": "/api/*", "method": "GET"], tabURL: tab).get()
        #expect(clearedGet["removed"] as? Int == 1)
        let clearedWild = try store.clear(arguments: ["url": "/api/*"], tabURL: tab).get()
        #expect(clearedWild["removed"] as? Int == 1)

        // clear without url clears everything and resets origin.
        let clearedAll = try store.clear(arguments: [:], tabURL: tab).get()
        #expect(clearedAll["remaining"] as? Int == 0)
        #expect(store.origin == nil && store.rules.isEmpty && store.cdpEnableParams() == nil)
        #expect(!store.shouldClearOnNavigation(to: "https://example.com"))
    }

    @Test func globMatchHandlesIterativeWildcardsAndLiteralQuestionMarks() {
        #expect(MCPMock.globMatch(pattern: "http://localhost:3000/*", text: "http://localhost:3000/"))
        #expect(MCPMock.globMatch(pattern: "http://localhost:3000/*", text: "http://localhost:3000/a/b?x=1"))
        #expect(MCPMock.globMatch(pattern: "http://localhost:3000/a**b", text: "http://localhost:3000/ab"))
        #expect(MCPMock.globMatch(pattern: "http://localhost:3000/items?id=1", text: "http://localhost:3000/items?id=1"))
        #expect(!MCPMock.globMatch(pattern: "http://localhost:3000/items?id=1", text: "http://localhost:3000/itemsXid=1"))
        // Pathological backtracking case stays O(N*M) and finishes instantaneously.
        let manyStars = String(repeating: "a*", count: 40) + "b"
        let manyAs = String(repeating: "a", count: 80)
        #expect(!MCPMock.globMatch(pattern: manyStars, text: manyAs))
        #expect(MCPMock.globMatch(pattern: manyStars, text: manyAs + "b"))
    }

    @Test func multiOwnerRuleIsolationAndClearOwnerID() throws {
        var store = MCPMockStore()
        let tab = "http://localhost:3000/app"
        let ownerA = UUID()
        let ownerB = UUID()

        _ = try store.set(arguments: ["url": "/a/1", "body": "a1"], tabURL: tab, ownerID: ownerA).get()
        _ = try store.set(arguments: ["url": "/a/2", "body": "a2"], tabURL: tab, ownerID: ownerA).get()
        _ = try store.set(arguments: ["url": "/b/1", "body": "b1"], tabURL: tab, ownerID: ownerB).get()
        _ = try store.set(arguments: ["url": "/unowned", "body": "none"], tabURL: tab).get()
        // Updating an existing (pattern, method) rule reassigns ownership to the new caller.
        _ = try store.set(arguments: ["url": "/shared", "method": "GET", "body": "from-a"], tabURL: tab, ownerID: ownerA).get()
        _ = try store.set(arguments: ["url": "/shared", "method": "GET", "body": "from-b"], tabURL: tab, ownerID: ownerB).get()

        #expect(store.rules.count == 5)
        let shared = try #require(store.rules.first { $0.pattern.hasSuffix("/shared") })
        #expect(shared.ownerID == ownerB)

        // Clearing ownerA removes only ownerA's two rules and preserves origin + remaining rules.
        let removedA = store.clear(ownerID: ownerA)
        #expect(removedA == 2)
        #expect(store.origin?.originString == "http://localhost:3000")
        #expect(store.rules.count == 3)
        #expect(store.rules.allSatisfy { $0.ownerID != ownerA })
        #expect(store.clear(ownerID: ownerA) == 0)

        // Clearing ownerB removes /b/1 and /shared, leaving only the unowned rule.
        let removedB = store.clear(ownerID: ownerB)
        #expect(removedB == 2)
        #expect(store.rules.count == 1)
        #expect(store.rules.first?.ownerID == nil)
        #expect(store.origin != nil)

        // Replacing the unowned rule with ownerA then clearing ownerA empties the store and clears origin.
        _ = try store.set(arguments: ["url": "/unowned", "body": "adopted"], tabURL: tab, ownerID: ownerA).get()
        #expect(store.clear(ownerID: ownerA) == 1)
        #expect(store.rules.isEmpty)
        #expect(store.origin == nil)
    }

    @Test func listPayloadBoundsHeaderValuesUTF8SafelyAndPassesContentLimit() throws {
        let tab = "http://localhost:3000/app"
        var store = MCPMockStore()

        // Exact 128-byte value stays untruncated; multi-byte >128B values truncate at valid UTF-8 boundaries.
        let exact128 = String(repeating: "x", count: MCPMock.maxListHeaderValueBytes)
        let emojiOver = String(repeating: "😀", count: 40) // 160 UTF-8 bytes
        let cjkOver = String(repeating: "中", count: 50)   // 150 UTF-8 bytes
        _ = try store.set(
            arguments: ["url": "/utf8-ok", "headers": ["X-Exact": exact128]],
            tabURL: tab
        ).get()
        _ = try store.set(
            arguments: ["url": "/utf8-cut", "headers": ["X-Emoji": emojiOver, "X-CJK": cjkOver]],
            tabURL: tab
        ).get()

        let utf8List = store.listPayload()
        let utf8Rules = try #require(utf8List["rules"] as? [[String: Any]])
        #expect(utf8Rules.count == 2)
        #expect(utf8Rules[0]["headersTruncated"] == nil)
        #expect((utf8Rules[0]["headers"] as? [String: String])?["X-Exact"] == exact128)
        #expect(utf8Rules[1]["headersTruncated"] as? Bool == true)
        let cutHeaders = try #require(utf8Rules[1]["headers"] as? [String: String])
        for key in ["X-Emoji", "X-CJK"] {
            let val = try #require(cutHeaders[key])
            #expect(val.hasSuffix("…"))
            #expect(val.utf8.count <= MCPMock.maxListHeaderValueBytes)
        }

        // Worst-case 32 rules x 2048-byte URLs x 16 headers of 2048 bytes each stays well under 200,000 bytes.
        var worstStore = MCPMockStore()
        var bigHeaders: [String: String] = [:]
        for h in 1...MCPMock.maxHeaderCount {
            bigHeaders["X-Header-\(h)"] = String(repeating: "v", count: MCPMock.maxHeaderValueBytes)
        }
        for i in 0..<MCPMock.maxRulesPerTab {
            let prefix = String(format: "/%02d-", i)
            let url = prefix + String(repeating: "u", count: MCPMock.maxURLPatternBytes - prefix.utf8.count)
            #expect(url.utf8.count == MCPMock.maxURLPatternBytes)
            _ = try worstStore.set(
                arguments: ["url": url, "method": "DELETE", "status": 200, "headers": bigHeaders, "body": "{}"],
                tabURL: tab
            ).get()
        }
        let worstList = worstStore.listPayload()
        #expect(worstList["count"] as? Int == MCPMock.maxRulesPerTab)
        let worstRules = try #require(worstList["rules"] as? [[String: Any]])
        #expect(worstRules.count == MCPMock.maxRulesPerTab)
        #expect(worstList["truncated"] == nil)
        #expect(worstRules.allSatisfy { $0["headersTruncated"] as? Bool == true })
        let worstData = try JSONSerialization.data(withJSONObject: worstList, options: [.withoutEscapingSlashes])
        let worstJSON = String(decoding: worstData, as: UTF8.self)
        #expect(worstData.count <= MCPMock.maxListPayloadBytes)
        #expect(worstData.count < 200_000)
        let mcpContent = MCPProtocol.content(worstJSON)
        #expect(mcpContent["isError"] as? Bool == false)

        // Pathological max-length header names (128 B x 16) exceed maxListPayloadBytes and set truncated=true.
        var overflowStore = MCPMockStore()
        var maxNameHeaders: [String: String] = [:]
        for h in 1...MCPMock.maxHeaderCount {
            let tag = "X-\(h)-"
            let name = tag + String(repeating: "h", count: MCPMock.maxHeaderNameBytes - tag.utf8.count)
            maxNameHeaders[name] = String(repeating: "\"", count: MCPMock.maxHeaderValueBytes)
        }
        for i in 0..<MCPMock.maxRulesPerTab {
            let prefix = String(format: "/%02d-", i)
            let url = prefix + String(repeating: "p", count: MCPMock.maxURLPatternBytes - prefix.utf8.count)
            _ = try overflowStore.set(arguments: ["url": url, "headers": maxNameHeaders], tabURL: tab).get()
        }
        let overflowList = overflowStore.listPayload()
        #expect(overflowList["count"] as? Int == MCPMock.maxRulesPerTab)
        #expect(overflowList["truncated"] as? Bool == true)
        let overflowRules = try #require(overflowList["rules"] as? [[String: Any]])
        #expect(overflowRules.count < MCPMock.maxRulesPerTab)
        let overflowData = try JSONSerialization.data(withJSONObject: overflowList, options: [.withoutEscapingSlashes])
        #expect(overflowData.count <= MCPMock.maxListPayloadBytes)
        #expect(MCPProtocol.content(String(decoding: overflowData, as: UTF8.self))["isError"] as? Bool == false)
    }

    @Test func blockedHeadersRejectAllRFC9110HopByHopAndFramingHeaders() {
        let expected: Set<String> = [
            "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
            "proxy-connection", "te", "trailer", "transfer-encoding", "upgrade",
            "content-length", "host",
        ]
        #expect(MCPMock.blockedHeaderNames == expected)

        let variants = [
            "TE", "te", "Te",
            "Trailer", "TRAILER",
            "Upgrade", "upgrade",
            "Proxy-Authenticate", "proxy-authenticate",
            "Proxy-Authorization", "PROXY-AUTHORIZATION",
            "Proxy-Connection", "proxy-connection",
            "Connection", "cOnNeCtIoN",
            "Keep-Alive", "keep-alive",
            "Transfer-Encoding", "transfer-encoding",
            "Content-Length", "content-length",
            "Host", "hOsT",
        ]
        for header in variants {
            let issue = MCPMock.problem(arguments: ["action": "set", "url": "/a", "headers": [header: "value"]])
            #expect(issue == "Header \"\(header)\" cannot be set in a mock.", "Expected rejection for \(header)")
        }
    }

    @Test func interruptedFirstEnableDispatchesDisableAndContinuesRequests() throws {
        let tab = "http://localhost:3000/app"
        var lifecycle = MCPMockLifecycle()
        var next = lifecycle.store
        _ = try next.set(arguments: ["url": "/api/live", "body": "{\"ok\":true}"], tabURL: tab).get()

        // 1. Mid-flight failure (timeout / cancellation / dialog) on first Fetch.enable emits .disable.
        let attempt1 = lifecycle.beginEnable()
        #expect(lifecycle.fetchMayBeEnabled && !lifecycle.fetchEnabled)
        let failEffect = lifecycle.failEnable(attempt1, attached: true, browserClosed: false, allowsScripts: true)
        if case .disable = failEffect {} else { Issue.record("Expected .disable after failed first Fetch.enable") }
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled && lifecycle.store.rules.isEmpty)
        if case .continueRequest = lifecycle.resolution(forURL: "http://localhost:3000/api/live", method: "GET", allowsScripts: true) {} else {
            Issue.record("Expected Fetch.requestPaused to continue after interrupted first enable")
        }

        // Browser closed during failed first enable emits .none while still resetting flags.
        let closedAttempt = lifecycle.beginEnable()
        let closedEffect = lifecycle.failEnable(closedAttempt, attached: true, browserClosed: true, allowsScripts: true)
        if case .none = closedEffect {} else { Issue.record("Expected .none when browser is closed") }
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled)

        // 2. Late completion after detach (attached == false) emits .disable and does not commit rules.
        let attempt2 = lifecycle.beginEnable()
        let detachedResult = lifecycle.finishEnable(attempt2, nextStore: next, attached: false, allowsScripts: true)
        #expect(!detachedResult.committed)
        if case .disable = detachedResult.effect {} else { Issue.record("Expected .disable when detached mid-enable") }
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled && lifecycle.store.rules.isEmpty)

        // 3. Late completion after allowsScripts == false emits .disable and does not commit rules.
        let attempt3 = lifecycle.beginEnable()
        let disabledScriptsResult = lifecycle.finishEnable(attempt3, nextStore: next, attached: true, allowsScripts: false)
        #expect(!disabledScriptsResult.committed)
        if case .disable = disabledScriptsResult.effect {} else { Issue.record("Expected .disable when scripts disabled mid-enable") }
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled && lifecycle.store.rules.isEmpty)

        // 4. Concurrent clearAll() during in-flight first enable emits .disable once; late finish reports committed == false with .none.
        let attempt4 = lifecycle.beginEnable()
        let clearedEffect = lifecycle.clearAll(browserClosed: false)
        if case .disable = clearedEffect {} else { Issue.record("Expected clearAll to emit .disable while fetchMayBeEnabled") }
        let postClearFinish = lifecycle.finishEnable(attempt4, nextStore: next, attached: true, allowsScripts: true)
        #expect(!postClearFinish.committed)
        if case .none = postClearFinish.effect {} else { Issue.record("Expected .none after concurrent clearAll already disabled") }
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled && lifecycle.store.rules.isEmpty)

        // 5. Concurrent browserClosed during in-flight first enable reports committed == false with .none.
        let attemptClosed = lifecycle.beginEnable()
        let closedFinish = lifecycle.finishEnable(attemptClosed, nextStore: next, attached: true, browserClosed: true, allowsScripts: true)
        #expect(!closedFinish.committed)
        if case .none = closedFinish.effect {} else { Issue.record("Expected .none when browser closed") }
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled && lifecycle.store.rules.isEmpty)

        // 6. Valid first enable commits store, sets fetchEnabled, and resolves matching requests (respecting allowsScripts & nil URL).
        let attempt5 = lifecycle.beginEnable()
        let okResult = lifecycle.finishEnable(attempt5, nextStore: next, attached: true, allowsScripts: true)
        #expect(okResult.committed)
        if case .none = okResult.effect {} else { Issue.record("Expected .none on successful enable") }
        #expect(lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled && lifecycle.store.rules.count == 1)
        if case .fulfill = lifecycle.resolution(forURL: "http://localhost:3000/api/live", method: "GET", allowsScripts: true) {} else {
            Issue.record("Expected .fulfill once enabled")
        }
        if case .continueRequest = lifecycle.resolution(forURL: "http://localhost:3000/api/live", method: "GET", allowsScripts: false) {} else {
            Issue.record("Expected .continueRequest when scripts disabled")
        }
        if case .continueRequest = lifecycle.resolution(forURL: nil, method: "GET", allowsScripts: true) {} else {
            Issue.record("Expected .continueRequest when request URL is nil")
        }
    }

    @Test func interruptedUpdateEnableRestoresPreviousOrDisables() throws {
        let tab = "http://localhost:3000/app"
        let ownerA = UUID()
        let ownerB = UUID()
        var lifecycle = MCPMockLifecycle()

        var store1 = lifecycle.store
        _ = try store1.set(arguments: ["url": "/first", "body": "1"], tabURL: tab, ownerID: ownerA).get()
        let a1 = lifecycle.beginEnable()
        _ = lifecycle.finishEnable(a1, nextStore: store1, attached: true, allowsScripts: true)
        #expect(lifecycle.fetchEnabled)

        // Interrupting an update restores previousParams; a failed restore clears rules and emits .disable.
        let a2 = lifecycle.beginEnable()
        let restoreEffect = lifecycle.failEnable(a2, attached: true, browserClosed: false, allowsScripts: true)
        if case .restoreEnable(let params) = restoreEffect {
            let patterns = try #require(params["patterns"] as? [[String: String]])
            #expect(patterns.map { $0["urlPattern"] } == ["http://localhost:3000/first"])
        } else {
            Issue.record("Expected .restoreEnable with previous pattern")
        }
        #expect(lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled && lifecycle.store.rules.count == 1)

        // Stale dispatchID error is ignored; matching dispatchID error clears all and disables Fetch.
        let staleRestore = lifecycle.failRestoreEnable(dispatchID: lifecycle.dispatchID &- 1)
        if case .none = staleRestore {} else { Issue.record("Expected stale failRestoreEnable to be ignored") }
        #expect(lifecycle.store.rules.count == 1)

        let restoreFailed = lifecycle.failRestoreEnable(dispatchID: lifecycle.dispatchID, browserClosed: false)
        if case .disable = restoreFailed {} else { Issue.record("Expected .disable when restore Fetch.enable fails") }
        #expect(!lifecycle.fetchEnabled && lifecycle.store.rules.isEmpty)
        if case .continueRequest = lifecycle.resolution(forURL: "http://localhost:3000/first", method: "GET", allowsScripts: true) {} else {
            Issue.record("Expected .continueRequest after failed restore cleared rules")
        }

        // Concurrent clearOwner during an update keeps remaining owner's rules and prevents update from disabling them.
        var multi = lifecycle.store
        _ = try multi.set(arguments: ["url": "/first", "body": "1"], tabURL: tab, ownerID: ownerA).get()
        _ = try multi.set(arguments: ["url": "/keep", "body": "2"], tabURL: tab, ownerID: ownerB).get()
        let a3 = lifecycle.beginEnable()
        _ = lifecycle.finishEnable(a3, nextStore: multi, attached: true, allowsScripts: true)

        let a4 = lifecycle.beginEnable()
        let noOpOwner = lifecycle.clearOwner(UUID(), attached: true, browserClosed: false, allowsScripts: true)
        if case .none = noOpOwner {} else { Issue.record("Expected .none for unknown owner") }
        let ownerCleared = lifecycle.clearOwner(ownerA, attached: true, browserClosed: false, allowsScripts: true)
        if case .restoreEnable(let keptParams) = ownerCleared {
            let patterns = try #require(keptParams["patterns"] as? [[String: String]])
            #expect(patterns.map { $0["urlPattern"] } == ["http://localhost:3000/keep"])
        } else {
            Issue.record("Expected .restoreEnable for remaining ownerB rule")
        }
        let postOwnerFail = lifecycle.failEnable(a4, attached: true, browserClosed: false, allowsScripts: true)
        if case .none = postOwnerFail {} else { Issue.record("Expected .none so remaining owner's Fetch.enable stays active") }
        #expect(lifecycle.fetchEnabled && lifecycle.store.rules.count == 1)

        // Interruption when attached == false and rules exist clears all and emits .disable.
        let a5 = lifecycle.beginEnable()
        let detachedUpdate = lifecycle.failEnable(a5, attached: false, browserClosed: false, allowsScripts: true)
        if case .disable = detachedUpdate {} else { Issue.record("Expected .disable when detached during update") }
        #expect(!lifecycle.fetchEnabled && lifecycle.store.rules.isEmpty)

        // clearOwner when attached == false while rules remain falls back to clearAll -> .disable.
        var multi2 = lifecycle.store
        _ = try multi2.set(arguments: ["url": "/first", "body": "1"], tabURL: tab, ownerID: ownerA).get()
        _ = try multi2.set(arguments: ["url": "/keep", "body": "2"], tabURL: tab, ownerID: ownerB).get()
        let a6 = lifecycle.beginEnable()
        let r6 = lifecycle.finishEnable(a6, nextStore: multi2, attached: true, allowsScripts: true)
        #expect(r6.committed)
        // Client A tries adding /a while Client B disconnects mid-enable: finishEnable must report committed == false even though effect is .none.
        var staleWithA = lifecycle.store
        _ = try staleWithA.set(arguments: ["url": "/a", "body": "a"], tabURL: tab, ownerID: ownerA).get()
        let a7 = lifecycle.beginEnable()
        _ = lifecycle.clearOwner(ownerA, attached: true, browserClosed: false, allowsScripts: true)
        let staleFinish = lifecycle.finishEnable(a7, nextStore: staleWithA, attached: true, allowsScripts: true)
        #expect(!staleFinish.committed)
        if case .none = staleFinish.effect {} else { Issue.record("Expected .none when remaining ownerB rule already refreshed Fetch.enable") }
        #expect(lifecycle.store.rules.map(\.pattern) == ["http://localhost:3000/keep"])

        let detachedOwnerClear = lifecycle.clearOwner(ownerB, attached: false, browserClosed: false, allowsScripts: true)
        if case .disable = detachedOwnerClear {} else { Issue.record("Expected .disable when clearing owner while detached") }
        #expect(lifecycle.store.rules.isEmpty)
    }

    @Test func interruptedDisableForcesCleanup() throws {
        let tab = "http://localhost:3000/app"
        var lifecycle = MCPMockLifecycle()
        let emptyDisable = lifecycle.beginDisable(nextStore: MCPMockStore())
        #expect(!emptyDisable)

        var store1 = lifecycle.store
        _ = try store1.set(arguments: ["url": "/api/item", "body": "1"], tabURL: tab).get()
        let a1 = lifecycle.beginEnable()
        _ = lifecycle.finishEnable(a1, nextStore: store1, attached: true, allowsScripts: true)

        // Normal disable completes cleanly.
        let normalDisable = lifecycle.beginDisable(nextStore: MCPMockStore())
        #expect(normalDisable)
        #expect(!lifecycle.fetchEnabled && lifecycle.fetchMayBeEnabled)
        lifecycle.finishDisable()
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled)

        // Failed disable forces direct .disable cleanup and resets flags.
        let a2 = lifecycle.beginEnable()
        _ = lifecycle.finishEnable(a2, nextStore: store1, attached: true, allowsScripts: true)
        let pendingDisable = lifecycle.beginDisable(nextStore: MCPMockStore())
        #expect(pendingDisable)
        let forced = lifecycle.failDisable(browserClosed: false)
        if case .disable = forced {} else { Issue.record("Expected .disable when Fetch.disable fails") }
        #expect(!lifecycle.fetchEnabled && !lifecycle.fetchMayBeEnabled)
    }

    @Test func rejectedSetOnOriginSwitchPreservesExistingOriginAndRules() throws {
        var store = MCPMockStore()
        let originA = "http://localhost:3000"
        let originB = "http://127.0.0.1:4000"

        _ = try store.set(arguments: ["url": "/api/items", "body": "{\"a\":1}"], tabURL: originA + "/app").get()
        let savedOrigin = store.origin
        let savedRules = store.rules

        // Cross-origin rule URL on origin switch must fail without wiping originA's rules.
        if case .success = store.set(arguments: ["url": originA + "/api/other", "body": "{}"], tabURL: originB + "/app") {
            Issue.record("Expected cross-origin url on origin switch to fail")
        }
        #expect(store.origin == savedOrigin)
        #expect(store.rules == savedRules)

        // Cross-origin Location header on origin switch must fail without wiping originA's rules.
        if case .success = store.set(
            arguments: ["url": "/redir", "status": 302, "headers": ["Location": originA + "/next"]],
            tabURL: originB + "/app"
        ) {
            Issue.record("Expected cross-origin Location on origin switch to fail")
        }
        #expect(store.origin == savedOrigin)
        #expect(store.rules == savedRules)
    }

    @Test func validSetOnOriginSwitchReplacesFullRuleCountAndBodyBudgetStores() throws {
        let originA = "http://localhost:3000"
        let originB = "http://127.0.0.1:4000"

        // Previous origin at max rule count (32).
        var countStore = MCPMockStore()
        for i in 1...MCPMock.maxRulesPerTab {
            _ = try countStore.set(arguments: ["url": "/r/\(i)", "body": "{}"], tabURL: originA).get()
        }
        #expect(countStore.rules.count == MCPMock.maxRulesPerTab)
        let countSwitch = try countStore.set(arguments: ["url": "/fresh", "body": "{\"ok\":true}"], tabURL: originB).get()
        #expect(countSwitch["status"] as? String == "set")
        #expect(countSwitch["origin"] as? String == originB)
        #expect(countSwitch["ruleCount"] as? Int == 1)
        #expect(countStore.origin?.originString == originB)
        #expect(countStore.rules.count == 1)
        #expect(countStore.rules.first?.pattern == originB + "/fresh")

        // Previous origin at max total body bytes (262,144).
        var bytesStore = MCPMockStore()
        let chunk = String(repeating: "a", count: MCPMock.maxBodyBytes)
        for i in 1...4 {
            _ = try bytesStore.set(arguments: ["url": "/b/\(i)", "body": chunk], tabURL: originA).get()
        }
        #expect(bytesStore.totalBodyBytes == MCPMock.maxTotalBodyBytesPerTab)
        let bytesSwitch = try bytesStore.set(arguments: ["url": "/fresh", "body": chunk], tabURL: originB).get()
        #expect(bytesSwitch["status"] as? String == "set")
        #expect(bytesSwitch["origin"] as? String == originB)
        #expect(bytesSwitch["totalBodyBytes"] as? Int == MCPMock.maxBodyBytes)
        #expect(bytesStore.origin?.originString == originB)
        #expect(bytesStore.rules.count == 1)
        #expect(bytesStore.totalBodyBytes == MCPMock.maxBodyBytes)
    }

    @Test func methodValidationAndNormalizationAreCaseInsensitive() throws {
        for raw in ["get", "Post", "delete"] {
            #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "method": raw]) == nil,
                    "Expected set problem == nil for method \(raw)")
            #expect(MCPMock.problem(arguments: ["action": "clear", "url": "/a", "method": raw]) == nil,
                    "Expected clear problem == nil for method \(raw)")
        }
        for invalid in ["trace", "TRACE"] {
            #expect(MCPMock.problem(arguments: ["action": "set", "url": "/a", "method": invalid]) != nil)
            #expect(MCPMock.problem(arguments: ["action": "clear", "url": "/a", "method": invalid]) != nil)
        }

        var store = MCPMockStore()
        let tab = "http://localhost:3000/app"
        let setGet = try store.set(arguments: ["url": "/items", "method": "get", "body": "1"], tabURL: tab).get()
        let setPost = try store.set(arguments: ["url": "/items", "method": "Post", "body": "2"], tabURL: tab).get()
        let setDelete = try store.set(arguments: ["url": "/items", "method": "delete", "body": "3"], tabURL: tab).get()
        #expect((setGet["rule"] as? [String: Any])?["method"] as? String == "GET")
        #expect((setPost["rule"] as? [String: Any])?["method"] as? String == "POST")
        #expect((setDelete["rule"] as? [String: Any])?["method"] as? String == "DELETE")
        #expect(store.rules.map(\.method) == ["GET", "POST", "DELETE"])

        if case .success = store.set(arguments: ["url": "/items", "method": "trace", "body": "x"], tabURL: tab) {
            Issue.record("Expected invalid lowercase method trace to be rejected")
        }
        if case .success = store.clear(arguments: ["url": "/items", "method": "trace"], tabURL: tab) {
            Issue.record("Expected invalid lowercase method trace in clear to be rejected")
        }

        let clearedPost = try store.clear(arguments: ["url": "/items", "method": "post"], tabURL: tab).get()
        #expect(clearedPost["removed"] as? Int == 1)
        #expect(store.rules.map(\.method) == ["GET", "DELETE"])

        let clearedDelete = try store.clear(arguments: ["url": "/items", "method": "DELETE"], tabURL: tab).get()
        #expect(clearedDelete["removed"] as? Int == 1)
        #expect(store.rules.map(\.method) == ["GET"])
    }

    @Test func clearOwnerIsIdempotentAcrossStopAndEndSession() throws {
        let tab = "http://localhost:3000/app"
        let ownerA = UUID()
        let ownerB = UUID()

        // Solo owner: stopFromPill clears and disables Fetch; later endSession is a no-op.
        var solo = MCPMockLifecycle()
        var soloStore = solo.store
        _ = try soloStore.set(arguments: ["url": "/api/a", "body": "a"], tabURL: tab, ownerID: ownerA).get()
        let soloAttempt = solo.beginEnable()
        #expect(solo.finishEnable(soloAttempt, nextStore: soloStore, attached: true, allowsScripts: true).committed)

        let firstSolo = solo.clearOwner(ownerA, attached: true, browserClosed: false, allowsScripts: true)
        if case .disable = firstSolo {} else { Issue.record("Expected .disable on first clearOwner") }
        #expect(!solo.fetchEnabled && !solo.fetchMayBeEnabled && solo.store.rules.isEmpty)
        let secondSolo = solo.clearOwner(ownerA, attached: true, browserClosed: false, allowsScripts: true)
        if case .none = secondSolo {} else { Issue.record("Expected .none on second clearOwner") }

        // Shared tab: stopFromPill restores ownerB's rules; later endSession leaves ownerB untouched.
        var shared = MCPMockLifecycle()
        var sharedStore = shared.store
        _ = try sharedStore.set(arguments: ["url": "/api/a", "body": "a"], tabURL: tab, ownerID: ownerA).get()
        _ = try sharedStore.set(arguments: ["url": "/api/b", "body": "b"], tabURL: tab, ownerID: ownerB).get()
        let sharedAttempt = shared.beginEnable()
        #expect(shared.finishEnable(sharedAttempt, nextStore: sharedStore, attached: true, allowsScripts: true).committed)

        let firstShared = shared.clearOwner(ownerA, attached: true, browserClosed: false, allowsScripts: true)
        if case .restoreEnable(let params) = firstShared {
            let patterns = try #require(params["patterns"] as? [[String: String]])
            #expect(patterns.map { $0["urlPattern"] } == ["http://localhost:3000/api/b"])
        } else {
            Issue.record("Expected .restoreEnable for remaining ownerB rule")
        }
        let secondShared = shared.clearOwner(ownerA, attached: true, browserClosed: false, allowsScripts: true)
        if case .none = secondShared {} else { Issue.record("Expected .none on repeated clearOwner") }
        #expect(shared.fetchEnabled && shared.store.rules.map(\.ownerID) == [ownerB])
    }
}
