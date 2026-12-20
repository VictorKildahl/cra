import CoreGraphics
import Dispatch
import Foundation
@testable import CraCore
import Testing

struct LittleWindowGrowthSessionTests {
    final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var scales: [UInt32: CGFloat] = [:]
        private(set) var writes: [UInt32] = []
        var failingID: UInt32?
        var onTransform: ((UInt32, CGFloat) -> Void)?
        lazy var session = LittleWindowGrowthSession { [unowned self] id, _, scale in
            self.onTransform?(id, scale)
            if self.failingID == id { return false }
            self.lock.withLock {
                self.scales[id] = scale
                self.writes.append(id)
            }
            return true
        }
    }
    let frame = CGRect(x: 10, y: 20, width: 300, height: 200)

    /// No wait here is without a limit: a signal that never comes fails the test and lets the run go on.
    static var limit: DispatchTime { .now() + .seconds(10) }

    /// False, and recorded as a failure, when the signal did not come in time.
    private func arrived(_ semaphore: DispatchSemaphore, _ what: Comment) -> Bool {
        let came = semaphore.wait(timeout: Self.limit) == .success
        #expect(came, what)
        return came
    }

    private func finished(_ group: DispatchGroup) -> Bool {
        let done = group.wait(timeout: Self.limit) == .success
        #expect(done, "the calls on the other threads returned")
        return done
    }

    /// A call that runs beside the test gets a thread of its own, as MCPAgentsTests' flush does. Handed to
    /// `DispatchQueue.global()` it did not start while more of these tests held their own thread in a wait than
    /// the machine has cores (24 at once on 18 cores), and each waited for a queue that never ran. The thread
    /// keeps `server` until the call returns, so a call that outlives a test that gave up still finds it.
    private func beside(_ group: DispatchGroup, _ server: Server, _ call: @escaping @Sendable (LittleWindowGrowthSession) -> Void) {
        let session = server.session
        group.enter()
        Thread.detachNewThread {
            withExtendedLifetime(server) { call(session) }
            group.leave()
        }
    }

    @Test func childrenJoinAtTheParentScaleBeforeAndAfterTheFirstFrame() {
        let server = Server()
        server.session.add(1, frame: frame)
        server.session.add(2, frame: frame)
        #expect(server.scales == [1: 0.17, 2: 0.17])
        #expect(!server.session.step(scale: 0.5))
        #expect(server.scales == [1: 0.17, 2: 0.17])
        #expect(server.session.begin(scale: 0.24))
        server.session.add(3, frame: frame)
        #expect(server.scales == [1: 0.24, 2: 0.24, 3: 0.24])
        #expect(server.session.step(scale: 0.7))
        #expect(server.scales == [1: 0.7, 2: 0.7, 3: 0.7])
        #expect(server.session.end().isEmpty)
        #expect(server.scales == [1: 1, 2: 1, 3: 1])
    }

    @Test func endRestoresAChildWhoseFirstSpringFrameFailed() {
        let server = Server()
        server.session.add(1, frame: frame)
        server.session.add(2, frame: frame)
        server.failingID = 2
        #expect(!server.session.begin(scale: 0.24))
        #expect(server.scales == [1: 0.24, 2: 0.17])
        server.failingID = nil
        #expect(server.session.end().isEmpty)
        #expect(server.scales == [1: 1, 2: 1])
    }

    @Test func closingWhileWaitingRestoresBothWindowsAndPreventsTheSpring() {
        let server = Server()
        server.session.add(1, frame: frame)
        server.session.add(2, frame: frame)
        #expect(server.session.end(cancelled: true).isEmpty)
        #expect(!server.session.begin(scale: 0.24))
        #expect(server.scales == [1: 1, 2: 1])
    }

    @Test func removalAndCancellationStopUpdatesAndRestoreWindows() {
        let server = Server()
        server.session.add(1, frame: frame)
        server.session.add(2, frame: frame)
        #expect(server.session.remove(2).isEmpty)
        #expect(server.scales[2] == 1)
        #expect(server.session.begin(scale: 0.24))
        #expect(server.session.step(scale: 0.5))
        #expect(server.scales[2] == 1)
        #expect(server.session.end(cancelled: true).isEmpty)
        #expect(server.scales[1] == 1)
        #expect(!server.session.step(scale: 0.7))
        server.session.add(3, frame: frame)
        #expect(server.scales[3] == nil)
    }

    @Test func failuresAreReportedForFallback() {
        let server = Server()
        server.session.add(1, frame: frame)
        server.failingID = 1
        #expect(!server.session.begin(scale: 0.24))
        #expect(server.session.end() == [1])
        #expect(server.scales[1] == 0.17)
    }

    @Test func aMoveOrJoinBetweenTicksUsesTheSpringAndCannotRewindIt() {
        let server = Server(), session = server.session
        session.add(1, frame: frame)
        session.move(1, frame: frame, scale: 0.4)
        #expect(server.scales[1] == 0.17)
        session.begin(scale: 0.24)
        session.add(2, frame: frame, scale: 0.4)
        #expect(server.scales[2] == 0.4)
        session.move(1, frame: frame, scale: 0.5)
        #expect(server.scales[1] == 0.5)
        session.step(scale: 0.45)
        session.move(2, frame: frame, scale: 0.3)
        #expect(server.scales == [1: 0.5, 2: 0.5])
    }

    @Test func staleFrameCannotOverwriteANewerFrame() throws {
        let server = Server(), session = server.session
        session.add(1, frame: frame)
        session.begin(scale: 0.24)
        let late = try #require(session.nextFrame(scale: 0.4))
        session.step(scale: 0.7)
        let writes = server.writes
        #expect(session.apply(late).isEmpty)
        #expect(server.writes == writes)
        #expect(server.scales[1] == 0.7)
    }

    @Test(arguments: [false, true])
    func removedChildRejectsAnOutstandingFrame(rejoin: Bool) throws {
        let server = Server(), session = server.session
        session.add(1, frame: frame)
        session.add(2, frame: frame)
        session.begin(scale: 0.24)
        let late = try #require(session.nextFrame(scale: 0.4))
        #expect(session.remove(2).isEmpty)
        #expect(server.scales[2] == 1)
        if rejoin { session.add(2, frame: frame.offsetBy(dx: 10, dy: 0)) }
        let count = server.writes.count
        #expect(session.apply(late).isEmpty)
        #expect(Array(server.writes.dropFirst(count)) == [1])
        #expect(server.scales == [1: 0.4, 2: rejoin ? 0.4 : 1])
    }

    @Test func moveSupersedesOnlyItsOwnTransformAndEndUsesTheFinalFrame() throws {
        var frames: [UInt32: CGRect] = [:]
        let session = LittleWindowGrowthSession { id, rect, _ in frames[id] = rect; return true }
        session.add(1, frame: frame)
        session.add(2, frame: frame)
        session.begin(scale: 0.24)
        let late = try #require(session.nextFrame(scale: 0.4))
        let moved = frame.offsetBy(dx: 10, dy: 0)
        session.move(2, frame: moved)
        #expect(session.apply(late).isEmpty)
        #expect(frames == [1: frame, 2: moved])
        #expect(session.end(finalFrames: [1: moved]).isEmpty)
        #expect(frames == [1: moved, 2: moved])
    }

    @Test func cancellationInvalidatesAnOutstandingFrame() throws {
        let server = Server(), session = server.session
        session.add(1, frame: frame)
        session.begin(scale: 0.24)
        let late = try #require(session.nextFrame(scale: 0.4))
        #expect(session.end(cancelled: true).isEmpty)
        let writes = server.writes
        #expect(session.apply(late).isEmpty)
        #expect(server.writes == writes)
        #expect(server.scales[1] == 1)
    }

    @Test func childCanJoinWhileTheParentTransformIsInFlight() {
        let server = Server(), session = server.session
        session.add(1, frame: frame)
        session.begin(scale: 0.24)
        server.onTransform = { id, scale in
            guard id == 1, scale == 0.7 else { return }
            session.add(2, frame: frame)
            #expect(server.scales[2] == 0.7)
        }
        #expect(session.step(scale: 0.7))
        #expect(server.scales == [1: 0.7, 2: 0.7])
        #expect(session.end().isEmpty)
        #expect(server.scales == [1: 1, 2: 1])
    }

    @Test func moveAndLateJoinWaitForTheNewestStep() {
        let server = Server()
        server.session.add(1, frame: frame)
        #expect(server.session.begin(scale: 0.24))
        let inStep = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        var first = true
        server.onTransform = { id, scale in
            if id == 1 && scale == 0.7 && first { first = false; inStep.signal(); _ = release.wait(timeout: Self.limit) }
        }
        let group = DispatchGroup(), attempted = DispatchSemaphore(value: 0)
        let session = server.session, frame = frame
        beside(group, server) { _ = $0.step(scale: 0.7) }
        _ = arrived(inStep, "the step reached the transform")
        beside(group, server) { session in
            attempted.signal()
            _ = session.move(1, frame: frame.offsetBy(dx: 10, dy: 0))
            _ = session.add(2, frame: frame)
        }
        _ = arrived(attempted, "the second call started")
        release.signal()
        guard finished(group) else { return }
        #expect(server.scales[1] == 0.7 && server.scales[2] == 0.7)
        server.onTransform = nil
        #expect(session.step(scale: 0.3))
        #expect(server.scales[1] == 0.7 && server.scales[2] == 0.7)
    }

    @Test func firstFrameIncludesAChildJoiningAtTheStartScale() {
        let server = Server()
        server.session.add(1, frame: frame)
        let joining = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        server.onTransform = { id, scale in
            if id == 2 && scale == LittleWindowGrowth.startScale { joining.signal(); _ = release.wait(timeout: Self.limit) }
        }
        let group = DispatchGroup(), attempted = DispatchSemaphore(value: 0)
        let session = server.session, frame = frame
        beside(group, server) { _ = $0.add(2, frame: frame) }
        _ = arrived(joining, "the child's first transform started")
        beside(group, server) { attempted.signal(); _ = $0.begin(scale: 0.24) }
        _ = arrived(attempted, "the second call started")
        release.signal()
        guard finished(group) else { return }
        #expect(server.scales == [1: 0.24, 2: 0.24])
        #expect(session.end().isEmpty)
        #expect(server.scales == [1: 1, 2: 1])
    }

    @Test func endWaitsForAStepAndRestoresTheWindow() {
        let server = Server()
        server.session.add(1, frame: frame)
        #expect(server.session.begin(scale: 0.24))
        let inStep = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        server.onTransform = { _, scale in
            if scale == 0.7 { inStep.signal(); _ = release.wait(timeout: Self.limit) }
        }
        let group = DispatchGroup(), attempted = DispatchSemaphore(value: 0)
        let session = server.session
        beside(group, server) { _ = $0.step(scale: 0.7) }
        _ = arrived(inStep, "the step reached the transform")
        beside(group, server) { attempted.signal(); _ = $0.end() }
        _ = arrived(attempted, "the second call started")
        release.signal()
        guard finished(group) else { return }
        #expect(server.scales[1] == 1)
        #expect(!session.step(scale: 0.9))
    }

    @Test func persistentChildTransformFailureReportsOnlyThatChildForFallback() {
        let server = Server()
        server.session.add(1, frame: frame)
        server.failingID = 2
        #expect(!server.session.add(2, frame: frame))
        #expect(server.session.end() == [2])
        #expect(server.scales == [1: 1])
    }
}
