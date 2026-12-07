import Foundation
import Testing
@testable import CraCore

#if os(macOS)

struct ProcessExitTests {
    @Test func waitReturnsOnceTheProcessHasEndedAndAgainAfter() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "exit 3"]
        let ended = ProcessExit(process)
        try process.run()
        ended.wait()
        #expect(!process.isRunning)
        #expect(process.terminationStatus == 3)
        ended.wait()  // a second wait, as a defer after the normal path does, returns too
    }

    @Test func aKilledProcessEndsTheWait() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        let ended = ProcessExit(process)
        try process.run()
        kill(process.processIdentifier, SIGKILL)
        ended.wait()
        #expect(process.terminationReason == .uncaughtSignal)
    }
}
#endif
