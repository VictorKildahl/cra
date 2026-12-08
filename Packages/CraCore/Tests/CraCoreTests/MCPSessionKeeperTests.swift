import CraCore
import Foundation
import Testing

/// `cra` commands are one connection each: a session they name is kept for a while after each one ends, so the next
/// command finds its windowless pages, split panes and console logs (Ardia's CLI keeps a daemon for the same reason).
@MainActor
struct MCPSessionKeeperTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    @Test func aSessionWithoutANameEndsWithItsConnection() {
        var keeper = MCPSessionKeeper()
        let owner = keeper.open()
        let r1 = keeper.close(owner, stopped: false, now: start)
        #expect(r1 == .end)
        #expect(!keeper.isHolding)
    }

    @Test func aNamedSessionIsKeptForTheNextCommand() {
        var keeper = MCPSessionKeeper()
        let first = keeper.open()
        let r2 = keeper.join(first, key: "k")
        #expect(r2 == first)
        let r3 = keeper.close(first, stopped: false, now: start)
        #expect(r3 == .keep(until: start + MCPSessionKeeper.grace))
        #expect(keeper.isHolding && keeper.isKept(first))
        // The next command with the same key gets the same session back.
        let second = keeper.open()
        #expect(second != first)
        let r4 = keeper.join(second, key: "k")
        #expect(r4 == first)
        #expect(!keeper.isKept(first))
        // The first deadline passing now changes nothing: the session is open again.
        let r5 = keeper.expire(first, now: start + 31)
        #expect(!r5)
        let r6 = keeper.close(first, stopped: false, now: start + 40)
        #expect(r6 == .keep(until: start + 40 + MCPSessionKeeper.grace))
        let r7 = keeper.expire(first, now: start + 60)
        #expect(!r7)
        let r8 = keeper.expire(first, now: start + 70)
        #expect(r8)
        #expect(!keeper.isHolding)
        // Gone: the key starts a new session.
        let third = keeper.open()
        let r9 = keeper.join(third, key: "k")
        #expect(r9 == third)
    }

    @Test func otherKeysGetSessionsOfTheirOwn() {
        var keeper = MCPSessionKeeper()
        let a = keeper.open(), b = keeper.open()
        let r10 = keeper.join(a, key: "agent|1|default")
        #expect(r10 == a)
        let r11 = keeper.join(b, key: "agent|1|research")
        #expect(r11 == b)
        _ = keeper.close(a, stopped: false, now: start)
        let c = keeper.open()
        let r12 = keeper.join(c, key: "agent|1|research")
        #expect(r12 == b)
    }

    @Test func twoCommandsAtOnceShareTheSessionUntilBothEnd() {
        var keeper = MCPSessionKeeper()
        let a = keeper.open()
        _ = keeper.join(a, key: "k")
        let b = keeper.open()
        let r13 = keeper.join(b, key: "k")
        #expect(r13 == a)
        let r14 = keeper.close(a, stopped: false, now: start)
        #expect(r14 == .stillOpen)
        let r15 = keeper.close(a, stopped: false, now: start)
        #expect(r15 == .keep(until: start + MCPSessionKeeper.grace))
    }

    @Test func stoppingEndsAKeptSession() {
        var keeper = MCPSessionKeeper()
        let a = keeper.open()
        _ = keeper.join(a, key: "k")
        // The pill's Stop while it runs: nothing is kept.
        let r16 = keeper.close(a, stopped: true, now: start)
        #expect(r16 == .end)
        let b = keeper.open()
        let r17 = keeper.join(b, key: "k")
        #expect(r17 == b)
        // Stop or Take Over between two commands.
        _ = keeper.close(b, stopped: false, now: start)
        keeper.end(b)
        #expect(!keeper.isHolding && !keeper.expire(b, now: start + 100))
        let c = keeper.open()
        let r18 = keeper.join(c, key: "k")
        #expect(r18 == c)
        keeper.removeAll()
        #expect(!keeper.isHolding)
    }

    @Test func aStoppedSessionEndsWithItsLastConnection() {
        // Two commands at once in one session, and the user presses Stop: the session ends when the last of them
        // closes, not when the first does (the other would carry on in a session that had ended).
        var keeper = MCPSessionKeeper()
        let a = keeper.open()
        _ = keeper.join(a, key: "k")
        let b = keeper.open()
        _ = keeper.join(b, key: "k")
        let first = keeper.close(a, stopped: true, now: start)
        #expect(first == .stillOpen)
        let last = keeper.close(a, stopped: true, now: start)
        #expect(last == .end)
        #expect(!keeper.isHolding)
    }

    @Test func keptSessionsAreCapped() {
        var keeper = MCPSessionKeeper()
        for index in 0..<MCPSessionKeeper.keptLimit {
            let owner = keeper.open()
            _ = keeper.join(owner, key: "k\(index)")
            let closing = keeper.close(owner, stopped: false, now: start)
            #expect(closing == .keep(until: start + MCPSessionKeeper.grace))
        }
        let extra = keeper.open()
        _ = keeper.join(extra, key: "one more")
        let closing = keeper.close(extra, stopped: false, now: start)
        #expect(closing == .end)
    }

    @Test func theKeyIsTheAgentsNotTheClientsWord() {
        // The client only names a session; who runs it comes from the socket's peer, so another program can't join it.
        let claude = MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "512:1733500000.25", session: "")
        #expect(claude == MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "512:1733500000.25", session: ""))
        #expect(claude != MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "513:1733500000.25", session: ""))
        #expect(claude != MCPSessionKeeper.key(clientName: "Cra CLI", signer: "path:/tmp/x", launcher: "512:1733500000.25", session: ""))
        #expect(claude != MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "512:1733500000.25", session: "two"))
        #expect(MCPSessionKeeper.key(clientName: "Cra CLI", signer: "x", launcher: "", session: "") == nil)
        #expect(MCPSessionKeeper.key(clientName: "Cra CLI", signer: "x", launcher: "1:2", session: "../etc") == nil)
        #expect(MCPSessionKeeper.isValidName("research-2.b_c"))
        #expect(!MCPSessionKeeper.isValidName("-x") && !MCPSessionKeeper.isValidName(String(repeating: "a", count: 65)))
    }

    @Test func initializeCarriesTheSessionName() {
        let session = MCPSession()
        let line = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"Cra CLI","version":"1.0"},"_meta":{"craSession":"research"}}}"#
        session.receive(Data(line.utf8), perform: { _, _, _ in }, completion: { _ in })
        #expect(session.sessionName == "research")
        let plain = MCPSession()
        plain.receive(Data(line.replacingOccurrences(of: #","_meta":{"craSession":"research"}"#, with: "").utf8), perform: { _, _, _ in }, completion: { _ in })
        #expect(plain.sessionName == nil)
    }
}
