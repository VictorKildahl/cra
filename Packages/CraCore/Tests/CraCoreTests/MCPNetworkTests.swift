import CraCore
import Foundation
import Testing

struct MCPNetworkTests {
    private func req(
        id: String,
        url: String = "https://api.example.com/v1/items?id=1&token=sec",
        method: String = "GET",
        type: String = "Fetch",
        headers: [String: Any] = ["Accept": "application/json"],
        hasPostData: Bool = false,
        postData: String? = nil,
        postDataEntries: [[String: Any]]? = nil,
        loaderId: String = "loader-1",
        timestamp: Double = 100.0,
        initiator: [String: Any]? = nil
    ) -> [String: Any] {
        var r: [String: Any] = ["url": url, "method": method, "headers": headers]
        if hasPostData { r["hasPostData"] = true }
        if let postData { r["postData"] = postData }
        if let postDataEntries { r["postDataEntries"] = postDataEntries }
        var p: [String: Any] = ["requestId": id, "request": r, "type": type, "loaderId": loaderId, "timestamp": timestamp]
        if let initiator { p["initiator"] = initiator }
        return p
    }

    private func resp(
        id: String,
        status: Int = 200,
        mimeType: String = "application/json",
        headers: [String: Any] = ["Content-Type": "application/json"],
        protocolName: String = "h2",
        fromDiskCache: Bool = false,
        fromServiceWorker: Bool = false,
        encodedDataLength: Int = 64,
        timing: [String: Any]? = ["receiveHeadersStart": 12.4],
        timestamp: Double = 100.015
    ) -> [String: Any] {
        var r: [String: Any] = [
            "status": status,
            "mimeType": mimeType,
            "headers": headers,
            "protocol": protocolName,
            "encodedDataLength": encodedDataLength,
        ]
        if fromDiskCache { r["fromDiskCache"] = true }
        if fromServiceWorker { r["fromServiceWorker"] = true }
        if let timing { r["timing"] = timing }
        return ["requestId": id, "response": r, "timestamp": timestamp]
    }

    @Test func listFilteringMonotonicIDsEvictionAndMissingErrors() throws {
        var log = MCPNetworkLog()
        if case .missing(let msg) = log.detailPlan(id: 1) {
            #expect(msg == "No network request with id 1. No network requests have been recorded yet.")
        } else { Issue.record("Expected missing 1") }

        for i in 1...1010 {
            let isPost = i % 2 == 0
            log.recordEvent(method: "Network.requestWillBeSent", params: req(
                id: "r-\(i)",
                url: "https://example.com/item/\(i)?token=s\(i)",
                method: isPost ? "POST" : "GET",
                type: isPost ? "Fetch" : "Document",
                timestamp: Double(i)
            ), capturing: true)
            log.recordEvent(method: "Network.responseReceived", params: resp(id: "r-\(i)", timestamp: Double(i) + 0.01), capturing: true)
            log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "r-\(i)", "encodedDataLength": 120, "timestamp": Double(i) + 0.02], capturing: true)
        }

        let fetches = log.list(writesOnly: true, resourceTypes: ["  fetch "], clear: false, note: nil)
        #expect(fetches["count"] as? Int == 500)
        #expect(fetches["dropped"] as? Int == 10)
        #expect(fetches["truncated"] as? String == "Showing the last 100.")
        let rows = try #require(fetches["requests"] as? [[String: Any]])
        #expect(rows.count == 100)
        #expect(rows.first?["id"] as? Int == 812 && rows.last?["id"] as? Int == 1010)
        #expect(rows.last?["hasMore"] as? Bool == true)
        #expect(rows.last?["state"] == nil)

        if case .missing(let evictedMsg) = log.detailPlan(id: 5) {
            #expect(evictedMsg.contains("oldest available is 11"))
        } else { Issue.record("Expected evicted 5") }
        if case .missing(let futureMsg) = log.detailPlan(id: 2000) {
            #expect(futureMsg.contains("latest recorded id is 1010"))
        } else { Issue.record("Expected missing 2000") }

        let cleared = log.list(writesOnly: false, resourceTypes: nil, clear: true, note: "snap")
        #expect(cleared["dropped"] as? Int == 10 && cleared["count"] as? Int == 1000 && cleared["note"] as? String == "snap")
        let afterClear = log.list(writesOnly: false, resourceTypes: nil, clear: false, note: nil)
        #expect(afterClear["count"] as? Int == 0 && afterClear["dropped"] == nil)
        if case .missing(let emptyMsg) = log.detailPlan(id: 1010) {
            #expect(emptyMsg.contains("the buffer is empty"))
        } else { Issue.record("Expected empty missing 1010") }

        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "next", headers: [:]), capturing: true)
        let fresh = try #require(log.list(writesOnly: false, resourceTypes: nil, clear: false, note: nil)["requests"] as? [[String: Any]])
        #expect(fresh.first?["id"] as? Int == 1011)
        #expect(fresh.first?["state"] as? String == "pending")
        #expect(fresh.first?["hasMore"] == nil)
    }

    @Test func prgRedirectsChangesHelperAndInitiatorDetails() throws {
        var log = MCPNetworkLog()
        let beforeSeq = log.nextSequence
        #expect(beforeSeq == 0 && !log.hasEvents(after: beforeSeq) && !log.hasPending(after: beforeSeq))

        let stackFrames = (0..<30).map {
            ["functionName": "fn\($0)", "url": "https://app.example.com/a.js?token=xyz", "lineNumber": $0, "columnNumber": 2] as [String: Any]
        }
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "prg-1",
            url: "https://app.example.com/submit?token=abc",
            method: "POST",
            type: "Document",
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Authorization": "Bearer secret"],
            hasPostData: true,
            postData: "name=ada&password=hunter2",
            timestamp: 10.0,
            initiator: [
                "type": "script",
                "url": "https://app.example.com/form.js?secret=1",
                "lineNumber": 4,
                "columnNumber": 1,
                "stack": ["callFrames": stackFrames, "parent": ["description": "click", "callFrames": []]],
            ]
        ), capturing: false)

        #expect(log.hasEvents(after: beforeSeq) && log.hasPending(after: beforeSeq))
        // When not capturing, changes.network omits id.
        let watchWrites = log.writes(after: beforeSeq, limit: 20, includeID: false)
        #expect(watchWrites.count == 1 && watchWrites[0]["id"] == nil && watchWrites[0]["method"] as? String == "POST")

        // 302 redirect from POST -> GET preserves initial method "POST" for writesOnly and changes.network.
        log.recordEvent(method: "Network.requestWillBeSent", params: [
            "requestId": "prg-1",
            "type": "Document",
            "request": ["url": "https://app.example.com/done?code=999&ok=1", "method": "GET"],
            "redirectResponse": ["status": 302],
        ], capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(
            id: "prg-1",
            status: 200,
            mimeType: "text/html",
            headers: ["Content-Type": "text/html"],
            fromDiskCache: true,
            fromServiceWorker: true,
            timing: nil,
            timestamp: 10.05
        ), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "prg-1", "encodedDataLength": 512, "timestamp": 10.09], capturing: true)

        #expect(!log.hasPending(after: beforeSeq))
        let captureWrites = log.writes(after: beforeSeq, limit: 20, includeID: true)
        #expect(captureWrites.count == 1 && captureWrites[0]["id"] as? Int == 1 && captureWrites[0]["method"] as? String == "POST" && captureWrites[0]["status"] as? String == "302 → 200")

        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        let detail = plan.buildPayload(allowsScripts: true, includeBody: false)
        #expect(detail["method"] as? String == "POST")
        #expect(detail["finalMethod"] as? String == "GET")
        #expect(detail["status"] as? String == "302 → 200")
        #expect(detail["url"] as? String == "https://app.example.com/done?code=…&ok=1")
        #expect(detail["fromCache"] as? Bool == true && detail["fromServiceWorker"] as? Bool == true)
        #expect(detail["encodedDataLength"] as? Int == 512)
        let timing = try #require(detail["timing"] as? [String: Any])
        #expect(timing["ttfbMs"] as? Int == 50 && timing["durationMs"] as? Int == 90)
        let redirects = try #require(detail["redirects"] as? [[String: Any]])
        #expect(redirects.count == 1 && redirects[0]["method"] as? String == "POST" && redirects[0]["finalMethod"] as? String == "GET" && redirects[0]["status"] as? Int == 302)
        let initiator = try #require(detail["initiator"] as? [String: Any])
        #expect(initiator["url"] as? String == "https://app.example.com/form.js?secret=…" && initiator["line"] as? Int == 5)
        let stack = try #require(initiator["stack"] as? [[String: Any]])
        #expect(stack.count == MCPNetworkLog.maxStackFrames && initiator["stackTruncated"] as? Bool == true)
        #expect(stack[0]["url"] as? String == "https://app.example.com/a.js?token=…")
    }

    @Test func headerAllowlistURLScrubbingAndHeaderLimits() throws {
        var log = MCPNetworkLog()
        var reqHeaders: [String: Any] = [
            "Authorization": "Bearer topsecret",
            "Cookie": "session=abc",
            "X-Custom-Secret": "shh",
            "HX-Prompt": "user typed secret",
            "Accept-Signature": "sig1",
            "Accept": "application/json",
            "HX-Trigger": "saveBtn",
            "HX-Current-URL": "https://app.example.com/u?token=sec&tab=1",
            "Referer": "https://user:pw@app.example.com/login?code=123#frag",
            "X-Request-ID": "req-123 Bearer inline.token.val",
            "Traceparent": "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01",
        ]
        for i in 0..<70 { reqHeaders["z-extra-\(i)"] = "v\(i)" }

        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.signature123"
        let respHeaders: [String: Any] = [
            "Access-Control-Allow-Credentials": "true",
            "Access-Control-Allow-Origin": "https://app.example.com",
            "Set-Cookie": "sid=secret; HttpOnly",
            "Location": "/oauth/cb?code=secretcode&page=2#frag",
            "Content-Location": "//cdn.example.com/a?token=abc",
            "Link": #"<https://api.example.com/items?page=2&token=sec>; rel="next", </items?code=xyz&limit=10>; rel="prev""#,
            "HX-Redirect": "app/next?token=secret&ok=1",
            "HX-Location": ##"{"path":"/dash?token=secret&v=1","target":"#main","headers":{"X-Secret":"abc"}}"##,
            "X-RateLimit-Remaining": "99",
            "Server-Timing": "auth;desc=\"Basic dXNlcjpwYXNz \(jwt)\"",
        ]
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "hdr-1", headers: reqHeaders), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "hdr-1", status: 302, headers: respHeaders), capturing: true)

        guard case .found(let plan) = log.detailPlan(id: 1) else { Issue.record("Expected 1"); return }
        let detail = plan.buildPayload(allowsScripts: true, includeBody: false)
        let reqH = try #require(detail["requestHeaders"] as? [String: String])
        let respH = try #require(detail["responseHeaders"] as? [String: String])

        #expect(detail["requestHeadersTruncated"] as? Bool == true)
        #expect(reqH.count <= MCPNetworkLog.maxHeadersPerSide)
        #expect(reqH["authorization"] == "…" && reqH["cookie"] == "…" && reqH["x-custom-secret"] == "…")
        #expect(reqH["hx-prompt"] == "…" && reqH["accept-signature"] == "…")
        #expect(reqH["accept"] == "application/json" && reqH["hx-trigger"] == "saveBtn")
        #expect(reqH["hx-current-url"] == "https://app.example.com/u?token=…&tab=1")
        #expect(reqH["referer"] == "https://app.example.com/login?code=…")
        #expect(reqH["x-request-id"] == "req-123 Bearer …")

        #expect(respH["access-control-allow-credentials"] == "true")
        #expect(respH["set-cookie"] == "…")
        #expect(respH["location"] == "/oauth/cb?code=…&page=2")
        #expect(respH["content-location"] == "//cdn.example.com/a?token=…")
        #expect(respH["link"] == #"<https://api.example.com/items?page=2&token=…>; rel="next", </items?code=…&limit=10>; rel="prev""#)
        #expect(respH["hx-redirect"] == "app/next?token=…&ok=1")
        #expect(respH["hx-location"]?.contains("token=…") == true && respH["hx-location"]?.contains("token=secret") == false && respH["hx-location"]?.contains("abc") == false && respH["hx-location"]?.contains(#""x-secret":"…""#) == true)
        #expect(respH["x-ratelimit-remaining"] == "99")
        #expect(respH["server-timing"]?.contains("Basic …") == true && respH["server-timing"]?.contains(jwt) == false)
    }

    @Test func bodiesNeedScriptsAllowed() {
        // A body can hold what redaction by field name misses (a card number under "number"), so with page_evaluate
        // off no body is read; headers, redirects and timing still are.
        let refusal = MCPNetworkLog.bodyRefusal(allowsScripts: false)
        #expect(refusal?.contains("Let agents run JavaScript in pages") == true)
        #expect(MCPNetworkLog.bodyRefusal(allowsScripts: true) == nil)
    }

    @Test func bodyRedactionWordSplittingAndSkipRules() throws {
        var log = MCPNetworkLog()
        // 1. JSON with preserved non-secret compound names vs redacted secrets + truncated JSON fallback + Fetch with scripts off.
        let jsonBody = #"{"statusCode":200,"errorCode":0,"primaryKey":"pk_1","state":"open","password":"p1","api_key":"k1","authCode":"ac1","hmac_sig":"hs1","nested":{"accessToken":"t1","note":"Bearer tok123 https://a.com/cb?token=s1"}}"#
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "b-json",
            method: "POST",
            type: "Fetch",
            headers: ["Content-Type": "application/json"],
            hasPostData: true,
            postData: jsonBody
        ), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "b-json", mimeType: "application/problem+json", headers: ["Content-Type": "application/problem+json"]), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "b-json"], capturing: true)

        // 2. Document form write with scripts off -> requestBodySkipped: "form_when_scripts_off", plus HTML response token scrubbing.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "b-doc",
            method: "POST",
            type: "Document",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            hasPostData: true,
            postData: "user=ada&password=secret"
        ), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "b-doc", mimeType: "text/html", headers: ["Content-Type": "text/html"]), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "b-doc"], capturing: true)

        // 3. Streaming SSE, 204, WebSocket, multipart, >1MB Content-Length, binary NUL, in-progress.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "b-sse", type: "EventSource"), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "b-sse", mimeType: "text/event-stream", headers: ["Content-Type": "text/event-stream"]), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "b-sse"], capturing: true)

        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "b-204", method: "DELETE"), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "b-204", status: 204, mimeType: "text/plain", headers: [:]), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "b-204"], capturing: true)

        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "b-multi", method: "POST", headers: ["Content-Type": "multipart/form-data; boundary=x"], hasPostData: true), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "b-multi", mimeType: "image/png", headers: ["Content-Type": "image/png"]), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "b-multi"], capturing: true)

        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "b-big", method: "POST", headers: ["Content-Type": "text/plain", "Content-Length": "2000000"], hasPostData: true), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "b-big", mimeType: "text/plain", headers: ["Content-Type": "text/plain", "Content-Length": "2000000"]), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "b-big"], capturing: true)

        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "b-pend", method: "GET"), capturing: true)

        if case .found(let p1) = log.detailPlan(id: 1) {
            let truncatedJSONResp = #"{"statusCode":200,"primaryKey":"pk","password":"unclosed_secret"#
            let d1 = p1.buildPayload(
                allowsScripts: false,
                includeBody: true,
                fetchedResponseBody: (truncatedJSONResp, false)
            )
            let reqB = try #require(d1["requestBody"] as? String)
            #expect(reqB.contains("\"statusCode\":200") && reqB.contains("\"errorCode\":0") && reqB.contains("\"primaryKey\":\"pk_1\"") && reqB.contains("\"state\":\"open\""))
            #expect(!reqB.contains("p1") && !reqB.contains("k1") && !reqB.contains("ac1") && !reqB.contains("hs1") && !reqB.contains("t1") && !reqB.contains("tok123") && !reqB.contains("s1"))
            let respB = try #require(d1["responseBody"] as? String)
            #expect(respB.contains("\"statusCode\":200") && respB.contains("\"primaryKey\":\"pk\"") && !respB.contains("unclosed_secret"))
        } else { Issue.record("Expected 1") }

        if case .found(let p2) = log.detailPlan(id: 2) {
            let html = #"<meta name="csrf-token" content="csrf123"><input type="hidden" name="authenticity_token" value="auth999"><p>ok</p>"#
            let d2 = p2.buildPayload(allowsScripts: false, includeBody: true, fetchedResponseBody: (Data(html.utf8).base64EncodedString(), true))
            #expect(d2["requestBody"] == nil && d2["requestBodySkipped"] as? String == "form_when_scripts_off")
            let respB = try #require(d2["responseBody"] as? String)
            #expect(!respB.contains("csrf123") && !respB.contains("auth999") && respB.contains("<p>ok</p>"))
            // With scripts on, form-urlencoded body is returned & redacted.
            let d2On = p2.buildPayload(allowsScripts: true, includeBody: true)
            #expect(d2On["requestBody"] as? String == "user=ada&password=…")
        } else { Issue.record("Expected 2") }

        if case .found(let p3) = log.detailPlan(id: 3) {
            let d3 = p3.buildPayload(allowsScripts: true, includeBody: true)
            #expect(d3["responseBodySkipped"] as? String == "streaming")
        } else { Issue.record("Expected 3") }

        if case .found(let p4) = log.detailPlan(id: 4) {
            let d4 = p4.buildPayload(allowsScripts: true, includeBody: true)
            #expect(d4["hasResponseBody"] as? Bool == false && d4["responseBodySkipped"] as? String == "no_body")
        } else { Issue.record("Expected 4") }

        if case .found(let p5) = log.detailPlan(id: 5) {
            let d5 = p5.buildPayload(allowsScripts: true, includeBody: true)
            #expect(d5["requestBodySkipped"] as? String == "multipart" && d5["responseBodySkipped"] as? String == "binary")
        } else { Issue.record("Expected 5") }

        if case .found(let p6) = log.detailPlan(id: 6) {
            let d6 = p6.buildPayload(allowsScripts: true, includeBody: true)
            #expect(d6["requestBodySkipped"] as? String == "too_large" && d6["responseBodySkipped"] as? String == "too_large")
        } else { Issue.record("Expected 6") }

        if case .found(let p7) = log.detailPlan(id: 7) {
            let d7 = p7.buildPayload(allowsScripts: true, includeBody: true)
            #expect(d7["responseBodySkipped"] as? String == "in_progress")
        } else { Issue.record("Expected 7") }

        // Binary base64 / NUL byte response is rejected as "binary", never raw base64.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "b-bin", hasPostData: true, postData: "hello\0world"), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "b-bin", mimeType: "text/plain"), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "b-bin"], capturing: true)
        if case .found(let p8) = log.detailPlan(id: 8) {
            let invalidUTF8B64 = Data([0xff, 0xfe, 0x00, 0x01]).base64EncodedString()
            let d8 = p8.buildPayload(allowsScripts: true, includeBody: true, fetchedResponseBody: (invalidUTF8B64, true))
            #expect(d8["requestBodySkipped"] as? String == "binary")
            #expect(d8["responseBodySkipped"] as? String == "binary")
            #expect(d8["responseBody"] == nil)
        } else { Issue.record("Expected 8") }
    }

    @Test func payloadByteLimitsNavigationFallbackAndPlainTextRedaction() throws {
        var log = MCPNetworkLog()
        // 195 KB list trim check with control chars and long URLs.
        let ctrlURL = "https://example.com/path?q=" + String(repeating: "\u{0001}", count: 300)
        for i in 1...120 {
            log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "sz-\(i)", url: ctrlURL), capturing: true)
            log.recordEvent(method: "Network.loadingFailed", params: ["requestId": "sz-\(i)", "canceled": false, "errorText": String(repeating: "E", count: 400)], capturing: true)
        }
        let listPayload = log.list(writesOnly: false, resourceTypes: nil, clear: true, note: nil)
        let listBytes = try JSONSerialization.data(withJSONObject: listPayload, options: [.sortedKeys]).count
        #expect(listBytes <= 195_000)

        // Navigation preserves matching loaderId and invalidates older loaderId.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "old-1", loaderId: "L1"), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "old-1", mimeType: "text/plain"), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "old-1"], capturing: true)
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "new-1", type: "Document", loaderId: "L2"), capturing: true)
        log.didNavigate(currentLoaderID: "L2")
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "new-1", mimeType: "text/html"), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "new-1"], capturing: true)

        if case .found(let oldPlan) = log.detailPlan(id: 121) {
            #expect(oldPlan.responseBodyPlan() == .skip(reason: "unavailable", note: "Page navigated since this request was recorded; response body is no longer available."))
            let d = oldPlan.buildPayload(allowsScripts: true, includeBody: true)
            #expect(d["responseBodySkipped"] as? String == "unavailable" && (d["note"] as? String)?.contains("navigated") == true)
        } else { Issue.record("Expected 121") }
        if case .found(let newPlan) = log.detailPlan(id: 122) {
            #expect(newPlan.responseBodyPlan() == .fetchFromCDP(fallback: nil))
        } else { Issue.record("Expected 122") }

        // text/plain key=value + NDJSON + 16KB body truncation after redaction.
        let hugePlain = "password=super_secret_password\nstatusCode=200\n" + String(repeating: "a", count: 20_000)
        let redactedPlain = MCPNetworkLog.redactBody(hugePlain, mimeType: "text/plain")
        #expect(!redactedPlain.contains("super_secret_password") && redactedPlain.contains("statusCode=200"))
        let (boundedPlain, trunc) = MCPNetworkLog.truncateJSONBytes(redactedPlain, maxBytes: MCPNetworkLog.responseBodyLimit)
        #expect(trunc && boundedPlain.utf8.count <= MCPNetworkLog.responseBodyLimit)

        // NDJSON body redaction + postDataEntries base64 + Digest/OAuth scrubbing + relative Location.
        let ndjson = #"{"password":"s1","ok":true}"# + "\n" + #"{"api_key":"k1","statusCode":200}"#
        let redactedND = MCPNetworkLog.redactBody(ndjson, mimeType: "application/x-ndjson")
        #expect(!redactedND.contains("s1") && !redactedND.contains("k1") && redactedND.contains("\"statusCode\":200"))
        #expect(MCPNetworkLog.scrubInlineCredentials("Digest tok123 OAuth tok456") == "Digest … OAuth …")
        #expect(MCPNetworkLog.redactURLHeaderValue("/path?token=sec&ok=1") == "/path?token=…&ok=1")

        let b64Post = Data(#"{"secret":"v1"}"#.utf8).base64EncodedString()
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "b64-1",
            method: "POST",
            headers: ["Content-Type": "application/json"],
            hasPostData: true,
            postDataEntries: [["bytes": b64Post]]
        ), capturing: true)
        if case .found(let b64Plan) = log.detailPlan(id: 123) {
            let d = b64Plan.buildPayload(allowsScripts: true, includeBody: true)
            #expect((d["requestBody"] as? String)?.contains("v1") == false)
        } else { Issue.record("Expected 123") }

        // Final 195 KB detail payload trim loop when headers + redirects exceed budget.
        var bigHeaders: [String: Any] = [:]
        for i in 0..<64 {
            bigHeaders[String(format: "x-ratelimit-limit-%02d", i)] = String(repeating: "v", count: 950)
        }
        // Make safe header names within allowlist via Server-Timing / Link / Content-Security-Policy etc., plus opaque headers up to 16KB/side.
        var hugeRedirectsReq = req(id: "trim-1", headers: bigHeaders)
        hugeRedirectsReq["request"] = (hugeRedirectsReq["request"] as! [String: Any]).merging(["headers": bigHeaders]) { _, v in v }
        log.recordEvent(method: "Network.requestWillBeSent", params: hugeRedirectsReq, capturing: true)
        for hop in 1...400 {
            log.recordEvent(method: "Network.requestWillBeSent", params: [
                "requestId": "trim-1",
                "type": "Document",
                "request": ["url": "https://example.com/hop/\(hop)/" + String(repeating: "a", count: 400), "method": "GET"],
                "redirectResponse": ["status": 302],
            ], capturing: true)
        }
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "trim-1", headers: bigHeaders), capturing: true)
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "trim-1"], capturing: true)
        if case .found(let trimPlan) = log.detailPlan(id: 124) {
            let trimmed = trimPlan.buildPayload(allowsScripts: true, includeBody: true, fetchedResponseBody: (String(repeating: "r", count: 16_000), false))
            let detailBytes = try JSONSerialization.data(withJSONObject: trimmed, options: [.sortedKeys]).count
            #expect(detailBytes <= MCPNetworkLog.detailPayloadByteLimit)
            #expect(trimmed["redirectsTruncated"] as? Bool == true || trimmed["responseBodyTruncated"] as? Bool == true)
        } else { Issue.record("Expected 124") }
    }

    @Test func finishedTrackingTextPlainQueryRedactionPostDataEntriesAndContainerFallback() throws {
        var log = MCPNetworkLog()

        // 1. Headers received (state == .answered) but !finished -> responseBodyPlan() skips as "in_progress".
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "prog-1", headers: [:]), capturing: true)
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "prog-1", status: 200, mimeType: "application/json", headers: ["Content-Type": "application/json"]), capturing: true)
        if case .found(let inProgressPlan) = log.detailPlan(id: 1) {
            let detail = inProgressPlan.buildPayload(allowsScripts: true, includeBody: true)
            #expect(detail["state"] as? String == "answered")
            #expect(detail["responseBodySkipped"] as? String == "in_progress")
            #expect(inProgressPlan.responseBodyPlan() == .skip(reason: "in_progress", note: nil))
        } else { Issue.record("Expected 1") }
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "prog-1"], capturing: true)
        if case .found(let finishedPlan) = log.detailPlan(id: 1) {
            #expect(finishedPlan.responseBodyPlan() == .fetchFromCDP(fallback: nil))
        } else { Issue.record("Expected 1") }

        // 2. text/plain &query=secret redaction without swallowing trailing prose, plus GraphQL/truncated JSON container redaction.
        let plainQuery = "user=ada&password=hunter2&pin=4321\nsee https://a.com/?a=1&token=tok999 for details\nstatusCode=200"
        let redactedPlainQuery = MCPNetworkLog.redactBody(plainQuery, mimeType: "text/plain")
        #expect(!redactedPlainQuery.contains("hunter2") && !redactedPlainQuery.contains("4321") && !redactedPlainQuery.contains("tok999"))
        #expect(redactedPlainQuery.contains("user=ada&password=…&pin=…") && redactedPlainQuery.contains(" for details") && redactedPlainQuery.contains("statusCode=200"))

        let gql = #"mutation { login(password: "gql_secret") { id } }"#
        let redactedGQL = MCPNetworkLog.redactBody(gql, mimeType: "application/graphql")
        #expect(!redactedGQL.contains("gql_secret"))

        let truncatedArrayJSON = #"{"statusCode":200,"tokens":["secret_a","secret_b"],"user":{"password":"p2","ok":true},"tail":"#
        let redactedContainers = MCPNetworkLog.redactBody(truncatedArrayJSON, mimeType: "application/json")
        #expect(!redactedContainers.contains("secret_a") && !redactedContainers.contains("secret_b") && !redactedContainers.contains("p2"))
        #expect(redactedContainers.contains("\"statusCode\":200"))

        // 3. Large multibyte postDataEntries (>16KB) must NOT be misclassified as "binary"; should fetchFromCDP.
        let chunk = String(repeating: "漢", count: 6_000) // 18,000 UTF-8 bytes
        let b64Chunk = Data(chunk.utf8).base64EncodedString()
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "big-entries",
            method: "POST",
            type: "Fetch",
            headers: ["Content-Type": "text/plain"],
            hasPostData: true,
            postDataEntries: [["bytes": b64Chunk]]
        ), capturing: true)
        if case .found(let bigEntriesPlan) = log.detailPlan(id: 2) {
            #expect(bigEntriesPlan.requestBodyPlan(allowsScripts: true) == .fetchFromCDP(fallback: nil))
        } else { Issue.record("Expected 2") }

        // 4. UTF-8 boundary-truncated ~16KB inline postData without Content-Length still fetches full body from CDP.
        let nearLimit = String(repeating: "a", count: MCPNetworkLog.requestBodyLimit - 2)
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "near-limit",
            method: "POST",
            type: "Fetch",
            headers: ["Content-Type": "text/plain"],
            hasPostData: true,
            postData: nearLimit
        ), capturing: true)
        if case .found(let nearLimitPlan) = log.detailPlan(id: 3) {
            #expect(nearLimitPlan.requestBodyPlan(allowsScripts: true) == .fetchFromCDP(fallback: nearLimit))
        } else { Issue.record("Expected 3") }

        // 5. HX-Location nested headers enforce allowlist; CSP embedded URL is scrubbed; per-side 16KB header budget & name/value caps.
        var capHeaders: [String: Any] = [
            "HX-Location": #"{"path":"/dash?token=hx_tok","headers":{"Authorization":"Bearer x","X-Custom":"leak","X-Request-Id":"req-1"}}"#,
            "Content-Security-Policy": "report-uri https://csp.example/r?token=csp_secret",
            String(repeating: "n", count: 160): "v",
            "User-Agent": String(repeating: "u", count: 1100),
        ]
        for i in 0..<25 {
            capHeaders["x-custom-\(i)"] = "secret-\(i)"
        }
        let sanitized = MCPNetworkLog.sanitizeHeaders(capHeaders)
        #expect(sanitized.truncated == true)
        #expect(sanitized.headers["content-security-policy"] == "report-uri https://csp.example/r?token=…")
        #expect(sanitized.headers["hx-location"]?.contains("hx_tok") == false)
        #expect(sanitized.headers["hx-location"]?.contains("leak") == false)
        #expect(sanitized.headers["hx-location"]?.contains("req-1") == true)
        #expect(sanitized.headers["user-agent"]?.utf8.count ?? 0 <= MCPNetworkLog.maxHeaderValueBytes)
        #expect(sanitized.headers.keys.allSatisfy { $0.utf8.count <= MCPNetworkLog.maxHeaderNameBytes })

        // 6. Per-side 16,384-byte header cap stops adding headers before exceeding 16 KB.
        let safePool = [
            "accept", "accept-encoding", "accept-language", "cache-control", "content-disposition",
            "content-encoding", "content-language", "content-security-policy", "content-type",
            "cross-origin-embedder-policy", "cross-origin-opener-policy", "cross-origin-resource-policy",
            "permissions-policy", "referrer-policy", "report-to", "server-timing",
            "strict-transport-security", "timing-allow-origin", "user-agent", "vary",
        ]
        let hugeSafeHeaders = Dictionary(uniqueKeysWithValues: safePool.map { ($0, String(repeating: "h", count: 950)) })
        let cappedSide = MCPNetworkLog.sanitizeHeaders(hugeSafeHeaders)
        #expect(cappedSide.truncated == true)
        #expect(cappedSide.headers.count < safePool.count)
        let cappedBytes = try JSONSerialization.data(withJSONObject: cappedSide.headers, options: [.sortedKeys]).count
        #expect(cappedBytes <= MCPNetworkLog.maxHeadersBytesPerSide)

        // 7. XML MIME types and XML prologs are skipped cleanly ("xml") instead of exposing XML element secrets,
        // while defense-in-depth HTML/untyped tag redaction and HX-Trigger JSON redaction continue to scrub secrets.
        for xmlMIME in ["application/xml", "text/xml", "application/soap+xml", "image/svg+xml"] {
            #expect(MCPNetworkLog.isXMLMIME(xmlMIME))
            #expect(!MCPNetworkLog.isTextMIME(xmlMIME))
        }
        var xmlLog = MCPNetworkLog()
        xmlLog.recordEvent(
            method: "Network.requestWillBeSent",
            params: req(id: "xml-1", method: "POST", type: "Fetch", headers: ["Content-Type": "application/xml"], hasPostData: true, postData: "<login><password>hunter2</password></login>"),
            capturing: true
        )
        xmlLog.recordEvent(
            method: "Network.responseReceived",
            params: resp(id: "xml-1", status: 200, mimeType: "application/xml", headers: ["Content-Type": "application/xml; charset=utf-8"]),
            capturing: true
        )
        xmlLog.recordEvent(method: "Network.loadingFinished", params: ["requestId": "xml-1"], capturing: true)
        if case .found(let xmlPlan) = xmlLog.detailPlan(id: 1) {
            #expect(xmlPlan.requestBodyPlan(allowsScripts: true) == .skip(reason: "xml", note: nil))
            #expect(xmlPlan.responseBodyPlan() == .skip(reason: "xml", note: nil))
            let detail = xmlPlan.buildPayload(allowsScripts: true, includeBody: true)
            #expect(detail["requestBody"] == nil && detail["responseBody"] == nil)
            #expect(detail["requestBodySkipped"] as? String == "xml" && detail["responseBodySkipped"] as? String == "xml")
        } else { Issue.record("Expected xml-1") }

        xmlLog.recordEvent(
            method: "Network.requestWillBeSent",
            params: req(id: "xml-prolog", method: "POST", type: "Fetch", headers: [:], hasPostData: true, postData: "<?xml version=\"1.0\"?><password>hunter2</password>"),
            capturing: true
        )
        xmlLog.recordEvent(
            method: "Network.responseReceived",
            params: resp(id: "xml-prolog", status: 200, mimeType: "text/xml", headers: ["Content-Type": "text/xml"]),
            capturing: true
        )
        xmlLog.recordEvent(method: "Network.loadingFinished", params: ["requestId": "xml-prolog"], capturing: true)
        if case .found(let prologPlan) = xmlLog.detailPlan(id: 2) {
            #expect(prologPlan.responseBodyPlan() == .skip(reason: "xml", note: nil))
            let detail = prologPlan.buildPayload(allowsScripts: true, includeBody: true)
            #expect(detail["requestBody"] == nil && detail["requestBodySkipped"] as? String == "xml")
            #expect(detail["responseBody"] == nil && detail["responseBodySkipped"] as? String == "xml")
        } else { Issue.record("Expected xml-prolog") }

        let xmlPayload = """
        <authResponse statusCode="200">
          <password>hunter2</password>
          <ns:access_token><![CDATA[xml-tok-999]]></ns:access_token>
          <credentials><value>nested-cred-1</value></credentials>
          <user apiKey="attr-secret" role="admin">ada</user>
        </authResponse>
        """
        for mime in ["text/html", nil] as [String?] {
            let redactedXML = MCPNetworkLog.redactBody(xmlPayload, mimeType: mime)
            #expect(!redactedXML.contains("hunter2") && !redactedXML.contains("xml-tok-999") && !redactedXML.contains("nested-cred-1") && !redactedXML.contains("attr-secret"))
            #expect(redactedXML.contains("<password>…</password>") && redactedXML.contains("<ns:access_token>…</ns:access_token>") && redactedXML.contains("<value>…</value>"))
            #expect(redactedXML.contains(#"apiKey="…""#) && redactedXML.contains(#"statusCode="200""#) && redactedXML.contains(#"role="admin""#))
        }
        let truncatedXML = "<reply><password>cut-secret"
        #expect(MCPNetworkLog.redactBody(truncatedXML, mimeType: nil) == "<reply><password>…")

        let hxTriggerHeaders = MCPNetworkLog.sanitizeHeaders([
            "HX-Trigger": #"{"itemSaved":{"token":"hx-trig-secret","statusCode":200}}"#
        ])
        #expect(hxTriggerHeaders.headers["hx-trigger"]?.contains("hx-trig-secret") == false)
        #expect(hxTriggerHeaders.headers["hx-trigger"]?.contains("statusCode") == true)
    }

    @Test func preNavigationCaptureStateConstantsAndHelpers() throws {
        #expect(MCPNetworkLog.maxTotalBufferSize == 8_388_608)
        #expect(MCPNetworkLog.maxResourceBufferSize == 1_048_576)
        #expect(MCPNetworkLog.maxPostDataSize == 16_384)
        #expect(MCPNetworkLog.captureEnableParams == [
            "maxTotalBufferSize": 8_388_608,
            "maxResourceBufferSize": 1_048_576,
            "maxPostDataSize": 16_384,
        ])
        #expect(MCPNetworkLog.captureNotStartedMessage.contains("hasn't started"))
        #expect(MCPNetworkLog.captureNotStartedMessage.contains("tab_open"))
        #expect(MCPNetworkLog.captureNotStartedMessage.contains("page_navigate"))
        #expect(MCPNetworkLog.webKitCaptureRefusal.contains("Safari's engine"))
        #expect(MCPNetworkLog.listNote(startedOnThisCall: true) == MCPNetworkLog.captureStartedNote)
        #expect(MCPNetworkLog.listNote(startedOnThisCall: false) == nil)
        #expect(MCPNetworkLog.captureProblem(captureNetwork: false, usesWebKit: false) == nil)
        #expect(MCPNetworkLog.captureProblem(captureNetwork: false, usesWebKit: true) == nil)
        #expect(MCPNetworkLog.captureProblem(captureNetwork: true, usesWebKit: false) == nil)
        #expect(MCPNetworkLog.captureProblem(captureNetwork: true, usesWebKit: true) == MCPNetworkLog.webKitCaptureRefusal)

        #expect(!MCPNetworkLog.captureRequested([:]))
        #expect(!MCPNetworkLog.captureRequested(["captureNetwork": false]))
        #expect(!MCPNetworkLog.captureRequested(["captureNetwork": "true"]))
        #expect(!MCPNetworkLog.captureRequested(["captureNetwork": 1]))
        #expect(!MCPNetworkLog.captureRequested(["captureNetwork": NSNumber(value: 1)]))
        #expect(MCPNetworkLog.captureRequested(["captureNetwork": true]))
        #expect(MCPNetworkLog.captureRequested(["captureNetwork": NSNumber(value: true)]))

        var log = MCPNetworkLog()
        #expect(!log.isCapturing)
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "w-1", method: "POST", hasPostData: true, postData: "k=v"))
        let watchWrites = log.writes(after: 0)
        #expect(watchWrites.count == 1 && watchWrites[0]["id"] == nil)
        if case .found(let watchPlan) = log.detailPlan(id: 1) {
            #expect(watchPlan.requestBodyPlan(allowsScripts: true) == .skip(
                reason: "unavailable",
                note: "Request body is no longer available in Chromium's buffer."
            ))
        } else { Issue.record("Expected watch entry 1") }

        let firstBegin = log.beginCapture()
        #expect(firstBegin && log.isCapturing)
        let secondBegin = log.beginCapture()
        #expect(!secondBegin)
        log.cancelCapture()
        #expect(!log.isCapturing)
        let restartBegin = log.beginCapture()
        #expect(restartBegin && log.isCapturing)

        let beforeCapture = log.nextSequence
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "c-1", method: "POST", hasPostData: true, postData: "name=ada"))
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "c-1", mimeType: "application/json"))
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "c-1"])
        let captureWrites = log.writes(after: beforeCapture)
        #expect(captureWrites.count == 1 && captureWrites[0]["id"] as? Int == 2)

        log.stopCapture()
        #expect(!log.isCapturing)
        if case .found(let stoppedPlan) = log.detailPlan(id: 2) {
            #expect(stoppedPlan.responseBodyPlan() == .skip(
                reason: "unavailable",
                note: "Page navigated since this request was recorded; response body is no longer available."
            ))
        } else { Issue.record("Expected captured entry 2") }
    }

    @Test func failedOnlyFilteringCombinationsOldIDsAndRedaction() throws {
        var log = MCPNetworkLog()
        _ = log.beginCapture()

        struct Case {
            let key: String
            let method: String
            let type: String
            let url: String
            let redirect: Int?
            let status: Int?
            let finish: String
            let expectFailed: Bool
        }
        let cases: [Case] = [
            .init(key: "ok", method: "GET", type: "Fetch", url: "https://api.example.com/ok?token=ok_sec", redirect: nil, status: 200, finish: "done", expectFailed: false),
            .init(key: "r200", method: "GET", type: "Document", url: "https://api.example.com/r200", redirect: 302, status: 200, finish: "done", expectFailed: false),
            .init(key: "r302", method: "GET", type: "Fetch", url: "https://api.example.com/r302", redirect: 301, status: 302, finish: "done", expectFailed: false),
            .init(key: "s399", method: "GET", type: "Fetch", url: "https://api.example.com/399", redirect: nil, status: 399, finish: "done", expectFailed: false),
            .init(key: "s600", method: "GET", type: "Fetch", url: "https://api.example.com/600", redirect: nil, status: 600, finish: "done", expectFailed: false),
            .init(key: "pend", method: "POST", type: "Fetch", url: "https://api.example.com/pend", redirect: nil, status: nil, finish: "pending", expectFailed: false),
            .init(key: "prend", method: "GET", type: "Document", url: "https://api.example.com/prend", redirect: 302, status: nil, finish: "pending", expectFailed: false),
            .init(key: "canc", method: "POST", type: "Fetch", url: "https://api.example.com/canc", redirect: nil, status: nil, finish: "cancel", expectFailed: false),
            .init(key: "c500", method: "POST", type: "XHR", url: "https://api.example.com/c500", redirect: nil, status: 500, finish: "cancel", expectFailed: false),
            .init(key: "s400", method: "GET", type: "Fetch", url: "https://api.example.com/400?apiKey=k400", redirect: nil, status: 400, finish: "done", expectFailed: true),
            .init(key: "r404", method: "POST", type: "Document", url: "https://api.example.com/r404?token=t404", redirect: 302, status: 404, finish: "done", expectFailed: true),
            .init(key: "s500", method: "POST", type: "XHR", url: "https://api.example.com/500?token=t500", redirect: nil, status: 500, finish: "done", expectFailed: true),
            .init(key: "s599", method: "PUT", type: "Fetch", url: "https://api.example.com/599", redirect: nil, status: 599, finish: "pending", expectFailed: true),
            .init(key: "net", method: "GET", type: "Fetch", url: "https://api.example.com/down?secret=snet", redirect: nil, status: nil, finish: "fail", expectFailed: true),
            .init(key: "mid", method: "DELETE", type: "XHR", url: "https://api.example.com/mid", redirect: nil, status: 200, finish: "fail", expectFailed: true),
            .init(key: "rfail", method: "GET", type: "Image", url: "https://api.example.com/rfail", redirect: 302, status: nil, finish: "fail", expectFailed: true),
        ]

        var ids: [String: Int] = [:]
        for (offset, c) in cases.enumerated() {
            ids[c.key] = offset + 1
            log.recordEvent(method: "Network.requestWillBeSent", params: req(
                id: c.key,
                url: c.url,
                method: c.method,
                type: c.type,
                headers: ["Authorization": "Bearer hdr_\(c.key)"]
            ))
            if let hop = c.redirect {
                log.recordEvent(method: "Network.requestWillBeSent", params: [
                    "requestId": c.key,
                    "type": c.type,
                    "request": ["url": c.url + "&hop=1", "method": "GET"],
                    "redirectResponse": ["status": hop],
                ])
            }
            if let status = c.status {
                log.recordEvent(method: "Network.responseReceived", params: resp(
                    id: c.key,
                    status: status,
                    headers: ["Set-Cookie": "sid=ck_\(c.key)"]
                ))
            }
            switch c.finish {
            case "done": log.recordEvent(method: "Network.loadingFinished", params: ["requestId": c.key])
            case "fail": log.recordEvent(method: "Network.loadingFailed", params: ["requestId": c.key, "canceled": false, "errorText": "net::ERR_FAILED"])
            case "cancel": log.recordEvent(method: "Network.loadingFailed", params: ["requestId": c.key, "canceled": true, "errorText": "net::ERR_ABORTED"])
            default: break
            }
        }

        let expectedFailedIDs = cases.filter(\.expectFailed).compactMap { ids[$0.key] }
        let all = log.list(writesOnly: false, failedOnly: false, clear: false, note: nil)
        #expect(all["count"] as? Int == cases.count)

        let failed = log.list(writesOnly: false, failedOnly: true, clear: false, note: nil)
        let failedRows = try #require(failed["requests"] as? [[String: Any]])
        #expect(failed["count"] as? Int == expectedFailedIDs.count)
        #expect(failedRows.compactMap { $0["id"] as? Int } == expectedFailedIDs)
        let failedJSON = String(decoding: try JSONSerialization.data(withJSONObject: failed), as: UTF8.self)
        for secret in ["k400", "t404", "t500", "snet"] { #expect(!failedJSON.contains(secret)) }

        let writes = try #require(log.list(writesOnly: true, failedOnly: true, clear: false, note: nil)["requests"] as? [[String: Any]])
        #expect(writes.compactMap { $0["id"] as? Int } == [ids["r404"], ids["s500"], ids["s599"], ids["mid"]].compactMap { $0 })

        let fetches = try #require(log.list(writesOnly: false, failedOnly: true, resourceTypes: ["  fetch "], clear: false, note: nil)["requests"] as? [[String: Any]])
        #expect(fetches.compactMap { $0["id"] as? Int } == [ids["s400"], ids["s599"], ids["net"]].compactMap { $0 })

        let writeXHR = try #require(log.list(writesOnly: true, failedOnly: true, resourceTypes: ["xhr"], clear: false, note: nil)["requests"] as? [[String: Any]])
        #expect(writeXHR.compactMap { $0["id"] as? Int } == [ids["s500"], ids["mid"]].compactMap { $0 })

        for key in ["ok", "s500"] {
            guard case .found(let plan) = log.detailPlan(id: try #require(ids[key])) else {
                Issue.record("Expected \(key) id to remain queryable"); continue
            }
            let detail = plan.buildPayload(allowsScripts: true, includeBody: false)
            #expect((detail["requestHeaders"] as? [String: String])?["authorization"] == "…")
            let raw = String(decoding: try JSONSerialization.data(withJSONObject: detail), as: UTF8.self)
            #expect(!raw.contains("hdr_\(key)") && !raw.contains("ck_\(key)") && !raw.contains("ok_sec") && !raw.contains("t500"))
        }

        let cleared = log.list(writesOnly: false, failedOnly: true, clear: true, note: "snap")
        #expect(cleared["count"] as? Int == expectedFailedIDs.count && cleared["note"] as? String == "snap")
        #expect(log.list(writesOnly: false, failedOnly: false, clear: false, note: nil)["count"] as? Int == 0)
    }

    @Test func extraVisibleHeadersRevealInjectedCanaryTagsButKeepSecretsRedacted() throws {
        let raw: [String: Any] = [
            "X-Canary-Env": "canary-alpha",
            "X-Other-Custom": "hidden_value",
            "Authorization": "Bearer secret_token",
            "Cookie": "sid=secret_cookie",
        ]
        let (defaultHeaders, _) = MCPNetworkLog.sanitizeHeaders(raw)
        #expect(defaultHeaders["x-canary-env"] == "…")
        #expect(defaultHeaders["x-other-custom"] == "…")
        #expect(defaultHeaders["authorization"] == "…")

        let (visibleHeaders, _) = MCPNetworkLog.sanitizeHeaders(raw, extraVisibleNames: ["x-canary-env", "authorization", "cookie"])
        #expect(visibleHeaders["x-canary-env"] == "canary-alpha")
        #expect(visibleHeaders["x-other-custom"] == "…")
        #expect(visibleHeaders["authorization"] == "…")
        #expect(visibleHeaders["cookie"] == "…")

        var log = MCPNetworkLog()
        _ = log.beginCapture()
        log.recordEvent(method: "Network.requestWillBeSent", params: req(id: "canary-1", headers: ["Accept": "application/json"]), extraVisibleRequestHeaders: ["x-canary-env", "x-server-secret"])
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "canary-1",
            "headers": [":method": "GET", "X-Canary-Env": "canary-wire", "X-Server-Secret": "dummy-req", "Authorization": "Bearer topsecret"],
        ], extraVisibleRequestHeaders: ["x-canary-env", "x-server-secret", "authorization"])
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "canary-1", headers: ["Content-Type": "application/json", "x-post-dnr": "overridden", "x-server-secret": "real_server_token"]), extraVisibleRequestHeaders: ["x-canary-env", "x-server-secret"], extraVisibleResponseHeaders: ["x-cra-resp", "x-post-dnr"])
        log.recordEvent(method: "Network.responseReceivedExtraInfo", params: [
            "requestId": "canary-1",
            "headers": ["x-cra-resp": "injected_resp", "x-post-dnr": "raw_pre_dnr", "x-server-secret": "real_server_token", "set-cookie": "a=b"],
        ], extraVisibleRequestHeaders: ["x-canary-env", "x-server-secret"], extraVisibleResponseHeaders: ["x-cra-resp", "x-post-dnr", "set-cookie"])
        guard case .found(let plan) = log.detailPlan(id: 1) else {
            Issue.record("Expected entry 1"); return
        }
        let detail = plan.buildPayload(allowsScripts: true, includeBody: false)
        let reqH = try #require(detail["requestHeaders"] as? [String: String])
        let respH = try #require(detail["responseHeaders"] as? [String: String])
        #expect(reqH["x-canary-env"] == "canary-wire")
        #expect(reqH["x-server-secret"] == "dummy-req")
        #expect(reqH[":method"] == nil)
        #expect(reqH["authorization"] == "…")
        #expect(respH["x-post-dnr"] == "overridden")
        #expect(respH["x-cra-resp"] == "injected_resp")
        #expect(respH["x-server-secret"] == "…")
        #expect(respH["set-cookie"] == "…")
    }

    @Test func urlFilterMatchesBeforeLimitPreservesRedactionAndCombinesWithOtherFilters() throws {
        var log = MCPNetworkLog()
        _ = log.beginCapture()

        // Early target request buried behind >900 later requests to verify filtering runs before suffix(100).
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "early-target",
            url: "https://API.Example.com/v2/Users/Profile?token=secret123&mode=full",
            method: "POST",
            type: "Fetch"
        ))
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "early-target", status: 500))
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "early-target"])

        // Redirected request: urlFilter checks the current/final redacted URL, not the prior hop.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "redir-entry",
            url: "https://example.com/old-hop?token=hopsec",
            method: "GET",
            type: "Document"
        ))
        log.recordEvent(method: "Network.requestWillBeSent", params: [
            "requestId": "redir-entry",
            "type": "Document",
            "request": ["url": "https://example.com/new-destination?ok=1", "method": "GET"],
            "redirectResponse": ["status": 302],
        ])
        log.recordEvent(method: "Network.responseReceived", params: resp(id: "redir-entry", status: 200))
        log.recordEvent(method: "Network.loadingFinished", params: ["requestId": "redir-entry"])

        for i in 1...950 {
            let rid = "noise-\(i)"
            log.recordEvent(method: "Network.requestWillBeSent", params: req(
                id: rid,
                url: "https://cdn.example.com/assets/chunk-\(i).js",
                method: "GET",
                type: "Script"
            ))
            log.recordEvent(method: "Network.responseReceived", params: resp(id: rid, status: 200))
            log.recordEvent(method: "Network.loadingFinished", params: ["requestId": rid])
        }

        // Unfiltered list hides entry #1 behind the last 100 entries.
        let defaultList = log.list(writesOnly: false, clear: false, note: nil)
        let defaultRows = try #require(defaultList["requests"] as? [[String: Any]])
        #expect(defaultList["count"] as? Int == 952)
        #expect(defaultRows.count == 100)
        #expect(!defaultRows.contains { ($0["id"] as? Int) == 1 })

        // Case-insensitive substring match recovers entry #1 from before the 100-entry window.
        let hit = log.list(writesOnly: false, urlFilter: "  /v2/users/profile?TOKEN=  ", clear: false, note: nil)
        let hitRows = try #require(hit["requests"] as? [[String: Any]])
        #expect(hit["count"] as? Int == 1)
        #expect(hit["truncated"] == nil)
        #expect(hitRows.compactMap { $0["id"] as? Int } == [1])
        #expect((hitRows.first?["url"] as? String)?.contains("token=…") == true)

        // Secret oracle check: stripped token values must not match.
        let secretProbe = log.list(writesOnly: false, urlFilter: "secret123", clear: false, note: nil)
        #expect(secretProbe["count"] as? Int == 0)

        // Redirect check: current/final URL matches, prior hop URL does not.
        let finalHit = log.list(writesOnly: false, urlFilter: "NEW-DESTINATION", clear: false, note: nil)
        #expect(finalHit["count"] as? Int == 1)
        #expect((finalHit["requests"] as? [[String: Any]])?.first?["id"] as? Int == 2)
        let oldHopMiss = log.list(writesOnly: false, urlFilter: "old-hop", clear: false, note: nil)
        #expect(oldHopMiss["count"] as? Int == 0)

        // Direct whitespace/nil urlFilter calls do not restrict results.
        #expect(log.list(writesOnly: false, urlFilter: "   \n ", clear: false, note: nil)["count"] as? Int == 952)

        // AND semantics across writesOnly, failedOnly, resourceTypes and urlFilter.
        let combined = log.list(writesOnly: true, failedOnly: true, resourceTypes: ["fetch"], urlFilter: "api.example.com", clear: false, note: nil)
        #expect(combined["count"] as? Int == 1)
        let noWrite = log.list(writesOnly: true, urlFilter: "new-destination", clear: false, note: nil)
        #expect(noWrite["count"] as? Int == 0)

        // More than 100 matching entries keeps the last 100 and reports total count + truncated.
        let many = log.list(writesOnly: false, urlFilter: "/assets/chunk-", clear: false, note: nil)
        let manyRows = try #require(many["requests"] as? [[String: Any]])
        #expect(many["count"] as? Int == 950)
        #expect(manyRows.count == 100)
        #expect(many["truncated"] as? String == "Showing the last 100.")
        #expect((manyRows.last?["url"] as? String)?.hasSuffix("/chunk-950.js") == true)

        // Non-matching entries remain available for id lookups when clear=false.
        if case .found = log.detailPlan(id: 2) {} else {
            Issue.record("Expected non-matching entry 2 to stay queryable")
        }

        // clear=true returns only matching rows but empties the entire log.
        let cleared = log.list(writesOnly: false, urlFilter: "users/profile", clear: true, note: "done")
        #expect(cleared["count"] as? Int == 1 && cleared["note"] as? String == "done")
        #expect(log.list(writesOnly: false, clear: false, note: nil)["count"] as? Int == 0)
    }

    @Test func requestExtraInfoPopulatesMissingContentTypeAndLengthWithoutOverwriting() throws {
        var log = MCPNetworkLog()
        _ = log.beginCapture()

        // 1. Multipart Content-Type only in requestWillBeSentExtraInfo -> skip "multipart" (case-insensitive + params).
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-multi", method: "POST", headers: [:], hasPostData: true
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-multi",
            "headers": ["content-type": "MULTIPART/FORM-DATA; boundary=----WebKitFormBoundary"],
        ])
        if case .found(let plan) = log.detailPlan(id: 1) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .skip(reason: "multipart", note: nil))
        } else { Issue.record("Expected entry 1") }

        // 2. XML and binary Content-Type only in requestWillBeSentExtraInfo -> skip "xml" / "binary".
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-xml", method: "POST", headers: [:], hasPostData: true
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-xml",
            "headers": ["Content-Type": "application/xml; charset=utf-8"],
        ])
        if case .found(let plan) = log.detailPlan(id: 2) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .skip(reason: "xml", note: nil))
        } else { Issue.record("Expected entry 2") }

        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-bin", method: "POST", headers: [:], hasPostData: true
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-bin",
            "headers": ["Content-Type": "application/octet-stream"],
        ])
        if case .found(let plan) = log.detailPlan(id: 3) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .skip(reason: "binary", note: nil))
        } else { Issue.record("Expected entry 3") }

        // 3. Large Content-Length (string) only in requestWillBeSentExtraInfo -> skip "too_large".
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-big-str", method: "POST", headers: [:], hasPostData: true
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-big-str",
            "headers": ["Content-Length": "2000000"],
        ])
        if case .found(let plan) = log.detailPlan(id: 4) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .skip(reason: "too_large", note: nil))
        } else { Issue.record("Expected entry 4") }

        // 4. Inline postData + Content-Length (> requestBodyLimit, <= maxBodyFetchContentLength) in extraInfo -> fetchFromCDP with fallback.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-inline-fetch", method: "POST", headers: [:], hasPostData: true, postData: "a=1"
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-inline-fetch",
            "headers": ["content-length": NSNumber(value: 20_000)],
        ])
        if case .found(let plan) = log.detailPlan(id: 5) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .fetchFromCDP(fallback: "a=1"))
        } else { Issue.record("Expected entry 5") }

        // 5. Existing non-nil requestContentType and requestContentLength from requestWillBeSent are preserved.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-preserve-both",
            method: "POST",
            headers: ["Content-Type": "application/json", "Content-Length": "12"],
            hasPostData: true,
            postData: #"{"ok":true}"#
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-preserve-both",
            "headers": ["Content-Type": "multipart/form-data; boundary=x", "Content-Length": "2000000"],
        ])
        if case .found(let plan) = log.detailPlan(id: 6) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .inline(#"{"ok":true}"#))
        } else { Issue.record("Expected entry 6") }

        // 6. Partial preservation: Content-Type from requestWillBeSent preserved while missing Content-Length fills from extraInfo.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-partial-len", method: "POST", headers: ["Content-Type": "text/plain"], hasPostData: true
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-partial-len",
            "headers": ["Content-Type": "multipart/form-data; boundary=x", "Content-Length": "2000000"],
        ])
        if case .found(let plan) = log.detailPlan(id: 7) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .skip(reason: "too_large", note: nil))
        } else { Issue.record("Expected entry 7") }

        // 7. Partial preservation: Content-Length from requestWillBeSent preserved while missing Content-Type fills from extraInfo.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-partial-ct", method: "POST", headers: ["Content-Length": "100"], hasPostData: true
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-partial-ct",
            "headers": ["Content-Type": "multipart/form-data; boundary=x", "Content-Length": "2000000"],
        ])
        if case .found(let plan) = log.detailPlan(id: 8) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .skip(reason: "multipart", note: nil))
        } else { Issue.record("Expected entry 8") }

        // 8. Pseudo-headers and invalid/negative Content-Length are ignored.
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-pseudo-invalid", method: "POST", headers: [:], hasPostData: true, postData: "ok=1"
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-pseudo-invalid",
            "headers": [":content-type": "multipart/form-data", "Content-Length": "-5", "Accept": "application/json"],
        ])
        if case .found(let plan) = log.detailPlan(id: 9) {
            #expect(plan.requestBodyPlan(allowsScripts: true) == .inline("ok=1"))
        } else { Issue.record("Expected entry 9") }

        // 9. Content-Type/Content-Length are still extracted from filtered extraInfo even when >64 headers truncate requestHeaders.
        var manyHeaders: [String: Any] = ["Content-Type": "multipart/form-data; boundary=trunc"]
        for i in 0..<70 {
            manyHeaders[String(format: "a-pad-%02d", i)] = "v\(i)"
        }
        log.recordEvent(method: "Network.requestWillBeSent", params: req(
            id: "ei-trunc", method: "POST", headers: [:], hasPostData: true
        ))
        log.recordEvent(method: "Network.requestWillBeSentExtraInfo", params: [
            "requestId": "ei-trunc",
            "headers": manyHeaders,
        ])
        if case .found(let plan) = log.detailPlan(id: 10) {
            let detail = plan.buildPayload(allowsScripts: true, includeBody: false)
            #expect(detail["requestHeadersTruncated"] as? Bool == true)
            #expect((detail["requestHeaders"] as? [String: String])?["content-type"] == nil)
            #expect(plan.requestBodyPlan(allowsScripts: true) == .skip(reason: "multipart", note: nil))
        } else { Issue.record("Expected entry 10") }
    }
}
