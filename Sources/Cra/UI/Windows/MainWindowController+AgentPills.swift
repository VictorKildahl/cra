import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// An agent at work (MCPServer): its pill per window or per page, the glow, and its cursor.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: One pill per window (the setting off, #579)

    /// A step's words, and the Take Over and × of its agent.
    struct AgentPillWords {
        let text: String
        let takeOver: () -> Void
        let close: () -> Void
    }

    /// The tabs of this window the user can see (agentTabIsWatched).
    private var agentTabsWatched: Set<UUID> { Set(browsers.visibleTabIDs.filter(agentTabIsWatched)) }

    /// One pill per window: a step of `session`'s agent in `tab`, the whole pill while an agent's tab is in front, with
    /// that tab's words, else only the face (MCPAgentPresence.PillTabs).
    func showWindowAgentPill(_ text: String, tab: UUID?, session: UUID, lingers: TimeInterval, takeOver: @escaping () -> Void,
                             close: @escaping () -> Void) {
        guard let window else { return }
        // A pill that went (its linger, its ×, Take Over) keeps no step: the next one shows.
        if windowAgentPill.shownLook == nil { agentPillTabs = .init() }
        agentPillShown = browsers.visibleTabIDs
        let step = MCPAgentPresence.PillTabs<AgentPillWords>.Step(session: session, tab: tab, at: Date(),
                                                                  words: AgentPillWords(text: text, takeOver: takeOver, close: close))
        if let look = agentPillTabs.step(step, watched: agentTabsWatched, linger: lingers) {
            // No pill comes up over a window on another desktop: macOS would go there at the agent's step (#1930). The next
            // step with the window in sight brings it.
            if windowAgentPill.isShown || window.takesHoverPanels {
                windowAgentPill.show(text, tabWatched: look == .full, lingers: lingers, page: { [weak self] in
                    guard let self else { return nil }
                    return self.shell.webContainer.convert(self.shell.webContainer.bounds, to: nil)
                }, in: window, takeOver: takeOver, close: close)
            }
        } else {
            windowAgentPill.stay(lingers: lingers)
        }
        // The glow takes every step, also one the pill doesn't show: the step's tab comes first for it, and a step out of
        // sight or naming no tab leaves it on a tab in front that an agent works in (MCPAgentPresence.PageGlow.tab).
        agentGlowTab = tab
        updateAgentGlow(step: true)
    }

    /// The tabs in front changed (refresh): the pill follows the user at once instead of at the
    /// agent's next step, the whole pill on an agent's tab, with that tab's words, and its face on any other
    /// (discussion #579). When the agent's own call changed them (agentMovesTheFront), the new words wait for the hold.
    func followAgentPill() {
        let byAgent = agentMovesTheFront
        agentMovesTheFront = false
        guard !agentPillPerPage, let before = agentPillShown, windowAgentPill.shownLook != nil,
              let follow = agentPillTabs.follow(shown: browsers.visibleTabIDs, before: before, watched: agentTabsWatched,
                                                at: Date(), linger: MCPServer.shared.linger.seconds) else { return }
        agentPillShown = browsers.visibleTabIDs
        windowAgentPill.follow(follow.look, step: follow.newStep.map { ($0.words.text, $0.words.takeOver, $0.words.close) }, byAgent: byAgent)
    }

    // MARK: A pill per page (the setting on, Discussion #1123)

    private func agentPill(for tab: UUID) -> AgentPill {
        if let pill = agentPills[tab] { return pill }
        let pill = AgentPill()
        pill.onGone = { [weak self, weak pill] tookOver in
            // Only while it is this tab's pill: one taken over says it went again as it fades, by when another agent's
            // step may have given the tab a new pill, which must stay.
            guard let self, let pill, self.agentPills[tab] === pill else { return }
            self.agentPills.removeValue(forKey: tab)
            self.agentPillOrder.removeAll { $0 == tab }
            // The glow was on this tab's page: it goes with the pill, or moves to another agent page on screen.
            if self.agentGlowShownTab == tab {
                self.agentGlowShownTab = nil
                self.agentGlow?.hide(why: tookOver ? "at once on Take Over" : "the pill went", tookOver: tookOver)
                if !tookOver { self.updateAgentGlow(step: false) }
            }
        }
        agentPills[tab] = pill
        agentPillOrder.append(tab)
        return pill
    }

    /// The agent tabs whose pill is drawn now: those on screen (MCPAgentPresence.drawnPills).
    private var drawnAgentPills: [UUID] { MCPAgentPresence.drawnPills(agentPillOrder, watched: agentTabIsWatched) }

    /// A step of an agent in `tab`, a pill per page: that tab's pill takes the words (after the hold, MCPAgentPresence.
    /// PillWords), drawn while the tab is on screen, kept away with them while it isn't. A step that names no tab has no
    /// page, so no pill (Discussion #1123).
    func showAgentPill(_ text: String, tab: UUID?, session: UUID? = nil, lingers: TimeInterval, takeOver: @escaping () -> Void, close: @escaping () -> Void) {
        guard let window else { return }
        agentGlowTab = tab
        defer { updateAgentGlow(step: true) }
        guard let tab else { return }
        let pill = agentPill(for: tab)
        pill.sessionID = session
        pill.show(text, drawn: agentTabIsWatched(tab), lingers: lingers, page: { [weak self] in
            guard let self, let window = self.window, let frame = self.browsers.runtime(for: tab)?.pageScreenFrame else { return nil }
            return window.convertFromScreen(frame)
        }, in: window, takeOver: takeOver, close: close)
    }

    /// The tabs on screen changed (refresh): each agent tab's pill comes back over its page or goes away with it at
    /// once, not at the agent's next step (Discussion #1123).
    func followAgentPills() {
        guard let window, !agentPills.isEmpty else { return }
        let drawn = Set(drawnAgentPills)
        for (tab, pill) in Array(agentPills) {
            if store.item(tab) == nil && !MCPServer.shared.isWindowless(tab) {
                pill.dismiss(tookOver: true)
            } else if !drawn.contains(tab) {
                pill.away()
            } else if pill.parked {
                pill.back(in: window)
            } else {
                pill.follow(in: window)
            }
        }
    }

    // MARK: Either way

    /// Clears pills, glow, and cursors belonging to an explicitly stopped session or destroyed tabs.
    func dismissAgentPresence(session: UUID? = nil, dismissWindowPillIfSessionMatches: Bool = false,
                              dismissPerPageForSession: Bool = false, dismissPerPageTabs: Set<UUID> = [],
                              hideCursorTabs: Set<UUID> = [], removeWindowPillTabs: Set<UUID> = [],
                              dismissAllPills: Bool = false) {
        if dismissAllPills {
            dropAgentPills()
            for cursor in agentCursors.values { cursor.hide() }
            agentCursors.removeAll()
            return
        }
        if let session {
            let shownMatches = agentPillTabs.shown?.session == session
            agentPillTabs.clear(session: session)
            if shownMatches {
                if dismissWindowPillIfSessionMatches {
                    windowAgentPill.dismiss(tookOver: true)
                }
                if let glowTab = agentGlowTab, hideCursorTabs.contains(glowTab) || !sidebarUI.agentTabIDs.contains(glowTab) {
                    agentGlowTab = nil
                }
            }
            if dismissPerPageForSession {
                for (tab, pill) in Array(agentPills) where pill.sessionID == session {
                    pill.dismiss(tookOver: true)
                }
            }
        }
        if !removeWindowPillTabs.isEmpty {
            let hadShown = agentPillTabs.shown != nil
            agentPillTabs.removeTabs(removeWindowPillTabs)
            if hadShown, agentPillTabs.shown == nil {
                windowAgentPill.dismiss(tookOver: true)
            }
        }
        for tab in dismissPerPageTabs {
            agentPills[tab]?.dismiss(tookOver: true)
        }
        for tab in hideCursorTabs {
            agentCursors.removeValue(forKey: tab)?.hide()
            if agentGlowTab == tab { agentGlowTab = nil }
        }
        if agentPillShown != nil || !agentPills.isEmpty || agentGlow != nil {
            updateAgentGlow(step: false)
        }
    }

    /// The setting switched (MCPServer.pillPerPage): every pill and the glow go, and the agent's next step shows the
    /// chosen one.
    func dropAgentPills() {
        for pill in Array(agentPills.values) { pill.dismiss() }
        agentPills.removeAll()
        agentPillOrder.removeAll()
        windowAgentPill.dismiss()
        agentPillTabs = .init()
        agentPillShown = nil
        agentGlowTab = nil
        agentGlowShownTab = nil
        agentGlow?.hide(why: "the pill's setting changed", tookOver: true)
    }

    /// ⌘. (Stop Loading) stops an agent instead of the page:
    /// - one pill per window: while its pill is up here, or while an agent whose pill was closed with its × still acts here;
    /// - a pill per page: on a tab an agent works in, while its pill is up there, or the agent whose pill was closed with
    ///   its × still acts there. On any other page ⌘. stops that page (#1123).
    func takeOverFromAgent() -> Bool {
        guard agentPillPerPage else { return windowAgentPill.takeOverIfUp() || MCPServer.shared.takeOverClosedPill(in: windowID) }
        guard let tab = browsers.visibleTabID else { return false }
        if let drawn = MCPAgentPresence.takeOverTab(focused: tab, drawn: drawnAgentPills), agentPills[drawn]?.takeOverIfUp() == true { return true }
        return MCPServer.shared.takeOverClosedPill(tab: tab)
    }

    /// The glow over a tab in front that an agent works in, when MCPAgentPresence.PageGlow says so: in with the pill,
    /// brighter at a step there, out when the pill goes or no agent works in a tab in front, and back when one does.
    func updateAgentGlow(step: Bool) {
        guard let window else { return }
        guard agentPillPerPage else {
            guard let tab = agentGlowTarget(), agentGlowShows(on: tab) else {
                // Out at once, not fading over the page now in front; back with an agent's tab while the pill is up.
                if MCPServer.shared.pageGlow, windowAgentPill.isUp { agentGlow?.away(why: "the agent's tab is not in front") }
                else { agentGlow?.hide(why: MCPServer.shared.pageGlow ? "the pill is down" : "its switch is off", tookOver: true) }
                return
            }
            let glow = agentGlow ?? AgentGlow()
            agentGlow = glow
            // The glow asks which tab at every look, so it never stays with a tab it knew earlier: another agent's step in
            // a tab out of sight neither takes it off this page nor brings it back over a page no agent works in.
            glow.show(spot: { [weak self] in self?.agentGlowSpot() }, step: step && tab == agentGlowTab,
                      stillShows: { [weak self] in self?.agentGlowTarget().map { self?.agentGlowShows(on: $0) ?? false } ?? false },
                      lookInterval: { [weak self] in self?.agentGlowLookInterval }, in: window)
            raiseOverlayPanels()
            return
        }
        // A pill per page: the glow marks the agent's page on screen, as its pill does (Discussion #1123): the tab with
        // the keys when its pill is drawn, else the first agent tab on screen (a split). A step in a tab out of sight
        // leaves it where it is, and only a step in the glowing tab brightens it. No agent page on screen: out at once,
        // back when one is.
        guard let tab = agentGlowTarget() else {
            if agentGlow != nil, MCPServer.shared.pageGlow, !agentPills.isEmpty {
                agentGlow?.away(why: "no agent tab in front")
            } else if agentGlow != nil, agentPills.isEmpty || !MCPServer.shared.pageGlow {
                agentGlow?.hide(why: MCPServer.shared.pageGlow ? "the pill is down" : "its switch is off", tookOver: true)
            }
            agentGlowShownTab = nil
            return
        }
        let glow = agentGlow ?? AgentGlow()
        agentGlow = glow
        let moved = agentGlowShownTab != tab
        agentGlowShownTab = tab
        // On another agent page now: out from the old one at once, in over this one.
        if moved { glow.away(why: "another agent tab in front") }
        glow.show(spot: { [weak self] in self?.agentGlowSpot(on: tab) }, step: step && agentGlowTab == tab && !moved,
                  stillShows: { [weak self] in
                      guard let self else { return false }
                      return self.agentGlowShownTab == tab && self.agentGlowShows(on: tab)
                  }, lookInterval: { [weak self] in self?.agentGlowLookInterval }, in: window)
        raiseOverlayPanels()
    }

    /// The tab in front the glow marks, or nil. One pill per window: MCPAgentPresence.PageGlow.tab. A pill per page:
    /// the tab with the keys when its pill is drawn, else the first agent tab on screen.
    private func agentGlowTarget() -> UUID? {
        guard agentPillPerPage else {
            return MCPAgentPresence.PageGlow.tab(stepped: agentGlowTab, shown: browsers.visibleTabIDs, working: sidebarUI.agentTabIDs)
        }
        let drawn = drawnAgentPills.filter { agentGlowShows(on: $0) }
        return browsers.visibleTabID.flatMap { drawn.contains($0) ? $0 : nil } ?? drawn.first
    }

    /// Round the marked tab's whole pane, its toolbar too (Victor, 3 Dec 2026: with the toolbar shown the glow stopped
    /// at it), with the pane's corners; just the page when the pane can't be had or doesn't hold it.
    private func agentGlowSpot() -> (frame: NSRect, radii: WindowCorners)? {
        agentGlowTarget().flatMap { agentGlowSpot(on: $0) }
    }

    private func agentGlowSpot(on tab: UUID) -> (frame: NSRect, radii: WindowCorners)? {
        guard let window, let page = browsers.runtime(for: tab)?.pageScreenFrame else { return nil }
        var spot = (frame: page, radius: shell.paneCornerRadius)
        if let card = shell.card(for: tab), card.window === window, !card.isHiddenOrHasHiddenAncestor {
            let frame = window.convertToScreen(card.convert(card.bounds, to: nil))
            if frame.insetBy(dx: -1, dy: -1).contains(page) { spot = (frame, card.cornerRadius) }
        }
        // Its panel isn't clipped by the window's rounded corners: on one, it rounds with the window (#1719).
        return (spot.frame, agentGlowWindowCorners(window).covering(spot.frame, in: window.frame, radius: Double(spot.radius)))
    }

    /// The window's corners on screen, one by one on macOS 27 (#1819); square in full screen.
    private func agentGlowWindowCorners(_ window: NSWindow) -> WindowCorners {
        if window.styleMask.contains(.fullScreen) || shell.contentFullscreen { return WindowCorners(uniform: 0) }
        return shell.windowCorners ?? WindowCorners(uniform: Double(LittleWindow.cornerRadius(of: window)))
    }

    private func agentGlowShows(on tab: UUID) -> Bool {
        MCPAgentPresence.PageGlow.shows(enabled: MCPServer.shared.pageGlow, pillUp: agentPillIsUp(on: tab), tabWatched: agentTabIsWatched(tab))
    }

    private func agentPillIsUp(on tab: UUID) -> Bool {
        agentPillPerPage ? agentPills[tab]?.isUp ?? false : windowAgentPill.isUp
    }

    /// How often the glow looks again. Not asked of the page's frame: one that comes late tells nobody, so the looks wait for it.
    private var agentGlowLookInterval: TimeInterval? {
        let tab = agentPillPerPage ? agentGlowShownTab.flatMap { browsers.visibleTabIDs.contains($0) ? $0 : nil } : agentGlowTarget()
        return MCPAgentPresence.PageGlow.lookInterval(enabled: MCPServer.shared.pageGlow, pillUp: tab.map(agentPillIsUp) ?? false,
                                                      tabInFront: tab != nil, windowSeen: agentWindowIsSeen)
    }

    /// Tests (cra://debug?mcpGlow=<label>): the glow on screen, "shown fits=1" over the agent's pane, "fading" while a
    /// fade-out is still on screen, or "none". With the toolbar shown in the pane, " toolbar=1" when the glow takes it
    /// in, past the top of the page. With the hidden sidebar slid out, " sidebar=below" when the glow is under it, as it
    /// must be (#1719: it drew over the sidebar), or " sidebar=above".
    var agentGlowState: String {
        guard let glow = agentGlow else { return "none" }
        let state = glow.state
        guard state.hasPrefix("shown") else { return state }
        return state + agentGlowToolbarReadout + agentGlowSidebarReadout
    }

    private var agentGlowToolbarReadout: String {
        guard let glow = agentGlow, let tab = agentPillPerPage ? agentGlowShownTab : agentGlowTarget(), let card = shell.card(for: tab),
              card.barInset > 0, let page = browsers.runtime(for: tab)?.pageScreenFrame, let frame = glow.frame else { return "" }
        return " toolbar=\(frame.maxY >= page.maxY + card.barInset - 1 ? 1 : 0)"
    }

    /// Tests (cra://debug?mcpGlow=<label>&glowCorners=1): the glow's corners and the window's, top-left, top-right,
    /// bottom-left, bottom-right, and " corners=1" when each on a corner of the window rounds at least as much as the
    /// window there, so none pokes out past it (#1719: square, edge to edge with Rounded corners off).
    var agentGlowCornersReadout: String {
        guard let window, let glow = agentGlow, glow.isShown, let frame = glow.frame else { return "" }
        let corners = agentGlowWindowCorners(window), mine = glow.radii
        let least = corners.covering(frame, in: window.frame, radius: 0)
        let inside = [(mine.topLeft, least.topLeft), (mine.topRight, least.topRight), (mine.bottomLeft, least.bottomLeft),
                      (mine.bottomRight, least.bottomRight)].allSatisfy { $0.0 >= $0.1 - 0.5 }
        func four(_ r: WindowCorners) -> String { String(format: "%.0f,%.0f,%.0f,%.0f", r.topLeft, r.topRight, r.bottomLeft, r.bottomRight) }
        return " corners=\(inside ? 1 : 0) glow=\(four(mine)) window=\(four(corners))"
    }

    /// Read from the window server's order, front to back; from the window's child order when it doesn't list both yet.
    private var agentGlowSidebarReadout: String {
        // Both drawn in the browser window: by their hosts' places there.
        if FloatingSidebarController.inWindow {
            guard floatingSidebar?.isShown == true, let root = window?.contentView, let glow = agentGlow?.inWindowHost,
                  glow.superview === root, let sidebar = root.subviews.last(where: { $0 is FloatingSidebarInWindowHost }) else { return "" }
            let under = (glow.layer?.zPosition ?? 0) < (sidebar.layer?.zPosition ?? 0)
                && (root.subviews.firstIndex(of: glow) ?? 0) < (root.subviews.firstIndex(of: sidebar) ?? 0)
            return " sidebar=\(under ? "below" : "above")"
        }
        guard let window, let sidebar = floatingSidebar?.attachedPanels.last, sidebar.isVisible,
              let glow = AgentGlow.panels(over: window).first else { return "" }
        var frontToBack = NSWindow.windowNumbers(options: [])?.map(\.intValue) ?? []
        if !frontToBack.contains(sidebar.windowNumber) || !frontToBack.contains(glow.windowNumber) {
            frontToBack = (window.childWindows ?? []).reversed().map(\.windowNumber)
        }
        guard let mine = frontToBack.firstIndex(of: glow.windowNumber), let its = frontToBack.firstIndex(of: sidebar.windowNumber) else { return "" }
        return " sidebar=\(mine > its ? "below" : "above")"
    }

    /// Tests (cra://debug?mcpPill=open|close|takeover): a click on the face (one pill per window: opens the whole pill),
    /// on the × of the pill (over the focused tab, a pill per page), or ⌘.
    func pressAgentPill(_ part: String) {
        switch part {
        case "close": agentPillPerPage ? browsers.visibleTabID.flatMap { agentPills[$0] }?.pressClose() : windowAgentPill.pressClose()
        case "takeover": CraLog.note("mcp pill: ⌘. \(takeOverFromAgent() ? "took over" : "found no agent")")
        default: if !agentPillPerPage { windowAgentPill.open() }
        }
    }

    /// Tests (cra://debug?mcpPills=<label>, a pill per page): each agent tab's pill, in the order they came, as "<tab>
    /// shown" over its page (with "fits=1" when it lies inside that tab's pane) or "<tab> away"; "none" without one. Tabs
    /// by their address's query, as scenarios name them.
    var agentPillsReadout: String {
        guard !agentPillOrder.isEmpty else { return "none" }
        return agentPillOrder.compactMap { tab -> String? in
            guard let pill = agentPills[tab] else { return nil }
            let url = browsers.runtime(for: tab)?.browser.currentURL ?? store.item(tab)?.tab?.url ?? ""
            let name = URLComponents(string: url)?.query ?? tab.uuidString.prefix(8).description
            guard pill.isDrawn else { return "\(name) away" }
            let fits = pill.panelFrame.map { panel in
                browsers.runtime(for: tab)?.pageScreenFrame.map { panel.minX >= $0.minX - 0.5 && panel.maxX <= $0.maxX + 0.5 } ?? false
            } ?? false
            return "\(name) shown fits=\(fits ? 1 : 0) '\(pill.text)'"
        }.joined(separator: ", ")
    }

    /// Tests (cra://debug?mcpPillLook=<label>): the pill over the tab with the keys. One pill per window (#579): "full",
    /// "face" or "none". A pill per page (#1123): "full", or "none" when that tab has none drawn.
    var agentPillLook: String {
        guard agentPillPerPage else {
            switch windowAgentPill.shownLook {
            case .full: return "full"
            case .face: return "face"
            case nil: return "none"
            }
        }
        return browsers.visibleTabID.map { drawnAgentPills.contains($0) } == true ? "full" : "none"
    }

    // MARK: An agent's cursor

    /// The pointer an MCP agent moves in tab `id`, for its cursor; nil for a tab not in this window.
    func agentPointer(for id: UUID) -> MCPPointerWatcher? {
        guard let runtime = browsers.runtime(for: id) else { return nil }
        for gone in agentCursors.keys where browsers.runtime(for: gone) == nil { agentCursors.removeValue(forKey: gone)?.hide() }
        let cursor = agentCursors[id] ?? AgentCursor(pageFrame: { [weak self] in self?.browsers.runtime(for: id)?.pageScreenFrame },
                                                     isWatched: { [weak self] in self?.agentTabIsWatched(id) ?? false })
        agentCursors[id] = cursor
        return AgentPointer(cursor: cursor, browser: runtime.browser, window: self)
    }

    /// The user can see tab `id`'s page: it is shown in this window, and the window is on screen
    /// and not covered. Only then does the agent's cursor show and its pointer slow down to be followed.
    func agentTabIsWatched(_ id: UUID) -> Bool {
        agentWindowIsSeen && browsers.visibleTabIDs.contains(id) && browsers.runtime(for: id)?.pageScreenFrame != nil
    }

    private var agentWindowIsSeen: Bool {
        guard !Self.agentTabsNeverWatched, let window, window.isVisible, !window.isMiniaturized else { return false }
        return window.occlusionState.contains(.visible) || Self.agentTabsWatchedUnseen
    }

    /// Tests (cra://debug?mcpWatched=on): a shown tab counts as watched in a window behind other
    /// apps, so Tests/mcp_agent.py sees the watched cursor and scrolling without taking the screen.
    static var agentTabsWatchedUnseen = false

    /// Tests (cra://debug?mcpWatched=never): no tab counts as watched, even in a window on screen, so a check of what the
    /// pill does while nobody looks holds after Tests/mcp_agent.py brought the copy forward (activate=true).
    static var agentTabsNeverWatched = false

    /// The update banner's news while this window's sidebar (which carries the banner) is hidden:
    /// Cra's toast with the banner's action, staying until its ✕ so it isn't missed.
    func showUpdateToast(_ notice: UpdateNotice) {
        guard let window else { return }
        let page = shell.webContainer.convert(shell.webContainer.bounds, to: nil)
        protectedVideoPromptUp = false
        toast.show(notice.title, action: ShinyToast.Action(title: notice.button) { SoftwareUpdater.shared.act(on: notice) },
                   page: page, in: window, theme: focusedSpace.theme, onClose: {})
    }

    /// A Peek's page loads in the tab the Peek came from (⌘-click on Expand, GitHub #380): the tab
    /// comes to the front with the page, and a pinned one keeps its pinned address (updateTab).
    func loadPeekPage(_ url: String, inTab id: UUID) {
        guard store.item(id) != nil else { return }
        if selectedTabID != id { store.selectTab(id, window: windowID) }
        loadInSelectedTab(url)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Navigate the focused tab (an empty split pane gets its first page here).
    /// Return in an address edited in place (#344), for `id`: it loads there or, for another host
    /// from a pinned tab, in a new tab (SidebarAddressEdit.commit). `id` is selected first, so a
    /// split pane's bar loads in its own pane.
    func commitAddress(_ typed: String, in id: UUID) {
        guard let item = store.item(id) else { return }
        switch SidebarAddressEdit.commit(typed: typed, currentURL: item.tab?.url ?? "", pinned: store.isPinned(id),
                                         typedHosts: store.typedHosts(profile: store.profileID(item: id)),
                                         searchURL: commandBar.engine.searchURL) {
        case .none: break
        case .load(let url):
            if selectedTabID != id { store.selectTab(id, window: windowID) }
            loadInSelectedTab(url)
        case .newTab(let url): store.createTab(url: url, window: windowID)
        }
    }

    func loadInSelectedTab(_ url: String) {
        guard let id = selectedTabID else { return }
        // Typed over an incognito tab, Chrome's Settings or Extensions page opens in a new tab of the
        // normal window (createTab sends it there), as Chrome's omnibox does; the tab keeps its page (#412).
        if store.isIncognito(item: id), !IncognitoPages.allows(url) {
            store.createTab(url: url, window: windowID)
            return
        }
        let wasEmpty = store.item(id)?.isEmptyTab == true
        store.updateTab(id, url: url)
        browsers.noteExplicitNavigation(id)
        if let rt = browsers.ensureRuntime(for: id), !wasEmpty { rt.browser.loadURL(url) }
        refresh()
        browsers.show(store.visiblePaneTabIDs(in: focusedSpaceID, window: windowID), focused: id, focus: true)
    }
}
