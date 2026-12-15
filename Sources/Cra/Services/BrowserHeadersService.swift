import CraCEF
import Foundation
import Observation

/// Runtime-only, browser-instance scoped HTTP header overrides controlled by MCP (`browser_headers`).
/// Rules never persist to disk and clear automatically when Cra quits or the user aborts via the banner.
@MainActor
@Observable
final class BrowserHeadersService {
    static let shared = BrowserHeadersService()
    static let didChangeNotification = Notification.Name("CraBrowserHeadersDidChange")

    struct MCPApplyOutcome {
        var payload: [String: Any]
        let pendingConfirmation: (revision: String, expectsApplied: Bool)?
    }

    private(set) var store = BrowserHeaders.Store()
    private(set) var conflicts: [BrowserHeaders.Conflict] = []
    private(set) var bannerDismissed = false
    private(set) var lastPublishError: String?

    @ObservationIgnored private var pendingConflictsByRecipient: [String: [BrowserHeaders.Conflict]] = [:]
    @ObservationIgnored private var pendingConflictKeysByRecipient: [String: Set<String>] = [:]
    @ObservationIgnored private var pendingConflictExtensionsByRecipient: [String: Set<String>] = [:]
    @ObservationIgnored private var pendingAbortRecipients: Set<String> = []
    @ObservationIgnored var onRulesChanged: ((Bool) -> Void)?

    var hasActiveRules: Bool { !store.isEmpty }

    var bannerSummary: BrowserHeaders.BannerSummary? {
        store.bannerSummary(conflicts: conflicts)
    }

    private init() {}

    /// Ensures any leftover `headerRules` from an unclean crash are cleared before pages load.
    func resetOnLaunch() {
        store.clearAll()
        conflicts.removeAll()
        bannerDismissed = false
        pendingConflictsByRecipient.removeAll()
        pendingConflictKeysByRecipient.removeAll()
        pendingConflictExtensionsByRecipient.removeAll()
        pendingAbortRecipients.removeAll()
        _ = publishDNR()
        notifyChanged()
    }

    /// Clears all in-memory overrides when Cra quits so nothing survives across browser restarts.
    func clearOnQuit() {
        guard !store.isEmpty || ChromiumFilterLists.hasHeaderRules else { return }
        store.clearAll()
        conflicts.removeAll()
        bannerDismissed = false
        _ = publishDNR()
        notifyChanged()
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

    /// User-triggered Abort from the browser banner: drops all rules and notifies active agent sessions on next turn.
    func abortFromBanner() {
        let activeRecipients = Set(store.rules.compactMap { Self.recipientKey(ownerID: $0.ownerID, agentName: $0.agentName) })
        let wasEmpty = store.isEmpty
        store.clearAll()
        conflicts.removeAll()
        bannerDismissed = false
        pendingConflictsByRecipient.removeAll()
        pendingConflictKeysByRecipient.removeAll()
        pendingConflictExtensionsByRecipient.removeAll()
        pendingAbortRecipients.formUnion(activeRecipients)
        _ = publishDNR()
        notifyChanged()
        if !wasEmpty {
            onRulesChanged?(false)
        }
    }

    func clearAll() {
        let wasEmpty = store.isEmpty
        store.clearAll()
        conflicts.removeAll()
        bannerDismissed = false
        pendingConflictsByRecipient.removeAll()
        pendingConflictKeysByRecipient.removeAll()
        pendingConflictExtensionsByRecipient.removeAll()
        pendingAbortRecipients.removeAll()
        _ = publishDNR()
        notifyChanged()
        if !wasEmpty {
            onRulesChanged?(false)
        }
    }

    func visibleHeaderNames(forURL url: String) -> Set<String> {
        store.visibleHeaderNames(forURL: url)
    }

    func applyMCP(
        arguments: [String: Any],
        owner: UUID,
        agentName: String?
    ) -> Result<MCPApplyOutcome, BrowserHeaders.Failure> {
        let hadRules = hasActiveRules
        let action = arguments["action"] as? String ?? ""
        switch action {
        case "list":
            return .success(MCPApplyOutcome(payload: store.listPayload(conflicts: conflicts), pendingConfirmation: nil))
        case "clear":
            var next = store
            let result = next.clear(arguments: arguments)
            switch result {
            case .failure(let err):
                return .failure(err)
            case .success(let payload):
                store = next
                if store.isEmpty {
                    conflicts.removeAll()
                    bannerDismissed = false
                    pendingConflictsByRecipient.removeAll()
                    pendingConflictKeysByRecipient.removeAll()
                    pendingConflictExtensionsByRecipient.removeAll()
                } else {
                    let activeIDs = Set(store.rules.map(\.id))
                    conflicts.removeAll { !activeIDs.contains($0.ruleID) }
                }
                if let recipient = Self.recipientKey(ownerID: owner, agentName: agentName) {
                    pendingAbortRecipients.remove(recipient)
                }
                let pending = publishDNR()
                notifyChanged()
                if hadRules != hasActiveRules {
                    onRulesChanged?(hasActiveRules)
                }
                if let err = lastPublishError {
                    return .failure(BrowserHeaders.Failure(message: err))
                }
                return .success(MCPApplyOutcome(payload: payload, pendingConfirmation: pending))
            }
        case "set":
            var next = store
            let result = next.set(arguments: arguments, ownerID: owner, agentName: agentName)
            switch result {
            case .failure(let err):
                return .failure(err)
            case .success(let payload):
                store = next
                if !hadRules {
                    bannerDismissed = false
                }
                conflicts.removeAll()
                if let recipient = Self.recipientKey(ownerID: owner, agentName: agentName) {
                    pendingConflictsByRecipient.removeValue(forKey: recipient)
                    pendingConflictKeysByRecipient.removeValue(forKey: recipient)
                    pendingConflictExtensionsByRecipient.removeValue(forKey: recipient)
                    pendingAbortRecipients.remove(recipient)
                }
                let pending = publishDNR()
                notifyChanged()
                if hadRules != hasActiveRules {
                    onRulesChanged?(hasActiveRules)
                }
                if let err = lastPublishError {
                    return .failure(BrowserHeaders.Failure(message: err))
                }
                return .success(MCPApplyOutcome(payload: payload, pendingConfirmation: pending))
            }
        default:
            return .failure(BrowserHeaders.Failure(message: BrowserHeaders.problem(arguments: arguments) ?? "Invalid browser_headers arguments."))
        }
    }

    /// Inspects wire-level headers from `ExtraInfo` events against active rules and queues conflict reports.
    func recordWireHeaders(
        target: BrowserHeaders.HeaderTarget,
        headers: [String: Any],
        url: String,
        profilePath: String?
    ) {
        guard !store.isEmpty else { return }
        let detected = BrowserHeaders.detectConflicts(
            target: target,
            wireHeaders: headers,
            url: url,
            rules: store.rules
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
        let activeRecipients = Set(store.rules.compactMap { Self.recipientKey(ownerID: $0.ownerID, agentName: $0.agentName) })
        for recipient in activeRecipients {
            var seen = pendingConflictKeysByRecipient[recipient] ?? []
            for c in detected {
                let dedupeKey = "\(c.target.rawValue)|\(c.headerName.lowercased())|\(c.actual ?? "")|\(c.ruleID)"
                if seen.insert(dedupeKey).inserted {
                    pendingConflictsByRecipient[recipient, default: []].append(c)
                }
            }
            pendingConflictKeysByRecipient[recipient] = seen
            if !extNames.isEmpty {
                pendingConflictExtensionsByRecipient[recipient, default: []].formUnion(extNames)
            }
        }
        if !newConflicts.isEmpty {
            notifyChanged()
        }
    }

    /// Pops any pending conflict warning or user-abort notice for the active agent or connection to append on its next tool response.
    func consumePendingNotice(for owner: UUID, agentName: String?) -> String? {
        guard let recipient = Self.recipientKey(ownerID: owner, agentName: agentName) else { return nil }
        if pendingAbortRecipients.remove(recipient) != nil {
            return BrowserHeaders.formatNotice(.abortedByUser)
        }
        if let pending = pendingConflictsByRecipient.removeValue(forKey: recipient), !pending.isEmpty {
            let exts = (pendingConflictExtensionsByRecipient.removeValue(forKey: recipient) ?? []).sorted()
            return BrowserHeaders.formatNotice(.conflict(pending, networkExtensions: exts))
        }
        return nil
    }

    private static func recipientKey(ownerID: UUID?, agentName: String?) -> String? {
        if let trimmed = agentName?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return "agent:\(trimmed.lowercased())"
        }
        if let ownerID {
            return "owner:\(ownerID.uuidString)"
        }
        return nil
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func publishDNR() -> (revision: String, expectsApplied: Bool)? {
        guard ChromiumFilterLists.available else {
            lastPublishError = nil
            return nil
        }
        let rules = BrowserHeaders.compileDNR(rules: store.rules)
        do {
            let result = try ChromiumFilterLists.publishHeaderRules(rules)
            lastPublishError = nil
            CraLog.note("browser_headers DNR published: \(rules.count) rule(s)")
            return result
        } catch {
            lastPublishError = "Couldn't apply browser header rules: \(error.localizedDescription)"
            CraLog.fault("browser_headers DNR publish failed: \(error)")
            return nil
        }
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
