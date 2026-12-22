import Foundation

/// What a running Cra is made of, built once: the clock, the feature flags and the store on
/// the data folder's files (CRA_DATA_DIR for a test instance). AppDelegate builds it at launch;
/// a test host builds the same graph with a manual clock (Tests/StoreTests.swift), so timed
/// work is tried on the code that ships rather than on a copy of it.
@MainActor
final class AppComposition {
    let clock: Scheduler
    let flags: FeatureFlags
    let store: SidebarStore
    /// Settings ▸ General ▸ Sync, on the same clock as the store.
    let sync: SettingsSyncService
    private var periodic: [ScheduledWork] = []

    init(clock: Scheduler? = nil, flags: FeatureFlags = .current, deferSecondaryLoad: Bool = false) {
        self.clock = clock ?? LiveScheduler.shared
        self.flags = flags
        store = SidebarStore(clock: self.clock, deferSecondaryLoad: deferSecondaryLoad)
        sync = SettingsSyncService(store: store, clock: self.clock)
    }

    /// Arc archives on a 30-minute pass; tab freezing and sleeping look every minute. `sleepTabs` reaches
    /// the windows' browser managers, which the composition does not own.
    static let autoArchiveInterval: TimeInterval = 1800
    static let tabSleepInterval = TabSleepPolicy.passInterval
    /// Arc's timeToFreezeTab: a page out of sight 30 minutes is voted to freeze.
    static let tabFreezeAfter: TimeInterval = 30 * 60

    /// `autoArchived`: how many tabs each archive pass sent to the Archive, the launch's pass first.
    func startPeriodicWork(autoArchived: @escaping @MainActor (Int) -> Void = { _ in }, sleepTabs: @escaping @MainActor () -> Void) {
        periodic.forEach { $0.cancel() }
        autoArchived(store.runAutoArchive())
        periodic = [
            clock.every(Self.autoArchiveInterval) { [weak self] in
                guard let self else { return }
                autoArchived(store.runAutoArchive())
            },
            clock.every(Self.tabSleepInterval) { sleepTabs() },
        ]
    }
}
