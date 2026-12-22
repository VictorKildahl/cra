import CraCore
import Observation
import Testing

/// SidebarStore in miniature: one @Observable stored property holding a settings struct.
@Observable @MainActor
private final class Store {
    var settings = Settings()
}

private struct Settings {
    var httpsOnly = false
    var sidebarWidth = 240
}

/// Lets the main-actor tasks Observation's onChange queued run.
@MainActor
private func settle() async {
    for _ in 0..<10 { await Task.yield() }
}

@Observable @MainActor
private final class Counter {
    var value = 0
}

@MainActor
struct ObserveChangesTests {
    /// Why observeChanges exists: watching one field of the struct fires on any settings write.
    /// The HTTPS-only observer re-applied Chromium's preference on every write, including the
    /// ones during shutdown on CEF (CefShutdown, #36).
    @Test func plainTrackingFiresOnAnUnrelatedSettingsWrite() {
        final class Fired: @unchecked Sendable { var value = false }
        let store = Store(), fired = Fired()
        _ = withObservationTracking { store.settings.httpsOnly } onChange: { fired.value = true }
        store.settings.sidebarWidth = 300
        #expect(fired.value)
    }

    /// A closed window's observers held its state for the session and ran at every change.
    @Test func anOwnersObserverEndsWithIt() async {
        final class Owner { let counter: Counter; init(_ c: Counter) { counter = c } }
        let store = Store()
        var counter: Counter? = Counter()
        weak var held = counter
        var owner: Owner? = Owner(counter!)
        weak var heldOwner = owner
        var reads = 0, applied: [Int] = []
        observeChanges(for: owner!, of: { o -> Int in
            reads += 1
            return o.counter.value + (store.settings.httpsOnly ? 100 : 0)
        }, apply: { applied.append($1) })
        counter!.value = 1
        await settle()
        #expect(applied == [0, 1], "it follows changes while its owner lives")
        owner = nil
        counter = nil
        #expect(heldOwner == nil && held == nil, "and holds neither its owner nor what it reads")
        let before = reads
        store.settings.httpsOnly = true
        await settle()
        store.settings.httpsOnly = false
        await settle()
        #expect(reads == before && applied == [0, 1], "nothing runs once the owner is gone")
    }

    @Test func appliesOnceThenOnlyRealChanges() async {
        let store = Store()
        var applied: [Bool] = []
        observeChanges(of: { store.settings.httpsOnly }, apply: { applied.append($0) })
        #expect(applied == [false])

        store.settings.sidebarWidth = 300
        await settle()
        store.settings.httpsOnly = false
        await settle()
        #expect(applied == [false], "unrelated and same-value writes apply nothing")

        store.settings.httpsOnly = true
        await settle()
        #expect(applied == [false, true])

        store.settings.sidebarWidth = 200
        await settle()
        store.settings.httpsOnly = false
        await settle()
        #expect(applied == [false, true, false], "it keeps watching after each change")
    }

    /// A view's own refreshes (hover, timers, scroll) while its observation is armed add no second one: every
    /// `withObservationTracking` stayed registered until its value changed, and SidebarTopBarView's piled up to
    /// millions of tiny allocations over a long session (#1912, PR #1993).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1912"))
    func externalRefreshesDoNotMultiplyObservers() async {
        let model = Counter()
        let gate = ObservationGate()
        var syncs = 0
        var lastSeen = -1
        func sync() {
            syncs += 1
            lastSeen = gate.track({ model.value }) { sync() }
        }

        sync()
        #expect(syncs == 1)
        #expect(lastSeen == 0)

        for _ in 0..<100 { sync() }
        #expect(syncs == 101)

        for i in 1...50 { model.value = i }
        await settle()
        #expect(syncs == 102, "100 external syncs + 50 burst writes coalesce into one async sync")
        #expect(lastSeen == 50)

        for step in 1...10 {
            for _ in 0..<5 { sync() }
            let before = syncs
            model.value = 50 + step
            await settle()
            #expect(syncs == before + 1, "observer count stays strictly 1 across repeated refresh + mutation cycles")
            #expect(lastSeen == 50 + step)
        }
    }

    /// A view that starts reading other objects (a split pane given another tab) observes those, and the observation
    /// it replaced does nothing when it fires (#1912, PR #1993).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1912"))
    func rearmSwitchesDependenciesAndIgnoresStaleCallbacks() async {
        let first = Counter(), second = Counter()
        let gate = ObservationGate()
        var useSecond = false
        var syncs = 0
        var lastSeen = -1
        func sync(rearm: Bool = false) {
            syncs += 1
            lastSeen = gate.track({ useSecond ? second.value : first.value }, rearm: rearm) { sync() }
        }

        sync()
        #expect(syncs == 1)

        useSecond = true
        sync(rearm: true)
        #expect(syncs == 2)

        first.value = 10
        await settle()
        #expect(syncs == 2, "stale callback from replaced observation is dropped")

        second.value = 42
        await settle()
        #expect(syncs == 3)
        #expect(lastSeen == 42)

        first.value = 20
        await settle()
        #expect(syncs == 3)

        second.value = 99
        await settle()
        #expect(syncs == 4)
        #expect(lastSeen == 99)
    }

    /// Scheduled refreshes and a synchronous one after a change make one pass, and observation is armed again after it
    /// (#1912, PR #1993).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1912"))
    func scheduleCoalescesWithMutationsAndSynchronousSync() async {
        let model = Counter()
        let gate = ObservationGate()
        var syncs = 0
        var lastSeen = -1
        func sync() {
            syncs += 1
            lastSeen = gate.track({ model.value }) { sync() }
        }

        sync()
        for _ in 0..<20 { gate.schedule { sync() } }
        await settle()
        #expect(syncs == 2, "20 scheduled syncs coalesce into one")

        model.value = 7
        sync()
        await settle()
        #expect(syncs == 3, "synchronous sync after a mutation cancels the pending async pass")
        #expect(lastSeen == 7)

        model.value = 8
        await settle()
        #expect(syncs == 4, "synchronous sync re-armed observation for subsequent mutations")
        #expect(lastSeen == 8)
    }

    /// A view off screen stops after the first change and catches up with the latest value when it shows (#1077, #1912).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1912"))
    func visibilityPauseAndCatchUp() async {
        let model = Counter()
        let gate = ObservationGate()
        var visible = true
        var stale = false
        var syncs = 0
        var lastSeen = -1
        func sync() {
            syncs += 1
            lastSeen = gate.track({ model.value }) {
                guard visible else { stale = true; return }
                sync()
            }
        }

        sync()
        visible = false
        model.value = 1
        await settle()
        #expect(syncs == 1)
        #expect(stale)

        model.value = 2
        await settle()
        #expect(syncs == 1)

        visible = true
        stale = false
        sync()
        #expect(syncs == 2)
        #expect(lastSeen == 2)

        model.value = 3
        await settle()
        #expect(syncs == 3)
        #expect(lastSeen == 3)
    }
}
