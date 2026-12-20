import AppKit
import CraEngine

struct HandoffWaitHandle {
    let waiterID: UUID
    let tabID: UUID
    let owner: UUID
    let handoffID: UUID
    let clientID: Int32
    let timeoutWork: ScheduledWork
    let reply: MCPReply?
    let finishOnEOF: (() -> Void)?
    let completion: ([String: Any]) -> Void
}

extension MCPServer {
    var waitingHandoffTabs: Set<UUID> { handoffs.waitingTabs() }

    func isWaitingHandoff(_ tab: UUID) -> Bool { handoffs.isWaitingUser(tabID: tab) }

    func openHandoffWindow(tab: UUID) {
        guard handoffs.isWaitingUser(tabID: tab), let window = handoffWindows[tab] else { return }
        window.showHandoffWindow()
    }

    func handleTabHandoff(_ id: UUID, arguments: [String: Any], owner: UUID, clientID: Int32 = -1,
                          reply: MCPReply? = nil, finishOnEOF: (() -> Void)? = nil, app: AppDelegate,
                          completion: @escaping ([String: Any]) -> Void) {
        let action = arguments["action"] as? String ?? ""
        switch action {
        case "start":
            startHandoff(id, reason: arguments["reason"] as? String, owner: owner, app: app, completion: completion)
        case "status":
            guard let snap = handoffs.status(tabID: id, owner: owner) else {
                completion(MCPError.content(MCPProtocol.unknownTab, code: .tabUnavailable)); return
            }
            var result: [String: Any] = ["tabId": id.uuidString, "state": snap.statusName]
            if let hid = snap.lastHandoffID { result["handoffId"] = hid.uuidString }
            completion((try? MCPCDP.content(result)) ?? MCPError.content("Could not read handoff status.", code: .failed))
        case "wait":
            waitHandoff(id, arguments: arguments, owner: owner, clientID: clientID, reply: reply,
                        finishOnEOF: finishOnEOF, app: app, completion: completion)
        case "resume":
            let requestedID = (arguments["handoffId"] as? String).flatMap(UUID.init(uuidString:))
            guard allowsTab(id, owner: owner, app: app), let agent = agentTabs[id], !agent.browser.isClosed else {
                let err = MCPHandoffError.revoked
                completion(MCPError.content(err.localizedDescription, code: err.mcpErrorCode, reason: err.mcpErrorReason)); return
            }
            do {
                let hid = try handoffs.resume(tabID: id, owner: owner, handoffID: requestedID)
                pages[id]?.clearAndPauseObservation()
                if BrowserHeadersService.shared.hasActiveRules {
                    BrowserHeadersService.shared.noteTabAttachmentsChanged()
                    Task { @MainActor in _ = await BrowserHeadersService.shared.syncSessionRules() }
                }
                let result: [String: Any] = [
                    "tabId": id.uuidString,
                    "handoffId": hid.uuidString,
                    "state": "background",
                    "url": agent.browser.currentURL,
                    "title": agent.browser.currentTitle
                ]
                completion((try? MCPCDP.content(result)) ?? MCPError.content("Could not resume tab.", code: .failed))
            } catch {
                completion(Self.handoffErrorContent(error))
            }
        case "cancel":
            do {
                let hid = handoffs.status(tabID: id, owner: owner)?.lastHandoffID
                try handoffs.agentCancel(tabID: id, owner: owner)
                completeHandoffWaiter(forTab: id, state: "cancelled", handoffID: hid)
                destroyUnpromotedHandoffTab(id)
                let result: [String: Any] = ["tabId": id.uuidString, "state": "cancelled"]
                completion((try? MCPCDP.content(result)) ?? MCPError.content("Could not cancel handoff.", code: .failed))
            } catch {
                completion(Self.handoffErrorContent(error))
            }
        default:
            completion(MCPError.content("action must be one of start, status, wait, resume, cancel.", code: .invalidArgument))
        }
    }

    private static func handoffErrorContent(_ error: Error) -> [String: Any] {
        if let err = error as? MCPHandoffError {
            return MCPError.content(err.localizedDescription, code: err.mcpErrorCode, reason: err.mcpErrorReason)
        }
        return MCPError.content(error.localizedDescription, code: .failed)
    }

    private func waitHandoff(_ id: UUID, arguments: [String: Any], owner: UUID, clientID: Int32,
                             reply: MCPReply?, finishOnEOF: (() -> Void)?, app: AppDelegate,
                             completion: @escaping ([String: Any]) -> Void) {
        let requestedID = (arguments["handoffId"] as? String).flatMap(UUID.init(uuidString:))
        let decision: MCPHandoffStore.WaitDecision
        do {
            decision = try handoffs.evaluateWait(
                tabID: id,
                owner: owner,
                handoffID: requestedID,
                keptSession: keptSessionOwners.contains(owner)
            )
        } catch {
            completion(Self.handoffErrorContent(error))
            return
        }
        switch decision {
        case .immediate(let state, let handoffID):
            completion(handoffWaitReply(tabID: id, handoffID: handoffID, state: state.statusName, timedOut: false))
        case .wait(let currentID):
            let waiterID = UUID()
            do {
                try handoffWaiters.register(waiterID: waiterID, tabID: id, owner: owner, handoffID: currentID, clientID: clientID)
            } catch {
                completion(Self.handoffErrorContent(error))
                return
            }
            let timeoutMs = MCPHandoffValidation.waitTimeoutMs(from: arguments)
            let clock = app.composition.clock
            let timeoutWork = clock.after(TimeInterval(timeoutMs) / 1000.0) { [weak self] in
                self?.timeoutHandoffWaiter(waiterID: waiterID)
            }
            let handle = HandoffWaitHandle(
                waiterID: waiterID,
                tabID: id,
                owner: owner,
                handoffID: currentID,
                clientID: clientID,
                timeoutWork: timeoutWork,
                reply: reply,
                finishOnEOF: finishOnEOF,
                completion: completion
            )
            handoffWaitHandles[waiterID] = handle
            refreshHandoffBannerWaiterState(for: id, owner: owner)
            reply?.setOnCancel { [weak self] in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        self?.cancelHandoffWaiter(waiterID: waiterID)
                    }
                } else {
                    Task { @MainActor in
                        self?.cancelHandoffWaiter(waiterID: waiterID)
                    }
                }
            }
        }
    }

    private func handoffWaitReply(tabID: UUID, handoffID: UUID?, state: String, timedOut: Bool) -> [String: Any] {
        var result: [String: Any] = [
            "tabId": tabID.uuidString,
            "state": state,
            "timedOut": timedOut
        ]
        if let handoffID {
            result["handoffId"] = handoffID.uuidString
        }
        return (try? MCPCDP.content(result)) ?? MCPError.content("Could not finish handoff wait.", code: .failed)
    }

    private func refreshHandoffBannerWaiterState(for tabID: UUID, owner: UUID, excludingClient: Int32? = nil) {
        guard let window = handoffWindows[tabID] else { return }
        let state: MCPHandoffWaiterState
        if handoffWaiters.hasActiveWaiter(tabID: tabID) {
            state = .waiting
        } else if let excludingClient {
            state = isLive(owner, excludingClient: excludingClient) ? .connectedNotWaiting : .disconnected
        } else {
            state = isLive(owner) ? .connectedNotWaiting : .disconnected
        }
        window.updateHandoffWaiterState(state)
    }

    private func popWaiterHandle(_ waiter: MCPHandoffWaiterRegistry.Waiter) -> HandoffWaitHandle? {
        guard let handle = handoffWaitHandles.removeValue(forKey: waiter.waiterID) else { return nil }
        handle.timeoutWork.cancel()
        handle.reply?.setOnCancel(nil)
        return handle
    }

    private func timeoutHandoffWaiter(waiterID: UUID) {
        guard let waiter = handoffWaiters.remove(waiterID: waiterID),
              let handle = popWaiterHandle(waiter) else { return }
        refreshHandoffBannerWaiterState(for: waiter.tabID, owner: waiter.owner)
        handle.completion(handoffWaitReply(tabID: waiter.tabID, handoffID: waiter.handoffID, state: "waiting_user", timedOut: true))
    }

    private func cancelHandoffWaiter(waiterID: UUID) {
        guard let waiter = handoffWaiters.remove(waiterID: waiterID),
              let handle = popWaiterHandle(waiter) else { return }
        refreshHandoffBannerWaiterState(for: waiter.tabID, owner: waiter.owner)
        handle.completion(MCPError.content("Handoff wait cancelled.", code: .failed))
    }

    func completeHandoffWaiter(forTab tabID: UUID, state: String, handoffID: UUID? = nil) {
        guard let waiter = handoffWaiters.takeForTab(tabID),
              let handle = popWaiterHandle(waiter) else { return }
        refreshHandoffBannerWaiterState(for: waiter.tabID, owner: waiter.owner)
        handle.completion(handoffWaitReply(tabID: waiter.tabID, handoffID: handoffID ?? waiter.handoffID, state: state, timedOut: false))
    }

    func completeHandoffWaiters(forOwner owner: UUID, state: String) {
        for waiter in handoffWaiters.takeForOwner(owner) {
            guard let handle = popWaiterHandle(waiter) else { continue }
            refreshHandoffBannerWaiterState(for: waiter.tabID, owner: waiter.owner)
            handle.completion(handoffWaitReply(tabID: waiter.tabID, handoffID: waiter.handoffID, state: state, timedOut: false))
        }
    }

    func completeAllHandoffWaiters(state: String) {
        for waiter in handoffWaiters.takeAll() {
            guard let handle = popWaiterHandle(waiter) else { continue }
            handle.completion(handoffWaitReply(tabID: waiter.tabID, handoffID: waiter.handoffID, state: state, timedOut: false))
        }
    }

    func cancelHandoffWaiters(forClient clientID: Int32) {
        for waiter in handoffWaiters.takeForClient(clientID) {
            guard let handle = popWaiterHandle(waiter) else { continue }
            refreshHandoffBannerWaiterState(for: waiter.tabID, owner: waiter.owner, excludingClient: clientID)
            if let finishOnEOF = handle.finishOnEOF {
                finishOnEOF()
            } else {
                handle.completion(MCPError.content("Handoff wait cancelled.", code: .failed))
            }
        }
    }

    private func startHandoff(_ id: UUID, reason: String?, owner: UUID, app: AppDelegate,
                              completion: @escaping ([String: Any]) -> Void) {
        guard !keptSessionOwners.contains(owner) else {
            let err = MCPHandoffError.shortLivedSessionUnsupported
            completion(MCPError.content(err.localizedDescription, code: err.mcpErrorCode, reason: err.mcpErrorReason)); return
        }
        guard allowsTab(id, owner: owner, app: app), let agent = agentTabs[id], agent.owner == owner,
              agent.browser.isCreated, !agent.browser.isClosed else {
            completion(MCPError.content("Tab is not an active background page owned by this connection.", code: .tabUnavailable)); return
        }
        let sanitizedReason = reason.map(MCPProtocol.label).flatMap { $0.isEmpty ? nil : $0 }
        let handoffID = UUID()
        do {
            try handoffs.start(tabID: id, owner: owner, handoffID: handoffID, reason: sanitizedReason, keptSession: false)
        } catch {
            completion(Self.handoffErrorContent(error)); return
        }
        pages[id]?.clearAndPauseObservation()
        if BrowserHeadersService.shared.hasActiveRules {
            BrowserHeadersService.shared.noteTabAttachmentsChanged()
            Task { @MainActor in _ = await BrowserHeadersService.shared.syncSessionRules() }
        }
        let agentName = workingState.agentName(for: owner) ?? "Agent"
        let initialURL = agent.browser.currentURL
        let space = app.store.spaceOrder.first { app.store.profilePath(space: $0) == agent.browser.profilePath }
        let session = AgentHandoffSession(
            tabID: id,
            handoffID: handoffID,
            agentName: agentName,
            reason: sanitizedReason,
            url: initialURL,
            waiterState: handoffWaiters.hasActiveWaiter(tabID: id) ? .waiting : .connectedNotWaiting,
            onReturn: { [weak self] browser in
                self?.handoffReturned(id, browser: browser)
            },
            onCancel: { [weak self] in
                self?.handoffCancelledByUser(id)
            },
            onPromote: { [weak self] in
                self?.handoffPromotedByUser(id)
            },
            onTakeOver: { [weak self] in
                self?.takeOverHandoff(tab: id, session: owner)
            },
            onURLChange: { [weak self] url in
                self?.updateHandoffCardURL(id, owner: owner, agentName: agentName, reason: sanitizedReason, url: url)
            }
        )
        let controller = app.makeHandoffLittleWindow(adopting: agent.browser, handoff: session, space: space)
        handoffWindows[id] = controller
        let cardText = MCPHandoffBanner.sidebarCardText(agentName: agentName, url: initialURL, reason: sanitizedReason)
        handoffCardTexts[id] = cardText
        workingState.noteWorking(tab: id, session: owner, name: agentName, until: .distantFuture)
        workingState.setCard(MCPAgentPresence.AgentCard(tab: id, agent: agentName, text: cardText, at: Date()), session: owner)
        showWorking()
        let result: [String: Any] = [
            "tabId": id.uuidString,
            "handoffId": handoffID.uuidString,
            "state": "waiting_user",
            "shownToUser": false,
            "needsUserOpen": true
        ]
        completion((try? MCPCDP.content(result)) ?? MCPError.content("Could not start handoff.", code: .failed))
    }

    private func updateHandoffCardURL(_ id: UUID, owner: UUID, agentName: String, reason: String?, url: String) {
        guard handoffs.isWaitingUser(tabID: id) else { return }
        let cardText = MCPHandoffBanner.sidebarCardText(agentName: agentName, url: url, reason: reason)
        guard handoffCardTexts[id] != cardText else { return }
        handoffCardTexts[id] = cardText
        workingState.setCard(MCPAgentPresence.AgentCard(tab: id, agent: agentName, text: cardText, at: Date()), session: owner)
        showWorking()
    }

    private func handoffReturned(_ id: UUID, browser: CraBrowser) {
        handoffWindows.removeValue(forKey: id)
        clearHandoffCard(id)
        if let current = agentTabs[id], current.browser === browser {
            let state: String
            do {
                try handoffs.userReturn(tabID: id)
                state = "returned_by_user"
            } catch {
                state = handoffs.status(tabID: id, owner: current.owner)?.statusName ?? "revoked"
            }
            let hid = handoffs.status(tabID: id, owner: current.owner)?.lastHandoffID
            completeHandoffWaiter(forTab: id, state: state, handoffID: hid)
        } else {
            completeHandoffWaiter(forTab: id, state: "revoked")
        }
    }

    private func handoffCancelledByUser(_ id: UUID) {
        handoffWindows.removeValue(forKey: id)
        handoffs.userCancel(tabID: id)
        completeHandoffWaiter(forTab: id, state: "cancelled")
        destroyUnpromotedHandoffTab(id, closeBrowser: false)
    }

    private func handoffPromotedByUser(_ id: UUID) {
        handoffWindows.removeValue(forKey: id)
        handoffs.userPromote(tabID: id)
        completeHandoffWaiter(forTab: id, state: "promoted_to_user")
        clearHandoffCard(id)
        transfers.removeValue(forKey: id)?.close()
        if let tab = agentTabs.removeValue(forKey: id) { MCPPage.removeBlocker(for: tab.browser) }
        pages.removeValue(forKey: id)?.detach()
        pointerPositions.removeValue(forKey: id)
        detachTabForHeaders(id)
        showWorking()
    }

    private func takeOverHandoff(tab id: UUID, session: UUID) {
        if isLive(session) {
            stopFromPill(session: session)
        } else {
            revokeHandoffs(for: session)
        }
    }

    func revokeHandoffs(for session: UUID) {
        let affected = handoffs.revokeSession(owner: session)
        for id in affected {
            completeHandoffWaiter(forTab: id, state: "revoked")
            destroyUnpromotedHandoffTab(id)
        }
    }

    private func destroyUnpromotedHandoffTab(_ id: UUID, closeBrowser: Bool = true) {
        if let w = handoffWindows.removeValue(forKey: id) {
            w.cancelHandoffFromAgentOrRevoke()
        }
        clearHandoffCard(id)
        transfers.removeValue(forKey: id)?.close()
        if let tab = agentTabs.removeValue(forKey: id) {
            MCPPage.removeBlocker(for: tab.browser)
            if closeBrowser, !tab.browser.isClosed { tab.browser.close() }
        }
        pages.removeValue(forKey: id)?.detach()
        pointerPositions.removeValue(forKey: id)
        detachTabForHeaders(id)
        showWorking()
    }

    private func clearHandoffCard(_ id: UUID) {
        handoffCardTexts.removeValue(forKey: id)
        workingState.removeTab(id)
        showWorking()
        for window in app?.mainWindows ?? [] {
            window.dismissAgentPresence(dismissPerPageTabs: [id], hideCursorTabs: [id])
        }
    }

    func debugHandoff(action: String, tab: UUID?) -> String {
        let targetID = tab ?? handoffWindows.keys.first
        switch action {
        case "open":
            guard let id = targetID, let w = handoffWindows[id] else { return "handoff open: none" }
            w.showHandoffWindow()
            return "handoff open: ok"
        case "return":
            guard let id = targetID, let w = handoffWindows[id] else { return "handoff return: none" }
            w.returnHandoffToAgent()
            return "handoff return: ok"
        case "cancel":
            guard let id = targetID, let w = handoffWindows[id] else { return "handoff cancel: none" }
            w.closeWindow()
            return "handoff cancel: ok"
        case "promote":
            guard let id = targetID, let w = handoffWindows[id] else { return "handoff promote: none" }
            w.promote(to: nil)
            return "handoff promote: ok"
        case "takeover":
            guard let id = targetID, let w = handoffWindows[id] else { return "handoff takeover: none" }
            return w.takeOverHandoff() ? "handoff takeover: ok" : "handoff takeover: none"
        case "banner":
            guard let id = targetID, let w = handoffWindows[id] else { return "handoff banner: none" }
            return "handoff banner: \(w.debugHandoffBannerSummary)"
        case "state":
            let waiting = handoffs.waitingTabs().count
            return "handoff state: waiting=\(waiting) windows=\(handoffWindows.count) waiters=\(handoffWaiters.count)"
        default:
            return "handoff unknown: \(action)"
        }
    }
}
