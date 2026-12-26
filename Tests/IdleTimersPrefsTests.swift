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
    }

    let clock: Scheduler
    var settings = AppSettings()
    var chromiumProfilePaths: [String?] = [nil]
    var liveFolders: [SidebarItem] = []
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
    func liveRequestContext(_ id: UUID) -> LiveRequestContext? { nil }
    func liveRepositories(_ id: UUID, fetched: [String]? = nil) -> [String] { [] }
    func updateLiveFolder(_ id: UUID, _ change: (inout LiveFolderData) -> Void) {}
    func applyPluginResults(_ snapshot: LiveFolderPluginSnapshot, to id: UUID, context: LiveRequestContext) {}
    func applyLiveFailure(_ error: LiveFolderError, to id: UUID, context: LiveRequestContext) {}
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

    func reload() async { loaded = true }
    func isEnabled(_ id: String) -> Bool { false }
    func origins(_ configuration: LiveFolderPluginConfiguration, _ package: LiveFolderPluginPackage) throws -> [LiveFolderSessionOrigin] { [] }
    func invoke(_ package: LiveFolderPluginPackage, method: String, input: Data,
                origins: [LiveFolderSessionOrigin], profile: String?,
                isCurrent: @escaping @MainActor () -> Bool = { true }) async throws -> Data {
        Data()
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
        await testSoftwareUpdaterBundleCheckTimerLifecycle()
        testSoftwareUpdaterPrepareLaunchFlags()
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
}
