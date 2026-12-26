import AppKit
import Observation

/// Keeps live folders current on Dia's schedule (its LiveFolderRefreshTrigger: periodicRefresh,
/// windowFocus, manualRefresh, configChanged, externalTrigger): every two minutes while a Cra window
/// is active, when a window takes focus, when the user asks, and when a folder's plugin asks after a
/// page moved (GitHub: a pull request created or reviewed in a tab). The requests and their reading
/// are the plugins' (resources/live-folder-plugins, docs/live-folder-plugins.md); tabs, timing and
/// what a failure leaves in place are Cra's. See docs/live-folders.md, "Dia's refresh timing".
@MainActor
@Observable
final class LiveFolderManager {
    @ObservationIgnored private weak var store: SidebarStore?

    /// Folders with a refresh in flight; their refresh button spins.
    private(set) var refreshing: Set<UUID> = []

    /// Groups (repositories, projects) in each folder's last results plus the hidden ones: the folder
    /// menu's list (Arc: "This list is generated based on your currently active pull requests.").
    private(set) var repositories: [UUID: [String]] = [:]

    /// Why each folder's last plugin call failed, also written to cra.log (and so to Export Diagnostics).
    private(set) var diagnostics: [UUID: String] = [:]

    /// Folders whose filters, profile or server changed while a refresh was out: they refresh again
    /// once it's back (its answer is for the old settings and is dropped).
    @ObservationIgnored private var pendingRefresh: Set<UUID> = []

    @ObservationIgnored private var timer: ScheduledWork?

    /// In the background, where `timer` rests: the one wake-up for the next gone item to leave its folder (#697).
    @ObservationIgnored private var expiry: (at: Date, work: ScheduledWork)?

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    @ObservationIgnored var isAppActive: @MainActor () -> Bool = { NSApp?.isActive ?? false }

    /// The last address each tab reported, to tell what a page came from.
    @ObservationIgnored private var lastURL: [UUID: String] = [:]

    /// A page on a folder's service loaded while it waits for a sign-in: refresh once pages have settled.
    @ObservationIgnored private var signInChecks: [UUID: DispatchWorkItem] = [:]

    @ObservationIgnored private var checksCaches: [String: PullRequestChecksCache] = [:]

    private struct RefreshKey: Hashable {
        var pluginID: String
        var profile: String?
        var settings: [String: String]
        var filters: [String]
        var state: [String: String]
        var groups: [String]
    }

    @MainActor
    private final class RefreshState {
        var waiters: [UUID: SidebarStore.LiveRequestContext]
        var abortedByStaleWaiters = false

        init(id: UUID, context: SidebarStore.LiveRequestContext) {
            waiters = [id: context]
        }
    }

    /// Deduplicates concurrent refreshes for folders sharing the same plugin, profile, settings, filters and state.
    @ObservationIgnored private var inFlightRefreshes: [RefreshKey: (state: RefreshState, task: Task<LiveFolderPluginSnapshot, Error>)] = [:]

    /// Consecutive unchanged retry count per folder for exponential backoff on persistent SSO/error retries.
    @ObservationIgnored private var consecutiveRetries: [UUID: Int] = [:]
}

extension LiveFolderManager {
    static let shared = LiveFolderManager()

    static let checksChanged = Notification.Name("LiveFolderChecksChanged")

    func pullRequestItem(for tab: UUID) -> LiveFolderPluginItem? {
        guard let store, let url = store.item(tab)?.tab?.liveItemURL,
              PullRequestPreview.identity(for: url) != nil,
              let folder = store.liveFolder(containing: tab) else { return nil }
        return folder.liveFolder?.plugin?.snapshot?.items.first { $0.url == url }
    }

    func checks(for item: LiveFolderPluginItem, tab: UUID) -> PullRequestChecks? {
        let profile = store?.profilePath(item: tab) ?? ""
        return checksCaches[profile]?.checks(for: .init(item))
    }

    func reservesChecksSlot(for item: LiveFolderPluginItem, tab: UUID) -> Bool {
        let profile = store?.profilePath(item: tab) ?? ""
        return checksCaches[profile]?.reservesSlot(for: .init(item)) ?? true
    }

    /// Best effort, entirely separate from refresh: no folder state or error is written.
    func fetchChecks(for item: LiveFolderPluginItem, tab: UUID) {
        guard let store, let folder = store.liveFolder(containing: tab), let configuration = folder.liveFolder?.plugin,
              let context = store.liveRequestContext(folder.id),
              LiveFolderPluginStore.shared.isEnabled(configuration.id),
              let entry = LiveFolderPluginStore.shared.entries[configuration.id] else { return }
        let profile = store.profilePath(item: tab)
        let scope = profile ?? ""
        let key = PullRequestChecksCache.Key(item)
        if checksCaches[scope] == nil { checksCaches[scope] = PullRequestChecksCache() }
        guard checksCaches[scope]!.begin(key) else { return }
        Task {
            var checks: PullRequestChecks?
            do {
                struct Input: Encodable {
                    var url: String
                    var revision: String?
                    var settings: [String: String]
                    var state: [String: String]
                }
                struct Output: Decodable { var checks: PullRequestChecks? }
                let input = Input(url: item.url, revision: item.revision, settings: configuration.settings, state: configuration.state)
                let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "checks", input: JSONEncoder().encode(input),
                    origins: LiveFolderPluginStore.shared.origins(configuration, entry.package), profile: profile,
                    isCurrent: { store.liveRequestContext(folder.id) == context })
                checks = try JSONDecoder().decode(Output.self, from: data).checks
            } catch { checks = nil }
            checksCaches[scope]?.finish(key, checks: checks)
            CraLog.note("pull request checks: \(checks == nil ? "empty" : "loaded")")
            NotificationCenter.default.post(name: Self.checksChanged, object: nil)
        }
    }

    /// Dia's github-live-folder-min-refresh-interval-seconds (120 in its flag cache, 27 Oct 2026).
    nonisolated static let refreshInterval: TimeInterval = 120

    /// Dia's github-live-folder-post-merge/-post-review-retention-seconds (120 each): an item
    /// that left the results stays this long before its tab goes.
    nonisolated static let retention: TimeInterval = 120

    /// Arc's requestedTooSoon: clicks on refresh closer together than this do nothing.
    static let minimumInterval: TimeInterval = 10

    /// A folder that failed or waits for a sign-in tries again this often (a Mac waking up has no
    /// network for a moment; an SSO session renews as soon as a GitHub page is opened).
    nonisolated static let retryInterval: TimeInterval = 30

    func start(store: SidebarStore) {
        self.store = store
        store.liveFolderChanged = { [weak self] id in
            self?.repositories[id] = nil
            self?.refresh(id, force: true)
        }
        store.onChange.append { [weak self] in self?.updateTimer() }
        observers.forEach(NotificationCenter.default.removeObserver)
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.updateTimer(active: true)
                    self.store?.expireLiveItems(olderThan: Self.retention)
                    self.refreshStale()
                }
            },
            nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateTimer(active: false) }
            },
            // Dia's windowFocus trigger. App activation makes a window key too.
            nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshStale() }
            },
        ]
        updateTimer()
        Task {
            await LiveFolderPluginStore.shared.reload()
            await migrateFolders()
            refreshStale()
        }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        timer?.cancel()
        timer = nil
        expiry?.work.cancel()
        expiry = nil
    }

    func updateTimer(active: Bool? = nil) {
        let active = active ?? isAppActive()
        let shouldRun = active && store?.liveFolders.isEmpty == false
        updateExpiry(active: active)
        if shouldRun {
            guard timer == nil, let store else { return }
            timer = store.clock.every(15) { [weak self] in
                guard let self, self.isAppActive() else { return }
                self.store?.expireLiveItems(olderThan: Self.retention)
                self.refreshStale()
            }
        } else {
            timer?.cancel()
            timer = nil
        }
    }

    private func updateExpiry(active: Bool) {
        guard !active, let store, let goneAt = store.firstGoneLiveItem else {
            expiry?.work.cancel()
            expiry = nil
            return
        }
        let due = max(goneAt.addingTimeInterval(Self.retention), store.clock.now.addingTimeInterval(15))
        if let expiry, expiry.at.isAtOrBefore(due) { return }
        expiry?.work.cancel()
        expiry = (due, store.clock.after(due.timeIntervalSince(store.clock.now)) { [weak self] in
            guard let self else { return }
            self.expiry = nil
            self.store?.expireLiveItems(olderThan: Self.retention)
            self.updateTimer()
        })
    }

    /// Dia waits for an active window (LiveDataRefreshSkipReason.waitingForActiveWindow): nothing
    /// is fetched while Cra is in the background.
    func refreshStale(olderThan age: TimeInterval = refreshInterval) {
        guard isAppActive(), LiveFolderPluginStore.shared.loaded, let store else { return }
        for folder in store.liveFolders {
            guard let live = folder.liveFolder else { continue }
            let defaultInterval = live.plugin.flatMap { LiveFolderPluginStore.shared.entries[$0.id]?.presentation.defaultRefreshInterval } ?? age
            let retries = consecutiveRetries[folder.id] ?? 0
            let backedOffRetry = min(Self.retryInterval * pow(2.0, Double(min(retries, 4))), 300)
            if live.isRefreshDue(now: store.clock.now, defaultInterval: defaultInterval, retryInterval: backedOffRetry) {
                refresh(folder.id)
            }
        }
    }

    /// The service asked for a sign-in, or the plugin's last answer holds some items back until one
    /// (GitHub: SSO for an organization, unless its switch is off).
    nonisolated static func needsSignIn(_ live: LiveFolderData) -> Bool { live.waitsForSignIn }

    private struct Migration: Decodable {
        var settings: [String: String]
        var filters: [String]
        var state: [String: String]
    }

    /// GitHub and GitLab folders saved before plugins become the bundled plugin's folders: the
    /// plugin turns the old filter bits and instance into its settings, and the tabs already in the
    /// folder seed its snapshot so nothing reloads or moves. Only bundled plugins may claim them.
    func migrateFolders() async {
        guard let store else { return }
        let registry = LiveFolderPluginStore.shared
        for folder in store.liveFolders {
            guard let live = folder.liveFolder, live.plugin == nil,
                  let entry = registry.entries.values.first(where: { $0.package.manifest.legacySource == live.source.rawValue &&
                      $0.package.directory.path.hasPrefix(Bundle.main.resourceURL!.path + "/") }) else { continue }
            do {
                let result = try await registry.invoke(entry.package, method: "migrate", input: JSONEncoder().encode(live), origins: [], profile: nil)
                let migrated = try JSONDecoder().decode(Migration.self, from: result)
                var configuration = try Self.configuration(entry: entry, settings: migrated.settings, filters: migrated.filters, state: migrated.state)
                configuration.snapshot = LiveFolderPluginSnapshot(items: store.tabs(under: folder.id).compactMap { item in
                    guard let tab = item.tab, let url = tab.liveItemURL else { return nil }
                    return LiveFolderPluginItem(id: url, url: url, title: item.displayTitle, subtitle: tab.liveSubtitle,
                                                group: live.repository(for: url), createdAt: item.createdAt)
                })
                try await updateSignIn(&configuration, entry: entry)
                guard store.item(folder.id)?.liveFolder == live else { continue }
                store.updateLiveFolder(folder.id) { $0.plugin = configuration }
            } catch { note(error, folder: folder.id) }
        }
    }

    /// A new folder's configuration: the plugin's own origins, plus the address its setup asked for.
    static func configuration(entry: LiveFolderPluginStore.Entry, settings: [String: String], filters: [String],
                              state: [String: String] = [:]) throws -> LiveFolderPluginConfiguration {
        var origins = entry.package.manifest.sessionOrigins
        if let key = entry.package.manifest.sessionSetting {
            guard let value = settings[key], var url = URLComponents(string: value), url.user == nil, url.password == nil else {
                throw LiveFolderPluginError.invalidManifest("Missing session address")
            }
            url.path = ""; url.query = nil; url.fragment = nil
            guard let origin = url.string else { throw LiveFolderPluginError.invalidManifest("Invalid session address") }
            _ = try LiveFolderSessionOrigin(origin)
            origins.append(origin)
        }
        return LiveFolderPluginConfiguration(id: entry.package.manifest.id, settings: settings, filters: filters,
                                             state: state, sessionOrigins: origins)
    }

    /// The plugin's sign-in action and the folder's instance-specific text, for its current settings and state.
    func updateSignIn(_ configuration: inout LiveFolderPluginConfiguration, entry: LiveFolderPluginStore.Entry) async throws {
        struct SignIn: Decodable {
            var title: String; var url: String; var warning: String
            var emptyText: String?; var failureText: String?; var failureURL: String?
            var instanceLabel: String?; var detailLabel: String?
        }
        let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "signIn", input: JSONEncoder().encode(configuration), origins: [], profile: nil)
        let result = try JSONDecoder().decode(SignIn.self, from: data)
        try LiveFolderPluginItem(id: result.title, url: result.url, title: result.title).validate()
        if let url = result.failureURL { try LiveFolderPluginItem(id: "failure", url: url, title: "failure").validate() }
        configuration.signIn = .init(title: result.title, url: result.url)
        configuration.signInWarning = result.warning
        configuration.emptyText = result.emptyText
        configuration.failureText = result.failureText
        configuration.failureURL = result.failureURL
        configuration.instanceLabel = result.instanceLabel
        configuration.detailLabel = result.detailLabel
    }

    /// `force` skips the gap between refreshes: the folder's filters just changed.
    func refresh(_ id: UUID, force: Bool = false) {
        if store?.item(id)?.liveFolder?.plugin == nil, LiveFolderPluginStore.shared.loaded {
            Task {
                await migrateFolders()
                if store?.item(id)?.liveFolder?.plugin != nil { refresh(id, force: force) }
            }
            return
        }
        guard let store, let live = store.item(id)?.liveFolder, let configuration = live.plugin,
              LiveFolderPluginStore.shared.isEnabled(configuration.id),
              let entry = LiveFolderPluginStore.shared.entries[configuration.id], let context = store.liveRequestContext(id) else { return }
        if refreshing.contains(id) { if force { pendingRefresh.insert(id) }; return }
        if !force, let last = live.lastFetch, store.clock.now.timeIntervalSince(last) < Self.minimumInterval, live.lastError == nil { return }
        if force { consecutiveRetries[id] = 0 }
        refreshing.insert(id)
        let profile = store.profilePath(item: id)
        let groups = store.liveRepositories(id)
        let key = RefreshKey(pluginID: configuration.id, profile: profile, settings: configuration.settings,
                             filters: configuration.filters, state: configuration.state, groups: groups)
        Task {
            defer {
                refreshing.remove(id)
                if pendingRefresh.remove(id) != nil { refresh(id, force: true) }
            }
            do {
                if configuration.readsSignIn(force: force) {
                    var metadata = configuration
                    try await updateSignIn(&metadata, entry: entry)
                    guard acceptsResponse(id, context: context) else { return }
                    store.updateLiveFolder(id) { current in
                        current.plugin?.signIn = metadata.signIn
                        current.plugin?.signInWarning = metadata.signInWarning
                        current.plugin?.emptyText = metadata.emptyText
                        current.plugin?.failureText = metadata.failureText
                        current.plugin?.failureURL = metadata.failureURL
                        current.plugin?.instanceLabel = metadata.instanceLabel
                        current.plugin?.detailLabel = metadata.detailLabel
                    }
                }
                let refreshState: RefreshState
                let snapshotTask: Task<LiveFolderPluginSnapshot, Error>
                if !force, let existing = inFlightRefreshes[key], !existing.state.abortedByStaleWaiters {
                    existing.state.waiters[id] = context
                    refreshState = existing.state
                    snapshotTask = existing.task
                } else {
                    let created = RefreshState(id: id, context: context)
                    let task = Task<LiveFolderPluginSnapshot, Error> { [weak manager = self] in
                        defer {
                            if let manager, manager.inFlightRefreshes[key]?.state === created {
                                manager.inFlightRefreshes[key] = nil
                            }
                        }
                        var input = try JSONSerialization.jsonObject(with: JSONEncoder().encode(configuration)) as! [String: Any]
                        input["groups"] = groups
                        let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "refresh",
                            input: JSONSerialization.data(withJSONObject: input),
                            origins: LiveFolderPluginStore.shared.origins(configuration, entry.package), profile: profile,
                            isCurrent: { [weak manager] in
                                guard let manager else {
                                    created.abortedByStaleWaiters = true
                                    return false
                                }
                                let current = created.waiters.contains { waiterID, waiterContext in
                                    manager.waiterIsCurrent(waiterID, context: waiterContext)
                                }
                                if !current {
                                    created.abortedByStaleWaiters = true
                                    if manager.inFlightRefreshes[key]?.state === created {
                                        manager.inFlightRefreshes[key] = nil
                                    }
                                }
                                return current
                            })
                        let decoder = JSONDecoder()
                        decoder.dateDecodingStrategy = .secondsSince1970
                        let decoded = try decoder.decode(LiveFolderPluginSnapshot.self, from: data)
                        try decoded.validate()
                        return decoded
                    }
                    inFlightRefreshes[key] = (created, task)
                    refreshState = created
                    snapshotTask = task
                }
                let snapshot: LiveFolderPluginSnapshot
                do {
                    snapshot = try await snapshotTask.value
                } catch {
                    if refreshState.abortedByStaleWaiters {
                        handleAbortedRefresh(id, context: context)
                        return
                    }
                    throw error
                }
                if refreshState.abortedByStaleWaiters {
                    handleAbortedRefresh(id, context: context)
                    return
                }
                guard acceptsResponse(id, context: context) else { return }
                repositories[id] = store.liveRepositories(id, fetched: snapshot.items.compactMap(\.group))
                diagnostics[id] = nil
                store.applyPluginResults(snapshot, to: id, context: context)
                if store.item(id)?.liveFolder?.waitsForSignIn == true {
                    consecutiveRetries[id, default: 0] += 1
                } else {
                    consecutiveRetries[id] = 0
                }
                if let state = snapshot.state, state != configuration.state {
                    var updated = configuration
                    updated.state = state
                    if let updatedContext = store.liveRequestContext(id) {
                        try? await updateSignIn(&updated, entry: entry)
                        if store.liveRequestContext(id) == updatedContext {
                            store.updateLiveFolder(id) {
                                $0.plugin?.signIn = updated.signIn
                                $0.plugin?.signInWarning = updated.signInWarning
                                $0.plugin?.emptyText = updated.emptyText
                                $0.plugin?.failureText = updated.failureText
                                $0.plugin?.failureURL = updated.failureURL
                                $0.plugin?.instanceLabel = updated.instanceLabel
                                $0.plugin?.detailLabel = updated.detailLabel
                            }
                        }
                    }
                }
                if let title = snapshot.folderTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty, entry.presentation.namedByDefault(store.item(id)?.title) {
                    store.rename(id, to: title)
                }
            } catch {
                guard acceptsResponse(id, context: context) else { return }
                consecutiveRetries[id, default: 0] += 1
                note(error, folder: id)
                let code = error.localizedDescription.replacingOccurrences(of: "Error: ", with: "")
                store.applyLiveFailure(LiveFolderError(rawValue: code) ?? .unexpectedPage, to: id, context: context)
                if case LiveFolderPluginError.pluginFailed(_, let state) = error, !state.isEmpty, state != configuration.state {
                    var updated = configuration
                    updated.state = state
                    do {
                        try await updateSignIn(&updated, entry: entry)
                        guard store.liveRequestContext(id) == context else { return }
                        store.updateLiveFolder(id) { $0.plugin?.state = state; $0.plugin?.signIn = updated.signIn }
                    } catch { note(error, folder: id) }
                }
            }
        }
    }

    private func note(_ error: Error, folder: UUID) {
        let message = error.localizedDescription
        diagnostics[folder] = message
        CraLog.note("live folder \(folder.uuidString.prefix(8)): \(message)")
    }

    private func waiterIsCurrent(_ id: UUID, context: SidebarStore.LiveRequestContext) -> Bool {
        guard let current = store?.liveRequestContext(id), current == context else { return false }
        if let plugin = current.plugin,
           !LiveFolderPluginStore.shared.isEnabled(plugin.id) || LiveFolderPluginStore.shared.entries[plugin.id] == nil {
            return false
        }
        return true
    }

    private func handleAbortedRefresh(_ id: UUID, context: SidebarStore.LiveRequestContext) {
        if waiterIsCurrent(id, context: context) {
            pendingRefresh.insert(id)
        } else {
            _ = acceptsResponse(id, context: context)
        }
    }

    private func acceptsResponse(_ id: UUID, context: SidebarStore.LiveRequestContext) -> Bool {
        guard let current = store?.liveRequestContext(id) else { return false }
        if let plugin = current.plugin, !LiveFolderPluginStore.shared.isEnabled(plugin.id) || LiveFolderPluginStore.shared.entries[plugin.id] == nil { return false }
        guard current == context else { pendingRefresh.insert(id); return false }
        return true
    }

    /// A page in a tab moved (BrowserManager). A folder's plugin hears about pages on its own session
    /// origins only, in the folder's profile: any other address would start a helper process per folder
    /// for nothing. GitHub's plugin refreshes after a pull request is created (compare page → pull page)
    /// or reviewed (#pullrequestreview- anchor), like Dia's edit/review creation triggers, and learns an
    /// enterprise's SSO from where a tab lands.
    func pageChanged(tab: UUID, to url: String) {
        let previous = lastURL[tab]
        lastURL[tab] = url
        if lastURL.count > 500 { lastURL = [tab: url] }
        guard previous != url, let store, !store.liveFolders.isEmpty else { return }
        let page = URL(string: url), before = previous.flatMap { URL(string: $0) }
        struct Change: Decodable { var state: [String: String]; var refreshAfter: [Double]; var checkSignIn: Bool }
        struct PageChangeKey: Hashable {
            var pluginID: String
            var settings: [String: String]
            var state: [String: String]
        }
        var grouped: [PageChangeKey: (entry: LiveFolderPluginStore.Entry, config: LiveFolderPluginConfiguration, targets: [(UUID, SidebarStore.LiveRequestContext)])] = [:]
        for folder in store.liveFolders {
            guard let live = folder.liveFolder, let configuration = live.plugin,
                  let entry = LiveFolderPluginStore.shared.entries[configuration.id],
                  let origins = try? LiveFolderPluginStore.shared.origins(configuration, entry.package),
                  origins.contains(where: { page.map($0.permits) == true || before.map($0.permits) == true }),
                  let context = store.liveRequestContext(folder.id),
                  store.profilePath(item: tab) == store.profilePath(item: folder.id) else { continue }
            let key = PageChangeKey(pluginID: configuration.id, settings: configuration.settings, state: configuration.state)
            if grouped[key] == nil {
                grouped[key] = (entry, configuration, [(folder.id, context)])
            } else {
                grouped[key]?.targets.append((folder.id, context))
            }
        }
        for group in grouped.values {
            let entry = group.entry
            var configuration = group.config
            let targets = group.targets
            Task {
                do {
                    let input: [String: Any] = ["url": url, "previousURL": previous ?? "", "state": configuration.state, "settings": configuration.settings]
                    let data = try await LiveFolderPluginStore.shared.invoke(entry.package, method: "pageChanged",
                        input: JSONSerialization.data(withJSONObject: input), origins: [], profile: nil)
                    let change = try JSONDecoder().decode(Change.self, from: data)
                    if configuration.state != change.state {
                        configuration.state = change.state
                        try await updateSignIn(&configuration, entry: entry)
                        for (id, context) in targets where store.liveRequestContext(id) == context {
                            store.updateLiveFolder(id) { $0.plugin?.state = configuration.state; $0.plugin?.signIn = configuration.signIn }
                        }
                    }
                    let delays = change.refreshAfter.filter { $0.isFinite && $0 >= 0 && $0 <= 300 }.prefix(5)
                    for (id, context) in targets where store.liveRequestContext(id) == context {
                        for delay in delays {
                            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.refresh(id, force: true) }
                        }
                        if change.checkSignIn { checkSignIn(id) }
                    }
                } catch {
                    for (id, _) in targets { note(error, folder: id) }
                }
            }
        }
    }

    /// Signing in ends on the service's own pages, and so does an SSO session that renews by itself
    /// (an identity provider that signs in without asking, like JYSK's ADFS): a folder waiting for a
    /// sign-in tries again a moment after those pages stop loading, instead of waiting for the next retry.
    private func checkSignIn(_ id: UUID) {
        guard let live = store?.item(id)?.liveFolder, Self.needsSignIn(live) else { return }
        signInChecks[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let store = self.store else { return }
            self.signInChecks[id] = nil
            guard let live = store.item(id)?.liveFolder, Self.needsSignIn(live),
                  store.clock.now.timeIntervalSince(live.lastFetch ?? .distantPast) >= Self.minimumInterval else { return }
            self.refresh(id, force: true)
        }
        signInChecks[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }
}
