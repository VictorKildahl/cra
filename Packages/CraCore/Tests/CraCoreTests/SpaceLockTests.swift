import CraCore
import Foundation
import Testing

/// Discussion #929: a space that shows its tabs only after Touch ID or the Mac's password.
struct SpaceLockTests {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let limit = SpaceLockSession.awayLimit

    func space(locked: Bool? = true) -> Space {
        var s = SidebarDocument.fresh().spaces[0]
        s.locked = locked
        return s
    }

    /// A lock is on after every launch, as nothing about being open is saved, and a space without one is never locked.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func startsLocked() {
        #expect(SpaceLockSession().state(of: space()) == .locked)
        #expect(SpaceLockSession().state(of: space(locked: nil)) == .off)
        #expect(SpaceLockSession().state(of: space(locked: false)) == .off)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func opensAndLocksAgain() {
        let a = space(), b = space()
        var s = SpaceLockSession()
        s.unlock(a.id, at: start)
        #expect(s.state(of: a) == .open)
        #expect(s.state(of: b) == .locked)
        s.unlock(b.id, at: start)
        s.lock(a.id)
        #expect(s.state(of: a) == .locked)
        #expect(s.state(of: b) == .open)
        // The Mac slept or its screen locked, the space in front included.
        s.bringToFront(b.id, at: start)
        s.lockAll()
        #expect(s.state(of: b) == .locked)
        #expect(s.open.isEmpty)
    }

    /// It stays open while it is in front, however long.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func neverLocksInFront() {
        let a = space()
        var s = SpaceLockSession()
        s.bringToFront(a.id, at: start)
        s.unlock(a.id, at: start)
        #expect(s.nextLock == nil)
        s.lockAway(at: start + 10 * limit)
        #expect(s.state(of: a) == .open)
    }

    /// Fifteen minutes in another space lock it though Cra stays in use, counted from when it was left.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func locksAfterFifteenMinutesInAnotherSpace() {
        #expect(limit == 900)
        let a = space(), other = UUID()
        var s = SpaceLockSession()
        s.bringToFront(a.id, at: start)
        s.unlock(a.id, at: start)
        let left = start + 5000
        s.bringToFront(other, at: left)
        #expect(s.nextLock == left + limit)
        s.lockAway(at: left + limit - 1)
        #expect(s.state(of: a) == .open)
        s.lockAway(at: left + limit)
        #expect(s.state(of: a) == .locked)
        #expect(s.nextLock == nil)
    }

    /// So do fifteen minutes in another app, and coming back in time starts them over.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func anotherAppCountsAsAway() {
        let a = space()
        var s = SpaceLockSession()
        s.bringToFront(a.id, at: start)
        s.unlock(a.id, at: start)
        s.bringToFront(nil, at: start + 10)
        s.bringToFront(a.id, at: start + limit)
        s.bringToFront(nil, at: start + limit + 60)
        s.lockAway(at: start + 2 * limit)
        #expect(s.state(of: a) == .open)
        s.lockAway(at: start + 2 * limit + 60)
        #expect(s.state(of: a) == .locked)
    }

    /// Coming back too late asks, even when no timer ran in between.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func comingBackLateFindsItLocked() {
        let a = space()
        var s = SpaceLockSession()
        s.bringToFront(a.id, at: start)
        s.unlock(a.id, at: start)
        s.bringToFront(nil, at: start)
        s.bringToFront(a.id, at: start + limit)
        #expect(s.state(of: a) == .locked)
    }

    /// Setting the Mac's clock back doesn't keep it open.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func aClockSetBackLocks() {
        let a = space()
        var s = SpaceLockSession()
        s.unlock(a.id, at: start)
        s.lockAway(at: start - limit)
        #expect(s.state(of: a) == .locked)
    }

    /// Nobody is locked out: a lock is only made when macOS can ask, and a Mac whose password was since taken away opens it.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func aMacWithoutAPasswordIsNeverLockedOut() {
        #expect(SpaceLock.canLock(.canAsk))
        #expect(!SpaceLock.canLock(.noPassword))
        #expect(!SpaceLock.canLock(.failed))
        #expect(SpaceLock.opensUnasked(.noPassword))
        #expect(!SpaceLock.opensUnasked(.failed))
        #expect(!SpaceLock.opensUnasked(.canAsk))
    }

    /// The lock is saved with the space; a space without one writes no field, and a hand-edited value is no lock.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func savedWithTheSpace() throws {
        var doc = SidebarDocument.fresh()
        let open = String(decoding: try ModelFixtureTests.encoder.encode(doc), as: UTF8.self)
        #expect(!open.contains("\"locked\""))
        doc.spaces[0].locked = true
        let saved = String(decoding: try ModelFixtureTests.encoder.encode(doc), as: UTF8.self)
        #expect(try ModelFixtureTests.decoder.decode(SidebarDocument.self, from: Data(saved.utf8)).spaces[0].locked == true)
        #expect(saved.contains("\"locked\""))
        let bad = saved.replacingOccurrences(of: "\"locked\"\\s*:\\s*true", with: "\"locked\":\"yes\"", options: .regularExpression)
        #expect(bad != saved)
        #expect(try ModelFixtureTests.decoder.decode(SidebarDocument.self, from: Data(bad.utf8)).spaces[0].locked == nil)
        // Remove Space Lock saves false, which sync tells from a Cra that doesn't know locks.
        doc.spaces[0].locked = false
        let removed = try ModelFixtureTests.decoder.decode(SidebarDocument.self, from: ModelFixtureTests.encoder.encode(doc)).spaces[0]
        #expect(removed.locked == false && !removed.isLockable)
    }

    /// Two synced Macs: a lock made or removed on one reaches the other, also when the other renamed the space meanwhile.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func syncKeepsTheLock() {
        let base = SidebarDocument.fresh()
        func changed(_ doc: SidebarDocument, _ edit: (inout Space) -> Void) -> SidebarDocument { var d = doc; edit(&d.spaces[0]); return d }
        let locked = changed(base) { $0.locked = true }
        let renamed = changed(base) { $0.title = "Renamed" }
        for (local, remote) in [(locked, renamed), (renamed, locked), (locked, base), (base, locked)] {
            #expect(SidebarMerge.merge(base: base, local: local, remote: remote).spaces[0].locked == true)
        }
        #expect(SidebarMerge.merge(base: base, local: locked, remote: renamed).spaces[0].title == "Renamed")
        let removed = changed(locked) { $0.locked = false }
        let lockedRenamed = changed(locked) { $0.title = "Renamed" }
        #expect(SidebarMerge.merge(base: locked, local: removed, remote: lockedRenamed).spaces[0].locked == false)
        #expect(SidebarMerge.merge(base: locked, local: lockedRenamed, remote: removed).spaces[0].locked == false)
        // A Mac on an older Cra writes the space back without the field: the lock stays, and so does its removal.
        let older = changed(lockedRenamed) { $0.locked = nil }
        #expect(SidebarMerge.merge(base: locked, local: locked, remote: older).spaces[0].locked == true)
        #expect(SidebarMerge.merge(base: older, local: locked, remote: older).spaces[0].locked == true)
        #expect(SidebarMerge.merge(base: locked, local: removed, remote: older).spaces[0].locked == false)
        // No bundle both had: a lock on either stays.
        #expect(SidebarMerge.mergeWithoutBase(local: locked, remote: base).spaces[0].locked == true)
        #expect(SidebarMerge.mergeWithoutBase(local: base, remote: locked).spaces[0].locked == true)
        #expect(SidebarMerge.mergeWithoutBase(local: base, remote: renamed).spaces[0].locked == nil)
    }

    /// One command locks the space and opens it again, and its name says which. Remove Space Lock is there only with a lock.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929")) func commandsSayWhatTheyDo() {
        let names = [SpaceLock.State.off, .open, .locked].map { SpaceLockCommand.name(SpaceLockCommand.toggle, name: "", state: $0) }
        #expect(names == ["Lock Space…", "Lock Space Now", "Unlock Space…"])
        #expect(SpaceLockCommand.name(SpaceLockCommand.remove, name: "", state: .open) == "Remove Space Lock")
        #expect(SpaceLockCommand.name(SpaceLockCommand.remove, name: "", state: .locked) == "Remove Space Lock…")
        #expect(SpaceLockCommand.name("newFolder", name: "New Folder", state: .locked) == "New Folder")
        for state in [SpaceLock.State.off, .open, .locked] {
            #expect(SpaceLockCommand.offers(SpaceLockCommand.toggle, state: state, standalone: false))
            #expect(!SpaceLockCommand.offers(SpaceLockCommand.toggle, state: state, standalone: true))
            #expect(SpaceLockCommand.offers(SpaceLockCommand.remove, state: state, standalone: false) == (state != .off))
            #expect(!SpaceLockCommand.offers(SpaceLockCommand.remove, state: state, standalone: true))
            #expect(SpaceLockCommand.offers("newFolder", state: state, standalone: true))
            for id in ["newFolder", "newEasel", "newDocument", "changeProfile"] {
                #expect(SpaceLockCommand.offers(id, state: state, standalone: false) == (state != .locked))
            }
            #expect(SpaceLockCommand.offers("newTab", state: state, standalone: false))
        }
    }
}
