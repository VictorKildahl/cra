import AppKit
import IOKit.pwr_mgt
import Observation
import Sparkle

/// Arc's SoftwareUpdaterClient, rebuilt from the same parts (docs/arc-reverse-engineering.md,
/// "Software updates"): Sparkle 2 with an EdDSA-signed appcast, checked every 8 hours,
/// downloaded in the background and installed when Cra quits. A custom user driver
/// replaces Sparkle's windows with the updater window (Check for Updates…) and the
/// sidebar banners, and a downloaded update installs itself once the user is away, the
/// way Arc's auto-update restarts Arc.
@MainActor
@Observable
final class SoftwareUpdater: NSObject {
    private(set) var phase: Phase = .idle

    /// Downloaded and waiting for a restart: "An update is ready!" in the sidebar.
    private(set) var readyRelease: Release?

    /// Found by a background check while automatic updates are off.
    private(set) var foundRelease: Release?

    /// The first launch after an update: "Cra Updated!" with See What's New.
    private(set) var updatedTo: String? {
        // The card's rows are settled when it appears, so a click on Star on GitHub saves the
        // answer without the row leaving the card under the pointer.
        didSet { if updatedTo != nil, oldValue == nil { updatedRows = UpdatedCardRow.rows(app?.store.settings ?? AppSettings()) } }
    }

    /// The "Cra updated!" card's rows (UpdatedCardRow.rows).
    private(set) var updatedRows: [UpdatedCardRow] = UpdatedCardRow.allCases

    /// The close button on a banner hides it until the next launch (Arc counts these in
    /// autoUpdateBannerDismissalCount).
    var bannerDismissed = false

    /// Arc's "Automatically update my Arc" (Dia: "Automatically update Dia"): download in
    /// the background and restart while the user is away. Off, a found update only shows a
    /// banner. Stored by Sparkle as SUAutomaticallyUpdate.
    var automaticallyUpdates = true {
        didSet { updater?.automaticallyDownloadsUpdates = automaticallyUpdates }
    }

    private(set) var isAvailable = false

    /// New or Stable (GitHub #476), each Mac's own, kept beside Sparkle's settings. A change takes effect at the next
    /// check, which Sparkle moves up to a moment from now.
    var channel = UpdateChannel(stored: UserDefaults.standard.string(forKey: Keys.channel)) {
        didSet {
            guard channel != oldValue else { return }
            UserDefaults.standard.set(channel.rawValue, forKey: Keys.channel)
            CraLog.note("update channel \(channel.rawValue), feed \(feedURL ?? "none")")
            updater?.resetUpdateCycleAfterShortDelay()
            lookUpStable()
        }
    }

    /// The Stable release while it is older than this build. Sparkle never installs an older version, so a Mac that
    /// switched to Stable stays where it is until Stable passes it, and Settings offers Stable's disk image instead.
    private(set) var olderStable: AppcastRelease?

    /// This launch came from an automatic restart, so it should not take focus.
    private(set) var launchedByAutoUpdate = false

    @ObservationIgnored private var updater: SPUUpdater?

    @ObservationIgnored private weak var app: AppDelegate?

    @ObservationIgnored private var window: UpdaterWindowController?

    @ObservationIgnored private var installNow: (() -> Void)?

    @ObservationIgnored private var choiceReply: ((SPUUserUpdateChoice) -> Void)?

    @ObservationIgnored private var cancellation: (() -> Void)?

    @ObservationIgnored private var acknowledgement: (() -> Void)?

    @ObservationIgnored private var autoRestartTimer: ScheduledWork?

    @ObservationIgnored private var inactiveSince: Date?

    /// The last release Sparkle offered, so a staged copy of it can be found (showReady has no item).
    private(set) var offeredRelease: Release?

    @ObservationIgnored private lazy var prewarmer = UpdatePrewarmer(clock: app?.composition.clock ?? LiveScheduler.shared)

    // MARK: Cra.app replaced while it runs

    /// The version of the Cra.app on disk once it is another build than this running copy (InstalledBundle):
    /// `brew upgrade --greedy` or a copy put over it. Its banner says "An update is ready!", as for Sparkle's.
    private(set) var replacedBy: String?

    /// This copy's version, read before anything could replace the bundle.
    @ObservationIgnored private var runningBundle: InstalledBundle.Version?

    @ObservationIgnored private var bundleCheck: ScheduledWork?

    @ObservationIgnored private var bundleCheckClock: Scheduler?

    @ObservationIgnored private var bundleCheckIsActive: @MainActor () -> Bool = { NSApp?.isActive ?? false }

    @ObservationIgnored private var bundleObservers: [NSObjectProtocol] = []

    /// "Downloads in progress" is up for Install and Relaunch.
    @ObservationIgnored private var askingAboutDownloads = false
    @ObservationIgnored private var launchFlagsPrepared = false
}

extension SoftwareUpdater {
    static let shared = SoftwareUpdater()

    struct Release: Equatable {
        var version: String
        var build: String
        var notesHTML: String?

        init(version: String, build: String) {
            self.version = version
            self.build = build
        }

        init(_ item: SUAppcastItem) {
            version = item.displayVersionString
            build = item.versionString
            notesHTML = item.itemDescription
        }
    }

    /// What the updater window shows (Arc's UpdaterWindowView).
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case found(Release, downloaded: Bool)
        case downloading(received: UInt64, expected: UInt64)
        case extracting
        case readyToInstall
        case installing
        case failed(String)
    }

    func debugUpdated(_ v: String?) { updatedTo = v }

    /// Shows the "An update is ready!" banner for `version` (screenshots, cra://debug?bannerReady=).
    func debugReady(_ version: String?) { readyRelease = version.map { Release(version: $0, build: $0) } }

    /// Shows "New Cra Version Available" for `version` as a scheduled check found it, with no answer for Sparkle
    /// pending, as after Sparkle ended its session (dismissUpdateInstallation): cra://debug?bannerFound= (#2002).
    func debugFound(_ version: String?) { foundRelease = version.map { Release(version: $0, build: $0) } }

    /// What the "ready" banner says, and the toast says for a window whose sidebar is hidden.
    var notice: UpdateNotice? {
        UpdateNotice.current(ready: readyRelease?.version ?? replacedBy, found: foundRelease?.version, dismissed: bannerDismissed)
    }

    /// Clicking the banner, or the toast's button: restart into it, or show the found update.
    func act(on notice: UpdateNotice) {
        switch notice {
        case .ready where readyRelease == nil && replacedBy != nil:
            // Cra.app on disk is already the new one: starting it again is the whole update.
            app?.relaunch()
        case .ready: installAndRelaunch()
        case .available: showFoundUpdate()
        }
    }

    /// Settings ▸ Advanced, next to Check for Updates: when Sparkle last looked.
    var lastCheckSummary: String {
        guard isAvailable else { return L10n.tr("Development builds don’t update.") }
        guard let date = updater?.lastUpdateCheckDate else { return L10n.tr("Not checked yet.") }
        return L10n.tr("Last checked \(L10n.ago(date)).")
    }

    /// What's new on the "Cra updated!" card, tagged so the site can count visits from it.
    static let releaseNotesURL = UpdatedCardRow.whatsNew.url

    static let downloadURL = "https://github.com/crabrowser/cra/releases/latest"

    private enum Keys {
        static let pendingBuild = "updateSummaryPendingBuild"
        static let autoRelaunch = "automaticUpdateWillRelaunchApp"
        static let channel = "updateChannel"
    }

    /// Arc's feed override: a feed URL for testing (e.g. a local appcast).
    private var feedOverride: String? { ProcessInfo.processInfo.environment["CRA_UPDATE_FEED"] }

    /// The feed this Mac's channel reads: the build's own (or the test's), or Stable's beside it.
    private var feedURL: String? {
        (feedOverride ?? Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String).map(channel.feedURL(from:))
    }

    /// Reads the Stable feed for Settings while this Mac is on Stable.
    func lookUpStable() {
        guard channel == .stable, let feed = feedURL, let url = URL(string: feed) else {
            olderStable = nil
            return
        }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        Task { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let stable = AppcastRelease.parse(data).first
            guard let self, self.channel == .stable else { return }
            self.olderStable = stable.flatMap { $0.isOlder(than: build) ? $0 : nil }
            CraLog.note("stable release \(stable?.version ?? "none"), older than this build: \(self.olderStable == nil ? "no" : "yes")")
        }
    }

    /// Shortens every wait of the automatic restart to this many seconds, for testing.
    private var quickRestart: TimeInterval? { ProcessInfo.processInfo.environment["CRA_UPDATE_IDLE_SECONDS"].flatMap(TimeInterval.init) }

    func prepareLaunchFlags() {
        guard !launchFlagsPrepared else { return }
        launchFlagsPrepared = true
        let d = UserDefaults.standard
        launchedByAutoUpdate = d.bool(forKey: Keys.autoRelaunch)
            || ProcessInfo.processInfo.environment["CRA_TEST_AUTO_UPDATE_LAUNCH"] == "1"
        d.removeObject(forKey: Keys.autoRelaunch)
        if let build = d.string(forKey: Keys.pendingBuild) {
            d.removeObject(forKey: Keys.pendingBuild)
            if build == Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                updatedTo = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            }
        }
    }

    func start(app: AppDelegate) {
        self.app = app
        prepareLaunchFlags()
        watchInstalledBundle(clock: app.composition.clock)
        // Dev builds carry no feed (scripts/build.sh drops SUFeedURL outside releases), so they
        // never replace themselves with a release.
        guard !ProcessInfo.processInfo.arguments.contains("--disable-software-updater"),
              feedOverride != nil || Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let u = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do {
            try u.start()
        } catch {
            NSLog("Cra: software updater did not start: %@", error.localizedDescription)
            return
        }
        updater = u
        isAvailable = true
        automaticallyUpdates = u.automaticallyDownloadsUpdates
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.inactiveSince = Date() }
        }
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.inactiveSince = nil }
        }
        if !NSApp.isActive { inactiveSince = Date() }
    }

    /// Development builds too: scripts/build.sh replaces build/Cra.app under a running copy the same way.
    private func watchInstalledBundle(clock: Scheduler) {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String).flatMap { short in
            (info?["CFBundleVersion"] as? String).map { InstalledBundle.Version(short: short, build: $0) }
        }
        watchInstalledBundle(clock: clock, running: version)
    }

    func watchInstalledBundle(clock: Scheduler, running: InstalledBundle.Version?,
                              isActive: @escaping @MainActor () -> Bool = { NSApp?.isActive ?? false }) {
        bundleObservers.forEach(NotificationCenter.default.removeObserver)
        bundleObservers.removeAll()
        bundleCheck?.cancel()
        bundleCheck = nil
        runningBundle = running
        bundleCheckClock = clock
        bundleCheckIsActive = isActive
        guard runningBundle != nil else { return }
        updateBundleCheckTimer(active: isActive())
        let nc = NotificationCenter.default
        bundleObservers = [
            nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateBundleCheckTimer(active: true)
                    self?.checkInstalledBundle()
                }
            },
            nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateBundleCheckTimer(active: false) }
            },
        ]
    }

    private func updateBundleCheckTimer(active: Bool) {
        if active {
            guard bundleCheck == nil, runningBundle != nil, let clock = bundleCheckClock else { return }
            bundleCheck = clock.every(30) { [weak self] in
                guard let self, self.bundleCheckIsActive() else { return }
                self.checkInstalledBundle()
            }
        } else {
            bundleCheck?.cancel()
            bundleCheck = nil
        }
    }

    /// Reads Cra.app's Info.plist on disk: every 30 s while active, when Cra comes forward, and at once when a page's
    /// process ended (PerfEngine): one that can't start is how a replaced bundle shows itself first.
    func checkInstalledBundle() {
        guard let runningBundle else { return }
        let plist = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let onDisk = (try? Data(contentsOf: plist)).flatMap(InstalledBundle.Version.init(infoPlist:))
            let version = InstalledBundle.replacement(running: runningBundle, onDisk: onDisk)
            DispatchQueue.main.async {
                guard let self, version != self.replacedBy else { return }
                self.replacedBy = version
                if let version {
                    CraLog.note("updater: Cra.app on disk is \(version) (\(onDisk?.build ?? "")), not this copy; restart offered")
                }
            }
        }
    }

    // MARK: Actions

    @objc func checkForUpdates(_ sender: Any?) {
        // A downloaded update is one click from installing; Sparkle would only resume it.
        if readyRelease != nil {
            phase = .readyToInstall
            showWindow()
            return
        }
        if case .found = phase, choiceReply != nil {
            showWindow()
            return
        }
        updater?.checkForUpdates()
    }

    /// Install and Relaunch asks before cancelling a running download (#272); the `downloadGuards`
    /// readout reads it too (#491).
    var relaunchAsksAboutDownloads: Bool { DownloadHistory.shared.hasRunningDownloads }

    /// Restart into the downloaded update (the banner, Install and Relaunch).
    func installAndRelaunch() {
        // The restart would cancel a running download: ask first, as quitting does (#272). The
        // automatic restart never gets here while one runs (autoUpdateBlocker).
        var restarts = installNow != nil || phase == .readyToInstall
        if case .found(_, downloaded: true) = phase { restarts = true }
        guard restarts, relaunchAsksAboutDownloads else { return restartIntoUpdate() }
        // Asked once the click that got here is over. Inside the updater window's SwiftUI button action, the
        // question's own SwiftUI buttons took no click until that action returned, which it never did while the
        // question waited: neither answer did anything (X, 17 Nov 2026).
        guard !askingAboutDownloads else { return }
        askingAboutDownloads = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let restart = app?.confirmQuitCancellingDownloads() == true
            askingAboutDownloads = false
            if restart { restartIntoUpdate() }
        }
    }

    private func restartIntoUpdate() {
        if let reply = choiceReply {
            choiceReply = nil
            switch phase {
            case .readyToInstall, .found(_, downloaded: true): app?.prepareForUpdateRelaunch()
            default: break  // .install on an update that isn't downloaded starts the download
            }
            reply(.install)
        } else if let install = installNow {
            // Sparkle accepts the block again if the quit gets cancelled (a page's beforeunload).
            phase = .installing
            app?.prepareForUpdateRelaunch()
            install()
        }
    }

    /// The banner for an update found while automatic updates are off.
    func showFoundUpdate() {
        guard let r = foundRelease else { return }
        phase = .found(r, downloaded: false)
        showWindow()
    }

    /// Later, Cancel, Close and the window's close button.
    func dismissWindowAction(closeWindow: Bool = true) {
        if let reply = choiceReply {
            choiceReply = nil
            foundRelease = nil
            reply(.dismiss)
        }
        cancellation?()
        cancellation = nil
        acknowledgement?()
        acknowledgement = nil
        if readyRelease == nil { phase = .idle }
        if closeWindow { window?.close() }
    }

    /// The banner's close button. A found update is answered "later" so Sparkle goes back
    /// to its schedule; the others hide until the next launch. The found one goes whether or
    /// not Sparkle still waits for that answer: once its session was over there was nothing to
    /// answer, and the banner couldn't be dismissed (#2002).
    func dismissBanner() {
        if readyRelease != nil {
            bannerDismissed = true
        } else if foundRelease != nil {
            dismissWindowAction()
            foundRelease = nil
        } else {
            updatedTo = nil
        }
    }

    /// The updated banner's "Sponsor Cra" row (Arc's "Gift Arc").
    func openSponsors() {
        openCardRow(.sponsor)
    }

    /// The updated banner's "Star on GitHub" row (in Arc's referral row's place). Once clicked
    /// it doesn't come back on later updates.
    func openRepository() {
        app?.store.settings.answerStarRow()
        openCardRow(.star)
    }

    /// The updated banner's "What's new" row. The card stays so Sponsor Cra is still there
    /// after reading; only its ✕ (or the next launch) puts it away.
    func openReleaseNotes() {
        openCardRow(.whatsNew)
    }

    /// A card row's page in a new tab, through Air Traffic Control (#1334): a route to a space opens it there and
    /// the window goes along, as for a URL typed in ⌘T; otherwise the space in use, where a redirect to a routed
    /// address (the site's go/ links on to GitHub) moves it as it moves a link from another app.
    private func openCardRow(_ row: UpdatedCardRow) {
        guard let app else { return }
        let store = app.store
        if let space = row.routedSpace(store.settings), store.space(space) != nil, !store.isStandalone(space: space) {
            let window = app.useNormalWindow(forSpace: space)
            store.createTab(url: row.url, in: space, select: true, window: window.windowID)
            CraLog.note("updated card link: \(row.url) opens in its route's space \(store.space(space)?.title ?? "?")")
        } else {
            let window = app.useNormalWindow()
            let tab = store.createTab(url: row.url, select: true, window: window.windowID)
            window.browsers.beginRedirectRouting(for: tab.id, space: store.focusedSpaceID(window: window.windowID))
        }
        app.main.showWindow(nil)
    }

    func openDownloadPage() {
        dismissWindowAction()
        if let u = URL(string: Self.downloadURL) { NSWorkspace.shared.open(u) }
    }

    private func showWindow() {
        if window == nil { window = UpdaterWindowController(updater: self) }
        window?.showWindow(nil)
        window?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// `cra://debug?updaterRelaunch=<button>`: the updater window at Ready to Install, its Install and Relaunch
    /// clicked the way a person's click arrives (an event through the window, so through SwiftUI's button), and once
    /// "Downloads in progress" asks, `button` clicked the same way. Logs the window the question hangs from and
    /// whether the answer got through (X, 17 Nov 2026: over the updater window neither button answered).
    /// `cra://debug?updaterOffer=<label>&phase=offer|checking`: the updater window offering a release whose appcast
    /// carries its notes (no request leaves the Mac), or checking, then "updater window <label>: <w>x<h> <phase>"
    /// once SwiftUI has sized it, and the window closed. The offer has Arc's changelog column beside the
    /// controls; every other state stays the 270 pt column (#1890).
    func debugUpdaterWindow(label: String, offer: Bool) {
        if offer {
            var release = Release(version: "9.9.9", build: "999999999999")
            release.notesHTML = "<ul><li>One change</li><li>Another change</li></ul>"
            offeredRelease = release
            phase = .found(release, downloaded: false)
        } else {
            phase = .checking
        }
        showWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, let w = window?.window else { CraLog.note("updater window \(label): none"); return }
            CraLog.note("updater window \(label): \(Int(w.frame.width))x\(Int(w.frame.height)) \(offer ? "offer" : "checking")")
            phase = .idle
            offeredRelease = nil
            window?.close()
        }
    }

    /// `cra://debug?updaterPlace=<label>`: the updater window opened, grown by the offer's notes column, dragged by 60
    /// and 40 pt, back to one column, and opened again. After each step it logs "updater place <label>: <step>, <x>,<y>
    /// from the browser window's middle" (#2749).
    func debugUpdaterPlace(label: String) {
        var release = Release(version: "9.9.9", build: "999999999999")
        release.notesHTML = "<ul><li>One change</li></ul>"
        let steps: [(String, () -> Void)] = [
            ("opened", { [weak self] in self?.phase = .checking; self?.showWindow() }),
            ("grown", { [weak self] in self?.phase = .found(release, downloaded: false) }),
            ("dragged", { [weak self] in
                guard let w = self?.window?.window else { return }
                w.setFrameOrigin(NSPoint(x: w.frame.minX + 60, y: w.frame.minY + 40))
            }),
            ("shown while open", { [weak self] in self?.showWindow() }),
            ("shrunk", { [weak self] in self?.phase = .checking }),
            ("opened again", { [weak self] in self?.window?.close(); self?.phase = .checking; self?.showWindow() }),
        ]
        func run(_ i: Int) {
            guard i < steps.count else { phase = .idle; window?.close(); return }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                CraLog.note("updater place \(label): \(steps[i].0), \(self?.window?.placeReadout ?? "no window")")
                run(i + 1)
            }
        }
        run(0)
    }

    func debugRelaunchClick(answer: String) {
        let label = "updater relaunch \(answer)"
        phase = .readyToInstall
        showWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let w = self?.window?.window, DialogClick.post("Install and Relaunch", in: w) else {
                CraLog.note("\(label): no Install and Relaunch button"); return
            }
            // Timers in the common modes run inside the question's modal loop too.
            let started = Date()
            let poll = Timer(timeInterval: 0.25, repeats: true) { timer in
                MainActor.assumeIsolated {
                    guard let dialog = AppDialog.presented, dialog.title == L10n.tr("Downloads in progress"), let panel = dialog.window else {
                        if Date().timeIntervalSince(started) > 5 { timer.invalidate(); CraLog.note("\(label): no question") }
                        return
                    }
                    timer.invalidate()
                    let parent = panel.sheetParent
                    let over = parent === w ? "the updater window" : parent == nil ? "no window" : "a browser window"
                    let fits = (parent?.frame.width ?? 0) >= panel.frame.width ? "fits" : "hangs off it"
                    // A button SwiftUI never laid out has no frame to click: the question can't be answered either.
                    let clicked = DialogClick.post(answer, in: panel)
                    let check = Timer(timeInterval: 1.5, repeats: false) { _ in
                        MainActor.assumeIsolated {
                            let answered = !dialog.isShowing
                            CraLog.note("\(label): asked over \(over) (\(fits)), \(answered ? "answered" : clicked ? "not answered" : "not answered, its buttons never laid out")")
                            // Not answered: closed the way Esc closes it, so the run goes on.
                            if !answered, let cancel = dialog.actions.cancelIndex { dialog.select(cancel) }
                        }
                    }
                    RunLoop.main.add(check, forMode: .common)
                }
            }
            RunLoop.main.add(poll, forMode: .common)
        }
    }

    func windowDidClose() {
        switch phase {
        case .checking, .upToDate, .found, .failed, .downloading: dismissWindowAction(closeWindow: false)
        default: break
        }
    }

    // MARK: Automatic restart

    /// Arc restarts into a downloaded update by itself (auto_update_queued, time_since_last_active,
    /// ignore_user_idle, active_tabs_blocked_update, window_dialog_sheet_visible). Its timing comes
    /// from remote flags (auto-update-inactivity-delay-in-seconds, auto-update-required-idle-
    /// duration-in-seconds); Cra waits until the user is away: Cra in the background for 10
    /// minutes and no input for 2, or no input at all for 30.
    private func scheduleAutoRestart() {
        autoRestartTimer?.cancel()
        autoRestartTimer = (app?.composition.clock ?? LiveScheduler.shared).every(max(1, min(60, quickRestart ?? 60))) { [weak self] in
            self?.considerAutoRestart()
        }
    }

    private func considerAutoRestart() {
        guard automaticallyUpdates, installNow != nil, let app else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let background = inactiveSince.map { Date().timeIntervalSince($0) } ?? 0
        let q = quickRestart
        guard (background >= q ?? 600 && idle >= q ?? 120) || idle >= q ?? 1800 else { return }
        if let reason = app.autoUpdateBlocker() ?? (Self.holdsPowerAssertion ? "a page is playing media" : nil) {
            NSLog("Cra: automatic update waits: %@", reason)
            return
        }
        NSLog("Cra: restarting to install the downloaded update")
        UserDefaults.standard.set(true, forKey: Keys.autoRelaunch)
        installAndRelaunch()
    }

    /// Chromium holds a power assertion while a page plays audio or video and while a
    /// download runs (PowerSaveBlocker), which stands in for Arc's per-tab media check.
    private static var holdsPowerAssertion: Bool {
        var byProcess: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess,
              let all = byProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return !(all[NSNumber(value: ProcessInfo.processInfo.processIdentifier)] ?? []).isEmpty
    }
}

// MARK: - SPUUpdaterDelegate

extension SoftwareUpdater: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { feedURL }

    /// The update is downloaded and extracted. Keeping the block lets the banner and the
    /// automatic restart install it now; otherwise it installs when Cra quits.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        installNow = immediateInstallationBlock
        readyRelease = Release(item)
        foundRelease = nil
        bannerDismissed = false
        UserDefaults.standard.set(item.versionString, forKey: Keys.pendingBuild)
        scheduleAutoRestart()
        prewarmer.staged(build: item.versionString)
        return true
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        UserDefaults.standard.set(item.versionString, forKey: Keys.pendingBuild)
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        NSLog("Cra: software update stopped: %@", error.localizedDescription)
    }
}

// MARK: - SPUUserDriver

extension SoftwareUpdater: SPUUserDriver {
    /// Never asked: SUEnableAutomaticChecks is in Info.plist (Arc logs the same).
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        self.cancellation = cancellation
        phase = .checking
        showWindow()
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancellation = nil
        choiceReply = reply
        let release = Release(appcastItem)
        offeredRelease = release
        phase = .found(release, downloaded: state.stage != .notDownloaded)
        if state.userInitiated {
            showWindow()
        } else {
            foundRelease = release
            bannerDismissed = false
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        let html = String(data: downloadData.data, encoding: .utf8)
        if case .found(var r, let downloaded) = phase, let html {
            r.notesHTML = html
            offeredRelease = r
            if foundRelease?.build == r.build { foundRelease = r }
            phase = .found(r, downloaded: downloaded)
        }
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        cancellation = nil
        self.acknowledgement = acknowledgement
        phase = .upToDate
        showWindow()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        NSLog("Cra: software update error: %@", error.localizedDescription)
        cancellation = nil
        // Background checks fail quietly (offline, GitHub down); only a window the user
        // is looking at reports it.
        guard window?.window?.isVisible == true else { acknowledgement(); return }
        self.acknowledgement = acknowledgement
        phase = .failed(error.localizedDescription)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        self.cancellation = cancellation
        phase = .downloading(received: 0, expected: 0)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        phase = .downloading(received: 0, expected: expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        if case .downloading(let received, let expected) = phase {
            phase = .downloading(received: received + length, expected: max(expected, received + length))
        }
    }

    func showDownloadDidStartExtractingUpdate() {
        cancellation = nil
        phase = .extracting
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        choiceReply = reply
        phase = .readyToInstall
        if let build = offeredRelease?.build ?? readyRelease?.build { prewarmer.staged(build: build) }
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        phase = .installing
        app?.prepareForUpdateRelaunch()
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func showUpdateInFocus() {
        if phase != .idle { showWindow() }
    }

    func dismissUpdateInstallation() {
        choiceReply = nil
        cancellation = nil
        acknowledgement = nil
        guard readyRelease == nil else { return }
        phase = .idle
        window?.close()
    }
}

extension SoftwareUpdater: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        isAvailable && (readyRelease != nil || updater?.canCheckForUpdates == true || choiceReply != nil)
    }
}
