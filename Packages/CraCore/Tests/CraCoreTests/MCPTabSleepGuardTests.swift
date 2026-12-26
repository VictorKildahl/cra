import CraCore
import Testing

struct MCPTabSleepGuardTests {
    @Test func evaluatesAllFlagCombinationsWithExplicitPrecedence() {
        let cases: [(isShown: Bool, isBusy: Bool, hasActiveTransfer: Bool, expected: MCPTabSleepGuard.Decision)] = [
            (false, false, false, .allow),
            (false, false, true, .reject(code: .failed, message: MCPTabSleepGuard.transferMessage)),
            (false, true, false, .reject(code: .tabBusy, message: MCPTabSleepGuard.busyMessage)),
            (false, true, true, .reject(code: .tabBusy, message: MCPTabSleepGuard.busyMessage)),
            (true, false, false, .reject(code: .failed, message: MCPTabSleepGuard.shownMessage)),
            (true, false, true, .reject(code: .failed, message: MCPTabSleepGuard.shownMessage)),
            (true, true, false, .reject(code: .failed, message: MCPTabSleepGuard.shownMessage)),
            (true, true, true, .reject(code: .failed, message: MCPTabSleepGuard.shownMessage)),
        ]

        for row in cases {
            let actual = MCPTabSleepGuard.evaluate(
                isShown: row.isShown,
                isBusy: row.isBusy,
                hasActiveTransfer: row.hasActiveTransfer
            )
            #expect(
                actual == row.expected,
                "isShown=\(row.isShown) isBusy=\(row.isBusy) hasActiveTransfer=\(row.hasActiveTransfer)"
            )
        }
    }

    @Test func preservesEstablishedMessages() {
        #expect(MCPTabSleepGuard.shownMessage == "This tab is on screen, so it stays awake.")
        #expect(MCPTabSleepGuard.busyMessage == "Tab is busy with another MCP action. Inspect its result before continuing.")
        #expect(MCPTabSleepGuard.transferMessage == "This tab has an active file transfer, so it stays awake.")
    }
}
