import CraCore
import CraCEF
import Foundation
import Observation

/// Runtime-only, agent-tab scoped HTTP header overrides controlled by MCP (`browser_headers`).
/// Rules live purely in memory via Chromium DNR session rules (`condition.tabIds`), never touch disk,
/// and clear automatically when the session ends, on Take Over, on user Abort, or when Cra quits.
@MainActor
@Observable
final class BrowserHeadersService {
    static let shared = BrowserHeadersService()
    static let didChangeNotification = Notification.Name("CraBrowserHeadersDidChange")

    private(set) var store = BrowserHeaders.Store()
    private(set) var conflicts: [BrowserHeaders.Conflict] = []
    private(set) var bannerDismissed = false
    private(set) var lastPublishError: String?

    @ObservationIgnored private var pendingConflictsByOwner: [UUID: [BrowserHeaders.Conflict]] = [:]
    @ObservationIgnored private var pendingConflictKeysByOwner: [UUID: Set<String>] = [:]
    @ObservationIgnored private var pendingConflictExtensionsByOwner: [UUID: Set<String>] = [:]
    @ObservationIgnored private var pendingAbortOwners: Set<UUID> = []
    @ObservationIgnored private var pendingErrorByOwner: [UUID: String] = [:]
    @ObservationIgnored private var serialBusy = false
    @ObservationIgnored private var serialWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var globalMutationEpoch: UInt64 = 0
    @ObservationIgnored private var hasPushedRules = false
    @ObservationIgnored private var ownerMutationEpoch: [UUID: UInt64] = [:]
    @ObservationIgnored var onRulesChanged: ((Bool) -> Void)?
    @ObservationIgnored var attachedBrowsersProvider: ((UUID) -> [CraBrowser])?

    private init() {
        ChromiumFilterLists.setOnHeaderBridgeClientConnected {
            Task { @MainActor in
                let service = BrowserHeadersService.shared
                guard service.hasActiveRules else { return }
                _ = await service.syncSessionRules()
            }
        }
    }
}

extension BrowserHeadersService {
    var hasActiveRules: Bool { !store.isEmpty }

    var bannerSummary: BrowserHeaders.BannerSummary? {
        store.bannerSummary(conflicts: conflicts)
    }

    func hasRules(for owner: UUID) -> Bool {
        store.hasRules(for: owner)
    }

    func hasRules(forAny owners: Set<UUID>) -> Bool {
        store.hasRules(forAny: owners)
    }

    /// Stops the in-memory header IPC socket and clears in-memory state when Cra quits.
    /// Session rules are dropped automatically by Chromium on restart, so nothing is written to disk.
    func clearOnQuit() {
        globalMutationEpoch &+= 1
        hasPushedRules = false
        store.clearAll()
        conflicts.removeAll()
        bannerDismissed = false
        pendingConflictsByOwner.removeAll()
        pendingConflictKeysByOwner.removeAll()
        pendingConflictExtensionsByOwner.removeAll()
        pendingAbortOwners.removeAll()
        pendingErrorByOwner.removeAll()
        ChromiumFilterLists.setOnHeaderBridgeClientConnected(nil)
        ChromiumFilterLists.stopHeaderBridge()
    }

    func dismissBanner() {
        guard hasActiveRules else { return }
        bannerDismissed = true
        notifyChanged()
    }

    func expandBanner() {
        guard hasActiveRules else { return }
        bannerDismissed = false
        notifyChanged()
    }

    /// User-triggered Abort from the browser banner: drops all rules and notifies affected sessions on their next turn.
    func abortFromBanner() {
        globalMutationEpoch &+= 1
        let activeOwners = Set(store.rules.compactMap(\.ownerID))
        let wasEmpty = store.isEmpty
        store.clearAll()
        conflicts.removeAll()
        bannerDismissed = false
        pendingConflictsByOwner.removeAll()
        pendingConflictKeysByOwner.removeAll()
        pendingConflictExtensionsByOwner.removeAll()
        pendingErrorByOwner.removeAll()
        pendingAbortOwners.formUnion(activeOwners)
        notifyChanged()
        if !wasEmpty {
            onRulesChanged?(false)
        }
        Task { @MainActor in
            _ = await self.syncSessionRules()
        }
    }

    /// Clears rules belonging to a single MCP session (disconnect, Take Over, or session close).
    func clearRules(for owner: UUID) {
        ownerMutationEpoch[owner, default: 0] &+= 1
        let hadOwnerRules = hasRules(for: owner)
        let removed = store.clearOwner(owner)
        conflicts.removeAll { $0.ownerID == owner }
        pendingConflictsByOwner.removeValue(forKey: owner)
        pendingConflictKeysByOwner.removeValue(forKey: owner)
        pendingConflictExtensionsByOwner.removeValue(forKey: owner)
        pendingAbortOwners.remove(owner)
        pendingErrorByOwner.removeValue(forKey: owner)
        if store.isEmpty {
            bannerDismissed = false
        }
        guard removed > 0 else { return }
        notifyChanged()
        if hadOwnerRules != hasRules(for: owner) {
            onRulesChanged?(hasActiveRules)
        }
        Task { @MainActor in
            _ = await self.syncSessionRules()
        }
    }

    func clearAll() {
        globalMutationEpoch &+= 1
        let wasEmpty = store.isEmpty
        store.clearAll()
        conflicts.removeAll()
        bannerDismissed = false
        pendingConflictsByOwner.removeAll()
        pendingConflictKeysByOwner.removeAll()
        pendingConflictExtensionsByOwner.removeAll()
        pendingAbortOwners.removeAll()
        pendingErrorByOwner.removeAll()
        notifyChanged()
        if !wasEmpty {
            onRulesChanged?(false)
        }
        Task { @MainActor in
            _ = await self.syncSessionRules()
        }
    }

    func visibleHeaders(forURL url: String, owners: Set<UUID>) -> BrowserHeaders.VisibleHeaders {
        store.visibleHeaders(forURL: url, owners: owners)
    }

    private func runSerialized<T>(_ work: @MainActor () async -> T) async -> T {
        if serialBusy {
            await withCheckedContinuation { cont in
                serialWaiters.append(cont)
            }
        }
        serialBusy = true
        defer {
            if !serialWaiters.isEmpty {
                let next = serialWaiters.removeFirst()
                next.resume()
            } else {
                serialBusy = false
            }
        }
        return await work()
    }

    /// Re-resolves Chromium tab IDs for all active rule owners and syncs per-profile session rules.
    /// Called when an agent opens, attaches, wakes, closes, or hands off a tab, or when profile access changes.
    @discardableResult
    func syncSessionRules(failingOwner: UUID? = nil) async -> ChromiumFilterLists.HeaderApplyOutcome {
        await runSerialized {
            await syncSessionRulesLocked(failingOwner: failingOwner)
        }
    }

    private func syncSessionRulesLocked(failingOwner: UUID?) async -> ChromiumFilterLists.HeaderApplyOutcome {
        guard ChromiumFilterLists.available else { return .applied }
        if store.isEmpty {
            return await pushCompiled(byClient: [:], keepActive: false)
        }
        var targets = await resolveTabTargets(for: store)
        var compiled = compileByClient(store: store, byClient: targets.byClient)
        var outcome = await pushCompiled(byClient: compiled.byClient, keepActive: compiled.totalRules > 0)

        guard case .failed(let initialDetail) = outcome, let failingOwner, store.hasRules(for: failingOwner) else {
            return outcome
        }

        // Targeted rollback: drop only the offending rule(s) of `failingOwner` so valid rules stay active.
        var removedRuleIDs: [String] = []
        var lastDetail = initialDetail
        let maxAttempts = max(1, store.rules(for: failingOwner).count)
        for _ in 0..<maxAttempts {
            let victimRuleID = findFailingRuleID(
                detail: lastDetail,
                mappingByClient: compiled.mappingByClient,
                failingOwner: failingOwner
            ) ?? store.rules(for: failingOwner).last?.id
            guard let victimRuleID, store.removeRule(id: victimRuleID, ownerID: failingOwner) else { break }
            removedRuleIDs.append(victimRuleID)
            conflicts.removeAll { $0.ownerID == failingOwner && $0.ruleID == victimRuleID }
            if store.isEmpty { bannerDismissed = false }

            targets = await resolveTabTargets(for: store)
            compiled = compileByClient(store: store, byClient: targets.byClient)
            let retryOutcome = await pushCompiled(byClient: compiled.byClient, keepActive: compiled.totalRules > 0)
            if case .failed(let nextDetail) = retryOutcome {
                lastDetail = nextDetail
                continue
            }
            break
        }

        if !removedRuleIDs.isEmpty {
            let label = removedRuleIDs.map { "\"\($0)\"" }.joined(separator: ", ")
            let message = initialDetail.map { "[browser_headers notice] Chromium rejected header rule \(label) (\($0)); rolled back." }
                ?? "[browser_headers notice] Chromium rejected header rule \(label); rolled back."
            pendingErrorByOwner[failingOwner] = message
            notifyChanged()
            onRulesChanged?(hasActiveRules)
        }
        return outcome
    }

    private func findFailingRuleID(
        detail: String?,
        mappingByClient: [Int: [BrowserHeaders.CompiledDNRRule]],
        failingOwner: UUID
    ) -> String? {
        guard let failingID = BrowserHeaders.failingDNRRuleID(from: detail) else { return nil }
        for entries in mappingByClient.values {
            if let match = entries.first(where: { $0.dnrRule.id == failingID && $0.ownerID == failingOwner }) {
                return match.ruleID
            }
        }
        return nil
    }

    func applyMCP(
        arguments: [String: Any],
        owner: UUID,
        agentName: String?,
        isSessionActive: @escaping @MainActor () -> Bool = { true }
    ) async -> Result<[String: Any], BrowserHeaders.Failure> {
        let action = arguments["action"] as? String ?? ""
        if action == "list" {
            return .success(store.listPayload(for: owner, conflicts: conflicts))
        }
        return await runSerialized {
            await applyMCPLocked(arguments: arguments, owner: owner, agentName: agentName, isSessionActive: isSessionActive)
        }
    }

    private func applyMCPLocked(
        arguments: [String: Any],
        owner: UUID,
        agentName: String?,
        isSessionActive: @MainActor () -> Bool
    ) async -> Result<[String: Any], BrowserHeaders.Failure> {
        let hadRules = hasActiveRules
        let hadOwnerRules = hasRules(for: owner)
        let action = arguments["action"] as? String ?? ""
        switch action {
        case "clear":
            var next = store
            let result = next.clear(arguments: arguments, ownerID: owner)
            switch result {
            case .failure(let err):
                return .failure(err)
            case .success(var payload):
                store = next
                if store.isEmpty {
                    conflicts.removeAll()
                    bannerDismissed = false
                    pendingConflictsByOwner.removeAll()
                    pendingConflictKeysByOwner.removeAll()
                    pendingConflictExtensionsByOwner.removeAll()
                } else {
                    let remainingKeys = Set(store.rules.map { "\($0.ownerID?.uuidString ?? "")|\($0.id)" })
                    conflicts.removeAll { !remainingKeys.contains("\($0.ownerID?.uuidString ?? "")|\($0.ruleID)") }
                }
                pendingAbortOwners.remove(owner)
                pendingErrorByOwner.removeValue(forKey: owner)
                notifyChanged()
                if hadOwnerRules != hasRules(for: owner) {
                    onRulesChanged?(hasActiveRules)
                }
                switch await syncSessionRulesLocked(failingOwner: nil) {
                case .applied, .superseded:
                    payload["applied"] = true
                    return .success(payload)
                case .failed(let detail):
                    return .failure(BrowserHeaders.Failure(message: detail ?? "Chromium failed to update declarativeNetRequest session rules."))
                case .timedOut:
                    payload["applied"] = false
                    payload["warning"] = "Header rule removal timed out waiting for Chromium confirmation; reload if the next request still reflects old headers."
                    return .success(payload)
                }
            }
        case "set":
            guard isSessionActive() else {
                return .failure(BrowserHeaders.Failure(message: "Session ended or header overrides were disabled."))
            }
            let startGlobal = globalMutationEpoch
            let startOwner = ownerMutationEpoch[owner] ?? 0
            var next = store
            let result = next.set(arguments: arguments, ownerID: owner, agentName: agentName)
            switch result {
            case .failure(let err):
                return .failure(err)
            case .success(var payload):
                let targets = await resolveTabTargets(for: next)
                guard globalMutationEpoch == startGlobal,
                      (ownerMutationEpoch[owner] ?? 0) == startOwner,
                      isSessionActive() else {
                    _ = await syncSessionRulesLocked(failingOwner: nil)
                    return .failure(BrowserHeaders.Failure(message: "Session ended or header overrides were aborted while applying."))
                }
                let ownerTabCount = targets.tabCountByOwner[owner] ?? 0
                let compiled = compileByClient(store: next, byClient: targets.byClient)

                var outcome: ChromiumFilterLists.HeaderApplyOutcome = .applied
                if ChromiumFilterLists.available && (compiled.totalRules > 0 || hasPushedRules) {
                    outcome = await pushCompiled(byClient: compiled.byClient, keepActive: compiled.totalRules > 0)
                } else if ChromiumFilterLists.available && !hasPushedRules {
                    ChromiumFilterLists.setHeaderRulesExpected(false)
                }

                guard globalMutationEpoch == startGlobal,
                      (ownerMutationEpoch[owner] ?? 0) == startOwner,
                      isSessionActive() else {
                    _ = await syncSessionRulesLocked(failingOwner: nil)
                    return .failure(BrowserHeaders.Failure(message: "Session ended or header overrides were aborted while applying."))
                }

                switch outcome {
                case .failed(let detail):
                    if !hasPushedRules {
                        ChromiumFilterLists.setHeaderRulesExpected(false)
                    }
                    // Roll back: store is untouched and Chromium's atomic updateSessionRules preserved prior rules.
                    let msg = detail.map { "Chromium rejected the declarativeNetRequest header rule: \($0)" }
                        ?? "Chromium failed to apply the declarativeNetRequest header rules."
                    return .failure(BrowserHeaders.Failure(message: msg))
                case .applied, .superseded:
                    store = next
                    if !hadRules { bannerDismissed = false }
                    conflicts.removeAll { $0.ownerID == owner }
                    pendingConflictsByOwner.removeValue(forKey: owner)
                    pendingConflictKeysByOwner.removeValue(forKey: owner)
                    pendingConflictExtensionsByOwner.removeValue(forKey: owner)
                    pendingAbortOwners.remove(owner)
                    pendingErrorByOwner.removeValue(forKey: owner)
                    notifyChanged()
                    if hadOwnerRules != hasRules(for: owner) {
                        onRulesChanged?(hasActiveRules)
                    }
                    payload["applied"] = true
                    payload["scopedTabCount"] = ownerTabCount
                    return .success(payload)
                case .timedOut:
                    store = next
                    if !hadRules { bannerDismissed = false }
                    conflicts.removeAll { $0.ownerID == owner }
                    pendingConflictsByOwner.removeValue(forKey: owner)
                    pendingConflictKeysByOwner.removeValue(forKey: owner)
                    pendingConflictExtensionsByOwner.removeValue(forKey: owner)
                    pendingAbortOwners.remove(owner)
                    pendingErrorByOwner.removeValue(forKey: owner)
                    notifyChanged()
                    if hadOwnerRules != hasRules(for: owner) {
                        onRulesChanged?(hasActiveRules)
                    }
                    payload["applied"] = false
                    payload["scopedTabCount"] = ownerTabCount
                    payload["warning"] = "Header rules were sent to Chromium but confirmation timed out; reload if the next request does not reflect them yet."
                    return .success(payload)
                }
            }
        default:
            return .failure(BrowserHeaders.Failure(message: BrowserHeaders.problem(arguments: arguments) ?? "Invalid browser_headers arguments."))
        }
    }

    /// Inspects wire-level headers on a tab attached to `tabOwners`, queuing conflicts only to the owning session.
    func recordWireHeaders(
        target: BrowserHeaders.HeaderTarget,
        headers: [String: Any],
        url: String,
        profilePath: String?,
        tabOwners: Set<UUID>
    ) {
        guard !store.isEmpty, !tabOwners.isEmpty else { return }
        let scopedRules = store.rules.filter { $0.ownerID.map(tabOwners.contains) == true }
        guard !scopedRules.isEmpty else { return }
        let detected = BrowserHeaders.detectConflicts(
            target: target,
            wireHeaders: headers,
            url: url,
            rules: scopedRules
        )
        guard !detected.isEmpty else { return }

        var newConflicts: [BrowserHeaders.Conflict] = []
        for c in detected where !conflicts.contains(c) {
            if conflicts.count < 32 {
                conflicts.append(c)
            }
            newConflicts.append(c)
        }

        let extNames = Self.networkCapableExtensions(profilePath: profilePath)
        for c in detected {
            guard let owner = c.ownerID else { continue }
            var seen = pendingConflictKeysByOwner[owner] ?? []
            let dedupeKey = "\(c.target.rawValue)|\(c.headerName.lowercased())|\(c.actual ?? "")|\(c.ruleID)"
            if seen.insert(dedupeKey).inserted {
                pendingConflictsByOwner[owner, default: []].append(c)
            }
            pendingConflictKeysByOwner[owner] = seen
            if !extNames.isEmpty {
                pendingConflictExtensionsByOwner[owner, default: []].formUnion(extNames)
            }
        }
        if !newConflicts.isEmpty {
            notifyChanged()
        }
    }

    /// Pops any pending conflict warning, rollback notice, or user-abort notice for `owner`.
    func consumePendingNotice(for owner: UUID) -> String? {
        if pendingAbortOwners.remove(owner) != nil {
            return BrowserHeaders.formatNotice(.abortedByUser)
        }
        if let err = pendingErrorByOwner.removeValue(forKey: owner) {
            return err
        }
        if let pending = pendingConflictsByOwner.removeValue(forKey: owner), !pending.isEmpty {
            let exts = (pendingConflictExtensionsByOwner.removeValue(forKey: owner) ?? []).sorted()
            return BrowserHeaders.formatNotice(.conflict(pending, networkExtensions: exts))
        }
        return nil
    }

    private func resolveTabTargets(for targetStore: BrowserHeaders.Store) async -> (byClient: [Int: [UUID: [Int]]], tabCountByOwner: [UUID: Int]) {
        guard let provider = attachedBrowsersProvider else { return ([:], [:]) }
        let owners = Set(targetStore.rules.compactMap(\.ownerID))
        var byClientSets: [Int: [UUID: Set<Int>]] = [:]
        var ownerTabs: [UUID: Set<Int>] = [:]
        for owner in owners {
            let browsers = provider(owner)
            for browser in browsers where !browser.isClosed && !browser.isIncognito && !(browser is WebKitBrowser) {
                if let target = await ChromiumFilterLists.probeTabTarget(for: browser), target.tabID > 0 {
                    byClientSets[target.clientID, default: [:]][owner, default: []].insert(target.tabID)
                    ownerTabs[owner, default: []].insert(target.tabID)
                }
            }
        }
        var byClient: [Int: [UUID: [Int]]] = [:]
        for (cid, perOwner) in byClientSets {
            var map: [UUID: [Int]] = [:]
            for (owner, ids) in perOwner where !ids.isEmpty {
                map[owner] = ids.sorted()
            }
            if !map.isEmpty { byClient[cid] = map }
        }
        let counts = ownerTabs.mapValues(\.count)
        return (byClient, counts)
    }

    private func compileByClient(
        store targetStore: BrowserHeaders.Store,
        byClient tabIDsByClient: [Int: [UUID: [Int]]]
    ) -> (byClient: [Int: [BrowserHeaders.DNRModifyHeadersRule]], mappingByClient: [Int: [BrowserHeaders.CompiledDNRRule]], totalRules: Int) {
        var rulesByClient: [Int: [BrowserHeaders.DNRModifyHeadersRule]] = [:]
        var mappingByClient: [Int: [BrowserHeaders.CompiledDNRRule]] = [:]
        var total = 0
        for (cid, tabIDsByOwner) in tabIDsByClient {
            let mapped = BrowserHeaders.compileDNRWithMapping(rules: targetStore.rules, tabIDsByOwner: tabIDsByOwner)
            if !mapped.isEmpty {
                mappingByClient[cid] = mapped
                rulesByClient[cid] = mapped.map(\.dnrRule)
                total += mapped.count
            }
        }
        return (rulesByClient, mappingByClient, total)
    }

    private func pushCompiled(
        byClient: [Int: [BrowserHeaders.DNRModifyHeadersRule]],
        keepActive: Bool
    ) async -> ChromiumFilterLists.HeaderApplyOutcome {
        guard ChromiumFilterLists.available else {
            lastPublishError = nil
            return .applied
        }
        let totalCount = byClient.values.reduce(0) { $0 + $1.count }
        if keepActive {
            ChromiumFilterLists.setHeaderRulesExpected(true)
        }
        let outcome = await ChromiumFilterLists.pushHeaderRules(byClient: byClient, keepSentinel: keepActive, timeout: 5.0)
        if !keepActive {
            ChromiumFilterLists.setHeaderRulesExpected(false)
        }
        switch outcome {
        case .applied, .superseded:
            hasPushedRules = keepActive && totalCount > 0
            lastPublishError = nil
            CraLog.note("browser_headers session DNR applied: \(totalCount) rule(s) across \(byClient.count) profile(s)")
        case .failed(let detail):
            if !keepActive {
                hasPushedRules = false
            } else if !hasPushedRules {
                ChromiumFilterLists.setHeaderRulesExpected(false)
            }
            lastPublishError = detail ?? "Chromium rejected header rules"
            CraLog.fault("browser_headers session DNR failed: \(lastPublishError ?? "")")
        case .timedOut:
            hasPushedRules = keepActive && totalCount > 0
            lastPublishError = nil
            CraLog.note("browser_headers session DNR timed out (\(totalCount) rule(s))")
        }
        return outcome
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private static func networkCapableExtensions(profilePath: String?) -> [String] {
        let profileName: String
        if let profilePath, !profilePath.isEmpty {
            profileName = URL(fileURLWithPath: profilePath).lastPathComponent
        } else {
            profileName = "Default"
        }
        var names: [String] = []
        for entry in ExtensionStore.shared.entries(inProfile: profileName, incognito: false) {
            let manifest = (try? Data(contentsOf: entry.url.appendingPathComponent("manifest.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let perms = ((manifest?["permissions"] as? [Any]) ?? []).compactMap { $0 as? String }
            if perms.contains(where: { $0.hasPrefix("webRequest") || $0.hasPrefix("declarativeNetRequest") || $0 == "proxy" }) {
                names.append(entry.name)
            }
        }
        return Array(Set(names)).sorted()
    }
}
