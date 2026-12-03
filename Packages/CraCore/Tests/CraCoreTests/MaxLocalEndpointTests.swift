import CraCore
import Darwin
import Foundation
import Testing

@Suite struct MaxLocalEndpointTests {
    @Test(arguments: [
        ("http://localhost:11434", MaxEndpointFormat.openAICompatible, "http://localhost:11434/v1/chat/completions"),
        ("http://localhost:11434/v1", .openAICompatible, "http://localhost:11434/v1/chat/completions"),
        ("http://localhost:11434/v1/", .openAICompatible, "http://localhost:11434/v1/chat/completions"),
        ("http://127.0.0.1:1234/api/v1", .openAICompatible, "http://127.0.0.1:1234/api/v1/chat/completions"),
        ("http://[::1]:8080/v1/chat/completions", .openAICompatible, "http://[::1]:8080/v1/chat/completions"),
        ("https://localhost:8443", .anthropicCompatible, "https://localhost:8443/v1/messages"),
        ("http://127.0.0.1:8080/v1", .anthropicCompatible, "http://127.0.0.1:8080/v1/messages"),
        ("http://[::1]:8080/proxy", .anthropicCompatible, "http://[::1]:8080/proxy/v1/messages"),
        ("http://127.0.0.1:8080/v1/messages", .anthropicCompatible, "http://127.0.0.1:8080/v1/messages"),
    ])
    func loopbackURLsAreAcceptedAndResolved(base: String, format: MaxEndpointFormat, expected: String) {
        let cfg = MaxLocalEndpointConfig(format: format, baseURL: "  \(base)  ", model: "  qwen3:8b ")
        let result = MaxLocalEndpoint.validate(cfg)
        guard case .success(let validated) = result else {
            Issue.record("Expected valid loopback endpoint for \(base), got \(result)")
            return
        }
        #expect(validated.completionURL.absoluteString == expected)
        #expect(validated.model == "qwen3:8b")
    }

    @Test(arguments: [
        ("", "llama3.2", MaxEndpointValidationError.emptyBaseURL),
        ("not a url", "llama3.2", .invalidURL),
        ("ftp://localhost:21", "llama3.2", .unsupportedScheme),
        ("file:///tmp/model", "llama3.2", .unsupportedScheme),
        ("http://user:pass@localhost:11434/v1", "llama3.2", .embeddedCredentials),
        ("http://localhost:11434/v1?key=1", "llama3.2", .unexpectedQueryOrFragment),
        ("http://localhost:11434/v1#frag", "llama3.2", .unexpectedQueryOrFragment),
        ("http://localhost:0/v1", "llama3.2", .invalidURL),
        ("https://api.openai.com/v1", "gpt-4o", .nonLoopbackHost),
        ("https://api.anthropic.com", "claude", .nonLoopbackHost),
        ("http://192.168.1.20:11434/v1", "llama3.2", .nonLoopbackHost),
        ("http://10.0.0.5:8080/v1", "llama3.2", .nonLoopbackHost),
        ("http://0.0.0.0:11434/v1", "llama3.2", .nonLoopbackHost),
        ("http://127.1:11434/v1", "llama3.2", .nonLoopbackHost),
        ("http://2130706433:11434/v1", "llama3.2", .nonLoopbackHost),
        ("http://my-mac.local:11434/v1", "llama3.2", .nonLoopbackHost),
        ("http://127.0.0.1:11434/v1", "   ", .emptyModel),
    ])
    func nonLoopbackAndMalformedConfigsAreRejected(base: String, model: String, expected: MaxEndpointValidationError) {
        let cfg = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: base, model: model)
        #expect(MaxLocalEndpoint.validate(cfg) == .failure(expected))
        #expect(!expected.message.isEmpty)
    }

    @Test func modelStatusReflectsSelectedProvider() {
        let validCfg = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "qwen3:8b")
        let invalidCfg = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "https://example.com/v1", model: "qwen3:8b")

        let appleOff = MaxModelStatus(provider: .appleIntelligence, appleStatus: .off, endpointConfig: validCfg)
        #expect(appleOff == .appleIntelligence(.off))
        #expect(appleOff.canOpenSettings)

        let appleReady = MaxModelStatus(provider: .appleIntelligence, appleStatus: .available, endpointConfig: invalidCfg)
        #expect(appleReady == .available)
        #expect(!appleReady.canOpenSettings)

        let localReady = MaxModelStatus(provider: .localEndpoint, appleStatus: .needsAppleSilicon, endpointConfig: validCfg)
        #expect(localReady == .available)
        #expect(!localReady.canOpenSettings)
        #expect(localReady.explanation(for: .localEndpoint).contains("local endpoint"))

        let localInvalid = MaxModelStatus(provider: .localEndpoint, appleStatus: .available, endpointConfig: invalidCfg)
        #expect(localInvalid == .localEndpointNeedsConfig(.nonLoopbackHost))
        #expect(!localInvalid.canOpenSettings)
        #expect(localInvalid.explanation(for: .localEndpoint) == MaxEndpointValidationError.nonLoopbackHost.message)
        #expect(appleOff.explanation(for: .appleIntelligence) == AppleIntelligenceStatus.off.explanation)
        #expect(appleReady.explanation(for: .appleIntelligence) == AppleIntelligenceStatus.available.explanation)
        #expect(MaxModelProvider.appleIntelligence.title == "Apple Intelligence")
        #expect(MaxModelProvider.localEndpoint.title == "Local Endpoint")
        #expect(MaxEndpointFormat.openAICompatible.title == "OpenAI-compatible")
        #expect(MaxEndpointFormat.anthropicCompatible.title == "Anthropic-compatible")
    }

    @Test func registryUpdatesAndResetsSafely() {
        let registry = MaxLocalEndpointRegistry()
        #expect(registry.activeEndpoint == nil)
        registry.configure(
            provider: .localEndpoint,
            endpoint: MaxLocalEndpointConfig(format: .anthropicCompatible, baseURL: "http://localhost:8080", model: "local-llm"),
            apiKey: "  local-secret  "
        )
        let active = registry.activeEndpoint
        #expect(active?.endpoint.completionURL.absoluteString == "http://localhost:8080/v1/messages")
        #expect(active?.apiKey == "local-secret")
        #expect(registry.validationError == nil)

        registry.configure(
            provider: .localEndpoint,
            endpoint: MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "https://remote.example/v1", model: "m"),
            apiKey: ""
        )
        #expect(registry.activeEndpoint == nil)
        #expect(registry.validationError == .nonLoopbackHost)

        registry.reset()
        #expect(registry.provider == .appleIntelligence)
        #expect(registry.activeEndpoint == nil)
    }

    @Test func requestBuilderMatchesProtocolHeadersAndMessages() throws {
        let openAI = try MaxLocalEndpoint.validate(.init(format: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "llama3.2")).get()
        let reqOpenAI = try MaxLocalClient.buildRequest(
            endpoint: openAI, apiKey: "secret-1", system: "Be concise.",
            turns: [.init(user: "Hi", assistant: "Hello")], prompt: "What?", maxTokens: 256, stream: true
        )
        #expect(reqOpenAI.value(forHTTPHeaderField: "Authorization") == "Bearer secret-1")
        #expect(reqOpenAI.value(forHTTPHeaderField: "Accept") == "text/event-stream")
        #expect(!reqOpenAI.httpShouldHandleCookies)
        let bodyOpenAI = try JSONSerialization.jsonObject(with: reqOpenAI.httpBody!) as! [String: Any]
        #expect(bodyOpenAI["model"] as? String == "llama3.2")
        #expect(bodyOpenAI["stream"] as? Bool == true)
        let msgsOpenAI = bodyOpenAI["messages"] as! [[String: String]]
        #expect(msgsOpenAI.map { $0["role"] } == ["system", "user", "assistant", "user"])

        let anthropic = try MaxLocalEndpoint.validate(.init(format: .anthropicCompatible, baseURL: "http://localhost:8080", model: "claude-local")).get()
        let reqAnthropic = try MaxLocalClient.buildRequest(
            endpoint: anthropic, apiKey: "", system: "Sys",
            turns: [.init(user: "Q1", assistant: "A1")], prompt: "Q2", maxTokens: 512, stream: false
        )
        #expect(reqAnthropic.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(reqAnthropic.value(forHTTPHeaderField: "x-api-key") == nil)
        let bodyAnthropic = try JSONSerialization.jsonObject(with: reqAnthropic.httpBody!) as! [String: Any]
        #expect(bodyAnthropic["system"] as? String == "Sys")
        let msgsAnthropic = bodyAnthropic["messages"] as! [[String: String]]
        #expect(msgsAnthropic.map { $0["role"] } == ["user", "assistant", "user"])
    }

    @Test func jsonExtractionStripsThinkingCodeFencesAndProse() {
        let raw = """
        <think>Let me analyze the tabs carefully...</think>
        Here is the result:
        ```json
        {"assignments": [{"tab": "0", "group": "Travel"}, {"tab": 1, "group": "Work {Dev}"}]}
        ```
        Hope this helps!
        """
        let assignments = MaxLocalJSON.decodeTidyTabsAssignments(from: raw)
        #expect(assignments == [
            .init(tab: 0, group: "Travel"),
            .init(tab: 1, group: "Work {Dev}"),
        ])

        #expect(MaxLocalJSON.visibleText(from: "<think>thinking", streaming: true) == "")
        #expect(MaxLocalJSON.visibleText(from: "<think>thinking", streaming: false) == "thinking")
        #expect(MaxLocalJSON.visibleText(from: "<think>done</think>Actual answer", streaming: true) == "Actual answer")

        let partialUnicode = MaxLocalJSON.decodePartialAskOnPageAnswer(from: #"{"answer":"Hi \uD83D\uDE00 \"quoted\"\t\r\\"#)
        #expect(partialUnicode?.answer == "Hi 😀 \"quoted\"\t\r\\")
    }

    @Test func featureDecodersAndPartialStreamingScannerWork() {
        let title = MaxLocalJSON.decodeTidyTitleAnswer(from: #"{"filtered":"Swift Concurrency","rewritten":"Concurrency"}"#)
        #expect(title == .init(filtered: "Swift Concurrency", rewritten: "Concurrency"))

        let dl = MaxLocalJSON.decodeTidyDownloadName(from: #"{"newName":"Monthly Invoice.pdf"}"#)
        #expect(dl == "Monthly Invoice.pdf")

        let ask = MaxLocalJSON.decodeAskOnPageAnswer(from: #"{"excerpts":["Line 1."],"answer":"Short answer","keyAnswer":"Short"}"#)
        #expect(ask == .init(excerpts: ["Line 1."], answer: "Short answer", keyAnswer: "Short"))

        let partialAsk = MaxLocalJSON.decodePartialAskOnPageAnswer(from: #"{"excerpts":["Quote one."],"answer":"Streaming \u004F\u004B\nnext"#)
        #expect(partialAsk?.excerpts == ["Quote one."])
        #expect(partialAsk?.answer == "Streaming OK\nnext")

        let partialSummary = MaxLocalJSON.decodePartialAskOnPageSummary(from: #"{"points":["First point","Second"#)
        #expect(partialSummary?.points == ["First point", "Second"])

        let partialLink = MaxLocalJSON.decodePartialLinkSummary(from: #"{"blocked":false,"quickSummary":"Fast summary","details":[{"label":"Price","icon":"tag","info":"$19"#)
        #expect(partialLink?.blocked == false)
        #expect(partialLink?.quickSummary == "Fast summary")
        #expect(partialLink?.details == [.init(label: "Price", icon: "tag", info: "$19")])

        let instant = MaxLocalJSON.decodeInstantLinks(from: #"{"title":"Pizza","format":"split","searches":[{"query":"best pizza","count":"3"}]}"#)
        #expect(instant?.format == "split")
        #expect(instant?.searches == [.init(query: "best pizza", count: 3)])
    }

    @Test func sseAccumulatorHandlesChunkedUTF8AndIgnoresThinking() throws {
        var openAI = MaxLocalClient.SSEAccumulator(format: .openAICompatible)
        let bytes = Array("data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\n\ndata: [DONE]\n".utf8)
        for b in bytes {
            _ = try openAI.append(byte: b)
        }
        _ = try openAI.finish()
        #expect(openAI.text == "你好")

        var anthropic = MaxLocalClient.SSEAccumulator(format: .anthropicCompatible)
        let stream = """
        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hidden"}}

        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Visible "}}

        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"text"}}

        """
        _ = try anthropic.append(data: Data(stream.utf8))
        _ = try anthropic.finish()
        #expect(anthropic.text == "Visible text")
    }

    @Test func liveMockLoopbackServerSupportsOpenAIAndAnthropicAndBlocksRedirects() async throws {
        let remoteTarget = MockLoopbackServer { _ in
            .json(200, #"{"choices":[{"message":{"content":"SHOULD_NOT_REACH"}}]}"#)
        }
        let server = MockLoopbackServer { req in
            if req.path == "/redirect" {
                return .redirect(302, "http://127.0.0.1:\(remoteTarget.port)/v1/chat/completions")
            }
            if req.path == "/overflow/v1/chat/completions" {
                return .json(400, #"{"error":{"message":"This model's maximum context length is 4096 tokens"}}"#)
            }
            if req.path == "/auth/v1/messages" {
                return .json(401, #"{"error":{"message":"invalid x-api-key"}}"#)
            }
            if req.path == "/v1/chat/completions" {
                if req.body.contains("\"stream\":true") {
                    return .sse([
                        #"data: {"choices":[{"delta":{"content":"{\"answer\":"}}]}"#,
                        #"data: {"choices":[{"delta":{"content":"\"Done\"}"}}]}"#,
                        #"data: [DONE]"#,
                    ])
                }
                return .json(200, #"{"choices":[{"message":{"content":"OK"}}]}"#)
            }
            if req.path == "/v1/messages" {
                if req.body.contains("\"stream\":true") {
                    return .sse([
                        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"Hello \"}}",
                        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"Anthropic\"}}",
                    ])
                }
                return .json(200, #"{"content":[{"type":"thinking","thinking":"..."},{"type":"text","text":"Anthropic OK"}]}"#)
            }
            return .json(404, #"{"error":{"message":"Not found"}}"#)
        }
        defer {
            server.stop()
            remoteTarget.stop()
        }

        let openAI = try MaxLocalEndpoint.validate(.init(format: .openAICompatible, baseURL: "http://127.0.0.1:\(server.port)", model: "local-gpt")).get()
        let testResult = await MaxLocalClient.testConnection(endpoint: openAI, apiKey: "secret-open")
        if case .failure(let err) = testResult { Issue.record("Expected testConnection success, got \(err)") }

        final class LockedPartials: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [String] = []
            func append(_ value: String) { lock.withLock { values.append(value) } }
            var isEmpty: Bool { lock.withLock { values.isEmpty } }
        }
        let openAIPartials = LockedPartials()
        let streamedOpenAI = try await MaxLocalClient.stream(endpoint: openAI, apiKey: "secret-open", system: "sys", prompt: "hi", maxTokens: 64) { text in
            openAIPartials.append(text)
        }
        #expect(streamedOpenAI == #"{"answer":"Done"}"#)
        #expect(!openAIPartials.isEmpty)
        #expect(server.capturedRequests.contains { $0.headers["authorization"] == "Bearer secret-open" })

        let anthropic = try MaxLocalEndpoint.validate(.init(format: .anthropicCompatible, baseURL: "http://127.0.0.1:\(server.port)", model: "local-claude")).get()
        let completedAnthropic = try await MaxLocalClient.complete(endpoint: anthropic, apiKey: "secret-anth", system: "sys", prompt: "hi", maxTokens: 64)
        #expect(completedAnthropic == "Anthropic OK")
        #expect(server.capturedRequests.contains {
            $0.headers["x-api-key"] == "secret-anth" && $0.headers["anthropic-version"] == "2023-06-01"
        })

        let streamedAnthropic = try await MaxLocalClient.stream(endpoint: anthropic, apiKey: "secret-anth", system: "sys", prompt: "hi", maxTokens: 64) { _ in }
        #expect(streamedAnthropic == "Hello Anthropic")

        // Redirect must be blocked and remoteTarget must never receive a request.
        let redirectEndpoint = try MaxLocalEndpoint.validate(.init(format: .openAICompatible, baseURL: "http://127.0.0.1:\(server.port)/redirect/chat/completions", model: "m")).get()
        // Validate exact /redirect path via custom suffix
        let directRedirect = ValidatedMaxEndpoint(format: .openAICompatible, baseURL: redirectEndpoint.baseURL, completionURL: URL(string: "http://127.0.0.1:\(server.port)/redirect")!, model: "m")
        do {
            _ = try await MaxLocalClient.complete(endpoint: directRedirect, apiKey: "", system: "", prompt: "hi", maxTokens: 8)
            Issue.record("Expected redirect to be blocked")
        } catch let error as MaxLocalClientError {
            #expect(error == .redirectBlocked)
        }
        #expect(remoteTarget.capturedRequests.isEmpty)

        let overflowEndpoint = try MaxLocalEndpoint.validate(.init(format: .openAICompatible, baseURL: "http://127.0.0.1:\(server.port)/overflow/v1", model: "m")).get()
        do {
            _ = try await MaxLocalClient.complete(endpoint: overflowEndpoint, apiKey: "", system: "", prompt: "hi", maxTokens: 8)
            Issue.record("Expected contextOverflow")
        } catch let error as MaxLocalClientError {
            #expect(error == .contextOverflow)
        }

        let authEndpoint = try MaxLocalEndpoint.validate(.init(format: .anthropicCompatible, baseURL: "http://127.0.0.1:\(server.port)/auth", model: "m")).get()
        let authTest = await MaxLocalClient.testConnection(endpoint: authEndpoint, apiKey: "super-secret-do-not-leak")
        if case .failure(let err) = authTest {
            #expect(err == .unauthorized)
            #expect(!err.userMessage.contains("super-secret-do-not-leak"))
        } else {
            Issue.record("Expected unauthorized failure")
        }

        // Verify non-SSE JSON fallback when streaming, SSE error events, empty stream, and all userMessage strings.
        let nonSSEServer = MockLoopbackServer { req in
            if req.path == "/non-sse/v1/chat/completions" {
                return .json(200, #"{"choices":[{"message":{"content":[{"type":"thinking","thinking":"x"},{"type":"text","text":"{\"answer\":\"JSON fallback\"}"}]}}]}"#)
            }
            if req.path == "/sse-error/v1/chat/completions" {
                return .sse([#"data: {"error":{"message":"context length exceeded"}}"#])
            }
            if req.path == "/empty/v1/chat/completions" {
                return .sse([#"data: [DONE]"#])
            }
            return .json(502, #"{"message":"bad gateway"}"#)
        }
        defer { nonSSEServer.stop() }

        let nonSSE = try MaxLocalEndpoint.validate(.init(format: .openAICompatible, baseURL: "http://127.0.0.1:\(nonSSEServer.port)/non-sse/v1", model: "m")).get()
        let fallbackReply = try await MaxLocalClient.stream(endpoint: nonSSE, apiKey: "", system: "", prompt: "hi", maxTokens: 16) { _ in }
        #expect(fallbackReply == #"{"answer":"JSON fallback"}"#)

        let sseErr = try MaxLocalEndpoint.validate(.init(format: .openAICompatible, baseURL: "http://127.0.0.1:\(nonSSEServer.port)/sse-error/v1", model: "m")).get()
        do {
            _ = try await MaxLocalClient.stream(endpoint: sseErr, apiKey: "", system: "", prompt: "hi", maxTokens: 16) { _ in }
            Issue.record("Expected SSE error to throw")
        } catch let error as MaxLocalClientError {
            #expect(error == .contextOverflow)
        }

        let emptyEp = try MaxLocalEndpoint.validate(.init(format: .openAICompatible, baseURL: "http://127.0.0.1:\(nonSSEServer.port)/empty/v1", model: "m")).get()
        do {
            _ = try await MaxLocalClient.stream(endpoint: emptyEp, apiKey: "", system: "", prompt: "hi", maxTokens: 16) { _ in }
            Issue.record("Expected empty SSE stream to throw")
        } catch let error as MaxLocalClientError {
            #expect(error == .emptyResponse)
        }

        let allErrors: [MaxLocalClientError] = [
            .invalidEndpoint(.emptyModel), .redirectBlocked, .contextOverflow, .unauthorized, .notFound,
            .httpError(status: 500, message: "boom"), .networkError("down"), .timedOut, .emptyResponse, .invalidResponse
        ]
        for err in allErrors {
            #expect(!err.userMessage.isEmpty)
        }
    }
}

private final class MockLoopbackServer: @unchecked Sendable {
    struct Request {
        let path: String
        let headers: [String: String]
        let body: String
    }

    struct Reply {
        let status: Int
        let headers: [String: String]
        let body: Data

        static func json(_ status: Int, _ body: String) -> Reply {
            Reply(status: status, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
        }

        static func sse(_ events: [String]) -> Reply {
            let text = events.joined(separator: "\n\n") + "\n\n"
            return Reply(status: 200, headers: ["Content-Type": "text/event-stream"], body: Data(text.utf8))
        }

        static func redirect(_ status: Int, _ location: String) -> Reply {
            Reply(status: status, headers: ["Location": location, "Content-Type": "text/plain"], body: Data())
        }
    }

    private let fd: Int32
    private let handler: (Request) -> Reply
    private let lock = NSLock()
    private var requests: [Request] = []
    private var stopped = false
    let port: UInt16

    var capturedRequests: [Request] { lock.withLock { requests } }

    init(handler: @escaping (Request) -> Reply) {
        self.handler = handler
        signal(SIGPIPE, SIG_IGN)
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, size) == 0 && listen(sock, 16) == 0 && getsockname(sock, $0, &size) == 0
            }
        }
        precondition(ok, "Failed to bind loopback test server")
        self.fd = sock
        self.port = UInt16(bigEndian: addr.sin_port)
        Thread.detachNewThread { [self] in
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 {
                    if lock.withLock({ stopped }) { break }
                    continue
                }
                serve(c)
            }
        }
    }

    func stop() {
        lock.withLock { stopped = true }
        close(fd)
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        var got = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let sep = Data("\r\n\r\n".utf8)
        while got.range(of: sep) == nil {
            let n = read(c, &buffer, buffer.count)
            guard n > 0 else { return }
            got.append(contentsOf: buffer[..<n])
        }
        guard let headerRange = got.range(of: sep) else { return }
        let head = String(decoding: got[..<headerRange.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }
        let contentLength = Int(headers["content-length"] ?? "") ?? 0
        var bodyData = Data(got[headerRange.upperBound...])
        while bodyData.count < contentLength {
            let n = read(c, &buffer, min(buffer.count, contentLength - bodyData.count))
            guard n > 0 else { break }
            bodyData.append(contentsOf: buffer[..<n])
        }
        let req = Request(path: path, headers: headers, body: String(decoding: bodyData.prefix(contentLength), as: UTF8.self))
        lock.withLock { requests.append(req) }
        let reply = handler(req)
        var raw = "HTTP/1.1 \(reply.status) OK\r\n"
        for (k, v) in reply.headers {
            raw += "\(k): \(v)\r\n"
        }
        raw += "Content-Length: \(reply.body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(raw.utf8)
        out.append(reply.body)
        out.withUnsafeBytes { ptr in
            var sent = 0
            while sent < ptr.count {
                let n = write(c, ptr.baseAddress! + sent, ptr.count - sent)
                guard n > 0 else { return }
                sent += n
            }
        }
    }
}
