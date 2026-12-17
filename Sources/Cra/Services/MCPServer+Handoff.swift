import AppKit
import CraCEF

extension MCPServer {
    var waitingHandoffTabs: Set<UUID> { handoffs.waitingTabs() }

    func isWaitingHandoff(_ tab: UUID) -> Bool { handoffs.isWaitingUser(tabID: tab) }

    func openHandoffWindow(tab: UUID) {
        guard handoffs.isWaitingUser(tabID: tab), let window = handoffWindows[tab] else { return }
        window.showHandoffWindow()
    }

    func handleTabHandoff(_ id: UUID, arguments: [String: Any], owner: UUID, app: AppDelegate,
                          completion: @escaping ([String: Any]) -> Void) {
        let action = arguments["action"] as? String ?? ""
        switch action {
        case "start":
            startHandoff(id, reason: arguments["reason"] as? String, owner: owner, app: app, completion: completion)
        case "status":
            guard let snap = handoffs.status(tabID: id, owner: owner) else {
                completion(MCPProtocol.content(MCPProtocol.unknownTab, failed: true)); return
            }
            var reply: [String: Any] = ["tabId": id.uuidString, "state": snap.statusName]
            if let hid = snap.lastHandoffID { reply["handoffId"] = hid.uuidString }
            completion((try? MCPCDP.content(reply)) ?? MCPProtocol.content("Could not read handoff status.", failed: true))
        case "resume":
            let requestedID = (arguments["handoffId"] as? String).flatMap(UUID.init(uuidString:))
            guard allowsTab(id, owner: owner, app: app), let agent = agentTabs[id], !agent.browser.isClosed else {
                completion(MCPProtocol.content(MCPHandoffError.revoked.localizedDescription, failed: true)); return
            }
            do {
                let hid = try handoffs.resume(tabID: id, owner: owner, handoffID: requestedID)
                pages[id]?.clearAndPauseObservation()
                if BrowserHeadersService.shared.hasActiveRules {
                    Task { @MainActor in _ = await BrowserHeadersService.shared.syncSessionRules() }
                }
                let reply: [String: Any] = [
                    "tabId": id.uuidString,
                    "handoffId": hid.uuidString,
                    "state": "background",
                    "url": agent.browser.currentURL,
                    "title": agent.browser.currentTitle
                ]
                completion((try? MCPCDP.content(reply)) ?? MCPProtocol.content("Could not resume tab.", failed: true))
            } catch {
                completion(MCPProtocol.content(error.localizedDescription, failed: true))
            }
        case "cancel":
            do {
                try handoffs.agentCancel(tabID: id, owner: owner)
                destroyUnpromotedHandoffTab(id)
                let reply: [String: Any] = ["tabId": id.uuidString, "state": "cancelled"]
                completion((try? MCPCDP.content(reply)) ?? MCPProtocol.content("Could not cancel handoff.", failed: true))
            } catch {
                completion(MCPProtocol.content(error.localizedDescription, failed: true))
            }
        default:
            completion(MCPProtocol.content("action must be one of start, status, resume, cancel.", failed: true))
        }
    }

    private func startHandoff(_ id: UUID, reason: String?, owner: UUID, app: AppDelegate,
                              completion: @escaping ([String: Any]) -> Void) {
        guard !keptSessionOwners.contains(owner) else {
            completion(MCPProtocol.content(MCPHandoffError.shortLivedSessionUnsupported.localizedDescription, failed: true)); return
        }
        // CEF draws an agent page windowless for good: a window couldn't show it (CRA_ENGINE=cef builds only).
        guard EngineFramework.isChromiumEngine else {
            completion(MCPProtocol.content("Handoff needs Cra's Chromium engine; this build runs on CEF.", failed: true)); return
        }
        guard allowsTab(id, owner: owner, app: app), let agent = agentTabs[id], agent.owner == owner,
              agent.browser.isCreated, !agent.browser.isClosed else {
            completion(MCPProtocol.content("Tab is not an active background page owned by this connection.", failed: true)); return
        }
        let handoffID = UUID()
        do {
            try handoffs.start(tabID: id, owner: owner, handoffID: handoffID, reason: reason, keptSession: false)
        } catch {
            completion(MCPProtocol.content(error.localizedDescription, failed: true)); return
        }
        pages[id]?.clearAndPauseObservation()
        if BrowserHeadersService.shared.hasActiveRules {
            Task { @MainActor in _ = await BrowserHeadersService.shared.syncSessionRules() }
        }
        let agentName = workingState.agentName(for: owner) ?? "Agent"
        let space = app.store.spaceOrder.first { app.store.profilePath(space: $0) == agent.browser.profilePath }
        let session = AgentHandoffSession(
            tabID: id,
            handoffID: handoffID,
            agentName: agentName,
            reason: reason,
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
            }
        )
        let controller = app.makeHandoffLittleWindow(adopting: agent.browser, handoff: session, space: space)
        handoffWindows[id] = controller
        let cardText = reason.map { "\(agentName): \($0)" } ?? "\(agentName) needs a hand"
        workingState.noteWorking(tab: id, session: owner, name: agentName, until: .distantFuture)
        workingState.setCard(MCPAgentPresence.AgentCard(tab: id, agent: agentName, text: cardText, at: Date()), session: owner)
        showWorking()
        let reply: [String: Any] = [
            "tabId": id.uuidString,
            "handoffId": handoffID.uuidString,
            "state": "waiting_user",
            "shownToUser": false,
            "needsUserOpen": true
        ]
        completion((try? MCPCDP.content(reply)) ?? MCPProtocol.content("Could not start handoff.", failed: true))
    }

    private func handoffReturned(_ id: UUID, browser: CraBrowser) {
        handoffWindows.removeValue(forKey: id)
        clearHandoffCard(id)
        if let current = agentTabs[id], current.browser === browser {
            try? handoffs.userReturn(tabID: id)
            if BrowserHeadersService.shared.hasActiveRules {
                Task { @MainActor in _ = await BrowserHeadersService.shared.syncSessionRules() }
            }
        }
    }

    private func handoffCancelledByUser(_ id: UUID) {
        handoffWindows.removeValue(forKey: id)
        handoffs.userCancel(tabID: id)
        destroyUnpromotedHandoffTab(id, closeBrowser: false)
    }

    private func handoffPromotedByUser(_ id: UUID) {
        handoffWindows.removeValue(forKey: id)
        handoffs.userPromote(tabID: id)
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
        for id in affected { destroyUnpromotedHandoffTab(id) }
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
        case "state":
            let waiting = handoffs.waitingTabs().count
            return "handoff state: waiting=\(waiting) windows=\(handoffWindows.count)"
        default:
            return "handoff unknown: \(action)"
        }
    }
}
