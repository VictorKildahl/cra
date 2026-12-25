import AppKit
import CraCore
import CraEngine
import Foundation

enum ChromiumFilterLists {
    enum HeaderApplyOutcome: Sendable {
        case applied
        case failed(String?)
        case superseded
        case timedOut
    }
}

enum MCPCDP {
    static func content(_ value: Any) throws -> [String: Any] {
        MCPProtocol.content(String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]), as: UTF8.self))
    }
}

@MainActor
final class BrowserHeadersService {
    static let shared = BrowserHeadersService()

    var hasActiveRules = false
    /// A header change Chromium hasn't confirmed, while the store is empty.
    var hasChangeInFlight = false
    var handoffNeedsSync: Bool { hasActiveRules || hasChangeInFlight }
    private(set) var noteTabAttachmentsChangedCalls = 0
    private(set) var syncCalls = 0
    private var queuedSyncs: [CheckedContinuation<ChromiumFilterLists.HeaderApplyOutcome, Never>] = []
    private var pendingStartWaiters: [CheckedContinuation<Void, Never>] = []
    var immediateOutcome: ChromiumFilterLists.HeaderApplyOutcome?

    func reset() {
        hasActiveRules = false
        hasChangeInFlight = false
        noteTabAttachmentsChangedCalls = 0
        syncCalls = 0
        let stale = queuedSyncs
        queuedSyncs.removeAll()
        stale.forEach { $0.resume(returning: .applied) }
        pendingStartWaiters.removeAll()
        immediateOutcome = nil
    }

    func noteTabAttachmentsChanged() {
        noteTabAttachmentsChangedCalls += 1
    }

    func syncSessionRules() async -> ChromiumFilterLists.HeaderApplyOutcome {
        syncCalls += 1
        if let immediateOutcome {
            return immediateOutcome
        }
        return await withCheckedContinuation { cont in
            queuedSyncs.append(cont)
            if !pendingStartWaiters.isEmpty {
                let waiters = pendingStartWaiters
                pendingStartWaiters.removeAll()
                waiters.forEach { $0.resume() }
            }
        }
    }

    func waitForSyncStart() async {
        if !queuedSyncs.isEmpty { return }
        await withCheckedContinuation { cont in
            pendingStartWaiters.append(cont)
        }
    }

    var hasPendingSync: Bool { !queuedSyncs.isEmpty }

    func finishNextSync(_ outcome: ChromiumFilterLists.HeaderApplyOutcome) {
        let cont = queuedSyncs.removeFirst()
        cont.resume(returning: outcome)
    }
}

struct AgentTabEntry {
    let owner: UUID
    let browser: CraBrowser
    var lastActivityAt: Date = Date()
}

final class MCPPage {
    private(set) var clearAndPauseCalls = 0
    private(set) var detachCalls = 0
    private(set) var removedBlockerBrowsers: [CraBrowser] = []

    func clearAndPauseObservation() { clearAndPauseCalls += 1 }
    func detach() { detachCalls += 1 }

    static func removeBlocker(for browser: CraBrowser) {}
}

final class MCPTransfers {
    private(set) var closeCalls = 0
    func close() { closeCalls += 1 }
}

@MainActor
struct AgentHandoffSession {
    let tabID: UUID
    let handoffID: UUID
    let agentName: String
    let reason: String?
    var url: String
    var waiterState: MCPHandoffWaiterState
    let onReturn: (CraBrowser) -> Void
    let onCancel: () -> Void
    let onPromote: () -> Void
    let onTakeOver: () -> Void
    let onURLChange: (String) -> Void
}

@MainActor
final class LittleWindowController {
    let browser: CraBrowser
    var handoff: AgentHandoffSession?
    let space: UUID?
    private(set) var showCalls = 0
    private(set) var cancelCalls = 0
    var debugHandoffBannerSummary: String { "banner" }

    init(browser: CraBrowser, handoff: AgentHandoffSession, space: UUID?) {
        self.browser = browser
        self.handoff = handoff
        self.space = space
    }

    func showHandoffWindow() { showCalls += 1 }
    func updateHandoffWaiterState(_ state: MCPHandoffWaiterState) { handoff?.waiterState = state }
    func cancelHandoffFromAgentOrRevoke() { cancelCalls += 1 }
    func returnHandoffToAgent() {
        guard let h = handoff else { return }
        h.onReturn(browser)
    }
    func closeWindow() { handoff?.onCancel() }
    func promote(to _: UUID?) { handoff?.onPromote() }
    func takeOverHandoff() -> Bool { handoff?.onTakeOver(); return true }
}

final class TestStore {
    var spaceOrder: [UUID] = []
    var profilePaths: [UUID: String] = [:]
    func profilePath(space: UUID) -> String? { profilePaths[space] }
}

struct TestComposition {
    let clock: Scheduler
}

@MainActor
final class MainWindowController {
    private(set) var dismissedTabs: Set<UUID> = []
    func dismissAgentPresence(dismissPerPageTabs: Set<UUID>, hideCursorTabs: Set<UUID>) {
        dismissedTabs.formUnion(dismissPerPageTabs)
        dismissedTabs.formUnion(hideCursorTabs)
    }
}

@MainActor
final class AppDelegate {
    let composition: TestComposition
    let store = TestStore()
    var mainWindows: [MainWindowController] = [MainWindowController()]
    private(set) var madeWindows: [LittleWindowController] = []

    init(clock: Scheduler? = nil) {
        self.composition = TestComposition(clock: clock ?? ManualScheduler())
    }

    func makeHandoffLittleWindow(adopting browser: CraBrowser, handoff: AgentHandoffSession, space: UUID? = nil) -> LittleWindowController {
        let controller = LittleWindowController(browser: browser, handoff: handoff, space: space)
        madeWindows.append(controller)
        return controller
    }
}

@MainActor
final class MCPServer {
    var enabled = true
    weak var app: AppDelegate?
    var keptSessionOwners: Set<UUID> = []
    var liveOwners: Set<UUID> = []
    var disallowedTabs: Set<UUID> = []
    var agentTabs: [UUID: AgentTabEntry] = [:]
    var pages: [UUID: MCPPage] = [:]
    var transfers: [UUID: MCPTransfers] = [:]
    var pointerPositions: [UUID: CGPoint] = [:]
    var handoffs = MCPHandoffStore()
    var handoffWindows: [UUID: LittleWindowController] = [:]
    var handoffWaiters = MCPHandoffWaiterRegistry()
    var handoffWaitHandles: [UUID: HandoffWaitHandle] = [:]
    var handoffCardTexts: [UUID: String] = [:]
    var workingState = MCPAgentWorking()
    private(set) var showWorkingCalls = 0
    private(set) var detachHeaderCalls: [UUID] = []
    private(set) var stoppedSessions: [UUID] = []

    func allowsTab(_ id: UUID, owner: UUID, app _: AppDelegate) -> Bool {
        if disallowedTabs.contains(id) { return false }
        return agentTabs[id]?.owner == owner
    }

    func isLive(_ owner: UUID) -> Bool {
        liveOwners.contains(owner)
    }

    func isLive(_ owner: UUID, excludingClient _: Int32) -> Bool {
        liveOwners.contains(owner)
    }

    func showWorking() { showWorkingCalls += 1 }

    func stopFromPill(session: UUID) {
        stoppedSessions.append(session)
        revokeHandoffs(for: session)
    }

    func detachTabForHeaders(_ id: UUID) {
        detachHeaderCalls.append(id)
    }
}
