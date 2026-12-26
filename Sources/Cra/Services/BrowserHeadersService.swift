import CraCore
import CraEngine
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
    private(set) var pausedOwners: Set<UUID> = []
    private(set) var dismissedOwners: Set<UUID> = []
    private(set) var attachmentRevision: Int = 0
    private(set) var lastPublishError: String?

    @ObservationIgnored private var pendingConflictsByOwner: [UUID: [BrowserHeaders.Conflict]] = [:]
    @ObservationIgnored private var pendingConflictKeysByOwner: [UUID: Set<String>] = [:]
    @ObservationIgnored private var pendingConflictExtensionsByOwner: [UUID: Set<String>] = [:]
    @ObservationIgnored private var pendingAbortOwners: Set<UUID> = []
    @ObservationIgnored private var pendingPauseNoticeByOwner: [UUID: BrowserHeaders.Notice] = [:]
    @ObservationIgnored private var pendingErrorByOwner: [UUID: String] = [:]
    @ObservationIgnored private var serialBusy = false
    @ObservationIgnored private var serialWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var globalMutationEpoch: UInt64 = 0
    @ObservationIgnored private var hasPushedRules = false
    @ObservationIgnored private var conflictWatch = BrowserHeaders.ConflictWatch()
    @ObservationIgnored private var ownerMutationEpoch: [UUID: UInt64] = [:]
    @ObservationIgnored private var abortEpoch: UInt64 = 0
    @ObservationIgnored private var ownerAbortEpoch: [UUID: UInt64] = [:]
    @ObservationIgnored var onRulesChanged: ((Bool) -> Void)?
    /// Synchronous `@MainActor` hook fired when the user clicks Abort on the banner: `nil` for a global
    /// abort affecting all owners, or the non-empty set of specifically aborted owners.
    @ObservationIgnored var onAbort: ((Set<UUID>?) -> Void)?
    @ObservationIgnored var attachedBrowsersProvider: ((UUID) -> [CraBrowser])?
    @ObservationIgnored var ownersForTabProvider: ((UUID) -> Set<UUID>)?
    @ObservationIgnored var ownersForBrowserProvider: ((CraBrowser) -> Set<UUID>)?
    @ObservationIgnored var sessionNameProvider: ((UUID) -> String?)?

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

    /// True while Chromium has, or may be getting, rules a tab must lose before the user takes it over.
    var handoffNeedsSync: Bool {
        BrowserHeaders.handoffNeedsSync(hasRules: hasActiveRules, hasPushedRules: hasPushedRules, isSyncing: serialBusy)
    }

    var bannerSummary: BrowserHeaders.BannerSummary? {
        store.bannerSummary(pausedOwners: pausedOwners, conflicts: conflicts)
    }

    var bannerDismissed: Bool {
        let allOwners = Set(store.rules.compactMap(\.ownerID))
        return isBannerDismissed(for: allOwners)
    }

    func bannerSummary(forTab tabID: UUID) -> BrowserHeaders.BannerSummary? {
        guard !store.isEmpty, let owners = ownersForTabProvider?(tabID), !owners.isEmpty else { return nil }
        return store.bannerSummary(for: owners, pausedOwners: pausedOwners, conflicts: conflicts)
    }

    func bannerSummary(forBrowser browser: CraBrowser) -> BrowserHeaders.BannerSummary? {
        guard !store.isEmpty, !browser.isClosed, !browser.isIncognito,
              let owners = ownersForBrowserProvider?(browser), !owners.isEmpty else { return nil }
        return store.bannerSummary(for: owners, pausedOwners: pausedOwners, conflicts: conflicts)
    }

    func isBannerDismissed(for owners: Set<UUID>) -> Bool {
        !owners.isEmpty && owners.isSubset(of: dismissedOwners)
    }

    func isPaused(owner: UUID) -> Bool {
        pausedOwners.contains(owner)
    }

    func hasRules(for owner: UUID) -> Bool {
        store.hasRules(for: owner)
    }

    func hasRules(forAny owners: Set<UUID>) -> Bool {
        store.hasRules(forAny: owners)
    }

    func hasUnpausedRules(forAny owners: Set<UUID>) -> Bool {
        store.hasActiveRules(forAny: owners, excludingPaused: pausedOwners)
    }

    func noteTabAttachmentsChanged() {
        attachmentRevision &+= 1
        notifyChanged()
    }

    /// Stops the in-memory header IPC socket and clears in-memory state when Cra quits.
    /// Session rules are dropped automatically by Chromium on restart, so nothing is written to disk.
    func clearOnQuit() {
        globalMutationEpoch &+= 1
        hasPushedRules = false
        store.clearAll()
        conflicts.removeAll()
        pausedOwners.removeAll()
        dismissedOwners.removeAll()
        pendingConflictsByOwner.removeAll()
        pendingConflictKeysByOwner.removeAll()
        pendingConflictExtensionsByOwner.removeAll()
        pendingAbortOwners.removeAll()
        pendingPauseNoticeByOwner.removeAll()
        pendingErrorByOwner.removeAll()
        ChromiumFilterLists.setOnHeaderBridgeClientConnected(nil)
        ChromiumFilterLists.stopHeaderBridge()
    }

    func dismissBanner(owners: Set<UUID>? = nil) {
        let targets = store.prunedOwners(owners ?? Set(store.rules.compactMap(\.ownerID)))
        guard !targets.isEmpty else { return }
        dismissedOwners.formUnion(targets)
        notifyChanged()
    }

    func expandBanner(owners: Set<UUID>? = nil) {
        guard hasActiveRules else { return }
        if let owners {
            dismissedOwners.subtract(owners)
        } else {
            dismissedOwners.removeAll()
        }
        notifyChanged()
    }

    /// Temporarily suspends Chromium DNR header modification for `owners` (or all owners if `nil`),
    /// keeping stored rules intact and persisting across page reloads until explicitly resumed.
    func pauseOwners(_ owners: Set<UUID>? = nil) {
        let targets = store.prunedOwners(owners ?? Set(store.rules.compactMap(\.ownerID)))
        let newlyPaused = targets.subtracting(pausedOwners)
        guard !newlyPaused.isEmpty else { return }
        pausedOwners.formUnion(newlyPaused)
        conflicts.removeAll { c in c.ownerID.map(newlyPaused.contains) == true }
        for owner in newlyPaused {
            pendingConflictsByOwner.removeValue(forKey: owner)
            pendingConflictKeysByOwner.removeValue(forKey: owner)
            pendingConflictExtensionsByOwner.removeValue(forKey: owner)
            pendingPauseNoticeByOwner[owner] = .pausedByUser
        }
        notifyChanged()
        onRulesChanged?(hasActiveRules)
        Task { @MainActor in
            _ = await self.syncSessionRules()
        }
    }

    /// Re-enables previously paused rules for `owners` (or all paused owners if `nil`).
    func resumeOwners(_ owners: Set<UUID>? = nil) {
        let candidates = owners ?? pausedOwners
        let toResume = store.prunedOwners(candidates).intersection(pausedOwners)
        guard !toResume.isEmpty else { return }
        pausedOwners.subtract(toResume)
        conflicts.removeAll { c in c.ownerID.map(toResume.contains) == true }
        for owner in toResume {
            pendingConflictsByOwner.removeValue(forKey: owner)
            pendingConflictKeysByOwner.removeValue(forKey: owner)
            pendingConflictExtensionsByOwner.removeValue(forKey: owner)
            if pendingPauseNoticeByOwner[owner] == .pausedByUser {
                pendingPauseNoticeByOwner.removeValue(forKey: owner)
            } else {
                pendingPauseNoticeByOwner[owner] = .resumedByUser
            }
        }
        notifyChanged()
        onRulesChanged?(hasActiveRules)
        let singleOwner = toResume.count == 1 ? toResume.first : nil
        let resume = conflictWatch.resumed(toResume)
        Task { @MainActor in
            _ = await self.syncSessionRules(failingOwner: singleOwner)
            self.conflictWatch.rulesAreBack(after: resume)
        }
    }

    func togglePause(owners: Set<UUID>? = nil) {
        let targets = store.prunedOwners(owners ?? Set(store.rules.compactMap(\.ownerID)))
        guard !targets.isEmpty else { return }
        if targets.isSubset(of: pausedOwners) {
            resumeOwners(targets)
        } else {
            pauseOwners(targets)
        }
    }

    /// User-triggered Abort from the browser banner: drops rules for `owners` (or all if `nil`)
    /// and notifies affected sessions on their next turn.
    func abortFromBanner(owners: Set<UUID>? = nil) {
        if let owners {
            guard !owners.isEmpty else { return }
            for owner in owners {
                ownerAbortEpoch[owner, default: 0] &+= 1
            }
            let targets = store.prunedOwners(owners)
            guard !targets.isEmpty else {
                onAbort?(owners)
                return
            }
            for owner in targets {
                ownerMutationEpoch[owner, default: 0] &+= 1
                _ = store.clearOwner(owner)
                pausedOwners.remove(owner)
                dismissedOwners.remove(owner)
                conflicts.removeAll { $0.ownerID == owner }
                pendingConflictsByOwner.removeValue(forKey: owner)
                pendingConflictKeysByOwner.removeValue(forKey: owner)
                pendingConflictExtensionsByOwner.removeValue(forKey: owner)
                pendingPauseNoticeByOwner.removeValue(forKey: owner)
                pendingErrorByOwner.removeValue(forKey: owner)
                pendingAbortOwners.insert(owner)
            }
            notifyChanged()
            onRulesChanged?(hasActiveRules)
            onAbort?(owners)
            Task { @MainActor in
                _ = await self.syncSessionRules()
            }
            return
        }
        globalMutationEpoch &+= 1
        abortEpoch &+= 1
        let activeOwners = Set(store.rules.compactMap(\.ownerID))
        let wasEmpty = store.isEmpty
        store.clearAll()
        conflicts.removeAll()
        pausedOwners.removeAll()
        dismissedOwners.removeAll()
        pendingConflictsByOwner.removeAll()
        pendingConflictKeysByOwner.removeAll()
        pendingConflictExtensionsByOwner.removeAll()
        pendingPauseNoticeByOwner.removeAll()
        pendingErrorByOwner.removeAll()
        pendingAbortOwners.formUnion(activeOwners)
        notifyChanged()
        if !wasEmpty {
            onRulesChanged?(false)
        }
        onAbort?(nil)
        Task { @MainActor in
            _ = await self.syncSessionRules()
        }
    }

    /// Clears rules belonging to a single MCP session (disconnect, Take Over, or session close).
    func clearRules(for owner: UUID) {
        ownerMutationEpoch[owner, default: 0] &+= 1
        let hadOwnerRules = hasRules(for: owner)
        let removed = store.clearOwner(owner)
        pausedOwners.remove(owner)
        dismissedOwners.remove(owner)
        conflicts.removeAll { $0.ownerID == owner }
        pendingConflictsByOwner.removeValue(forKey: owner)
        pendingConflictKeysByOwner.removeValue(forKey: owner)
        pendingConflictExtensionsByOwner.removeValue(forKey: owner)
        pendingAbortOwners.remove(owner)
        pendingPauseNoticeByOwner.removeValue(forKey: owner)
        pendingErrorByOwner.removeValue(forKey: owner)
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
        pausedOwners.removeAll()
        dismissedOwners.removeAll()
        pendingConflictsByOwner.removeAll()
        pendingConflictKeysByOwner.removeAll()
        pendingConflictExtensionsByOwner.removeAll()
        pendingAbortOwners.removeAll()
        pendingPauseNoticeByOwner.removeAll()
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
        store.visibleHeaders(forURL: url, owners: owners, excludingPaused: pausedOwners)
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
        var activeRules = store.activeRules(excludingPaused: pausedOwners)
        if activeRules.isEmpty {
            // All stored rules are paused: strip DNR rules immediately across connected workers,
            // keeping the sentinel warm so Resume re-applies cleanly without cold start.
            return await pushCompiled(byClient: [:], keepActive: true)
        }
        var targets = await resolveTabTargets(for: activeRules)
        var compiled = compileByClient(rules: activeRules, byClient: targets.byClient)
        var outcome = await pushCompiled(byClient: compiled.byClient, keepActive: true)

        guard case .failed(let initialDetail) = outcome, let failingOwner,
              store.hasRules(for: failingOwner), !pausedOwners.contains(failingOwner) else {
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
            pausedOwners = store.prunedOwners(pausedOwners)
            dismissedOwners = store.prunedOwners(dismissedOwners)

            activeRules = store.activeRules(excludingPaused: pausedOwners)
            targets = await resolveTabTargets(for: activeRules)
            compiled = compileByClient(rules: activeRules, byClient: targets.byClient)
            let retryOutcome = await pushCompiled(byClient: compiled.byClient, keepActive: !store.isEmpty)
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
            let scopedTabCount = eligibleAttachedBrowsers(for: owner).count
            return .success(store.listPayload(
                for: owner,
                conflicts: conflicts,
                isPaused: pausedOwners.contains(owner),
                scopedTabCount: scopedTabCount
            ))
        }
        let dispatchGlobalAbort = abortEpoch
        let dispatchOwnerAbort = ownerAbortEpoch[owner] ?? 0
        return await runSerialized {
            await applyMCPLocked(
                arguments: arguments,
                owner: owner,
                agentName: agentName,
                dispatchGlobalAbort: dispatchGlobalAbort,
                dispatchOwnerAbort: dispatchOwnerAbort,
                isSessionActive: isSessionActive
            )
        }
    }

    private func applyMCPLocked(
        arguments: [String: Any],
        owner: UUID,
        agentName: String?,
        dispatchGlobalAbort: UInt64,
        dispatchOwnerAbort: UInt64,
        isSessionActive: @MainActor () -> Bool
    ) async -> Result<[String: Any], BrowserHeaders.Failure> {
        let hadOwnerRules = hasRules(for: owner)
        let action = arguments["action"] as? String ?? ""
        switch action {
        case "clear":
            guard isSessionActive() else {
                return .failure(BrowserHeaders.Failure(message: "Session ended or header overrides were disabled."))
            }
            var next = store
            let result = next.clear(arguments: arguments, ownerID: owner)
            switch result {
            case .failure(let err):
                return .failure(err)
            case .success(var payload):
                store = next
                pausedOwners = store.prunedOwners(pausedOwners)
                dismissedOwners = store.prunedOwners(dismissedOwners)
                if store.isEmpty {
                    conflicts.removeAll()
                    pendingConflictsByOwner.removeAll()
                    pendingConflictKeysByOwner.removeAll()
                    pendingConflictExtensionsByOwner.removeAll()
                    pendingPauseNoticeByOwner.removeAll()
                } else {
                    let remainingKeys = Set(store.rules.map { "\($0.ownerID?.uuidString ?? "")|\($0.id)" })
                    conflicts.removeAll { !remainingKeys.contains("\($0.ownerID?.uuidString ?? "")|\($0.ruleID)") }
                    if !store.hasRules(for: owner) {
                        pendingPauseNoticeByOwner.removeValue(forKey: owner)
                    }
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
            guard abortEpoch == dispatchGlobalAbort,
                  (ownerAbortEpoch[owner] ?? 0) == dispatchOwnerAbort else {
                return .failure(BrowserHeaders.Failure(message: "Header overrides were aborted by the user."))
            }
            guard isSessionActive() else {
                return .failure(BrowserHeaders.Failure(message: "Session ended or header overrides were disabled."))
            }
            let startGlobal = globalMutationEpoch
            let startOwner = ownerMutationEpoch[owner] ?? 0
            var next = store
            let result = next.set(
                arguments: arguments,
                ownerID: owner,
                agentName: agentName,
                sessionName: sessionNameProvider?(owner)
            )
            switch result {
            case .failure(let err):
                return .failure(err)
            case .success(var payload):
                // Respect user's explicit Pause: store the rule without overriding Pause or pushing DNR for this owner.
                if pausedOwners.contains(owner) {
                    store = next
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
                    payload["paused"] = true
                    payload["notice"] = "Header overrides are currently paused by the user in the browser banner; rule saved and will take effect when resumed."
                    return .success(payload)
                }

                let activeRules = next.activeRules(excludingPaused: pausedOwners)
                let targets = await resolveTabTargets(for: activeRules)
                guard globalMutationEpoch == startGlobal,
                      (ownerMutationEpoch[owner] ?? 0) == startOwner,
                      abortEpoch == dispatchGlobalAbort,
                      (ownerAbortEpoch[owner] ?? 0) == dispatchOwnerAbort,
                      isSessionActive() else {
                    _ = await syncSessionRulesLocked(failingOwner: nil)
                    return .failure(BrowserHeaders.Failure(message: "Session ended or header overrides were aborted while applying."))
                }
                let ownerTabCount = targets.tabCountByOwner[owner] ?? 0
                let compiled = compileByClient(rules: activeRules, byClient: targets.byClient)

                var outcome: ChromiumFilterLists.HeaderApplyOutcome = .applied
                if ChromiumFilterLists.available && (compiled.totalRules > 0 || hasPushedRules) {
                    outcome = await pushCompiled(byClient: compiled.byClient, keepActive: !next.isEmpty)
                } else if ChromiumFilterLists.available && !hasPushedRules && next.isEmpty {
                    ChromiumFilterLists.setHeaderRulesExpected(false)
                }

                guard globalMutationEpoch == startGlobal,
                      (ownerMutationEpoch[owner] ?? 0) == startOwner,
                      abortEpoch == dispatchGlobalAbort,
                      (ownerAbortEpoch[owner] ?? 0) == dispatchOwnerAbort,
                      isSessionActive() else {
                    _ = await syncSessionRulesLocked(failingOwner: nil)
                    return .failure(BrowserHeaders.Failure(message: "Session ended or header overrides were aborted while applying."))
                }

                switch outcome {
                case .failed(let detail):
                    if !hasPushedRules && store.isEmpty {
                        ChromiumFilterLists.setHeaderRulesExpected(false)
                    }
                    // Roll back: store is untouched and Chromium's atomic updateSessionRules preserved prior rules.
                    let msg = detail.map { "Chromium rejected the declarativeNetRequest header rule: \($0)" }
                        ?? "Chromium failed to apply the declarativeNetRequest header rules."
                    return .failure(BrowserHeaders.Failure(message: msg))
                case .applied, .superseded:
                    store = next
                    if !hadOwnerRules { dismissedOwners.remove(owner) }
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
                    BrowserHeaders.decorateAppliedSetPayload(&payload, scopedTabCount: ownerTabCount)
                    return .success(payload)
                case .timedOut:
                    store = next
                    if !hadOwnerRules { dismissedOwners.remove(owner) }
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
        let activeOwners = conflictWatch.checked(tabOwners, paused: pausedOwners)
        guard !activeOwners.isEmpty else { return }
        let scopedRules = store.rules.filter { $0.ownerID.map(activeOwners.contains) == true }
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

    /// Pops any pending conflict warning, pause/resume notice, rollback notice, or user-abort notice for `owner`.
    func consumePendingNotice(for owner: UUID) -> String? {
        if pendingAbortOwners.remove(owner) != nil {
            pendingPauseNoticeByOwner.removeValue(forKey: owner)
            return BrowserHeaders.formatNotice(.abortedByUser)
        }
        if let err = pendingErrorByOwner.removeValue(forKey: owner) {
            return err
        }
        if let pauseNotice = pendingPauseNoticeByOwner.removeValue(forKey: owner) {
            return BrowserHeaders.formatNotice(pauseNotice)
        }
        if let pending = pendingConflictsByOwner.removeValue(forKey: owner), !pending.isEmpty {
            let exts = (pendingConflictExtensionsByOwner.removeValue(forKey: owner) ?? []).sorted()
            return BrowserHeaders.formatNotice(.conflict(pending, networkExtensions: exts))
        }
        return nil
    }

    /// Re-arms a pending user-Abort notice for `owner` when a `browser_repl` run is cancelled
    /// before delivering its outer response.
    func rearmPendingAbort(for owner: UUID) {
        pendingAbortOwners.insert(owner)
    }

    /// Non-destructive snapshot of all pending header notices for `owner`, used by `browser_repl`
    /// to record warnings into its ledger before inner calls without losing them on cancellation.
    func peekPendingNotices(for owner: UUID) -> (aborted: Bool, notices: [String]) {
        var notices: [String] = []
        let aborted = pendingAbortOwners.contains(owner)
        if aborted {
            notices.append(BrowserHeaders.formatNotice(.abortedByUser))
        }
        if let err = pendingErrorByOwner[owner] {
            notices.append(err)
        }
        if !aborted, let pauseNotice = pendingPauseNoticeByOwner[owner] {
            notices.append(BrowserHeaders.formatNotice(pauseNotice))
        }
        if let pending = pendingConflictsByOwner[owner], !pending.isEmpty {
            let exts = (pendingConflictExtensionsByOwner[owner] ?? []).sorted()
            notices.append(BrowserHeaders.formatNotice(.conflict(pending, networkExtensions: exts)))
        }
        return (aborted, notices)
    }

    /// Atomically snapshots and drains all pending header notices for `owner` at `browser_repl` commit.
    @discardableResult
    func consumeAllPendingNotices(for owner: UUID) -> (aborted: Bool, notices: [String]) {
        let snapshot = peekPendingNotices(for: owner)
        pendingAbortOwners.remove(owner)
        pendingErrorByOwner.removeValue(forKey: owner)
        pendingPauseNoticeByOwner.removeValue(forKey: owner)
        pendingConflictsByOwner.removeValue(forKey: owner)
        pendingConflictKeysByOwner.removeValue(forKey: owner)
        pendingConflictExtensionsByOwner.removeValue(forKey: owner)
        return snapshot
    }

    private func eligibleAttachedBrowsers(for owner: UUID) -> [CraBrowser] {
        guard let provider = attachedBrowsersProvider else { return [] }
        var seen = Set<ObjectIdentifier>()
        var eligible: [CraBrowser] = []
        for browser in provider(owner) where !browser.isClosed && !browser.isIncognito && !(browser is WebKitBrowser) {
            if seen.insert(ObjectIdentifier(browser)).inserted {
                eligible.append(browser)
            }
        }
        return eligible
    }

    private func resolveTabTargets(for activeRules: [BrowserHeaders.Rule]) async -> (byClient: [Int: [UUID: [Int]]], tabCountByOwner: [UUID: Int]) {
        guard attachedBrowsersProvider != nil else { return ([:], [:]) }
        let owners = Set(activeRules.compactMap(\.ownerID))
        var byClientSets: [Int: [UUID: Set<Int>]] = [:]
        var ownerTabs: [UUID: Set<Int>] = [:]
        for owner in owners {
            for browser in eligibleAttachedBrowsers(for: owner) {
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
        rules activeRules: [BrowserHeaders.Rule],
        byClient tabIDsByClient: [Int: [UUID: [Int]]]
    ) -> (byClient: [Int: [BrowserHeaders.DNRModifyHeadersRule]], mappingByClient: [Int: [BrowserHeaders.CompiledDNRRule]], totalRules: Int) {
        var rulesByClient: [Int: [BrowserHeaders.DNRModifyHeadersRule]] = [:]
        var mappingByClient: [Int: [BrowserHeaders.CompiledDNRRule]] = [:]
        var total = 0
        for (cid, tabIDsByOwner) in tabIDsByClient {
            let mapped = BrowserHeaders.compileDNRWithMapping(rules: activeRules, tabIDsByOwner: tabIDsByOwner)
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
        let outcome = await ChromiumFilterLists.pushHeaderRules(byClient: byClient, keepSentinel: keepActive, timeout: BrowserHeaders.dnrApplyTimeout)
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
