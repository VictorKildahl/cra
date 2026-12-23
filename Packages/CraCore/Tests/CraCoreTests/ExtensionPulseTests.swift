import CraCore
import Foundation
import Testing

/// #1766: every page of a profile waited for its first answer while one renderer used a whole core for hours, and
/// neither the log nor Export Diagnostics said whether that was an extension, or which.
struct ExtensionPulseTests {
    private static let ubo = "cjpalhdlnbpafiamejdnhcphjbkeiagm"

    @Test(.bug("https://github.com/crabrowser/cra/issues/1766"))
    func onlyExtensionsBackgroundsAreAsked() {
        let infos: [[String: Any]] = [
            ["targetId": "A", "type": "page", "url": "https://example.com/"],
            ["targetId": "B", "type": "background_page", "url": "chrome-extension://\(Self.ubo)/background.html", "browserContextId": "work"],
            ["targetId": "C", "type": "service_worker", "url": "chrome-extension://aeblfdkhhhdcdjpifhhbdiojplfjncoa/background.js"],
            // A site's own worker, an extension's popup and a target without an address are none.
            ["targetId": "D", "type": "service_worker", "url": "https://example.com/sw.js"],
            ["targetId": "E", "type": "page", "url": "chrome-extension://\(Self.ubo)/popup.html"],
            ["targetId": "F", "type": "background_page"],
            ["type": "background_page", "url": "chrome-extension://\(Self.ubo)/background.html"],
        ]
        #expect(ExtensionPulse.targets(in: infos) == [
            .init(targetID: "B", extensionID: Self.ubo, kind: .backgroundPage, contextID: "work"),
            .init(targetID: "C", extensionID: "aeblfdkhhhdcdjpifhhbdiojplfjncoa", kind: .serviceWorker),
        ])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1766"))
    func theLineSaysWhichExtensionDidNotAnswer() {
        let page = ExtensionPulse.Target(targetID: "B", extensionID: Self.ubo, kind: .backgroundPage)
        #expect(ExtensionPulse.line(page, name: "uBlock Origin", answer: .none)
            == "extension uBlock Origin [\(Self.ubo)] background page: no answer in 3 s (busy or hung)")
        #expect(ExtensionPulse.line(page, name: "uBlock Origin", answer: .answered(ms: 4))
            == "extension uBlock Origin [\(Self.ubo)] background page: answered in 4 ms")
        let worker = ExtensionPulse.Target(targetID: "C", extensionID: "abc", kind: .serviceWorker)
        #expect(ExtensionPulse.line(worker, name: nil, answer: .failed("No target"))
            == "extension [abc] service worker: couldn't be asked (No target)")
    }

    /// A slow page a moment before had every extension answering; the next one, held by an extension, was never checked.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1766"))
    func onlyACheckThatFoundOneHoldsTheNextBack() {
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        var turns = ExtensionPulse.Turns()
        var began = [turns.begin(at: start), turns.begin(at: start.addingTimeInterval(1))]
        #expect(began == [true, false], "one at a time")
        turns.end(foundOne: false, at: start.addingTimeInterval(3))
        began = [turns.begin(at: start.addingTimeInterval(4))]
        #expect(began == [true])
        turns.end(foundOne: true, at: start.addingTimeInterval(7))
        began = [turns.begin(at: start.addingTimeInterval(66)), turns.begin(at: start.addingTimeInterval(67))]
        #expect(began == [false, true])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1766"))
    func anExtensionProcessesShareOfACoreIsMeasuredWhileTheyAreAsked() {
        func reading(_ pid: Int32, _ cpuNs: UInt64?, mb: Int64 = 100) -> PerfProcessReading {
            PerfProcessReading(pid: pid, kind: .renderer, cpuNs: cpuNs, footprintBytes: mb << 20, diskReadBytes: 0, diskWriteBytes: 0, wakeups: 0)
        }
        let before = [reading(7, 5_000_000_000), reading(8, 1_000_000_000), reading(9, 0)]
        // 10 started in between, 9 ended.
        let after = [reading(8, 1_030_000_000), reading(7, 8_000_000_000, mb: 640), reading(10, 50_000_000)]
        #expect(PerfProcessReading.lines(before: before, after: after, seconds: 3) == [
            "process 7: 100 % of a core, 8 s in all, 640 MB",
            "process 8: 1 % of a core, 1 s in all, 100 MB",
        ])
        #expect(PerfProcessReading.lines(before: before, after: after, seconds: 0).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1766"))
    func onlyAnExtensionThatAnswersForRequestsCanHoldAPage() {
        #expect(ExtensionPulse.canHoldPages(manifest: ["manifest_version": 2, "permissions": ["webRequest", "webRequestBlocking"]]))
        #expect(ExtensionPulse.canHoldPages(manifest: ["manifest_version": 2, "permissions": [["usbDevices": []], "webRequestBlocking"]]))
        #expect(!ExtensionPulse.canHoldPages(manifest: ["manifest_version": 2, "permissions": ["webRequest", "tabs"]]), "it only watches")
        #expect(!ExtensionPulse.canHoldPages(manifest: ["manifest_version": 3, "permissions": ["webRequestBlocking"]]))
        #expect(!ExtensionPulse.canHoldPages(manifest: nil))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1766"))
    func aHungExtensionThatHoldsThePageIsRestartedOnce() {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        let hung = ExtensionPulse.Target(targetID: "B", extensionID: Self.ubo, kind: .backgroundPage, contextID: "work")
        func pick(_ restarts: inout ExtensionPulse.Restarts, first: [ExtensionPulse.Target], second: [ExtensionPulse.Target],
                  holders: Set<String> = [Self.ubo], context: String? = "work", profile: String = "Default", after: TimeInterval = 0) -> [String] {
            restarts.pick(first: first, second: second, holders: holders, context: context, profile: profile, at: now.addingTimeInterval(after))
        }
        var restarts = ExtensionPulse.Restarts()
        #expect(pick(&restarts, first: [hung], second: []) == [], "it was busy and came back")
        #expect(pick(&restarts, first: [], second: [hung]) == [], "busy only since a moment ago")
        #expect(pick(&restarts, first: [hung], second: [hung], holders: []) == [], "it can't hold a page")
        #expect(pick(&restarts, first: [hung], second: [hung], context: "home") == [], "another profile's copy")
        var worker = hung
        worker.kind = .serviceWorker
        #expect(pick(&restarts, first: [worker], second: [worker]) == [])

        #expect(pick(&restarts, first: [hung], second: [hung]) == [Self.ubo])
        #expect(pick(&restarts, first: [hung], second: [hung], after: 599) == [], "it hung again")
        #expect(pick(&restarts, first: [hung], second: [hung], profile: "Profile 1", after: 599) == [Self.ubo], "each profile has its own copy")
        #expect(pick(&restarts, first: [hung], second: [hung], after: 600) == [Self.ubo])

        var incognito = ExtensionPulse.Restarts()
        #expect(pick(&incognito, first: [hung], second: [hung], context: nil) == [Self.ubo])
    }
}
