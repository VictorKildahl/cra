import AppKit
import CraCore
import CraEngine
import Foundation

// MARK: - Minimal app doubles so production DarkWebsitesSetting, LiveFolderManager and SoftwareUpdater compile directly.

@MainActor
final class SystemAppearance {
    static let shared = SystemAppearance()
    var macOSDark = false
}

@MainActor
final class SidebarStore {
    struct LiveRequestContext: Equatable {
        var plugin: LiveFolderPluginConfiguration?
        var version: UUID? = nil
    }

    let clock: Scheduler
    var settings = AppSettings()
    var profiles: [BrowserProfile] = []
    var chromiumProfilePaths: [String?] = [nil]
    var liveFolders: [SidebarItem] = []
    var liveFolderVersions: [UUID: UUID] = [:]
    var liveFolderChanged: (UUID) -> Void = { _ in }
    var onChange: [@MainActor () -> Void] = []
    var expiredCalls = 0
    /// When each gone item left its folder's results.
    var goneAt: [Date] = []

    init(clock: Scheduler) {
        self.clock = clock
    }

    func notifyChanged() {
        for f in onChange { f() }
    }

    func addLiveFolder(_ item: SidebarItem) {
        liveFolders.append(item)
        notifyChanged()
    }

    func removeLiveFolder(_ id: UUID) {
        liveFolders.removeAll { $0.id == id }
        notifyChanged()
    }

    var firstGoneLiveItem: Date? { goneAt.min() }
    func expireLiveItems(olderThan age: TimeInterval) {
        expiredCalls += 1
        let before = goneAt.count
        goneAt.removeAll { clock.now.timeIntervalSince($0) >= age }
        if goneAt.count != before { notifyChanged() }
    }
    func item(_ id: UUID) -> SidebarItem? { liveFolders.first { $0.id == id } }
    func liveFolder(containing id: UUID) -> SidebarItem? { nil }
    func profilePath(item id: UUID) -> String? { nil }
    func liveRequestContext(_ id: UUID) -> LiveRequestContext? {
        guard let live = item(id)?.liveFolder else { return nil }
        return LiveRequestContext(plugin: live.plugin.map { config in
            LiveFolderPluginConfiguration(id: config.id, settings: config.settings, filters: config.filters,
                                          state: config.state, sessionOrigins: config.sessionOrigins)
        }, version: liveFolderVersions[id])
    }
    func liveRepositories(_ id: UUID, fetched: [String]? = nil) -> [String] { [] }
    func updateLiveFolder(_ id: UUID, _ change: (inout LiveFolderData) -> Void) {
        guard let index = liveFolders.firstIndex(where: { $0.id == id }),
              var live = liveFolders[index].liveFolder else { return }
        change(&live)
        liveFolders[index].liveFolder = live
    }
    func applyPluginResults(_ snapshot: LiveFolderPluginSnapshot, to id: UUID, context: LiveRequestContext) {
        guard liveRequestContext(id) == context else { return }
        updateLiveFolder(id) {
            $0.lastFetch = clock.now
            $0.lastError = nil
            $0.plugin?.snapshot = snapshot
        }
    }
    func applyLiveFailure(_ error: LiveFolderError, to id: UUID, context: LiveRequestContext) {
        guard liveRequestContext(id) == context else { return }
        updateLiveFolder(id) {
            $0.lastFetch = clock.now
            $0.lastError = error
        }
    }
    func rename(_ id: UUID, to title: String) {}
    func tabs(under id: UUID) -> [SidebarItem] { [] }
    func space(_ id: UUID) -> Space? { nil }
    func isStandalone(space id: UUID) -> Bool { false }
    @discardableResult func createTab(url: String, in space: UUID? = nil, select: Bool, window: UUID) -> SidebarItem {
        SidebarItem.folder(url, parent: nil)
    }
    func focusedSpaceID(window: UUID) -> UUID { UUID() }
}

@MainActor
final class LiveFolderPluginStore {
    struct Entry {
        var package: LiveFolderPluginPackage
        var presentation: LiveFolderPluginPresentation
    }

    static let shared = LiveFolderPluginStore()
    var loaded = false
    var entries: [String: Entry] = [:]
    var enabledIDs: Set<String> = []
    var invokeHandler: (@MainActor (LiveFolderPluginPackage, String, Data, @escaping @MainActor @Sendable () -> Bool) async throws -> Data)?

    func reload() async { loaded = true }
    func isEnabled(_ id: String) -> Bool { enabledIDs.contains(id) }
    func origins(_ configuration: LiveFolderPluginConfiguration, _ package: LiveFolderPluginPackage) throws -> [LiveFolderSessionOrigin] { [] }
    func invoke(_ package: LiveFolderPluginPackage, method: String, input: Data,
                origins: [LiveFolderSessionOrigin], profile: String?,
                isCurrent: @escaping @MainActor @Sendable () -> Bool = { true }) async throws -> Data {
        if let invokeHandler {
            return try await invokeHandler(package, method, input, isCurrent)
        }
        return Data()
    }
}

@MainActor
final class AppCompositionStub {
    let clock: Scheduler
    init(clock: Scheduler) { self.clock = clock }
}

@MainActor
final class BrowserManagerStub {
    func beginRedirectRouting(for id: UUID, space: UUID) {}
}

@MainActor
final class MainWindowStub {
    let windowID = UUID()
    let browsers = BrowserManagerStub()
    func showWindow(_ sender: Any?) {}
}

@MainActor
final class AppDelegate {
    let store: SidebarStore
    let composition: AppCompositionStub
    let main = MainWindowStub()

    init(clock: Scheduler) {
        store = SidebarStore(clock: clock)
        composition = AppCompositionStub(clock: clock)
    }

    func relaunch() {}
    func confirmQuitCancellingDownloads() -> Bool { true }
    func prepareForUpdateRelaunch() {}
    func useNormalWindow(forSpace id: UUID? = nil) -> MainWindowStub { main }
    func autoUpdateBlocker() -> String? { nil }
}

@MainActor
final class UpdaterWindowController {
    var window: NSWindow?
    func debugPlace(_ step: String, label: String) {}
    init(updater: SoftwareUpdater) {}
    func showWindow(_ sender: Any?) {}
    func close() {}
}

@MainActor
final class UpdatePrewarmer {
    init(clock: Scheduler) {}
    func staged(build: String) {}
}

@MainActor
final class DownloadHistory {
    static let shared = DownloadHistory()
    var hasRunningDownloads = false
}

@MainActor
final class AppDialog {
    struct Actions { var cancelIndex: Int? }
    static var presented: AppDialog?
    var title = ""
    var window: NSWindow?
    var isShowing = false
    var actions = Actions()
    func select(_ index: Int) {}
}

enum DialogClick {
    @MainActor static func post(_ title: String, in window: NSWindow) -> Bool { false }
}

// MARK: - Tests

@main
enum IdleTimersPrefsTests {
    private static var checks = 0

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    @MainActor
    static func main() async {
        testDarkWebsitesSettingDeduplication()
        await testLiveFolderManagerTimerLifecycle()
        await testLiveItemsExpireInBackground()
        await testCoalescedRefreshSurvivesSiblingEditOrDelete()
        await testCoalescedRefreshAbortAndForceEdgeCases()
        await testSoftwareUpdaterBundleCheckTimerLifecycle()
        testSoftwareUpdaterPrepareLaunchFlags()
        testTranslatedSitePromptsResetCoversContainers()
        print("Idle timers and prefs: \(checks) checks passed")
    }

    @MainActor
    private static func testDarkWebsitesSettingDeduplication() {
        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        let workProfile = "/profiles/Work"
        let refusedProfile = "/profiles/Refused"
        store.chromiumProfilePaths = [nil, workProfile]

        // 1. Legacy engine (engineSupportsAdaptiveDark == false), off -> reset once, then deduplicated.
        CraEngineRuntime.supportsAdaptiveDark = false
        CraEngineRuntime.loadedProfiles = ["Default"]
        CraEngineRuntime.prefs = ["Default": [DarkWebsites.pref: "true"]]
        CraEngineRuntime.resetRecorder()
        store.settings.darkenWebsites = false
        store.settings.websiteAppearance = .dark
        SystemAppearance.shared.macOSDark = true

        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == 1, "first off apply resets Default once")
        expect(CraEngineRuntime.preferenceReads == 2, "first off apply reads before/after once")
        expect(CraEngineRuntime.prefs["Default"]?[DarkWebsites.pref] == nil, "Default pref was cleared")

        DarkWebsitesSetting.apply(store: store)
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == 1, "repeated off apply skips resetPreference")
        expect(CraEngineRuntime.preferenceReads == 2, "repeated off apply skips preference reads")

        // 2. Toggle on -> off -> on -> off clears reset cache cleanly each time.
        store.settings.darkenWebsites = true
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.setPreferenceCalls.count == 1, "toggling on writes force-dark pref")
        expect(CraEngineRuntime.prefs["Default"]?[DarkWebsites.pref] == "true", "Default pref is now true")

        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.setPreferenceCalls.count == 1, "repeated on apply skips redundant setPreference")

        store.settings.darkenWebsites = false
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == 2, "toggling back off resets Default again")

        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == 2, "second off apply after toggle is deduplicated")

        // 3. Refused reset is not cached and retries on next apply.
        store.chromiumProfilePaths = [nil, workProfile, refusedProfile]
        CraEngineRuntime.loadedProfiles.insert(refusedProfile)
        CraEngineRuntime.refuseResetProfiles = [refusedProfile]
        let resetsBeforeRefusal = CraEngineRuntime.resetPreferenceCalls.count
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == resetsBeforeRefusal + 1, "refused profile attempts reset")
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == resetsBeforeRefusal + 2, "refused reset is retried on next apply")
        CraEngineRuntime.refuseResetProfiles.removeAll()
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == resetsBeforeRefusal + 3, "once accepted, refused profile resets")
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == resetsBeforeRefusal + 3, "accepted reset is now cached")

        // 4. ProfileLoads: newly loaded profile resets once; profile reload clears cache and re-resets.
        let resetsBeforeWork = CraEngineRuntime.resetPreferenceCalls.count
        CraEngineRuntime.prefs[workProfile] = [DarkWebsites.pref: "true"]
        CraEngineRuntime.fireProfileLoaded(workProfile)
        expect(CraEngineRuntime.resetPreferenceCalls.count == resetsBeforeWork + 1, "ProfileLoads resets newly loaded profile")
        expect(CraEngineRuntime.prefs[workProfile]?[DarkWebsites.pref] == nil, "Work pref was cleared on load")

        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == resetsBeforeWork + 1, "apply skips Work after ProfileLoads reset")

        // Simulate profile reload with stale pref on disk.
        CraEngineRuntime.prefs[workProfile] = [DarkWebsites.pref: "true"]
        CraEngineRuntime.fireProfileLoaded(workProfile)
        expect(CraEngineRuntime.resetPreferenceCalls.count == resetsBeforeWork + 2, "reloaded profile re-resets pref")
        expect(CraEngineRuntime.prefs[workProfile]?[DarkWebsites.pref] == nil, "reloaded Work pref was cleared")

        // 5. Adaptive dark engine (engineSupportsAdaptiveDark == true):
        // legacyPref is always false; toggling darkenWebsites updates engine plan without redundant pref reads/resets.
        CraEngineRuntime.supportsAdaptiveDark = true
        let adaptiveProfile = "/profiles/Adaptive"
        store.chromiumProfilePaths = [nil, workProfile, adaptiveProfile]
        CraEngineRuntime.loadedProfiles.insert(adaptiveProfile)
        CraEngineRuntime.prefs[adaptiveProfile] = [DarkWebsites.pref: "true"]
        CraEngineRuntime.resetRecorder()

        store.settings.darkenWebsites = true
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.map(\.profile) == [adaptiveProfile],
               "adaptive engine resets only newly loaded profile, skipping already-reset Default and Work")
        expect(CraEngineRuntime.adaptiveDarkCalls.count == 1 && CraEngineRuntime.adaptiveDarkCalls.last?.everywhere == true,
               "adaptive engine receives plan with everywhere=true")

        let readsAfterFirstAdaptive = CraEngineRuntime.preferenceReads
        store.settings.darkenWebsites = false
        DarkWebsitesSetting.apply(store: store)
        store.settings.darkenWebsites = true
        DarkWebsitesSetting.apply(store: store)
        expect(CraEngineRuntime.resetPreferenceCalls.count == 1, "toggling dark websites on adaptive engine causes zero extra resets")
        expect(CraEngineRuntime.preferenceReads == readsAfterFirstAdaptive, "toggling dark websites on adaptive engine causes zero extra pref reads")
        expect(CraEngineRuntime.adaptiveDarkCalls.count == 3, "engine plan updated on each toggle")

        CraEngineRuntime.fireProfileLoaded(adaptiveProfile)
        expect(CraEngineRuntime.resetPreferenceCalls.count == 2, "profile reload on adaptive engine still re-resets legacy pref")
    }

    @MainActor
    private static func makeLiveFolder() -> SidebarItem {
        var folder = SidebarItem.folder("Pull Requests", parent: nil)
        folder.liveFolder = LiveFolderData()
        return folder
    }

    @MainActor
    private static func flushMainQueue() async {
        await withCheckedContinuation { done in
            DispatchQueue.main.async { done.resume() }
        }
    }

    @MainActor
    private static func testLiveFolderManagerTimerLifecycle() async {
        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        let manager = LiveFolderManager()
        var active = true
        manager.isAppActive = { active }

        // 1. Launch active with no live folders -> no 15 s timer.
        manager.start(store: store)
        expect(clock.pendingCount == 0, "no live folder timer when store has no live folders")

        // 2. Add first live folder while active -> timer starts.
        let first = makeLiveFolder()
        store.addLiveFolder(first)
        expect(clock.pendingCount == 1, "adding first live folder starts 15 s timer")

        // 3. Add second live folder -> still one timer.
        let second = makeLiveFolder()
        store.addLiveFolder(second)
        expect(clock.pendingCount == 1, "adding second live folder keeps one 15 s timer")

        // Timer fires while active.
        let beforeTicks = store.expiredCalls
        clock.advance(by: 15)
        expect(store.expiredCalls == beforeTicks + 1, "timer fires expireLiveItems while active")

        // 4. Resign active -> timer stops; advancing clock does nothing.
        active = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 0, "didResignActive cancels live folder timer")
        let whileInactive = store.expiredCalls
        clock.advance(by: 60)
        expect(store.expiredCalls == whileInactive, "no live folder ticks while inactive")

        // 5. Become active -> timer resumes and immediately runs expiry pass.
        active = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 1, "didBecomeActive restarts live folder timer")
        expect(store.expiredCalls == whileInactive + 1, "didBecomeActive runs expireLiveItems on wake")

        // 6. Remove first live folder -> timer stays while second remains.
        store.removeLiveFolder(first.id)
        expect(clock.pendingCount == 1, "removing one of two live folders keeps timer")

        // 7. Remove last live folder -> timer stops.
        store.removeLiveFolder(second.id)
        expect(clock.pendingCount == 0, "removing last live folder stops timer")

        // 8. Add live folder while inactive -> stays stopped until didBecomeActive.
        active = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        await flushMainQueue()
        let third = makeLiveFolder()
        store.addLiveFolder(third)
        expect(clock.pendingCount == 0, "adding live folder while inactive does not start timer")
        active = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 1, "didBecomeActive starts timer for folder added while inactive")
        manager.stop()
        expect(clock.pendingCount == 0, "stop cancels live folder timer")

        // 9. Persisted live folders at launch: active starts timer, inactive waits for activation.
        let persistedStore = SidebarStore(clock: clock)
        persistedStore.liveFolders = [makeLiveFolder()]
        let activeLaunch = LiveFolderManager()
        activeLaunch.isAppActive = { true }
        activeLaunch.start(store: persistedStore)
        expect(clock.pendingCount == 1, "launch with persisted live folder while active starts timer")
        activeLaunch.stop()
        expect(clock.pendingCount == 0, "stop cleans up active launch timer")

        let inactiveLaunch = LiveFolderManager()
        var wakeActive = false
        inactiveLaunch.isAppActive = { wakeActive }
        inactiveLaunch.start(store: persistedStore)
        expect(clock.pendingCount == 0, "launch with persisted live folder while inactive waits for activation")
        wakeActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 1, "persisted live folder timer starts when app becomes active")
        inactiveLaunch.stop()
    }

    /// #697: a merged or closed request leaves its folder while Cra is in the background too, with one wake-up
    /// for the next one due and none when nothing waits.
    @MainActor
    private static func testLiveItemsExpireInBackground() async {
        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        store.liveFolders = [makeLiveFolder()]
        let manager = LiveFolderManager()
        var active = false
        manager.isAppActive = { active }

        // Left the results long ago: gone 15 s after launch, not at once.
        store.goneAt = [clock.now.addingTimeInterval(-86_400)]
        manager.start(store: store)
        expect(clock.pendingCount == 1, "a gone item schedules one wake-up in the background")
        clock.advance(by: 14)
        expect(store.goneAt.count == 1, "the background pass waits as long as the active one")
        store.notifyChanged()
        clock.advance(by: 1)
        expect(store.goneAt.isEmpty, "a gone item leaves in the background, changes in between or not")
        expect(clock.pendingCount == 0, "nothing left to wait for: no wake-up in the background")

        // Two on their way out: each goes when its own grace is over.
        store.goneAt = [clock.now, clock.now.addingTimeInterval(-60)]
        store.notifyChanged()
        expect(clock.pendingCount == 1, "two gone items share one wake-up")
        let calls = store.expiredCalls
        clock.advance(by: 60)
        expect(store.goneAt.count == 1 && store.expiredCalls == calls + 1, "the older one leaves in one pass")
        clock.advance(by: 60)
        expect(store.goneAt.isEmpty && store.expiredCalls == calls + 2, "the newer one leaves in its own")
        expect(clock.pendingCount == 0, "no wake-up once both are gone")

        // One that goes earlier than the one already waited for moves the wake-up forward.
        store.goneAt = [clock.now]
        store.notifyChanged()
        store.goneAt.append(clock.now.addingTimeInterval(-90))
        store.notifyChanged()
        clock.advance(by: 30)
        expect(store.goneAt.count == 1, "an earlier item moves the wake-up forward")

        // Undone: the item came back, or its tab was opened in a window.
        store.goneAt = []
        store.notifyChanged()
        expect(clock.pendingCount == 0, "nothing waits any more: the wake-up is cancelled")

        // The active app has its own 15 s timer.
        store.goneAt = [clock.now]
        store.notifyChanged()
        active = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 1, "activating swaps the wake-up for the 15 s timer")
        active = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 1, "resigning with an item waiting swaps it back")
        manager.stop()
        expect(clock.pendingCount == 0, "stop cancels the background wake-up")
    }

    @MainActor
    private static func makePluginEntry(id: String = "test.coalesce") throws -> LiveFolderPluginStore.Entry {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-lf-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest = """
        {"id":"\(id)","name":"Test","version":"1.0","apiVersion":1,"entry":"main.js","sessionOrigins":["https://example.com"]}
        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("manifest.json"))
        try Data("".utf8).write(to: dir.appendingPathComponent("main.js"))
        let package = try LiveFolderPluginPackage(directory: dir)
        let presentationJSON = """
        {"folderTitle":"Test","menuTitle":"Test","icon":"icon.svg","filters":[{"id":"open","title":"Open","enabledByDefault":true}],"statusMessages":{}}
        """
        let presentation = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: Data(presentationJSON.utf8))
        return LiveFolderPluginStore.Entry(package: package, presentation: presentation)
    }

    @MainActor
    private static func makePluginLiveFolder(pluginID: String = "test.coalesce", filters: [String] = ["open"]) -> SidebarItem {
        var folder = SidebarItem.folder("PRs", parent: nil)
        var config = LiveFolderPluginConfiguration(id: pluginID, settings: [:], filters: filters, sessionOrigins: ["https://example.com"])
        config.signIn = .init(title: "Sign in", url: "https://example.com/login")
        var live = LiveFolderData()
        live.source = .plugin
        live.plugin = config
        folder.liveFolder = live
        return folder
    }

    @MainActor
    private static func snapshotJSON(itemURL: String, title: String) -> Data {
        let obj: [String: Any] = [
            "items": [["id": itemURL, "url": itemURL, "title": title, "group": "org/repo"]],
            "actions": [],
            "preservedGroups": []
        ]
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    @MainActor
    private static func signInJSON() -> Data {
        Data(#"{"title":"Sign in","url":"https://example.com/login","warning":""}"#.utf8)
    }

    @MainActor
    private static func waitUntil(_ condition: @MainActor () -> Bool, maxTicks: Int = 200) async {
        for _ in 0..<maxTicks {
            if condition() { return }
            await Task.yield()
            await flushMainQueue()
        }
    }

    @MainActor
    private static func settleMainTasks() async {
        for _ in 0..<4 {
            await Task.yield()
            await flushMainQueue()
        }
    }

    @MainActor
    private static func testCoalescedRefreshSurvivesSiblingEditOrDelete() async {
        let entry = try! makePluginEntry()
        let pluginID = entry.package.manifest.id
        defer { try? FileManager.default.removeItem(at: entry.package.directory) }
        let plugins = LiveFolderPluginStore.shared
        defer {
            plugins.entries = [:]
            plugins.enabledIDs = []
            plugins.invokeHandler = nil
            plugins.loaded = false
        }
        plugins.loaded = true
        plugins.entries = [pluginID: entry]
        plugins.enabledIDs = [pluginID]

        // 1. Folder A starts refresh, Folder B coalesces, Folder A is edited -> B succeeds, A re-refreshes.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            let folderA = makePluginLiveFolder(pluginID: pluginID)
            let folderB = makePluginLiveFolder(pluginID: pluginID)
            store.liveFolders = [folderA, folderB]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var refreshCalls = 0
            var gateA: CheckedContinuation<Void, Never>?
            var isCurrentChecks: [Bool] = []
            plugins.invokeHandler = { _, method, input, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                refreshCalls += 1
                if refreshCalls == 1 {
                    await withCheckedContinuation { gateA = $0 }
                    let ok = isCurrent()
                    isCurrentChecks.append(ok)
                    guard ok else { throw LiveFolderPluginError.pluginFailed("network", [:]) }
                    return snapshotJSON(itemURL: "https://example.com/1", title: "One")
                }
                let ok = isCurrent()
                expect(ok, "re-triggered refresh for edited folder A sees current context")
                return snapshotJSON(itemURL: "https://example.com/2", title: "Two")
            }

            manager.refresh(folderA.id)
            await waitUntil { gateA != nil }
            manager.refresh(folderB.id)
            await settleMainTasks()
            expect(manager.refreshing.contains(folderB.id), "folder B is refreshing while coalesced")
            expect(refreshCalls == 1, "folder B coalesces onto folder A's in-flight refresh")

            // Edit folder A (change filters).
            store.updateLiveFolder(folderA.id) { $0.plugin?.filters = ["review"] }
            gateA?.resume()
            gateA = nil

            await waitUntil { !manager.refreshing.contains(folderA.id) && !manager.refreshing.contains(folderB.id) && refreshCalls == 2 }
            expect(isCurrentChecks == [true], "isCurrent stays true when healthy sibling B waits after A is edited")
            expect(store.item(folderB.id)?.liveFolder?.lastError == nil, "healthy sibling B is not poisoned with an error when A is edited")
            expect(manager.diagnostics[folderB.id] == nil, "healthy sibling B records no diagnostics error when A is edited")
            expect(store.item(folderB.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/1"],
                   "healthy sibling B receives the coalesced snapshot")
            expect(store.item(folderA.id)?.liveFolder?.lastError == nil, "edited folder A has no stale error")
            expect(store.item(folderA.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/2"],
                   "edited folder A drops stale snapshot and completes its pending refresh")
            manager.stop()
        }

        // 2. Folder A starts refresh, Folder B coalesces, Folder A is deleted -> B succeeds.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            let folderA = makePluginLiveFolder(pluginID: pluginID)
            let folderB = makePluginLiveFolder(pluginID: pluginID)
            store.liveFolders = [folderA, folderB]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var refreshCalls = 0
            var gate: CheckedContinuation<Void, Never>?
            var isCurrentResult: Bool?
            plugins.invokeHandler = { _, method, _, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                refreshCalls += 1
                await withCheckedContinuation { gate = $0 }
                let ok = isCurrent()
                isCurrentResult = ok
                guard ok else { throw LiveFolderPluginError.pluginFailed("network", [:]) }
                return snapshotJSON(itemURL: "https://example.com/3", title: "Three")
            }

            manager.refresh(folderA.id)
            await waitUntil { gate != nil }
            manager.refresh(folderB.id)
            await settleMainTasks()
            expect(manager.refreshing.contains(folderB.id), "folder B is refreshing before folder A is deleted")
            store.removeLiveFolder(folderA.id)
            gate?.resume()
            gate = nil

            await waitUntil { !manager.refreshing.contains(folderA.id) && !manager.refreshing.contains(folderB.id) }
            expect(refreshCalls == 1, "deleting A while B waits finishes in the single coalesced refresh")
            expect(isCurrentResult == true, "isCurrent stays true when healthy sibling B waits after A is deleted")
            expect(store.item(folderB.id)?.liveFolder?.lastError == nil, "healthy sibling B is not poisoned when A is deleted")
            expect(manager.diagnostics[folderB.id] == nil, "healthy sibling B has no diagnostics when A is deleted")
            expect(store.item(folderB.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/3"],
                   "healthy sibling B receives the snapshot after A is deleted")
            manager.stop()
        }
    }

    @MainActor
    private static func testCoalescedRefreshAbortAndForceEdgeCases() async {
        let entry = try! makePluginEntry()
        let pluginID = entry.package.manifest.id
        defer { try? FileManager.default.removeItem(at: entry.package.directory) }
        let plugins = LiveFolderPluginStore.shared
        defer {
            plugins.entries = [:]
            plugins.enabledIDs = []
            plugins.invokeHandler = nil
            plugins.loaded = false
        }
        plugins.loaded = true
        plugins.entries = [pluginID: entry]
        plugins.enabledIDs = [pluginID]

        // 3. Single folder edited still aborts (isCurrent() == false) and does not record an error.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            let folderA = makePluginLiveFolder(pluginID: pluginID)
            store.liveFolders = [folderA]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var refreshCalls = 0
            var gate: CheckedContinuation<Void, Never>?
            var firstIsCurrent: Bool?
            plugins.invokeHandler = { _, method, _, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                refreshCalls += 1
                if refreshCalls == 1 {
                    await withCheckedContinuation { gate = $0 }
                    let ok = isCurrent()
                    firstIsCurrent = ok
                    guard ok else { throw LiveFolderPluginError.pluginFailed("network", [:]) }
                    return snapshotJSON(itemURL: "https://example.com/bad", title: "Bad")
                }
                return snapshotJSON(itemURL: "https://example.com/good", title: "Good")
            }

            manager.refresh(folderA.id)
            await waitUntil { gate != nil }
            store.liveFolderVersions[folderA.id] = UUID()
            gate?.resume()
            gate = nil

            await waitUntil { refreshCalls == 2 && !manager.refreshing.contains(folderA.id) }
            expect(firstIsCurrent == false, "single edited folder still aborts its stale fetch")
            expect(store.item(folderA.id)?.liveFolder?.lastError == nil, "aborted single folder records no failure")
            expect(store.item(folderA.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/good"],
                   "aborted single folder completes fresh retry")
            manager.stop()
        }

        // 4. Aborted-by-stale-waiters: new waiter does NOT coalesce onto dying task, and A->B->A undo skips error poisoning.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            let folderA = makePluginLiveFolder(pluginID: pluginID)
            let folderB = makePluginLiveFolder(pluginID: pluginID)
            store.liveFolders = [folderA, folderB]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var refreshCalls = 0
            var gate1Start: CheckedContinuation<Void, Never>?
            var gate1Finish: CheckedContinuation<Void, Never>?
            var firstIsCurrent: Bool?
            plugins.invokeHandler = { _, method, _, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                refreshCalls += 1
                if refreshCalls == 1 {
                    await withCheckedContinuation { gate1Start = $0 }
                    firstIsCurrent = isCurrent()
                    await withCheckedContinuation { gate1Finish = $0 }
                    throw LiveFolderPluginError.pluginFailed("network", [:])
                }
                return snapshotJSON(itemURL: "https://example.com/fresh", title: "Fresh")
            }

            manager.refresh(folderA.id)
            await waitUntil { gate1Start != nil }
            // Temporarily invalidate A so isCurrent() returns false and marks the task aborted.
            store.updateLiveFolder(folderA.id) { $0.plugin?.filters = ["temp"] }
            gate1Start?.resume()
            gate1Start = nil
            await waitUntil { gate1Finish != nil }
            expect(firstIsCurrent == false, "refresh aborts once all waiters are stale")

            // Revert A's filters back to original before dying task throws (A->B->A race).
            store.updateLiveFolder(folderA.id) { $0.plugin?.filters = ["open"] }
            // Folder B joins during this window: MUST start a fresh task instead of coalescing onto the aborted one.
            manager.refresh(folderB.id)
            await waitUntil { !manager.refreshing.contains(folderB.id) }
            expect(refreshCalls == 2, "healthy folder B does not coalesce onto an already-aborted refresh")
            expect(store.item(folderB.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/fresh"],
                   "folder B succeeds on its own fresh refresh")

            gate1Finish?.resume()
            gate1Finish = nil
            await waitUntil { !manager.refreshing.contains(folderA.id) && refreshCalls == 3 }
            expect(store.item(folderA.id)?.liveFolder?.lastError == nil, "undo-race folder A is not poisoned by aborted task's error")
            expect(manager.diagnostics[folderA.id] == nil, "undo-race folder A writes no diagnostics from aborted task")
            expect(store.item(folderA.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/fresh"],
                   "undo-race folder A recovers with a fresh refresh")
            manager.stop()
        }

        // 5. Degraded snapshot returned after abort (like github/main.js pageSSO swallowing status 0) is never applied.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            var folderA = makePluginLiveFolder(pluginID: pluginID)
            folderA.liveFolder?.plugin?.snapshot = LiveFolderPluginSnapshot(items: [.init(id: "https://example.com/old", url: "https://example.com/old", title: "Old")])
            store.liveFolders = [folderA]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var refreshCalls = 0
            var gateStart: CheckedContinuation<Void, Never>?
            var gateFinish: CheckedContinuation<Void, Never>?
            plugins.invokeHandler = { _, method, _, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                refreshCalls += 1
                if refreshCalls == 1 {
                    await withCheckedContinuation { gateStart = $0 }
                    _ = isCurrent()
                    await withCheckedContinuation { gateFinish = $0 }
                    return snapshotJSON(itemURL: "https://example.com/degraded", title: "Degraded")
                }
                return snapshotJSON(itemURL: "https://example.com/recovered", title: "Recovered")
            }

            manager.refresh(folderA.id)
            await waitUntil { gateStart != nil }
            store.updateLiveFolder(folderA.id) { $0.plugin?.filters = ["temp"] }
            gateStart?.resume()
            gateStart = nil
            await waitUntil { gateFinish != nil }
            store.updateLiveFolder(folderA.id) { $0.plugin?.filters = ["open"] }
            gateFinish?.resume()
            gateFinish = nil

            await waitUntil { !manager.refreshing.contains(folderA.id) && refreshCalls == 2 }
            expect(store.item(folderA.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/recovered"],
                   "degraded snapshot from an aborted refresh is discarded and re-fetched")
            manager.stop()
        }

        // 6. Plugin disabled mid-flight -> isCurrent returns false and does not poison healthy waiters on re-enable race.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            let folderA = makePluginLiveFolder(pluginID: pluginID)
            let folderB = makePluginLiveFolder(pluginID: pluginID)
            store.liveFolders = [folderA, folderB]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var refreshCalls = 0
            var gateStart: CheckedContinuation<Void, Never>?
            var gateFinish: CheckedContinuation<Void, Never>?
            var isCurrentResult: Bool?
            plugins.invokeHandler = { _, method, _, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                refreshCalls += 1
                if refreshCalls == 1 {
                    await withCheckedContinuation { gateStart = $0 }
                    isCurrentResult = isCurrent()
                    await withCheckedContinuation { gateFinish = $0 }
                    throw LiveFolderPluginError.pluginFailed("network", [:])
                }
                return snapshotJSON(itemURL: "https://example.com/enabled", title: "Enabled")
            }

            manager.refresh(folderA.id)
            await waitUntil { gateStart != nil }
            manager.refresh(folderB.id)
            await settleMainTasks()
            plugins.enabledIDs.remove(pluginID)
            gateStart?.resume()
            gateStart = nil
            await waitUntil { gateFinish != nil }
            expect(isCurrentResult == false, "isCurrent returns false when plugin is disabled mid-flight")

            plugins.enabledIDs.insert(pluginID)
            gateFinish?.resume()
            gateFinish = nil
            await waitUntil { !manager.refreshing.contains(folderA.id) && !manager.refreshing.contains(folderB.id) && refreshCalls >= 2 }
            expect(store.item(folderA.id)?.liveFolder?.lastError == nil, "folder A is not poisoned after plugin disable abort")
            expect(store.item(folderB.id)?.liveFolder?.lastError == nil, "folder B is not poisoned after plugin disable abort")
            expect(manager.diagnostics[folderA.id] == nil && manager.diagnostics[folderB.id] == nil,
                   "neither folder records diagnostics after plugin disable abort")
            manager.stop()
        }

        // 7. Real network error still propagates to all healthy waiters.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            let folderA = makePluginLiveFolder(pluginID: pluginID)
            let folderB = makePluginLiveFolder(pluginID: pluginID)
            store.liveFolders = [folderA, folderB]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var gate: CheckedContinuation<Void, Never>?
            var isCurrentResult: Bool?
            plugins.invokeHandler = { _, method, _, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                await withCheckedContinuation { gate = $0 }
                isCurrentResult = isCurrent()
                throw LiveFolderPluginError.pluginFailed("network", [:])
            }

            manager.refresh(folderA.id)
            await waitUntil { gate != nil }
            manager.refresh(folderB.id)
            await settleMainTasks()
            gate?.resume()
            gate = nil
            await waitUntil { !manager.refreshing.contains(folderA.id) && !manager.refreshing.contains(folderB.id) }
            expect(isCurrentResult == true, "real failure occurs while waiters are current")
            expect(store.item(folderA.id)?.liveFolder?.lastError == .network, "real network error still propagates to folder A")
            expect(store.item(folderB.id)?.liveFolder?.lastError == .network, "real network error still propagates to folder B")
            expect(manager.diagnostics[folderA.id] != nil && manager.diagnostics[folderB.id] != nil,
                   "real network error records diagnostics for healthy waiters")
            manager.stop()
        }

        // 8. force: true replaces inFlightRefreshes[key]; old task finishing does NOT clobber the forced task.
        do {
            let clock = ManualScheduler()
            let store = SidebarStore(clock: clock)
            let folderA = makePluginLiveFolder(pluginID: pluginID)
            let folderB = makePluginLiveFolder(pluginID: pluginID)
            let folderC = makePluginLiveFolder(pluginID: pluginID)
            let folderD = makePluginLiveFolder(pluginID: pluginID)
            store.liveFolders = [folderA, folderB, folderC, folderD]
            let manager = LiveFolderManager()
            manager.isAppActive = { false }
            manager.start(store: store)
            await flushMainQueue()

            var refreshCalls = 0
            var gate1: CheckedContinuation<Void, Never>?
            var gate2: CheckedContinuation<Void, Never>?
            plugins.invokeHandler = { _, method, _, isCurrent in
                guard method == "refresh" else { return method == "signIn" ? signInJSON() : Data() }
                refreshCalls += 1
                let call = refreshCalls
                if call == 1 {
                    await withCheckedContinuation { gate1 = $0 }
                    _ = isCurrent()
                    return snapshotJSON(itemURL: "https://example.com/r1", title: "R1")
                } else if call == 2 {
                    await withCheckedContinuation { gate2 = $0 }
                    _ = isCurrent()
                    return snapshotJSON(itemURL: "https://example.com/r2", title: "R2")
                }
                return snapshotJSON(itemURL: "https://example.com/r3", title: "R3")
            }

            manager.refresh(folderA.id)
            await waitUntil { gate1 != nil }
            manager.refresh(folderB.id, force: true)
            await waitUntil { gate2 != nil }
            expect(refreshCalls == 2, "force refresh starts a second in-flight refresh")

            // Old R1 finishes while forced R2 is still running.
            gate1?.resume()
            gate1 = nil
            await waitUntil { !manager.refreshing.contains(folderA.id) }
            expect(store.item(folderA.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/r1"],
                   "folder A finishes with R1")

            // Folder C joins: must coalesce onto R2 (not start R3).
            manager.refresh(folderC.id)
            await settleMainTasks()
            expect(manager.refreshing.contains(folderC.id), "folder C is refreshing while coalesced onto forced R2")
            expect(refreshCalls == 2, "finishing R1 does not clobber forced R2 in inFlightRefreshes")

            gate2?.resume()
            gate2 = nil
            await waitUntil { !manager.refreshing.contains(folderB.id) && !manager.refreshing.contains(folderC.id) }
            expect(store.item(folderB.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/r2"],
                   "folder B finishes with R2")
            expect(store.item(folderC.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/r2"],
                   "folder C coalesced onto R2")

            // After R2 finishes, folder D starts a fresh R3 (no stale entry left behind).
            manager.refresh(folderD.id)
            await waitUntil { !manager.refreshing.contains(folderD.id) && refreshCalls == 3 }
            expect(refreshCalls == 3, "completed R2 clears inFlightRefreshes cleanly")
            expect(store.item(folderD.id)?.liveFolder?.plugin?.snapshot?.items.map(\.url) == ["https://example.com/r3"],
                   "folder D finishes with fresh R3")
            manager.stop()
        }
    }

    @MainActor
    private static func testSoftwareUpdaterBundleCheckTimerLifecycle() async {
        let clock = ManualScheduler()
        let updater = SoftwareUpdater()
        let version = InstalledBundle.Version(short: "0.1.99", build: "202612200000")
        var active = true

        // 1. Launch active with running bundle -> 30 s timer starts.
        updater.watchInstalledBundle(clock: clock, running: version, isActive: { active })
        expect(clock.pendingCount == 1, "SoftwareUpdater starts 30 s bundle check timer while active")

        // 2. Resign active -> timer cancels.
        active = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 0, "didResignActive pauses SoftwareUpdater bundle check timer")

        // 3. Become active -> timer resumes.
        active = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 1, "didBecomeActive resumes SoftwareUpdater bundle check timer")

        // 4. Launch inactive -> no timer until activation.
        let backgroundUpdater = SoftwareUpdater()
        var bgActive = false
        backgroundUpdater.watchInstalledBundle(clock: clock, running: version, isActive: { bgActive })
        expect(clock.pendingCount == 1, "inactive updater does not schedule a timer")
        bgActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 2, "inactive updater schedules timer on activation")

        // 5. Missing running bundle -> cancels existing timer and stays idle even on activation.
        updater.watchInstalledBundle(clock: clock, running: nil, isActive: { true })
        backgroundUpdater.watchInstalledBundle(clock: clock, running: nil, isActive: { true })
        expect(clock.pendingCount == 0, "nil runningBundle cancels bundle check timers")
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await flushMainQueue()
        expect(clock.pendingCount == 0, "nil runningBundle schedules nothing on activation")
    }

    @MainActor
    private static func testSoftwareUpdaterPrepareLaunchFlags() {
        let updater = SoftwareUpdater()
        setenv("CRA_TEST_AUTO_UPDATE_LAUNCH", "1", 1)
        defer { unsetenv("CRA_TEST_AUTO_UPDATE_LAUNCH") }
        updater.prepareLaunchFlags()
        expect(updater.launchedByAutoUpdate, "prepareLaunchFlags detects automatic update launch flag")
        unsetenv("CRA_TEST_AUTO_UPDATE_LAUNCH")
        updater.prepareLaunchFlags()
        expect(updater.launchedByAutoUpdate, "prepareLaunchFlags is idempotent on repeated calls")
    }

    @MainActor
    private static func testTranslatedSitePromptsResetCoversContainers() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-translate-reset-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        let regular = BrowserProfile(id: UUID(), name: "Work")
        let regularPath = AppPaths.chromiumCache.appendingPathComponent(regular.directoryName, isDirectory: true).path
        let loadedContainer = root.appendingPathComponent("Container Loaded", isDirectory: true).path
        let loadingContainer = root.appendingPathComponent("Container Loading", isDirectory: true).path
        let unloadedContainerURL = root.appendingPathComponent("Container Unloaded", isDirectory: true)
        let unloadedContainer = unloadedContainerURL.path
        try! FileManager.default.createDirectory(at: unloadedContainerURL, withIntermediateDirectories: true)
        let prefsFile = unloadedContainerURL.appendingPathComponent("Preferences")
        let initialPrefs = #"{"profile":{"name":"Shopping"},"translate":{"enabled":true},"translate_site_blocklist_with_time":{"example.net":"13345678901234567"},"translate_blocked_languages":["en","de"]}"#
        try! Data(initialPrefs.utf8).write(to: prefsFile)

        store.profiles = [regular]
        store.chromiumProfilePaths = [nil, regularPath, loadedContainer, loadingContainer, unloadedContainer]

        let savedLoaded = CraEngineRuntime.loadedProfiles
        let savedLoading = CraEngineRuntime.loadingProfiles
        let savedPrefs = CraEngineRuntime.prefs
        defer {
            CraEngineRuntime.loadedProfiles = savedLoaded
            CraEngineRuntime.loadingProfiles = savedLoading
            CraEngineRuntime.prefs = savedPrefs
        }

        let seeded: [String: String] = [
            "translate_site_blocklist_with_time": #"{"example.com":"13345678901234567"}"#,
            "translate_blocked_languages": #"["en","fr"]"#,
        ]
        CraEngineRuntime.loadedProfiles = ["Default", regularPath, loadedContainer]
        CraEngineRuntime.loadingProfiles = [loadingContainer]
        CraEngineRuntime.prefs = [
            "Default": seeded,
            regularPath: seeded,
            loadedContainer: seeded,
            loadingContainer: seeded,
        ]
        CraEngineRuntime.resetRecorder()

        let firstReached = TranslatedSitePrompts.reset(store: store)
        expect(firstReached == 4, "reset reaches Default, regular profile, loaded container, and unloaded container file (got \(firstReached))")
        for key in ["Default", regularPath, loadedContainer] {
            for pref in TranslateReset.preferences {
                expect(CraEngineRuntime.prefs[key]?[pref] == nil, "\(key) cleared \(pref)")
            }
        }
        expect(CraEngineRuntime.prefs[loadingContainer]?["translate_site_blocklist_with_time"] != nil,
               "loading container waits for ProfileLoads before resetting")

        let diskAfterFirst = try! JSONSerialization.jsonObject(with: Data(contentsOf: prefsFile)) as! [String: Any]
        for pref in TranslateReset.preferences {
            expect(diskAfterFirst[pref] == nil, "unloaded container Preferences cleared \(pref)")
        }
        expect((diskAfterFirst["translate"] as? [String: Any])?["enabled"] as? Bool == true,
               "unloaded container keeps translate.enabled")
        expect((diskAfterFirst["profile"] as? [String: Any])?["name"] as? String == "Shopping",
               "unloaded container keeps unrelated profile prefs")

        CraEngineRuntime.fireProfileLoaded(loadingContainer)
        for pref in TranslateReset.preferences {
            expect(CraEngineRuntime.prefs[loadingContainer]?[pref] == nil, "loading container cleared \(pref) once loaded")
        }

        let secondReached = TranslatedSitePrompts.reset(store: store)
        expect(secondReached == 4, "repeat reset reaches 4 loaded profiles and skips already-clean unloaded file (got \(secondReached))")
    }
}
