import AppKit
import Darwin
import Foundation

@main @MainActor
enum MaxLocalEndpointHarnessTests {
    private static var checks = 0

    private static func expect(_ ok: Bool, _ what: String) {
        checks += 1
        if !ok {
            FileHandle.standardError.write(Data("FAIL: \(what)\n".utf8))
            exit(1)
        }
    }

    static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-max-local-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            MaxLocalEndpointRegistry.shared.reset()
            try? FileManager.default.removeItem(at: root)
        }
        setenv("CRA_DATA_DIR", root.path, 1)
        setenv("CRA_ARC_DIR", root.appendingPathComponent("NoArc").path, 1)
        setenv("CRA_TIDY_FAKE_MODEL", "off", 1)
        _ = TidyTabsService.fakeModel

        try await testCredentialsPermissions(root: root)
        try await testAllFeaturesEndToEnd(root: root)
        print("Max local endpoint harness: \(checks) checks passed")
    }

    private static func testCredentialsPermissions(root: URL) async throws {
        let credURL = root.appendingPathComponent("max-endpoint.json")
        expect(MaxLocalCredentials.loadAPIKey(from: credURL).isEmpty, "missing credentials file reads empty")
        expect(MaxLocalCredentials.saveAPIKey("  secret-token-xyz  ", to: credURL), "saves credentials atomically")
        expect(MaxLocalCredentials.loadAPIKey(from: credURL) == "secret-token-xyz", "loads trimmed API key")
        let attrs = try FileManager.default.attributesOfItem(atPath: credURL.path)
        let mode = (attrs[.posixPermissions] as? Int) ?? 0
        expect((mode & 0o777) == 0o600, "credentials file has 0600 permissions (got \(String(mode, radix: 8)))")

        var settings = AppSettings()
        settings.maxProvider = .localEndpoint
        settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "qwen3:8b")
        let stats = UsageStats.changedSettings(settings)
        expect(stats["maxProvider"] == "localEndpoint", "usage stats tracks maxProvider choice")
        expect(!stats.keys.contains("maxLocalEndpoint"), "usage stats excludes endpoint URL and model")
        let encodedSettings = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        expect(!encodedSettings.contains("secret-token-xyz"), "API key never appears in AppSettings JSON")

        // Read-only parent directory surfaces failure on both write and clear instead of silent success
        if geteuid() != 0 {
            let lockedDir = root.appendingPathComponent("locked")
            try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
            let lockedCred = lockedDir.appendingPathComponent("max-endpoint.json")
            expect(MaxLocalCredentials.saveAPIKey("keep-me", to: lockedCred), "writes key while directory is writable")
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedDir.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path) }
            expect(!MaxLocalCredentials.saveAPIKey("new-key", to: lockedCred), "unwritable directory reports save failure")
            expect(!MaxLocalCredentials.saveAPIKey("", to: lockedCred), "unwritable directory reports clear failure")
        }

        // applySettings without apiKey preserves an in-memory key updated via applyAPIKey
        var probeSettings = AppSettings()
        probeSettings.maxProvider = .localEndpoint
        probeSettings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "qwen3:8b")
        TidyTabsService.shared.applyAPIKey("in-memory-pending-key")
        TidyTabsService.shared.applySettings(probeSettings)
        expect(MaxLocalEndpointRegistry.shared.activeEndpoint?.apiKey == "in-memory-pending-key",
               "applySettings(settings) preserves pending in-memory API key")
        MaxLocalEndpointRegistry.shared.reset()

        expect(MaxLocalCredentials.saveAPIKey("", to: credURL), "empty API key clears file")
        expect(!FileManager.default.fileExists(atPath: credURL.path), "empty API key deletes credentials file")
    }

    private static func testAllFeaturesEndToEnd(root: URL) async throws {
        let lock = NSLock()
        var titleAttempts = 0
        var previewAttempts = 0
        var askAttempts = 0
        var tidyTabAttempts = 0

        let server = HarnessMockServer { req in
            if req.path == "/v1/chat/completions" {
                if req.body.contains("You sort a person's open browser tabs") {
                    let attempt = lock.withLock { tidyTabAttempts += 1; return tidyTabAttempts }
                    if attempt == 1 {
                        return .json(400, #"{"error":{"message":"maximum context length exceeded"}}"#)
                    }
                    return .json(200, #"{"choices":[{"message":{"content":"{\"assignments\":[{\"tab\":0,\"group\":\"Local Group\"},{\"tab\":1,\"group\":\"Local Group\"},{\"tab\":2,\"group\":\"Local Group\"}]}"}}]}"#)
                }
                if req.body.contains("bookmarking a tab") {
                    let attempt = lock.withLock { titleAttempts += 1; return titleAttempts }
                    if attempt == 1 {
                        return .json(400, #"{"error":{"message":"context window exceeded"}}"#)
                    }
                    return .json(200, #"{"choices":[{"message":{"content":"<think>thinking</think>{\"filtered\":\"Swift Concurrency Guide\",\"rewritten\":\"Concurrency\"}"}}]}"#)
                }
                if req.body.contains("downloading a file") {
                    return .json(200, #"{"choices":[{"message":{"content":"{\"newName\":\"Quarterly Report.pdf\"}"}}]}"#)
                }
                if req.body.contains("WEBPAGE INFO:") {
                    let attempt = lock.withLock { previewAttempts += 1; return previewAttempts }
                    if attempt == 1 {
                        return .json(400, #"{"error":{"message":"prompt too long for token limit"}}"#)
                    }
                    return .sse([
                        #"data: {"choices":[{"delta":{"content":"{\"blocked\":false,\"quickSummary\":\"Local summary\","}}]}"#,
                        #"data: {"choices":[{"delta":{"content":"\"details\":[{\"label\":\"Topic\",\"icon\":\"doc.text\",\"info\":\"Local preview works\"},{\"label\":\"Speed\",\"icon\":\"bolt\",\"info\":\"Runs on Mac\"}]}"}}]}"#,
                        #"data: [DONE]"#,
                    ])
                }
                if req.body.contains("research assistant answering questions") {
                    if req.body.contains("summary or a list") {
                        return .sse([
                            #"data: {"choices":[{"delta":{"content":"{\"points\":[\"Point one\",\"Point two\"]}"}}]}"#,
                            #"data: [DONE]"#,
                        ])
                    }
                    let attempt = lock.withLock { askAttempts += 1; return askAttempts }
                    if attempt == 1 {
                        return .json(400, #"{"error":{"message":"context token limit exceeded"}}"#)
                    }
                    return .sse([
                        #"data: {"choices":[{"delta":{"content":"{\"excerpts\":[\"The observatory opens at 09:30.\"],"}}]}"#,
                        #"data: {"choices":[{"delta":{"content":"\"answer\":\"It opens at 09:30.\",\"keyAnswer\":\"09:30\"}"}}]}"#,
                        #"data: [DONE]"#,
                    ])
                }
                if req.body.contains("Google searches") {
                    return .json(200, #"{"choices":[{"message":{"content":"{\"title\":\"Local Coffee\",\"format\":\"tab\",\"searches\":[{\"query\":\"coffee\",\"count\":1}]}"}}]}"#)
                }
            }
            if req.path == "/v1/messages" {
                if req.body.contains("research assistant answering questions") {
                    return .sse([
                        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"Plain streamed answer.\"}}",
                    ])
                }
                if req.body.contains("WEBPAGE INFO:") {
                    return .sse([
                        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"{\\\"blocked\\\":false,\\\"quickSummary\\\":\\\"Anthropic summary\\\",\"}}",
                        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"\\\"details\\\":[{\\\"label\\\":\\\"Type\\\",\\\"icon\\\":\\\"star\\\",\\\"info\\\":\\\"Anthropic format\\\"},{\\\"label\\\":\\\"Host\\\",\\\"icon\\\":\\\"lock\\\",\\\"info\\\":\\\"Stays on Mac\\\"}]}\"}}",
                    ])
                }
            }
            return .json(404, #"{"error":{"message":"unexpected path"}}"#)
        }
        defer { server.stop() }

        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        // Without Apple Intelligence and on default provider, status is unavailable.
        TidyTabsService.shared.applySettings(store.settings, apiKey: "")
        expect(!TidyTabsService.shared.modelAvailable, "Apple Intelligence off keeps Max unavailable")

        // Non-loopback URL stays rejected and unavailable.
        store.settings.maxProvider = .localEndpoint
        store.settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "https://api.openai.com/v1", model: "gpt-4o")
        TidyTabsService.shared.applySettings(store.settings, apiKey: "key-1")
        expect(TidyTabsService.shared.status == .localEndpointNeedsConfig(.nonLoopbackHost), "non-loopback host yields config error status")
        expect(!TidyTabsService.shared.modelAvailable, "non-loopback URL keeps Max unavailable")

        // Valid loopback OpenAI-compatible config enables all Max features.
        store.settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "http://127.0.0.1:\(server.port)/v1", model: "qwen3:8b")
        TidyTabsService.shared.applySettings(store.settings, apiKey: "local-key")
        expect(TidyTabsService.shared.status == .available && TidyTabsService.shared.modelAvailable, "valid loopback config enables Max")
        expect(AskOnPageLocalModel.isAvailable, "AskOnPageLocalModel becomes available")
        expect(LinkSummaryService.shared.isAvailable, "LinkSummaryService becomes available")
        expect(InstantLinksService.shared.isAvailable(store) == false, "InstantLinks requires feature toggle")
        store.settings.instantLinks = true
        expect(InstantLinksService.shared.isAvailable(store), "InstantLinks becomes available when toggled on")
        expect(TidyTabsModel.promptByteLimit == TidyTabs.maximumPromptBytes, "local endpoint gets full TidyTabs prompt budget")

        // 1. Tidy Tabs with overflow retry + real SidebarStore group creation
        let sid = store.spaces.keys.first!
        for i in 0..<6 {
            store.createTab(url: "https://example.test/\(i)", title: "Project Tab \(i)", in: sid, select: false)
        }
        store.settings.tidyTabs = true
        let tidyTask = TidyTabsService.shared.tidy(sid, store: store)
        await tidyTask?.value
        clock.advance(by: TidyTabs.minimumRun)
        let children = store.children(of: store.space(sid)!.todayContainerID)
        expect(children.contains { $0.isFolder && $0.title == "Local Group" }, "Tidy Tabs created Local Group via local endpoint after overflow retry")
        expect(server.capturedRequests.contains { $0.headers["authorization"] == "Bearer local-key" }, "Authorization header sent")

        // 2. Tidy Tab Titles with compact context-overflow retry
        let titleAnswer = await TidyTitlesService.ask(title: "Swift Concurrency Guide - Docs", url: "https://swift.org/concurrency", language: "English")
        expect(titleAnswer?.rewritten == "Concurrency" && lock.withLock { titleAttempts } == 2, "Tidy Titles retried compact prompt and parsed JSON")

        // 3. Tidy Downloads renames a real file on disk
        let dlDir = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)
        let srcFile = dlDir.appendingPathComponent("raw_12345.pdf")
        try Data("pdf".utf8).write(to: srcFile)
        store.settings.tidyDownloads = true
        let dlService = TidyDownloadsService(modelAvailable: { TidyTabsService.shared.currentModelAvailable })
        var movedPath: String?
        let dlTask = dlService.finished(1, path: srcFile.path, downloadURL: "https://example.test/raw_12345.pdf",
                                        window: store.activeWindowID, store: store, ownerEligible: { true }, moved: { movedPath = $0 })
        await dlTask?.value
        expect((movedPath as NSString?)?.lastPathComponent == "Quarterly Report.pdf", "Tidy Downloads renamed file via local endpoint (got \(movedPath ?? "nil"))")

        // 4. 5-Second Previews (OpenAI SSE + overflow retry)
        let previewReq = LinkSummaryRequest(link: URL(string: "https://example.test/article")!, profilePath: nil, httpsOnly: false, searchQuery: nil, language: "English")
        let previewSvc = LinkSummaryService(fetch: { req in
            LinkSummaryFetch.Page(html: "<head><title>Local Article</title></head><body>" + String(repeating: "Useful details. ", count: 20) + "</body>", url: req.link)
        })
        var previewCards: [LinkSummaryService.Card] = []
        await previewSvc.load(previewReq) { previewCards.append($0) }
        expect(previewCards.last?.result?.quickSummary == "Local summary" && lock.withLock { previewAttempts } == 2,
               "LinkSummaryService retried overflow and streamed OpenAI SSE card")

        // 5. 5-Second Previews (Anthropic SSE)
        store.settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .anthropicCompatible, baseURL: "http://127.0.0.1:\(server.port)", model: "local-claude")
        TidyTabsService.shared.applySettings(store.settings, apiKey: "anth-key")
        let anthReq = LinkSummaryRequest(link: URL(string: "https://example.test/anthropic")!, profilePath: nil, httpsOnly: false, searchQuery: nil, language: "English")
        var anthCards: [LinkSummaryService.Card] = []
        await previewSvc.load(anthReq) { anthCards.append($0) }
        expect(anthCards.last?.result?.quickSummary == "Anthropic summary", "LinkSummaryService streamed Anthropic SSE card")
        expect(server.capturedRequests.contains { $0.headers["x-api-key"] == "anth-key" && $0.headers["anthropic-version"] == "2023-06-01" }, "Anthropic headers sent")

        // Switch back to OpenAI for Ask on Page + Instant Links
        store.settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "http://127.0.0.1:\(server.port)/v1", model: "qwen3:8b")
        TidyTabsService.shared.applySettings(store.settings, apiKey: "local-key")

        // 6. Ask on Page (quoted + overflow retry + summary)
        let browsers = BrowserManager()
        store.settings.askOnPage = true
        let askService = AskOnPageService(browsers: browsers, settingsStore: store, enabled: { store.settings.askOnPage }, clock: clock)
        expect(askService.ask("When does it open?", language: "English"), "Ask on Page accepted question")
        browsers.reply(AskOnPagePrompt.Page(url: "https://example.test/obs", title: "Observatory", text: "The observatory opens at 09:30. It closes at 18:00."))
        for _ in 0..<400 where askService.isLoading {
            clock.advance(by: 0.1)
            await Task.yield()
        }
        expect(askService.messages.last?.answer?.text == "It opens at 09:30." && askService.messages.last?.answer?.hasVerifiedQuote == true,
               "Ask on Page verified quote and parsed streamed answer after overflow retry")
        expect(askService.ask("Summarize this page", language: "English"), "Ask on Page accepted summary follow-up")
        browsers.reply(AskOnPagePrompt.Page(url: "https://example.test/obs", title: "Observatory", text: "The observatory opens at 09:30. It closes at 18:00."))
        for _ in 0..<400 where askService.isLoading {
            clock.advance(by: 0.1)
            await Task.yield()
        }
        expect(askService.messages.last?.answer?.text.contains("Point one") == true, "Ask on Page streamed summary points")

        // 7. Instant Links
        InstantLinksService.shared.prewarm(store)
        InstantLinksService.shared.run(phrase: "coffee", space: sid, engine: ChromiumSearchEngine(.google), store: store, host: .init(windowID: store.activeWindowID, load: { _ in }))
        for _ in 0..<200 where !InstantLinksService.shared.pending(in: sid).isEmpty {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(5))
        }
        expect(InstantLinksService.shared.pending(in: sid).isEmpty, "Instant Links finished with local endpoint")
        expect(store.allTabs().contains { $0.tab?.url == "https://example.test/one" }, "Instant Links opened search result tab")

        // 8. API key update, Ask on Page plain streaming & 401 failureText, and fallback paths on HTTP 500
        let errServer = HarnessMockServer { req in
            if req.path == "/auth/v1/chat/completions" {
                return .json(401, #"{"error":{"message":"invalid token"}}"#)
            }
            return .json(500, #"{"error":{"message":"server error"}}"#)
        }
        defer { errServer.stop() }

        // Direct plain-form stream against our good server
        let plainFitted = try await AskOnPagePrompt.fit(
            page: AskOnPagePrompt.Page(url: "https://example.test/obs", title: "Obs", text: "The observatory opens at 09:30."),
            question: "Summarize", language: "English", currentDate: "Dec 3, 2026", form: .plain
        )!
        // Use Anthropic endpoint briefly for plain text stream
        store.settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .anthropicCompatible, baseURL: "http://127.0.0.1:\(server.port)", model: "local-claude")
        TidyTabsService.shared.applySettings(store.settings, apiKey: "anth-key")
        let plainDraft = try await AskOnPageLocalModel.stream(plainFitted) { _ in }
        expect(plainDraft.answer == nil || !(plainDraft.answer ?? "").isEmpty, "plain stream completed")

        // 401 maps to .unavailable with local-model failureText
        store.settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "http://127.0.0.1:\(errServer.port)/auth/v1", model: "qwen3:8b")
        TidyTabsService.shared.applySettings(store.settings, apiKey: "bad")
        TidyTabsService.shared.applyAPIKey("bad-2")
        expect(askService.ask("Any question?", language: "English"), "Ask on Page starts against 401 endpoint")
        browsers.reply(AskOnPagePrompt.Page(url: "https://example.test/obs", title: "Obs", text: "Body"))
        for _ in 0..<200 where askService.isLoading {
            clock.advance(by: 0.1)
            await Task.yield()
        }
        expect(askService.failureText == "The local model isn’t available right now.", "local unavailable failure text avoids Apple Intelligence wording (got \(askService.failureText ?? "nil"))")

        // Instant Links falls back cleanly on HTTP 500, Tidy Downloads returns nil on HTTP 500
        store.settings.maxLocalEndpoint = MaxLocalEndpointConfig(format: .openAICompatible, baseURL: "http://127.0.0.1:\(errServer.port)/v1", model: "qwen3:8b")
        TidyTabsService.shared.applySettings(store.settings, apiKey: "")
        let failedDL = dlService.finished(99, path: srcFile.path, downloadURL: "https://example.test/fail.pdf",
                                          window: store.activeWindowID, store: store, ownerEligible: { true }, moved: { _ in })
        await failedDL?.value
        InstantLinksService.shared.run(phrase: "tea", space: sid, engine: ChromiumSearchEngine(.google), store: store, host: .init(windowID: store.activeWindowID, load: { _ in }))
        for _ in 0..<200 where !InstantLinksService.shared.pending(in: sid).isEmpty {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(5))
        }
        expect(InstantLinksService.shared.pending(in: sid).isEmpty, "Instant Links recovered via fallback plan on HTTP 500")
    }
}

private final class HarnessMockServer: @unchecked Sendable {
    struct Request { let path: String; let headers: [String: String]; let body: String }
    struct Reply {
        let status: Int; let headers: [String: String]; let body: Data
        static func json(_ s: Int, _ b: String) -> Reply { .init(status: s, headers: ["Content-Type": "application/json"], body: Data(b.utf8)) }
        static func sse(_ e: [String]) -> Reply { .init(status: 200, headers: ["Content-Type": "text/event-stream"], body: Data((e.joined(separator: "\n\n") + "\n\n").utf8)) }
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
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(sock, $0, size) == 0 && listen(sock, 16) == 0 && getsockname(sock, $0, &size) == 0 }
        }
        precondition(ok)
        self.fd = sock
        self.port = UInt16(bigEndian: addr.sin_port)
        Thread.detachNewThread { [self] in
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { if lock.withLock({ stopped }) { break }; continue }
                serve(c)
            }
        }
    }
    func stop() { lock.withLock { stopped = true }; close(fd) }
    private func serve(_ c: Int32) {
        defer { close(c) }
        var got = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        let sep = Data("\r\n\r\n".utf8)
        while got.range(of: sep) == nil {
            let n = read(c, &buffer, buffer.count); guard n > 0 else { return }
            got.append(contentsOf: buffer[..<n])
        }
        guard let hr = got.range(of: sep) else { return }
        let lines = String(decoding: got[..<hr.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            if let col = l.firstIndex(of: ":") {
                headers[l[..<col].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: col)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let len = Int(headers["content-length"] ?? "") ?? 0
        var body = Data(got[hr.upperBound...])
        while body.count < len {
            let n = read(c, &buffer, min(buffer.count, len - body.count)); guard n > 0 else { break }
            body.append(contentsOf: buffer[..<n])
        }
        let req = Request(path: path, headers: headers, body: String(decoding: body.prefix(len), as: UTF8.self))
        lock.withLock { requests.append(req) }
        let reply = handler(req)
        var head = "HTTP/1.1 \(reply.status) OK\r\n" + reply.headers.map { "\($0.key): \($0.value)\r\n" }.joined()
        head += "Content-Length: \(reply.body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8); out.append(reply.body)
        out.withUnsafeBytes { ptr in
            var sent = 0
            while sent < ptr.count {
                let n = write(c, ptr.baseAddress! + sent, ptr.count - sent); guard n > 0 else { return }; sent += n
            }
        }
    }
}
