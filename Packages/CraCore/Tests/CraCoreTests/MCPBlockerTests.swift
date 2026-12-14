import CraCore
import Foundation
import Testing

struct MCPBlockerTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1659"))
    func externalAppBlockerDictionaryRedactsDetailsAndID() {
        let blocker = MCPBlocker(kind: .externalApp, state: .blocked, scheme: "mailto:")
        let dict = blocker.dictionary
        #expect(dict["kind"] as? String == "external_app")
        #expect(dict["state"] as? String == "blocked")
        #expect(dict["scheme"] as? String == "mailto:")
        #expect(dict["id"] == nil)
        #expect(MCPBlocker.sanitizeScheme("MAILTO:secret@example.com?subject=pw") == "mailto:")
        #expect(MCPBlocker.sanitizeScheme("not a scheme") == nil)
    }

    @Test func storeQueuesSamePagePromptsFIFOAndPromotesWithoutOverwriting() {
        var store = MCPBlockerStore<String>()
        let first = MCPBlocker(kind: .permission, state: .waiting, origin: "example.com", detail: "camera")
        let token1 = store.set(first, for: "tab1")
        #expect(store.current(for: "tab1")?.id == token1)

        // Second waiting prompt on the same page MUST queue behind first, never overwrite it.
        let second = MCPBlocker(kind: .permission, state: .waiting, origin: "example.com", detail: "notifications")
        let token2 = store.set(second, for: "tab1")
        #expect(token1 != token2)
        #expect(store.current(for: "tab1")?.id == token1)
        #expect(store.current(for: "tab1")?.detail == "camera")

        // Allowing/clearing first promotes second.
        store.clear(for: "tab1", token: token1)
        #expect(store.current(for: "tab1")?.id == token2)
        #expect(store.current(for: "tab1")?.detail == "notifications")

        // Late stale callback for token1 cannot clear or overwrite token2.
        store.clear(for: "tab1", token: token1)
        store.finish(for: "tab1", token: token1, state: .denied)
        #expect(store.current(for: "tab1")?.id == token2)
        #expect(store.current(for: "tab1")?.state == .waiting)

        // Denying second transitions to terminal denied state.
        store.finish(for: "tab1", token: token2, state: .denied)
        #expect(store.current(for: "tab1")?.id == token2)
        #expect(store.current(for: "tab1")?.state == .denied)
    }

    @Test func storeHandlesOutOfOrderWithdrawalAndNavigationCloseWithoutReplay() {
        var store = MCPBlockerStore<String>()
        let t1 = store.set(MCPBlocker(kind: .permission, state: .waiting, detail: "camera"), for: "tab1")
        let t2 = store.set(MCPBlocker(kind: .bubble, state: .waiting, detail: "toolbar_bubble"), for: "tab1")

        // Withdraw queued t2 out of order: t1 remains active, late finish(t2) is ignored.
        store.clear(for: "tab1", token: t2)
        store.finish(for: "tab1", token: t2, state: .cancelled)
        #expect(store.current(for: "tab1")?.id == t1)

        // Re-enqueue t3, then main-frame navigation clears everything and blocks late callbacks/replay.
        let t3 = store.set(MCPBlocker(kind: .permission, state: .waiting, detail: "location"), for: "tab1")
        store.didNavigate(for: "tab1", isMainFrame: false)
        #expect(store.current(for: "tab1")?.id == t1)
        store.didNavigate(for: "tab1", isMainFrame: true)
        #expect(store.current(for: "tab1") == nil)

        store.finish(for: "tab1", token: t1, state: .denied)
        store.finish(for: "tab1", token: t3, state: .denied)
        #expect(store.current(for: "tab1") == nil)

        // Closing/removing tab removes active and terminal blockers without replaying or touching other tabs.
        let keep = store.set(MCPBlocker(kind: .permission, state: .waiting, detail: "microphone"), for: "tab2")
        let doomed = store.set(MCPBlocker(kind: .externalApp, state: .blocked, scheme: "mailto:"), for: "tab1")
        store.remove(for: "tab1")
        store.finish(for: "tab1", token: doomed, state: .denied)
        #expect(store.current(for: "tab1") == nil)
        #expect(store.current(for: "tab2")?.id == keep)
    }

    @Test func resolvesUniqueHostOwnerAcrossSplitPanesAndRejectsAmbiguity() {
        final class FakeOwner: Equatable {
            let name: String
            init(_ name: String) { self.name = name }
            static func == (lhs: FakeOwner, rhs: FakeOwner) -> Bool { lhs === rhs }
        }
        final class HostMarker {}

        let hostA = HostMarker(), hostB = HostMarker(), hostOther = HostMarker()
        let ownerA = FakeOwner("paneA"), ownerB = FakeOwner("paneB")
        let candidates: [(owner: FakeOwner, hostID: ObjectIdentifier?)] = [
            (ownerA, ObjectIdentifier(hostA)),
            (ownerB, ObjectIdentifier(hostB))
        ]

        #expect(MCPBlocker.resolveUniqueHostOwner(hostID: ObjectIdentifier(hostA), candidates: candidates) == ownerA)
        #expect(MCPBlocker.resolveUniqueHostOwner(hostID: ObjectIdentifier(hostB), candidates: candidates) == ownerB)
        #expect(MCPBlocker.resolveUniqueHostOwner(hostID: ObjectIdentifier(hostOther), candidates: candidates) == nil)

        let duplicateCandidates: [(owner: FakeOwner, hostID: ObjectIdentifier?)] = [
            (ownerA, ObjectIdentifier(hostA)),
            (ownerB, ObjectIdentifier(hostA))
        ]
        #expect(MCPBlocker.resolveUniqueHostOwner(hostID: ObjectIdentifier(hostA), candidates: duplicateCandidates) == nil)
    }

    @MainActor @Test func bubbleTrackerWeaklyHoldsOwnerAndRemovesObserverOnCloseAndOrderOut() {
        final class DummyOwner {}
        final class DummyWindow {}

        let center = NotificationCenter()
        let noteName = Notification.Name("MCPBlockerTestBubbleWillClose")
        var store = MCPBlockerStore<ObjectIdentifier>()

        weak var weakOwner: DummyOwner?
        let win1 = DummyWindow()
        let win2 = DummyWindow()
        let win3 = DummyWindow()
        var releasedTokens: [UUID] = []

        do {
            let tracker = MCPBubbleBlockerTracker<DummyOwner>(center: center) { owner, token in
                releasedTokens.append(token)
                store.clear(for: ObjectIdentifier(owner), token: token)
            }
            var t1 = UUID()
            autoreleasepool {
                let owner1 = DummyOwner()
                let b1 = MCPBlocker(kind: .bubble, state: .waiting, detail: "toolbar_bubble")
                t1 = store.set(b1, for: ObjectIdentifier(owner1))
                tracker.track(windowID: ObjectIdentifier(win1), owner: owner1, token: t1, closeNotificationName: noteName, closeObject: win1)
                #expect(tracker.activeCount == 1)

                // Posting close clears blocker once and removes observer.
                center.post(name: noteName, object: win1)
                #expect(tracker.activeCount == 0)
                #expect(releasedTokens == [t1])
                #expect(store.current(for: ObjectIdentifier(owner1)) == nil)

                // Duplicate notification after close does nothing.
                center.post(name: noteName, object: win1)
                #expect(releasedTokens == [t1])
            }

            // Verify owner is weakly held WHILE still tracked (before any close/release).
            autoreleasepool {
                let transientOwner = DummyOwner()
                weakOwner = transientOwner
                tracker.track(windowID: ObjectIdentifier(win2), owner: transientOwner, token: UUID(), closeNotificationName: noteName, closeObject: win2)
                #expect(tracker.activeCount == 1)
            }
            #expect(tracker.activeCount == 1)
            #expect(weakOwner == nil)

            // Closing win2 after owner deallocation cleans entry without invoking onRelease on nil owner.
            center.post(name: noteName, object: win2)
            #expect(tracker.activeCount == 0)
            #expect(releasedTokens == [t1])

            let owner3 = DummyOwner()
            let b3 = MCPBlocker(kind: .bubble, state: .waiting, detail: "toolbar_bubble")
            let t3 = store.set(b3, for: ObjectIdentifier(owner3))
            tracker.track(windowID: ObjectIdentifier(win3), owner: owner3, token: t3, closeNotificationName: noteName, closeObject: win3)
            #expect(tracker.activeCount == 1)

            // Explicit release (simulating orderOut) removes observer and clears blocker.
            tracker.release(windowID: ObjectIdentifier(win3))
            #expect(tracker.activeCount == 0)
            #expect(releasedTokens == [t1, t3])
            #expect(store.current(for: ObjectIdentifier(owner3)) == nil)

            // Close notification after explicit release (orderOut) is a no-op because observer was removed.
            center.post(name: noteName, object: win3)
            #expect(releasedTokens.count == 2)
        }
    }

    @MainActor @Test func bubbleTrackerDetachesAuxiliaryObserversOnOrderOutAndPreventsDuplicatesOnReuse() {
        final class DummyOwner {}
        final class DummyWindow {}

        let center = NotificationCenter()
        let willClose = Notification.Name("MCPBlockerTestAuxWillClose")
        let didResize = Notification.Name("MCPBlockerTestAuxDidResize")
        var store = MCPBlockerStore<ObjectIdentifier>()

        let tracker = MCPBubbleBlockerTracker<DummyOwner>(center: center) { owner, token in
            store.clear(for: ObjectIdentifier(owner), token: token)
        }
        let owner = DummyOwner()
        let win = DummyWindow()
        let windowID = ObjectIdentifier(win)
        var resizeHits = 0

        func attachAuxiliary() -> Bool {
            tracker.attachObservers(windowID: windowID, closeNotificationName: willClose, closeObject: win) {
                [center.addObserver(forName: didResize, object: win, queue: .main) { _ in
                    resizeHits += 1
                }]
            }
        }

        // First orderIn: track + attach positioning observers.
        let t1 = store.set(MCPBlocker(kind: .bubble, state: .waiting, detail: "toolbar_bubble"), for: ObjectIdentifier(owner))
        tracker.track(windowID: windowID, owner: owner, token: t1, closeNotificationName: willClose, closeObject: win)
        #expect(tracker.isTracking(windowID: windowID))
        #expect(attachAuxiliary() == true)
        #expect(tracker.hasObservers(windowID: windowID))
        // Duplicate attach while active is a no-op.
        #expect(attachAuxiliary() == false)

        center.post(name: didResize, object: win)
        #expect(resizeHits == 1)

        // Simulate orderOut: releases blocker AND auxiliary didResize/willClose observers.
        tracker.release(windowID: windowID)
        #expect(!tracker.isTracking(windowID: windowID))
        #expect(!tracker.hasObservers(windowID: windowID))
        #expect(store.current(for: ObjectIdentifier(owner)) == nil)

        center.post(name: didResize, object: win)
        #expect(resizeHits == 1)

        // Reuse the same window on a second orderIn: re-attaches once without duplicate observers.
        let t2 = store.set(MCPBlocker(kind: .bubble, state: .waiting, detail: "toolbar_bubble"), for: ObjectIdentifier(owner))
        tracker.track(windowID: windowID, owner: owner, token: t2, closeNotificationName: willClose, closeObject: win)
        #expect(attachAuxiliary() == true)
        #expect(attachAuxiliary() == false)

        center.post(name: didResize, object: win)
        #expect(resizeHits == 2)

        // Closing the window tears down both blocker and auxiliary observers.
        center.post(name: willClose, object: win)
        #expect(tracker.activeCount == 0)
        #expect(!tracker.hasObservers(windowID: windowID))
        #expect(store.current(for: ObjectIdentifier(owner)) == nil)
        center.post(name: didResize, object: win)
        #expect(resizeHits == 2)
    }

    /// Every kind Cra's permission card can ask about has its own word for the agent, so a "download multiple files"
    /// or "lock and use your mouse" card isn't reported as a nameless browser permission.
    @Test func everyPermissionKindTheCardNamesHasAWordForAgents() {
        let named = MCPBlocker.permissionNames.reduce(UInt(0)) { $0 | $1.kind }
        for request in PermissionPrompt.requests { #expect(named & request.kind != 0, "\(request.wants)") }
        #expect(Set(MCPBlocker.permissionNames.map(\.name)).count == MCPBlocker.permissionNames.count)
        #expect(MCPBlocker.permissionDetail(kinds: 1 | 2) == "camera,microphone")
        #expect(MCPBlocker.permissionDetail(kinds: 1 << 14) == "multiple_downloads")
        #expect(MCPBlocker.permissionDetail(kinds: 1 << 16) == "pointer_lock")
        #expect(MCPBlocker.permissionDetail(kinds: 16) == "browser_permission")
        #expect(MCPBlocker.permissionDetail(kinds: 8 | 16) == "notifications,browser_permission")
    }
}
