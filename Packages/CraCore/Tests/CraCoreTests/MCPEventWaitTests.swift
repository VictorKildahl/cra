import CraCore
import Foundation
import Testing

@Suite("page_wait event=…")
struct MCPEventWaitTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    private func log(_ console: inout MCPConsoleLog, _ text: String, level: String = "log", at seconds: Double, arrived: Double? = nil) {
        _ = console.recordConsoleAPI(["type": level, "args": [["type": "string", "value": text]],
                                      "timestamp": at(seconds).timeIntervalSince1970 * 1000], now: at(arrived ?? seconds))
    }

    private func request(_ network: inout MCPNetworkLog, _ id: String, _ url: String, at seconds: Double) {
        network.recordEvent(method: "Network.requestWillBeSent",
                            params: ["requestId": id, "type": "Fetch", "request": ["url": url, "method": "GET", "headers": [:]]], now: at(seconds))
    }

    private func respond(_ network: inout MCPNetworkLog, _ id: String, mime: String = "application/json", at seconds: Double) {
        network.recordEvent(method: "Network.responseReceived",
                            params: ["requestId": id, "response": ["status": 200, "mimeType": mime, "headers": [:]]], now: at(seconds))
    }

    private func finish(_ network: inout MCPNetworkLog, _ id: String, at seconds: Double) {
        network.recordEvent(method: "Network.loadingFinished", params: ["requestId": id], now: at(seconds))
    }

    @Test func consoleCountsFromTheLastActionAndReportsEachOnce() throws {
        var console = MCPConsoleLog()
        log(&console, "saved before", at: -1)
        log(&console, "Saved one", at: 1)
        log(&console, "saved two", at: 2)
        var window = MCPEventWait.Window(since: start)
        let first = try #require(console.first(in: window, level: "all", match: "saved"))
        #expect(first.entry["text"] as? String == "Saved one")
        window.report(.console, id: first.id)
        let second = try #require(console.first(in: window, level: "all", match: "SAVED"))
        #expect(second.entry["text"] as? String == "saved two")
        window.report(.console, id: second.id)
        #expect(console.first(in: window, level: "all", match: "saved") == nil)
    }

    /// Turning the console on replays what Chromium kept: it all arrives now, but only some of it is new.
    @Test func replayedMessagesKeepTheTimeTheyWereLogged() throws {
        var console = MCPConsoleLog()
        log(&console, "from page load", at: -30, arrived: 5)
        log(&console, "from the click", at: 1, arrived: 5)
        let found = try #require(console.first(in: .init(since: start), level: "all", match: nil))
        #expect(found.entry["text"] as? String == "from the click")
    }

    @Test func consoleLevelsAreThoseOfPageConsole() throws {
        var console = MCPConsoleLog()
        log(&console, "note", at: 1)
        log(&console, "careful", level: "warning", at: 2)
        _ = console.recordException(["exceptionDetails": ["text": "Uncaught", "exception": ["type": "string", "value": "boom"]]], now: at(3))
        let window = MCPEventWait.Window(since: start)
        #expect(try #require(console.first(in: window, level: "warning", match: nil)).entry["text"] as? String == "careful")
        #expect(try #require(console.first(in: window, level: "error", match: nil)).entry["level"] as? String == "error")
    }

    @Test func aResponseCountsWhenItIsAllThere() throws {
        var network = MCPNetworkLog()
        _ = network.beginCapture()
        request(&network, "a", "https://example.com/api/items", at: 1)
        let window = MCPEventWait.Window(since: start)
        #expect(network.firstResponse(in: window, match: nil) == nil)
        respond(&network, "a", at: 2)
        #expect(network.firstResponse(in: window, match: nil) == nil, "its body isn't there yet")
        finish(&network, "a", at: 3)
        let found = try #require(network.firstResponse(in: window, match: "/API/items"))
        #expect(found.entry["status"] as? String == "200")
        #expect(found.entry["id"] as? Int == found.id)
        #expect(network.firstResponse(in: window, match: "/other") == nil)
    }

    /// Two answers to one click: waiting for the later one first must not lose the earlier one.
    @Test func waitingForOneResponseKeepsTheOthers() throws {
        var network = MCPNetworkLog()
        _ = network.beginCapture()
        for (id, end) in [("a", 5.0), ("b", 3.0)] {
            request(&network, id, "https://example.com/\(id)", at: 1)
            respond(&network, id, at: 2)
            finish(&network, id, at: end)
        }
        var window = MCPEventWait.Window(since: start)
        let any = try #require(network.firstResponse(in: window, match: nil))
        #expect(any.entry["url"] as? String == "https://example.com/b", "the earliest to arrive")
        let a = try #require(network.firstResponse(in: window, match: "/a"))
        window.report(.response, id: a.id)
        #expect(try #require(network.firstResponse(in: window, match: nil)).id == any.id)
    }

    @Test func aRequestSentBeforeTheActionCountsWhenItsAnswerComesAfter() {
        var network = MCPNetworkLog()
        _ = network.beginCapture()
        request(&network, "slow", "https://example.com/slow", at: -5)
        finish(&network, "slow", at: 1)
        request(&network, "old", "https://example.com/old", at: -5)
        finish(&network, "old", at: -4)
        let window = MCPEventWait.Window(since: start)
        #expect(network.firstResponse(in: window, match: "/slow") != nil)
        #expect(network.firstResponse(in: window, match: "/old") == nil)
    }

    @Test func aFailedRequestCountsAndACancelledOneDoesNot() throws {
        var network = MCPNetworkLog()
        _ = network.beginCapture()
        request(&network, "typed", "https://example.com/search?q=c", at: 1)
        network.recordEvent(method: "Network.loadingFailed", params: ["requestId": "typed", "canceled": true, "errorText": "net::ERR_ABORTED"], now: at(2))
        let window = MCPEventWait.Window(since: start)
        #expect(network.firstResponse(in: window, match: "/search") == nil)
        request(&network, "down", "https://example.com/search?q=cra", at: 3)
        network.recordEvent(method: "Network.loadingFailed", params: ["requestId": "down", "errorText": "net::ERR_FAILED"], now: at(4))
        #expect(try #require(network.firstResponse(in: window, match: "/search")).entry["state"] as? String == "failed")
    }

    @Test func anEventStreamCountsWhenItBegins() {
        var network = MCPNetworkLog()
        _ = network.beginCapture()
        request(&network, "s", "https://example.com/live", at: 1)
        respond(&network, "s", mime: "text/event-stream", at: 2)
        #expect(network.firstResponse(in: .init(since: start), match: "/live") != nil)
    }

    @Test func matchCannotProbeForASecretInAURL() {
        var network = MCPNetworkLog()
        _ = network.beginCapture()
        request(&network, "a", "https://example.com/cb?token=hunter2", at: 1)
        finish(&network, "a", at: 2)
        let window = MCPEventWait.Window(since: start)
        #expect(network.firstResponse(in: window, match: "hunter2") == nil)
        #expect(network.firstResponse(in: window, match: "/cb") != nil)
    }

    @Test func downloadsTellOnlyHowTheyEnded() throws {
        var endings = MCPDownloadEndings()
        endings.record(id: 1, state: .complete, at: at(-1))
        endings.record(id: 2, state: .inProgress, at: at(1))
        var window = MCPEventWait.Window(since: start)
        #expect(endings.first(in: window) == nil)
        endings.record(id: 2, state: .complete, at: at(2))
        endings.record(id: 2, state: .complete, at: at(3))
        let done = try #require(endings.first(in: window))
        #expect(done.status == "completed" && done.at == at(2))
        window.report(.download, id: done.id)
        #expect(endings.first(in: window) == nil)
        endings.record(id: 3, state: .cancelled, at: at(4))
        #expect(endings.first(in: window)?.status == "cancelled")
    }

    @Test func aResumedDownloadHasNotEnded() {
        var endings = MCPDownloadEndings()
        endings.record(id: 7, state: .interrupted, at: at(1))
        #expect(endings.first(in: .init(since: start))?.status == "failed")
        endings.record(id: 7, state: .inProgress, at: at(2))
        #expect(endings.first(in: .init(since: start)) == nil)
        endings.record(id: 7, state: .complete, at: at(3))
        #expect(endings.first(in: .init(since: start))?.status == "completed")
    }

    @Test func dialogsMatchTheirMessage() {
        #expect(MCPEventWait.matches(dialog: ["type": "confirm", "message": "Delete it?"], match: "delete"))
        #expect(!MCPEventWait.matches(dialog: ["type": "confirm", "message": "Delete it?"], match: "save"))
        #expect(MCPEventWait.matches(dialog: ["type": "alert", "message": ""], match: nil))
    }

    @Test func actionsStartAWindowAndReadingDoesNot() {
        for tool in ["page_click", "page_type", "page_navigate", "page_history", "page_evaluate", "page_dialog", "page_download"] {
            #expect(MCPEventWait.startsWindow(tool), "\(tool)")
        }
        for tool in ["page_wait", "page_read", "page_snapshot", "page_console", "page_network", "page_screenshot", "tab_show"] {
            #expect(!MCPEventWait.startsWindow(tool), "\(tool)")
        }
    }

    @Test func argumentsThatDoNotGoTogetherAreRefused() {
        func problem(_ arguments: [String: Any]) -> String? {
            MCPProtocol.problem(name: "page_wait", arguments: arguments.merging(["tabId": "id"]) { a, _ in a })
        }
        for kind in MCPEventWait.Kind.allCases { #expect(problem(["event": kind.rawValue, "timeoutMs": 0]) == nil) }
        #expect(problem(["event": "console", "level": "error", "match": "boom"]) == nil)
        #expect(problem(["event": "banana"])?.contains("event must be one of console, response, dialog, download, closed") == true)
        #expect(problem(["event": "console", "text": "Done"])?.contains("event doesn't go with") == true)
        #expect(problem(["match": "x"]) == "match needs event.")
        #expect(problem(["level": "error"]) == "level needs event=console.")
        #expect(problem(["event": "response", "level": "error"]) == "level needs event=console.")
        #expect(problem(["event": "download", "match": "report"]) == "match goes with event=console, response or dialog.")
        #expect(problem(["event": "closed", "match": "x"]) == "match goes with event=console, response or dialog.")
        #expect(problem(["event": "console", "match": "  "]) == "match must not be empty.")
        #expect(problem(["event": "console", "match": String(repeating: "a", count: 513)]) == "match must be at most 512 bytes.")
    }

    @Test func aTimeoutSaysWhatDidNotComeAndWhenItCouldNotHaveSeenIt() throws {
        let plain = MCPEventWait.timedOut(.response, captureStarted: false)
        #expect(plain["isError"] as? Bool == true)
        let structured = try #require(plain["structuredContent"] as? [String: Any])
        #expect((structured["wait"] as? [String: String])?["unmet"] == "event")
        #expect((structured["error"] as? [String: Any])?["code"] as? String == "timed_out")
        #expect(!MCPEventWait.timeoutMessage(.response, captureStarted: false).contains("Capture started"))
        #expect(MCPEventWait.timeoutMessage(.response, captureStarted: true).contains("an earlier response wasn't seen"))
        #expect(!MCPEventWait.timeoutMessage(.console, captureStarted: true).contains("Capture started"), "the console replays")
        for kind in MCPEventWait.Kind.allCases { #expect(MCPEventWait.timeoutMessage(kind, captureStarted: false).hasPrefix("Wait timed out; ")) }
    }
}
