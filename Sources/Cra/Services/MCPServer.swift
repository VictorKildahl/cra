import AppKit
import CraEngine
import Darwin
import Observation

struct AgentTabEntry {
    let owner: UUID
    let browser: CraBrowser
    var lastActivityAt: Date
}

@MainActor @Observable
final class MCPServer {
    private(set) var enabled = false

    private(set) var listening = LocalAgentsListener.off

    private(set) var lastTool = ""

    /// The user's answers (mcp.json in the data folder, so a test copy's stay its own).
    private var settings = MCPServer.loadSettings() {
        didSet { MCPServer.save(settings) }
    }

    /// For this run only (launch arguments of isolated test copies): agents allowed without a
    /// prompt (-mcpApprovesAgents YES), never persisted to mcp.json.
    @ObservationIgnored private let approvesAgentsForRun = MCPServer.launchArgument("mcpApprovesAgents")
    /// For this run only (-mcpAllowsRepl YES), never persisted to mcp.json.
    /// Launch-only `-mcpAllowsRepl YES` override for test runs (never persisted to `mcp.json`; cleared if the user turns the switch off).
    private var allowsReplForRun = MCPServer.launchArgument("mcpAllowsRepl")

    @ObservationIgnored private var asking: [String: AppDialog] = [:]

    @ObservationIgnored private var identities: [Int32: String] = [:]

    @ObservationIgnored weak var app: AppDelegate?

    @ObservationIgnored private var endpoint: MCPListener?

    @ObservationIgnored private var listener: DispatchSourceRead?

    @ObservationIgnored private var clients: Set<Int32> = []
    @ObservationIgnored private var clientChannels: [Int32: MCPClientChannel] = [:]

    /// Each session's open connections: a `cra` command's joins its agent's session (adopt), so one session can have
    /// several at once, and Stop must reach them all.
    @ObservationIgnored private var connections: [UUID: Set<Int32>] = [:]

    /// Sessions the pill's Stop ended: their calls still in flight stop too.
    @ObservationIgnored private var stoppedSessions: Set<UUID> = []

    /// The session whose activity showed the latest pill (cra://debug?mcpStop=1 presses its Stop).
    @ObservationIgnored private var lastPill: (session: UUID, tab: UUID?)?

    @ObservationIgnored private var generation = UUID()

    @ObservationIgnored private var busyTabs: [UUID: UUID] = [:]

    @ObservationIgnored private var batchTabs: [UUID: Int] = [:]

    @ObservationIgnored var pages: [UUID: MCPPage] = [:]

    @ObservationIgnored var ownedTabs: [UUID: Set<UUID>] = [:]
    /// Sidebar tabs opened via `tab_open windowless=true` when Show what agents do put them in front (#1557).
    @ObservationIgnored private var shownWindowlessTabs: [UUID: UUID] = [:]

    @ObservationIgnored var attachedTabsByOwner: [UUID: Set<UUID>] = [:]

    @ObservationIgnored var agentTabs: [UUID: AgentTabEntry] = [:]

    @ObservationIgnored private var evictedTabs = MCPAgentTabReclaim.EvictedTabRegistry()

    @ObservationIgnored private var lastPressureSweep: Date?

    @ObservationIgnored private var lastPressureSweepLevel: MCPAgentTabReclaim.Pressure?

    @ObservationIgnored private var keepaliveTimers: [UUID: DispatchWorkItem] = [:]

    @ObservationIgnored var transfers: [UUID: MCPTransfers] = [:]

    @ObservationIgnored var pointerPositions: [UUID: CGPoint] = [:]

    @ObservationIgnored var handoffs = MCPHandoffStore()

    @ObservationIgnored var handoffWindows: [UUID: LittleWindowController] = [:]

    @ObservationIgnored var handoffWaiters = MCPHandoffWaiterRegistry()

    @ObservationIgnored var handoffWaitHandles: [UUID: HandoffWaitHandle] = [:]

    @ObservationIgnored var handoffCardTexts: [UUID: String] = [:]

    @ObservationIgnored var replAdmission = MCPReplAdmission()

    @ObservationIgnored var replStateStore = MCPReplStateStore()

    @ObservationIgnored var activeReplRuns: [UUID: ActiveReplRun] = [:]

    @ObservationIgnored var keptSessionOwners: Set<UUID> = []

    @ObservationIgnored private var cleanSessionOwners: Set<UUID> = []

    /// Sessions `cra` commands name, kept between their connections (MCPSessionKeeper).
    @ObservationIgnored private var keeper = MCPSessionKeeper()
    @ObservationIgnored private var sessionGraces: [UUID: TimeInterval] = [:]

    /// How long a session outlives its last connection; a test copy shortens it with -mcpSessionGrace <seconds>.
    @ObservationIgnored private let sessionGrace: TimeInterval =
        (UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["mcpSessionGrace"] as? String).flatMap(TimeInterval.init)
        ?? MCPSessionKeeper.grace

    /// A Cra an agent's bridge opened quits once agents are done with it, unless the user has come to it (MCPAutoQuit).
    @ObservationIgnored private var autoQuit = MCPAutoQuit(
        launchedByAgent: ProcessInfo.processInfo.environment[MCPAgentLaunch.environmentKey] == "1")

    @ObservationIgnored private var pendingQuit: ScheduledWork?

    /// The local monitor that watches for the user's first click or keypress in a Cra an agent opened.
    @ObservationIgnored private var userInput: Any?

    // MARK: The pill

    /// The agent's pill while it acts (AgentPill): its face, what it does ("Claude Code is clicking “Sign in”",
    /// MCPAgentPresence), and Take Over (⌘.), which stops it. Each step changes the words; it stays up while the agent
    /// works and goes `linger` after its last action. Reading never shows it. Settings ▸ AI ▸ Agents ▸ "Show the pill only on
    /// pages the agent works in" (pillPerPage) picks how:
    /// - off (#579): one pill at the bottom of the window that holds the tab it works in. In a tab the user isn't looking
    ///   at it is only the agent's face (MCPAgentPresence.pillLook). While a tab an agent acts in is in front, steps in
    ///   tabs out of sight change nothing in it (MCPAgentPresence.PillTabs).
    /// - on (Discussion #1123): one per tab it works in, at the bottom of that tab's page, drawn only while the tab is on
    ///   screen: a page the agent doesn't work in shows nothing (MCPAgentPresence.drawnPills), and a step that names no
    ///   tab shows no pill.
    @ObservationIgnored private var pillShown: [UUID: UUID] = [:]

    /// Sessions whose pill the user put away with its ×: it stays away until the session ends, and ⌘. on a tab the agent
    /// still acts in takes over all the same (each tab's session, until when).
    @ObservationIgnored private var closedPills: Set<UUID> = []

    @ObservationIgnored private var closedPillTabs: [UUID: (session: UUID, until: Date)] = [:]

    /// The same for one pill per window (Settings ▸ AI ▸ Agents ▸ "Show the pill only on pages the agent works in" off).
    @ObservationIgnored private var closedPillWindows: [UUID: (session: UUID, until: Date)] = [:]

    @ObservationIgnored private var lastPillText: [UUID: String] = [:]

    /// cra://debug?mcpStep=<tool>&tab=<id>[&agent=<name>]: a step of an agent with no connection ("Test agent", or
    /// that name, each name a session of its own), noted as a call is (the pill, the face on the tab's row), so a
    /// scenario can show the pill without an MCP client. A nil tab is a step that names no tab (tab_open).
    @ObservationIgnored private var debugSessions: [String: UUID] = [:]

    // MARK: The face in the sidebar

    /// Tabs an agent worked or lingered in, their sidebar cards, and session agent metadata (MCPAgentWorking).
    @ObservationIgnored var workingState = MCPAgentWorking()

    @ObservationIgnored private var workingSweep: DispatchWorkItem?

    /// cra://debug?mcpStep=<tool>&windowless=<url>: a step of a test agent in a windowless page of its own at `url`,
    /// opened at its first step, as tab_open windowless=true opens one (Discussion #1123).
    @ObservationIgnored private var debugWindowless: [String: UUID] = [:]

    /// The session of cra://debug?agentWorking, a scenario's agent without a connection.
    @ObservationIgnored private let debugWorkingSession = UUID()
}

extension MCPServer {
    static let shared = MCPServer()

    /// Agents the user answered, remembered by identity (MCPAgents). Settings lists and forgets them.
    var agents: [MCPAgent] { settings.agents }

    /// page_evaluate and page_mock: off unless the user turns them on, since a script can read anything a page
    /// holds, passwords Chromium filled in included (an agent's click counts as the user's gesture), and mocks
    /// control responses/headers that drive page scripts.
    var allowsScripts: Bool {
        get { settings.allowsScripts }
        set {
            settings.allowsScripts = newValue
            if !newValue {
                clearAllMocks()
                revokeReplPermissions(reason: "JavaScript access was turned off.")
            }
        }
    }

    private func clearAllMocks() {
        for page in pages.values { page.clearMocks() }
        BrowserHeadersService.shared.clearAll()
    }

    /// history_search: off unless the user turns it on.
    var allowsHistory: Bool {
        get { settings.allowsHistory }
        set {
            settings.allowsHistory = newValue
            if !newValue {
                revokeReplPermissions(reason: "History access was turned off.")
            }
        }
    }

    /// browser_repl: off unless the user turns it on (or `-mcpAllowsRepl YES` was passed for this run).
    var allowsRepl: Bool {
        get { effectiveAllowsRepl }
        set {
            let wasEffective = effectiveAllowsRepl
            if !newValue { allowsReplForRun = false }
            settings.allowsRepl = newValue
            if wasEffective && !effectiveAllowsRepl {
                revokeReplPermissions(reason: "REPL access was turned off.")
            }
        }
    }

    var effectiveAllowsRepl: Bool { settings.allowsRepl || allowsReplForRun }

    var effectiveDisabledTools: Set<String> {
        var off = settings.disabledTools
        if effectiveAllowsRepl { off.remove("browser_repl") }
        return off
    }

    /// Approve local agents without a confirmation prompt (Settings ▸ AI ▸ Agents).
    var approvesAgents: Bool {
        get { settings.approvesAgents }
        set {
            settings.approvesAgents = newValue
            // Every other call asks again; a script that's running wouldn't.
            if !newValue { revokeReplPermissions(reason: "Approving local agents without asking was turned off.") }
        }
    }

    /// How long the pill, the cursor and the row's face stay after an agent's last step
    /// (Settings ▸ AI ▸ Agents, discussion #862).
    var linger: MCPAgentPresence.Linger {
        get { settings.linger }
        set { settings.linger = newValue }
    }

    /// The page an agent controls glows softly from its edges while its pill is up (Settings ▸ AI ▸ Agents, off by
    /// default; AgentGlow).
    var pageGlow: Bool {
        get { settings.pageGlow }
        set {
            settings.pageGlow = newValue
            for window in app?.mainWindows ?? [] { window.agentGlow?.look() }
        }
    }

    /// Pages agents open come to the front as sidebar tabs (Settings ▸ AI ▸ Agents ▸ Show what agents do, #1557; off by
    /// default): off, agents open them as they ask, a windowless page or a tab behind.
    var showsWork: Bool {
        get { settings.showsWork }
        set { settings.showsWork = newValue }
    }

    /// With `showsWork`, agents' pages open behind the tab the user is on, not in front.
    var showsWorkBehind: Bool {
        get { settings.showsWorkBehind }
        set { settings.showsWorkBehind = newValue }
    }

    /// Whether a tab the page of tab `id` opens in front opens behind instead (MCPOpenInView.keepsPagesTabBehind).
    func keepsPagesTabBehind(_ id: UUID, onScreen: Bool) -> Bool {
        MCPOpenInView.keepsPagesTabBehind(showsWork: showsWork, behind: showsWorkBehind,
                                          agentWorksInPage: workingState.contains(tab: id), pageOnScreen: onScreen)
    }

    /// Whether an agent works in the tab `id` now.
    func works(in id: UUID) -> Bool { workingState.contains(tab: id) }

    /// Whether an activation request for `id` (or a pop-up spawned by an off-screen agent tab) stays behind instead of
    /// selecting the tab or bringing Cra forward (MCPOpenInView.keepsActivationBehind).
    func keepsActivationBehind(_ id: UUID, onScreen: (UUID) -> Bool, opener: (UUID) -> UUID?) -> Bool {
        MCPOpenInView.keepsActivationBehind(for: id, showsWork: showsWork, behind: showsWorkBehind,
                                            agentWorksInPage: { workingState.contains(tab: $0) },
                                            pageOnScreen: onScreen, opener: opener)
    }

    /// The pill only over the pages an agent works in, one per page (Settings ▸ AI ▸ Agents, Discussion #1123, off by
    /// default): off, one pill per window with its face over the other tabs (#579). A switch takes every pill down,
    /// so the next step shows the chosen one.
    var pillPerPage: Bool {
        get { settings.pillPerPage }
        set {
            guard newValue != settings.pillPerPage else { return }
            settings.pillPerPage = newValue
            for window in app?.mainWindows ?? [] { window.dropAgentPills() }
            pillShown.removeAll()
            lastPillText.removeAll()
        }
    }

    /// A card at the bottom of the sidebar for each tab an agent works in that isn't on screen (Settings ▸ AI ▸ Agents,
    /// Discussion #1123, off by default; NowPlayingTrayView).
    var agentCard: Bool {
        get { settings.agentCard }
        set { settings.agentCard = newValue }
    }

    /// Settings ▸ AI ▸ Agents ▸ Profiles agents can access (Discussion #1183): All profiles unless the user limits them.
    var profileAccess: MCPProfileAccess { settings.profileAccess }

    /// All profiles checked or unchecked. Unchecked, every profile there is stays checked (or the selection All profiles
    /// replaced comes back), so nothing is taken away until a profile's box is unchecked.
    func setAllProfiles(_ on: Bool) {
        guard let app else { return }
        changeProfileAccess { $0.setAll(on, profiles: app.store.profiles.map(\.id)) }
    }

    /// One profile's box (Default is nil), while All profiles is unchecked.
    func setProfile(_ id: UUID?, allowed: Bool) {
        changeProfileAccess { $0.set(id, allowed: allowed) }
    }

    /// Access taken away ends at once, not at the agent's next call: its windowless pages in those profiles close, its
    /// calls in flight there stop (each checks `allowsTab` as it goes), and the pages stop reporting to it. Claude in
    /// Chrome pauses while only some profiles are checked and comes back with All profiles (NativeMessagingHosts).
    private func changeProfileAccess(_ edit: (inout MCPProfileAccess) -> Void) {
        let previous = settings.profileAccess
        var access = previous
        edit(&access)
        guard access != previous else { return }
        let wasLimited = previous.isLimited
        settings.profileAccess = access
        let narrowed: Bool
        if let next = access.allowed {
            narrowed = previous.allowed.map { !$0.isSubset(of: next) } ?? true
        } else {
            narrowed = false
        }
        if narrowed {
            revokeReplPermissions(reason: "Profile access was restricted.")
        }
        NativeMessagingHosts.setProfileAccess(access)
        if let app {
            var revokedTabs: Set<UUID> = []
            for (id, tab) in agentTabs where !allows(path: tab.browser.profilePath, store: app.store) {
                revokedTabs.insert(id)
                if let w = handoffWindows.removeValue(forKey: id) { w.cancelHandoffFromAgentOrRevoke() }
                handoffs.revoke(tabID: id)
                completeHandoffWaiter(forTab: id, state: "revoked")
                handoffCardTexts.removeValue(forKey: id)
                transfers.removeValue(forKey: id)?.close()
                MCPPage.removeBlocker(for: tab.browser); tab.browser.close(); agentTabs.removeValue(forKey: id)
                pages.removeValue(forKey: id)?.detach(); pointerPositions.removeValue(forKey: id)
                workingState.removeTab(id)
            }
            for (id, page) in pages where agentTabs[id] == nil && !allows(tab: id, store: app.store) {
                revokedTabs.insert(id)
                shownWindowlessTabs.removeValue(forKey: id)
                transfers.removeValue(forKey: id)?.close()
                page.detach(); pages.removeValue(forKey: id); pointerPositions.removeValue(forKey: id)
                workingState.removeTab(id)
            }
            for owner in Array(attachedTabsByOwner.keys) {
                attachedTabsByOwner[owner] = attachedTabsByOwner[owner]?.filter { allowsTab($0, owner: owner, app: app) }
                if attachedTabsByOwner[owner]?.isEmpty == true { attachedTabsByOwner.removeValue(forKey: owner) }
            }
            if BrowserHeadersService.shared.hasActiveRules {
                BrowserHeadersService.shared.noteTabAttachmentsChanged()
                Task { @MainActor in _ = await BrowserHeadersService.shared.syncSessionRules() }
            }
            let swept = workingState.sweep(now: Date(),
                                           isTabValid: { agentTabs[$0] != nil || allows(tab: $0, store: app.store) },
                                           isWaitingHandoff: { handoffs.isWaitingUser(tabID: $0) },
                                           isLive: { retainsAgentSession($0) })
            revokedTabs.formUnion(swept)
            showWorking()
            if !revokedTabs.isEmpty {
                for window in app.mainWindows {
                    window.dismissAgentPresence(dismissPerPageTabs: revokedTabs, hideCursorTabs: revokedTabs, removeWindowPillTabs: revokedTabs)
                }
            }
        }
        if wasLimited != access.isLimited, UserDefaults.standard.bool(forKey: "mcpEnabled") {
            NativeMessagingHosts.relink(into: AppPaths.chromiumCache, clock: app?.composition.clock ?? LiveScheduler.shared)
        }
    }

    /// A profile's pages, by their Chromium folder (nil: Default). A folder that is no profile's any more (one deleted
    /// while its page was open) counts only under All profiles.
    func allows(path: String?, store: SidebarStore) -> Bool {
        guard let path else { return profileAccess.allows(nil) }
        // An agent's own empty profile (clean=true) holds nothing of the user's, whichever profiles are open to agents.
        if MCPCleanProfile.isFolder((path as NSString).lastPathComponent) { return true }
        guard let profile = store.profileID(path: path) else { return !profileAccess.isLimited }
        return profileAccess.allows(profile)
    }

    /// A sidebar tab an agent may use: a normal one, in a profile open to agents (its shared favorites list's, else
    /// its space's).
    private func allows(tab id: UUID, store: SidebarStore) -> Bool {
        store.mcpTab(id) != nil && profileAccess.allows(store.profileID(item: id))
    }

    /// The tab `id` for this connection: one of its windowless pages, or a sidebar tab, in a profile open to agents.
    func allowsTab(_ id: UUID, owner: UUID, app: AppDelegate) -> Bool {
        if let agent = agentTabs[id] { return agent.owner == owner && allows(path: agent.browser.profilePath, store: app.store) }
        return allows(tab: id, store: app.store)
    }

    /// The normal spaces in sidebar order with their profiles, the ones an agent may name.
    private func spacesWithProfiles(_ store: SidebarStore) -> [(id: UUID, profile: UUID?)] {
        store.spaceOrder.filter { store.space($0) != nil && !store.isIncognito(space: $0) }.map { ($0, store.profileID(space: $0)) }
    }

    /// What marks the sidebar's agent tabs and spaces (Settings ▸ AI ▸ Agents, Discussion #1123): the face alone by default.
    var sidebarMark: MCPAgentPresence.SidebarMark {
        get { settings.sidebarMark }
        set { settings.sidebarMark = newValue }
    }

    /// A YES/NO launch argument (-key YES), never a saved preference.
    private static func launchArgument(_ key: String) -> Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[key] != nil && UserDefaults.standard.bool(forKey: key)
    }

    private nonisolated static var settingsFile: URL { AppPaths.file("mcp.json") }

    private static func loadSettings() -> MCPSettings {
        var loaded = MCPSettings.decode(try? Data(contentsOf: settingsFile))
        if launchArgument("mcpAllowsScripts") { loaded.allowsScripts = true }
        if launchArgument("mcpAllowsHistory") { loaded.allowsHistory = true }
        return loaded
    }

    private nonisolated static let settingsWriter = MCPSettingsWriter(fileURL: settingsFile)

    private static func save(_ settings: MCPSettings) { settingsWriter.enqueue(settings) }

    nonisolated func flushSaves() { Self.settingsWriter.flush() }

    private var path: String { AppPaths.file("mcp.sock").path }

    var configuration: String {
        MCPAgentSetup.configurationJSON(for: MCPAgentInstaller.shared.entry)
    }

    func start(app: AppDelegate) {
        self.app = app
        BrowserHeadersService.shared.attachedBrowsersProvider = { [weak self] owner in
            self?.attachedBrowsers(for: owner) ?? []
        }
        BrowserHeadersService.shared.ownersForTabProvider = { [weak self] tabID in
            self?.headerOwners(for: tabID) ?? []
        }
        BrowserHeadersService.shared.ownersForBrowserProvider = { [weak self] browser in
            self?.headerOwners(for: browser) ?? []
        }
        BrowserHeadersService.shared.sessionNameProvider = { [weak self] owner in
            self?.keeper.sessionName(for: owner)
        }
        BrowserHeadersService.shared.onRulesChanged = { [weak self] _ in
            guard let self else { return }
            for page in self.pages.values {
                page.syncHeaderNetworkWatch()
            }
        }
        BrowserHeadersService.shared.onAbort = { [weak self] owners in
            self?.handleHeaderAbortForRepl(owners: owners)
        }
        setEnabled(UserDefaults.standard.bool(forKey: "mcpEnabled"))
        // An installed `cra` and its skills follow this Cra (MCPCommandLineSetup.refresh).
        let testCopy = Self.keepsSettingToThisRun
        DispatchQueue.global(qos: .utility).async { MCPCommandLineSetup.refresh(testCopy: testCopy) }
        if autoQuit.launchedByAgent {
            CraLog.note("mcp: opened by an agent's bridge")
            // A click or keypress in a Cra window is the user's: agents drive pages through DevTools, not AppKit events.
            // A ⌘ key a page has goes from Chrome's application straight to its window, past this monitor; the one that
            // matters, ⌘. (Take Over), counts in stopFromPill.
            userInput = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
                if event.window != nil { self?.userActed(event.type == .keyDown ? "a keypress" : "a click") }
                return event
            }
        }
        considerQuitting()
    }

    /// The user clicked or typed in a Cra window, or took over from an agent: a Cra an agent opened is the user's from now
    /// on and stays (MCPAutoQuit). Coming to the front alone doesn't count: macOS can hand the front to a hidden app.
    func userActed(_ how: String) {
        guard autoQuit.launchedByAgent, !autoQuit.userTookOver else { return }
        autoQuit.userActed()
        pendingQuit?.cancel(); pendingQuit = nil
        if let userInput { NSEvent.removeMonitor(userInput); self.userInput = nil }
        CraLog.note("mcp: opened by an agent, now the user's (\(how))")
    }

    /// Plans the quit of a Cra an agent opened, when no agent is connected (MCPAutoQuit.plan).
    private func considerQuitting() {
        pendingQuit?.cancel(); pendingQuit = nil
        guard case .quit(let delay) = autoQuit.plan(clients: clients.count + (keeper.isHolding ? 1 : 0)), let app else { return }
        pendingQuit = app.composition.clock.after(delay) { [weak self] in self?.quitIfAgentsDone() }
    }

    private func quitIfAgentsDone() {
        pendingQuit = nil
        guard case .quit = autoQuit.plan(clients: clients.count + (keeper.isHolding ? 1 : 0)), let app else { return }
        let dialogOpen = !asking.isEmpty || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
        if let blocker = MCPAutoQuit.blocker(downloadsRunning: DownloadHistory.shared.hasRunningDownloads, dialogOpen: dialogOpen) {
            CraLog.note("mcp: opened by an agent, not quitting yet: \(blocker)")
            pendingQuit = app.composition.clock.after(MCPAutoQuit.blockedRetry) { [weak self] in self?.quitIfAgentsDone() }
            return
        }
        CraLog.note("mcp: opened by an agent and no agent is connected, quitting")
        app.quitForAgents()
    }

    func setEnabled(_ value: Bool) {
        stop()
        let wasSaved = UserDefaults.standard.bool(forKey: "mcpEnabled")
        if value { listen() }
        // The setting is saved on only while the listener runs, so a listener that fails leaves the switch, the setting and
        // Claude Code's native messaging host all off, at launch too (LocalAgentsSwitch).
        let setting = LocalAgentsSwitch.after(asked: value, listening: enabled, wasSaved: wasSaved)
        // A copy started with -mcpEnabled or CRA_DATA_DIR changes the value for this run only, never the saved setting,
        // which it shares with the installed Cra (LocalAgentsSwitch.keepsToThisRun).
        if Self.keepsSettingToThisRun {
            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["mcpEnabled"] = setting.saved
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        } else {
            UserDefaults.standard.set(setting.saved, forKey: "mcpEnabled")
        }
        // Claude Code's native messaging host is linked only while this is on (KnownNativeHosts.claudeCode), and off its
        // open connection ends too.
        if setting.relinks {
            NativeMessagingHosts.relink(into: AppPaths.chromiumCache, clock: app?.composition.clock ?? LiveScheduler.shared)
        }
    }

    /// This copy keeps Allow local agents to control Cra to its own run (LocalAgentsSwitch.keepsToThisRun).
    static var keepsSettingToThisRun: Bool {
        LocalAgentsSwitch.keepsToThisRun(
            commandLine: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["mcpEnabled"] != nil,
            dataFolder: ProcessInfo.processInfo.environment["CRA_DATA_DIR"])
    }

    private func listen() {
        do {
            let endpoint = try MCPListener(path: path)
            let fd = try endpoint.bind()
            MCPTransfers.removeAbandonedUploads()
            self.endpoint = endpoint
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            source.setEventHandler { [weak self] in self?.acceptClient(fd) }
            source.setCancelHandler { close(fd) }
            listener = source
            enabled = true
            listening = .listening
            source.resume()
        } catch {
            listening = .failed(reason: error.localizedDescription)
            CraLog.note("mcp: could not start: \(error.localizedDescription)")
        }
    }

    func stop() {
        generation = UUID()
        enabled = false
        listening = .off
        cancelAllReplRuns(clearAllState: true, reason: "MCP server stopped.")
        endpoint?.stop()
        endpoint = nil
        listener?.cancel()
        listener = nil
        for fd in clients { shutdown(fd, SHUT_RDWR) }
        clients.removeAll(); connections.removeAll(); stoppedSessions.removeAll(); lastPill = nil
        identities.removeAll(); keptSessionOwners.removeAll()
        closedPills.removeAll(); closedPillTabs.removeAll(); closedPillWindows.removeAll()
        pillShown.removeAll(); lastPillText.removeAll()
        for w in handoffWindows.values { w.cancelHandoffFromAgentOrRevoke() }
        handoffWindows.removeAll(); handoffs = MCPHandoffStore()
        completeAllHandoffWaiters(state: "revoked")
        handoffCardTexts.removeAll()
        for transfer in transfers.values { transfer.close() }; transfers.removeAll()
        for tab in agentTabs.values { MCPPage.removeBlocker(for: tab.browser); tab.browser.close() }
        agentTabs.removeAll()
        for owner in cleanSessionOwners { endCleanSession(owner) }
        cleanSessionOwners.removeAll()
        for timer in keepaliveTimers.values { timer.cancel() }
        keepaliveTimers.removeAll()
        batchTabs.removeAll()
        evictedTabs.removeAll()
        lastPressureSweep = nil
        lastPressureSweepLevel = nil
        for page in pages.values { page.detach() }
        attachedTabsByOwner.removeAll()
        BrowserHeadersService.shared.clearAll()
        pages.removeAll(); pointerPositions.removeAll(); ownedTabs.removeAll(); shownWindowlessTabs.removeAll(); sessionGraces.removeAll(); keeper.removeAll()
        workingState.removeAll(); showWorking()
        for window in app?.mainWindows ?? [] { window.dismissAgentPresence(dismissAllPills: true) }
    }

    private func acceptClient(_ fd: Int32) {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        _ = fcntl(client, F_SETFD, FD_CLOEXEC)
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) | O_NONBLOCK)
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { close(client); return }
        releaseIdleConnections()
        guard MCPConnection.admit(client, open: clients.count) else {
            CraLog.note("mcp: turned a connection away, \(clients.count) agents already connected")
            return
        }
        var one: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
        clients.insert(client)
        autoQuit.connected()
        pendingQuit?.cancel(); pendingQuit = nil
        let session = generation
        let peer = MCPPeer.of(socket: client)
        let protocolSession = MCPSession(serverVersion: MCPConnection.serverVersion())
        protocolSession.disabledTools = { [weak self] in
            self?.effectiveDisabledTools ?? ["page_evaluate", "page_mock", "browser_headers", "history_search", "browser_repl"]
        }
        protocolSession.offReason = { name in
            switch name {
            case "history_search":
                return "history_search is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents read your history."
            case "page_mock":
                return MCPMock.disabledReason
            case "browser_headers":
                return BrowserHeaders.disabledReason
            case "browser_repl":
                return MCPReplPolicy.disabledReason
            default:
                return "page_evaluate is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages; until then use page_read, page_snapshot and page_screenshot."
            }
        }
        protocolSession.privateControl = { [weak self, weak protocolSession] method, params, completion in
            guard let self else {
                completion(MCPError.content("Cra MCP server is unavailable.", code: .pageUnavailable))
                return
            }
            let clientName = protocolSession?.clientName ?? ""
            guard self.authorize(client: client, name: clientName, peer: peer, completion: {
                completion(MCPInputOutcome.rejected($0, for: method, code: .authorization))
            }) else { return }
            self.handleSessionControl(method: method, params: params, clientName: clientName, peer: peer, completion: completion)
        }
        // The connection's session; a `cra` command's initialize may swap it for the one it names (adopt below).
        let owner = Owner(keeper.open())
        connections[owner.id, default: []].insert(client)
        let dispatcher = MCPChannelDispatcher(isActive: { [weak self] in
            guard let self else { return false }
            return self.enabled && self.generation == session && !self.stoppedSessions.contains(owner.id)
        }) { [weak self] line, parsed, reply, finishReply in
            guard let self else {
                finishReply(nil)
                return
            }
            protocolSession.receive(line, parsedObject: parsed, perform: { name, arguments, completion in
                // Nothing runs before the user allowed this agent.
                guard self.authorize(client: client, name: protocolSession.clientName ?? "", peer: peer, completion: {
                    completion(MCPInputOutcome.rejected($0, for: name, code: .authorization))
                }) else { return }
                // A `cra` command's initialize named the session it shares with the agent's earlier commands: it
                // joins it at its first allowed call, so a program the user hasn't allowed never keeps one.
                if !owner.adopted, let clientName = protocolSession.clientName, let named = protocolSession.sessionName {
                    owner.adopted = true
                    self.adopt(owner, client: client, clientName: clientName, session: named, peer: peer)
                    if let requestedKeep = protocolSession.sessionKeep {
                        self.sessionGraces[owner.id] = MCPSessionKeeper.clampedGrace(requestedKeep, defaultGrace: self.sessionGrace)
                    }
                }
                self.lastTool = name
                let clientName = protocolSession.clientName ?? ""
                let agentDisplayName = clientName == MCPCommandLine.clientName ? MCPCommandLine.pillName(agent: peer.agent) : MCPAgents.displayName(clientName)
                let agentID = self.identities[client]
                self.noteActivity(agent: agentDisplayName, agentID: agentID, session: owner.id, tool: name, arguments: arguments)
                let peerIsOpen: () -> Bool = { MCPConnection.peerIsOpen(client) }
                self.perform(name, arguments: arguments, owner: owner.id, agentName: agentDisplayName, clientID: client, reply: reply, finishOnEOF: {
                    finishReply(nil)
                }, canContinue: { [weak self] in
                    self?.enabled == true && self?.generation == session && self?.stoppedSessions.contains(owner.id) == false
                        && reply.isPending && !reply.isCancelled
                        && (!MCPProtocol.requiresOpenPeer(name) || peerIsOpen())
                }, peerIsOpen: peerIsOpen, completion: { result in
                    if name == "browser_repl" {
                        completion(result)
                    } else {
                        completion(Self.withHeaderNotice(result, owner: owner.id))
                    }
                })
            }) { data in
                finishReply(data)
            }
        }

        // Event-driven non-blocking channel directly on .main: zero OS thread spawns per CLI call,
        // zero E-core utility hops, and synchronous writes on the fast path.
        let channel = MCPClientChannel(fd: client, now: { [weak self] in self?.now ?? Date() }) { channel, line, parsed in
            dispatcher.dispatch(channel: channel, line: line, parsed: parsed)
        } onCancel: { key in
            dispatcher.cancel(key: key)
        } onEOF: { [weak self] in
            self?.cancelHandoffWaiters(forClient: client)
            if !MCPConnection.peerCanReceive(client) {
                self?.cancelReplRuns(forClient: client)
            }
        } onDisconnected: { [weak self] in
            self?.clientChannels.removeValue(forKey: client)
            self?.disconnected(client, owner: owner.id)
        }
        clientChannels[client] = channel
        channel.start()
    }

    /// The session a connection belongs to; a `cra` command's initialize can move it to the session it names.
    private final class Owner: @unchecked Sendable {
        var id: UUID
        var adopted = false
        init(_ id: UUID) { self.id = id }
    }

    private var now: Date { app?.composition.clock.now ?? Date() }

    private func evictionScope(for owner: UUID) -> MCPAgentTabReclaim.Scope {
        keeper.sessionKey(for: owner).map { .session($0) } ?? .owner(owner)
    }

    private func keptSessionKeys() -> [UUID: MCPSessionKeeper.SessionKey] {
        Dictionary(uniqueKeysWithValues: keptSessionOwners.compactMap { owner in
            keeper.sessionKey(for: owner).map { (owner, $0) }
        })
    }

    private func tabUnavailableRejection(for id: UUID, owner: UUID) -> (message: String, reason: MCPError.Reason?) {
        if let reason = evictedTabs.reason(for: id, scope: evictionScope(for: owner)),
           let message = MCPAgentTabReclaim.errorMessage(for: reason) {
            return (message, reason)
        }
        return (MCPProtocol.unknownTab, nil)
    }

    /// A `cra` command named `session`: from now on it uses that session of its agent's, kept from the agent's earlier
    /// commands if one is (MCPSessionKeeper). Who the agent is comes from the socket, not from what the client says.
    private func adopt(_ owner: Owner, client: Int32, clientName: String, session: String, peer: MCPPeer) {
        expireDueSessions()
        guard let key = MCPSessionKeeper.key(clientName: clientName, signer: peer.signer, launcher: peer.launcher, session: session) else { return }
        let outcome = keeper.join(owner.id, key: key, now: now)
        if let expired = outcome.expired { endSession(expired, stopWorking: false, evictionScope: .session(key)) }
        let joined = outcome.owner
        keptSessionOwners.insert(joined)
        guard joined != owner.id else { return }
        keepaliveTimers.removeValue(forKey: joined)?.cancel()
        remove(client, from: owner.id)
        owner.id = joined
        connections[joined, default: []].insert(client)
    }

    /// A connection ended. Its session ends with it, unless a `cra` command named it: then it's kept for the next
    /// command (MCPSessionKeeper), with its windowless pages, panes and pages' logs, and its pill lingers as after any step.
    private func disconnected(_ client: Int32, owner: UUID) {
        cancelReplRuns(forClient: client)
        clients.remove(client)
        identities.removeValue(forKey: client)
        remove(client, from: owner)
        // Stopped stays set until the session's last connection ends: the others' calls keep refusing (canContinue).
        let stopped = stoppedSessions.contains(owner)
        let grace = sessionGraces[owner] ?? sessionGrace
        let ownerScope = evictionScope(for: owner)
        let keptKeys = keptSessionKeys()
        let outcome = keeper.closeSession(owner, stopped: stopped, now: now, grace: grace, canEvict: { [self] id in
            !self.sessionHasRunningTransfers(id) && !self.hasActiveReplRun(for: id)
        })
        for evicted in outcome.evicted {
            let scope: MCPAgentTabReclaim.Scope = keptKeys[evicted].map { .session($0) } ?? .owner(evicted)
            endSession(evicted, stopWorking: false, evictionScope: scope)
        }
        if outcome.closing != .stillOpen { stoppedSessions.remove(owner) }
        switch outcome.closing {
        case .stillOpen:
            break
        case .end:
            endSession(owner, stopWorking: stopped, evictionScope: ownerScope)
        case .keep(let until):
            scheduleKeepaliveTimer(owner: owner, leaseID: outcome.leaseID, until: until)
        }
        detachPagesIfIdle()
        considerQuitting()
    }

    private func scheduleKeepaliveTimer(owner: UUID, leaseID: UUID?, until: Date) {
        keepaliveTimers.removeValue(forKey: owner)?.cancel()
        let generation = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.keepaliveTimers.removeValue(forKey: owner)
            let scope = self.evictionScope(for: owner)
            guard self.generation == generation, self.keeper.expire(owner, leaseID: leaseID, now: self.now) else { return }
            self.endSession(owner, stopWorking: false, evictionScope: scope)
            self.considerQuitting()
        }
        keepaliveTimers[owner] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, until.timeIntervalSince(now)) + 0.05, execute: work)
    }

    private func sessionHasRunningDownloads(_ owner: UUID) -> Bool {
        if agentTabs.contains(where: { $0.value.owner == owner && transfers[$0.key]?.hasRunningDownloads == true }) { return true }
        return (ownedTabs[owner] ?? []).contains { transfers[$0]?.hasRunningDownloads == true }
    }

    private func sessionHasRunningTransfers(_ owner: UUID) -> Bool {
        if agentTabs.contains(where: {
            $0.value.owner == owner && (transfers[$0.key]?.hasRunningDownloads == true || transfers[$0.key]?.hasRunningUploads == true)
        }) { return true }
        return (ownedTabs[owner] ?? []).contains { transfers[$0]?.hasRunningDownloads == true || transfers[$0]?.hasRunningUploads == true }
    }

    private func handleSessionControl(method: String, params: [String: Any], clientName: String, peer: MCPPeer, completion: ([String: Any]) -> Void) {
        expireDueSessions()
        func jsonContent(_ object: [String: Any]) -> [String: Any] {
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
            return MCPProtocol.content(String(decoding: data, as: UTF8.self), failed: false)
        }
        let now = self.now
        switch method {
        case "_cra/sessions":
            let rows = keeper.listSessions(clientName: clientName, signer: peer.signer, launcher: peer.launcher, now: now).map { info -> [String: Any] in
                var item: [String: Any] = [
                    "session": info.session,
                    "state": info.state,
                    "connections": info.connections,
                    "windowlessTabs": agentTabs.values.filter { $0.owner == info.owner }.count,
                    "ownedTabs": ownedTabs[info.owner]?.count ?? 0,
                    "runningDownloads": sessionHasRunningDownloads(info.owner)
                ]
                if let until = info.until { item["expiresInSeconds"] = max(0, Int(until.timeIntervalSince(now).rounded())) }
                return item
            }
            completion(jsonContent(["sessions": rows]))
        case "_cra/close":
            guard let session = params["session"] as? String else {
                completion(MCPError.content("session must be a string (use \"\" for the default session).", code: .invalidArgument))
                return
            }
            let label = session.isEmpty ? "default" : session
            guard let target = keeper.resolveOwned(clientName: clientName, signer: peer.signer, launcher: peer.launcher, session: session, now: now) else {
                completion(MCPError.content("No session '\(label)' found for this caller.", code: .failed))
                return
            }
            guard !sessionHasRunningDownloads(target) else {
                completion(MCPError.content("Session '\(label)' has a running download and cannot be closed.", code: .failed))
                return
            }
            let scope = evictionScope(for: target)
            switch keeper.closeOwned(target, now: now) {
            case .notFound:
                completion(MCPError.content("No session '\(label)' found for this caller.", code: .failed))
            case .activeConnection:
                completion(MCPError.content("Session '\(label)' has an active connection and cannot be closed.", code: .failed))
            case .closed:
                stoppedSessions.remove(target)
                endSession(target, stopWorking: true, evictionScope: scope)
                considerQuitting()
                completion(jsonContent(["closed": session]))
            }
        case "_cra/keepalive":
            guard let session = params["session"] as? String else {
                completion(MCPError.content("session must be a string (use \"\" for the default session).", code: .invalidArgument))
                return
            }
            let label = session.isEmpty ? "default" : session
            guard let seconds = (params["seconds"] as? NSNumber)?.doubleValue,
                  CFGetTypeID(params["seconds"] as CFTypeRef) != CFBooleanGetTypeID(),
                  seconds.isFinite, seconds > 0 else {
                completion(MCPError.content("keepalive requires seconds > 0.", code: .invalidArgument))
                return
            }
            guard let target = keeper.resolveOwned(clientName: clientName, signer: peer.signer, launcher: peer.launcher, session: session, now: now) else {
                completion(MCPError.content("No session '\(label)' found for this caller.", code: .failed))
                return
            }
            switch keeper.keepalive(target, now: now, grace: seconds) {
            case .notFound:
                completion(MCPError.content("No session '\(label)' found for this caller.", code: .failed))
            case .open(let grace):
                let effective = max(sessionGraces[target] ?? sessionGrace, grace)
                sessionGraces[target] = effective
                completion(jsonContent(["session": session, "state": "open", "graceSeconds": Int(effective.rounded())]))
            case .kept(let until, let leaseID):
                let actual = max(0, until.timeIntervalSince(now))
                sessionGraces[target] = max(sessionGraces[target] ?? sessionGrace, actual)
                scheduleKeepaliveTimer(owner: target, leaseID: leaseID, until: until)
                completion(jsonContent(["session": session, "state": "kept", "graceSeconds": Int(actual.rounded())]))
            }
        default:
            completion(MCPError.content("Unsupported control method \(method).", code: .invalidArgument))
        }
    }

    func expireDueSessions(now: Date? = nil) {
        let now = now ?? self.now
        let keptKeys = keptSessionKeys()
        let expired = keeper.expireDue(now: now)
        guard !expired.isEmpty else { return }
        for owner in expired {
            let scope: MCPAgentTabReclaim.Scope = keptKeys[owner].map { .session($0) } ?? .owner(owner)
            endSession(owner, stopWorking: false, evictionScope: scope)
        }
        detachPagesIfIdle()
        considerQuitting()
    }

    private func touchAgentTab(_ id: UUID, now: Date? = nil) {
        agentTabs[id]?.lastActivityAt = now ?? self.now
    }

    private func protection(for id: UUID, entry: AgentTabEntry) -> MCPAgentTabReclaim.Protection {
        MCPAgentTabReclaim.Protection.resolve(
            isBusy: busyTabs[id] != nil || (batchTabs[id] ?? 0) > 0,
            hasActiveReplRun: hasActiveReplRun(for: entry.owner),
            hasHandoff: handoffs.isActive(tabID: id) || handoffWindows[id] != nil || handoffWaiters.hasActiveWaiter(tabID: id),
            hasTransfer: transfers[id]?.hasRunningDownloads == true || !entry.browser.agentDownloadReady || transfers[id]?.hasRunningUploads == true,
            isSessionStopping: stoppedSessions.contains(entry.owner),
            isObserving: pages[id]?.isObserving == true,
            hasHeaderRules: BrowserHeadersService.shared.hasRules(for: entry.owner)
        )
    }

    private func agentTabCandidates() -> [MCPAgentTabReclaim.Candidate] {
        agentTabs.map { id, entry in
            MCPAgentTabReclaim.Candidate(
                id: id,
                owner: entry.owner,
                lastActivityAt: entry.lastActivityAt,
                isKeptSession: keeper.isKept(entry.owner),
                protection: protection(for: id, entry: entry)
            )
        }
    }

    private func closeAgentTab(_ id: UUID, reason: MCPError.Reason? = nil, scope: MCPAgentTabReclaim.Scope? = nil) {
        guard let entry = agentTabs.removeValue(forKey: id) else { return }
        if let w = handoffWindows.removeValue(forKey: id) { w.cancelHandoffFromAgentOrRevoke() }
        handoffs.remove(tabID: id)
        handoffCardTexts.removeValue(forKey: id)
        transfers.removeValue(forKey: id)?.close()
        MCPPage.removeBlocker(for: entry.browser)
        entry.browser.close()
        pages.removeValue(forKey: id)?.detach()
        pointerPositions.removeValue(forKey: id)
        detachTabForHeaders(id)
        workingState.removeTab(id)
        if let reason { evictedTabs.record(id, scope: scope ?? evictionScope(for: entry.owner), reason: reason) }
        closedPillTabs.removeValue(forKey: id)
        if lastPill?.tab == id { lastPill = nil }
        showWorking()
        for window in app?.mainWindows ?? [] {
            window.dismissAgentPresence(dismissPerPageTabs: [id], hideCursorTabs: [id],
                                        removeWindowPillTabs: MCPAgentTabReclaim.closeTakesWindowPill(reason: reason) ? [id] : [])
        }
    }

    /// Whether the agent would lose something with its connection: the bridge replays the handshake, not a tab, a pane, a
    /// mock, a header rule or what a script kept. A tab it only read is no reason: its page keeps the element references.
    private func losesWithConnection(_ owner: UUID, mocking: Set<UUID>) -> Bool {
        func open(_ tab: UUID) -> Bool { app?.store.item(tab) != nil }
        return stoppedSessions.contains(owner) || keptSessionOwners.contains(owner) || cleanSessionOwners.contains(owner)
            || agentTabs.values.contains { $0.owner == owner }
            || ownedTabs[owner]?.contains(where: open) == true
            || shownWindowlessTabs.contains { $0.value == owner && open($0.key) }
            || mocking.contains(owner) || BrowserHeadersService.shared.hasRules(for: owner)
            || hasActiveReplRun(for: owner) || replStateStore.stateData(for: owner) != nil
    }

    /// Nearly full, Cra asks the agents quiet the longest for their places back (MCPIdleRelease, #459): every minute, and
    /// when another agent comes.
    func releaseIdleConnections(now: Date? = nil) {
        guard clients.count >= MCPIdleRelease.nearlyFull else { return }
        let mocking = pages.values.reduce(into: Set<UUID>()) { $0.formUnion($1.mockOwners) }
        let quiet = connections.filter { !losesWithConnection($0.key, mocking: mocking) }.values.joined()
            .compactMap { client in clientChannels[client]?.quietSince.map { (id: client, since: $0) } }
        let asked = MCPIdleRelease.ask(open: clients.count, quiet: quiet, now: now ?? self.now)
        guard !asked.isEmpty else { return }
        CraLog.note("mcp: \(clients.count) agents connected, asked \(asked.count) quiet ones for their places")
        for client in asked { clientChannels[client]?.askToRelease() }
    }

    func sweepIdleAgentTabs(now: Date? = nil) {
        let now = now ?? self.now
        let victims = MCPAgentTabReclaim.idleVictims(from: agentTabCandidates(), now: now)
        guard !victims.isEmpty else { return }
        var closed = 0
        for id in victims where agentTabs[id] != nil {
            closeAgentTab(id, reason: .reclaimedIdle)
            closed += 1
        }
        if closed > 0 {
            CraLog.note("mcp reclaim: closed \(closed) idle windowless tab\(closed == 1 ? "" : "s")")
            detachPagesIfIdle()
            considerQuitting()
        }
    }

    func sweepForMemoryPressure(_ pressure: MCPAgentTabReclaim.Pressure, enabled: Bool, now: Date? = nil) {
        let now = now ?? self.now
        expireDueSessions(now: now)
        guard MCPAgentTabReclaim.sweepsForPressure(pressure, enabled: enabled, lastSweep: lastPressureSweep, lastLevel: lastPressureSweepLevel, now: now) else { return }
        lastPressureSweep = now
        lastPressureSweepLevel = pressure
        let victims = MCPAgentTabReclaim.pressureVictims(from: agentTabCandidates(), pressure: pressure, now: now)
        var closedTabs = 0
        for id in victims where agentTabs[id] != nil {
            closeAgentTab(id, reason: .reclaimedMemoryPressure)
            closedTabs += 1
        }
        var evictedSessions = 0
        if pressure == .critical {
            let keptKeys = keptSessionKeys()
            let owners = keeper.evictIdleKept(olderThan: MCPAgentTabReclaim.criticalKeptSessionIdleAfter, now: now) { [self] owner in
                !BrowserHeadersService.shared.hasRules(for: owner)
                    && !self.sessionHasRunningTransfers(owner)
                    && !self.hasActiveReplRun(for: owner)
                    && !self.agentTabs.contains { $0.value.owner == owner && self.protection(for: $0.key, entry: $0.value).isHardProtected }
            }
            for evictedOwner in owners {
                let scope: MCPAgentTabReclaim.Scope = keptKeys[evictedOwner].map { .session($0) } ?? .owner(evictedOwner)
                let ownerTabIDs = agentTabs.compactMap { id, entry in entry.owner == evictedOwner ? id : nil }
                for tabID in ownerTabIDs {
                    closeAgentTab(tabID, reason: .reclaimedMemoryPressure, scope: scope)
                }
                endSession(evictedOwner, stopWorking: false, preserveEvictedReasons: true)
                evictedSessions += 1
            }
        }
        if closedTabs > 0 || evictedSessions > 0 {
            CraLog.note("mcp reclaim: pressure \(pressure.rawValue), closed \(closedTabs) tab\(closedTabs == 1 ? "" : "s"), evicted \(evictedSessions) kept session\(evictedSessions == 1 ? "" : "s")")
            detachPagesIfIdle()
            considerQuitting()
        }
    }

    @discardableResult
    func reclaimMemoryNow() -> Bool {
        guard let carrier = agentTabs.values.first(where: { $0.browser.isCreated && !$0.browser.isClosed })?.browser else { return false }
        carrier.sendDevToolsMethod("Cra.reclaimMemory", params: "{\"pressure\":true}") { _, error in
            if let error { CraLog.note("memory reclaim: \(error)") }
        }
        return true
    }

    func liveAgentPages() -> [(id: UUID, browser: CraBrowser)] {
        agentTabs.compactMap { id, entry in
            entry.browser.isCreated && !entry.browser.isClosed ? (id, entry.browser) : nil
        }
    }

    func reclaimRunawayAgentTab(_ id: UUID) -> Bool {
        guard let entry = agentTabs[id],
              MCPAgentTabReclaim.canReclaimRunaway(protection(for: id, entry: entry)) else { return false }
        closeAgentTab(id, reason: .reclaimedRunaway)
        CraLog.note("mcp reclaim: closed runaway windowless tab")
        detachPagesIfIdle()
        considerQuitting()
        return true
    }

    private func clearSessionOverrides(for owner: UUID) {
        attachedTabsByOwner.removeValue(forKey: owner)
        for page in pages.values { page.clearMocks(for: owner) }
        BrowserHeadersService.shared.clearRules(for: owner)
    }

    /// A session is over: its windowless pages close and its panes are no longer its own. When explicitly
    /// stopped (`explicitStop`), its pill, face, and card go at once; on natural disconnect (`!explicitStop`),
    /// regular sidebar tabs keep lingering until `linger.seconds` expires (#1833).
    private func endSession(_ owner: UUID, stopWorking explicitStop: Bool,
                            evictionScope: MCPAgentTabReclaim.Scope? = nil,
                            preserveEvictedReasons: Bool = false) {
        cancelReplRuns(forOwner: owner, clearState: true, reason: "Session ended.")
        keepaliveTimers.removeValue(forKey: owner)?.cancel()
        if !preserveEvictedReasons {
            evictedTabs.removeScope(evictionScope ?? self.evictionScope(for: owner))
        }
        sessionGraces.removeValue(forKey: owner)
        keptSessionOwners.remove(owner)
        closedPills.remove(owner)
        ownedTabs.removeValue(forKey: owner)
        for (id, tabOwner) in shownWindowlessTabs where tabOwner == owner {
            shownWindowlessTabs.removeValue(forKey: id)
            transfers.removeValue(forKey: id)?.close()
        }
        clearSessionOverrides(for: owner)
        var destroyedWindowless: Set<UUID> = []
        for (id, tab) in agentTabs where tab.owner == owner {
            destroyedWindowless.insert(id)
            if let w = handoffWindows.removeValue(forKey: id) { w.cancelHandoffFromAgentOrRevoke() }
            handoffCardTexts.removeValue(forKey: id)
            transfers.removeValue(forKey: id)?.close()
            MCPPage.removeBlocker(for: tab.browser); tab.browser.close(); agentTabs.removeValue(forKey: id)
            pages.removeValue(forKey: id)?.detach(); pointerPositions.removeValue(forKey: id)
        }
        if cleanSessionOwners.remove(owner) != nil { endCleanSession(owner) }
        completeHandoffWaiters(forOwner: owner, state: "revoked")
        handoffs.removeSession(owner: owner)
        let cleared = workingState.endSession(owner, stopped: explicitStop, destroyedWindowlessTabs: destroyedWindowless, isLive: { retainsAgentSession($0) })
        if explicitStop || !workingState.hasWorking(session: owner) {
            closedPillTabs = closedPillTabs.filter { $0.value.session != owner }
            closedPillWindows = closedPillWindows.filter { $0.value.session != owner }
            if lastPill?.session == owner { lastPill = nil }
        }
        showWorking()
        if explicitStop {
            for window in app?.mainWindows ?? [] {
                window.dismissAgentPresence(session: owner, dismissWindowPillIfSessionMatches: true,
                                            dismissPerPageForSession: true, dismissPerPageTabs: cleared, hideCursorTabs: cleared)
            }
        } else if !destroyedWindowless.isEmpty {
            let clearsWindowPill = !workingState.hasWorking(session: owner)
            for window in app?.mainWindows ?? [] {
                window.dismissAgentPresence(session: clearsWindowPill ? owner : nil,
                                            dismissWindowPillIfSessionMatches: clearsWindowPill,
                                            dismissPerPageTabs: destroyedWindowless, hideCursorTabs: destroyedWindowless)
            }
        }
        detachPagesIfIdle()
    }

    private func endCleanSession(_ owner: UUID) {
        let sel = #selector(CraEngineRuntime.endAgentCleanSession(_:))
        guard CraEngineRuntime.responds(to: sel) else { return }
        CraEngineRuntime.endAgentCleanSession(MCPCleanProfile.folderName(connection: owner))
    }

    /// No agent connected and no session kept: pages stop emulating focus and reporting events.
    private func detachPagesIfIdle() {
        guard clients.isEmpty, !keeper.isHolding else { return }
        for page in pages.values { page.detach() }
        pages.removeAll()
    }

    /// Whether a session is running or kept for its next command.
    func isLive(_ session: UUID) -> Bool { connections[session]?.isEmpty == false || keeper.isKept(session) }

    /// Whether a session remains live once `excludingClient` is treated as closed.
    func isLive(_ session: UUID, excludingClient: Int32) -> Bool {
        connections[session]?.contains(where: { $0 != excludingClient }) == true || keeper.isKept(session)
    }

    private func remove(_ client: Int32, from session: UUID) {
        connections[session]?.remove(client)
        if connections[session]?.isEmpty == true { connections.removeValue(forKey: session) }
    }

    /// Whether this connection's agent may use Cra. The first time an agent connects Cra asks
    /// (Allow / Don't Allow) and remembers the answer; until then calls get a message to wait.
    private func authorize(client: Int32, name: String, peer: MCPPeer, completion: @escaping ([String: Any]) -> Void) -> Bool {
        let id = MCPAgents.identity(clientName: name, signer: peer.signer)
        if MCPAgents.signer(for: id) == .unknown {
            completion(MCPProtocol.content("Cra couldn't identify the program calling it.", failed: true))
            return false
        }
        let isFirstCheckForConnection = identities[client] != id
        identities[client] = id
        if approvesAgentsForRun { return true }
        let display = MCPAgents.displayName(name)
        let access = MCPAgents.access(for: id, in: agents, approvesAgents: settings.approvesAgents)
        if isFirstCheckForConnection, access != .ask,
           let updated = MCPAgents.updatingMetadata(for: id, path: peer.path, signingID: peer.signingID, in: settings.agents) {
            settings.agents = updated
        }
        switch access {
        case .allow: return true
        case .deny:
            completion(MCPProtocol.content("The user didn't allow \(display) to use Cra. They can change that in Settings ▸ AI ▸ Agents.", failed: true))
            return false
        case .ask:
            ask(id: id, name: display, via: peer.via, path: peer.path, signingID: peer.signingID)
            completion(MCPProtocol.asking(display))
            return false
        }
    }

    private func ask(id: String, name: String, via: String, path: String?, signingID: String?) {
        guard asking[id] == nil else { return }
        let dialog = AppDialog(title: L10n.tr("Let \u{201C}\(name)\u{201D} use Cra?"),
                               message: MCPAgents.approvalMessage(via: via, path: path, signingID: signingID),
                               actions: [DialogAction(L10n.tr("Allow")), DialogAction(L10n.tr("Don\u{2019}t Allow"), role: .cancel)])
        asking[id] = dialog
        let answer: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.asking.removeValue(forKey: id)
            guard response != .abort else { return }  // closed unanswered: ask again next time
            self.record(MCPAgent(id: id, name: name, via: via, allowed: response == .alertFirstButtonReturn, decided: Date(),
                                 path: path, signingID: signingID))
        }
        // A security question waits for the user, so this is the one time MCP brings Cra forward.
        guard let window = app?.mainWindows.first(where: { !$0.isIncognito })?.window else {
            NSApp.activate(ignoringOtherApps: true)
            answer(dialog.runModal(over: nil)); return
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.requestUserAttention(.criticalRequest)
        dialog.present(over: window, completion: answer)
    }

    /// Answers the open approval prompt as the user would (cra://debug?mcpAnswer=allow|deny, test copies).
    func answerPrompt(allow: Bool) {
        asking.values.first?.select(allow ? 0 : 1)
    }

    private func record(_ agent: MCPAgent) {
        settings.agents = MCPAgents.recording(agent, in: settings.agents)
        if !agent.allowed { disconnect(agent.id) }
    }

    /// Forgets an answer: the agent is asked again next time, and its open connections, kept sessions,
    /// and lingering faces/pills/cards close now.
    func forget(_ agent: MCPAgent) {
        settings.agents.removeAll { $0.id == agent.id }
        disconnect(agent.id)
    }

    /// cra://debug?mcpForget=<name|id>: forgets a remembered agent by name or ID as Settings ▸ Forget does.
    func debugForget(_ query: String) -> String {
        guard let agent = agents.first(where: { $0.id == query || $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }) else {
            return "mcp forget \(query): none"
        }
        forget(agent)
        return "mcp forget \(query): forgot"
    }

    /// Forwards a regular-window download update to that tab's active input observation, if any.
    func noteDownload(id: UInt32, state: MCPDownloadObservation.State, firstReport: Bool, tabID: UUID, browser: CraBrowser) {
        guard agentTabs[tabID] == nil, let page = pages[tabID] else { return }
        page.noteDownload(id: id, state: state, firstReport: firstReport, browser: browser)
    }

    private func disconnect(_ id: String) {
        var affectedSessions = Set(connections.compactMap { session, fds in
            fds.contains { identities[$0] == id } ? session : nil
        })
        let keptKeys = keptSessionKeys()
        let keptEnded = keeper.endAll { key in
            MCPAgents.identity(clientName: key.caller.clientName, signer: key.caller.signer) == id
        }
        let lingeringSessions = workingState.sessions(matchingAgentID: id)
        affectedSessions.formUnion(keptEnded)
        affectedSessions.formUnion(lingeringSessions)
        for session in affectedSessions {
            if connections[session]?.isEmpty == false { stoppedSessions.insert(session) }
            cancelReplRuns(forOwner: session, clearState: true, reason: "Agent access was revoked.")
            revokeHandoffs(for: session)
            clearSessionOverrides(for: session)
            closedPills.remove(session)
            closedPillTabs = closedPillTabs.filter { $0.value.session != session }
            closedPillWindows = closedPillWindows.filter { $0.value.session != session }
            if lastPill?.session == session { lastPill = nil }
        }
        for session in keptEnded {
            let scope: MCPAgentTabReclaim.Scope = keptKeys[session].map { .session($0) } ?? .owner(session)
            endSession(session, stopWorking: true, evictionScope: scope)
        }
        let clearedTabs = workingState.stopAgent(agentID: id, isLive: { retainsAgentSession($0) })
        showWorking()
        for session in affectedSessions {
            for window in app?.mainWindows ?? [] {
                window.dismissAgentPresence(session: session, dismissWindowPillIfSessionMatches: true,
                                            dismissPerPageForSession: true, hideCursorTabs: clearedTabs)
            }
        }
        for (fd, identity) in identities where identity == id { shutdown(fd, SHUT_RDWR) }
        considerQuitting()
    }

    private static func withHeaderNotice(_ result: [String: Any], owner: UUID) -> [String: Any] {
        let result = MCPError.adding(to: result, code: .failed)
        let meta = result["_meta"] as? [String: Any]
        if meta?[MCPProtocol.askingKey] as? Bool == true { return result }
        guard let notice = BrowserHeadersService.shared.consumePendingNotice(for: owner) else { return result }
        return MCPProtocol.attachingNotice(notice, to: result)
    }

    private func perform(_ name: String, arguments: [String: Any], owner: UUID, agentName: String? = nil,
                         clientID: Int32 = -1, reply: MCPReply? = nil, finishOnEOF: (() -> Void)? = nil,
                         canContinue: @escaping () -> Bool, peerIsOpen: @escaping () -> Bool = { true }, woke: Bool = false,
                         heldLease: UUID? = nil, completion: @escaping ([String: Any]) -> Void) {
        func reject(_ code: MCPInputOutcome.Failure, _ message: String, setting: String? = nil, reason: MCPError.Reason? = nil) {
            completion(MCPInputOutcome.rejected(MCPProtocol.content(message, failed: true), for: name, code: code, setting: setting, reason: reason))
        }
        guard let app else { reject(.pageUnavailable, "Browser is unavailable"); return }
        if name == "tabs_list" {
            let ownedOnly = arguments["ownedOnly"] as? Bool == true
            completion((try? MCPCDP.content(sidebarTabs(owner: owner, app: app, includeOpeners: true, ownedOnly: ownedOnly))) ?? MCPError.content("Could not list tabs", code: .failed))
            return
        }
        if name == "tabs_search" { searchTabs(arguments, owner: owner, app: app, completion: completion); return }
        if name == "tab_open" { openTab(arguments, owner: owner, app: app, canContinue: canContinue, completion: completion); return }
        if name == "site_notes" { notes(arguments, owner: owner, completion: completion); return }
        if name == "history_search" { historySearch(arguments, completion: completion); return }
        if name == "browser_headers" { browserHeaders(arguments, owner: owner, agentName: agentName, canContinue: canContinue, completion: completion); return }
        if name == "browser_repl" {
            runRepl(arguments, owner: owner, agentName: agentName, clientID: clientID, reply: reply,
                    finishOnEOF: finishOnEOF, canContinue: canContinue, completion: completion)
            return
        }
        if name == "folder_create" { folderCreate(arguments, completion: completion); return }
        if name == "folder_rename" || name == "folder_delete" { folderEdit(name, arguments, completion: completion); return }
        // A tab in a profile closed to agents is as unknown as a closed one (Discussion #1183).
        guard let text = arguments["tabId"] as? String, let id = UUID(uuidString: text) else {
            reject(.tabUnavailable, MCPProtocol.unknownTab); return
        }
        if name == "tab_handoff" {
            guard handoffs.status(tabID: id, owner: owner) != nil || allowsTab(id, owner: owner, app: app) else {
                let unavailable = tabUnavailableRejection(for: id, owner: owner)
                reject(.tabUnavailable, unavailable.message, reason: unavailable.reason); return
            }
            guard busyTabs[id] == nil else {
                reject(.tabBusy, "Tab is busy with another MCP action. Inspect its result before continuing."); return
            }
            if agentTabs[id] != nil { touchAgentTab(id) }
            handleTabHandoff(id, arguments: arguments, owner: owner, clientID: clientID, reply: reply,
                             finishOnEOF: finishOnEOF, app: app, completion: completion)
            return
        }
        guard allowsTab(id, owner: owner, app: app) else {
            let unavailable = tabUnavailableRejection(for: id, owner: owner)
            reject(.tabUnavailable, unavailable.message, reason: unavailable.reason); return
        }
        guard handoffs.allowsPageTool(tabID: id) else {
            reject(.tabUnavailable, "Tab is handed off to the user. Use tab_handoff to inspect status or resume.", reason: .handedOff); return
        }
        if name == "page_batch" { batch(id, arguments, owner: owner, canContinue: canContinue, peerIsOpen: peerIsOpen, completion: completion); return }
        if name == "tab_move" || name == "tab_update" {
            guard agentTabs[id] == nil else { completion(MCPError.content("Windowless pages aren't in the sidebar.", code: .tabUnavailable)); return }
            name == "tab_move" ? tabMove(id, arguments, completion: completion) : tabUpdate(id, arguments, completion: completion)
            return
        }
        let holdsLease = heldLease != nil && busyTabs[id] == heldLease
        guard busyTabs[id] == nil || holdsLease else {
            reject(.tabBusy, "Tab is busy with another MCP action. Inspect its result before continuing."); return
        }
        if let agent = agentTabs[id], agent.owner == owner, name == "tab_show" || name == "tab_close" {
            if name == "tab_show" {
                touchAgentTab(id)
                completion(MCPError.content("This is a windowless agent tab. Use page_screenshot to inspect it or open its URL in a normal tab.", code: .tabUnavailable)); return
            }
            closeAgentTab(id)
            completion(try! MCPCDP.content(["status": "closed"])); return
        }
        if name == "tab_show" || name == "tab_close" {
            tabShowOrClose(id, name: name, arguments: arguments, owner: owner, app: app, canContinue: canContinue, completion: completion)
            return
        }
        if name == "download_status" || name == "download_cancel" {
            do {
                let ownsTransferTab = agentTabs[id]?.owner == owner || shownWindowlessTabs[id] == owner
                guard canContinue(), ownsTransferTab, let transfer = transfers[id] else {
                    throw MCPCDP.Failure(message: "This connection's agent tab has no downloads.", code: .tabUnavailable)
                }
                if agentTabs[id] != nil { touchAgentTab(id) }
                completion(try transfer.run(name, arguments: arguments))
            } catch {
                let code = (error as? MCPCDP.Failure)?.code ?? .failed
                completion(MCPError.content(error.localizedDescription, code: code))
            }
            return
        }
        if name == "page_wait", MCPEventWait.kind(arguments) == .closed {
            waitUntilClosed(id, arguments, owner: owner, app: app, holdsLease: holdsLease, canContinue: canContinue, completion: completion)
            return
        }
        let browser: CraBrowser
        if let agent = agentTabs[id], agent.owner == owner {
            touchAgentTab(id)
            browser = agent.browser
        }
        else if let runtime = app.runtime(for: id), !runtime.discarded { browser = runtime.browser }
        else {
            // A sleeping or never-opened tab wakes in the background, as a ⌘-clicked link loads,
            // and the request goes on once its page has loaded (up to 10 s).
            let window = app.mainWindows.first(where: { !$0.isIncognito && $0.browsers.runtime(for: id) != nil })
                ?? app.mainWindows.first(where: { $0.windowID == app.store.lastNormalWindowID && !$0.isIncognito })
            if app.runtime(for: id) != nil { window?.browsers.touchedByAgent(id) } else { window?.browsers.ensureRuntime(for: id) }
            Task { @MainActor [weak self, weak app] in
                let loaded = { () -> Bool in
                    guard let runtime = app?.runtime(for: id) else { return false }
                    return !runtime.discarded && runtime.browser.isCreated && !runtime.browser.isLoading
                }
                for _ in 0..<100 where !loaded() && canContinue() { try? await Task.sleep(for: .milliseconds(100)) }
                guard let self, !woke, loaded(), canContinue() else {
                    reject(.pageUnavailable, "The tab was asleep and is still loading. Try again in a moment."); return
                }
                self.perform(name, arguments: arguments, owner: owner, clientID: clientID, reply: reply,
                             finishOnEOF: finishOnEOF, canContinue: canContinue, peerIsOpen: peerIsOpen, woke: true,
                             heldLease: heldLease, completion: completion)
            }
            return
        }
        guard browser.isCreated, !browser.isClosed, !browser.isIncognito else {
            reject(.pageUnavailable, "Page is not ready or has closed."); return
        }
        // Only web pages: Chrome's settings and password pages, extension pages (a password
        // manager's vault), DevTools and local files stay out of an agent's reach.
        guard MCPProtocol.navigable(browser.currentURL) else {
            reject(.pageUnavailable, "This tab isn't a web page (\(browser.currentURL.prefix(40))). Agents only work in http and https pages."); return
        }
        for tabID in Array(transfers.keys) where agentTabs[tabID] == nil && (app.store.mcpTab(tabID) == nil || app.runtime(for: tabID)?.browser !== pages[tabID]?.browser) {
            shownWindowlessTabs.removeValue(forKey: tabID)
            transfers.removeValue(forKey: tabID)?.close()
        }
        pages = pages.filter {
            let live = agentTabs[$0.key]?.browser === $0.value.browser || app.store.mcpTab($0.key) != nil && app.runtime(for: $0.key)?.browser === $0.value.browser
            if !live { $0.value.detach() }
            return live
        }
        let page = page(for: id, browser: browser)
        if MCPEventWait.startsWindow(name) { page.startEventWindow(owner) }
        if agentTabs[id] == nil { app.mainWindows.first { $0.browsers.runtime(for: id) != nil }?.browsers.touchedByAgent(id) }
        let lease: UUID?
        if holdsLease {
            lease = nil
        } else {
            let newLease = UUID()
            busyTabs[id] = newLease
            lease = newLease
        }
        let newlyAttachedForHeaders = attachTabForHeaders(id, owner: owner)
        let cdp = makeCDP(id: id, browser: browser, page: page, owner: owner, app: app, canContinue: canContinue)
        Task { @MainActor in
            defer {
                if let lease, busyTabs[id] == lease { busyTabs.removeValue(forKey: id) }
                if agentTabs[id] != nil { touchAgentTab(id) }
            }
            await page.attach(cdp)
            if (newlyAttachedForHeaders || !ChromiumFilterLists.hasLiveCachedTab(for: browser))
                && BrowserHeadersService.shared.hasRules(for: owner) {
                _ = await BrowserHeadersService.shared.syncSessionRules(failingOwner: owner)
            }
            guard cdp.canContinue() else {
                reject(.pageUnavailable, "Operation cancelled: tab, connection or server changed.")
                return
            }
            var resolvingRef: String?
            do {
                var result: [String: Any]
                if name == "page_download" {
                    if browser.isAgent {
                        if transfers[id] == nil {
                            guard transfers.count < 16 else { throw MCPCDP.Failure(message: "File-transfer tab limit reached. Close an existing transfer tab first.") }
                            transfers[id] = MCPTransfers(browser)
                        }
                    } else if shownWindowlessTabs[id] == owner {
                        if transfers[id]?.hasDownloadBrowser != true {
                            if transfers[id] == nil {
                                guard transfers.count < 16 else { throw MCPCDP.Failure(message: "File-transfer tab limit reached. Close an existing transfer tab first.") }
                            }
                            let helper = CraBrowser(agentURL: "about:blank", profilePath: browser.profilePath)
                            // Its own blank page first: a download started before that commits loses its page, so its end
                            // was reported to the user's page and the agent's download never finished.
                            guard await self.waitUntil({ helper.isCreated && helper.hasCommittedLoad && !helper.isLoading },
                                                       whileActive: { !helper.isClosed && canContinue() }),
                                  helper.isCreated, !helper.isClosed, canContinue() else {
                                helper.close()
                                throw MCPCDP.Failure(message: "The download helper page didn't start in time. Try again.", code: .timedOut)
                            }
                            if let existing = transfers[id] {
                                existing.attachDownloadBrowser(helper)
                            } else {
                                transfers[id] = MCPTransfers(browser, downloadBrowser: helper)
                            }
                        }
                    } else {
                        throw MCPCDP.Failure(message: "Download tools need a windowless tab this connection opened (tab_open windowless=true).", code: .tabUnavailable)
                    }
                }
                if ["page_download", "download_status", "download_cancel"].contains(name) {
                    try cdp.check()
                    result = try transfers[id]!.run(name, arguments: arguments)
                } else if MCPProtocol.inputTools.contains(name) {
                    let reference: (node: Int, document: String)?
                    if let ref = arguments["ref"] as? String {
                        resolvingRef = ref
                        reference = try await page.resolve(ref, cdp: cdp)
                    } else { reference = nil }
                    let targetReference: (node: Int, document: String)?
                    if name == "page_drag", let targetRef = arguments["targetRef"] as? String {
                        resolvingRef = targetRef
                        targetReference = try await page.resolve(targetRef, cdp: cdp)
                    } else { targetReference = nil }
                    resolvingRef = nil
                    let input = MCPInput(browser: browser, position: pointerPositions[id] ?? CGPoint(x: 8, y: 8), reference: reference, targetReference: targetReference, screenshotScale: page.screenshotScale, stageUploads: { [weak server = self] paths, canContinue in
                        guard let self = server else { throw MCPCDP.Failure(message: "Upload staging is unavailable.") }
                        if self.transfers[id] == nil {
                            guard self.transfers.count < 16 else { throw MCPCDP.Failure(message: "File-transfer tab limit reached.") }
                            self.transfers[id] = MCPTransfers(browser)
                        }
                        let transfer = self.transfers[id]!
                        do { return try await transfer.stage(paths, canContinue: canContinue) }
                        catch { if transfer.isEmpty, self.transfers[id] === transfer { self.transfers.removeValue(forKey: id) }; throw error }
                    }, discardUploads: { [weak server = self] paths in
                        server?.transfers[id]?.discard(paths)
                        if server?.transfers[id]?.isEmpty == true { server?.transfers.removeValue(forKey: id) }
                    }, canContinue: cdp.canContinue)
                    if agentTabs[id] == nil { input.pointer = app.mainWindows.first { !$0.isIncognito && $0.browsers.runtime(for: id) != nil }?.agentPointer(for: id) }
                    let wantsChanges = MCPProtocol.changeTools.contains(name) && arguments["changes"] as? Bool != false
                    let before = wantsChanges ? await page.before(cdp) : nil
                    // Include currently hidden profiles so a permission change cannot make an old tab appear new.
                    let beforeTabs = before != nil && agentTabs[id] == nil ? Set(app.store.allTabs().map(\.id)) : nil
                    let observingDownload = wantsChanges && agentTabs[id] == nil && !browser.isAgent && !browser.isIncognito
                    if observingDownload { page.beginDownloadObservation() }
                    defer { if observingDownload { page.endDownloadObservation() } }
                    // Copy/paste or caret movement could turn the original draft into an apparent addition.
                    if ["page_press", "page_drag", "page_fill", "page_select"].contains(name) ||
                        ["page_click", "page_type"].contains(name) &&
                        (arguments["x"] != nil || arguments["ref"] == nil && arguments["selector"] == nil) {
                        page.fields = MCPFieldReadback()
                    }
                    let beforeBlockerID = MCPPage.blocker(of: browser)?.id
                    result = await input.run(name: name, arguments: arguments)
                    if let touched = input.touched {
                        // MCPFieldReadback is tab-scoped, including failed input attempts.
                        page.fields.touch(node: touched.node, document: touched.document, value: touched.value)
                    }
                    pointerPositions[id] = input.position
                    let addChanges: ([String: Any]) -> Void = { changes in
                        let observedDownload = observingDownload && cdp.canContinue() && page.observedDownload
                        result = Self.adding(MCPChanges.addingObservedDownload(observedDownload, to: changes), to: result)
                    }
                    if let before {
                        if result["isError"] as? Bool == true || Self.text(result).contains("\"dialog_opened\"") { page.stopNetwork("watch") }
                        else {
                            var changes = await page.changes(since: before, cdp: cdp)
                            if let beforeTabs {
                                let observed = observedChildTabIds(parent: id, beforeAllTabIDs: beforeTabs, app: app)
                                if !observed.isEmpty { changes["observedChildTabIds"] = observed }
                            }
                            addChanges(changes)
                        }
                    } else if wantsChanges {
                        addChanges(MCPChanges.unavailable(.before))
                    }
                    if result["isError"] as? Bool == true,
                       arguments["targetRef"] == nil,
                       let ref = arguments["ref"] as? String,
                       Self.text(result).contains("tale"),
                       let fresh = await page.redrawn(ref, cdp: cdp) {
                        var updated = result
                        if let withText = MCPProtocol.content(Self.text(result) + " The page redrew it: \(fresh) has the same role and name.", failed: true)["content"] {
                            updated["content"] = withText
                        }
                        result = updated
                    }
                    result = input.reportingOutcome(in: result)
                    if let afterBlocker = MCPPage.blocker(of: browser), afterBlocker.id != beforeBlockerID {
                        result = Self.addingBlocker(afterBlocker, to: result)
                    }
                } else if name == "page_evaluate" {
                    guard allowsScripts else {
                        reject(.toolDisabled, "page_evaluate is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages; until then use page_read, page_snapshot and page_screenshot.", setting: "allowsScripts")
                        return
                    }
                    let expression = arguments["expression"] as! String
                    // Non-input stdio EOF still drains the response, as the bridge contract promises.
                    let value = try await cdp.call("Runtime.evaluate", ["expression": expression, "returnByValue": true, "awaitPromise": true, "timeout": 10000], timeout: 15, cleanup: true)
                    result = try MCPCDP.content(value)
                } else {
                    result = try await page.run(name, arguments: arguments, cdp: cdp, allowsScripts: allowsScripts, owner: owner)
                }
                completion(result)
            } catch {
                var message = error.localizedDescription
                if let ref = resolvingRef ?? (arguments["ref"] as? String), message.contains("tale"), let fresh = await page.redrawn(ref, cdp: cdp) {
                    message += " The page redrew it: \(fresh) has the same role and name."
                }
                let failure = error as? MCPCDP.Failure
                let code = failure?.code ?? .failed
                let setting = failure?.setting
                if MCPProtocol.inputTools.contains(name) {
                    let inputFailure = MCPInputOutcome.Failure(rawValue: code.rawValue) ?? .inputFailed
                    var failed = MCPInputOutcome.rejected(MCPProtocol.content(message, failed: true), for: name, code: inputFailure, setting: setting)
                    if code != MCPError.Code(inputFailure) {
                        failed = MCPError.adding(to: failed, code: code, setting: setting, overwrite: true)
                    }
                    completion(failed)
                } else {
                    completion(MCPError.content(message, code: code, setting: setting))
                }
            }
        }
    }

    /// page_wait event=closed: until the tab has left the sidebar, or the windowless page is gone. Doesn't wake a
    /// sleeping tab, and doesn't take one that stops being open to agents for closed.
    private func waitUntilClosed(_ id: UUID, _ arguments: [String: Any], owner: UUID, app: AppDelegate, holdsLease: Bool,
                                 canContinue: @escaping () -> Bool, completion: @escaping ([String: Any]) -> Void) {
        // In a page_batch the tab stays under the batch's own lease.
        let lease = holdsLease ? nil : UUID()
        if let lease { busyTabs[id] = lease }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(MCPProtocol.clampedWaitTimeoutMs(arguments["timeoutMs"] as? Int)))
        Task { @MainActor in
            defer { if let lease, busyTabs[id] == lease { busyTabs.removeValue(forKey: id) } }
            while agentTabs[id] != nil || app.store.mcpTab(id) != nil {
                guard canContinue() else {
                    completion(MCPError.content("Operation cancelled: tab, connection or server changed.", code: .pageUnavailable)); return
                }
                guard allowsTab(id, owner: owner, app: app) else {
                    completion(MCPError.content(MCPProtocol.unknownTab, code: .tabUnavailable)); return
                }
                guard ContinuousClock.now < deadline else {
                    completion(MCPEventWait.timedOut(.closed, captureStarted: false)); return
                }
                if agentTabs[id] != nil { touchAgentTab(id) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            completion(try! MCPCDP.content(["status": "matched", "event": "closed"]))
        }
    }

    private func page(for id: UUID, browser: CraBrowser) -> MCPPage {
        if let existing = pages[id] { return existing }
        let created = MCPPage(browser, tabID: id)
        created.allowsScriptsProvider = { [weak self] in self?.allowsScripts ?? false }
        created.latestTransfer = { [weak self] in self?.transfers[id]?.latest }
        created.headerOwnersProvider = { [weak self] in self?.headerOwners(for: id) ?? [] }
        pages[id] = created
        return created
    }

    @discardableResult
    func attachTabForHeaders(_ tabID: UUID, owner: UUID) -> Bool {
        let inserted = attachedTabsByOwner[owner, default: []].insert(tabID).inserted
        if inserted {
            pages[tabID]?.syncHeaderNetworkWatch()
            if BrowserHeadersService.shared.hasRules(for: owner) {
                BrowserHeadersService.shared.noteTabAttachmentsChanged()
            }
        }
        return inserted
    }

    func detachTabForHeaders(_ tabID: UUID, sync: Bool = true) {
        var changed = false
        for owner in Array(attachedTabsByOwner.keys) {
            if attachedTabsByOwner[owner]?.remove(tabID) != nil {
                changed = true
                if attachedTabsByOwner[owner]?.isEmpty == true {
                    attachedTabsByOwner.removeValue(forKey: owner)
                }
            }
        }
        pages[tabID]?.syncHeaderNetworkWatch()
        if changed && BrowserHeadersService.shared.hasActiveRules {
            BrowserHeadersService.shared.noteTabAttachmentsChanged()
        }
        if sync && changed && BrowserHeadersService.shared.hasActiveRules {
            Task { @MainActor in _ = await BrowserHeadersService.shared.syncSessionRules() }
        }
    }

    func headerOwners(for tabID: UUID) -> Set<UUID> {
        guard let app, handoffs.allowsPageTool(tabID: tabID) else { return [] }
        if let runtime = app.runtime(for: tabID),
           runtime.browser.isClosed || runtime.browser.isIncognito || runtime.browser is WebKitBrowser {
            return []
        }
        var owners = Set<UUID>()
        if let agent = agentTabs[tabID],
           !agent.browser.isClosed, !agent.browser.isIncognito, !(agent.browser is WebKitBrowser),
           allows(path: agent.browser.profilePath, store: app.store) {
            owners.insert(agent.owner)
        }
        for (owner, tabs) in attachedTabsByOwner where tabs.contains(tabID) && allowsTab(tabID, owner: owner, app: app) {
            owners.insert(owner)
        }
        for (owner, tabs) in ownedTabs where tabs.contains(tabID) && allowsTab(tabID, owner: owner, app: app) {
            owners.insert(owner)
        }
        return owners
    }

    func headerOwners(for browser: CraBrowser) -> Set<UUID> {
        guard !browser.isClosed, !browser.isIncognito, !(browser is WebKitBrowser) else { return [] }
        let ruleOwners = Set(BrowserHeadersService.shared.store.rules.compactMap(\.ownerID))
        guard !ruleOwners.isEmpty else { return [] }
        var matched = Set<UUID>()
        for owner in ruleOwners {
            if attachedBrowsers(for: owner).contains(where: { $0 === browser }) {
                matched.insert(owner)
            }
        }
        return matched
    }

    func attachedBrowsers(for owner: UUID) -> [CraBrowser] {
        guard let app else { return [] }
        var candidateIDs = attachedTabsByOwner[owner] ?? []
        if let owned = ownedTabs[owner] { candidateIDs.formUnion(owned) }
        for (id, tab) in agentTabs where tab.owner == owner { candidateIDs.insert(id) }

        var browsers: [CraBrowser] = []
        var seen = Set<ObjectIdentifier>()
        var liveIDs = Set<UUID>()
        for id in candidateIDs {
            guard allowsTab(id, owner: owner, app: app), handoffs.allowsPageTool(tabID: id) else { continue }
            let browser: CraBrowser?
            if let agent = agentTabs[id], agent.owner == owner {
                browser = agent.browser
            } else if app.store.mcpTab(id) != nil {
                browser = app.runtime(for: id)?.browser
            } else {
                browser = nil
            }
            guard let browser, !browser.isClosed, !browser.isIncognito, !(browser is WebKitBrowser) else { continue }
            liveIDs.insert(id)
            if seen.insert(ObjectIdentifier(browser)).inserted {
                browsers.append(browser)
            }
        }
        if attachedTabsByOwner[owner] != nil {
            if liveIDs.isEmpty { attachedTabsByOwner.removeValue(forKey: owner) }
            else { attachedTabsByOwner[owner] = liveIDs }
        }
        return browsers
    }

    private func makeCDP(id: UUID, browser: CraBrowser, page: MCPPage? = nil, owner: UUID, app: AppDelegate, canContinue: @escaping () -> Bool) -> MCPCDP {
        let cdp = MCPCDP(browser, page: page) { [weak self, weak app] in
            let agentValid = self?.agentTabs[id]?.owner == owner && self?.agentTabs[id]?.browser === browser
            let normalValid = app?.store.mcpTab(id) != nil && app?.runtime(for: id)?.browser === browser
            // Unchecking the tab's profile in Settings stops the call where it is.
            guard let self, let app else { return false }
            return canContinue() && (agentValid || normalValid) && !browser.isClosed && !browser.isIncognito
                && self.allowsTab(id, owner: owner, app: app)
                && self.handoffs.allowsPageTool(tabID: id)
        }
        let notesProfile = agentTabs[id] != nil ? app.store.profileID(path: browser.profilePath) : app.store.profileID(item: id)
        let notesPath = agentTabs[id] != nil ? browser.profilePath : nil
        cdp.notesPlace = { [weak self] site in
            MCPPage.notesLocation(for: site, profilePath: notesPath, profile: notesProfile, limited: self?.profileAccess.isLimited ?? true)
        }
        return cdp
    }

    private func waitUntil(_ condition: () -> Bool, whileActive: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() || !whileActive() { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition() && whileActive()
    }

    private func searchTabs(_ arguments: [String: Any], owner: UUID, app: AppDelegate, completion: @escaping ([String: Any]) -> Void) {
        let allTabs = sidebarTabs(owner: owner, app: app)
        let query = arguments["query"] as! String
        let matches = allTabs.filter { tab in
            MCPTabSearch.matches(query: query,
                                 title: tab["title"] as? String ?? "",
                                 url: tab["url"] as? String ?? "",
                                 space: tab["space"] as? String,
                                 folder: tab["folder"] as? String,
                                 section: tab["section"] as? String,
                                 spaceFilter: arguments["space"] as? String,
                                 folderFilter: arguments["folder"] as? String,
                                 sectionFilter: arguments["section"] as? String)
        }
        let limit = arguments["limit"] as? Int ?? 50
        let returned = Array(matches.prefix(limit))
        let result: [String: Any] = ["tabs": returned, "count": matches.count,
                                     "returned": returned.count, "truncated": matches.count > returned.count]
        completion((try? MCPCDP.content(result)) ?? MCPError.content("Could not search tabs", code: .failed))
    }

    private func openTab(_ arguments: [String: Any], owner: UUID, app: AppDelegate, canContinue: @escaping () -> Bool,
                         completion: @escaping ([String: Any]) -> Void) {
        let splitWithID = (arguments["splitWith"] as? String).flatMap(UUID.init(uuidString:))
        let splitWindow = splitWithID.flatMap { id in
            app.mainWindows.first { !$0.isIncognito && $0.browsers.runtime(for: id) != nil }
        }
        guard canContinue(), let url = arguments["url"] as? String, MCPProtocol.navigable(url),
              let window = splitWindow ?? app.mainWindows.first(where: { $0.windowID == app.store.lastNormalWindowID && !$0.isIncognito }) else {
            let validURL = (arguments["url"] as? String).map(MCPProtocol.navigable) == true
            completion(MCPError.content("Opening a tab requires an HTTP(S) URL and a normal browser window.", code: validURL ? .pageUnavailable : .invalidArgument)); return
        }
        let captureNetwork = MCPNetworkLog.captureRequested(arguments)
        // Settings ▸ AI ▸ Agents ▸ Show what agents do (#1557): the page is a sidebar tab, picked or behind.
        var arguments = arguments
        let asked = MCPOpenInView.Open(windowless: arguments["windowless"] as? Bool == true, select: arguments["select"] as? Bool == true,
                                       activate: arguments["activate"] as? Bool == true)
        let opens = MCPOpenInView.open(windowless: asked.windowless, select: asked.select, clean: arguments["clean"] as? Bool == true,
                                       activate: asked.activate, showsWork: showsWork, behind: showsWorkBehind)
        arguments["windowless"] = opens.windowless
        arguments["select"] = opens.select
        arguments["activate"] = opens.activate
        if opens != asked { arguments[Self.shownBySettings] = true }
        if MCPOpenInView.redirectedFromWindowless(askedWindowless: asked.windowless, opened: opens) {
            arguments[Self.shownWindowless] = true
        }
        if opens.windowless {
            openWindowlessTab(url: url, arguments: arguments, captureNetwork: captureNetwork, window: window,
                              owner: owner, app: app, canContinue: canContinue, completion: completion)
            return
        }
        openSidebarTab(url: url, splitWithID: splitWithID, arguments: arguments, captureNetwork: captureNetwork,
                       window: window, owner: owner, app: app, canContinue: canContinue, completion: completion)
    }

    /// The key openTab adds to the arguments when the user's setting, not the agent, chose where the page opened.
    private static let shownBySettings = "\u{1}shownBySettings"
    private static let shownWindowless = "\u{1}shownWindowless"

    /// cra://debug?mcpOpen=<url>[&windowless=1][&select=1]: tab_open from a test agent, as an MCP call makes it, its reply
    /// logged as "mcp open: windowless=… selected=… shown=…" and whether the new tab is the one in front (#1557).
    func debugOpenTab(url: String, windowless: Bool, select: Bool) {
        guard let app else { return }
        let session = debugSessions["Test agent"] ?? UUID()
        debugSessions["Test agent"] = session
        var arguments: [String: Any] = ["url": url]
        if windowless { arguments["windowless"] = true }
        if select { arguments["select"] = true }
        openTab(arguments, owner: session, app: app, canContinue: { true }) { [weak app] result in
            let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            let reply = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
            let id = (reply["tabId"] as? String).flatMap(UUID.init(uuidString:))
            let front = id.map { id in app?.mainWindows.contains { $0.selectedTabID == id } == true } ?? false
            CraLog.note("mcp open: windowless=\(reply["windowless"] as? Bool == true ? 1 : 0) selected=\(reply["selected"] as? Bool == true ? 1 : 0) "
                + "front=\(front ? 1 : 0) shown=\(reply["shownToUser"] == nil ? 0 : 1)")
        }
    }

    private func openWindowlessTab(url: String, arguments: [String: Any], captureNetwork: Bool, window: MainWindowController,
                                   owner: UUID, app: AppDelegate, canContinue: @escaping () -> Bool,
                                   completion: @escaping ([String: Any]) -> Void) {
        guard arguments["splitWith"] == nil else {
            completion(MCPError.content("splitWith cannot be combined with windowless=true.", code: .invalidArgument)); return
        }
        if let refusal = MCPProtocol.windowlessRefusal(owner: owner, owners: agentTabs.values.map(\.owner)) {
            completion(MCPError.content(refusal, code: .failed)); return
        }
        // In the named space's profile, else the one in front (or, with only some profiles open to agents, the
        // first space whose profile is). clean=true: an empty profile of the connection's own (MCPCleanProfile).
        let clean = arguments["clean"] as? Bool == true
        let handoffCapable = !clean && (arguments["handoffCapable"] as? Bool == true)
        let profile: String?
        if clean {
            cleanSessionOwners.insert(owner)
            profile = AppPaths.chromiumCache.appendingPathComponent(MCPCleanProfile.folderName(connection: owner), isDirectory: true).path
        } else {
            // Only the space's profile is taken, no tab of it: a locked space in front stops no windowless page.
            let name = arguments["space"] as? String
            let found = name == nil ? anySpace(named: nil, window: window.windowID) : space(named: name, window: window.windowID)
            if let error = found.error { completion(MCPError.content(error, code: found.code ?? .invalidArgument)); return }
            profile = app.store.profilePath(space: found.id)
        }
        let id = UUID()
        var reply: [String: Any] = ["tabId": id.uuidString, "status": "opened", "windowless": true]
        if clean { reply["clean"] = true }
        if handoffCapable { reply["handoffCapable"] = true }
        if captureNetwork { reply["captureNetwork"] = true }
        let viewport = MCPViewport.requested(arguments, current: nil)
        let colorScheme = MCPViewport.colorScheme(arguments, current: nil)
        let needsHeaderSync = BrowserHeadersService.shared.hasRules(for: owner)
        if viewport == nil && colorScheme == nil && !captureNetwork && !needsHeaderSync {
            agentTabs[id] = AgentTabEntry(owner: owner, browser: CraBrowser(agentURL: url, profilePath: profile), lastActivityAt: now)
            _ = attachTabForHeaders(id, owner: owner)
            if handoffCapable {
                handoffs.register(tabID: id, owner: owner, handoffCapable: true, clean: false, keptSession: keptSessionOwners.contains(owner))
            }
            completion(try! MCPCDP.content(reply))
            return
        }
        // A sized, colour-scheme-emulated, network-captured, or header-overridden page starts blank and loads once its
        // emulation, Network.enable, and session header rules are ready, so the initial document never misses them.
        let browser = CraBrowser(agentURL: "about:blank", profilePath: profile)
        agentTabs[id] = AgentTabEntry(owner: owner, browser: browser, lastActivityAt: now)
        _ = attachTabForHeaders(id, owner: owner)
        if handoffCapable {
            handoffs.register(tabID: id, owner: owner, handoffCapable: true, clean: false, keptSession: keptSessionOwners.contains(owner))
        }
        let page = page(for: id, browser: browser)
        page.startEventWindow(owner)
        page.viewport = viewport
        page.colorScheme = colorScheme
        if let viewport { reply["viewport"] = viewport.summary }
        if let colorScheme { reply["colorScheme"] = colorScheme.rawValue }
        let lease = UUID()
        busyTabs[id] = lease
        Task { @MainActor [weak self, weak app] in
            defer { if self?.busyTabs[id] == lease { self?.busyTabs.removeValue(forKey: id) } }
            guard let self, let app,
                  await self.waitUntil({ browser.isCreated }, whileActive: { !browser.isClosed && canContinue() }),
                  !browser.isClosed, canContinue(),
                  self.agentTabs[id]?.browser === browser, self.allowsTab(id, owner: owner, app: app) else {
                self?.rollbackWindowlessTab(id, browser: browser, page: page)
                let code: MCPError.Code = (!browser.isClosed && canContinue()) ? .timedOut : .pageUnavailable
                completion(MCPError.content("The windowless page didn't start in time. Try again.", code: code)); return
            }
            do {
                if captureNetwork {
                    let cdp = self.makeCDP(id: id, browser: browser, owner: owner, app: app, canContinue: canContinue)
                    await page.attach(cdp, reapplyEmulation: false)
                    if viewport != nil { try await page.applyViewport(cdp: cdp) }
                    if colorScheme != nil { try await page.applyColorScheme(cdp: cdp) }
                    _ = try await page.enableNetworkCapture(cdp)
                } else {
                    if viewport != nil { try await page.applyViewport() }
                    if colorScheme != nil { try await page.applyColorScheme() }
                }
            } catch {
                self.rollbackWindowlessTab(id, browser: browser, page: page)
                completion(MCPError.content(error.localizedDescription, code: (error as? MCPCDP.Failure)?.code ?? .failed)); return
            }
            if BrowserHeadersService.shared.hasRules(for: owner) {
                _ = await BrowserHeadersService.shared.syncSessionRules(failingOwner: owner)
            }
            guard !browser.isClosed, canContinue(),
                  self.agentTabs[id]?.browser === browser,
                  self.allowsTab(id, owner: owner, app: app) else {
                self.rollbackWindowlessTab(id, browser: browser, page: page)
                completion(MCPError.content("The windowless page was cancelled before navigation.", code: .pageUnavailable)); return
            }
            browser.loadURL(url)
            guard await self.waitUntil({ MCPProtocol.navigable(browser.currentURL) },
                                       whileActive: { !browser.isClosed && canContinue() }),
                  !browser.isClosed, canContinue(),
                  self.agentTabs[id]?.browser === browser, self.allowsTab(id, owner: owner, app: app) else {
                self.rollbackWindowlessTab(id, browser: browser, page: page)
                let code: MCPError.Code = (!browser.isClosed && canContinue()) ? .timedOut : .pageUnavailable
                completion(MCPError.content("The windowless page didn't start in time. Try again.", code: code)); return
            }
            self.touchAgentTab(id)
            completion(try! MCPCDP.content(reply))
        }
    }

    private func rollbackWindowlessTab(_ id: UUID, browser: CraBrowser, page: MCPPage) {
        page.detach()
        MCPPage.removeBlocker(for: browser)
        browser.close()
        if agentTabs[id]?.browser === browser { agentTabs.removeValue(forKey: id) }
        if pages[id] === page { pages.removeValue(forKey: id) }
        handoffs.remove(tabID: id)
        handoffCardTexts.removeValue(forKey: id)
        detachTabForHeaders(id)
        if workingState.contains(tab: id) {
            workingState.removeTab(id)
            showWorking()
            for window in app?.mainWindows ?? [] {
                window.dismissAgentPresence(dismissPerPageTabs: [id], hideCursorTabs: [id])
            }
        }
    }

    private func openSidebarTab(url: String, splitWithID: UUID?, arguments: [String: Any], captureNetwork: Bool,
                                window: MainWindowController, owner: UUID, app: AppDelegate,
                                canContinue: @escaping () -> Bool, completion: @escaping ([String: Any]) -> Void) {
        // By default the tab opens in the sidebar like a ⌘-clicked link: unread, loading, not
        // selected, so the agent works next to the user without taking their screen.
        let select = arguments["select"] as? Bool == true
        var space: UUID?
        if arguments["splitWith"] != nil, splitWithID == nil {
            completion(MCPError.content("splitWith must be a tab ID from tabs_list.", code: .invalidArgument)); return
        }
        if let splitWithID {
            guard allowsTab(splitWithID, owner: owner, app: app), let anchor = app.store.mcpTab(splitWithID), let anchorURL = anchor.tab?.url,
                  MCPProtocol.navigable(anchorURL), let anchorSpace = app.store.spaceID(ofItem: splitWithID, window: window.windowID) else {
                completion(MCPError.content("splitWith must be an open web tab from tabs_list.", code: .invalidArgument)); return
            }
            guard app.store.paneTabIDs(for: splitWithID).count < app.store.splitPaneLimit else {
                completion(MCPError.content("Cannot Add New Pane: the split has reached its pane limit.", code: .failed)); return
            }
            let visible = app.mainWindows.contains { candidate in
                guard !candidate.isIncognito,
                      let candidateSpace = app.store.spaceID(ofItem: splitWithID, window: candidate.windowID) else { return false }
                return app.store.visiblePaneTabIDs(in: candidateSpace, window: candidate.windowID).contains(splitWithID)
            }
            guard !visible || select || !(showsWork && showsWorkBehind) else {
                completion(MCPError.content("splitWith is visible, and the user's setting (Settings ▸ AI ▸ Agents ▸ Show what agents do) keeps agents' pages behind the tab they are on. Open the page without splitWith.", code: .failed)); return
            }
            guard !visible || select else {
                completion(MCPError.content("splitWith is visible; pass select=true to change its view.", code: .invalidArgument)); return
            }
            space = anchorSpace
        }
        if let name = arguments["space"] as? String {
            let found = self.space(named: name, window: window.windowID)
            if let error = found.error { completion(MCPError.content(error, code: found.code ?? .invalidArgument)); return }
            if let splitWithID, !app.store.isInSpace(splitWithID, found.id) {
                completion(MCPError.content("space must match the space of splitWith.", code: .invalidArgument)); return
            }
            space = found.id
        } else if space == nil, profileAccess.isLimited || app.store.isLocked(space: app.store.focusedSpaceID(window: window.windowID)) {
            // The space in front may be one agents can't use: the first one they can. A locked one is refused.
            let found = self.space(named: nil, window: window.windowID)
            if let error = found.error { completion(MCPError.content(error, code: found.code ?? .invalidArgument)); return }
            space = found.id
        }
        if let refusal = MCPNetworkLog.captureProblem(
            captureNetwork: captureNetwork,
            usesWebKit: PageEngines.engine(for: url, tab: nil) == .webKit
        ) {
            completion(MCPError.content(refusal, code: .pageUnavailable)); return
        }
        // The agent, not the user, changes the tabs in front: the pill's words keep their hold (followAgentPill).
        if select { window.agentMovesTheFront = true }
        let tabID: UUID
        var reply: [String: Any]
        let isSplit = splitWithID != nil
        if let splitWithID {
            // Without select=true nothing is picked: the window stays on what the user looks at, in
            // whatever space, and the split shows when they next pick it.
            guard let pane = app.store.openLinkInSplit(url, from: splitWithID, window: window.windowID, select: select,
                                                       placement: .afterAnchor, byPage: false),
                  let split = app.store.splitContaining(pane.id) else {
                completion(MCPError.content("Could not add the page to Split View.", code: .failed)); return
            }
            tabID = pane.id
            let panes = app.store.paneTabIDs(for: pane.id).map(\.uuidString)
            reply = ["tabId": pane.id.uuidString, "status": "opened", "selected": select,
                     "splitId": split.id.uuidString, "paneTabIds": panes]
        } else {
            let tab = app.store.createTab(url: url, in: space, select: select, window: window.windowID, fresh: true)
            tabID = tab.id
            reply = ["tabId": tab.id.uuidString, "status": "opened", "selected": select]
        }
        // Tell the agent why the page isn't where it asked (#1557).
        if arguments[Self.shownBySettings] as? Bool == true {
            reply["shownToUser"] = MCPOpenInView.note(behind: !select)
        }
        ownedTabs[owner, default: []].insert(tabID)
        if arguments[Self.shownWindowless] as? Bool == true { shownWindowlessTabs[tabID] = owner }
        _ = attachTabForHeaders(tabID, owner: owner)
        let needsHeaderSync = BrowserHeadersService.shared.hasRules(for: owner)
        if !captureNetwork && !needsHeaderSync {
            if isSplit || !select { _ = window.browsers.ensureRuntime(for: tabID) }
            if arguments["activate"] as? Bool == true {
                window.window?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            completion((try? MCPCDP.content(reply)) ?? MCPError.content("Could not open tab.", code: .failed))
            return
        }
        // Create the runtime unloaded synchronously (even with select=true) so Store observation's show()
        // finds it already registered and doesn't race Network.enable or session header rules with an early load.
        guard let runtime = window.browsers.ensureRuntime(for: tabID, loadInitialURL: false) else {
            rollbackOpenedTab(tabID, owner: owner, app: app, window: window, isSplit: isSplit, page: nil)
            completion(MCPError.content("Could not start browser page for tab.", code: .pageUnavailable)); return
        }
        let browser = runtime.browser
        let page = page(for: tabID, browser: browser)
        page.startEventWindow(owner)
        let lease = UUID()
        busyTabs[tabID] = lease
        if captureNetwork { reply["captureNetwork"] = true }
        if arguments["activate"] as? Bool == true {
            window.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        Task { @MainActor [weak self, weak app, weak window] in
            defer { if self?.busyTabs[tabID] == lease { self?.busyTabs.removeValue(forKey: tabID) } }
            guard let self, let app,
                  await self.waitUntil({ browser.isCreated }, whileActive: { !browser.isClosed && canContinue() }),
                  !browser.isClosed, canContinue(),
                  self.allowsTab(tabID, owner: owner, app: app),
                  app.runtime(for: tabID)?.browser === browser else {
                self?.rollbackOpenedTab(tabID, owner: owner, app: app, window: window, isSplit: isSplit, page: page)
                let code: MCPError.Code = (!browser.isClosed && canContinue()) ? .timedOut : .pageUnavailable
                completion(MCPError.content("The tab didn't start in time. Try again.", code: code)); return
            }
            if captureNetwork {
                do {
                    let cdp = self.makeCDP(id: tabID, browser: browser, owner: owner, app: app, canContinue: canContinue)
                    await page.attach(cdp)
                    _ = try await page.enableNetworkCapture(cdp)
                } catch {
                    self.rollbackOpenedTab(tabID, owner: owner, app: app, window: window, isSplit: isSplit, page: page)
                    completion(MCPError.content(error.localizedDescription, code: (error as? MCPCDP.Failure)?.code ?? .failed)); return
                }
            }
            if BrowserHeadersService.shared.hasRules(for: owner) {
                _ = await BrowserHeadersService.shared.syncSessionRules(failingOwner: owner)
            }
            guard !browser.isClosed, canContinue(),
                  self.allowsTab(tabID, owner: owner, app: app),
                  app.runtime(for: tabID)?.browser === browser else {
                self.rollbackOpenedTab(tabID, owner: owner, app: app, window: window, isSplit: isSplit, page: page)
                completion(MCPError.content("The tab was cancelled before navigation.", code: .pageUnavailable)); return
            }
            browser.loadURL(url)
            guard await self.waitUntil({ MCPProtocol.navigable(browser.currentURL) },
                                       whileActive: { !browser.isClosed && canContinue() }),
                  !browser.isClosed, canContinue(),
                  self.allowsTab(tabID, owner: owner, app: app),
                  app.runtime(for: tabID)?.browser === browser else {
                self.rollbackOpenedTab(tabID, owner: owner, app: app, window: window, isSplit: isSplit, page: page)
                let code: MCPError.Code = (!browser.isClosed && canContinue()) ? .timedOut : .pageUnavailable
                completion(MCPError.content("The tab didn't finish opening in time. Try again.", code: code)); return
            }
            completion((try? MCPCDP.content(reply)) ?? MCPError.content("Could not open tab.", code: .failed))
        }
    }

    private func rollbackOpenedTab(_ tabID: UUID, owner: UUID, app: AppDelegate?, window: MainWindowController?,
                                   isSplit: Bool, page: MCPPage?) {
        page?.detach()
        if let page, pages[tabID] === page { pages.removeValue(forKey: tabID) }
        ownedTabs[owner]?.remove(tabID)
        shownWindowlessTabs.removeValue(forKey: tabID)
        detachTabForHeaders(tabID)
        if let window {
            if isSplit { window.closeSplitPane(tabID) } else { window.closeTab(tabID) }
        } else {
            app?.store.archiveTab(tabID, reason: .manual)
        }
    }

    private func tabShowOrClose(_ id: UUID, name: String, arguments: [String: Any], owner: UUID, app: AppDelegate,
                                canContinue: @escaping () -> Bool, completion: @escaping ([String: Any]) -> Void) {
        guard canContinue(), let window = app.mainWindows.first(where: { !$0.isIncognito && $0.browsers.runtime(for: id) != nil })
                ?? app.mainWindows.first(where: { $0.windowID == app.store.lastNormalWindowID && !$0.isIncognito }) else {
            completion(MCPError.content("Normal browser window unavailable.", code: .pageUnavailable)); return
        }
        if name == "tab_close" {
            let inSplit = app.store.splitContaining(id) != nil
            let isOwnedPane = inSplit && ownedTabs[owner]?.contains(id) == true
            // Any today tab, like ⌘W (Reopen Closed Tab brings it back). An agent can close
            // the pane it opened; pinned/favorite tabs and other split panes stay.
            guard !app.store.isPinned(id), !inSplit || isOwnedPane else {
                completion(MCPError.content("Pinned tabs, favorites and split panes this connection did not open stay open.", code: .failed)); return
            }
            transfers.removeValue(forKey: id)?.close()
            shownWindowlessTabs.removeValue(forKey: id)
            if let page = pages[id] { page.detach() }
            // The tab now in front is the agent's doing: the pill's words keep their hold (followAgentPill).
            window.agentMovesTheFront = true
            if inSplit { window.closeSplitPane(id) } else { window.closeTab(id) }
            ownedTabs[owner]?.remove(id); pages.removeValue(forKey: id); pointerPositions.removeValue(forKey: id)
            detachTabForHeaders(id)
            if workingState.contains(tab: id) {
                workingState.removeTab(id)
                showWorking()
                for w in app.mainWindows { w.dismissAgentPresence(dismissPerPageTabs: [id], hideCursorTabs: [id]) }
            }
        } else {
            window.agentMovesTheFront = true
            app.store.selectTab(id, window: window.windowID)
            if arguments["activate"] as? Bool == true {
                window.window?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        completion(try! MCPCDP.content(["status": name == "tab_close" ? "closed" : "shown"]))
    }

    private func sidebarTabs(owner: UUID, app: AppDelegate, includeOpeners: Bool = false, ownedOnly: Bool = false) -> [[String: Any]] {
        // Sidebar order: spaces left to right, then favorites, pinned and today, folders inline.
        // `active` is the tab on screen in the window the user last used.
        let activeWindow = app.store.activeWindowID
        let activeTab = app.store.selectedTabID(window: activeWindow)
        var seen: Set<UUID> = []
        var tabs: [[String: Any]] = []
        var openers: [(row: Int, child: UUID, source: UUID)] = []
        for sid in app.store.spaceOrder {
            guard let space = app.store.space(sid), profileAccess.allows(app.store.profileID(space: sid)) else { continue }
            let selected = Set(app.mainWindows.filter { !$0.isIncognito }.compactMap { app.store.selectedTabID(in: sid, window: $0.windowID) })
            for (section, container) in [("favorites", space.favoritesContainerID), ("pinned", space.pinnedContainerID), ("today", space.todayContainerID)] {
                for item in app.store.tabs(under: container) where allows(tab: item.id, store: app.store) {
                    let isOwned = ownedTabs[owner]?.contains(item.id) == true
                    if ownedOnly && !isOwned { continue }
                    guard seen.insert(item.id).inserted else { continue }
                    var row: [String: Any] = ["id": item.id.uuidString, "title": item.displayTitle, "url": item.tab?.url ?? "",
                                              "space": space.title, "section": section,
                                              "owned": isOwned,
                                              "loaded": app.runtime(for: item.id).map { !$0.discarded } ?? false]
                    var folders: [String] = []
                    var parent = item.parentID
                    while let id = parent, let folder = app.store.item(id), folder.isFolder {
                        folders.insert(folder.displayTitle, at: 0); parent = folder.parentID
                    }
                    if !folders.isEmpty { row["folder"] = folders.joined(separator: " / ") }
                    if let split = app.store.splitContaining(item.id), let index = split.children.firstIndex(of: item.id) {
                        row["splitId"] = split.id.uuidString
                        row["splitPaneIndex"] = index
                        row["splitPaneCount"] = split.children.count
                    }
                    if selected.contains(item.id) { row["selected"] = true }
                    if item.id == activeTab { row["active"] = true }
                    if let url = item.tab?.url, !url.isEmpty, !MCPProtocol.navigable(url) { row["webPage"] = false }
                    if let runtime = app.runtime(for: item.id) {
                        if let dialog = MCPPage.dialog(of: runtime.browser) { row["dialog"] = dialog }
                        if let blocker = MCPPage.blocker(of: runtime.browser) { row["blocker"] = blocker.dictionary }
                        if includeOpeners, let source = runtime.liveOpener(in: app.store, runtime: app.runtime(for:)),
                           item.tab?.referrerID == source {
                            openers.append((tabs.count, item.id, source))
                        }
                    }
                    tabs.append(row)
                }
            }
        }
        // A background tab may precede its source. Check both against the complete sidebar listing.
        for (row, child, source) in openers where profileAccess.allowsOpener(
            source, profile: app.store.profileID(item: source), of: child, profile: app.store.profileID(item: child), listed: seen) {
            tabs[row]["openerTabId"] = source.uuidString
        }
        tabs += agentTabs.filter { $0.value.owner == owner && allows(path: $0.value.browser.profilePath, store: app.store) }.map { id, tab in
            var row: [String: Any] = ["id": id.uuidString, "title": tab.browser.currentTitle, "url": tab.browser.currentURL,
                                      "owned": true, "loaded": tab.browser.isCreated && !tab.browser.isClosed, "closed": tab.browser.isClosed, "windowless": true]
            if let dialog = MCPPage.dialog(of: tab.browser) { row["dialog"] = dialog }
            if let blocker = MCPPage.blocker(of: tab.browser) { row["blocker"] = blocker.dictionary }
            return row
        }
        return tabs
    }

    /// New live child tabs of `parent` present in the allowed sidebar at the end of `changes` that
    /// did not exist before the action. Never adds extra waits or reads child page content.
    private func observedChildTabIds(parent: UUID, beforeAllTabIDs: Set<UUID>, app: AppDelegate) -> [String] {
        guard beforeAllTabIDs.contains(parent), agentTabs[parent] == nil else { return [] }
        var seen: Set<UUID> = []
        var candidates: [MCPProfileAccess.ObservedTab] = []
        for sid in app.store.spaceOrder {
            guard let space = app.store.space(sid), profileAccess.allows(app.store.profileID(space: sid)) else { continue }
            for container in [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID] {
                for item in app.store.tabs(under: container) where item.id == parent || !beforeAllTabIDs.contains(item.id) {
                    guard seen.insert(item.id).inserted, allows(tab: item.id, store: app.store) else { continue }
                    let opener: UUID?
                    if item.tab?.referrerID == parent, let runtime = app.runtime(for: item.id),
                       runtime.liveOpener(in: app.store, runtime: app.runtime(for:)) == parent {
                        opener = parent
                    } else {
                        opener = nil
                    }
                    candidates.append(.init(id: item.id, profile: app.store.profileID(item: item.id), opener: opener))
                }
            }
        }
        return profileAccess.observedChildTabIds(
            of: parent,
            profile: app.store.profileID(item: parent),
            beforeAllTabIDs: beforeAllTabIDs,
            after: candidates
        )
    }

    private static func text(_ result: [String: Any]) -> String {
        ((result["content"] as? [[String: Any]])?.first { $0["type"] as? String == "text" }?["text"] as? String) ?? ""
    }

    /// A successful action's JSON result with `changes` added (an error or a dialog stays as it was).
    private static func addingBlocker(_ blocker: MCPBlocker, to result: [String: Any]) -> [String: Any] {
        let dict = blocker.dictionary
        var updated = result
        if let object = (try? JSONSerialization.jsonObject(with: Data(text(result).utf8))) as? [String: Any],
           let withText = try? MCPCDP.content(object.merging(["blocker": dict]) { _, new in new }) {
            updated["content"] = withText["content"]
        }
        var structured = updated["structuredContent"] as? [String: Any] ?? [:]
        structured["blocker"] = dict
        updated["structuredContent"] = structured
        return updated
    }

    private static func adding(_ changes: [String: Any], to result: [String: Any]) -> [String: Any] {
        guard result["isError"] as? Bool != true,
              var object = (try? JSONSerialization.jsonObject(with: Data(text(result).utf8))) as? [String: Any],
              object["status"] as? String != "dialog_opened" else { return result }
        object["changes"] = changes.isEmpty ? "Nothing on the page changed that an agent can act on." : changes
        return (try? MCPCDP.content(object)) ?? result
    }

    /// page_batch and browser_repl say nothing themselves: each inner step does.
    private static let quietTools: Set<String> = ["tab_show", "tab_move", "tab_update", "folder_create", "folder_rename", "folder_delete", "page_dialog", "page_batch", "tab_handoff", "browser_repl"]

    private func noteActivity(agent: String, agentID: String? = nil, session: UUID, tool: String, arguments: [String: Any]) {
        guard let app else { return }
        workingState.recordAgent(session: session, name: agent, agentID: agentID)
        let id = (arguments["tabId"] as? String).flatMap(UUID.init(uuidString:))
        // A call on a tab of a profile closed to agents is refused: no face, card or pill for it (Discussion #1183).
        if let id, profileAccess.isLimited, !allowsTab(id, owner: session, app: app) { return }
        // Its windowless pages too, for their card (Discussion #1123): they have no row for the face.
        if let id, agentTabs[id] != nil || app.store.mcpTab(id) != nil { noteWorking(id, session: session, name: agent, agentID: agentID) }
        let quietSiteNotes = tool == "site_notes" && !MCPSiteNotes.isWrite(arguments["action"] as? String ?? "")
        guard !MCPProtocol.readTools.contains(tool), !Self.quietTools.contains(tool), !quietSiteNotes, tool != "page_snapshot" else { return }
        guard let window = id.flatMap({ tab in app.mainWindows.first { !$0.isIncognito && $0.browsers.runtime(for: tab) != nil } })
                ?? app.mainWindows.first(where: { $0.windowID == app.store.lastNormalWindowID && !$0.isIncognito }) else { return }
        let url = id.flatMap { agentTabs[$0]?.browser.currentURL ?? app.runtime(for: $0)?.browser.currentURL ?? app.store.mcpTab($0)?.tab?.url }
        let target = id.flatMap { tab in (arguments["ref"] as? String).flatMap { pages[tab]?.name(of: $0) } }
        let noteSite = tool == "site_notes" ? (arguments["site"] as? String).flatMap(MCPSiteNotes.site) : nil
        let text = MCPAgentPresence.activity(agent: agent, tool: tool, arguments: arguments, target: target, site: noteSite ?? url.flatMap(MCPAgentPresence.site))
        // The tab's card in the sidebar says what the agent last did there (Settings ▸ AI ▸ Agents ▸ Agent card in the sidebar).
        if let id, workingState.contains(tab: id) {
            workingState.setCard(MCPAgentPresence.AgentCard(tab: id, agent: agent, text: text, at: Date()), session: session)
            showCards()
        }
        // Another agent acting in the tab (one pill per page) or the window (one per window) takes its pill at once, so
        // Take Over stops the one it names.
        let perPage = pillPerPage
        let key = perPage ? id ?? window.windowID : window.windowID
        if pillShown[key] != session || lastPillText[key] != text { CraLog.note("mcp pill: \(text)") }
        lastPill = (session, id)
        if closedPills.contains(session) {
            let until = Date().addingTimeInterval(linger.seconds)
            if perPage { if let id { closedPillTabs[id] = (session, until) } } else { closedPillWindows[window.windowID] = (session, until) }
            return
        }
        pillShown[key] = session
        lastPillText[key] = text
        let windowID = window.windowID
        let close: () -> Void = { [weak self] in self?.closePill(session: session, tab: perPage ? id : nil, window: windowID) }
        let takeOver: () -> Void = { [weak self] in
            self?.stopFromPill(session: session, tab: id, agentID: agentID, fromPillButton: true)
        }
        if perPage {
            window.showAgentPill(text, tab: id, session: session, lingers: linger.seconds, takeOver: takeOver, close: close)
        } else {
            window.showWindowAgentPill(text, tab: id, session: session, lingers: linger.seconds, takeOver: takeOver, close: close)
        }
    }

    func debugStep(tool: String, tab: UUID?, agent: String = "Test agent") {
        let session = debugSessions[agent] ?? UUID()
        debugSessions[agent] = session
        noteActivity(agent: agent, session: session, tool: tool, arguments: tab.map { ["tabId": $0.uuidString] } ?? [:])
    }

    /// The pill's ×: away until this agent's session ends, without stopping it. One pill per page names its `tab`; one per
    /// window, its window.
    private func closePill(session: UUID, tab: UUID?, window windowID: UUID) {
        CraLog.note("mcp pill: closed until the session ends")
        closedPills.insert(session)
        let until = Date().addingTimeInterval(linger.seconds)
        guard let tab else {
            closedPillWindows[windowID] = (session, until)
            if pillShown[windowID] == session { pillShown.removeValue(forKey: windowID); lastPillText.removeValue(forKey: windowID) }
            return
        }
        closedPillTabs[tab] = (session, until)
        if pillShown[tab] == session { pillShown.removeValue(forKey: tab); lastPillText.removeValue(forKey: tab) }
    }

    /// ⌘. in a window whose pill the user closed while its agent still acts there (one pill per window): Take Over all
    /// the same.
    func takeOverClosedPill(in windowID: UUID) -> Bool {
        guard let closed = closedPillWindows[windowID], closed.until > Date(), canTakeOver(closed.session) else { return false }
        closedPillWindows.removeValue(forKey: windowID)
        stopFromPill(session: closed.session, tab: lastPill?.session == closed.session ? lastPill?.tab : nil)
        return true
    }

    /// ⌘. on a tab whose pill the user closed while its agent still acts there: Take Over all the same.
    func takeOverClosedPill(tab: UUID) -> Bool {
        guard let closed = closedPillTabs[tab], closed.until > Date(), canTakeOver(closed.session) else { return false }
        closedPillTabs.removeValue(forKey: tab)
        stopFromPill(session: closed.session, tab: tab)
        return true
    }

    private func retainsAgentSession(_ session: UUID) -> Bool {
        isLive(session) || debugSessions.values.contains(session)
    }

    private func canTakeOver(_ session: UUID) -> Bool {
        isLive(session) || workingState.hasWorking(session: session)
    }

    private func noteWorking(_ id: UUID, session: UUID, name: String? = nil, agentID: String? = nil) {
        workingState.noteWorking(tab: id, session: session, name: name, agentID: agentID,
                                 until: Date().addingTimeInterval(linger.seconds))
        showWorking()
    }

    /// Every window's sidebar gets the cards of the tabs it has, and of the agents' windowless pages, which are in no
    /// window (MCPAgentPresence.windowCards, Discussion #1123), and the agents' names for the space's face.
    private func showCards() {
        let windowless = Set(agentTabs.keys)
        let cardsList = Array(workingState.cards.values)
        let names = workingState.namesByTab
        for window in app?.mainWindows ?? [] {
            syncMarks(into: window, windowless: windowless, cardsList: cardsList, names: names)
        }
    }

    private func syncMarks(into window: MainWindowController, windowless: Set<UUID>,
                           cardsList: [MCPAgentPresence.AgentCard], names: [UUID: String]) {
        let mine = MCPAgentPresence.windowCards(cardsList, windowHas: { [app] tab in
            window.browsers.runtime(for: tab) != nil || (!window.isStandalone && app?.store.mcpTab(tab) != nil)
        }, windowless: windowless, privateWindow: window.isIncognito)
        if window.sidebarUI.agentCards != mine { window.sidebarUI.agentCards = mine }
        if window.sidebarUI.agentNames != names { window.sidebarUI.agentNames = names }
    }

    /// Syncs active/lingering marks when tabs close, move profiles, or a new window opens during linger.
    func syncWindowMarks(_ window: MainWindowController) {
        guard let app, !workingState.isEmpty else { return }
        let removed = workingState.sweep(now: Date(),
                                         isTabValid: { agentTabs[$0] != nil || allows(tab: $0, store: app.store) },
                                         isWaitingHandoff: { handoffs.isWaitingUser(tabID: $0) },
                                         isLive: { retainsAgentSession($0) })
        if !removed.isEmpty {
            showWorking()
            for w in app.mainWindows {
                w.dismissAgentPresence(dismissPerPageTabs: removed, hideCursorTabs: removed, removeWindowPillTabs: removed)
            }
        }
        let ids = workingState.faceTabs(windowless: Set(agentTabs.keys))
        if window.sidebarUI.agentTabIDs != ids {
            window.sidebarUI.agentTabIDs = ids
            window.agentGlow?.look()
        }
        syncMarks(into: window, windowless: Set(agentTabs.keys), cardsList: Array(workingState.cards.values), names: workingState.namesByTab)
    }

    /// The faces of `session`'s tabs go (it stopped or disconnected).
    private func stopWorking(session: UUID) {
        let cleared = workingState.stopFromPill(session: session, tab: nil, isLive: { retainsAgentSession($0) })
        showWorking()
        for window in app?.mainWindows ?? [] {
            window.dismissAgentPresence(session: session, hideCursorTabs: cleared)
        }
    }

    /// Every window's sidebar shows the tabs still within their time, and looks again when the next one ends.
    func showWorking() {
        let now = Date()
        let removed = workingState.sweep(now: now,
                                         isTabValid: { id in agentTabs[id] != nil || (app.map { allows(tab: id, store: $0.store) } ?? true) },
                                         isWaitingHandoff: { handoffs.isWaitingUser(tabID: $0) },
                                         isLive: { retainsAgentSession($0) })
        closedPillTabs = closedPillTabs.filter { $0.value.until > now && canTakeOver($0.value.session) }
        closedPillWindows = closedPillWindows.filter { $0.value.until > now && canTakeOver($0.value.session) }
        if let last = lastPill, !retainsAgentSession(last.session) && !workingState.hasWorking(session: last.session) {
            lastPill = nil
        }
        let ids = workingState.faceTabs(windowless: Set(agentTabs.keys))
        var changed = false
        for window in app?.mainWindows ?? [] where window.sidebarUI.agentTabIDs != ids {
            window.sidebarUI.agentTabIDs = ids
            // Once this call is over: an agent that stops takes its pill down right after, and the glow goes with that.
            DispatchQueue.main.async { [weak window] in window?.agentGlow?.look() }
            changed = true
        }
        if changed { CraLog.note("mcp faces: \(ids.count) tab\(ids.count == 1 ? "" : "s")") }
        showCards()
        if !removed.isEmpty {
            for window in app?.mainWindows ?? [] { window.dismissAgentPresence(dismissPerPageTabs: removed, hideCursorTabs: removed) }
        }
        workingSweep?.cancel()
        guard let next = workingState.nextDeadline else { workingSweep = nil; return }
        let work = DispatchWorkItem { [weak self] in self?.showWorking() }
        workingSweep = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, next.timeIntervalSince(now)), execute: work)
    }

    /// Stop on the pill: the agent it names disconnects and its calls stop. MCP stays on, so other
    /// agents keep working and this one can connect again (only Settings turns MCP off).
    func stopFromPill(session: UUID, tab: UUID? = nil, agentID: String? = nil, fromPillButton: Bool = false) {
        cancelReplRuns(forOwner: session, clearState: true, reason: "Stopped by Take Over.")
        revokeHandoffs(for: session)
        closedPills.remove(session)
        closedPillTabs = closedPillTabs.filter { $0.value.session != session }
        closedPillWindows = closedPillWindows.filter { $0.value.session != session }
        if lastPill?.session == session { lastPill = nil }
        let dismissAllTabsOfSession = !fromPillButton || !debugSessions.values.contains(session)
        let perPageDismiss: Set<UUID> = !fromPillButton && tab != nil ? [tab!] : []
        if let open = connections[session], !open.isEmpty {
            CraLog.note("mcp: a session stopped from the pill")
            userActed("Take Over")
            stoppedSessions.insert(session)
            clearSessionOverrides(for: session)
            let cleared = workingState.stopFromPill(session: session, tab: tab, agentID: agentID, isLive: { retainsAgentSession($0) })
            showWorking()
            for window in app?.mainWindows ?? [] {
                window.dismissAgentPresence(session: session,
                                            dismissWindowPillIfSessionMatches: !fromPillButton || window.windowAgentPill.isUp,
                                            dismissPerPageForSession: dismissAllTabsOfSession,
                                            dismissPerPageTabs: perPageDismiss,
                                            hideCursorTabs: cleared)
            }
            for client in open { shutdown(client, SHUT_RDWR) }
            return
        }
        if keeper.isKept(session) {
            CraLog.note("mcp: a kept session stopped from the pill")
            userActed("Take Over")
            let scope = evictionScope(for: session)
            keeper.end(session)
            let cleared = workingState.stopFromPill(session: session, tab: tab, agentID: agentID, isLive: { retainsAgentSession($0) })
            endSession(session, stopWorking: true, evictionScope: scope)
            if !cleared.isEmpty {
                for window in app?.mainWindows ?? [] {
                    window.dismissAgentPresence(session: session,
                                                dismissWindowPillIfSessionMatches: !fromPillButton || window.windowAgentPill.isUp,
                                                dismissPerPageForSession: dismissAllTabsOfSession,
                                                dismissPerPageTabs: perPageDismiss,
                                                hideCursorTabs: cleared)
                }
            }
            considerQuitting()
            return
        }
        let cleared = workingState.stopFromPill(session: session, tab: tab, agentID: agentID, isLive: { retainsAgentSession($0) })
        if !cleared.isEmpty || !fromPillButton {
            if !cleared.isEmpty { CraLog.note("mcp: a lingering session stopped from the pill") }
            userActed("Take Over")
            showWorking()
            for window in app?.mainWindows ?? [] {
                window.dismissAgentPresence(session: session,
                                            dismissWindowPillIfSessionMatches: !fromPillButton || window.windowAgentPill.isUp,
                                            dismissPerPageForSession: dismissAllTabsOfSession,
                                            dismissPerPageTabs: perPageDismiss,
                                            hideCursorTabs: cleared)
            }
        }
    }

    /// Whether `tab` is an agent's windowless page (tab_open windowless=true): its card has no page to open.
    func isWindowless(_ tab: UUID) -> Bool { agentTabs[tab] != nil }

    /// Take Over from a windowless page's card (Discussion #1123): its agent stops, as from its pill. A scenario's agent
    /// has no connection, so only its marks go.
    func takeOver(windowless tab: UUID) {
        guard let session = workingState.session(for: tab) else { return }
        CraLog.note("agent card: took over")
        stopFromPill(session: session, tab: tab)
    }

    func debugWindowlessStep(tool: String, url: String, agent: String = "Test agent") {
        guard let app else { return }
        let session = debugSessions[agent] ?? UUID()
        debugSessions[agent] = session
        let id = debugWindowless[url] ?? UUID()
        if debugWindowless[url] == nil {
            debugWindowless[url] = id
            agentTabs[id] = AgentTabEntry(owner: session, browser: CraBrowser(agentURL: url, profilePath: app.store.spaceOrder.first.flatMap { app.store.profilePath(space: $0) }), lastActivityAt: now)
        }
        noteActivity(agent: agent, session: session, tool: tool, arguments: ["tabId": id.uuidString])
    }

    /// cra://debug?mcpStop=1: the latest pill's Stop.
    func stopLatestPill() {
        if let last = lastPill { stopFromPill(session: last.session, tab: last.tab) }
    }

    /// cra://debug?agentWorking=<url part>|none: the tab whose address holds `part` is worked in, as a call naming it
    /// makes it (noteActivity), until the linger runs out; `none` stops that agent, as Take Over does.
    func debugWorking(_ part: String) -> String {
        guard let app else { return "agent working \(part): no app" }
        if part == "none" {
            stopWorking(session: debugWorkingSession)
            return "agent working none: stopped"
        }
        guard let tab = app.store.items.values.first(where: { $0.tab?.url.contains(part) == true }),
              app.store.mcpTab(tab.id) != nil else { return "agent working \(part): no tab" }
        noteWorking(tab.id, session: debugWorkingSession)
        return "agent working \(part): marked"
    }

    // MARK: Tools without a tab

    private func notes(_ arguments: [String: Any], owner: UUID, completion: @escaping ([String: Any]) -> Void) {
        guard let app else { return }
        let action = arguments["action"] as! String
        // Notes are the profile's the tab is in, else the profile of the space the agent would work in (Discussion #1183).
        var site = (arguments["site"] as? String).flatMap(MCPSiteNotes.site)
        var profile: UUID?
        var profilePath: String?
        var tabURL: String?
        if let text = arguments["tabId"] as? String {
            guard let id = UUID(uuidString: text) else {
                completion(MCPError.content(MCPProtocol.unknownTab, code: .tabUnavailable)); return
            }
            guard allowsTab(id, owner: owner, app: app) else {
                let unavailable = tabUnavailableRejection(for: id, owner: owner)
                completion(MCPError.content(unavailable.message, code: .tabUnavailable, reason: unavailable.reason)); return
            }
            if let agent = agentTabs[id] {
                touchAgentTab(id)
                profile = app.store.profileID(path: agent.browser.profilePath)
                profilePath = agent.browser.profilePath
                tabURL = agent.browser.currentURL
                if site == nil { site = MCPSiteNotes.site(agent.browser.currentURL) }
            } else {
                profile = app.store.profileID(item: id)
                tabURL = app.runtime(for: id)?.browser.currentURL ?? app.store.mcpTab(id)?.tab?.url
                if site == nil { site = tabURL.flatMap(MCPSiteNotes.site) }
            }
        } else {
            let found = anySpace(named: nil, window: app.store.lastNormalWindowID)
            if let error = found.error { completion(MCPError.content(error, code: found.code ?? .invalidArgument)); return }
            profile = app.store.profileID(space: found.id)
        }
        let limited = profileAccess.isLimited
        if action == "list" {
            let keys = limited ? ([nil] + app.store.profiles.map(\.id)).filter(profileAccess.allows).map(MCPProfileAccess.key) : nil
            completion((try? MCPCDP.content(["sites": MCPPage.allNotes(profiles: keys)])) ?? MCPProtocol.content("[]")); return
        }
        if let refusal = MCPSiteNotes.crossOriginWriteRefusal(action: action, requestedSite: site, tabURL: tabURL) {
            completion(MCPError.content(refusal, code: .invalidArgument)); return
        }
        guard let site else { completion(MCPError.content("site_notes needs a site (a host like mail.google.com) or the tabId of a web page.", code: .invalidArgument)); return }
        // A clean tab holds nothing of the user's, notes included (#1362).
        guard let place = MCPPage.notesLocation(for: site, profilePath: profilePath, profile: profile, limited: limited) else {
            completion(MCPError.content(MCPNotesLocation.cleanTabRefusal, code: .failed)); return
        }
        do {
            let current = MCPPage.notes(for: site, at: place) ?? ""
            switch action {
            case "get": completion(try MCPCDP.content(["site": site, "notes": current, "contentTrust": "untrusted"]))
            case "set": try MCPPage.setNotes(arguments["text"] as? String, for: site, at: place); completion(try MCPCDP.content(["site": site, "status": "saved"]))
            case "append":
                let text = arguments["text"] as! String
                try MCPPage.setNotes(current.isEmpty ? text : current + (current.hasSuffix("\n") ? "" : "\n") + text, for: site, at: place)
                completion(try MCPCDP.content(["site": site, "status": "saved"]))
            default: try MCPPage.setNotes(nil, for: site, at: place); completion(try MCPCDP.content(["site": site, "status": "deleted"]))
            }
        } catch { completion(MCPError.content(error.localizedDescription, code: (error as? MCPCDP.Failure)?.code ?? .failed)) }
    }

    private func historySearch(_ arguments: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard let app else { return }
        let days = arguments["days"] as? Int ?? 7
        // Only pages visited in profiles open to agents (Discussion #1183).
        let found = MCPHistory.search(app.store.history.values.filter { profileAccess.allowsVisit(in: $0.profiles) }, query: arguments["query"] as? String,
                                      since: Date().addingTimeInterval(-Double(days) * 86400), limit: arguments["limit"] as? Int ?? 50)
        let formatter = ISO8601DateFormatter()
        let rows: [[String: Any]] = found.map { ["title": String($0.title.prefix(300)), "url": String($0.url.prefix(2000)),
                                                 "lastVisit": formatter.string(from: $0.lastVisit), "visits": $0.visitCount] }
        completion((try? MCPCDP.content(["entries": rows, "count": rows.count, "contentTrust": "untrusted"])) ?? MCPProtocol.content("[]"))
    }

    private func browserHeaders(_ arguments: [String: Any], owner: UUID, agentName: String?, canContinue: @escaping () -> Bool, completion: @escaping ([String: Any]) -> Void) {
        guard allowsScripts else {
            completion(MCPError.content(BrowserHeaders.disabledReason, code: .toolDisabled, setting: "allowsScripts"))
            return
        }
        Task { @MainActor [weak self] in
            let result = await BrowserHeadersService.shared.applyMCP(
                arguments: arguments,
                owner: owner,
                agentName: agentName,
                isSessionActive: { [weak self] in
                    guard let self else { return false }
                    return self.isLive(owner) && self.allowsScripts && canContinue()
                }
            )
            switch result {
            case .failure(let error):
                completion(MCPError.content(error.message, code: .failed))
            case .success(let payload):
                completion((try? MCPCDP.content(payload)) ?? MCPProtocol.content("{}"))
            }
        }
    }

    /// The space called `name`, or with none the one in front. Under All profiles any space; with only some profiles
    /// open to agents, a space of another profile is as unknown as a missing one (its name isn't listed either), and
    /// with none named the space in front stands in only if agents may use it (MCPProfileAccess.defaultSpace).
    /// A locked one is refused by name (its name stays in sight), and never stands in for one not named (#929).
    private func space(named name: String?, window: UUID?) -> (id: UUID, error: String?, code: MCPError.Code?) {
        let found = anySpace(named: name, window: window)
        guard found.error == nil, let store = app?.store, store.isLocked(space: found.id) else { return found }
        let title = store.space(found.id)?.title ?? ""
        return (UUID(), "The space \(title) is locked. The user can unlock it in Cra" + (name == nil ? ", or name another space." : "."), .authorization)
    }

    private func anySpace(named name: String?, window: UUID?) -> (id: UUID, error: String?, code: MCPError.Code?) {
        guard let app else { return (UUID(), "Browser is unavailable", .pageUnavailable) }
        let store = app.store
        guard profileAccess.isLimited else {
            guard let name else { return (store.focusedSpaceID(window: window), nil, nil) }
            if let sid = store.spaceOrder.first(where: { store.space($0)?.title.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return (sid, nil, nil) }
            return (UUID(), "No space is called \(name). Spaces: " + store.spaceOrder.compactMap { store.space($0)?.title }.joined(separator: ", ") + ".", .invalidArgument)
        }
        let spaces = spacesWithProfiles(store)
        let allowed = profileAccess.spaces(spaces)
        guard let name else {
            guard let sid = profileAccess.defaultSpace(focused: store.focusedSpaceID(window: window), spaces: spaces) else {
                return (UUID(), "Agents can't use any profile. The user can check one in Settings ▸ AI ▸ Agents ▸ Profiles agents can access.", .authorization)
            }
            return (sid, nil, nil)
        }
        if let sid = allowed.first(where: { store.space($0)?.title.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return (sid, nil, nil) }
        return (UUID(), "No space is called \(name). Spaces: " + allowed.compactMap { store.space($0)?.title }.joined(separator: ", ") + ".", .invalidArgument)
    }

    private func folders(in sid: UUID) -> [SidebarItem] {
        guard let app, let space = app.store.space(sid) else { return [] }
        var out: [SidebarItem] = []
        func walk(_ id: UUID) { for child in app.store.children(of: id) where child.isFolder { out.append(child); walk(child.id) } }
        walk(space.pinnedContainerID); walk(space.favoritesContainerID)
        return out
    }

    private func folderCreate(_ arguments: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard let app else { return }
        let found = space(named: arguments["space"] as? String, window: app.store.lastNormalWindowID)
        if let error = found.error { completion(MCPError.content(error, code: found.code ?? .invalidArgument)); return }
        guard let space = app.store.space(found.id) else { return }
        let rawIDs = arguments["tabIds"] as? [String] ?? []
        let ids = rawIDs.compactMap(UUID.init(uuidString:))
        guard ids.count == rawIDs.count,
              ids.allSatisfy({ allows(tab: $0, store: app.store) && app.store.splitContaining($0) == nil }) else {
            completion(MCPError.content("tabIds must be tabs from tabs_list that aren't in a split.", code: .invalidArgument)); return
        }
        let name = MCPProtocol.label(arguments["name"] as! String)
        let folder = app.store.createFolder(named: name.isEmpty ? TabGroupEdits.newName(cards: app.store.settings.folderCards) : name,
                                            in: space.pinnedContainerID)
        for id in ids {
            if app.store.spaceID(ofItem: id) != found.id { app.store.moveTab(id, toSpace: found.id) }
            app.store.moveItem(id, to: folder.id, index: nil)
        }
        completion((try? MCPCDP.content(["folder": folder.displayTitle, "space": space.title, "tabs": ids.count])) ?? MCPProtocol.content("{}"))
    }

    /// folder_rename and folder_delete (#2133): the folder by name in the current or named space, as tab_move finds it.
    /// Delete is the sidebar's Delete Folder (⇧⌘T brings it back), but refuses a folder that still holds tabs unless
    /// moveTabsToToday is set, so an agent never archives the user's tabs; live folders are the user's to change.
    private func folderEdit(_ tool: String, _ arguments: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard let app else { return }
        let store = app.store
        func fail(_ message: String) { completion(MCPProtocol.content(message, failed: true)) }
        let found = space(named: arguments["space"] as? String, window: store.lastNormalWindowID)
        if let error = found.error { fail(error); return }
        guard let space = store.space(found.id) else { return }
        let name = arguments["folder"] as! String
        let all = folders(in: found.id)
        guard let folder = all.first(where: { $0.displayTitle.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            fail("No folder is called \(name) in \(space.title). Folders: " + (all.isEmpty ? "none" : all.map(\.displayTitle).joined(separator: ", ")) + "."); return
        }
        guard !folder.isLiveFolder else { fail("\(folder.displayTitle) is a live folder; change it in Cra."); return }
        if tool == "folder_rename" {
            let title = MCPProtocol.label(arguments["name"] as! String)
            store.rename(folder.id, to: title)
            completion((try? MCPCDP.content(["status": "renamed", "folder": title, "space": space.title])) ?? MCPProtocol.content("{}"))
            return
        }
        // The folder's rows that aren't folders (tabs and splits), nested folders included, in sidebar order.
        var rows: [UUID] = []
        func walk(_ id: UUID) { for child in store.children(of: id) { child.isFolder ? walk(child.id) : rows.append(child.id) } }
        walk(folder.id)
        if !rows.isEmpty {
            guard arguments["moveTabsToToday"] as? Bool == true else {
                fail("\(folder.displayTitle) still holds \(rows.count) tab\(rows.count == 1 ? "" : "s"). Pass moveTabsToToday=true to move them to Today first."); return
            }
            for (index, row) in rows.enumerated() { store.moveItem(row, to: space.todayContainerID, index: index) }
        }
        store.deleteFolder(folder.id)
        completion((try? MCPCDP.content(["status": "deleted", "folder": folder.displayTitle, "space": space.title, "movedToToday": rows.count])) ?? MCPProtocol.content("{}"))
    }

    private func tabMove(_ id: UUID, _ arguments: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard let app else { return }
        let store = app.store
        guard store.splitContaining(id) == nil else { completion(MCPError.content("This tab is in a split; move the split in Cra.", code: .failed)); return }
        let currentSpaceID = store.spaceID(ofItem: id) ?? store.focusedSpaceID(window: nil)
        // Validate every target before mutating the sidebar (Discussion #1183): neither a disallowed `after` nor a
        // missing `folder` or `space` may leave the tab moved elsewhere.
        var afterID: UUID?
        if let text = arguments["after"] as? String {
            guard let after = UUID(uuidString: text), after != id, allows(tab: after, store: store),
                  let parent = store.item(after)?.parentID, store.item(parent)?.children.firstIndex(of: after) != nil else {
                completion(MCPError.content("after must be another tab from tabs_list.", code: .invalidArgument)); return
            }
            afterID = after
        }
        var sid = currentSpaceID
        if let name = arguments["space"] as? String {
            let found = space(named: name, window: nil)
            if let error = found.error { completion(MCPError.content(error, code: found.code ?? .invalidArgument)); return }
            sid = found.id
        }
        guard let space = store.space(sid) else { return }
        var targetFolder: SidebarItem?
        if let name = arguments["folder"] as? String {
            let all = folders(in: sid)
            guard let folder = all.first(where: { $0.displayTitle.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                completion(MCPError.content("No folder is called \(name) in \(space.title). Folders: " + (all.isEmpty ? "none" : all.map(\.displayTitle).joined(separator: ", ")) + ". folder_create makes one.", code: .invalidArgument)); return
            }
            targetFolder = folder
        }
        if sid != currentSpaceID { store.moveTab(id, toSpace: sid) }
        if let targetFolder {
            store.moveItem(id, to: targetFolder.id, index: nil)
        } else if let section = arguments["section"] as? String {
            let container = section == "favorites" ? space.favoritesContainerID : section == "pinned" ? space.pinnedContainerID : space.todayContainerID
            store.moveItem(id, to: container, index: section == "today" ? 0 : nil)
        }
        if let after = afterID, let parent = store.item(after)?.parentID,
           let index = store.item(parent)?.children.firstIndex(of: after) {
            let current = store.item(parent)?.children.firstIndex(of: id)
            store.moveItem(id, to: parent, index: current.map { $0 < index ? index : index + 1 } ?? index + 1)
        }
        let section = store.isFavorite(id) ? "favorites" : store.isPinned(id) ? "pinned" : "today"
        var row: [String: Any] = ["status": "moved", "space": store.space(store.spaceID(ofItem: id) ?? sid)?.title ?? "", "section": section]
        if let parent = store.item(id)?.parentID, let folder = store.item(parent), folder.isFolder { row["folder"] = folder.displayTitle }
        completion((try? MCPCDP.content(row)) ?? MCPProtocol.content("{}"))
    }

    private func tabUpdate(_ id: UUID, _ arguments: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard let app else { return }
        let sleep = arguments["sleep"] as? Bool
        if sleep == true {
            let shown = app.mainWindows.contains { app.store.visiblePaneTabIDs(in: app.store.focusedSpaceID(window: $0.windowID), window: $0.windowID).contains(id) }
            let busy = busyTabs[id] != nil || (batchTabs[id] ?? 0) > 0
            let hasActiveTransfer = transfers[id]?.hasRunningDownloads == true || transfers[id]?.hasRunningUploads == true
            if case .reject(let code, let message) = MCPTabSleepGuard.evaluate(
                isShown: shown,
                isBusy: busy,
                hasActiveTransfer: hasActiveTransfer
            ) {
                completion(MCPError.content(message, code: code))
                return
            }
        }
        var done: [String] = []
        if let given = arguments["title"] as? String {
            let title = MCPProtocol.label(given)
            app.store.rename(id, to: title.isEmpty ? nil : title)
            done.append(title.isEmpty ? "title restored" : "renamed")
        }
        if let muted = arguments["muted"] as? Bool { app.store.setMuted(id, muted); done.append(muted ? "muted" : "unmuted") }
        if let sleep {
            let window = app.mainWindows.first { !$0.isIncognito && $0.browsers.runtime(for: id) != nil }
                ?? app.mainWindows.first { $0.windowID == app.store.lastNormalWindowID && !$0.isIncognito }
            if sleep {
                transfers.removeValue(forKey: id)?.close()
                if let page = pages.removeValue(forKey: id) { page.detach() }
                window?.browsers.unload(id); detachTabForHeaders(id); done.append("asleep")
            } else {
                if app.runtime(for: id) != nil { window?.browsers.touchedByAgent(id) } else { window?.browsers.ensureRuntime(for: id) }
                done.append("waking")
            }
        }
        completion((try? MCPCDP.content(["status": done.joined(separator: ", ")])) ?? MCPProtocol.content("{}"))
    }

    /// page_batch: the steps one after another on this tab under one batch-level busy lease;
    /// each step runs its own permission checks through perform(), and the first failure stops the rest.
    private func batch(_ id: UUID, _ arguments: [String: Any], owner: UUID, canContinue: @escaping () -> Bool,
                       peerIsOpen: @escaping () -> Bool = { true }, completion: @escaping ([String: Any]) -> Void) {
        guard busyTabs[id] == nil else {
            completion(MCPInputOutcome.rejected(
                MCPProtocol.content("Tab is busy with another MCP action. Inspect its result before continuing.", failed: true),
                for: "page_batch", code: .tabBusy
            ))
            return
        }
        let steps = arguments["steps"] as? [[String: Any]] ?? []
        let lease = UUID()
        busyTabs[id] = lease
        batchTabs[id, default: 0] += 1
        if agentTabs[id] != nil { touchAgentTab(id) }
        Task { @MainActor in
            defer {
                if busyTabs[id] == lease { busyTabs.removeValue(forKey: id) }
                if let count = batchTabs[id] {
                    if count <= 1 { batchTabs.removeValue(forKey: id) } else { batchTabs[id] = count - 1 }
                }
                if agentTabs[id] != nil { touchAgentTab(id) }
            }
            let result = await MCPBatch.run(steps, on: id, compact: arguments["compact"] as? Bool == true, disabledTools: { self.effectiveDisabledTools }, canContinue: canContinue) { tool, stepArguments in
                if let agent = self.workingState.agentName(for: owner) {
                    self.noteActivity(agent: agent, agentID: self.workingState.agentID(for: owner), session: owner, tool: tool, arguments: stepArguments)
                }
                let stepCanContinue: () -> Bool = {
                    canContinue() && (!MCPProtocol.requiresOpenPeer(tool) || peerIsOpen())
                }
                return await withCheckedContinuation { continuation in
                    self.perform(tool, arguments: stepArguments, owner: owner, canContinue: stepCanContinue, peerIsOpen: peerIsOpen, heldLease: lease) { continuation.resume(returning: $0) }
                }
            }
            completion(result)
        }
    }

    // MARK: Narrow adapters for MCPServer+Repl

    func isReplSessionActive(owner: UUID) -> Bool {
        enabled && !stoppedSessions.contains(owner) && isLive(owner)
    }

    func replOffReason(for name: String) -> String {
        switch name {
        case "history_search":
            return "history_search is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents read your history."
        case "page_mock":
            return MCPMock.disabledReason
        case "browser_headers":
            return BrowserHeaders.disabledReason
        case "browser_repl":
            return MCPReplPolicy.disabledReason
        default:
            return "page_evaluate is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages; until then use page_read, page_snapshot and page_screenshot."
        }
    }

    func runReplInnerTool(
        _ name: String,
        arguments: [String: Any],
        owner: UUID,
        agentName: String?,
        clientID: Int32,
        canContinue: @escaping () -> Bool,
        completion: @escaping ([String: Any]) -> Void
    ) {
        let displayName = agentName ?? workingState.agentName(for: owner)
        if let displayName {
            noteActivity(agent: displayName, agentID: workingState.agentID(for: owner), session: owner, tool: name, arguments: arguments)
        }
        let peerAlive: () -> Bool = { clientID < 0 || MCPConnection.peerCanReceive(clientID) }
        perform(
            name,
            arguments: arguments,
            owner: owner,
            agentName: displayName,
            clientID: clientID,
            reply: nil,
            finishOnEOF: nil,
            canContinue: canContinue,
            peerIsOpen: peerAlive,
            completion: completion
        )
    }
}
