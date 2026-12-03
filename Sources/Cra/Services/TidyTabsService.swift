import AppKit
import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Tidy Tabs on the Mac's own Apple Intelligence model (FoundationModels, macOS 26): free, and
/// nothing leaves the Mac. Arc sent the same "id: title" list to its server (Arc Max). Without
/// Apple Intelligence (an older macOS, a Mac that can't run it, or it is off) the Tidy button
/// doesn't show at all. What the answer does to the sidebar is TidyTabs (CraCore) and the store.
@MainActor @Observable
final class TidyTabsService {
    static let shared: TidyTabsService = {
        let service = TidyTabsService()
        service.activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak service] _ in
            MainActor.assumeIsolated { service?.refresh() }
        }
        return service
    }()

    /// Where the selected Max backend stands on this Mac, as Settings explains it (CraCore decides).
    typealias Status = MaxModelStatus

    /// Read again when Cra comes to the front and while Settings shows it, so turning Apple
    /// Intelligence on in System Settings shows the button without a relaunch.
    private(set) var status: Status = .appleIntelligence(.needsNewerMacOS) {
        didSet {
            if status != .available {
                NotificationCenter.default.post(name: AskOnPage.unavailableNotification, object: self)
            }
        }
    }
    @ObservationIgnored private var activeBackendIdentity: (MaxModelProvider, MaxLocalEndpointConfig) = (.appleIntelligence, MaxLocalEndpointConfig())
    @ObservationIgnored private var activeAPIKey = ""
    var modelAvailable: Bool { status == .available }
    /// Re-read where it matters (a download's rename, an Ask request and its answer), even before the
    /// cached status refreshes.
    var currentModelAvailable: Bool { Self.currentStatus() == .available }
    @ObservationIgnored var downloadsUnavailable: () -> Void = {}
    @ObservationIgnored var previewsUnavailable: () -> Void = {}
    @ObservationIgnored var titlesUnavailable: () -> Void = {}

    typealias Generate = @MainActor (TidyTabs.Request) async throws -> TidyTabsModel.Answer
    private struct Key: Hashable { let store: ObjectIdentifier; let space: UUID }
    private struct Run {
        let token = UUID()
        weak var store: SidebarStore?
        let today: UUID
        let started: Date
        var task: Task<Void, Never>?
        var delay: ScheduledWork?
    }
    /// A failure keeps the request it sent: Arc hides Tidy after any run, even one that grouped nothing.
    private enum Outcome { case success(TidyTabsModel.Answer), failure(TidyTabs.Request) }
    @ObservationIgnored private let generate: Generate
    @ObservationIgnored private let availability: (@MainActor () -> Bool)?
    @ObservationIgnored private var runs: [Key: Run] = [:]
    @ObservationIgnored private var activation: NSObjectProtocol?

    init(generate: Generate? = nil, modelAvailable: (@MainActor () -> Bool)? = nil) {
        self.generate = generate ?? Self.ask
        self.availability = modelAvailable
        refresh()
    }

    deinit {
        if let activation { NotificationCenter.default.removeObserver(activation) }
        let pending = Array(runs)
        pending.forEach { $0.value.task?.cancel() }
        Task { @MainActor in
            for (key, run) in pending {
                run.delay?.cancel()
                run.store?.setTidying(key.space, false)
            }
        }
    }

    func applySettings(_ settings: AppSettings, apiKey: String? = nil) {
        if let apiKey { activeAPIKey = apiKey }
        let nextIdentity = (settings.maxProvider, settings.maxLocalEndpoint)
        let backendChanged = nextIdentity != activeBackendIdentity
        activeBackendIdentity = nextIdentity
        MaxLocalEndpointRegistry.shared.configure(provider: settings.maxProvider, endpoint: settings.maxLocalEndpoint, apiKey: activeAPIKey)
        if backendChanged {
            invalidateActiveWork()
        }
        refresh()
    }

    func applyAPIKey(_ apiKey: String) {
        activeAPIKey = apiKey
        let registry = MaxLocalEndpointRegistry.shared
        registry.configure(provider: registry.provider, endpoint: registry.config, apiKey: apiKey)
        refresh()
    }

    private func invalidateActiveWork() {
        cancelAll(); downloadsUnavailable(); previewsUnavailable(); titlesUnavailable()
        NotificationCenter.default.post(name: AskOnPage.unavailableNotification, object: self)
    }

    func refresh() {
        let now = Self.currentStatus()
        // Invalidate synchronously even if the unavailable status was already cached.
        if now != .available { cancelAll(); downloadsUnavailable(); previewsUnavailable(); titlesUnavailable() }
        if now != status { status = now }
        else if now != .available {
            // A repeated unavailable refresh must invalidate work even when the UI cache did not change.
            NotificationCenter.default.post(name: AskOnPage.unavailableNotification, object: self)
        }
    }

    func cancelAll(store: SidebarStore? = nil) {
        let owner = store.map(ObjectIdentifier.init)
        let keys = runs.keys.filter { owner == nil || $0.store == owner }
        for key in keys { if let token = runs[key]?.token { finish(key, token: token) } }
    }

    func cancel(_ sid: UUID, store: SidebarStore) {
        let key = Key(store: ObjectIdentifier(store), space: sid)
        if let token = runs[key]?.token { finish(key, token: token) }
    }

    private var eligibleModel: Bool { availability?() ?? currentModelAvailable }

    private static func currentStatus() -> Status {
        let registry = MaxLocalEndpointRegistry.shared
        return MaxModelStatus(provider: registry.provider, appleStatus: currentAppleStatus(), endpointConfig: registry.config)
    }

    private static func currentAppleStatus() -> AppleIntelligenceStatus {
        // A test copy can stand in a fixed model (CRA_TIDY_FAKE_MODEL=1) where Apple Intelligence is off,
        // or show Settings as a Mac without it would (=off, =preparing, =ineligible for Intel, =not-offered for
        // Apple silicon whose Apple Intelligence keeps the model from apps, as in China on macOS 27.3).
        switch ProcessInfo.processInfo.environment["CRA_TIDY_FAKE_MODEL"] {
        case "1": return .available
        case "off": return .off
        case "preparing": return .preparing
        case "ineligible": return AppleIntelligenceStatus(reason: .deviceNotEligible, hardware: .intel)
        case "not-offered": return AppleIntelligenceStatus(reason: .deviceNotEligible, hardware: .appleSilicon)
        default: break
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let reason: AppleIntelligenceStatus.Reason?
            switch SystemLanguageModel.default.availability {
            case .available: reason = nil
            case .unavailable(.appleIntelligenceNotEnabled): reason = .appleIntelligenceNotEnabled
            case .unavailable(.modelNotReady): reason = .modelNotReady
            case .unavailable(.deviceNotEligible): reason = .deviceNotEligible
            case .unavailable: reason = .other
            }
            return AppleIntelligenceStatus(reason: reason, hardware: hardware)
        }
        #endif
        return .needsNewerMacOS
    }

    /// Apple silicon, the Intel copy under Rosetta, or an Intel Mac: FoundationModels says only that
    /// the device isn't eligible, which on Apple silicon means Apple doesn't offer apps the model (#538).
    private static let hardware: AppleIntelligenceStatus.Hardware = {
        func flag(_ name: String) -> Bool {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.size
            return sysctlbyname(name, &value, &size, nil, 0) == 0 && value == 1
        }
        #if arch(arm64)
        return .appleSilicon
        #else
        return flag("sysctl.proc_translated") ? .rosetta : .intel
        #endif
    }()

    /// System Settings ▸ Apple Intelligence & Siri (the Siri-Settings extension's pane).
    static let systemSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!

    func openSystemSettings() {
        NSWorkspace.shared.open(Self.systemSettingsURL)
    }

    /// Whether the divider may show Tidy for this space now.
    func offers(_ sid: UUID, store: SidebarStore) -> Bool {
        modelAvailable && store.settings.tidyTabs && store.canTidy(sid)
    }

    /// The retained provider task completes after its outcome has scheduled/applied the minimum
    /// animation. The service also owns any remaining delay; settings and lifecycle cancellation
    /// invalidate both without waiting for an uncooperative provider.
    @discardableResult
    func tidy(_ sid: UUID, store: SidebarStore) -> Task<Void, Never>? {
        let key = Key(store: ObjectIdentifier(store), space: sid)
        if let old = runs[key], old.store !== store { finish(key, token: old.token) }
        guard store.settings.tidyTabs, eligibleModel, store.canTidy(sid),
              runs[key] == nil, !store.tidyingSpaces.contains(sid), let space = store.space(sid) else { return nil }
        let loose = store.tidyCandidates(sid).prefix(TidyTabs.maximumTabs)
        let tabs = loose.map { item in
            TidyTabs.Tab(id: item.id, title: item.displayTitle, host: item.tab.flatMap { URL(string: $0.url)?.host() } ?? "")
        }
        let groups = store.tabGroups(in: sid).map { TidyTabs.ExistingGroup(id: $0.id, name: $0.title ?? "") }
        guard let request = TidyTabs.request(tabs: tabs, existingGroups: groups,
                                             maximumBytes: TidyTabsModel.promptByteLimit) else { return nil }
        let run = Run(store: store, today: space.todayContainerID, started: store.clock.now)
        runs[key] = run
        store.setTidying(sid, true)
        let generate = self.generate, token = run.token
        let task = Task { @MainActor [weak self] in
            await withTaskCancellationHandler {
                do {
                    try Task.checkCancellation()
                    let answer = try await generate(request)
                    try Task.checkCancellation()
                    self?.generated(.success(answer), key: key, token: token)
                } catch is CancellationError {
                    self?.finish(key, token: token)
                } catch {
                    CraLog.note(error is TidyTabsModel.Failure ? "Tidy Tabs: model unavailable or context limit" : "Tidy Tabs: generation failed")
                    if Task.isCancelled { self?.finish(key, token: token) }
                    else { self?.generated(.failure(request), key: key, token: token) }
                }
            } onCancel: { [weak self] in
                Task { @MainActor [weak self] in self?.finish(key, token: token) }
            }
        }
        runs[key]?.task = task
        return task
    }

    private func generated(_ outcome: Outcome, key: Key, token: UUID) {
        guard let run = runs[key], run.token == token else { return }
        runs[key]?.task = nil
        guard let store = run.store, eligible(key, run: run, store: store) else { finish(key, token: token); return }
        let rest = TidyTabs.minimumRun - store.clock.now.timeIntervalSince(run.started)
        if rest > 0 {
            runs[key]?.delay = store.clock.after(rest) { [weak self] in self?.apply(outcome, key: key, token: token) }
        } else { apply(outcome, key: key, token: token) }
    }

    private func eligible(_ key: Key, run: Run, store: SidebarStore) -> Bool {
        store.settings.tidyTabs && eligibleModel && !store.isIncognito(space: key.space)
            && store.space(key.space)?.todayContainerID == run.today && store.item(run.today) != nil
    }

    private func apply(_ outcome: Outcome, key: Key, token: UUID) {
        guard let run = runs[key], run.token == token else { return }
        guard let store = run.store, eligible(key, run: run, store: store) else { finish(key, token: token); return }
        switch outcome {
        case .success(let answer):
            // The adapter may have reduced this request: consume its actual fitted mapping only.
            let plan = answer.request.plan(answer.proposals)
            store.applyTidy(plan, tabIDs: answer.request.tabIDs, in: key.space)
            // What the run did: proposals are one per tab since the per-tab answer, so their count said nothing (#594).
            let names = TidyTabs.distinctNames(answer.proposals)
            CraLog.note("Tidy Tabs: completed \(answer.request.tabs.count) tabs, \(names) proposed groups, "
                + "\(plan.newGroups.count) new, \(plan.joins.values.reduce(0) { $0 + $1.count }) joined")
        case .failure(let request):
            store.markTidied(key.space, tabIDs: request.tabIDs)
        }
        finish(key, token: token)
    }

    private func finish(_ key: Key, token: UUID) {
        guard let run = runs[key], run.token == token else { return }
        runs[key] = nil
        run.store?.setTidying(key.space, false)
        run.delay?.cancel()
        run.task?.cancel()
    }

    private static func ask(_ request: TidyTabs.Request) async throws -> TidyTabsModel.Answer {
        if fakeModel { return try await fakeAnswer(request) }
        return try await TidyTabsModel.group(request)
    }

    // MARK: Test model

    static let fakeModel = ProcessInfo.processInfo.environment["CRA_TIDY_FAKE_MODEL"] == "1"

    /// Groups tabs by site, named after it, after a model-like pause: enough to drive the UI in a
    /// test copy on a Mac without Apple Intelligence.
    private static func fakeAnswer(_ request: TidyTabs.Request) async throws -> TidyTabsModel.Answer {
        try await Task.sleep(for: .seconds(1.6))
        var bySite: [String: [Int]] = [:]
        var order: [String] = []
        for (id, tab) in request.tabs.enumerated() {
            let site = tab.host.isEmpty ? "Tabs" : tab.host
            if bySite[site] == nil { order.append(site) }
            bySite[site, default: []].append(id)
        }
        return TidyTabsModel.Answer(request: request, proposals: order.map {
            TidyTabs.Proposal(name: $0.replacingOccurrences(of: "www.", with: ""), tabs: bySite[$0] ?? [])
        })
    }
}
