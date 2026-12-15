import CraCore
import Foundation
import Testing

struct MCPHandoffTests {
    @Test func startRequiresHandoffCapableNonCleanLongLivedSession() {
        var store = MCPHandoffStore()
        let owner = UUID(), regular = UUID(), cleanTab = UUID(), cliTab = UUID(), capable = UUID()
        store.register(tabID: regular, owner: owner, handoffCapable: false, clean: false, keptSession: false)
        store.register(tabID: cleanTab, owner: owner, handoffCapable: true, clean: true, keptSession: false)
        store.register(tabID: cliTab, owner: owner, handoffCapable: true, clean: false, keptSession: true)
        store.register(tabID: capable, owner: owner, handoffCapable: true, clean: false, keptSession: false)

        #expect(throws: MCPHandoffError.self) {
            try store.start(tabID: regular, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        }
        #expect(throws: MCPHandoffError.self) {
            try store.start(tabID: cleanTab, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        }
        #expect(throws: MCPHandoffError.shortLivedSessionUnsupported) {
            try store.start(tabID: cliTab, owner: owner, handoffID: UUID(), reason: nil, keptSession: true)
        }

        let hid = UUID()
        try? store.start(tabID: capable, owner: owner, handoffID: hid, reason: "Sign in", keptSession: false)
        let snap = store.status(tabID: capable, owner: owner)
        #expect(snap?.state == .waitingUser(handoffID: hid, reason: "Sign in"))
        #expect(snap?.statusName == "waiting_user")
        #expect(!store.allowsPageTool(tabID: capable))
    }

    @Test func statusIsReadOnlyAndResumeSucceedsOnceForOriginalOwner() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), otherOwner = UUID(), tab = UUID(), hid = UUID(), staleHid = UUID()
        store.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        try store.start(tabID: tab, owner: owner, handoffID: hid, reason: "Captcha", keptSession: false)

        // Cannot resume while still waiting for user.
        #expect(throws: MCPHandoffError.notReturnedByUser) {
            try store.resume(tabID: tab, owner: owner, handoffID: hid)
        }
        // Page tools blocked while waitingUser.
        #expect(!store.allowsPageTool(tabID: tab))

        // User explicitly clicks Return to Agent.
        try store.userReturn(tabID: tab)
        // Page tools remain blocked until explicit resume!
        #expect(!store.allowsPageTool(tabID: tab))

        // status is read-only and retryable: calling multiple times never consumes returnedByUser.
        let s1 = try #require(store.status(tabID: tab, owner: owner))
        let s2 = try #require(store.status(tabID: tab, owner: owner))
        #expect(s1.statusName == "returned_by_user")
        #expect(s2.statusName == "returned_by_user")
        #expect(store.status(tabID: tab, owner: otherOwner) == nil)

        // Wrong owner and stale handoffId are rejected.
        #expect(throws: MCPHandoffError.notOwnedByConnection) {
            try store.resume(tabID: tab, owner: otherOwner, handoffID: hid)
        }
        #expect(throws: MCPHandoffError.staleHandoffID) {
            try store.resume(tabID: tab, owner: owner, handoffID: staleHid)
        }

        // First resume by original owner succeeds and re-enables page tools.
        let resumed = try store.resume(tabID: tab, owner: owner, handoffID: hid)
        #expect(resumed == hid)
        #expect(store.allowsPageTool(tabID: tab))
        #expect(store.status(tabID: tab, owner: owner)?.statusName == "background")

        // Duplicate resume fails.
        #expect(throws: MCPHandoffError.notReturnedByUser) {
            try store.resume(tabID: tab, owner: owner, handoffID: hid)
        }
    }

    @Test func cancelByUserOrAgentIsTerminalAndNeverRestoresBackground() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), tab1 = UUID(), tab2 = UUID()
        store.register(tabID: tab1, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        store.register(tabID: tab2, owner: owner, handoffCapable: true, clean: false, keptSession: false)

        try store.start(tabID: tab1, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        store.userCancel(tabID: tab1)
        #expect(store.status(tabID: tab1, owner: owner)?.statusName == "cancelled")
        #expect(!store.allowsPageTool(tabID: tab1))
        #expect(throws: MCPHandoffError.self) {
            try store.resume(tabID: tab1, owner: owner, handoffID: nil)
        }
        #expect(throws: MCPHandoffError.self) {
            try store.start(tabID: tab1, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        }

        try store.start(tabID: tab2, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        try store.agentCancel(tabID: tab2, owner: owner)
        #expect(store.status(tabID: tab2, owner: owner)?.statusName == "cancelled")
        #expect(!store.allowsPageTool(tabID: tab2))
        #expect(throws: MCPHandoffError.self) {
            try store.resume(tabID: tab2, owner: owner, handoffID: nil)
        }
    }

    @Test func promoteAndRevokeAreTerminalAndRevokeOverridesReturned() throws {
        var store = MCPHandoffStore()
        let owner = UUID(), promotedTab = UUID(), revokedTab = UUID()
        store.register(tabID: promotedTab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        store.register(tabID: revokedTab, owner: owner, handoffCapable: true, clean: false, keptSession: false)

        try store.start(tabID: promotedTab, owner: owner, handoffID: UUID(), reason: nil, keptSession: false)
        store.userPromote(tabID: promotedTab)
        #expect(store.status(tabID: promotedTab, owner: owner)?.statusName == "promoted_to_user")
        #expect(!store.allowsPageTool(tabID: promotedTab))
        #expect(!store.unpromotedTabs(for: owner).contains(promotedTab))
        #expect(throws: MCPHandoffError.self) {
            try store.resume(tabID: promotedTab, owner: owner, handoffID: nil)
        }

        // Revocation overrides even a pending returnedByUser state.
        let hid = UUID()
        try store.start(tabID: revokedTab, owner: owner, handoffID: hid, reason: nil, keptSession: false)
        try store.userReturn(tabID: revokedTab)
        store.revoke(tabID: revokedTab)
        #expect(store.status(tabID: revokedTab, owner: owner)?.statusName == "revoked")
        #expect(!store.allowsPageTool(tabID: revokedTab))
        #expect(throws: MCPHandoffError.revoked) {
            try store.resume(tabID: revokedTab, owner: owner, handoffID: hid)
        }
    }

    @Test func protocolValidatesTabHandoffAndHandoffCapable() {
        let tabID = UUID().uuidString
        let hid = UUID().uuidString
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "start", "reason": "Log in"]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "status"]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "resume", "handoffId": hid]))
        #expect(MCPProtocol.validate(name: "tab_handoff", arguments: ["tabId": tabID, "action": "cancel"]))

        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "bogus"]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "status", "reason": "x"]) != nil)
        #expect(MCPProtocol.problem(name: "tab_handoff", arguments: ["tabId": tabID, "action": "resume", "handoffId": "not-a-uuid"]) != nil)

        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "handoffCapable": true]))
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "handoffCapable": true])
            == "handoffCapable requires windowless=true.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "clean": true, "handoffCapable": true])
            == "handoffCapable cannot be combined with clean=true.")
    }
}
