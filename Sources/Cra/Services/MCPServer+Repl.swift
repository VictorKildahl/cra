import AppKit
import CraCore
import Foundation

@MainActor
final class ActiveReplRun {
    let id: UUID
    let owner: UUID
    let agentName: String?
    let clientID: Int32
    let timeoutMs: Int
    let reply: MCPReply?
    let finishOnEOF: (() -> Void)?
    let canContinue: () -> Bool
    let completion: ([String: Any]) -> Void
    let startPermissionEpoch: UInt64
    let startOwnerEpoch: UInt64

    var process: MCPReplProcess?
    var ledger = MCPReplLedger()
    var tempTabs: Set<UUID> = []
    var headerOverridesAborted = false
    var seenHeaderWarnings: Set<String> = []
    var finalized = false
    var isCancelledOrTerminated = false

    init(
        id: UUID,
        owner: UUID,
        agentName: String?,
        clientID: Int32,
        timeoutMs: Int,
        reply: MCPReply?,
        finishOnEOF: (() -> Void)?,
        canContinue: @escaping () -> Bool,
        completion: @escaping ([String: Any]) -> Void,
        startPermissionEpoch: UInt64,
        startOwnerEpoch: UInt64
    ) {
        self.id = id
        self.owner = owner
        self.agentName = agentName
        self.clientID = clientID
        self.timeoutMs = timeoutMs
        self.reply = reply
        self.finishOnEOF = finishOnEOF
        self.canContinue = canContinue
        self.completion = completion
        self.startPermissionEpoch = startPermissionEpoch
        self.startOwnerEpoch = startOwnerEpoch
    }
}

extension MCPServer {
    func hasActiveReplRun(for owner: UUID) -> Bool {
        replAdmission.activeInvocation(for: owner) != nil
    }

    func isTempReplTab(_ tabID: UUID) -> Bool {
        activeReplRuns.values.contains { !$0.finalized && $0.tempTabs.contains(tabID) }
    }

    func handleHeaderAbortForRepl(owners: Set<UUID>?) {
        let abortNotice = BrowserHeaders.formatNotice(.abortedByUser)
        for run in activeReplRuns.values where !run.finalized {
            if let owners, !owners.contains(run.owner) { continue }
            run.headerOverridesAborted = true
            run.ledger.markHeaderOverridesAborted()
            if run.seenHeaderWarnings.insert(abortNotice).inserted {
                run.ledger.recordHeaderWarning(abortNotice)
                run.ledger.recordNotice(abortNotice)
            }
        }
    }

    func revokeReplPermissions(reason: String = "Permissions were narrowed while browser_repl was running.") {
        replStateStore.revokeAll()
        let runs = Array(activeReplRuns.values)
        for run in runs where !run.finalized {
            cancelReplRun(run, reason: .cancelled(reason))
        }
    }

    func cancelReplRuns(forClient clientID: Int32, reason: String) {
        let runs = activeReplRuns.values.filter { $0.clientID == clientID && !$0.finalized }
        for run in runs {
            cancelReplRun(run, reason: .peerDisconnected)
        }
    }

    func cancelReplRuns(forOwner owner: UUID, clearState: Bool, reason: String) {
        if clearState {
            replStateStore.clearOwner(owner)
        }
        let runs = activeReplRuns.values.filter { $0.owner == owner && !$0.finalized }
        for run in runs {
            cancelReplRun(run, reason: .cancelled(reason))
        }
    }

    func cancelAllReplRuns(clearAllState: Bool, reason: String) {
        if clearAllState {
            replStateStore.revokeAll()
        }
        let runs = Array(activeReplRuns.values)
        for run in runs where !run.finalized {
            cancelReplRun(run, reason: .cancelled(reason))
        }
    }

    func runRepl(
        _ arguments: [String: Any],
        owner: UUID,
        agentName: String?,
        clientID: Int32,
        reply: MCPReply?,
        finishOnEOF: (() -> Void)?,
        canContinue: @escaping () -> Bool,
        completion: @escaping ([String: Any]) -> Void
    ) {
        guard effectiveAllowsRepl else {
            completion(MCPError.content(MCPReplPolicy.disabledReason, code: .toolDisabled, setting: "allowsRepl"))
            return
        }
        guard canContinue(), isReplSessionActive(owner: owner) else {
            completion(MCPError.content("MCP session is no longer active.", code: .pageUnavailable))
            return
        }
        guard let executable = Self.replHelperExecutableURL() else {
            completion(MCPError.content("CraPluginHost helper binary is unavailable.", code: .pageUnavailable))
            return
        }
        guard let code = arguments["code"] as? String else {
            completion(MCPError.content("browser_repl needs code.", code: .invalidArgument))
            return
        }
        let scriptArgs = arguments["args"] as? [String: Any] ?? [:]
        let reset = arguments["reset"] as? Bool == true
        let requestedTimeout: Int? = (arguments["timeoutMs"] as? NSNumber).flatMap { number in
            guard CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
            return number.intValue
        }
        let timeoutMs = MCPReplLimits.clampedTimeoutMs(requestedTimeout)

        guard replStateStore.canReserveStateSlot(for: owner) else {
            completion(MCPError.content(
                "Cra already holds browser_repl state for \(MCPReplLimits.maxStateOwners) active sessions. Close or wait for idle sessions to expire.",
                code: .failed
            ))
            return
        }

        let invocationID = UUID()
        if let refusal = replAdmission.admitRun(invocationID: invocationID, owner: owner) {
            completion(MCPError.content(refusal, code: .failed))
            return
        }

        let epochs: (permission: UInt64, owner: UInt64)
        if reset {
            epochs = replStateStore.reset(owner: owner)
        } else {
            epochs = replStateStore.epoch(for: owner)
        }
        let initialState = replStateStore.stateObject(for: owner)
        let helpCatalog = MCPReplToolCatalog.helpCatalog(disabledTools: effectiveDisabledTools)

        let run = ActiveReplRun(
            id: invocationID,
            owner: owner,
            agentName: agentName,
            clientID: clientID,
            timeoutMs: timeoutMs,
            reply: reply,
            finishOnEOF: finishOnEOF,
            canContinue: canContinue,
            completion: completion,
            startPermissionEpoch: epochs.permission,
            startOwnerEpoch: epochs.owner
        )
        activeReplRuns[invocationID] = run
        syncHeaderNotices(for: run)

        let config = MCPReplStartConfiguration(
            executable: executable,
            code: code,
            args: scriptArgs,
            state: initialState,
            helpCatalog: helpCatalog,
            timeoutMs: timeoutMs
        )

        let process = MCPReplProcess(
            configuration: config,
            isPeerAlive: { clientID < 0 || MCPConnection.peerCanReceive(clientID) },
            onSubcall: { [weak self, weak run] request, respond in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let run else {
                            respond(.failure(code: "failed", message: "browser_repl run is no longer active."))
                            return
                        }
                        self.handleReplSubcall(run: run, request: request, respond: respond)
                    }
                }
            },
            onSleepAdmit: { [weak run] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        run?.ledger.recordSleep()
                    }
                }
                return nil
            },
            onTerminal: { [weak self, weak run] outcome in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let run else { return }
                        self.finalizeReplRun(run, outcome: outcome)
                    }
                }
            },
            onReaped: { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.replAdmission.markHelperReaped(invocationID: invocationID)
                        self.removeReplRunIfFinishedAndDrained(invocationID)
                    }
                }
            }
        )
        run.process = process

        reply?.setOnCancel { [weak self, weak run] in
            let cancelAction: @MainActor () -> Void = {
                guard let self, let run else { return }
                self.cancelReplRun(run, reason: .cancelled("browser_repl was cancelled."))
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated { cancelAction() }
            } else {
                DispatchQueue.main.async { MainActor.assumeIsolated { cancelAction() } }
            }
        }

        do {
            try process.start()
        } catch {
            reply?.setOnCancel(nil)
            run.finalized = true
            run.isCancelledOrTerminated = true
            replAdmission.markHelperReaped(invocationID: invocationID)
            replAdmission.releaseOwnerLock(invocationID: invocationID, owner: owner)
            activeReplRuns.removeValue(forKey: invocationID)
            completion(MCPError.content(error.localizedDescription, code: .failed))
        }
    }

    // MARK: - Subcall Dispatch

    private func handleReplSubcall(
        run: ActiveReplRun,
        request: MCPReplSubcallRequest,
        respond: @escaping (MCPReplSubcallResponse) -> Void
    ) {
        guard !run.finalized, !run.isCancelledOrTerminated, run.canContinue(), effectiveAllowsRepl else {
            respond(.failure(code: "failed", message: "browser_repl run is no longer active."))
            return
        }

        // Record any pending Abort/Pause/Conflict notices into the append-only ledger BEFORE an inner call can mutate them.
        syncHeaderNotices(for: run)

        if let problem = MCPReplPolicy.problem(subcall: request.tool, arguments: request.arguments) {
            respond(.failure(code: "invalid_argument", message: problem))
            return
        }
        if effectiveDisabledTools.contains(request.tool) {
            let setting = MCPSettings.setting(forDisabledTool: request.tool)
            respond(.failure(code: "tool_disabled", message: replOffReason(for: request.tool), setting: setting))
            return
        }
        if let problem = MCPProtocol.problem(name: request.tool, arguments: request.arguments) {
            respond(.failure(code: "invalid_argument", message: problem))
            return
        }
        if request.tool == "browser_headers",
           (request.arguments["action"] as? String) == "set",
           run.headerOverridesAborted {
            respond(.failure(
                code: "failed",
                message: "Header overrides were aborted by the user during this browser_repl run; inspect state before setting new rules."
            ))
            return
        }
        if let refusal = replAdmission.admitSubcall(invocationID: run.id) {
            respond(.failure(code: "failed", message: refusal))
            return
        }

        run.ledger.recordCallStart(id: request.id, tool: request.tool, arguments: request.arguments)

        let innerCanContinue: () -> Bool = { [weak self, weak run] in
            guard let self, let run else { return false }
            return !run.finalized && !run.isCancelledOrTerminated && run.canContinue()
                && self.effectiveAllowsRepl
                && self.replStateStore.epoch(for: run.owner) == (run.startPermissionEpoch, run.startOwnerEpoch)
        }

        runReplInnerTool(
            request.tool,
            arguments: request.arguments,
            owner: run.owner,
            agentName: run.agentName,
            clientID: run.clientID,
            canContinue: innerCanContinue
        ) { [weak self, weak run] mcpResult in
            guard let self else {
                respond(.failure(code: "page_unavailable", message: "Cra MCP server is unavailable."))
                return
            }
            guard let run else {
                respond(.failure(code: "failed", message: "browser_repl run is no longer active."))
                return
            }
            defer {
                self.replAdmission.finishSubcall(invocationID: run.id)
                self.removeReplRunIfFinishedAndDrained(run.id)
            }

            let isError = mcpResult["isError"] as? Bool == true
            let structured = mcpResult["structuredContent"] as? [String: Any]

            // Track and enforce cleanup of temporary tabs opened by `cra.withTab`.
            if request.tempTab && request.tool == "tab_open" && !isError,
               let tabID = Self.extractTabID(from: mcpResult) {
                if run.finalized || run.isCancelledOrTerminated {
                    if !self.closeReplTempTab(tabID, owner: run.owner) {
                        run.ledger.recordUnclosedTempTab(tabID.uuidString)
                    }
                } else {
                    run.tempTabs.insert(tabID)
                }
            } else if request.tool == "tab_close" && !isError,
                      let rawID = request.arguments["tabId"] as? String,
                      let closedID = UUID(uuidString: rawID) {
                run.tempTabs.remove(closedID)
            }

            self.syncHeaderNotices(for: run)

            if let blocker = structured?["blocker"] as? [String: Any],
               let kind = blocker["kind"] as? String {
                run.ledger.recordBlocker(tool: request.tool, kind: kind)
            }

            if !run.finalized {
                if isError {
                    let inputStatus = (structured?["input"] as? [String: Any])?["status"] as? String
                    let errCode = (structured?["error"] as? [String: Any])?["code"] as? String
                    if inputStatus == "unknown" {
                        run.ledger.recordCallUnknown(id: request.id, reason: "input_unknown")
                    } else if errCode == "timed_out" && MCPReplPolicy.isMutating(tool: request.tool, arguments: request.arguments) {
                        run.ledger.recordCallUnknown(id: request.id, reason: "timed_out")
                    } else {
                        run.ledger.recordCallFinish(id: request.id, succeeded: false)
                    }
                } else {
                    run.ledger.recordCallFinish(id: request.id, succeeded: true)
                }
            }

            respond(Self.subcallResponse(from: mcpResult))
        }
    }

    // MARK: - Finalization & Cancellation

    private func cancelReplRun(_ run: ActiveReplRun, reason: MCPReplTerminationReason) {
        guard !run.finalized else { return }
        run.isCancelledOrTerminated = true
        cleanupTempTabs(for: run)
        run.process?.cancel(reason: reason)
    }

    private func finalizeReplRun(_ run: ActiveReplRun, outcome: MCPReplRunOutcome) {
        if case .completed = outcome.reason {
            finalizeCompletedReplRun(run, outcome: outcome)
            return
        }

        guard !run.finalized else { return }
        run.finalized = true
        run.isCancelledOrTerminated = true
        run.reply?.setOnCancel(nil)

        cleanupTempTabs(for: run)
        run.ledger.markInFlightUnknown(reason: Self.terminationTag(for: outcome.reason))
        syncHeaderNotices(for: run)

        let summary = run.ledger.safetySummary()
        let canDeliverReply: Bool
        switch outcome.reason {
        case .peerDisconnected:
            canDeliverReply = false
        default:
            canDeliverReply = run.canContinue() && run.reply?.isPending != false && run.reply?.isCancelled != true
        }

        if canDeliverReply {
            let errorResult = buildFailureResult(outcome: outcome, summary: summary, run: run)
            _ = BrowserHeadersService.shared.consumeAllPendingNotices(for: run.owner)
            run.completion(errorResult)
        } else {
            if run.headerOverridesAborted && isLive(run.owner) {
                BrowserHeadersService.shared.rearmPendingAbort(for: run.owner)
            }
            if let finishOnEOF = run.finishOnEOF {
                finishOnEOF()
            } else {
                let errorResult = buildFailureResult(outcome: outcome, summary: summary, run: run)
                run.completion(errorResult)
            }
        }

        replAdmission.releaseOwnerLock(invocationID: run.id, owner: run.owner)
        removeReplRunIfFinishedAndDrained(run.id)
    }

    private func finalizeCompletedReplRun(_ run: ActiveReplRun, outcome: MCPReplRunOutcome) {
        guard !run.finalized else { return }

        // Verify epochs and session/reply liveness BEFORE trying to commit.
        let currentEpochs = replStateStore.epoch(for: run.owner)
        guard effectiveAllowsRepl,
              currentEpochs.permission == run.startPermissionEpoch,
              currentEpochs.owner == run.startOwnerEpoch,
              run.canContinue(),
              run.reply?.isPending != false,
              run.reply?.isCancelled != true else {
            cancelReplRun(run, reason: .cancelled("Permissions or session state changed before browser_repl could commit."))
            return
        }

        // Single synchronous @MainActor assembly -> envelope check -> atomic tryBeginCommit() -> state commit -> completion.
        cleanupTempTabs(for: run)
        syncHeaderNotices(for: run)

        let summary = run.ledger.safetySummary()
        let (validatedResult, overflowed) = buildSuccessResult(outcome: outcome, summary: summary, run: run)

        guard let process = run.process, process.tryBeginCommit() else {
            // A concurrent watchdog timeout or cancel won on `stateLock`; its `onTerminal` handles delivery.
            return
        }

        run.finalized = true
        run.reply?.setOnCancel(nil)

        if !overflowed, let stateData = outcome.stateData {
            _ = replStateStore.commit(
                owner: run.owner,
                stateData: stateData,
                expectedPermissionEpoch: run.startPermissionEpoch,
                expectedOwnerEpoch: run.startOwnerEpoch
            )
        }
        _ = BrowserHeadersService.shared.consumeAllPendingNotices(for: run.owner)
        run.completion(validatedResult)
        process.finishCommit()

        replAdmission.releaseOwnerLock(invocationID: run.id, owner: run.owner)
        removeReplRunIfFinishedAndDrained(run.id)
    }

    // MARK: - Helpers

    private func removeReplRunIfFinishedAndDrained(_ invocationID: UUID) {
        guard let run = activeReplRuns[invocationID],
              run.finalized,
              replAdmission.isDrained(invocationID: invocationID) else { return }
        activeReplRuns.removeValue(forKey: invocationID)
    }

    private func syncHeaderNotices(for run: ActiveReplRun) {
        let snapshot = BrowserHeadersService.shared.peekPendingNotices(for: run.owner)
        if snapshot.aborted {
            run.headerOverridesAborted = true
            run.ledger.markHeaderOverridesAborted()
        }
        for notice in snapshot.notices where run.seenHeaderWarnings.insert(notice).inserted {
            run.ledger.recordHeaderWarning(notice)
            run.ledger.recordNotice(notice)
        }
    }

    private func cleanupTempTabs(for run: ActiveReplRun) {
        guard !run.tempTabs.isEmpty else { return }
        let tabs = Array(run.tempTabs)
        run.tempTabs.removeAll()
        for tabID in tabs {
            if !closeReplTempTab(tabID, owner: run.owner) {
                run.ledger.recordUnclosedTempTab(tabID.uuidString)
            }
        }
    }

    private func buildSuccessResult(
        outcome: MCPReplRunOutcome,
        summary: MCPReplSafetySummary,
        run: ActiveReplRun
    ) -> (result: [String: Any], overflowed: Bool) {
        let summaryPayload = summary.payload()
        var body: [String: Any] = [
            "ok": true,
            "contentTrust": "untrusted",
            "summary": summaryPayload,
        ]
        if outcome.hasValue {
            body["value"] = outcome.value ?? NSNull()
        }
        if !outcome.logs.isEmpty {
            body["logs"] = outcome.logs.map { $0.toDictionary() }
        }
        if outcome.logsTruncated {
            body["logsTruncated"] = true
        }

        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return (MCPReplLedger.buildOverflowResult(summary: summary, notices: run.ledger.notices), true)
        }
        let text = String(decoding: data, as: UTF8.self)
        guard text.utf8.count <= MCPReplLimits.maxContentTextBytes else {
            return (MCPReplLedger.buildOverflowResult(summary: summary, notices: run.ledger.notices), true)
        }

        var result = MCPProtocol.content(text, failed: false)
        var structured = (result["structuredContent"] as? [String: Any]) ?? [:]
        structured["contentTrust"] = "untrusted"
        structured["repl"] = summaryPayload
        result["structuredContent"] = structured

        result = Self.attachReplNotices(summary: summary, ledgerNotices: run.ledger.notices, to: result)
        guard MCPReplJSON.fitsEnvelopeLimits(result: result) else {
            return (MCPReplLedger.buildOverflowResult(summary: summary, notices: run.ledger.notices), true)
        }
        return (result, false)
    }

    private func buildFailureResult(
        outcome: MCPReplRunOutcome,
        summary: MCPReplSafetySummary,
        run: ActiveReplRun
    ) -> [String: Any] {
        let summaryPayload = summary.payload()
        let mcpCode: MCPError.Code
        let replErrorCode: String
        let message: String
        switch outcome.reason {
        case .completed:
            mcpCode = .failed
            replErrorCode = "failed"
            message = "browser_repl failed."
        case .scriptError(let code, let msg):
            mcpCode = .failed
            replErrorCode = code
            message = msg
        case .timedOut:
            mcpCode = .timedOut
            replErrorCode = "timed_out"
            message = "browser_repl timed out after \(run.timeoutMs) ms. Earlier tool calls may have changed page state; inspect before retrying."
        case .memoryLimitExceeded(let bytes):
            mcpCode = .failed
            replErrorCode = "memory_limit_exceeded"
            message = "browser_repl exceeded the memory limit (\(bytes / (1024 * 1024)) MiB)."
        case .peerDisconnected:
            mcpCode = .failed
            replErrorCode = "peer_disconnected"
            message = "Client disconnected while browser_repl was running."
        case .cancelled(let msg):
            mcpCode = .failed
            replErrorCode = "cancelled"
            message = msg
        case .protocolError(let msg):
            mcpCode = .failed
            replErrorCode = "protocol_error"
            message = msg
        case .helperExited(let status):
            mcpCode = .failed
            replErrorCode = "helper_exited"
            message = "browser_repl helper exited unexpectedly (status \(status))."
        }

        var result = MCPError.content(message, code: mcpCode)
        var structured = (result["structuredContent"] as? [String: Any]) ?? [:]
        structured["contentTrust"] = "untrusted"
        structured["repl"] = summaryPayload
        structured["replError"] = ["code": replErrorCode, "message": message]
        if !outcome.logs.isEmpty {
            structured["logs"] = outcome.logs.map { $0.toDictionary() }
        }
        if outcome.logsTruncated {
            structured["logsTruncated"] = true
        }
        result["structuredContent"] = structured

        result = Self.attachReplNotices(summary: summary, ledgerNotices: run.ledger.notices, to: result)
        guard MCPReplJSON.fitsEnvelopeLimits(result: result) else {
            return MCPReplLedger.buildOverflowResult(summary: summary, notices: run.ledger.notices, message: message)
        }
        return result
    }

    private static func attachReplNotices(
        summary: MCPReplSafetySummary,
        ledgerNotices: [String],
        to baseResult: [String: Any]
    ) -> [String: Any] {
        var result = baseResult
        var attached: Set<String> = []
        if let safetyNotice = summary.plainTextNotice(), attached.insert(safetyNotice).inserted {
            result = MCPProtocol.attachingNotice(safetyNotice, to: result)
        }
        for notice in ledgerNotices where attached.insert(notice).inserted {
            result = MCPProtocol.attachingNotice(notice, to: result)
        }
        return result
    }

    private static func terminationTag(for reason: MCPReplTerminationReason) -> String {
        switch reason {
        case .completed: return "completed"
        case .scriptError(let code, _): return code
        case .timedOut: return "timed_out"
        case .memoryLimitExceeded: return "memory_limit"
        case .peerDisconnected: return "disconnected"
        case .cancelled: return "cancelled"
        case .protocolError: return "protocol_error"
        case .helperExited: return "helper_exited"
        }
    }

    private static func extractTabID(from mcpResult: [String: Any]) -> UUID? {
        guard let content = mcpResult["content"] as? [[String: Any]],
              let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
              let dict = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let raw = dict["tabId"] as? String else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    private static func subcallResponse(from mcpResult: [String: Any]) -> MCPReplSubcallResponse {
        let content = mcpResult["content"] as? [[String: Any]] ?? []
        let structured = mcpResult["structuredContent"] as? [String: Any]
        let isError = mcpResult["isError"] as? Bool == true

        var texts: [String] = []
        var images: [[String: Any]] = []
        for item in content {
            switch item["type"] as? String {
            case "text":
                if let text = item["text"] as? String { texts.append(text) }
            case "image":
                if let data = item["data"] as? String, let mime = item["mimeType"] as? String {
                    images.append(["mimeType": mime, "data": data])
                }
            default:
                break
            }
        }

        if isError {
            let errObj = structured?["error"] as? [String: Any]
            let code = errObj?["code"] as? String ?? "failed"
            let setting = errObj?["setting"] as? String
            let message = texts.first ?? "Tool call failed."
            return .failure(code: code, message: message, setting: setting, result: structured)
        }

        if images.isEmpty {
            guard !texts.isEmpty else { return .success(NSNull()) }
            if texts.count == 1 {
                if let parsed = try? JSONSerialization.jsonObject(with: Data(texts[0].utf8), options: [.fragmentsAllowed]) {
                    return .success(parsed)
                }
                return .success(texts[0])
            }
            if let parsed = try? JSONSerialization.jsonObject(with: Data(texts[0].utf8), options: []) as? [String: Any] {
                var merged = parsed
                merged["notices"] = Array(texts.dropFirst())
                return .success(merged)
            }
            return .success(["text": texts.joined(separator: "\n"), "parts": texts])
        }

        var payload: [String: Any] = ["images": images]
        if let firstText = texts.first,
           let parsed = try? JSONSerialization.jsonObject(with: Data(firstText.utf8), options: []) as? [String: Any] {
            for (k, v) in parsed { payload[k] = v }
            if texts.count > 1 { payload["notices"] = Array(texts.dropFirst()) }
        } else if !texts.isEmpty {
            payload["text"] = texts.joined(separator: "\n")
        }
        return .success(payload)
    }

    private static func replHelperExecutableURL() -> URL? {
        guard let dir = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let url = dir.appendingPathComponent("CraPluginHost")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }
}
