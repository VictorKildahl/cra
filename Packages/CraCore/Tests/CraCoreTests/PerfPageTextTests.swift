import Foundation
import Testing
@testable import CraCore

/// The Performance page in another language (#2486): everything on it goes through L10n, while the report behind it,
/// which is exported and pasted into issues, stays in English.
struct PerfPageTextTests {
    static let pseudo = L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])

    /// A session where every rule has something to say.
    static func state() -> PerfState {
        var s = PerfState()
        s.count(.rendererTerminated, key: "out of memory", at: 10, site: "example.com")
        s.count(.rendererUnresponsive, key: "", at: 20)
        s.count(.runawaySlept, key: "14.0 GB", at: 30, site: "x.com")
        return s
    }

    static func report(_ change: (inout PerfReport) -> Void = { _ in }) -> PerfReport {
        var r = state().report(generatedAt: PerfStateTests.start, session: PerfStateTests.session(), selfCost: PerfSelfCost())
        r.session.previous = PerfPreviousSession(id: "x", launch: 1, startedAt: PerfStateTests.start, craVersion: "1.0.3",
                                                 abnormal: true, endedAt: nil)
        r.mainThread.freezes = 40
        r.mainThread.longFreezes = 2
        r.mainThread.hangs = 1
        r.mainThread.longestFreezeMs = 2600
        r.mainThread.outsideFreezes = 3
        r.mainThread.longestPassMs = 3100
        r.mainThread.longestPassMode = "modal"
        r.selfCost.cpuPct = 0.145
        r.idle = PerfReport.Idle(samples: 24, cpuPct: 31)
        r.system = PerfSystemSample(cpuPct: 90, memoryPressure: .critical, thermalState: "serious", lowPowerMode: true,
                                    freeDiskBytes: 1 << 30)
        r.processes = [PerfProcessGroup(kind: .renderer, count: 30, footprintBytes: 9 << 30)]
        change(&r)
        return r
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2486")) func everyFindingIsShownInCrasLanguage() {
        let variants = [Self.report(), Self.report {
            $0.mainThread.hangs = 0
            $0.mainThread.longestPassMs = 0
            $0.system?.memoryPressure = .warning
            $0.tabs.latest = PerfTabCounts(tabs: 9, live: 1, visible: 1, slept: 8, incognito: 0, windows: 1)
            $0.events = [PerfEvent(at: 30, kind: "runaway", detail: "14.0 GB")]
        }]
        for r in variants {
            let shown = L10n.using(Self.pseudo) { PerfInsights.shown(r) }
            #expect(shown.count == 14)
            #expect(L10nPseudo.untranslated(shown.flatMap { [$0.title, $0.detail] }) == [])
            #expect(shown.map(\.id) == PerfInsights.evaluate(r).map(\.id))
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2486")) func theExportAndCopySummaryStayEnglish() {
        let english = Self.report { $0.insights = PerfInsights.evaluate($0) }
        L10n.using(Self.pseudo) {
            let r = Self.report { $0.insights = PerfInsights.evaluate($0) }
            #expect(r.insights == english.insights)
            #expect(PerfSummary.text(r) == PerfSummary.text(english))
            // The report the recorder makes has its findings in it already.
            let made = Self.state().report(generatedAt: PerfStateTests.start, session: PerfStateTests.session(), selfCost: PerfSelfCost())
            #expect(made.insights.first { $0.id == "renderer-crashes" }?.title == "1 page stopped (“Aw, Snap!”)")
        }
        #expect(PerfSummary.text(english).contains("• Cra froze 2 times for a second or more"))
    }

    static func stall(_ mode: String, _ kind: PerfStall.Kind = .stall, freeze: Bool = false, marks: [String] = []) -> PerfStall {
        PerfStall(at: 1, ms: 1500, kind: kind, mode: mode, freeze: freeze, marks: marks, site: nil)
    }

    static func event(_ kind: String, _ detail: String) -> PerfEvent { PerfEvent(at: 1, kind: kind, detail: detail) }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2486")) func eventsReadAsBeforeInEnglish() {
        #expect(PerfPageText.title(Self.stall("default", freeze: true)) == "Stall 1.5 s")
        #expect(PerfPageText.title(Self.stall("default", .hang, freeze: true)) == "Freeze 1.5 s")
        #expect(["tracking", "modal", "launch", "other"].map { PerfPageText.title(Self.stall($0)) }
            == ["Busy tracking loop 1.5 s", "Busy modal loop 1.5 s", "Busy launch loop 1.5 s", "Busy other loop 1.5 s"])
        #expect(PerfPageText.detail(Self.stall("modal", marks: ["a", "b"])) == "after a → b")
        #expect(PerfPageText.detail(Self.stall("modal")) == "")
        #expect(PerfPageText.pass(3100, mode: "modal") == "3.1 s (modal)")
        #expect(PerfPageText.pass(3100, mode: nil) == "3.1 s")
        for end in PerfCounter.pageCrashes.union(["unresponsive", "responsive again", "something new"]) {
            #expect(PerfPageText.title(Self.event("renderer", end)) == "Page process \(end)")
        }
        #expect(PerfPageText.title(Self.event("load", "error -105")) == "Load failed (error -105)")
        #expect(PerfPageText.title(Self.event("load", "-105")) == "Load failed (-105)")
    }

    /// It read "Load failed (14.0 GB)".
    @Test(.bug("https://github.com/crabrowser/cra/issues/2486")) func aTabPutToSleepForItsMemoryIsNotAFailedLoad() {
        #expect(PerfPageText.title(Self.event("runaway", "14.0 GB")) == "Tab put to sleep, it used too much memory (14.0 GB)")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2486")) func eventsAndStatesAreShownInCrasLanguage() {
        let lines = L10n.using(Self.pseudo) {
            ["tracking", "modal", "launch", "other"].map { PerfPageText.title(Self.stall($0)) }
                + [PerfPageText.title(Self.stall("default", freeze: true)), PerfPageText.title(Self.stall("default", .hang, freeze: true)),
                   PerfPageText.detail(Self.stall("modal", marks: ["a"]))]
                + ["tracking", "modal", "launch", "default", "common"].map(PerfPageText.loop)
                + PerfCounter.pageCrashes.union(["unresponsive", "responsive again", "something new"])
                    .map { PerfPageText.title(Self.event("renderer", $0)) }
                + [Self.event("runaway", "14.0 GB"), Self.event("load", "error -105"), Self.event("load", "-105")].map(PerfPageText.title)
                + PerfProcessKind.allCases.filter { $0 != .browser }.map(PerfPageText.name)
                + [PerfSystemSample.Pressure.normal, .warning, .critical, .unknown].map(PerfPageText.name)
                + ["nominal", "fair", "serious", "critical", "unknown"].map(PerfPageText.temperature)
        }
        #expect(L10nPseudo.untranslated(lines) == [])
        #expect(PerfPageText.name(PerfProcessKind.browser) == "Cra")
        #expect(PerfPageText.name(PerfSystemSample.Pressure.warning) == "Warning")
        #expect(PerfPageText.temperature("nominal") == "Nominal")
    }
}
