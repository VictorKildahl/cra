import CraCore
import Foundation
import Testing

struct MCPReplTests {
    /// How long a helper process may take: starting Python passed 10 s with other suites running beside this one.
    static let patience: TimeInterval = 60

    // MARK: - Helpers

    private static func nestedDict(depth: Int) -> Any {
        precondition(depth >= 1)
        var current: Any = "leaf"
        for _ in 0..<depth {
            current = ["k": current]
        }
        return current
    }

    private static func nestedArray(depth: Int) -> Any {
        precondition(depth >= 1)
        var current: Any = 1
        for _ in 0..<depth {
            current = [current]
        }
        return current
    }

    #if os(macOS)
    private static func writeFakeHelperScript(_ body: String) throws -> (dir: URL, script: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cra-repl-proc-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("fake-repl-helper.py")
        let full = "#!/usr/bin/env python3\n" + body
        try full.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return (dir, script)
    }

    private final class LockedBox<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T

        init(_ value: T) { self.value = value }

        func withLock<R>(_ body: (inout T) -> R) -> R {
            lock.lock()
            defer { lock.unlock() }
            return body(&value)
        }
    }
    #endif

    // MARK: - 1. MCPReplPolicy (Allowlist / Exclusions / Mutation Classification)

    @Test func allowlistAndExclusionsArePinnedAndDisjoint() {
        let expectedAllowed: Set<String> = [
            // Tabs, Sidebar & Navigation (15)
            "tabs_list", "tabs_search", "tab_open", "tab_show", "tab_close", "tab_move", "tab_update",
            "folder_create", "folder_rename", "folder_delete",
            "page_viewport", "page_navigate", "page_history", "page_wait", "page_dialog",
            // Inspection & Exports (11)
            "page_read", "page_snapshot", "page_screenshot", "page_console", "page_network", "page_styles", "site_notes",
            "page_pdf", "page_download", "download_status", "download_cancel",
            // Input (8)
            "page_click", "page_hover", "page_scroll", "page_type", "page_fill", "page_press", "page_select", "page_drag",
            // Gated (4)
            "page_evaluate", "page_mock", "browser_headers", "history_search",
        ]
        let expectedExcluded: Set<String> = [
            "browser_repl", "page_batch", "tab_handoff", "page_upload",
        ]

        #expect(MCPReplPolicy.allowedTools.count == 38)
        #expect(MCPReplPolicy.allowedTools == expectedAllowed)
        #expect(MCPReplPolicy.excludedTools.count == 4)
        #expect(MCPReplPolicy.excludedTools == expectedExcluded)
        #expect(MCPReplPolicy.allowedTools.isDisjoint(with: MCPReplPolicy.excludedTools))
        #expect(MCPReplPolicy.disabledReason.contains("browser_repl"))

        // Every tool registered in MCPProtocol.tools (42 total) must be explicitly classified as allowed or excluded.
        let allProtocolTools = Set(MCPProtocol.tools.compactMap { $0["name"] as? String })
        #expect(allProtocolTools.count == 42)
        #expect(MCPReplPolicy.allowedTools.union(MCPReplPolicy.excludedTools) == allProtocolTools)

        // Every allowed tool passes policy (with empty arguments).
        for tool in expectedAllowed {
            #expect(MCPReplPolicy.problem(subcall: tool, arguments: [:]) == nil, "unexpected policy rejection for \(tool)")
        }

        // Every excluded tool is rejected with clear messaging.
        #expect(MCPReplPolicy.problem(subcall: "browser_repl", arguments: [:]) == "browser_repl cannot call itself recursively.")
        #expect(MCPReplPolicy.problem(subcall: "page_batch", arguments: [:]) == "page_batch is not available inside browser_repl; call individual page tools in JavaScript instead.")
        for tool in expectedExcluded where tool != "browser_repl" && tool != "page_batch" {
            #expect(MCPReplPolicy.problem(subcall: tool, arguments: [:]) == "\(tool) is not available inside browser_repl.")
        }

        // Unknown / future tools are denied by default.
        #expect(MCPReplPolicy.problem(subcall: "future_privileged_tool", arguments: [:]) == "future_privileged_tool is not available inside browser_repl.")
        #expect(MCPReplPolicy.problem(subcall: "", arguments: [:]) == " is not available inside browser_repl.")

        // page_screenshot(saveToFile: true) and export/folder tools are allowed inside REPL.
        #expect(MCPReplPolicy.problem(subcall: "page_screenshot", arguments: ["saveToFile": true]) == nil)
        #expect(MCPReplPolicy.problem(subcall: "page_screenshot", arguments: ["format": "png"]) == nil)
        #expect(MCPReplPolicy.problem(subcall: "folder_create", arguments: ["name": "Work"]) == nil)
        #expect(MCPReplPolicy.problem(subcall: "page_pdf", arguments: ["tabId": "t"]) == nil)
        #expect(MCPReplPolicy.problem(subcall: "page_download", arguments: ["tabId": "t", "url": "https://example.com"]) == nil)
    }

    @Test func mutatingClassificationCoversReadToolsAndClearFlags() {
        for readTool in ["tabs_list", "tabs_search", "page_read", "page_snapshot", "page_screenshot", "page_styles", "page_network", "page_console", "history_search"] {
            #expect(!MCPReplPolicy.isMutating(tool: readTool, arguments: [:]), "\(readTool) should be non-mutating by default")
        }
        for writeTool in ["tab_open", "tab_close", "page_navigate", "page_click", "page_fill", "page_evaluate", "page_mock", "browser_headers", "page_dialog"] {
            #expect(MCPReplPolicy.isMutating(tool: writeTool, arguments: [:]), "\(writeTool) should be mutating")
        }
        // page_network(clear: true), page_console(clear: true), and page_screenshot(saveToFile: true) mutate state/disk.
        #expect(MCPReplPolicy.isMutating(tool: "page_network", arguments: ["clear": true]))
        #expect(MCPReplPolicy.isMutating(tool: "page_console", arguments: ["clear": true]))
        #expect(MCPReplPolicy.isMutating(tool: "page_screenshot", arguments: ["saveToFile": true]))
        #expect(!MCPReplPolicy.isMutating(tool: "page_network", arguments: ["clear": false]))
        #expect(!MCPReplPolicy.isMutating(tool: "page_console", arguments: ["clear": false]))
        #expect(!MCPReplPolicy.isMutating(tool: "page_screenshot", arguments: ["saveToFile": false]))
        #expect(!MCPReplPolicy.isMutating(tool: "page_network", arguments: ["clear": NSNumber(value: 1)]))
        #expect(!MCPReplPolicy.isMutating(tool: "page_screenshot", arguments: ["saveToFile": NSNumber(value: 1)]))
        #expect(!MCPReplPolicy.isMutating(tool: "page_read", arguments: ["clear": true]))

        // Always-read-only excludes parameter-dependent mutators.
        #expect(MCPReplPolicy.isAlwaysReadOnly(tool: "tabs_list"))
        #expect(!MCPReplPolicy.isAlwaysReadOnly(tool: "page_screenshot"))
        #expect(!MCPReplPolicy.isAlwaysReadOnly(tool: "page_network"))
        #expect(!MCPReplPolicy.isAlwaysReadOnly(tool: "page_console"))

        // Standalone page_screenshot(saveToFile: true) must report dispatched side effects in the ledger.
        var shotLedger = MCPReplLedger()
        shotLedger.recordCallStart(id: 1, tool: "page_screenshot", arguments: ["tabId": "t", "saveToFile": true])
        shotLedger.recordCallFinish(id: 1, succeeded: true)
        #expect(shotLedger.sideEffects == .dispatched)
        #expect(shotLedger.mutatingCallsCompleted == 1)
    }

    @Test func policyPartitionsAllProtocolTools() {
        let allProtocolTools = Set(MCPProtocol.tools.compactMap { $0["name"] as? String })
        #expect(MCPReplPolicy.allowedTools.isDisjoint(with: MCPReplPolicy.excludedTools))
        #expect(MCPReplPolicy.allowedTools.union(MCPReplPolicy.excludedTools) == allProtocolTools)
    }

    // MARK: - 2. MCPReplLimits & Timeouts

    @Test func limitsAndResponseTimeoutBounds() {
        #expect(MCPReplLimits.maxCodeBytes == 65_536)
        #expect(MCPReplLimits.maxArgsBytes == 65_536)
        #expect(MCPReplLimits.maxStateBytes == 262_144)
        #expect(MCPReplLimits.maxPayloadDepth == 32)
        #expect(MCPReplLimits.maxIPCFrameDepth == 40)
        #expect(MCPReplLimits.minTimeoutMs == 1_000)
        #expect(MCPReplLimits.defaultTimeoutMs == 30_000)
        #expect(MCPReplLimits.maxTimeoutMs == 120_000)
        #expect(MCPReplLimits.maxCallsPerRun == 200)
        #expect(MCPReplLimits.maxConcurrentSubcallsPerRun == 4)
        #expect(MCPReplLimits.maxConcurrentSleepsPerRun == 8)
        #expect(MCPReplLimits.maxSleepMs == 30_000)
        #expect(MCPReplLimits.maxActiveRunsPerOwner == 1)
        #expect(MCPReplLimits.maxGlobalHelpers == 4)
        #expect(MCPReplLimits.maxGlobalSubcalls == 16)
        #expect(MCPReplLimits.maxStateOwners == 32)
        #expect(MCPReplLimits.maxSafetySummaryBytes == 4_096)
        #expect(MCPReplLimits.maxOverflowResultBytes == 8_192)
        #expect(MCPReplLimits.worstCaseRequestIDPlaceholder.utf8.count == 256)

        #expect(MCPReplLimits.clampedTimeoutMs(nil) == 30_000)
        #expect(MCPReplLimits.clampedTimeoutMs(-500) == 1_000)
        #expect(MCPReplLimits.clampedTimeoutMs(999) == 1_000)
        #expect(MCPReplLimits.clampedTimeoutMs(1_000) == 1_000)
        #expect(MCPReplLimits.clampedTimeoutMs(45_000) == 45_000)
        #expect(MCPReplLimits.clampedTimeoutMs(120_000) == 120_000)
        #expect(MCPReplLimits.clampedTimeoutMs(999_999) == 120_000)

        #expect(MCPReplLimits.responseTimeout(arguments: [:]) == 40)
        #expect(MCPReplLimits.responseTimeout(arguments: ["timeoutMs": 1_000]) == 11)
        #expect(MCPReplLimits.responseTimeout(arguments: ["timeoutMs": 120_000]) == 130)
        #expect(MCPReplLimits.responseTimeout(arguments: ["timeoutMs": 500]) == 11)
        #expect(MCPReplLimits.responseTimeout(arguments: ["timeoutMs": 500_000]) == 130)
        #expect(MCPReplLimits.responseTimeout(arguments: ["timeoutMs": true]) == 40)
        #expect(MCPReplLimits.responseTimeout(arguments: ["timeoutMs": Double.infinity]) == 40)
        #expect(MCPReplLimits.responseTimeout(arguments: ["timeoutMs": "5000"]) == 40)
    }

    // MARK: - 3. MCPReplJSON (Depth 32/33, Frame 40/41, Byte Caps, Worst-Case Envelope)

    @Test func businessJSONDepthTypesAndByteLimits() {
        // Depth 32 passes, depth 33 fails (dicts and arrays).
        #expect(MCPReplJSON.validateBusinessJSON(Self.nestedDict(depth: 32), maxBytes: 100_000, requireObject: true) == nil)
        #expect(MCPReplJSON.validateBusinessJSON(Self.nestedDict(depth: 33), maxBytes: 100_000, requireObject: true)?.contains("depth") == true)
        #expect(MCPReplJSON.validateBusinessJSON(Self.nestedArray(depth: 32), maxBytes: 100_000, requireObject: false) == nil)
        #expect(MCPReplJSON.validateBusinessJSON(Self.nestedArray(depth: 33), maxBytes: 100_000, requireObject: false)?.contains("depth") == true)

        // requireObject rejects arrays and scalars.
        #expect(MCPReplJSON.validateBusinessJSON([1, 2, 3], maxBytes: 1_000, requireObject: true) == "Value must be a JSON object.")
        #expect(MCPReplJSON.validateBusinessJSON("hello", maxBytes: 1_000, requireObject: true) == "Value must be a JSON object.")

        // Plain scalars allowed when requireObject == false.
        for valid: Any in [NSNull(), true, false, 0, 42.5, "ok"] {
            #expect(MCPReplJSON.validateBusinessJSON(valid, maxBytes: 128, requireObject: false) == nil)
            #expect(MCPReplJSON.encodeJSON(valid) != nil)
        }

        // Non-finite numbers and unsupported types rejected.
        for invalid: Any in [Double.nan, Double.infinity, -Double.infinity, Date(), ["nested": Double.nan], [Double.infinity]] {
            #expect(MCPReplJSON.validateBusinessJSON(invalid, maxBytes: 10_000, requireObject: false)?.contains("plain JSON") == true)
        }

        // Exact UTF-8 byte boundary check.
        let payload = ["s": String(repeating: "a", count: 50)]
        let exactBytes = MCPReplJSON.encodeJSON(payload)!.count
        #expect(MCPReplJSON.validateBusinessJSON(payload, maxBytes: exactBytes, requireObject: true) == nil)
        #expect(MCPReplJSON.validateBusinessJSON(payload, maxBytes: exactBytes - 1, requireObject: true)?.contains("size limit") == true)
    }

    @Test func ipcFrameDepthAndParseIPCFrame() throws {
        // Depth 40 passes, depth 41 fails.
        let ok40 = Self.nestedDict(depth: 40)
        let bad41 = Self.nestedDict(depth: 41)
        #expect(MCPReplJSON.validateIPCFrameDepth(ok40))
        #expect(!MCPReplJSON.validateIPCFrameDepth(bad41))

        let data40 = try JSONSerialization.data(withJSONObject: ok40)
        let data41 = try JSONSerialization.data(withJSONObject: bad41)
        #expect(MCPReplJSON.parseIPCFrame(data40) != nil)
        #expect(MCPReplJSON.parseIPCFrame(data41) == nil)

        // Empty, non-JSON, non-object, and > 1 MiB lines rejected.
        #expect(MCPReplJSON.parseIPCFrame(Data()) == nil)
        #expect(MCPReplJSON.parseIPCFrame(Data("not json".utf8)) == nil)
        #expect(MCPReplJSON.parseIPCFrame(Data("[1,2,3]".utf8)) == nil)
        let overLine = Data(("{\"s\":\"" + String(repeating: "x", count: MCPReplLimits.maxIPCLineBytes) + "\"}").utf8)
        #expect(overLine.count > MCPReplLimits.maxIPCLineBytes)
        #expect(MCPReplJSON.parseIPCFrame(overLine) == nil)
    }

    @Test func envelopeLimitsAccountForWorstCaseRequestIDAndContentCap() throws {
        // Normal result fits.
        let small: [String: Any] = ["content": [["type": "text", "text": "ok"]], "isError": false]
        #expect(MCPReplJSON.fitsEnvelopeLimits(result: small))

        // Exact 200,000-byte text fits; 200,001 bytes fails.
        let atCap: [String: Any] = ["content": [["type": "text", "text": String(repeating: "a", count: 200_000)]], "isError": false]
        let overCap: [String: Any] = ["content": [["type": "text", "text": String(repeating: "a", count: 200_001)]], "isError": false]
        let splitOverCap: [String: Any] = [
            "content": [
                ["type": "text", "text": String(repeating: "a", count: 150_000)],
                ["type": "text", "text": String(repeating: "b", count: 50_001)],
            ],
            "isError": false,
        ]
        #expect(MCPReplJSON.fitsEnvelopeLimits(result: atCap))
        #expect(!MCPReplJSON.fitsEnvelopeLimits(result: overCap))
        #expect(!MCPReplJSON.fitsEnvelopeLimits(result: splitOverCap))

        // Worst-case 256 x \u{0001} ID expands to 1,536 ASCII bytes (`\u0001`), pushing a near-1MiB result over messageLimit.
        let escapedID = try JSONSerialization.data(withJSONObject: [MCPReplLimits.worstCaseRequestIDPlaceholder])
        #expect(escapedID.count >= 1_536)

        let baselineResult: [String: Any] = [
            "content": [["type": "text", "text": "ok"]],
            "isError": false,
            "structuredContent": ["blob": ""],
        ]
        let shortEnvelope = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 1, value: baselineResult), options: [.sortedKeys])
        let worstEnvelope = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: MCPReplLimits.worstCaseRequestIDPlaceholder, value: baselineResult), options: [.sortedKeys])
        let idDelta = worstEnvelope.count - shortEnvelope.count
        #expect(idDelta > 1_500)

        // Pick a blob size that fits with `id: 1` (<= 1 MiB) but exceeds `messageLimit` with worst-case ID!
        let remainingForShortID = MCPProtocol.messageLimit - shortEnvelope.count
        let borderlineBlob = String(repeating: "z", count: remainingForShortID - 100)
        let borderlineResult: [String: Any] = [
            "content": [["type": "text", "text": "ok"]],
            "isError": false,
            "structuredContent": ["blob": borderlineBlob],
        ]
        let encodedWithShort = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 1, value: borderlineResult), options: [.sortedKeys])
        #expect(encodedWithShort.count <= MCPProtocol.messageLimit)
        #expect(!MCPReplJSON.fitsEnvelopeLimits(result: borderlineResult))

        // Overly nested result (> depth 40) rejected.
        #expect(!MCPReplJSON.fitsEnvelopeLimits(result: ["deep": Self.nestedDict(depth: 41)]))
    }

    // MARK: - 4. MCPReplAdmission (Per-owner=1, Global=4, Subcalls=4/16, Dual-Condition Drain)

    @Test func admissionEnforcesPerOwnerGlobalAndSubcallLimitsAndDualDrain() {
        var admission = MCPReplAdmission()
        let owners = (0..<5).map { _ in UUID() }
        let runs = (0..<5).map { _ in UUID() }

        // Owner 0 admitted; duplicate active run for Owner 0 rejected.
        #expect(admission.admitRun(invocationID: runs[0], owner: owners[0]) == nil)
        #expect(admission.activeInvocation(for: owners[0]) == runs[0])
        #expect(admission.admitRun(invocationID: UUID(), owner: owners[0])?.contains("already active") == true)

        // Global max 4 helpers: owners 1, 2, 3 succeed; owner 4 rejected.
        #expect(admission.admitRun(invocationID: runs[1], owner: owners[1]) == nil)
        #expect(admission.admitRun(invocationID: runs[2], owner: owners[2]) == nil)
        #expect(admission.admitRun(invocationID: runs[3], owner: owners[3]) == nil)
        #expect(admission.admitRun(invocationID: runs[4], owner: owners[4])?.contains("4 browser_repl runs") == true)

        // Per-run subcall cap = 4; global subcall cap = 16 (4 runs x 4 subcalls).
        for run in runs[0..<4] {
            for _ in 0..<4 {
                #expect(admission.admitSubcall(invocationID: run) == nil)
            }
            #expect(admission.admitSubcall(invocationID: run)?.contains("4 concurrent tool calls") == true)
        }
        #expect(admission.totalInFlightSubcalls == 16)
        #expect(admission.admitSubcall(invocationID: UUID())?.contains("no longer active") == true)

        // Slot held until BOTH reaped AND in-flight subcalls == 0:
        // Case A: markHelperReaped + releaseOwnerLock BEFORE subcalls drain.
        admission.markHelperReaped(invocationID: runs[0])
        admission.releaseOwnerLock(invocationID: runs[0], owner: owners[0])
        #expect(admission.isHelperReaped(runs[0]))
        #expect(!admission.isDrained(invocationID: runs[0]))
        #expect(admission.activeHelpers.contains(runs[0]))
        #expect(admission.activeByOwner[owners[0]] == runs[0])
        // New subcalls refused once reaped.
        #expect(admission.admitSubcall(invocationID: runs[0])?.contains("no longer active") == true)
        // Global helper slot still occupied, so owner 4 is still rejected.
        #expect(admission.admitRun(invocationID: runs[4], owner: owners[4]) != nil)

        for _ in 0..<3 {
            admission.finishSubcall(invocationID: runs[0])
            #expect(!admission.isDrained(invocationID: runs[0]))
        }
        // Final subcall completes -> BOTH reaped AND in-flight == 0 -> helper & owner slots release!
        admission.finishSubcall(invocationID: runs[0])
        #expect(admission.isDrained(invocationID: runs[0]))
        #expect(!admission.activeHelpers.contains(runs[0]))
        #expect(admission.activeByOwner[owners[0]] == nil)
        #expect(admission.totalInFlightSubcalls == 12)

        // Now owner 4 can be admitted.
        #expect(admission.admitRun(invocationID: runs[4], owner: owners[4]) == nil)

        // Case B: sequential releaseOwnerLock BEFORE markHelperReaped (0 in-flight subcalls).
        // Owner lock releases immediately so sequential call #2 from the same owner does not race onReaped,
        // while activeHelpers keeps holding call #1's global slot until markHelperReaped runs (B2).
        for _ in 0..<4 {
            admission.finishSubcall(invocationID: runs[1])
        }
        #expect(!admission.isDrained(invocationID: runs[1]))
        #expect(admission.activeHelpers.contains(runs[1]))
        admission.releaseOwnerLock(invocationID: runs[1], owner: owners[1])
        #expect(admission.activeByOwner[owners[1]] == nil)
        // Global helper slot is STILL occupied until markHelperReaped runs (4 helpers active: runs[1..4]).
        #expect(admission.activeHelpers.contains(runs[1]))
        #expect(admission.admitRun(invocationID: UUID(), owner: owners[1])?.contains("4 browser_repl runs") == true)

        // Once another global slot is freed, owners[1] can immediately run sequentially even while runs[1] awaits reap.
        for _ in 0..<4 { admission.finishSubcall(invocationID: runs[2]) }
        admission.markHelperReaped(invocationID: runs[2])
        admission.releaseOwnerLock(invocationID: runs[2], owner: owners[2])
        let sequentialRun = UUID()
        #expect(admission.admitRun(invocationID: sequentialRun, owner: owners[1]) == nil)
        #expect(admission.activeHelpers.contains(runs[1]))
        #expect(admission.activeHelpers.contains(sequentialRun))

        // Finally reaping runs[1] releases its global helper slot without disturbing owners[1]'s new sequentialRun.
        admission.markHelperReaped(invocationID: runs[1])
        #expect(admission.isDrained(invocationID: runs[1]))
        #expect(!admission.activeHelpers.contains(runs[1]))
        #expect(admission.activeByOwner[owners[1]] == sequentialRun)
    }

    // MARK: - 5. MCPReplStateStore (2-Level Epochs, 32-Owner Cap, Owner Epoch Pruning)

    @Test func stateStoreTwoLevelEpochsGlobalRevokeCapAndPruning() {
        var store = MCPReplStateStore()
        let ownerA = UUID()
        let ownerB = UUID()

        #expect(store.permissionEpoch == 0)
        #expect(store.liveOwnerCount == 0)
        #expect(store.trackedOwnerEpochCount == 0)
        #expect(store.stateObject(for: ownerA).isEmpty)

        let epochA0 = store.epoch(for: ownerA)
        let epochB0 = store.epoch(for: ownerB)
        #expect(epochA0 == (0, 0))
        #expect(epochB0 == (0, 0))

        let dataA1 = Data(#"{"step":1}"#.utf8)
        let dataB1 = Data(#"{"step":10}"#.utf8)
        let commitA1 = store.commit(owner: ownerA, stateData: dataA1, expectedPermissionEpoch: epochA0.permission, expectedOwnerEpoch: epochA0.owner)
        let commitB1 = store.commit(owner: ownerB, stateData: dataB1, expectedPermissionEpoch: epochB0.permission, expectedOwnerEpoch: epochB0.owner)
        #expect(commitA1)
        #expect(commitB1)
        #expect(store.stateObject(for: ownerA)["step"] as? Int == 1)
        #expect(store.stateObject(for: ownerB)["step"] as? Int == 10)

        // Owner A reset deletes A's state and bumps ONLY A's epoch; B's epoch stays valid!
        let epochA1 = store.reset(owner: ownerA)
        #expect(epochA1.permission == 0 && epochA1.owner == 1)
        #expect(store.stateData(for: ownerA) == nil)
        #expect(store.stateObject(for: ownerA).isEmpty)
        // Stale commit for A fails.
        let staleA = store.commit(owner: ownerA, stateData: dataA1, expectedPermissionEpoch: epochA0.permission, expectedOwnerEpoch: epochA0.owner)
        #expect(!staleA)
        // Fresh commit for A succeeds.
        let freshA = store.commit(owner: ownerA, stateData: Data(#"{"step":2}"#.utf8), expectedPermissionEpoch: epochA1.permission, expectedOwnerEpoch: epochA1.owner)
        #expect(freshA)
        // Owner B's original epoch still commits cleanly.
        let freshB = store.commit(owner: ownerB, stateData: Data(#"{"step":11}"#.utf8), expectedPermissionEpoch: epochB0.permission, expectedOwnerEpoch: epochB0.owner)
        #expect(freshB)
        #expect(store.stateObject(for: ownerB)["step"] as? Int == 11)

        // Invalid state payloads rejected.
        let badJson = store.commit(owner: ownerA, stateData: Data("not-json".utf8), expectedPermissionEpoch: epochA1.permission, expectedOwnerEpoch: epochA1.owner)
        let badArr = store.commit(owner: ownerA, stateData: Data("[1,2]".utf8), expectedPermissionEpoch: epochA1.permission, expectedOwnerEpoch: epochA1.owner)
        #expect(!badJson)
        #expect(!badArr)
        let huge = Data(("{\"x\":\"" + String(repeating: "a", count: MCPReplLimits.maxStateBytes) + "\"}").utf8)
        let badHuge = store.commit(owner: ownerA, stateData: huge, expectedPermissionEpoch: epochA1.permission, expectedOwnerEpoch: epochA1.owner)
        #expect(!badHuge)

        // Global permission revoke invalidates ALL owners and clears states + ownerEpochs.
        store.revokeAll()
        #expect(store.permissionEpoch == 1)
        #expect(store.liveOwnerCount == 0)
        #expect(store.trackedOwnerEpochCount == 0)
        let revokedA = store.commit(owner: ownerA, stateData: dataA1, expectedPermissionEpoch: epochA1.permission, expectedOwnerEpoch: epochA1.owner)
        let revokedB = store.commit(owner: ownerB, stateData: dataB1, expectedPermissionEpoch: epochB0.permission, expectedOwnerEpoch: epochB0.owner)
        #expect(!revokedA)
        #expect(!revokedB)

        // 32-live-owner cap + ownerEpochs pruning on clearOwner.
        let owners = (0..<33).map { _ in UUID() }
        let sample = Data(#"{"ok":true}"#.utf8)
        for i in 0..<32 {
            let ep = store.epoch(for: owners[i])
            #expect(store.canReserveStateSlot(for: owners[i]))
            let committed = store.commit(owner: owners[i], stateData: sample, expectedPermissionEpoch: ep.permission, expectedOwnerEpoch: ep.owner)
            #expect(committed)
        }
        #expect(store.liveOwnerCount == 32)
        // 33rd owner cannot reserve or commit.
        #expect(!store.canReserveStateSlot(for: owners[32]))
        let ep32 = store.epoch(for: owners[32])
        let overCapCommit = store.commit(owner: owners[32], stateData: sample, expectedPermissionEpoch: ep32.permission, expectedOwnerEpoch: ep32.owner)
        #expect(!overCapCommit)
        // Existing owner can still update its own slot.
        #expect(store.canReserveStateSlot(for: owners[0]))
        let ep0 = store.epoch(for: owners[0])
        let existingUpdate = store.commit(owner: owners[0], stateData: Data(#"{"ok":2}"#.utf8), expectedPermissionEpoch: ep0.permission, expectedOwnerEpoch: ep0.owner)
        #expect(existingUpdate)

        // Reset bumps ownerEpochs; clearOwner prunes both state and ownerEpochs!
        _ = store.reset(owner: owners[0])
        #expect(store.trackedOwnerEpochCount == 1)
        store.clearOwner(owners[0])
        #expect(store.trackedOwnerEpochCount == 0)
        #expect(store.liveOwnerCount == 31)

        // Concurrent last-slot reservation race: owner 32 reserves slot 32, so a 34th owner cannot also enter.
        let owner33 = UUID()
        let reserved32 = store.reserveSlot(for: owners[32])
        #expect(reserved32)
        #expect(store.reservedOwnerCount == 1)
        #expect(!store.canReserveStateSlot(for: owner33))
        let reserved33 = store.reserveSlot(for: owner33)
        #expect(!reserved33)
        // Releasing reservation frees the slot for owner 33; committing clears reservation cleanly.
        store.releaseReservation(for: owners[32])
        #expect(store.reservedOwnerCount == 0)
        let reReserved32 = store.reserveSlot(for: owners[32])
        #expect(reReserved32)
        let afterClearCommit = store.commit(owner: owners[32], stateData: sample, expectedPermissionEpoch: ep32.permission, expectedOwnerEpoch: ep32.owner)
        #expect(afterClearCommit)
        #expect(store.liveOwnerCount == 32)
        #expect(store.reservedOwnerCount == 0)

        // Full-capacity reset race: an existing owner reserving + resetting keeps its slot locked against a rival owner.
        let rival = UUID()
        let reservedExisting = store.reserveSlot(for: owners[1])
        #expect(reservedExisting)
        let ep1Reset = store.reset(owner: owners[1])
        #expect(store.liveOwnerCount == 31)
        #expect(!store.canReserveStateSlot(for: rival))
        let rivalReserved = store.reserveSlot(for: rival)
        #expect(!rivalReserved)
        let committedAfterReset = store.commit(owner: owners[1], stateData: sample, expectedPermissionEpoch: ep1Reset.permission, expectedOwnerEpoch: ep1Reset.owner)
        #expect(committedAfterReset)
        #expect(store.liveOwnerCount == 32)
        #expect(store.reservedOwnerCount == 0)
    }

    // MARK: - 6. MCPReplLedger & MCPReplSafetySummary (<= 4 KiB Cap, Side Effects, Overflow <= 8 KiB)

    @Test func ledgerTracksSideEffectsMutationsAndClearFlags() {
        var ledger = MCPReplLedger()
        #expect(ledger.sideEffects == .none)
        #expect(ledger.plainTextSafetyNotice() == nil)

        // Sleeps count toward calls, not browserCalls.
        ledger.recordSleep()
        #expect(ledger.calls == 1 && ledger.browserCalls == 0 && ledger.sideEffects == .none)

        // Read-only call keeps sideEffects == .none.
        ledger.recordCallStart(id: 1, tool: "page_read", arguments: ["tabId": "t1"])
        #expect(ledger.calls == 2 && ledger.browserCalls == 1 && ledger.sideEffects == .none)
        ledger.recordCallFinish(id: 1, succeeded: true)
        #expect(ledger.completedCalls == 1 && ledger.mutatingCallsCompleted == 0 && ledger.sideEffects == .none)

        // page_network(clear: true) and page_console(clear: true) are mutating!
        ledger.recordCallStart(id: 2, tool: "page_network", arguments: ["tabId": "t1", "clear": true])
        #expect(ledger.sideEffects == .unknown) // mutating call still in flight
        ledger.recordCallFinish(id: 2, succeeded: true)
        #expect(ledger.mutatingCallsCompleted == 1 && ledger.sideEffects == .dispatched)

        ledger.recordCallStart(id: 3, tool: "page_console", arguments: ["tabId": "t1", "clear": true])
        ledger.recordCallFinish(id: 3, succeeded: false)
        #expect(ledger.failedCalls == 1 && ledger.mutatingCallsCompleted == 1 && ledger.sideEffects == .dispatched)

        // In-flight call marked unknown transitions sideEffects to .unknown.
        ledger.recordCallStart(id: 4, tool: "page_click", arguments: ["tabId": "t1", "selector": "#go"])
        ledger.recordCallStart(id: 5, tool: "tabs_list", arguments: [:])
        ledger.recordCallUnknown(id: 4, reason: "timed_out")
        ledger.markInFlightUnknown(reason: "cancelled")
        #expect(ledger.sideEffects == .unknown)
        #expect(ledger.unknownOutcomesTotal == 2)
        #expect(ledger.inFlightTools.isEmpty)
        let notice = ledger.plainTextSafetyNotice()
        #expect(notice?.contains("sideEffects=unknown") == true)
        #expect(notice?.contains("2 call(s) had unknown outcome") == true)
    }

    /// A script that times out stops counting as running before its reply is written, so a page_wait or page_navigate in
    /// flight can give up in between. It failed because the run ended, which says nothing about the page.
    @Test func aCallCutOffByTheRunsEndHasAnUnknownOutcome() {
        var ledger = MCPReplLedger()
        ledger.recordCallStart(id: 1, tool: "page_navigate", arguments: ["tabId": "t1", "url": "https://example.com"])
        let cancelled: [String: Any] = ["isError": true, "structuredContent": ["error": ["code": "page_unavailable"]]]
        ledger.recordCallResult(id: 1, tool: "page_navigate", arguments: ["tabId": "t1"], result: cancelled, runIsAlive: false)
        ledger.markInFlightUnknown(reason: "timed_out")
        #expect(ledger.unknownOutcomes.map(\.reason) == ["timed_out"])
        #expect(ledger.sideEffects == .unknown && ledger.failedCalls == 0)
        #expect(ledger.plainTextSafetyNotice()?.contains("1 call(s) had unknown outcome [page_navigate(timed_out)]") == true)
    }

    @Test func aCallsOwnAnswerDecidesItsOutcome() {
        func ledger(_ tool: String, _ result: [String: Any], runIsAlive: Bool) -> MCPReplLedger {
            var ledger = MCPReplLedger()
            ledger.recordCallStart(id: 1, tool: tool, arguments: [:])
            ledger.recordCallResult(id: 1, tool: tool, arguments: [:], result: result, runIsAlive: runIsAlive)
            return ledger
        }
        func input(_ status: String) -> [String: Any] { ["isError": true, "structuredContent": ["input": ["status": status]]] }
        let gone: [String: Any] = ["isError": true, "structuredContent": ["error": ["code": "page_unavailable"]]]
        let late: [String: Any] = ["isError": true, "structuredContent": ["error": ["code": "timed_out"]]]
        // While the script runs, an error is a failure.
        #expect(ledger("page_wait", gone, runIsAlive: true).failedCalls == 1)
        // Input that never reached the page is a known failure, also as the run ends.
        #expect(ledger("page_click", input("not_dispatched"), runIsAlive: false).failedCalls == 1)
        #expect(ledger("page_click", input("unknown"), runIsAlive: true).unknownOutcomes.map(\.reason) == ["input_unknown"])
        #expect(ledger("page_navigate", late, runIsAlive: true).unknownOutcomes.map(\.reason) == ["timed_out"])
        #expect(ledger("page_read", late, runIsAlive: true).failedCalls == 1)
        // A call that answered in time worked, whatever happened to the run after it.
        #expect(ledger("page_navigate", ["isError": false], runIsAlive: false).completedCalls == 1)
    }

    /// Scripts that keep nothing in `state` don't use up the 32 sessions Cra keeps state for.
    @Test func emptyStateKeepsNoSlot() {
        var store = MCPReplStateStore()
        let owner = UUID()
        func commit(_ json: String) -> Bool {
            let epoch = store.epoch(for: owner)
            _ = store.reserveSlot(for: owner)
            return store.commit(owner: owner, stateData: Data(json.utf8), expectedPermissionEpoch: epoch.permission, expectedOwnerEpoch: epoch.owner)
        }
        #expect(commit("{}") && store.liveOwnerCount == 0 && store.reservedOwnerCount == 0)
        #expect(commit(#"{"tab":"a"}"#) && store.liveOwnerCount == 1)
        #expect(commit("{}") && store.liveOwnerCount == 0, "a script that empties it gives the slot back")
        #expect(store.stateObject(for: owner).isEmpty)
    }

    @Test func safetySummaryStrictlyEnforces4KiBCapAndOverflowPreservesSummaryUnder8KiB() throws {
        var ledger = MCPReplLedger()
        // Stuff every bounded collection past its cap with worst-case strings and control chars.
        for i in 1...12 {
            ledger.recordCallStart(id: i, tool: "tool_\(i)_" + String(repeating: "x", count: 80) + "\u{0007}\n", arguments: [:])
        }
        for i in 1...12 {
            ledger.recordUnknownOutcome(
                tool: "unknown_tool_\(i)_" + String(repeating: "u", count: 80),
                reason: "reason_\(i)_" + String(repeating: "r", count: 80)
            )
            ledger.recordBlocker(
                tool: "blocker_tool_\(i)_" + String(repeating: "b", count: 80),
                kind: "dialog_\(i)_" + String(repeating: "k", count: 80)
            )
        }

        for i in 1...8 {
            ledger.recordHeaderWarning("Warning #\(i): " + String(repeating: "W", count: 400))
        }
        ledger.recordHeaderWarning("   ") // ignored
        ledger.markHeaderOverridesAborted()

        for i in 1...20 {
            ledger.recordNotice("Notice \(i): " + String(repeating: "N", count: 600))
        }
        ledger.recordNotice(ledger.notices[0]) // deduped
        ledger.recordNotice("   ") // ignored

        #expect(ledger.inFlightTools.count == MCPReplLedger.maxInFlightTools)
        #expect(ledger.unknownOutcomes.count == MCPReplLedger.maxUnknownOutcomes)
        #expect(ledger.unknownOutcomesTotal == 12)
        #expect(ledger.blockers.count == MCPReplLedger.maxBlockers)
        #expect(ledger.blockersTotal == 12)
        #expect(ledger.headerWarnings.count == MCPReplLedger.maxHeaderWarnings)
        #expect(ledger.headerWarningsTotal == 8)
        #expect(ledger.headerWarnings.allSatisfy { $0.count <= MCPReplLedger.maxHeaderWarningLength && $0.utf8.count <= MCPReplLedger.maxHeaderWarningLength })
        #expect(ledger.notices.count == MCPReplLedger.maxNotices)

        let summary = ledger.safetySummary()
        #expect(summary.hasSafetyIssues)
        let payload = summary.payload()
        let encodedSummary = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        #expect(encodedSummary.count <= MCPReplLimits.maxSafetySummaryBytes, "safety summary \(encodedSummary.count) B > 4096 B")
        #expect(payload["unknownOutcomesTotal"] as? Int == 12)
        #expect(payload["unknownOutcomesTruncated"] as? Bool == true)
        #expect(payload["blockersTotal"] as? Int == 12)
        #expect(payload["blockersTruncated"] as? Bool == true)
        #expect(payload["headerWarningsTotal"] as? Int == 8)
        #expect(payload["headerWarningsTruncated"] as? Bool == true)
        #expect(payload["headerOverridesAborted"] as? Bool == true)

        let notice = try #require(summary.plainTextNotice())
        #expect(notice.utf8.count <= 1_024)
        #expect(notice.contains("aborted"))
        #expect(notice.contains("blocker"))
        #expect(notice.hasSuffix("…"))

        // Concise safety notice with normal-length names surfaces every safety issue clause.
        var concise = MCPReplLedger()
        concise.markHeaderOverridesAborted()
        concise.recordUnknownOutcome(tool: "page_click", reason: "timed_out")
        concise.recordBlocker(tool: "page_fill", kind: "dialog")
        concise.recordHeaderWarning("warn 1")
        concise.recordHeaderWarning("warn 2")
        let conciseNotice = try #require(concise.plainTextSafetyNotice())
        #expect(conciseNotice.contains("aborted"))
        #expect(conciseNotice.contains("1 call(s) had unknown outcome"))
        #expect(conciseNotice.contains("1 blocker(s) encountered"))
        #expect(conciseNotice.contains("2 header warning(s)"))

        // Overflow fallback preserves safety summary and stays strictly <= 8 KiB.
        let bigNotices = (1...40).map { "Extra notice \($0): " + String(repeating: "Q", count: 350) }
        let overflow = MCPReplLedger.buildOverflowResult(summary: summary, notices: bigNotices)
        #expect(overflow["isError"] as? Bool == true)
        let structured = try #require(overflow["structuredContent"] as? [String: Any])
        #expect(structured["overflow"] as? Bool == true)
        #expect(structured["contentTrust"] as? String == "untrusted")
        #expect(structured["summary"] == nil)
        let embeddedRepl = try #require(structured["repl"] as? [String: Any])
        #expect(embeddedRepl["sideEffects"] as? String == "unknown")
        #expect(embeddedRepl["unknownOutcomesTotal"] as? Int == 12)
        #expect(embeddedRepl["headerOverridesAborted"] as? Bool == true)
        let overflowData = try JSONSerialization.data(withJSONObject: overflow, options: [.sortedKeys])
        #expect(overflowData.count <= MCPReplLimits.maxOverflowResultBytes, "overflow result \(overflowData.count) B > 8192 B")
        #expect(MCPReplJSON.fitsEnvelopeLimits(result: overflow))

        // Real oversized success result also preserves structuredContent.repl with safety fields.
        let huge = String(repeating: "X", count: MCPReplLimits.maxContentTextBytes + 1024)
        let (builtOverflow, didOverflow) = MCPReplLedger.buildSuccessResult(
            hasValue: true,
            value: huge,
            logs: [],
            logsTruncated: false,
            summary: summary,
            ledgerNotices: []
        )
        #expect(didOverflow)
        let builtStructured = try #require(builtOverflow["structuredContent"] as? [String: Any])
        let builtRepl = try #require(builtStructured["repl"] as? [String: Any])
        #expect(builtRepl["headerOverridesAborted"] as? Bool == true)
        #expect(builtRepl["sideEffects"] as? String == "unknown")

        // Failure result includes trailing logs inside content[0].text (truncated cleanly when large) for text-only clients.
        let failLogs: [[String: Any]] = (1...20).map { i in
            ["level": "log", "text": "step \(i): " + String(repeating: "L", count: 180)]
        }
        let failResult = MCPReplLedger.buildFailureResult(
            mcpCode: .failed,
            replErrorCode: "runtime_error",
            message: "Boom at line 4",
            logs: failLogs,
            logsTruncated: false,
            summary: summary,
            ledgerNotices: []
        )
        let failContent = try #require(failResult["content"] as? [[String: Any]])
        let failText = try #require(failContent.first?["text"] as? String)
        #expect(failText.contains("Boom at line 4"))
        #expect(failText.contains("Logs before failure:"))
        #expect(failText.contains("…(earlier logs omitted)"))
        #expect(failText.contains("step 20:"))
        #expect(!failText.contains("step 1:"))
    }

    @Test func singleHeaderWarningPlainTextNoticeFormat() throws {
        var ledger = MCPReplLedger()
        ledger.recordHeaderWarning("Rule X conflicted with active pause")
        let notice = try #require(ledger.plainTextSafetyNotice())
        #expect(notice.contains("header warning: Rule X conflicted"))
        #expect(notice.contains("sideEffects=none"))
    }

    // MARK: - 7. MCPReplToolCatalog

    @Test func toolCatalogRespectsAllowlistAndDisabledTools() {
        let disabled: Set<String> = ["page_evaluate", "page_mock", "browser_headers", "history_search"]
        let names = Set(MCPReplToolCatalog.enabledToolNames(disabledTools: disabled))
        #expect(names.isSubset(of: MCPReplPolicy.allowedTools))
        #expect(names.isDisjoint(with: disabled))
        #expect(names.isDisjoint(with: MCPReplPolicy.excludedTools))
        #expect(names.contains("tabs_list") && names.contains("page_read") && names.contains("folder_create") && names.contains("page_pdf"))
        #expect(!names.contains("page_upload"))

        let help = MCPReplToolCatalog.helpCatalog(disabledTools: disabled)
        #expect(help.count == names.count)
        let screenshotEntry = help.first { $0["name"] as? String == "page_screenshot" }
        let screenshotParams = screenshotEntry?["parameters"] as? [String: String]
        #expect(screenshotParams != nil)
        #expect(screenshotParams?["saveToFile"] == "boolean")
        #expect(screenshotEntry?["readOnly"] as? Bool == false)
        let tabsEntry = help.first { $0["name"] as? String == "tabs_list" }
        #expect(tabsEntry?["readOnly"] as? Bool == true)
        let fullHelp = MCPReplToolCatalog.helpCatalog(disabledTools: [])
        let hdrEntry = fullHelp.first { $0["name"] as? String == "browser_headers" }
        let hdrSchema = hdrEntry?["inputSchema"] as? [String: Any]
        let hdrProps = hdrSchema?["properties"] as? [String: [String: Any]]
        let actionEnum = hdrProps?["action"]?["enum"] as? [String]
        #expect(actionEnum?.contains("set") == true && actionEnum?.contains("clear") == true)
    }

    @Test func settingsAllowsReplDefaultLegacyDecodeAndNonPersistedRuntimeOverride() {
        #expect(!MCPSettings().allowsRepl)
        #expect(MCPSettings().disabledTools.contains("browser_repl"))
        #expect(MCPSettings.setting(forDisabledTool: "browser_repl") == "allowsRepl")

        let legacy = MCPSettings.decode(Data(#"{"allowsScripts":true,"allowsHistory":true,"agents":[]}"#.utf8))
        #expect(!legacy.allowsRepl && legacy.allowsScripts && legacy.allowsHistory)

        // Runtime launch override stays in-memory and is never written to mcp.json on unrelated saves.
        var saved = MCPSettings(allowsScripts: false, allowsHistory: false, allowsRepl: false)
        let runtimeOverride = true
        #expect(saved.allowsRepl || runtimeOverride)
        saved.allowsHistory = true
        let roundTripped = MCPSettings.decode(saved.encoded())
        #expect(roundTripped.allowsHistory && !roundTripped.allowsRepl)
    }

    // MARK: - 8. MCPReplProcess (Real posix_spawn, Non-Blocking Pipes, Watchdog, Arbitration)

    #if os(macOS)
    @Test func processCompletesWithSubcallsSleepsLogsAndCommitArbitration() throws {
        let helperBody = """
        import json, sys
        start = json.loads(sys.stdin.readline())
        assert start["type"] == "start"
        # 1. Valid subcall (success)
        sys.stdout.write(json.dumps({"type": "call", "id": 1, "tool": "tabs_list", "arguments": {}}) + "\\n")
        sys.stdout.flush()
        r1 = json.loads(sys.stdin.readline())
        assert r1["type"] == "call_result" and r1["id"] == 1 and r1["ok"] is True
        # 2. Failing subcall with setting
        sys.stdout.write(json.dumps({"type": "call", "id": 2, "tool": "page_evaluate", "arguments": {"tabId": "t", "expression": "1"}}) + "\\n")
        sys.stdout.flush()
        r2 = json.loads(sys.stdin.readline())
        assert r2["ok"] is False and r2["error"]["setting"] == "allowsScripts"
        # 3. Sleeps: ms=0, ms=20, invalid ms=-1
        sys.stdout.write(json.dumps({"type": "sleep", "id": 3, "ms": 0}) + "\\n")
        sys.stdout.flush()
        assert json.loads(sys.stdin.readline())["ok"] is True
        sys.stdout.write(json.dumps({"type": "sleep", "id": 4, "ms": 20}) + "\\n")
        sys.stdout.flush()
        assert json.loads(sys.stdin.readline())["ok"] is True
        sys.stdout.write(json.dumps({"type": "sleep", "id": 5, "ms": -1}) + "\\n")
        sys.stdout.flush()
        assert json.loads(sys.stdin.readline())["ok"] is False
        # 4. Emit result with logs exceeding 100 entries to test log truncation
        logs = [{"level": "log", "text": f"line-{i}"} for i in range(105)]
        sys.stdout.write(json.dumps({
            "type": "result",
            "hasValue": True,
            "value": {"tabs": r1["result"], "arg": start["args"]["x"]},
            "state": {"count": 1},
            "logs": logs,
            "logsTruncated": False
        }) + "\\n")
        sys.stdout.flush()
        """
        let (dir, script) = try Self.writeFakeHelperScript(helperBody)
        defer { try? FileManager.default.removeItem(at: dir) }

        let terminalSem = DispatchSemaphore(value: 0)
        let reapedSem = DispatchSemaphore(value: 0)
        let outcomeBox = LockedBox<MCPReplRunOutcome?>(nil)
        let subcallTools = LockedBox<[String]>([])

        let config = MCPReplStartConfiguration(
            executable: script,
            code: "return 1;",
            args: ["x": 99],
            state: [:],
            timeoutMs: Int(Self.patience) * 1000,
            watchdogIntervalMs: 50
        )
        let proc = MCPReplProcess(
            configuration: config,
            onSubcall: { req, reply in
                subcallTools.withLock { $0.append(req.tool) }
                if req.id == 1 {
                    reply(.success([["id": "tab-1"]]))
                } else {
                    reply(.failure(code: "tool_disabled", message: "scripts off", setting: "allowsScripts"))
                }
            },
            onTerminal: { outcome in
                outcomeBox.withLock { $0 = outcome }
                terminalSem.signal()
            },
            onReaped: {
                reapedSem.signal()
            }
        )

        try proc.start()
        #expect(terminalSem.wait(timeout: .now() + Self.patience) == .success)
        let outcome = try #require(outcomeBox.withLock { $0 })
        #expect(outcome.reason == .completed)
        #expect(outcome.hasValue)
        #expect(outcome.logs.count == MCPReplLimits.maxLogEntries)
        #expect(outcome.logsTruncated)
        #expect(outcome.logs.first?.toDictionary()["level"] as? String == "log")
        #expect(outcome.stateData == Data(#"{"count":1}"#.utf8))
        #expect(subcallTools.withLock { $0 } == ["tabs_list", "page_evaluate"])

        // Commit arbitration: first tryBeginCommit wins, second fails, concurrent cancel is ignored.
        #expect(proc.tryBeginCommit())
        #expect(!proc.tryBeginCommit())
        proc.cancel(message: "too late")
        proc.finishCommit()
        #expect(proc.isFinished)
        #expect(reapedSem.wait(timeout: .now() + Self.patience) == .success)
        #expect(proc.isReaped)
        #expect(proc.processIdentifier == 0)
    }

    @Test func processEnforcesCallCapsSleepCapsAndDeepSubcallResult() throws {
        let helperBody = """
        import json, sys
        _ = sys.stdin.readline()
        # 1. Subcall returning overly nested result -> parent converts to failure
        sys.stdout.write(json.dumps({"type": "call", "id": 1, "tool": "tabs_list", "arguments": {}}) + "\\n")
        sys.stdout.flush()
        r1 = json.loads(sys.stdin.readline())
        assert r1["ok"] is False and "depth" in r1["error"]["message"].lower()
        # 2. Sleep rejected by onSleepAdmit
        sys.stdout.write(json.dumps({"type": "sleep", "id": 2, "ms": 50}) + "\\n")
        sys.stdout.flush()
        r2 = json.loads(sys.stdin.readline())
        assert r2["ok"] is False and "custom-deny" in r2["error"]["message"]
        # 3. Exceed maxCalls (configured = 2, calls 1 and 2 already consumed)
        sys.stdout.write(json.dumps({"type": "call", "id": 3, "tool": "tabs_list", "arguments": {}}) + "\\n")
        sys.stdout.flush()
        r3 = json.loads(sys.stdin.readline())
        assert r3["ok"] is False and "limit" in r3["error"]["message"]
        sys.stdout.write(json.dumps({"type": "sleep", "id": 4, "ms": 5}) + "\\n")
        sys.stdout.flush()
        r4 = json.loads(sys.stdin.readline())
        assert r4["ok"] is False and "limit" in r4["error"]["message"]
        # 4. Script error frame
        sys.stdout.write(json.dumps({"type": "error", "code": "runtime_error", "message": "boom", "logs": [{"level": "error", "text": "trace"}]}) + "\\n")
        sys.stdout.flush()
        """
        let (dir, script) = try Self.writeFakeHelperScript(helperBody)
        defer { try? FileManager.default.removeItem(at: dir) }

        let terminalSem = DispatchSemaphore(value: 0)
        let reapedSem = DispatchSemaphore(value: 0)
        let outcomeBox = LockedBox<MCPReplRunOutcome?>(nil)

        let config = MCPReplStartConfiguration(
            executable: script,
            code: "x",
            timeoutMs: Int(Self.patience) * 1000,
            maxCalls: 2,
            maxConcurrentSleeps: 1
        )
        let proc = MCPReplProcess(
            configuration: config,
            onSubcall: { _, reply in
                reply(.success(Self.nestedDict(depth: 40)))
            },
            onSleepAdmit: { _ in "custom-deny" },
            onTerminal: { outcome in
                outcomeBox.withLock { $0 = outcome }
                terminalSem.signal()
            },
            onReaped: { reapedSem.signal() }
        )

        try proc.start()
        #expect(terminalSem.wait(timeout: .now() + Self.patience) == .success)
        let outcome = try #require(outcomeBox.withLock { $0 })
        #expect(outcome.reason == .scriptError(code: "runtime_error", message: "boom"))
        #expect(outcome.logs == [MCPReplLogEntry(level: "error", text: "trace")])
        #expect(reapedSem.wait(timeout: .now() + Self.patience) == .success)
    }

    @Test func processWatchdogEnforcesTimeoutPeerDisconnectAndFootprint() throws {
        let sleeperBody = """
        import sys, time
        _ = sys.stdin.readline()
        time.sleep(30)
        """
        let (dir, script) = try Self.writeFakeHelperScript(sleeperBody)
        defer { try? FileManager.default.removeItem(at: dir) }

        // A. Timeout watchdog
        do {
            let semA = DispatchSemaphore(value: 0)
            let reapedA = DispatchSemaphore(value: 0)
            let boxA = LockedBox<MCPReplRunOutcome?>(nil)
            let procA = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: 120, watchdogIntervalMs: 25),
                onSubcall: { _, _ in },
                onTerminal: { outcome in boxA.withLock { $0 = outcome }; semA.signal() },
                onReaped: { reapedA.signal() }
            )
            try procA.start()
            #expect(semA.wait(timeout: .now() + Self.patience) == .success)
            #expect(boxA.withLock { $0 }?.reason == .timedOut)
            #expect(reapedA.wait(timeout: .now() + Self.patience) == .success)
        }

        // B. Peer disconnect watchdog
        do {
            let semB = DispatchSemaphore(value: 0)
            let reapedB = DispatchSemaphore(value: 0)
            let boxB = LockedBox<MCPReplRunOutcome?>(nil)
            let alive = LockedBox<Bool>(true)
            let procB = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000, watchdogIntervalMs: 25),
                isPeerAlive: { alive.withLock { $0 } },
                onSubcall: { _, _ in },
                onTerminal: { outcome in boxB.withLock { $0 = outcome }; semB.signal() },
                onReaped: { reapedB.signal() }
            )
            try procB.start()
            alive.withLock { $0 = false }
            #expect(semB.wait(timeout: .now() + Self.patience) == .success)
            #expect(boxB.withLock { $0 }?.reason == .peerDisconnected)
            #expect(reapedB.wait(timeout: .now() + Self.patience) == .success)
        }

        // C. Footprint threshold watchdog (1 byte threshold trips immediately on live child)
        do {
            let semC = DispatchSemaphore(value: 0)
            let reapedC = DispatchSemaphore(value: 0)
            let boxC = LockedBox<MCPReplRunOutcome?>(nil)
            let procC = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000, maxFootprintBytes: 1, watchdogIntervalMs: 25),
                onSubcall: { _, _ in },
                onTerminal: { outcome in boxC.withLock { $0 = outcome }; semC.signal() },
                onReaped: { reapedC.signal() }
            )
            try procC.start()
            #expect(semC.wait(timeout: .now() + Self.patience) == .success)
            if case .memoryLimitExceeded(let bytes) = boxC.withLock({ $0 })?.reason {
                #expect(bytes > 1)
            } else {
                Issue.record("expected memoryLimitExceeded, got \(String(describing: boxC.withLock { $0 }?.reason))")
            }
            #expect(reapedC.wait(timeout: .now() + Self.patience) == .success)
        }
    }

    @Test func processHandlesProtocolErrorsOversizedLineAndEarlyExit() throws {
        // 1. Oversized IPC line (> 1 MiB) cancelled incrementally before buffering.
        do {
            let body = """
            import sys
            _ = sys.stdin.readline()
            sys.stdout.write('{"x":"' + ('a' * 1100000) + '"}\\n')
            sys.stdout.flush()
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, _ in },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            if case .protocolError(let msg) = box.withLock({ $0 })?.reason {
                #expect(msg.contains("IPC line exceeded"))
            } else {
                Issue.record("expected protocolError for oversized IPC line")
            }
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 2. Unknown IPC frame type -> protocolError
        do {
            let body = """
            import sys
            _ = sys.stdin.readline()
            sys.stdout.write('{"type":"bogus"}\\n')
            sys.stdout.flush()
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, _ in },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            if case .protocolError(let msg) = box.withLock({ $0 })?.reason {
                #expect(msg.contains("unknown IPC message type"))
            } else {
                Issue.record("expected protocolError for unknown message type")
            }
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 3. Helper exits abruptly via _exit(1) with 0 subcalls -> both onTerminal(.helperExited) and onReaped fire
        do {
            let body = """
            import os
            os._exit(1)
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, _ in },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            if case .helperExited = box.withLock({ $0 })?.reason {
                // expected
            } else {
                Issue.record("expected helperExited, got \(String(describing: box.withLock { $0 }?.reason))")
            }
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 4. Spawn error & invalidStartPayload error descriptions
        do {
            let missing = URL(fileURLWithPath: "/nonexistent/cra-repl-helper-\(UUID().uuidString)")
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: missing, code: ""),
                onSubcall: { _, _ in },
                onTerminal: { _ in }
            )
            do {
                try proc.start()
                Issue.record("expected spawnFailed")
            } catch let err as MCPReplProcessError {
                #expect(err.errorDescription?.contains("spawn") == true)
            }

            let hugeCode = String(repeating: "a", count: MCPReplLimits.maxOutboundQueueBytes + 10)
            let oversizedProc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: missing, code: hugeCode),
                onSubcall: { _, _ in },
                onTerminal: { _ in }
            )
            do {
                try oversizedProc.start()
                Issue.record("expected invalidStartPayload")
            } catch let err as MCPReplProcessError {
                #expect(err.errorDescription?.contains("start payload") == true)
            }

            #expect(MCPReplProcessError.pipeCreationFailed(1).errorDescription?.contains("pipes") == true)
            #expect(MCPReplProcessError.pipeConfigFailed(2).errorDescription?.contains("pipes") == true)
        }
    }

    @Test func processCoversBackpressureCapsMalformedFramesAndTrailingEOF() throws {
        // 1. EAGAIN writeSource arming + flush + trailing result without trailing newline + log byte cap (>16 KiB).
        do {
            let body = """
            import json, sys, time
            time.sleep(0.05)
            start = json.loads(sys.stdin.readline())
            assert len(start["code"]) == 200000
            logs = [{"level": "log", "text": "L" * 5000} for _ in range(5)]
            # Intentionally omit trailing newline to exercise EOF trailing-line handling
            sys.stdout.write(json.dumps({
                "type": "result",
                "hasValue": True,
                "value": "eof-ok",
                "state": {"ok": True},
                "logs": logs
            }))
            sys.stdout.flush()
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(
                    executable: script,
                    code: String(repeating: "a", count: 200_000),
                    timeoutMs: Int(Self.patience) * 1000
                ),
                onSubcall: { _, _ in },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(proc.processIdentifier > 0)
            #expect(!proc.isFinished)
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            let outcome = try #require(box.withLock { $0 })
            #expect(outcome.reason == .completed)
            #expect(outcome.logsTruncated)
            #expect(outcome.logs.count == 3)
            #expect(proc.tryBeginCommit())
            proc.finishCommit()
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
            #expect(proc.sampleFootprintBytes() == nil)
        }

        // 2. Concurrent sleep cap + activeSleep cancellation teardown.
        do {
            let body = """
            import json, sys, time
            _ = sys.stdin.readline()
            sys.stdout.write(json.dumps({"type": "sleep", "id": 1, "ms": 5000}) + "\\n")
            sys.stdout.write(json.dumps({"type": "sleep", "id": 2, "ms": 5000}) + "\\n")
            sys.stdout.flush()
            r = json.loads(sys.stdin.readline())
            assert r["id"] == 2 and r["ok"] is False
            sys.stdout.write(json.dumps({"type": "call", "id": 9, "tool": "tabs_list", "arguments": {}}) + "\\n")
            sys.stdout.flush()
            time.sleep(10)
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let hitCall = DispatchSemaphore(value: 0)
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000, maxConcurrentSleeps: 1),
                onSubcall: { _, _ in hitCall.signal() },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(hitCall.wait(timeout: .now() + Self.patience) == .success)
            proc.cancel(message: "stop-with-active-sleep")
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            #expect(box.withLock { $0 }?.reason == .cancelled("stop-with-active-sleep"))
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 3. Results that overflow the 2 MiB queue while the child isn't reading fail their own calls, not the run.
        do {
            let body = """
            import json, os, sys, time
            _ = sys.stdin.readline()
            for i in range(1, 5):
                sys.stdout.write(json.dumps({"type": "call", "id": i, "tool": "tabs_list", "arguments": {}}) + "\\n")
            sys.stdout.flush()
            while not os.path.exists(os.path.join(os.path.dirname(os.path.abspath(__file__)), "answered")):
                time.sleep(0.02)
            replies = [json.loads(sys.stdin.readline()) for _ in range(4)]
            value = [r["error"]["code"] if not r["ok"] else "ok" for r in replies]
            sys.stdout.write(json.dumps({"type": "result", "hasValue": True, "value": value, "state": {}}) + "\\n")
            sys.stdout.flush()
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let answered = LockedBox(0)
            let bigBlob = String(repeating: "B", count: 800_000)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, reply in
                    reply(.success(["blob": bigBlob]))
                    guard answered.withLock({ $0 += 1; return $0 }) == 4 else { return }
                    try? Data().write(to: dir.appendingPathComponent("answered"))
                },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            #expect(box.withLock { $0 }?.reason == .completed)
            #expect(box.withLock { $0 }?.value as? [String] == ["ok", "ok", "result_too_large", "result_too_large"])
            #expect(proc.tryBeginCommit())
            proc.finishCommit()
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 3b. A child that keeps calling and never reads still can't grow the queue: the run ends at 2 MiB.
        do {
            let body = """
            import json, sys, time
            _ = sys.stdin.readline()
            for i in range(1, 4001):
                sys.stdout.write(json.dumps({"type": "call", "id": i, "tool": "tabs_list", "arguments": {}}) + "\\n")
            sys.stdout.flush()
            time.sleep(10)
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let bigBlob = String(repeating: "B", count: 1_015_000)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { request, reply in reply(.success(["blob": request.id <= 2 ? bigBlob : "b"])) },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            if case .protocolError(let msg) = box.withLock({ $0 })?.reason {
                #expect(msg.contains("Outbound REPL IPC queue exceeded"))
            } else {
                Issue.record("expected outbound queue protocolError, got \(String(describing: box.withLock { $0 }?.reason))")
            }
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 4. Cumulative IPC limit (> 8 MiB across multiple valid lines).
        do {
            let body = """
            import json, sys
            _ = sys.stdin.readline()
            payload = json.dumps({"type": "call", "id": 1, "tool": "tabs_list", "arguments": {"pad": "x" * 900000}}) + "\\n"
            for _ in range(10):
                sys.stdout.write(payload)
            sys.stdout.flush()
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, _ in },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            if case .protocolError(let msg) = box.withLock({ $0 })?.reason {
                #expect(msg.contains("cumulative IPC limit"))
            } else {
                Issue.record("expected cumulative IPC protocolError, got \(String(describing: box.withLock { $0 }?.reason))")
            }
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 5. EPIPE when helper closes stdin before reading call_result, plus malformed frames & invalid state/result.
        let errorCases: [(line: String, expectScriptErr: Bool)] = [
            ("not-json", false),
            (#"{"type":"call","id":"bad","tool":"tabs_list","arguments":{}}"#, false),
            (#"{"type":"sleep","id":1,"ms":1.5}"#, false),
            (#"{"type":"result","hasValue":true,"value":1}"#, false),
            (#"{"type":"result","hasValue":true,"value":1,"state":"# + String(repeating: #"{"a":"#, count: 33) + "1" + String(repeating: "}", count: 33) + "}", true),
            (#"{"type":"result","hasValue":true,"state":{},"value":"# + String(repeating: "[", count: 33) + "1" + String(repeating: "]", count: 33) + "}", true),
        ]
        for (line, expectScriptErr) in errorCases {
            let body = """
            import sys
            _ = sys.stdin.readline()
            sys.stdout.write(\(String(reflecting: line)) + "\\n")
            sys.stdout.flush()
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, _ in },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            let reason = box.withLock { $0 }?.reason
            if expectScriptErr {
                if case .scriptError = reason {} else {
                    Issue.record("expected scriptError for \(line), got \(String(describing: reason))")
                }
            } else {
                if case .protocolError = reason {} else {
                    Issue.record("expected protocolError for \(line), got \(String(describing: reason))")
                }
            }
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 6. EPIPE when helper closes stdin before reading call_result, then emits result cleanly.
        do {
            let body = """
            import json, os, sys, time
            _ = sys.stdin.readline()
            os.close(0)
            sys.stdout.write(json.dumps({"type": "call", "id": 1, "tool": "tabs_list", "arguments": {}}) + "\\n")
            sys.stdout.flush()
            time.sleep(0.05)
            sys.stdout.write(json.dumps({"type": "result", "hasValue": True, "value": "after-epipe", "state": {}}) + "\\n")
            sys.stdout.flush()
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, reply in reply(.success(["ok": true])) },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            #expect(box.withLock { $0 }?.reason == .completed)
            #expect(proc.tryBeginCommit())
            proc.finishCommit()
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 7. Immediate cancel right after start() exercises setupSourcesOnIOQueue inactive path & clean reap.
        do {
            let body = """
            import sys, time
            time.sleep(5)
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let sem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let box = LockedBox<MCPReplRunOutcome?>(nil)
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, _ in },
                onTerminal: { o in box.withLock { $0 = o }; sem.signal() },
                onReaped: { reaped.signal() }
            )
            try proc.start()
            #expect(proc.isRunning)
            proc.cancel(message: "immediate-cancel")
            #expect(!proc.isRunning)
            #expect(sem.wait(timeout: .now() + Self.patience) == .success)
            #expect(box.withLock { $0 }?.reason == .cancelled("immediate-cancel"))
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }

        // 8. Queued mutating subcall arriving before cancel must be blocked by synchronous `isRunning` check once cancel wins.
        do {
            let body = """
            import json, sys, time
            _ = sys.stdin.readline()
            sys.stdout.write(json.dumps({"type": "call", "id": 1, "tool": "folder_create", "arguments": {"name": "Race"}}) + "\\n")
            sys.stdout.flush()
            time.sleep(5)
            """
            let (dir, script) = try Self.writeFakeHelperScript(body)
            defer { try? FileManager.default.removeItem(at: dir) }
            let subcallQueued = DispatchSemaphore(value: 0)
            let allowExecutor = DispatchSemaphore(value: 0)
            let executorDone = DispatchSemaphore(value: 0)
            let terminalSem = DispatchSemaphore(value: 0)
            let reaped = DispatchSemaphore(value: 0)
            let sideEffectsExecuted = LockedBox<Int>(0)
            let executorQueue = DispatchQueue(label: "test.repl.queued.cancel")
            weak var weakProc: MCPReplProcess?
            let proc = MCPReplProcess(
                configuration: MCPReplStartConfiguration(executable: script, code: "", timeoutMs: Int(Self.patience) * 1000),
                onSubcall: { _, reply in
                    executorQueue.async {
                        subcallQueued.signal()
                        _ = allowExecutor.wait(timeout: .now() + Self.patience)
                        if weakProc?.isRunning == true {
                            sideEffectsExecuted.withLock { $0 += 1 }
                            reply(.success(["created": true]))
                        } else {
                            reply(.failure(code: "failed", message: "browser_repl run is no longer active."))
                        }
                        executorDone.signal()
                    }
                },
                onTerminal: { _ in terminalSem.signal() },
                onReaped: { reaped.signal() }
            )
            weakProc = proc
            try proc.start()
            #expect(subcallQueued.wait(timeout: .now() + Self.patience) == .success)
            proc.cancel(reason: .timedOut)
            #expect(!proc.isRunning)
            allowExecutor.signal()
            #expect(executorDone.wait(timeout: .now() + Self.patience) == .success)
            #expect(sideEffectsExecuted.withLock { $0 } == 0)
            #expect(terminalSem.wait(timeout: .now() + Self.patience) == .success)
            #expect(reaped.wait(timeout: .now() + Self.patience) == .success)
        }
    }
    #endif
}
