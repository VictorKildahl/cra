import CryptoKit
import Foundation
import IOKit
import Observation
import Security

/// Settings ▸ General ▸ Sync: the sidebar, the settings, the shortcut overrides and the easels kept
/// the same on the user's Macs, through iCloud (the app's iCloud Documents container) or through
/// a folder a file provider syncs (Dropbox, OneDrive or a similar service). Cra writes a bundle
/// into a `Cra` folder there when something changed here and applies a bundle another Mac
/// wrote when it is newer (SettingsSync in CraCore decides). Easels go in its `Easels` folder as in
/// the data folder, each JSON with the pictures its cards show, and apply with the rest or not at all.
/// No server of Cra's own: iCloud or the provider moves the files. Logins, cookies, history and the
/// Chromium profile stay on each Mac.
@MainActor
@Observable
final class SettingsSyncService {
    private(set) var location: Location?

    /// The folder the bundle is in: `<container>/Documents/Cra` for iCloud, `<chosen>/Cra` for a folder.
    private(set) var folder: URL?

    private(set) var lastSync: Date?

    /// The other Macs whose bundles were seen, by computer name.
    private(set) var otherDevices: [String] = []

    private(set) var error: String?

    /// The bundle waiting for the user's choice after sync was turned on.
    private(set) var pendingChoice: SyncBundleSummary?

    /// iCloud is signed in and this build may use Cra's container (a signed build with the
    /// entitlement, or CRA_SYNC_ICLOUD_DIR for a test).
    private(set) var iCloudAvailable = false

    /// A bundle in iCloud is still downloading; the look repeats until it is whole.
    private(set) var awaitingDownload = false

    /// What the last look at the folder found (the `cra://debug?sync=` readout).
    private(set) var folderState: SyncFolderState?

    /// How long the folder has held files from different writes (#378).
    private var mixWait = SyncMixWait()

    /// The bundle a Use That Sidebar could not apply: not asked about again, so its error shows until a new one comes.
    private var failedChoice: SyncManifest?

    /// Reads keybindings.json again after a bundle wrote it (KeyBindingRegistry.reloadOverrides).
    var keybindingsChanged: @MainActor () -> Void = {}

    /// An easel open in a tab changes on its canvas, which is up to 0.4 s ahead of its file: `change` gets
    /// the canvas's easel and returns what it becomes, nil when the other Mac deleted it. False: no tab has it open.
    var changeOpenEasel: @MainActor (UUID, (Easel) -> Easel?) -> Bool = { _, _ in false }

    /// Runs between a look that found a whole bundle and its apply: a test changes the folder there, as the other Mac
    /// writing its next bundle can.
    var lookedAtBundle: @MainActor () -> Void = {}

    /// Library ▸ Easels lists the easels again after a bundle changed them; `removed` are the ones it deleted.
    var easelsChanged: @MainActor (_ removed: Set<UUID>) -> Void = { _ in }

    /// This Mac's computer name, which the question on another Mac shows.
    let device: String

    /// This Mac in a manifest (`SyncManifest.deviceID`): a hash of its hardware UUID and the macOS user
    /// (`SettingsSync.deviceSeed`), which is the same after a reinstall, differs on a Mac Migration Assistant set
    /// up from this one, and differs between two users of one Mac, who each sync their own Cra.
    let deviceID: String

    /// What an older Cra named this Mac, the hardware alone: its last bundle in the folder is still this Mac's own.
    let legacyDeviceID: String?

    /// Whether iCloud (or a provider's File Provider) has a file on disk. Since macOS 14 a file
    /// it has not downloaded keeps its name and reading it waits for the download, so a look
    /// asks for it and comes back instead of reading it on the main thread.
    var downloadStatus: (URL) -> URLUbiquitousItemDownloadingStatus? = { url in
        (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
    }

    /// Runs picture reads, hashes and copies off the main thread and hands what they did back on it (#4). A test runs
    /// them when it chooses.
    var runPictures: @MainActor (PictureWork, @escaping @MainActor @Sendable (PictureWork.Result) -> Void) -> Void = { work, done in
        Task.detached(priority: .utility) {
            let result = work.run()
            await MainActor.run { done(result) }
        }
    }

    /// The picture task running, one at a time: a look waits for it, and it looks again when done.
    private var picturesRunning: UUID?

    /// Files a picture task couldn't read, by path, with the time their attributes changed: read again once a write or
    /// a permission fix changes it.
    private var unreadableFiles: [String: Date] = [:]

    private let store: SidebarStore

    private let clock: Scheduler

    private let stateFile = JSONStore<State>("sync.json")

    private var state: State

    /// The last few bundles written or applied here, so a bundle the other Mac wrote from one of
    /// them is merged with what changed here since, not applied whole (SidebarMerge).
    /// Loaded on first use, not at launch: eight sidebars to decode. Written with every bundle, so without indentation,
    /// which was a third of the file.
    private let historyFile = JSONStore<SyncHistory>("sync-history.json", prettyPrinted: false)

    @ObservationIgnored private lazy var history: SyncHistory = historyFile.load(or: { SyncHistory() })

    private var iCloudContainer: URL?

    private var poller: ScheduledWork?

    /// The poller's interval, by whether Cra is in front (#2224).
    @ObservationIgnored private var pollPace = SyncPollPace()
    /// How long nobody has touched the Mac, and when the poller last looked (SyncPollPace.looks). The app delegate sets
    /// the first; a test's service has someone at it.
    @ObservationIgnored var secondsSinceInput: () -> TimeInterval = { 0 }
    @ObservationIgnored private var lastPollerLook: Date?

    // CloudKit (#1670, docs/sync-cloudkit.md)

    /// Set before `start()` in a build that syncs through CloudKit (CloudKitSyncTransport.isEnabled); a test sets one on
    /// the in-memory transport. With it, "Sync with iCloud" keeps its bundle in the mirror folder, and the mirror's
    /// rounds move it to and from the zone.
    private(set) var cloud: CloudSyncMirror?

    /// Which way "Sync with iCloud" goes, once CloudKit said whether the account is there. Nil without CloudKit.
    private(set) var cloudAvailability: CloudSyncAvailability?

    /// Makes the mirror on the real transport when "Sync through CloudKit" asks for it (`offerCloudKit`). Nil in a copy
    /// that can't: then nothing makes a CKContainer.
    @ObservationIgnored private var makeCloudMirror: (@MainActor () -> CloudSyncMirror?)?

    /// This build is signed for CloudKit (CloudSync.signedForCloudKit), and whether CRA_SYNC_CLOUDKIT=1 holds the switch on.
    private var cloudKitSigned = false
    private var cloudKitForced = false

    /// "Sync through CloudKit" was turned on while "Sync with iCloud" ran on the Documents container: once CloudKit says
    /// the account is there, it turns on again through the zone.
    @ObservationIgnored private var movingToCloudKit = false

    @ObservationIgnored private var cloudRoute = CloudSyncRoute(folder: nil, copiesToDocuments: false)

    /// What the last round did, or why it failed (the `cra://debug?sync=` readout).
    private(set) var cloudOutcome: String?

    /// With CloudKit, where the mirror stands against iCloud: Settings ▸ Sync's line says "Sending to iCloud…" rather
    /// than "Synced" while a bundle waits to go up (CloudSyncProgress). Nil without CloudKit.
    private(set) var cloudProgress: CloudSyncProgress?

    /// Settings ▸ Sync ▸ Details…, with CloudKit: what the rounds did (CloudSyncDetails), also in `cra://debug?sync=`.
    private(set) var cloudDetails = CloudSyncDetails()

    /// Fetch Everything Again was asked for while a round ran: done before the next.
    @ObservationIgnored private var refetchAfterRound = false

    @ObservationIgnored private var cloudRunning = false

    /// A round asked for while one ran: one more after it.
    @ObservationIgnored private var cloudAgain = false

    /// A look asked for while a round ran: after it.
    @ObservationIgnored private var pollAfterCloud = false

    /// "Sync with iCloud" was turned on and waits for its first round before looking at the mirror.
    @ObservationIgnored private var enablingCloud = false

    /// CloudKit asked Cra to slow down: no round until `cloudPause.until`, then one (`cloudResume`).
    @ObservationIgnored private(set) var cloudPause = CloudSyncPause()

    @ObservationIgnored private var cloudResume: ScheduledWork?

    /// The line the last CloudKit round left under the switch (CloudSyncFailure.line), shown as `error` until a round goes
    /// through.
    @ObservationIgnored private var cloudFailureLine: String?

    /// CloudKit's account check still out: every refresh waits on this one, so a hung check isn't asked again and again.
    @ObservationIgnored private var accountCheck: Task<CloudSyncAvailability.Account, Never>?

    /// The next refresh, a poll from now, after an account check that couldn't say (Account.asksAgain).
    @ObservationIgnored private var accountRetry: ScheduledWork?

    @ObservationIgnored private var cloudAccountObserver: NSObjectProtocol?

    /// Whether macOS gives Cra an iCloud Drive identity, which a profile that turns iCloud Drive off takes away (#1670).
    @ObservationIgnored var hasDriveIdentity: () -> Bool = {
        ProcessInfo.processInfo.environment["CRA_SYNC_ICLOUD_DIR"] != nil || FileManager.default.ubiquityIdentityToken != nil
    }

    /// What CRA_SYNC_CLOUDKIT_ZONE says (CloudSyncZone.Setting). A test zone without CloudKit, or a value that isn't a test
    /// zone's name, can't turn "Sync with iCloud" on: never the Documents container or the zone a released Cra on the same
    /// Apple ID syncs through.
    @ObservationIgnored var zoneSetting: () -> CloudSyncZone.Setting = {
        CloudSyncZone.from(environment: ProcessInfo.processInfo.environment)
    }

    /// Whether this build is signed for push (CloudSync.pushEntitlement, the Mac's key), so registering for remote
    /// notifications can work.
    @ObservationIgnored var hasPushEntitlement: () -> Bool = { CloudSync.signedForPush(SettingsSyncService.signedWith) }

    /// Registers for remote notifications (AppDelegate: NSApp.registerForRemoteNotifications), once CloudSync says to.
    @ObservationIgnored var registerForPush: @MainActor () -> Void = {}

    @ObservationIgnored private var registeredForPush = false

    /// Starts a round: on a task in the app; a test runs them one at a time, when it chooses.
    @ObservationIgnored var startCloudRound: @MainActor (@escaping @MainActor () async -> Void) -> Void = { round in Task { @MainActor in await round() } }

    private var watcher: DispatchSourceFileSystemObject?

    private var easelWatcher: DispatchSourceFileSystemObject?

    private var metadataQuery: NSMetadataQuery?

    private var identityObserver: NSObjectProtocol?

    private var queryObservers: [NSObjectProtocol] = []

    private var watcherDebounce: ScheduledWork?

    /// A look asked for besides a folder change is waiting: it writes what changed here (#1707).
    private var lookWritesHere = false

    /// A change here, written `SettingsSync.writeSoonDelay` after the last one (#598).
    private var writeSoon: ScheduledWork?

    /// Use That Sidebar again once the other Mac's next bundle has landed (BundleChanged).
    private var useRemoteSoon: ScheduledWork?

    /// The bundle last written or applied, without last-active times: a change to those alone waits
    /// for the 30-second look. Kept as values and compared with ==, never encoded: at 5,000 tabs an
    /// encode of the sidebar is a 2 MB main-thread job (#615).
    private var writtenShape: Shape?

    /// This Mac's easel folder: `<id>.json` and the pictures in `<id>/`.
    private let easelFolder: URL

    init(store: SidebarStore, clock: Scheduler, device: String? = nil, deviceID: String? = nil, hardware: (uuid: String, user: UInt32)? = nil,
         easels: URL = AppPaths.file(SettingsSync.easelsName)) {
        self.store = store
        easelFolder = easels
        self.clock = clock
        waitsForFolderOffMain = clock is LiveScheduler
        // CRA_SYNC_DEVICE names a test instance (two on one Mac share a computer name and hardware).
        let testDevice = ProcessInfo.processInfo.environment["CRA_SYNC_DEVICE"]
        self.device = device ?? testDevice ?? Host.current().localizedName ?? "Mac"
        let machine = hardware ?? (deviceID ?? testDevice == nil ? (Self.hardwareUUID(), getuid()) : nil)
        self.deviceID = deviceID ?? testDevice ?? machine.map { Self.deviceID(seed: SettingsSync.deviceSeed(hardwareUUID: $0.uuid, user: $0.user)) } ?? ""
        legacyDeviceID = machine.map { Self.deviceID(seed: SettingsSync.legacyDeviceSeed(hardwareUUID: $0.uuid)) }
        state = stateFile.load(or: { State() })
        location = state.location
        if case .folder(let path)? = state.location { folder = Self.bundleFolder(in: URL(fileURLWithPath: path, isDirectory: true)) }
        otherDevices = state.devices
        lastSync = state.lastWritten?.writtenAt
        // A test host: the folder stands in for the container, no entitlement needed.
        if let dir = ProcessInfo.processInfo.environment["CRA_SYNC_ICLOUD_DIR"] {
            iCloudContainer = URL(fileURLWithPath: dir, isDirectory: true)
            iCloudAvailable = true
            if case .iCloud? = state.location { folder = Self.bundleFolder(inContainer: iCloudContainer!) }
        }
        store.onChange.append { [weak self] in self?.changedHere() }
    }

    /// A look first waits off the main thread until the folder is free (#957). Another process's claim on it
    /// (iCloud's file provider while it syncs, a write in progress) made a coordinated read on the main thread
    /// wait for it: three launch hangs of up to 7.8 s on 0.1.59. The app waits on a utility task, then looks;
    /// a test host's manual clock looks at once, in step with it.
    @ObservationIgnored var waitsForFolderOffMain = false

    @ObservationIgnored private var waitingForFolder: URL?

    @ObservationIgnored private var afterFolderWait: [@MainActor () -> Void] = []

    // MARK: Export and import (the same bundle, in a folder the user picks)

    // Their pictures are read and copied on picture tasks beside sync's, and Settings gets the answer when they are done.

    /// Export…, its summary or Import… runs: Settings turns Export… and Import… off until it answers.
    private(set) var transferring = false

    private var local: Local?

    /// Test hooks (#615): how often this Mac's bundle was encoded, and a folder's sidebar decoded.
    private(set) var localEncodes = 0

    private(set) var folderDecodes = 0

    /// How often sync claimed the bundle's top files from the file coordinator: each claim is a round trip to
    /// filecoordinationd, about a millisecond.
    private(set) var coordinatedReads = 0

    /// Test hook (#1707): how often this Mac started writing its bundle.
    private(set) var bundleWrites = 0

    /// The folder's sidebar and settings last decoded, by their hashes: the same bytes decode the same.
    private var lastDecoded: (sidebar: String, settings: String, document: SidebarDocument, appSettings: AppSettings)?

    private var localEaselsMade: LocalEasels?

    /// Test hooks (#615): how often an easel file or picture was read, and an easel decoded.
    private(set) var easelReads = 0

    private(set) var easelDecodes = 0

    /// Easel files and pictures, here and in the folder, by path: one whose size and date are the same is not read again.
    private var fileHashes: [String: Hashed] = [:]

    /// The folder's easels last decoded, by hash: the same bytes decode the same.
    private var folderEasels: [String: Easel] = [:]
}

extension SettingsSyncService {
    /// Where the bundle lives.
    typealias Location = SyncLocation

    /// What survives a relaunch (sync.json, CraCore's SyncState): the location and the last bundle written or applied,
    /// and the "Sync through CloudKit" switch.
    typealias State = SyncState

    /// What turning sync on leads to: the bundle went up; a bundle from another Mac is there and
    /// the user picks which sidebar to keep (`useRemote`, `useLocal`); iCloud still has to
    /// download it (the question comes once it has); or it failed.
    enum Outcome: Equatable {
        case synced
        case bundleFound(SyncBundleSummary)
        case downloading
        case failed(String)
    }

    static let newerCraError = L10n.tr("Your other Mac syncs with a newer version of Cra. Update Cra on this Mac to keep syncing.")

    /// How often the folder is looked at besides when a watcher fires, with Cra in front (SyncPollPace): a provider may
    /// change a file without a directory event, and the timer is what a test host drives.
    static let pollInterval = SyncPollPace.active

    private struct Shape: Equatable {
        var document: SidebarDocument
        var settings: AppSettings
        var keybindings: Data
        var easels: [String: String]
        var pictures: Set<String>

        func differsOnlyInPages(from other: Shape) -> Bool {
            settings == other.settings && keybindings == other.keybindings && easels == other.easels && pictures == other.pictures
                && document.differsOnlyInPages(from: other.document)
        }
    }

    /// The sidebar, the settings or an easel changed: a look (and a write) a few seconds after the last change,
    /// if more changed than when tabs were last active (#598). The store and the watcher on the easel folder call it.
    func changedHere() {
        guard isEnabled, folder != nil else { return }
        writeSoon?.cancel()
        writeSoon = clock.after(SettingsSync.writeSoonDelay) { [weak self] in
            guard let self else { return }
            writeSoon = nil
            let shape = currentShape()
            guard shape != writtenShape else { return }
            if let writtenShape, shape.differsOnlyInPages(from: writtenShape) {
                writeSoon = clock.after(SettingsSync.pagesSettleDelay - SettingsSync.writeSoonDelay) { [weak self] in
                    guard let self else { return }
                    writeSoon = nil
                    let shape = currentShape()
                    if shape != self.writtenShape { writeChange(shape) }
                }
                return
            }
            writeChange(shape)
        }
    }

    private func writeChange(_ shape: Shape) {
        CraLog.note("sync: a change here, written now rather than at the next look")
        let before = state.lastWritten?.id
        poll { [weak self] in
            guard let self else { return }
            // The look wrote nothing and waits for nothing: the folder already has this (a write sets it itself).
            if state.lastWritten?.id == before, !awaitingDownload, pendingChoice == nil, error == nil, picturesRunning == nil { writtenShape = shape }
        }
    }

    /// This Mac's bundle without last-active times.
    private func currentShape() -> Shape { shape(of: localBundle(), easels: localEasels()) }

    private func shape(of bundle: Bundle, easels: LocalEasels) -> Shape {
        Shape(document: bundle.document.withoutActivity(), settings: bundle.settings, keybindings: bundle.keybindings, easels: easels.files,
              pictures: easels.pictures)
    }

    /// Sync is on and past the first question. A later bundle that iCloud is still downloading
    /// does not turn it off.
    var isEnabled: Bool { location != nil && pendingChoice == nil && (hasSynced || !awaitingDownload) }

    /// This Mac wrote or applied a bundle since sync was turned on: the question about the first
    /// bundle has its answer. Saved, so a relaunch before the answer still asks.
    private var hasSynced: Bool { state.lastApplied != nil || state.lastWritten != nil }

    /// Picks up where the last run left off, and finds out whether iCloud is there.
    func start() {
        // Through CloudKit when the switch (or CRA_SYNC_CLOUDKIT=1) says so, in a build signed for it.
        if cloud == nil, cloudKitSwitch.usesCloudKit, let mirror = makeCloudMirror?() { useCloudKit(mirror) }
        resolveICloud()
        identityObserver = NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resolveICloud() }
        }
        if case .folder? = location { startWatching(); poll() }
    }

    /// The container URL comes from a secondary thread (Apple: never the main thread). With it,
    /// iCloud sync that was on resumes; without it (signed out, or an ad-hoc build) it waits.
    private func resolveICloud() {
        if cloud != nil {
            Task { @MainActor [weak self] in await self?.refreshCloudAccount() }
            return
        }
        // A test copy without CloudKit, or an invalid test zone: never the Documents container.
        if let line = zoneSetting().blocks(cloudKit: false) { iCloudGone(line); return }
        if let dir = ProcessInfo.processInfo.environment["CRA_SYNC_ICLOUD_DIR"] {
            iCloudContainer = URL(fileURLWithPath: dir, isDirectory: true)
            iCloudAvailable = true
            resumeICloud()
            return
        }
        guard hasDriveIdentity() else { iCloudGone(); return }
        Task.detached(priority: .utility) {
            let url = FileManager.default.url(forUbiquityContainerIdentifier: nil)
            await MainActor.run { [weak self] in
                guard let self else { return }
                iCloudContainer = url
                iCloudAvailable = url != nil
                if url == nil { iCloudGone() } else { resumeICloud() }
            }
        }
    }

    private func resumeICloud() {
        guard case .iCloud? = location, let target = iCloudFolder else { return }
        folder = target
        try? FileManager.default.createDirectory(at: folder!, withIntermediateDirectories: true)
        error = nil
        startWatching()
        poll()
    }

    private func iCloudGone(_ reason: String = L10n.tr("Sign in to iCloud in System Settings to keep syncing.")) {
        iCloudAvailable = false
        if cloud == nil { iCloudContainer = nil }
        guard case .iCloud? = location else { return }
        stopWatching()
        error = reason
    }

    /// Where "Sync with iCloud" keeps the bundle: the mirror with CloudKit (CloudSyncRoute), else the container's
    /// Documents/Cra. Nil while neither is there.
    private var iCloudFolder: URL? {
        if let cloud { return cloudRoute.folder == .mirror ? cloud.bundle : nil }
        return iCloudContainer.map(Self.bundleFolder(inContainer:))
    }

    /// A hash of what names the Mac (`SettingsSync.deviceSeed`), so the sync folder never holds the hardware UUID itself.
    static func deviceID(seed: String) -> String {
        SHA256.hash(data: Data(seed.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func hardwareUUID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
        return uuid ?? Host.current().localizedName ?? "Mac"
    }

    /// Whether a manifest in the folder is this Mac's own write (SettingsSync.isOwn).
    private func isOwn(_ manifest: SyncManifest) -> Bool {
        SettingsSync.isOwn(manifest, deviceID: deviceID, legacyDeviceID: legacyDeviceID, lastWritten: state.lastWritten)
    }

    private static func bundleFolder(inContainer container: URL) -> URL {
        container.appendingPathComponent("Documents", isDirectory: true).appendingPathComponent(SettingsSync.folderName, isDirectory: true)
    }

    /// The user turned on iCloud sync.
    func enableICloud() -> Outcome {
        if let cloud {
            guard cloudRoute.folder == .mirror else { return .failed(cloudAvailability?.reason ?? "iCloud is not available on this Mac.") }
            // The zone first: a bundle another Mac saved is fetched into the mirror before this Mac looks, so the
            // question about it comes as it does with the Documents container, and nothing is written over it unasked.
            stopWatching()
            location = .iCloud
            state.location = .iCloud
            folder = nil
            error = nil
            pendingChoice = nil
            awaitingDownload = true
            enablingCloud = true
            lastSync = nil
            cloudProgress = nil
            scheduleCloudRound()
            return .downloading
        }
        if let line = zoneSetting().blocks(cloudKit: false) { return .failed(line) }
        guard let container = iCloudContainer else { return .failed("iCloud is not available on this Mac.") }
        return enable(.iCloud, at: Self.bundleFolder(inContainer: container))
    }

    /// The user chose a folder. Cra's bundle goes into its `Cra` subfolder.
    func enable(folder picked: URL) -> Outcome {
        enable(.folder(picked.path), at: Self.bundleFolder(in: picked))
    }

    /// When another Mac's bundle is already there, the user is asked which sidebar to keep
    /// before anything is written; when iCloud has not downloaded it yet, the question waits.
    private func enable(_ newLocation: Location, at target: URL) -> Outcome {
        do { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) } catch {
            return .failed(L10n.tr("The folder could not be made: \(error.localizedDescription)"))
        }
        stopWatching()
        location = newLocation
        folder = target
        state.location = newLocation
        state.lastApplied = nil
        state.lastWritten = nil
        history = SyncHistory()
        historyFile.saveNow(history)
        error = nil
        pendingChoice = nil
        failedChoice = nil
        awaitingDownload = false
        mixWait.reset()
        // A picture task for the folder before hands back nothing.
        picturesRunning = nil
        stateFile.saveNow(state)
        switch look(at: target) {
        case .bundle(let manifest, let bundle) where !isOwn(manifest):
            pendingChoice = SyncBundleSummary(manifest: manifest, document: bundle.document)
            return .bundleFound(pendingChoice!)
        case .downloading:
            awaitingDownload = true
            startWatching()
            return .downloading
        case .hashing(let pictures):
            // Asked once they are hashed, as after a download.
            awaitingDownload = true
            startWatching()
            picturesOffMain(pictures) { [weak self] _ in self?.poll() }
            return pendingChoice.map { .bundleFound($0) } ?? .downloading
        case .mixed(let files, let wroteManifest, let lacking):
            // Waited for like a download; a mix that stays put is written over by a later look,
            // here only by the Mac that wrote it: this one hasn't been asked which sidebar to keep.
            _ = mixWait.shouldRewrite(files, at: clock.now, wroteManifest: wroteManifest, lacking: lacking, synced: false)
            awaitingDownload = true
            startWatching()
            return .downloading
        case .newer:
            error = Self.newerCraError
            startWatching()
            return .failed(Self.newerCraError)
        case .bundle, .none:
            writeBundle()
            startWatching()
            return error.map { .failed($0) } ?? .synced
        }
    }

    /// The bundle in the folder replaces this Mac's sidebar, settings and shortcuts.
    func useRemote() {
        pendingChoice = nil
        guard let folder else { return }
        // The look that asked hashed the pictures: one that changed since is hashed on a picture task, then this runs again.
        switch look(at: folder) {
        case .hashing(let pictures):
            picturesOffMain(pictures) { [weak self] _ in self?.useRemote() }
        case .bundle(let manifest, let bundle):
            do { try apply(manifest, bundle, merge: false, retry: { [weak self] in self?.useRemote() }) } catch is BundleChanged {
                // The other Mac is writing its next bundle: used once it has landed.
                useRemoteSoon = clock.after(SettingsSync.writeSoonDelay) { [weak self] in
                    self?.useRemoteSoon = nil
                    self?.useRemote()
                }
            } catch {
                easelsNotSaved(manifest, error.localizedDescription)
            }
        case .newer: error = Self.newerCraError
        default: writeBundle()
        }
        startWatching()
        sendUnsentBundle()
    }

    /// This Mac's sidebar replaces the bundle in the folder; the other Mac takes it on its next look.
    func useLocal() {
        pendingChoice = nil
        writeBundle()
        startWatching()
        sendUnsentBundle()
    }

    /// Sync stops; what is on this Mac and in the folder or in iCloud stays as it is.
    func disable() {
        stopWatching()
        enablingCloud = false
        location = nil
        folder = nil
        pendingChoice = nil
        failedChoice = nil
        awaitingDownload = false
        picturesRunning = nil
        unreadableFiles = [:]
        error = nil
        // The phone's handled requests stay: sync turned on again must not pin what was unpinned here since. So does
        // "Sync through CloudKit", a choice about this Mac rather than about this sync.
        state = State(devices: state.devices, phonePins: state.phonePins, cloudKit: state.cloudKit)
        stateFile.saveNow(state)
        history = SyncHistory()
        historyFile.saveNow(history)
        local = nil
        lastDecoded = nil
        localEaselsMade = nil
        fileHashes = [:]
        folderEasels = [:]
    }

    /// Writes sync.json and sync-history.json now when a save waits out its delay: a test relaunches from what is on disk.
    func flushSaves() {
        stateFile.flush()
        historyFile.flush()
    }

    /// One look: a newer bundle from another Mac is applied, then what changed here is written.
    /// While iCloud still downloads a bundle, nothing is written over it. Files from different
    /// writes, or a file gone with nothing on its way, are waited for a little, then this Mac writes
    /// a whole bundle again (#378), unless it hasn't synced here yet and the manifest is another
    /// Mac's; a newer Cra's bundle is never written over.
    /// `afterFolderChange`: the folder watcher or iCloud's metadata query asked for it (#1707).
    func poll(afterFolderChange: Bool = false, then done: (@MainActor () -> Void)? = nil) {
        // Looks that join one wait for the folder: it writes what changed here unless all of them came from a folder change.
        if !afterFolderChange { lookWritesHere = true }
        // A CloudKit round writing the mirror: looked at once it's done.
        if cloudRunning { pollAfterCloud = true; done?(); return }
        // A picture task running looks again when it is done: never a second one.
        guard let folder, pendingChoice == nil, picturesRunning == nil else { done?(); return }
        guard waitsForFolderOffMain else { pollNow(folder); done?(); return }
        if let done { afterFolderWait.append(done) }
        guard waitingForFolder == nil else { return }
        waitingForFolder = folder
        Task.detached(priority: .utility) {
            Self.waitForFolder(folder)
            await MainActor.run { [weak self] in
                guard let self else { return }
                waitingForFolder = nil
                let waiting = afterFolderWait
                afterFolderWait = []
                if self.folder == folder, pendingChoice == nil, picturesRunning == nil { pollNow(folder) }
                waiting.forEach { $0() }
            }
        }
    }

    /// Returns once no other process writes the folder or any file in it. Another process's claim on a file
    /// doesn't hold a claim on its folder, so each file is claimed too, all at once. Metadata only: a file iCloud
    /// hasn't downloaded is waited for by its writer, not downloaded here (the look asks for it).
    nonisolated static func waitForFolder(_ folder: URL) {
        let urls = coordinationURLs(folder, files: FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        let intents = urls.map { NSFileAccessIntent.readingIntent(with: $0, options: .immediatelyAvailableMetadataOnly) }
        let granted = DispatchSemaphore(value: 0)
        NSFileCoordinator(filePresenter: nil).coordinate(with: intents, queue: OperationQueue()) { _ in granted.signal() }
        granted.wait()
    }

    nonisolated static func coordinationURLs(_ folder: URL, files: NSEnumerator?) -> [URL] {
        var urls = [folder]
        guard let files else { return urls }
        for case let url as URL in files {
            urls.append(url)
            if urls.count == 1000 { break }
        }
        return urls
    }

    private func pollNow(_ folder: URL) {
        lookNow(folder)
        sendUnsentBundle()
    }

    private func lookNow(_ folder: URL) {
        let afterFolderChange = !lookWritesHere
        lookWritesHere = false
        var gone = false
        var ownBundle = false
        let found = look(at: folder)
        switch found {
        case .mixed, .hashing: break
        default: mixWait.reset()
        }
        if case .newer = found {} else if error == Self.newerCraError { error = nil }
        switch found {
        case .downloading:
            awaitingDownload = true
            return
        case .hashing(let pictures):
            awaitingDownload = true
            picturesOffMain(pictures) { [weak self] _ in self?.poll() }
            return
        case .mixed(let files, let wroteManifest, let lacking):
            let since = mixWait.since
            guard mixWait.shouldRewrite(files, at: clock.now, wroteManifest: wroteManifest, lacking: lacking, synced: hasSynced) else {
                awaitingDownload = true
                return
            }
            // No download is coming: this Mac's sidebar, settings and shortcuts go up whole, and
            // the other Mac applies them like any later bundle.
            CraLog.note("sync: the folder held \(lacking ? "a bundle with a file gone" : "files from different writes") for \(Int(clock.now.timeIntervalSince(since ?? clock.now))) s; this Mac's bundle written again")
            mixWait.reset()
            awaitingDownload = false
            gone = true
        case .newer:
            // Nothing applied, nothing written: the newer Cra reads this one's format, not the reverse.
            awaitingDownload = false
            error = Self.newerCraError
            return
        case .bundle(let manifest, let bundle):
            awaitingDownload = false
            ownBundle = isOwn(manifest)
            lookedAtBundle()
            // The bundle the other Mac's next one is merged against here stays in the history (#1199).
            if hasSynced, !isOwn(manifest), history.saw(manifest) { historyFile.save(history) }
            if !hasSynced {
                // The bundle sync was turned on against has arrived: now the user picks.
                if !isOwn(manifest) {
                    if manifest != failedChoice { pendingChoice = SyncBundleSummary(manifest: manifest, document: bundle.document) }
                    return
                }
            } else if !isOwn(manifest), SettingsSync.shouldApply(remote: manifest, lastApplied: state.lastApplied, deviceID: deviceID) {
                // A later bundle, also one iCloud delivered in parts: applied with no question.
                do { guard try apply(manifest, bundle, retry: { [weak self] in self?.poll() }) else { return } } catch let changed as BundleChanged {
                    // Its manifest comes last and the watcher looks again then.
                    CraLog.note("sync: \(manifest.device)'s next bundle is on its way (\(changed.path)); looked at again when it lands")
                    return
                } catch {
                    easelsNotSaved(manifest, error.localizedDescription)
                    return
                }
            }
            // The iPhone's pins, once this Mac's sidebar holds the other Mac's latest: a request handled here goes up
            // in this Mac's next manifest, now if the folder's doesn't list it yet.
            if hasSynced, carryOutPhonePins(in: folder, listed: manifest) { gone = true }
        case .none:
            // No bundle at all (the Cra folder was deleted, or emptied): this Mac's goes back.
            gone = true
            awaitingDownload = false
        }
        if gone { return writeBundle() }
        // A look at this Mac's own write writes nothing more: what changed here goes up soon after, or at the next look (#1707).
        guard SettingsSync.writesLocalChanges(afterFolderChange: afterFolderChange, folderHoldsOwnBundle: ownBundle) else { return }
        if localHashes() != state.lastWritten?.files || !localEasels().matches(state.lastWritten?.easels) { writeBundle() }
    }

    /// `done` gets nil when exported, else why not.
    func export(to picked: URL, done: @escaping @MainActor (String?) -> Void) {
        let done = answering(done)
        let target = Self.bundleFolder(in: picked)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            // One snapshot of the sidebar, settings, shortcuts and easels: an easel made or deleted during the copy goes
            // with its rows.
            let files = try localFiles().files, easels = localEasels()
            guard !easels.holds else { return done(Self.unreadableEasels(easels)) }
            let (pictures, copies) = try sendPictures(easels, to: target)
            // Export's task leaves sync's knowledge of the pictures as it is.
            transferPictures(copies) { [self] result in
                if let failed = result.failed { return done(failed) }
                // Every easel listed, with the pictures the folder held then or the copy sent: one gone from this Mac since
                // stays out, as sync leaves out a picture it lacks.
                do {
                    _ = try write(files, easels: easels, pictures: pictures.merging(result.sent) { a, _ in a }, to: target)
                    done(nil)
                } catch { done(error.localizedDescription) }
            }
        } catch { done(error.localizedDescription) }
    }

    func summary(ofBundleIn picked: URL, done: @escaping @MainActor (SyncBundleSummary?) -> Void) {
        let done = answering(done)
        lookHashed(at: Self.bundleFolder(in: picked)) { found in
            guard case .bundle(let manifest, let bundle) = found else { return done(nil) }
            done(SyncBundleSummary(manifest: manifest, document: bundle.document))
        }
    }

    /// `done` gets nil when imported, else what Settings says.
    func importBundle(from picked: URL, done: @escaping @MainActor (String?) -> Void) {
        let done = answering(done)
        lookHashed(at: Self.bundleFolder(in: picked)) { [self] found in
            guard case .bundle(let manifest, let bundle) = found else { return done(L10n.tr("The folder holds no Cra settings.")) }
            do {
                transferPictures(try picturesLacking(manifest, bundle, base: nil)) { [self] result in
                    take(result)
                    if let failed = result.failed { return done(L10n.tr("Not imported: \(failed)")) }
                    do {
                        try apply(manifest, bundle, merge: false, remember: false, retry: nil)
                        done(nil)
                    } catch { done(L10n.tr("Not imported: \(error.localizedDescription)")) }
                }
            } catch { done(L10n.tr("Not imported: \(error.localizedDescription)")) }
        }
    }

    /// Turns Export… and Import… off until `done` answers.
    private func answering<Answer>(_ done: @escaping @MainActor (Answer) -> Void) -> @MainActor (Answer) -> Void {
        transferring = true
        return { [weak self] answer in
            self?.transferring = false
            done(answer)
        }
    }

    /// A picked folder as `look` finds it, with its pictures hashed on picture tasks first.
    private func lookHashed(at folder: URL, then: @escaping @MainActor (Look) -> Void) {
        let found = look(at: folder)
        guard case .hashing(let pictures) = found else { return then(found) }
        transferPictures(pictures) { [self] result in
            take(result)
            lookHashed(at: folder, then: then)
        }
    }

    /// `<picked>/Cra`, or `picked` itself when the user pointed at the Cra folder.
    private static func bundleFolder(in picked: URL) -> URL {
        picked.lastPathComponent == SettingsSync.folderName ? picked : picked.appendingPathComponent(SettingsSync.folderName, isDirectory: true)
    }

    // MARK: Bundles

    /// A bundle as read. `easels` are the folder's, by id (nil: an older Cra's bundle, its easels unknown),
    /// and `folder` is where it was read; this Mac's own easels are `localEasels()`.
    private struct Bundle {
        var document: SidebarDocument
        var settings: AppSettings
        var keybindings: Data
        var easels: [UUID: Easel]? = nil
        var folder: URL? = nil
        /// The original settings, before decoding filled in defaults for keys an older Cra never wrote.
        var settingsData: Data? = nil
    }

    private enum Look {
        case none
        case downloading
        /// Every file there, but not the manifest's, or a file the manifest names gone with nothing
        /// on its way (`lacking`): the files' hashes (the manifest's included), and whether this
        /// Mac wrote that manifest.
        case mixed([String: String], wroteManifest: Bool, lacking: Bool)
        case newer
        /// Pictures not hashed here yet: a picture task hashes them, then the folder is looked at again.
        case hashing([PictureWork.Step])
        case bundle(SyncManifest, Bundle)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// This Mac's bundle and what it was made from. A look every 30 seconds used to sort,
    /// encode and hash the whole sidebar each time, also when nothing had changed (#615): now that
    /// happens again only when the sidebar, the settings or the shortcuts did. Encoded and hashed only
    /// when `localFiles` asks: the check after a tab switch or a page change goes by the values alone.
    private struct Local {
        struct Key: Equatable {
            var document: SidebarStore.DocumentKey
            var settings: AppSettings
            var keybindings: Data
        }
        var key: Key
        var bundle: Bundle
        /// Empty until encoded.
        var files: [String: Data] = [:]
        var hashes: [String: String] = [:]
    }

    /// This Mac's bundle as values, `files` and `hashes` perhaps still empty.
    private func localValues() -> Local {
        let keys = (try? Data(contentsOf: AppPaths.file(SettingsSync.keybindingsName))) ?? Data("{}".utf8)
        let settings = store.settings.forSync()
        let key = Local.Key(document: store.documentKey, settings: settings, keybindings: keys)
        if let local, local.key == key { return local }
        var doc = store.document.forSync()
        // The store keeps items in a dictionary: the same sidebar must encode to the same bytes.
        doc.sortItemsForSync()
        let made = Local(key: key, bundle: Bundle(document: doc, settings: settings, keybindings: keys))
        local = made
        return made
    }

    private func localFiles() throws -> Local {
        var made = localValues()
        guard made.files.isEmpty else { return made }
        made.files = try files(of: made.bundle)
        localEncodes += 1
        made.hashes = made.files.mapValues(Self.hash)
        local = made
        return made
    }

    private func localBundle() -> Bundle { localValues().bundle }

    private func files(of bundle: Bundle) throws -> [String: Data] {
        [SettingsSync.sidebarName: try Self.encoder.encode(bundle.document),
         SettingsSync.settingsName: try Self.encoder.encode(bundle.settings),
         SettingsSync.keybindingsName: bundle.keybindings]
    }

    private func localHashes() -> [String: String]? {
        (try? localFiles())?.hashes
    }

    /// This Mac's easels: each JSON by bundle path with its hash, the pictures their cards show that are here, and the
    /// easels decoded. Listed again only when the folder changed: every save or removal renames in it (#615).
    private struct LocalEasels {
        /// The folder's date when listed; nil lists it again at the next look.
        var folderModified: Date?
        var files: [String: String] = [:]
        /// The pictures' bundle paths. A picture never changes under its name, so a write hashes it off the main thread.
        var pictures: Set<String> = []
        var easels: [UUID: Easel] = [:]
        /// Each easel's JSON as hashed: what a write sends, also when the file changed since.
        var json: [UUID: Data] = [:]
        /// Easel files this Mac can't read and has no sent copy of, which another Mac may have: a bundle without
        /// them would delete them there, so none is written.
        var unreadable: Set<String> = []
        /// The folder is there and couldn't be listed (SettingsSync.unlistedEaselsChoice): no bundle is written.
        var unlisted = false

        var holds: Bool { unlisted || !unreadable.isEmpty }

        /// Whether a manifest's `easels` names what is here: each JSON with its hash, and these pictures.
        func matches(_ named: [String: String]?) -> Bool {
            guard let named else { return false }
            let isPicture = { (path: String) in SettingsSync.easelPath(path)?.picture != nil }
            return named.filter { !isPicture($0.key) } == files && Set(named.keys.filter(isPicture)) == pictures
        }
    }

    /// A file's size and date when it was hashed, and its hash.
    typealias Hashed = (size: UInt64, modified: Date, hash: String)

    private func localEasels() -> LocalEasels {
        let fm = FileManager.default
        let modified = (try? fm.attributesOfItem(atPath: easelFolder.path))?[.modificationDate] as? Date
        if let made = localEaselsMade, made.folderModified != nil, made.folderModified == modified { return made }
        let before = localEaselsMade
        var made = LocalEasels(folderModified: modified)
        let names: [String]
        do { names = try fm.contentsOfDirectory(atPath: easelFolder.path) } catch {
            // Listed again at the next look; a listing that failed is never sent as every easel deleted.
            made.folderModified = nil
            made.unlisted = SettingsSync.unlistedEaselsChoice(missing: !fm.fileExists(atPath: easelFolder.path)) == .hold
            localEaselsMade = made
            return made
        }
        for name in names {
            let path = "\(SettingsSync.easelsName)/\(name)", url = localURL(path)
            guard let (id, picture) = SettingsSync.easelPath(path), picture == nil, let found = Self.stat(url) else { continue }
            var listed: (hash: String, easel: Easel, json: Data)?
            if let known = fileHashes[url.path], known.size == found.size, known.modified == found.modified, before?.files[path] == known.hash,
               let easel = before?.easels[id], let json = before?.json[id] {
                listed = (known.hash, easel, json)
            } else if let json = try? Data(contentsOf: url) {
                easelReads += 1
                if let easel = decodeEasel(json), easel.id == id {
                    listed = (Self.hash(json), easel, json)
                    fileHashes[url.path] = (found.size, found.modified, Self.hash(json))
                }
            }
            // For a file not read now: the copy listed before, or the one sent last, from the sync folder.
            var last: (hash: String, easel: Easel, json: Data)?
            if listed == nil, let hash = before?.files[path], let easel = before?.easels[id], let json = before?.json[id] {
                last = (hash, easel, json)
            } else if listed == nil {
                last = sentCopy(path)
            }
            switch SettingsSync.easelChoice(readable: listed != nil, lastCopy: last != nil, remembered: listed == nil && history.remembers(easel: id)) {
            case .send: break
            case .carry: listed = last
            case .hold: made.unreadable.insert(name)
            case .leaveOut: break
            }
            // Listed again at the next look, which may read it.
            if listed == nil || last != nil { made.folderModified = nil }
            guard let (hash, easel, json) = listed else { continue }
            made.files[path] = hash
            made.easels[id] = easel
            made.json[id] = json
            // A picture a card names that isn't here, or that a picture task couldn't read, stays out: the other Mac
            // would wait for it for ever.
            for picture in Set(easel.items.flatMap(Easel.files(of:))) {
                let picturePath = "\(SettingsSync.easelsName)/\(id.uuidString)/\(picture)"
                guard SettingsSync.easelPath(picturePath) != nil else { continue }
                switch seen(localURL(picturePath)) {
                case .absent: continue
                case .unreadable:
                    // Listed again at the next look, which sends it once its permissions are fixed.
                    made.folderModified = nil
                case .hash, .unseen: made.pictures.insert(picturePath)
                }
            }
        }
        localEaselsMade = made
        return made
    }

    /// The copy of an easel file this Mac last wrote or applied, read from the sync folder; nil when it isn't there.
    private func sentCopy(_ path: String) -> (hash: String, easel: Easel, json: Data)? {
        guard let folder, let hash = state.lastWritten?.easels?[path], let (id, _) = SettingsSync.easelPath(path),
              let json = Self.coordinatedRead(path, in: folder) else { return nil }
        easelReads += 1
        guard Self.hash(json) == hash, let easel = decodeEasel(json), easel.id == id else { return nil }
        return (hash, easel, json)
    }

    /// What Settings says while an easel file, or the easel folder, that this Mac can't read holds its bundle back.
    private static func unreadableEasels(_ easels: LocalEasels) -> String {
        if easels.unlisted {
            return L10n.tr("Cra can't read the \(SettingsSync.easelsName) folder in its data folder, so sync waits and your other Mac keeps its easels.")
        }
        return L10n.tr("Cra can't read the easel file \(easels.unreadable.sorted().joined(separator: ", ")), so sync waits and your other Mac keeps its copy of that easel.")
    }

    /// Where a bundle path under `Easels/` is on this Mac.
    private func localURL(_ path: String) -> URL {
        easelFolder.appendingPathComponent(String(path.dropFirst(SettingsSync.easelsName.count + 1)))
    }

    nonisolated static func stat(_ url: URL) -> (size: UInt64, modified: Date)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value, let modified = attributes[.modificationDate] as? Date else { return nil }
        return (size, modified)
    }

    /// When a file's attributes last changed (its ctime), which a write and a permission change both move.
    nonisolated static func attributesChanged(_ url: URL) -> Date? {
        var found = Darwin.stat()
        guard lstat(url.path, &found) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(found.st_ctimespec.tv_sec) + TimeInterval(found.st_ctimespec.tv_nsec) / 1e9)
    }

    /// The hash of an easel JSON in the folder, read on the main thread unless its size and date are those it was hashed
    /// at. Pictures are hashed off it (`seen`).
    private func fileHash(_ path: String, in folder: URL) -> String? {
        let url = folder.appendingPathComponent(path)
        guard let found = Self.stat(url) else { return nil }
        if let known = fileHashes[url.path], known.size == found.size, known.modified == found.modified { return known.hash }
        guard let data = Self.coordinatedRead(path, in: folder) else { return nil }
        easelReads += 1
        let hash = Self.hash(data)
        fileHashes[url.path] = (found.size, found.modified, hash)
        return hash
    }

    /// What the main thread knows of a picture without reading it.
    private enum Seen {
        /// Hashed at its size and date.
        case hash(String)
        case unseen
        /// A picture task couldn't read it, and its attributes haven't changed since.
        case unreadable
        case absent
    }

    private func seen(_ url: URL) -> Seen {
        guard let found = Self.stat(url) else { return .absent }
        // First: a picture hashed before can turn unreadable with its size and date unchanged (its permissions).
        if let failed = unreadableFiles[url.path], failed == Self.attributesChanged(url) { return .unreadable }
        if let known = fileHashes[url.path], known.size == found.size, known.modified == found.modified { return .hash(known.hash) }
        return .unseen
    }

    /// A file just written with `hash`: the next look takes the hash without reading it back.
    private func know(_ url: URL, hash: String) {
        guard let found = Self.stat(url) else { return }
        fileHashes[url.path] = (found.size, found.modified, hash)
    }

    private func decodeEasel(_ data: Data) -> Easel? {
        guard let easel = try? Self.decoder.decode(Easel.self, from: data) else { return nil }
        easelDecodes += 1
        return easel
    }

    nonisolated static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Pictures first, on a picture task when the folder lacks any or holds one damaged; then, on the main thread,
    /// the easel JSONs, the three files and the manifest last.
    private func writeBundle() {
        guard let folder else { return }
        bundleWrites += 1
        do {
            let made = try localFiles()
            let bundle = made.bundle
            let easels = localEasels()
            guard !easels.holds else {
                // Left out, an easel the other Mac has would go there as deleted.
                error = Self.unreadableEasels(easels)
                return
            }
            let (pictures, copies) = try sendPictures(easels, to: folder)
            guard copies.isEmpty else {
                // Written again once they are copied, with what the task read known by then; a bundle another Mac
                // wrote meanwhile is looked at first, as any other is.
                let manifest = folder.appendingPathComponent(SettingsSync.manifestName), found = fileState(manifest).0
                picturesOffMain(copies) { [weak self] failed in
                    guard let self else { return }
                    if let failed { notWritten(failed) } else if fileState(manifest).0 != found { poll() } else { writeBundle() }
                }
                return
            }
            let manifest = try write(made.files, easels: easels, pictures: pictures, to: folder, parentIDs: history.ids, easelParentIDs: history.easelIDs)
            state.lastWritten = manifest
            writtenShape = shape(of: bundle, easels: easels)
            folderSynced(manifest.writtenAt)
            error = nil
            stateFile.save(state)
            if let id = manifest.id {
                // The easels the bundle holds, which the other Mac's merge with this one goes by.
                let sent = easels.easels.values.filter { manifest.easels?["\(SettingsSync.easelsName)/\($0.id.uuidString).json"] != nil }
                history.remember(id, bundle.document, settings: bundle.settings, easels: sent.sorted { SettingsSync.precedes($0.id, $1.id) })
                historyFile.save(history)
            }
        } catch { notWritten(error.localizedDescription) }
    }

    private func notWritten(_ reason: String) {
        error = L10n.tr("The sync folder could not be written: \(reason)")
        CraLog.fault("sync bundle not written: \(reason)")
    }

    /// The pictures the folder holds with this Mac's bytes, or has on its way, with their hashes; and the copies a picture
    /// task makes first, for one not hashed yet or that the folder lacks or holds with other bytes (#6).
    private func sendPictures(_ easels: LocalEasels, to folder: URL) throws -> (pictures: [String: String], copies: [PictureWork.Step]) {
        var pictures: [String: String] = [:], copies: [PictureWork.Step] = []
        for path in easels.pictures.sorted() {
            guard let target = Self.bundleURL(path, in: folder, unlink: true) else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: path]) }
            let local = localURL(path)
            // A picture never changes under its name: one on its way stays.
            let onItsWay = FileManager.default.fileExists(atPath: placeholder(of: target).path) || downloadStatus(target).map { $0 != .current } ?? false
            switch seen(local) {
            case .absent, .unreadable: continue
            case .hash(let hash) where onItsWay:
                pictures[path] = hash
                continue
            case .hash(let hash):
                if case .hash(hash) = seen(target) {
                    pictures[path] = hash
                    continue
                }
            case .unseen: break
            }
            copies.append(.send(local, to: path, in: folder, onItsWay: onItsWay))
        }
        return (pictures, copies)
    }

    /// The easels that differ, the files, the manifest last, `pictures` being there: a reader whose hashes match has it
    /// all. Through a file coordinator, so iCloud sees whole files; then what `Easels` holds beyond the manifest goes.
    private func write(_ files: [String: Data], easels: LocalEasels, pictures: [String: String], to folder: URL,
                       parentIDs: [UUID] = [], easelParentIDs: [UUID] = []) throws -> SyncManifest {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written = pictures
        for (path, hash) in easels.files {
            guard let target = Self.bundleURL(path, in: folder, unlink: true) else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: path]) }
            if (downloadStatus(target).map { $0 == .current } ?? true) && fileHash(path, in: folder) == hash {
                written[path] = hash
                continue
            }
            // An easel as listed, so the bundle, the manifest and the history agree.
            guard let data = SettingsSync.easelPath(path).flatMap({ easels.json[$0.id] }) else { continue }
            try Self.coordinatedWrite(data, to: path, in: folder)
            written[path] = Self.hash(data)
            know(target, hash: Self.hash(data))
        }
        for (name, data) in files { try Self.coordinatedWrite(data, to: name, in: folder) }
        let manifest = SyncManifest(device: device, deviceID: deviceID, writtenAt: clock.now, files: files.mapValues(Self.hash),
                                    id: UUID(), parentIDs: parentIDs,
                                    autoArchived: SyncAutoArchive.listed(store.autoArchivedTabs, now: clock.now), easels: written,
                                    easelParentIDs: easelParentIDs,
                                    phonePins: state.phonePinsHandled.isEmpty ? nil : state.phonePinsHandled)
        try Self.coordinatedWrite(try Self.encoder.encode(manifest), to: SettingsSync.manifestName, in: folder)
        prune(folder, keeping: written)
        return manifest
    }

    /// Removes, file by file and never through a link, the easel paths under the folder's `Easels` that `named` leaves out,
    /// and their iCloud placeholders. Only after this Mac wrote its manifest: an older Cra's manifest prunes nothing.
    private func prune(_ folder: URL, keeping named: [String: String]) {
        /// A name sync writes under `parent`, or iCloud's placeholder for one, that `named` leaves out; or a temp file a
        /// write left behind for any such name.
        func gone(_ name: String, in parent: String) -> Bool {
            if let file = BundleDirectory.leftOver(name) { return SettingsSync.easelPath("\(parent)/\(file)") != nil }
            let file = name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(7)) : name
            return SettingsSync.easelPath("\(parent)/\(file)") != nil && named["\(parent)/\(file)"] == nil
        }
        let root = folder.appendingPathComponent(SettingsSync.easelsName)
        /// A file goes through a file coordinator, or a link as a link; a folder stays.
        func remove(_ name: String, in parent: BundleDirectory, at url: URL) {
            switch parent.isFile(name) {
            case true?: NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: nil) { _ in parent.remove(name) }
            case false?: parent.remove(name)
            case nil: break
            }
        }
        // Temp files a write left at the bundle's root, for the manifest or the three files; and the copies a file provider
        // kept of them when two writes crossed, which nothing reads (#1562).
        let topFiles = [SettingsSync.manifestName] + SettingsSync.fileNames
        if let bundle = try? BundleDirectory(folder) {
            for name in bundle.names() where BundleDirectory.leftOver(name).map(topFiles.contains) == true || SettingsSync.isConflictCopy(name) {
                remove(name, in: bundle, at: folder.appendingPathComponent(name))
            }
        }
        guard let easels = try? BundleDirectory(folder, path: [SettingsSync.easelsName]) else { return }
        for name in easels.names() {
            guard UUID(uuidString: name)?.uuidString == name, let pictures = easels.folder(name) else {
                if gone(name, in: SettingsSync.easelsName) { remove(name, in: easels, at: root.appendingPathComponent(name)) }
                continue
            }
            // An easel's picture folder, emptied file by file; it goes only once nothing is left.
            let parent = "\(SettingsSync.easelsName)/\(name)"
            for file in pictures.names() where gone(file, in: parent) { remove(file, in: pictures, at: root.appendingPathComponent("\(name)/\(file)")) }
            easels.remove(name, folder: true)
        }
    }

    /// Where a path under `Easels/` is in a bundle folder; nil when a part of it below the folder is a link, which a
    /// peer on a shared folder may plant to point elsewhere on this Mac. `unlink` removes such links (the links only) first.
    nonisolated static func bundleURL(_ path: String, in folder: URL, unlink: Bool = false) -> URL? {
        var url = folder
        let parts = path.split(separator: "/").map(String.init)
        for (i, part) in parts.enumerated() {
            url.appendPathComponent(part)
            guard Self.isLink(url) else { continue }
            // Through its folder's descriptor: a link swapped in above it fails rather than leads elsewhere.
            guard unlink, let parent = try? BundleDirectory(folder, path: Array(parts[..<i])), parent.isFile(part) == false,
                  parent.remove(part) else { return nil }
        }
        return url
    }

    nonisolated private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    /// Writes `data` at a bundle path through a file coordinator and a `BundleDirectory`, never through a link. `ready`
    /// runs once the coordinator lets it write: a test swaps a link in there.
    nonisolated static func coordinatedWrite(_ data: Data, to path: String, in folder: URL, ready: () -> Void = {}) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: folder.appendingPathComponent(path), options: .forReplacing,
                                                         error: &coordinationError) { _ in
            ready()
            do { try BundleDirectory.write(data, to: path, in: folder) } catch { writeError = error }
        }
        if let e = coordinationError ?? writeError.map({ $0 as NSError }) { throw e }
    }

    /// iCloud's placeholder for a file it has not downloaded (before macOS 14).
    private func placeholder(of url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(SettingsSync.placeholderName(for: url.lastPathComponent))
    }

    /// A file not downloaded yet, or (iCloud before macOS 14) only its placeholder: asked for, and looked
    /// at again when it has arrived. Since macOS 14 reading it would wait for the download on the main thread.
    private func isArriving(_ url: URL) -> Bool {
        let status = downloadStatus(url)
        guard FileManager.default.fileExists(atPath: placeholder(of: url).path) || (status != nil && status != .current) else { return false }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return true
    }

    nonisolated static func coordinatedRead(_ url: URL) -> Data? {
        var data: Data?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: .withoutChanges, error: nil) { u in
            data = try? Data(contentsOf: u)
        }
        return data
    }

    /// Files read under one claim on all of them, each nil when it isn't there; nil when the coordinator refused the claim.
    nonisolated static func coordinatedRead(_ urls: [URL]) -> [Data?]? {
        guard !urls.isEmpty else { return [] }
        final class Read: @unchecked Sendable { var files: [Data?]? }
        let intents = urls.map { NSFileAccessIntent.readingIntent(with: $0, options: .withoutChanges) }
        let read = Read(), done = DispatchSemaphore(value: 0)
        NSFileCoordinator(filePresenter: nil).coordinate(with: intents, queue: OperationQueue()) { error in
            if error == nil { read.files = intents.map { try? Data(contentsOf: $0.url) } }
            done.signal()
        }
        done.wait()
        return read.files
    }

    /// An easel file or picture at a bundle path, read through a `BundleDirectory`: nil for a link, a FIFO or a device.
    /// `ready` runs once the coordinator lets it read: a test swaps one in there.
    nonisolated static func coordinatedRead(_ path: String, in folder: URL, ready: () -> Void = {}) -> Data? {
        var data: Data?
        // On the bundle folder: the coordinator opens what it is given, and waits for ever on a FIFO a peer put there.
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: folder, options: .withoutChanges, error: nil) { _ in
            ready()
            data = BundleDirectory.read(path, in: folder)
        }
        return data
    }

    /// What a folder holds (SettingsSync.folderState decides), or the pictures to hash before it is known.
    private func look(at folder: URL) -> Look {
        var states: [String: SyncFileState] = [:]
        var data: [String: Data] = [:]
        let names = [SettingsSync.manifestName] + SettingsSync.fileNames
        let present = names.filter { name in
            guard isArriving(folder.appendingPathComponent(name)) else { return true }
            states[name] = .downloading
            return false
        }
        // One claim on all of them at once, a round trip to the coordinator where a claim a file took one each.
        coordinatedReads += 1
        if let read = Self.coordinatedRead(present.map { folder.appendingPathComponent($0) }) {
            for (name, bytes) in zip(present, read) {
                (states[name], data[name]) = bytes.map { (.present(hash: Self.hash($0)), $0) } ?? (.missing, nil)
            }
        } else {
            // The coordinator refused the claim: each file is claimed alone, as a missing one must not read as the bundle gone.
            for name in present { (states[name], data[name]) = fileState(folder.appendingPathComponent(name)) }
        }
        let manifestData = data.removeValue(forKey: SettingsSync.manifestName)
        let manifest = manifestData.flatMap { try? Self.decoder.decode(SyncManifest.self, from: $0) }
        let manifestState: SyncManifestState
        switch states.removeValue(forKey: SettingsSync.manifestName) {
        case .downloading?: manifestState = .downloading
        case .present?: manifestState = manifest.map { .read($0) } ?? .unreadable(version: manifestData.flatMap(SettingsSync.manifestVersion(in:)))
        default: manifestState = .missing
        }
        var unseen: [PictureWork.Step] = []
        if let easels = manifest?.easels {
            states.merge(easelStates(easels, in: folder, unseen: &unseen)) { a, _ in a }
        }
        var bundle: Bundle?
        let hashes = states.compactMapValues { if case .present(let h) = $0 { h } else { nil } }
        if let manifest, SettingsSync.isComplete(manifest, hashes: hashes),
           let sidebar = hashes[SettingsSync.sidebarName], let settings = hashes[SettingsSync.settingsName],
           let (document, appSettings) = decoded(sidebar: sidebar, settings: settings, from: data) {
            switch manifest.easels.map({ decodedEasels($0, in: folder) }) {
            case .some(nil): break // An easel that doesn't decode leaves the bundle unread, as an unreadable sidebar does.
            case let easels: bundle = Bundle(document: document, settings: appSettings, keybindings: data[SettingsSync.keybindingsName] ?? Data("{}".utf8),
                                             easels: easels ?? nil, folder: folder, settingsData: data[SettingsSync.settingsName])
            }
        }
        let state = SettingsSync.folderState(manifest: manifestState, files: states, readable: bundle != nil)
        folderState = state
        if !unseen.isEmpty, state != .newer { return .hashing(unseen) }
        switch state {
        case .empty: return .none
        case .arriving where !SettingsSync.isLacking(manifest: manifestState, files: states): return .downloading
        case .newer: return .newer
        case .mixed, .arriving:
            var files = hashes
            if let manifestData { files[SettingsSync.manifestName] = Self.hash(manifestData) }
            return .mixed(files, wroteManifest: manifest.map(isOwn) ?? false, lacking: state == .arriving)
        case .whole:
            guard let manifest, let bundle else { return .downloading }
            return .bundle(manifest, bundle)
        }
    }

    /// One of a bundle's top files as a look finds it, with its bytes when it is there. One on its way is asked for, not read.
    private func fileState(_ url: URL) -> (SyncFileState, Data?) {
        if isArriving(url) { return (.downloading, nil) }
        coordinatedReads += 1
        guard let data = Self.coordinatedRead(url) else { return (.missing, nil) }
        return (.present(hash: Self.hash(data)), data)
    }

    /// The folder's sidebar and settings, decoded only when their bytes are new: an unchanged
    /// bundle is decoded once, not at every look (#615).
    private func decoded(sidebar: String, settings: String, from data: [String: Data]) -> (SidebarDocument, AppSettings)? {
        if let last = lastDecoded, last.sidebar == sidebar, last.settings == settings { return (last.document, last.appSettings) }
        guard let sidebarData = data[SettingsSync.sidebarName], let settingsData = data[SettingsSync.settingsName],
              let document = try? Self.decoder.decode(SidebarDocument.self, from: sidebarData),
              let appSettings = try? Self.decoder.decode(AppSettings.self, from: settingsData) else { return nil }
        folderDecodes += 1
        lastDecoded = (sidebar, settings, document, appSettings)
        return (document, appSettings)
    }

    /// The easel files and pictures a manifest names, as `look` reports the three files; a bad path is never read.
    /// A file whose size and date are as before is not read again (#615). A picture not hashed yet goes in `unseen`.
    private func easelStates(_ paths: [String: String], in folder: URL, unseen: inout [PictureWork.Step]) -> [String: SyncFileState] {
        var states: [String: SyncFileState] = [:]
        for path in paths.keys {
            guard let (_, picture) = SettingsSync.easelPath(path) else { continue }
            guard let url = Self.bundleURL(path, in: folder) else { states[path] = .missing; continue }
            if isArriving(url) {
                states[path] = .downloading
                continue
            }
            switch picture == nil ? fileHash(path, in: folder).map(Seen.hash) ?? .absent : seen(url) {
            case .hash(let hash): states[path] = .present(hash: hash)
            case .absent, .unreadable: states[path] = .missing
            case .unseen:
                unseen.append(.hash(path, in: folder))
                states[path] = .downloading
            }
        }
        return states
    }

    /// The folder's easels by id, decoded only when their bytes are new; nil when one doesn't decode.
    private func decodedEasels(_ paths: [String: String], in folder: URL) -> [UUID: Easel]? {
        var easels: [UUID: Easel] = [:], byHash: [String: Easel] = [:]
        for (path, hash) in paths {
            guard let (id, picture) = SettingsSync.easelPath(path), picture == nil else { continue }
            let read = { () -> Easel? in
                guard let data = Self.coordinatedRead(path, in: folder) else { return nil }
                self.easelReads += 1
                return Self.hash(data) == hash ? self.decodeEasel(data) : nil
            }
            guard let easel = folderEasels[hash] ?? read(), easel.id == id else { return nil }
            easels[id] = easel
            byHash[hash] = easel
        }
        folderEasels = byHash
        return easels
    }

    /// The `cra://debug?sync=` readout: what the last look found and what this Mac does about it.
    func readout() -> String {
        let since = mixWait.since.map { "\(Int(clock.now.timeIntervalSince($0)))s" } ?? "-"
        return "folder=\(folderState.map { "\($0)" } ?? "-") awaiting=\(awaitingDownload) mixedFor=\(since) asking=\(pendingChoice?.device ?? "-") "
            + "lastWritten=\(state.lastWritten?.writtenAt.timeIntervalSince1970 ?? 0) error=\(error ?? "-") "
            + "encodes=\(localEncodes) decodes=\(folderDecodes) easelReads=\(easelReads) writes=\(bundleWrites)"
            + (cloud == nil && zoneSetting() == .standard ? "" : " zone=\(cloudZoneSetting.readout)")
            // Settings ▸ Sync ▸ Sync through CloudKit, wherever it's on or could be.
            + (cloudKitSigned || state.throughCloudKit || cloudKitForced
                ? " cloudKitSwitch=\(state.throughCloudKit ? "on" : "off") signedForCloudKit=\(cloudKitSigned) throughCloudKit=\(cloud != nil)" : "")
            + (cloud == nil ? "" : " cloudKit=\(cloudAvailability.map { "\($0)" } ?? "-") round=\(cloudOutcome ?? "-") copiesToDocuments=\(cloudRoute.copiesToDocuments) "
                                + "progress=\(cloudProgress.map { "\($0)" } ?? "-") \(cloudDetails.readout)")
    }

    /// `merge`: what changed here since the bundle it was written from stays (SidebarMerge). Pictures this Mac lacks
    /// come first, on a picture task that runs `retry` when done; Import copies them before it applies, with no `retry`.
    /// - Returns: false when a canvas took a change it saves in a moment, or a picture task copies first: this look
    ///   writes nothing.
    /// - Throws: when an easel or a picture could not be copied or saved. Nothing else is applied then.
    @discardableResult
    private func apply(_ manifest: SyncManifest, _ bundle: Bundle, merge: Bool = true, remember: Bool = true,
                       retry: (@MainActor () -> Void)?) throws -> Bool {
        // An easel folder this Mac can't list or read is no proof of easels gone: merged with it, the other Mac's edits
        // would be lost, and the bundle remembered. Held, as a write is, and tried again at the next look.
        let here = localEasels()
        if bundle.easels != nil, here.holds {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSLocalizedDescriptionKey: Self.unreadableEasels(here)])
        }
        let base = merge ? history.baseEasels(for: manifest) : nil
        let copies = try picturesLacking(manifest, bundle, base: base)
        if !copies.isEmpty {
            guard let retry else {
                // Import copied them: one lacking now went from this Mac since.
                let names = copies.compactMap { if case .take(_, _, let target, _) = $0 { target.lastPathComponent } else { nil } }
                throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey:
                    "The picture \(names.joined(separator: ", ")) went from this Mac while Cra imported it. Import again to copy it."])
            }
            // Applied again once they are copied.
            picturesOffMain(copies) { [weak self] failed in
                guard let self else { return }
                if let failed { easelsNotSaved(manifest, failed) } else { retry() }
            }
            return false
        }
        // Before the sidebar: a synced row `easel://<id>` must not open a blank easel that saves over the real one.
        let easels = try applyEasels(manifest, bundle, base: base)
        var document = bundle.document
        var settings = bundle.settings
        if merge, var base = history.base(for: manifest) {
            let local = localBundle()
            // An archive pass that ran before a look on the other Mac reached it is undone (SyncAutoArchive): the base
            // forgets the tab, so the merge keeps the copy one Mac still has.
            let localIDs = Set(local.document.items.map(\.id)), remoteIDs = Set(bundle.document.items.map(\.id))
            let archivedHere = Dictionary(store.autoArchivedTabs.map { ($0.id, $0.at) }, uniquingKeysWith: max)
                .filter { !localIDs.contains($0.key) && remoteIDs.contains($0.key) }
            let archivedThere = manifest.autoArchivedTabs.filter { localIDs.contains($0.key) && !remoteIDs.contains($0.key) }
            let back = SyncAutoArchive.undone(archived: archivedHere, seen: bundle.document.lastActive, limit: store.autoArchiveChoice(forTab:))
                .union(SyncAutoArchive.undone(archived: archivedThere, seen: local.document.lastActive, limit: store.autoArchiveChoice(forTab:)))
            if !back.isEmpty {
                CraLog.note("sync: \(back.count) tabs archived before a look on the other Mac arrived stay in the sidebar")
                base = base.removing(back)
            }
            document = SidebarMerge.merge(base: base, local: local.document, remote: bundle.document)
            // With no settings in an older history, take every choice the remote file supplies.
            let baseSettings = history.baseSettings(for: manifest) ?? local.settings
            settings = SettingsMerge.merge(base: baseSettings, local: local.settings, remote: bundle.settings, remoteData: bundle.settingsData)
            CraLog.note("sync: \(manifest.device)'s bundle merged with what changed here since the one it was written from")
        } else if merge {
            // No bundle in common (#1199): put together with what is here, nothing deleted, not applied whole.
            let local = localBundle()
            document = SidebarMerge.mergeWithoutBase(local: local.document, remote: bundle.document)
            settings = SettingsMerge.mergeWithoutBase(local: local.settings, remote: bundle.settings, remoteData: bundle.settingsData)
            CraLog.note("sync: \(manifest.device)'s bundle has no bundle in common with this Mac; put together with this sidebar, nothing deleted")
        }
        store.replace(document: document)
        store.forgetAutoArchived(Set(document.items.map(\.id)))
        store.settings = store.settings.applyingSynced(settings)
        try? bundle.keybindings.write(to: AppPaths.file(SettingsSync.keybindingsName), options: .atomic)
        keybindingsChanged()
        if easels.changed { easelsChanged(easels.removed) }
        guard remember else { return !easels.onCanvas }
        state.lastApplied = manifest
        if let id = manifest.id {
            // `[]` for a bundle without easels, nil for an older Cra's: only the first deletes what the base had.
            let sent = bundle.easels.map { $0.values.sorted { SettingsSync.precedes($0.id, $1.id) } }
            history.remember(id, bundle.document, settings: bundle.settings, easels: sent, from: manifest.deviceID)
            historyFile.save(history)
        }
        // What is here now is what the folder holds: nothing to write back until something changes
        // here. This Mac's own hashes, since a repaired sidebar need not encode to the same bytes.
        // A merge that kept something changed here differs from the folder's: it goes up on this look.
        // Easels were written as the bundle's bytes; an older Cra's bundle, which names none, gets this Mac's back.
        let same = document == bundle.document && settings == bundle.settings
        let hashes = same ? localHashes() ?? manifest.files : manifest.files
        state.lastWritten = SyncManifest(device: manifest.device, deviceID: manifest.deviceID, writtenAt: manifest.writtenAt, files: hashes,
                                         easels: manifest.easels)
        writtenShape = same && localEasels().matches(manifest.easels) ? currentShape() : nil
        if manifest.deviceID != deviceID, !state.devices.contains(manifest.device) { state.devices.append(manifest.device) }
        otherDevices = state.devices
        folderSynced(manifest.writtenAt)
        error = nil
        stateFile.save(state)
        return !easels.onCanvas
    }

    /// An easel file that changed since the look found its bundle whole: the other Mac writes its easels before its
    /// manifest, so this is its next bundle on the way, not a failure. Import says so, as nothing writes an export.
    struct BundleChanged: LocalizedError {
        let path: String
        var errorDescription: String? { L10n.tr("\(path) changed while Cra read it. Try again.") }
    }

    /// Settings shows why this Mac stopped syncing: an easel it could not save. The next look tries again; a bundle
    /// Use That Sidebar couldn't apply is not asked about again.
    private func easelsNotSaved(_ manifest: SyncManifest, _ reason: String) {
        error = L10n.tr("Easels from \(manifest.device) could not be saved on this Mac: \(reason)")
        if !hasSynced { failedChoice = manifest }
        CraLog.fault("sync: \(manifest.device)'s easels not applied, tried again at the next look: \(reason)")
    }

    /// What an apply did to the easels: whether any changed, the ones it deleted, and whether a canvas took a change.
    private struct EaselChanges {
        var changed = false
        var removed: Set<UUID> = []
        var onCanvas = false
    }

    /// The easels the other Mac changed since `base` merged into this Mac's (no base: add and overwrite, delete nothing).
    /// Every save before any deletion or canvas change: one that throws leaves the next try what to delete and close.
    private func applyEasels(_ manifest: SyncManifest, _ bundle: Bundle, base: [Easel]?) throws -> EaselChanges {
        var changes = EaselChanges()
        // An older Cra's bundle: its easels are unknown, and this Mac's stay as they are.
        guard let remote = bundle.easels, let paths = manifest.easels, let from = bundle.folder else { return changes }
        let base = Self.byID(base)
        let touched = Self.touched(remote, base: base).sorted(by: SettingsSync.precedes)
        var bytes: [UUID: Data] = [:]
        for (path, hash) in paths {
            guard let (id, picture) = SettingsSync.easelPath(path), picture == nil, touched.contains(id) else { continue }
            guard let data = Self.coordinatedRead(path, in: from), Self.hash(data) == hash else { throw BundleChanged(path: path) }
            bytes[id] = data
        }
        let local = localEasels().easels
        let fm = FileManager.default
        var open: [UUID] = [], deleted: [UUID] = []
        for id in touched {
            // Asked without a change: a tab has it open, and its canvas takes the change once every save is done.
            if changeOpenEasel(id, { $0 }) {
                open.append(id)
                continue
            }
            let r = remote[id]
            let merged = Easel.merge(base: base?[id], local: local[id], remote: r)
            guard merged != local[id] else { continue }
            changes.changed = true
            guard let merged else {
                deleted.append(id)
                continue
            }
            // Taken unchanged, as the bundle's bytes: their hash is the manifest's, and nothing goes back.
            let data = try merged == r ? bytes[id] ?? Self.encoder.encode(merged) : Self.encoder.encode(merged)
            let target = localURL("\(SettingsSync.easelsName)/\(id.uuidString).json")
            try fm.createDirectory(at: easelFolder, withIntermediateDirectories: true)
            try JSONStore<Easel>.replace(target, with: data)
            know(target, hash: Self.hash(data))
        }
        for id in deleted {
            EaselFolder.remove(id, in: easelFolder)
            changes.removed.insert(id)
        }
        for id in open {
            let b = base?[id], r = remote[id]
            var onCanvas: Easel?? = .none
            _ = changeOpenEasel(id) { here in
                let merged = Easel.merge(base: b, local: here, remote: r)
                if merged != here { onCanvas = .some(merged) }
                return merged
            }
            guard let merged = onCanvas else { continue }
            changes.changed = true
            changes.onCanvas = true
            if merged == nil { changes.removed.insert(id) }
        }
        return changes
    }

    private static func byID(_ easels: [Easel]?) -> [UUID: Easel]? {
        easels.map { Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    }

    /// The easels a bundle changed since `base`: each it holds or `base` holds that the two don't agree on.
    private static func touched(_ remote: [UUID: Easel], base: [UUID: Easel]?) -> Set<UUID> {
        Set(remote.keys).union(base.map { Array($0.keys) } ?? []).filter { base?[$0] != remote[$0] }
    }

    /// The bundle's pictures this Mac lacks, for each easel it has or takes, also one the other Mac didn't change: a
    /// picture it lacked when it last wrote and got back since comes with the next bundle (#5).
    private func picturesLacking(_ manifest: SyncManifest, _ bundle: Bundle, base: [Easel]?) throws -> [PictureWork.Step] {
        guard let remote = bundle.easels, let paths = manifest.easels, let from = bundle.folder else { return [] }
        let touched = Self.touched(remote, base: Self.byID(base)), local = localEasels().easels
        var copies: [PictureWork.Step] = []
        for (path, hash) in paths.sorted(by: { $0.key < $1.key }) {
            guard let (id, picture) = SettingsSync.easelPath(path), picture != nil, remote[id] != nil,
                  touched.contains(id) || local[id] != nil else { continue }
            let target = localURL(path)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            guard Self.bundleURL(path, in: from) != nil else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: path]) }
            copies.append(.take(path, in: from, to: target, hash: hash))
        }
        return copies
    }

    // MARK: Pictures, off the main thread (#4)

    /// Picture reads, hashes and copies, which `runPictures` runs off the main thread. Pictures never change under their
    /// names, so one copied before the rest of a write or an apply is never wrong; a copy that fails stops the task.
    struct PictureWork: Sendable {
        enum Step: Sendable {
            /// A picture at a bundle path in a folder, hashed for a look.
            case hash(String, in: URL)
            /// This Mac's picture, copied to a bundle path in the folder unless one with its bytes is there, or one is on its way.
            case send(URL, to: String, in: URL, onItsWay: Bool)
            /// The folder's picture at a bundle path, copied into this Mac's easels when its bytes hash to the manifest's.
            case take(String, in: URL, to: URL, hash: String)
        }

        struct Result: Sendable {
            /// The files hashed or written, by path.
            var hashed: [String: Hashed] = [:]
            /// The files that couldn't be read, by path, with the time their attributes changed.
            var unreadable: [String: Date] = [:]
            /// The pictures the folder holds or has on its way after their sends, by bundle path, with their hashes.
            var sent: [String: String] = [:]
            var reads = 0
            /// Why a copy failed; no step after it ran.
            var failed: String?
        }

        var steps: [Step]
        /// The hashes known when it was handed over, by path: a file whose size and date are the same isn't read.
        var known: [String: Hashed]

        func run() -> Result {
            var result = Result()
            /// A file's hash, and its bytes when `read` read them now; nil when it isn't there or can't be read.
            func hashed(_ url: URL, _ read: () -> Data?) -> (hash: String, data: Data?)? {
                guard let found = SettingsSyncService.stat(url) else { return nil }
                if let k = result.hashed[url.path] ?? known[url.path], k.size == found.size, k.modified == found.modified { return (k.hash, nil) }
                guard let data = read() else {
                    result.unreadable[url.path] = SettingsSyncService.attributesChanged(url)
                    return nil
                }
                result.reads += 1
                let hash = SettingsSyncService.hash(data)
                result.hashed[url.path] = (found.size, found.modified, hash)
                return (hash, data)
            }
            func written(_ target: URL, hash: String) {
                if let found = SettingsSyncService.stat(target) { result.hashed[target.path] = (found.size, found.modified, hash) }
            }
            // A bundle file is read through a `BundleDirectory`, as a peer may have swapped in a link, a FIFO or a device since.
            for step in steps {
                do {
                    switch step {
                    case .hash(let path, let folder):
                        guard let url = SettingsSyncService.bundleURL(path, in: folder) else {
                            // Counts as missing until it changes.
                            let url = folder.appendingPathComponent(path)
                            result.unreadable[url.path] = SettingsSyncService.attributesChanged(url)
                            continue
                        }
                        _ = hashed(url) { SettingsSyncService.coordinatedRead(path, in: folder) }
                    case .send(let picture, let path, let folder, let onItsWay):
                        // One this Mac can't read stays out of the bundle, as one it lacks does.
                        guard let here = hashed(picture, { try? Data(contentsOf: picture) }) else { continue }
                        if onItsWay || SettingsSyncService.bundleURL(path, in: folder)
                            .flatMap({ url in hashed(url) { SettingsSyncService.coordinatedRead(path, in: folder) } })?.hash == here.hash {
                            result.sent[path] = here.hash
                            continue
                        }
                        guard let data = here.data ?? (try? Data(contentsOf: picture)) else {
                            result.unreadable[picture.path] = SettingsSyncService.attributesChanged(picture)
                            continue
                        }
                        do { try SettingsSyncService.coordinatedWrite(data, to: path, in: folder) } catch {
                            // A link or a file a peer put on its way, or a full disk: the write fails, and a later one tries again.
                            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey:
                                "The picture \(picture.lastPathComponent) could not be written: \(error.localizedDescription)"])
                        }
                        written(folder.appendingPathComponent(path), hash: here.hash)
                        result.sent[path] = here.hash
                    case .take(let path, let folder, let target, let hash):
                        guard let data = SettingsSyncService.coordinatedRead(path, in: folder), SettingsSyncService.hash(data) == hash else {
                            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: (path as NSString).lastPathComponent])
                        }
                        result.reads += 1
                        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try data.write(to: target, options: .atomic)
                        written(target, hash: hash)
                    }
                } catch {
                    result.failed = error.localizedDescription
                    return result
                }
            }
            return result
        }
    }

    /// Hands `steps` to a picture task, unless one runs: its caller looks again when done. Then what it read is known
    /// here, and `then` gets why a copy failed, if one did.
    private func picturesOffMain(_ steps: [PictureWork.Step], then: @escaping @MainActor (_ failed: String?) -> Void) {
        guard !steps.isEmpty, picturesRunning == nil else { return }
        let task = UUID()
        picturesRunning = task
        runPictures(PictureWork(steps: steps, known: fileHashes)) { [weak self] result in
            // Sync turned off, or on for another folder, since.
            guard let self, picturesRunning == task else { return }
            picturesRunning = nil
            take(result)
            then(result.failed)
        }
    }

    /// Export's and Import's `steps` on a picture task beside sync's, which `then` follows with what it did. Import
    /// `take`s the result; Export's stays its own.
    private func transferPictures(_ steps: [PictureWork.Step], then: @escaping @MainActor (PictureWork.Result) -> Void) {
        guard !steps.isEmpty else { return then(PictureWork.Result()) }
        runPictures(PictureWork(steps: steps, known: fileHashes)) { then($0) }
    }

    private func take(_ result: PictureWork.Result) {
        fileHashes.merge(result.hashed) { $1 }
        unreadableFiles.merge(result.unreadable) { $1 }
        for path in result.hashed.keys { unreadableFiles[path] = nil }
        easelReads += result.reads
        // A picture landed in, or couldn't be read from, an easel's own folder, which the listing's date doesn't cover.
        localEaselsMade?.folderModified = nil
    }

    // MARK: Pins from the iPhone (PhonePins)

    /// Carries out the requests in the phones' files (`phone-pins-<device>.json`) that this Mac and the folder's manifest
    /// haven't handled, and remembers them as handled. Whether this Mac handled one the folder's manifest doesn't list
    /// yet: its bundle then goes up now, so the phone stops asking.
    private func carryOutPhonePins(in folder: URL, listed manifest: SyncManifest) -> Bool {
        let before = state.phonePinsHandled
        let listed = manifest.phonePinsHandled
        let known = Set(before.keys).union(listed.keys)
        let waiting = phonePinFolders(folder).flatMap(phonePinRequests(in:)).filter { !known.contains($0.id) }
        var handled: [UUID] = []
        if !waiting.isEmpty {
            let plan = PhonePins.plan(waiting, in: store.document, handled: known, now: clock.now)
            handled = plan.handled
            if !plan.steps.isEmpty {
                CraLog.note("sync: \(plan.steps.count) pins from the iPhone carried out")
                store.applyPhonePins(plan.steps)
            }
        }
        let list = PhonePins.handledList(before, adding: handled, listed: listed, now: clock.now)
        if list != before {
            state.phonePinsHandled = list
            stateFile.save(state)
        }
        return handled.contains { listed[$0] == nil }
    }

    /// The folders the phones' requests are read in (CloudSyncRoute.phonePinsFolders): the one this Mac syncs, and on
    /// CloudKit the Documents container too while this Mac keeps a copy there, as an older iPhone app writes its file only
    /// there (#1670). A request read in both is carried out once (PhonePins.plan).
    private func phonePinFolders(_ folder: URL) -> [URL] {
        guard cloud != nil, location == .iCloud, cloudRoute.folder == .mirror else { return [folder] }
        return cloudRoute.phonePinsFolders.compactMap {
            switch $0 {
            case .mirror: folder
            case .documents: iCloudContainer.map(Self.bundleFolder(inContainer:))
            }
        }
    }

    /// Whether a folder, the Documents copy (#1670) or the mirror (#2814), holds a phone's request this Mac hasn't handled:
    /// a CloudKit round then looks at the mirror, which carries it out, though no bundle came from the zone.
    private func phonePinsWaiting(in folder: URL?) -> Bool {
        guard let folder else { return false }
        let known = state.phonePinsHandled
        return phonePinRequests(in: folder).contains { known[$0.id] == nil }
    }

    /// Every phone's requests in the folder. A file iCloud hasn't downloaded is asked for, and read at a later look.
    private func phonePinRequests(in folder: URL) -> [PhonePins.Request] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        var requests: [PhonePins.Request] = []
        for name in Set(names.compactMap { PhonePins.isFileName($0) ? $0 : PhonePins.fileName(placeholder: $0) }).sorted() {
            let url = folder.appendingPathComponent(name)
            if !names.contains(name) || downloadStatus(url).map({ $0 != .current }) == true {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                continue
            }
            guard let data = Self.coordinatedRead(name, in: folder), let file = try? Self.decoder.decode(PhonePins.self, from: data),
                  file.version <= PhonePins.currentVersion else { continue }
            requests += file.requests
        }
        return requests
    }

    // MARK: Watching

    private func startWatching() {
        stopWatching()
        guard let folder else { return }
        startPoller()
        watcher = Self.watch(folder) { [weak self] in MainActor.assumeIsolated { self?.folderChanged() } }
        // Every easel save or removal renames in this folder: a change there goes up soon, as the sidebar's does (#598).
        try? FileManager.default.createDirectory(at: easelFolder, withIntermediateDirectories: true)
        easelWatcher = Self.watch(easelFolder) { [weak self] in MainActor.assumeIsolated { self?.changedHere() } }
        // iCloud: a download finishing changes no directory entry the source sees; the metadata
        // query reports it (and every other change in the container's Documents).
        if case .iCloud? = location, cloud == nil, ProcessInfo.processInfo.environment["CRA_SYNC_ICLOUD_DIR"] == nil {
            let query = NSMetadataQuery()
            query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
            query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
            for name in [NSNotification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
                queryObservers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.folderChanged() }
                })
            }
            query.start()
            metadataQuery = query
        }
    }

    private func startPoller() {
        poller?.cancel()
        poller = clock.every(pollPace.interval) { [weak self] in
            guard let self, pollPace.looks(secondsSinceInput: secondsSinceInput(),
                                           sinceLastLook: lastPollerLook.map { self.clock.now.timeIntervalSince($0) } ?? .infinity)
            else { return }
            pollerLook()
        }
    }

    private func pollerLook() {
        lastPollerLook = clock.now
        // CloudKit: a round fetches what other Macs saved, and looks at the mirror after.
        if cloud != nil, location == .iCloud { scheduleCloudRound() } else { poll() }
    }

    /// Cra came forward or went behind other apps (the app delegate): the poller keeps SyncPollPace's interval, and
    /// coming forward it looks right away for what a missed event left behind (#2224).
    func appBecame(active: Bool) {
        let interval = pollPace.interval
        let looksNow = pollPace.appBecame(active: active)
        guard poller != nil else { return }
        if pollPace.interval != interval { startPoller() }
        if looksNow { pollerLook() }
    }

    /// Calls `changed` on `queue` when an entry in `folder` is added, renamed or removed, until cancelled.
    static func watch(_ folder: URL, on queue: DispatchQueue = .main, _ changed: @escaping () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    /// The folder changed (its watcher, or iCloud's metadata query). A provider writes a bundle file by file; one look
    /// after the last of them. That look writes what changed here only if it finds another Mac's bundle (#1707).
    func folderChanged() {
        watcherDebounce?.cancel()
        watcherDebounce = clock.after(1) { [weak self] in self?.poll(afterFolderChange: true) }
    }

    private func stopWatching() {
        poller?.cancel()
        poller = nil
        watcherDebounce?.cancel()
        watcherDebounce = nil
        writeSoon?.cancel()
        writeSoon = nil
        useRemoteSoon?.cancel()
        useRemoteSoon = nil
        watcher?.cancel()
        watcher = nil
        easelWatcher?.cancel()
        easelWatcher = nil
        metadataQuery?.stop()
        metadataQuery = nil
        for o in queryObservers { NotificationCenter.default.removeObserver(o) }
        queryObservers = []
    }
}

// MARK: CloudKit

extension SettingsSyncService {
    /// Before `start()`: this copy can sync through CloudKit when Settings ▸ Sync ▸ "Sync through CloudKit" (or
    /// CRA_SYNC_CLOUDKIT=1) asks for it. `signed`: the build is signed for CloudKit (CloudSync.signedForCloudKit); `make`
    /// makes the mirror on the real transport, and runs only when the switch's decision says CloudKit (CloudKitSwitch),
    /// so an unsigned build never makes a CKContainer.
    func offerCloudKit(signed: Bool, environment: [String: String] = ProcessInfo.processInfo.environment,
                       make: @escaping @MainActor () -> CloudSyncMirror?) {
        cloudKitSigned = signed
        cloudKitForced = CloudKitSwitch(setting: false, environment: environment, signed: signed).forced
        makeCloudMirror = make
    }

    /// Settings ▸ Sync ▸ "Sync through CloudKit" on this Mac (sync.json).
    var cloudKitSwitch: CloudKitSwitch {
        CloudKitSwitch(setting: state.throughCloudKit, forced: cloudKitForced, signed: cloudKitSigned)
    }

    /// The person flipped "Sync through CloudKit". It takes effect now, without a restart. On: "Sync with iCloud", if on,
    /// moves to the zone as turning it on through CloudKit does (a round first, then the question about another Mac's
    /// bundle). Off: it goes back to the Documents container, where with iCloud Drive on this Mac kept its copy (option
    /// A), so nothing is asked; with iCloud Drive off there's nowhere to go, and it goes off, its line saying why.
    /// Returns the account check it started, which a test waits for.
    @discardableResult
    func setThroughCloudKit(_ on: Bool) -> Task<Void, Never>? {
        guard cloudKitSwitch.canChange, state.throughCloudKit != on else { return nil }
        state.throughCloudKit = on
        stateFile.saveNow(state)
        CraLog.note("sync: Sync through CloudKit turned \(on ? "on" : "off")")
        if cloudKitSwitch.usesCloudKit { return startCloudKit() }
        stopCloudKit()
        return nil
    }

    /// From the Documents container (or from nothing) to CloudKit: the mirror is made, and the account check decides.
    private func startCloudKit() -> Task<Void, Never>? {
        guard cloud == nil, let mirror = makeCloudMirror?() else { return nil }
        if case .iCloud? = location {
            stopWatching()
            error = nil
            movingToCloudKit = true
        }
        useCloudKit(mirror)
        // Not before CloudKit says the account is there.
        iCloudAvailable = false
        return Task { @MainActor [weak self] in await self?.refreshCloudAccount() }
    }

    /// From CloudKit back to the Documents container: the mirror and everything about its rounds go; a round still
    /// running finds itself dropped (`cloud` is another) and stops.
    private func stopCloudKit() {
        guard cloud != nil else { return }
        let wasOn = location == .iCloud
        stopWatching()
        if let observer = cloudAccountObserver { NotificationCenter.default.removeObserver(observer) }
        cloudAccountObserver = nil
        accountRetry?.cancel()
        accountRetry = nil
        accountCheck = nil
        cloudResume?.cancel()
        cloudResume = nil
        cloud = nil
        cloudAvailability = nil
        cloudRoute = CloudSyncRoute(folder: nil, copiesToDocuments: false)
        cloudProgress = nil
        cloudOutcome = nil
        cloudDetails = CloudSyncDetails()
        cloudDetails.push = registeredForPush
        cloudRunning = false
        cloudAgain = false
        pollAfterCloud = false
        refetchAfterRound = false
        enablingCloud = false
        movingToCloudKit = false
        cloudPause = CloudSyncPause()
        showCloudFailure(nil)
        if wasOn {
            folder = nil
            awaitingDownload = false
            // Nothing to go back to: iCloud Drive is off, or this Mac never synced on the Documents container nor through
            // the zone yet (the question about the zone's bundle still open). Sync goes off; the switch's line says why.
            if !hasDriveIdentity() || pendingChoice != nil || !hasSynced {
                disable()
            } else {
                error = nil
                lastSync = state.lastWritten?.writtenAt ?? state.lastApplied?.writtenAt
            }
        }
        // Resumes on the Documents container, or says why "Sync with iCloud" can't run there.
        resolveICloud()
    }

    /// This build syncs through CloudKit: "Sync with iCloud" keeps its bundle in `mirror`'s folder. Before `start()`, or
    /// when "Sync through CloudKit" is turned on.
    func useCloudKit(_ mirror: CloudSyncMirror) {
        cloud = mirror
        if case .iCloud? = location {
            folder = nil
            // "Synced" is when a round last left this Mac and iCloud in step, not when the mirror was written.
            lastSync = mirror.state.upToDateAt
            cloudProgress = mirror.progress
        }
        if let name = mirror.accountChanged {
            cloudAccountObserver = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resolveICloud() }
            }
        }
    }

    /// Asks CloudKit about the iCloud account and turns the switch on or off by it (CloudSyncAvailability, CloudSyncRoute).
    /// Sync that was on resumes in the mirror; with no account it waits, with a line that says why.
    func refreshCloudAccount() async {
        guard let cloud else { return }
        let account = await askAccount(cloud)
        // "Sync through CloudKit" was turned off (or off and on) meanwhile: this answer is about a mirror that's gone.
        guard self.cloud === cloud else { return }
        cloudDetails.account = account
        // iCloud couldn't say (or didn't answer in time): ask again in 30 seconds, as the switch's line promises; in the
        // background too, where the poller looks every 5 minutes (#2224): one question, only until iCloud answers.
        accountRetry?.cancel()
        accountRetry = account.asksAgain ? clock.after(Self.pollInterval) { [weak self] in
            Task { @MainActor [weak self] in await self?.refreshCloudAccount() }
        } : nil
        let drive = hasDriveIdentity(), zone = cloudZoneSetting
        // An invalid test zone: the switch stays off, so no round runs and nothing reaches CloudKit.
        let availability = CloudSyncAvailability.choose(cloudKit: true, account: account, hasDriveIdentity: drive, zone: zone)
        cloudAvailability = availability
        // A test zone never copies to or takes from the Documents container, whatever iCloud Drive is.
        cloudRoute = CloudSyncRoute.choose(availability, hasDriveIdentity: drive, testZone: zone.zone?.isTest == true)
        iCloudAvailable = availability == .cloudKit
        if cloudRoute.copiesToDocuments, iCloudContainer == nil {
            if let dir = ProcessInfo.processInfo.environment["CRA_SYNC_ICLOUD_DIR"] {
                iCloudContainer = URL(fileURLWithPath: dir, isDirectory: true)
            } else {
                iCloudContainer = await Task.detached(priority: .utility) { FileManager.default.url(forUbiquityContainerIdentifier: nil) }.value
                guard self.cloud === cloud else { return }
            }
        }
        if !registeredForPush, CloudSync.registersForPush(availability, hasPushEntitlement: hasPushEntitlement()) {
            registeredForPush = true
            cloudDetails.push = true
            registerForPush()
        }
        guard iCloudAvailable else { iCloudGone(availability.reason ?? ""); return }
        guard case .iCloud? = location else { return }
        // "Sync through CloudKit" turned on while this synced through the Documents container: on again through the zone,
        // as turning "Sync with iCloud" on does, so another Mac's bundle there is asked about before anything goes up.
        if movingToCloudKit {
            movingToCloudKit = false
            if case .failed(let reason) = enableICloud() { error = reason }
            return
        }
        if enablingCloud { scheduleCloudRound(); return }
        resumeICloud()
        scheduleCloudRound()
    }

    /// A bundle was written into the folder or applied from it. Without CloudKit that is the sync (iCloud Drive or the
    /// provider moves the folder); with it the folder is the mirror on this Mac, so the line says what's on the way, and
    /// "Synced" waits for a round that leaves nothing to send (`cloudRoundEnded`).
    private func folderSynced(_ date: Date) {
        if let cloud, location == .iCloud {
            cloudProgress = cloud.progress
            cloudDetails.waiting = cloud.waitingRecords
        } else {
            lastSync = date
        }
    }

    /// After a round: where the mirror stands, and "Synced" now when the round went through and left this Mac and iCloud
    /// in step.
    private func cloudRoundEnded(_ cloud: CloudSyncMirror, wentThrough: Bool) {
        let progress = cloud.progress
        cloudProgress = progress
        cloudDetails.sent = cloud.lastSent
        cloudDetails.received = cloud.lastReceived
        cloudDetails.waiting = cloud.waitingRecords
        if wentThrough, progress == .upToDate {
            lastSync = clock.now
            cloud.noteUpToDate(clock.now)
        }
    }

    /// CloudKit's account, or `couldNotDetermine` when it hasn't answered `Account.deadline` seconds after this asked
    /// (on the service's clock). A check still out from before is waited on again rather than asked twice.
    private func askAccount(_ cloud: CloudSyncMirror) async -> CloudSyncAvailability.Account {
        let check = accountCheck ?? Task { @MainActor in await cloud.account() }
        accountCheck = check
        final class Once { var done = false }
        let once = Once()
        return await withCheckedContinuation { (answer: CheckedContinuation<CloudSyncAvailability.Account, Never>) in
            let deadline = clock.after(CloudSyncAvailability.Account.deadline) {
                guard !once.done else { return }
                once.done = true
                CraLog.note("sync: CloudKit didn't say within \(Int(CloudSyncAvailability.Account.deadline)) s whether the iCloud account is there")
                answer.resume(returning: .couldNotDetermine)
            }
            Task { @MainActor [weak self] in
                let account = await check.value
                if self?.accountCheck == check { self?.accountCheck = nil }
                guard !once.done else { return }
                once.done = true
                deadline.cancel()
                answer.resume(returning: account)
            }
        }
    }

    /// CloudKit: a bundle this Mac just wrote into the mirror goes up now rather than at the next poll.
    func sendUnsentBundle() {
        if let cloud, location == .iCloud, cloud.hasUnsentBundle { scheduleCloudRound() }
    }

    /// Settings ▸ Sync ▸ Details… ▸ Fetch Everything Again: the next round reads every record in the zone again, for a
    /// download that never became whole. A round running finishes first.
    func fetchEverythingAgain() {
        guard let cloud, location == .iCloud else { return }
        if cloudRunning { refetchAfterRound = true } else { cloud.fetchEverythingAgain() }
        scheduleCloudRound()
    }

    /// The zone this copy syncs through: the transport's, unless CRA_SYNC_CLOUDKIT_ZONE is invalid (then none).
    private var cloudZoneSetting: CloudSyncZone.Setting {
        let setting = zoneSetting()
        if case .invalid = setting { return setting }
        guard let zone = cloud?.zone else { return setting }
        return zone.isTest ? .test(zone) : .standard
    }

    /// `cra://debug?sync=deleteTestZone`: a test copy (CRA_SYNC_CLOUDKIT_ZONE) is done, and its zone goes from iCloud and
    /// from cloud-sync.json. Never CraSync. With "Sync with iCloud" still on, the next round makes the zone again: turn it
    /// off first. Returns the line the debug URL logs.
    func deleteTestZone() async -> String {
        if case .invalid = zoneSetting() { return "refused: zone=invalid" }
        guard let cloud else { return "refused: no CloudKit in this copy" }
        let zone = cloud.zone
        guard zone.isTest else { return "refused: zone=\(zone.name) is not a test zone" }
        guard !cloudRunning else { return "busy: a round is running, ask again" }
        cloudRunning = true
        defer { cloudRunning = false }
        do {
            guard try await cloud.deleteTestZone() else { return "refused: zone=\(zone.name) is not a test zone" }
        } catch {
            return "failed: zone=\(zone.name) \(error)"
        }
        cloudOutcome = "zone deleted"
        cloudProgress = cloud.progress
        cloudDetails.waiting = cloud.waitingRecords
        return "deleted zone=\(zone.name) syncOn=\(location == .iCloud)"
    }

    /// A silent push from the zone's subscription: another Mac saved.
    func remoteNotification() {
        guard cloud != nil, location == .iCloud else { return }
        scheduleCloudRound()
    }

    func scheduleCloudRound() {
        if cloudRunning { cloudAgain = true; return }
        startCloudRound { [weak self] in await self?.cloudRound() }
    }

    /// One round: the mirror fetches what changed in the zone, then downloads a newer bundle or uploads its own. A
    /// download is looked at right after (merged, applied or asked about, as with the Documents container), and what that
    /// look writes goes up in the next round.
    func cloudRound() async {
        guard let cloud, location == .iCloud, cloudRoute.folder == .mirror else { return }
        if cloudRunning { cloudAgain = true; return }
        // CloudKit asked Cra to slow down: the poll's, a push's or a write's round waits; one runs when the wait is over.
        // A write meanwhile cleared the line under the switch: it still says why nothing goes up.
        guard cloudPause.allows(clock.now) else { showCloudFailure(cloudFailureLine); return }
        cloudRunning = true
        if refetchAfterRound {
            refetchAfterRound = false
            cloud.fetchEverythingAgain()
        }
        cloudDetails.lastAttempt = clock.now
        var downloaded = false, wentThrough = false
        do {
            let outcome = try await cloud.sync()
            // "Sync through CloudKit" was turned off meanwhile: this round's mirror is gone, and so is what it did.
            guard self.cloud === cloud else { return }
            downloaded = outcome == .downloaded
            try await syncArchive(cloud)
            guard self.cloud === cloud else { return }
            wentThrough = true
            cloudOutcome = "\(outcome)"
            if outcome != .idle { CraLog.note("sync: CloudKit round \(outcome)") }
            cloudPause.reset()
            showCloudFailure(nil)
            cloudDetails.lastSuccess = clock.now
            cloudDetails.lastRound = switch outcome {
            case .downloaded: .downloaded
            case .uploaded: .uploaded
            case .idle: .idle
            case .waiting: .waiting
            }
            cloudDetails.lastFailure = nil
        } catch CloudSyncTransportError.rateLimited(let retryAfter) {
            guard self.cloud === cloud else { return }
            let wait = cloudPause.limited(retryAfter: retryAfter, at: clock.now)
            cloudOutcome = "rate limited for \(Int(wait))s"
            cloudDetails.lastRound = .rateLimited
            cloudDetails.lastFailure = .rateLimited
            showCloudFailure(CloudSyncFailure.rateLimited.line)
            CraLog.note("sync: CloudKit asked to wait \(Int(wait)) s")
            cloudResume?.cancel()
            cloudResume = clock.after(wait) { [weak self] in self?.scheduleCloudRound() }
            cloudRunning = false
            cloudAgain = false
            // A look asked for meanwhile, or a bundle already downloaded before syncArchive failed, still looks at the mirror; turning on waits for the round after the wait.
            if (downloaded || pollAfterCloud), !enablingCloud, location == .iCloud {
                pollAfterCloud = false
                poll()
            }
            cloudRoundEnded(cloud, wentThrough: false)
            return
        } catch {
            guard self.cloud === cloud else { return }
            cloudOutcome = "failed: \(error)"
            cloudDetails.lastRound = .failed
            cloudDetails.lastFailure = (error as? CloudSyncTransportError)?.failure ?? .onThisMac
            // Storage full or an account CloudKit doesn't take: said under the switch. A blip leaves the line as it is.
            if let line = (error as? CloudSyncTransportError)?.failure.line { showCloudFailure(line) }
            CraLog.note("sync: CloudKit round failed: \(error)")
        }
        // Option A: the Documents container is kept in step both ways while iCloud Drive is on, so an older Cra on
        // another Mac still syncs. While turning on nothing is taken: the zone's bundle is asked about first.
        let documents = cloudRoute.copiesToDocuments ? iCloudContainer.map(Self.bundleFolder(inContainer:)) : nil
        let took = await cloud.afterRound(documents: documents, downloaded: downloaded || enablingCloud, deviceID: deviceID)
        guard self.cloud === cloud else { return }
        cloudRunning = false
        guard location == .iCloud else { return }
        if enablingCloud {
            enablingCloud = false
            _ = enableMirror(cloud)
        } else if downloaded || took || pollAfterCloud || phonePinsWaiting(in: documents)
            || phonePinsWaiting(in: cloud.bundle) {
            pollAfterCloud = false
            poll()
        }
        // After the look: what it wrote is on its way, not synced.
        cloudRoundEnded(cloud, wentThrough: wentThrough)
        if cloudAgain {
            cloudAgain = false
            await cloudRound()
        }
    }

    /// The Archive through CloudKit (ArchiveSync, #2166): what left this Mac's Archive since the last round is noted, the
    /// zone's record is merged in (entries this Mac lacks, unless the tab is open here; entries the other Mac took out),
    /// and this Mac's record goes up when it differs from the zone's. Another Mac sent first: the next round merges theirs.
    private func syncArchive(_ cloud: CloudSyncMirror) async throws {
        store.waitForSecondaryLoad()
        let now = clock.now
        var open: [ArchivedItem] = []
        var gone = ArchiveSync.gone(seen: cloud.archiveLocal.seen, after: store.archive, known: cloud.archiveLocal.goneByID, now: now)
        if let data = cloud.remoteArchive(), let remote = ArchiveSync.decode(data) {
            let here = Set(remote.entries.map(\.id).filter { store.items[$0] != nil })
            let merged = ArchiveSync.merge(local: store.archive, gone: gone, remote: remote, inSidebar: here, now: now)
            gone = merged.gone
            open = merged.open
            if merged.added > 0 || merged.removed > 0 {
                store.takeSyncedArchive(merged.archive)
                CraLog.note("sync: Archive took \(merged.added) from iCloud, removed \(merged.removed)")
            }
        }
        try cloud.rememberArchive(ArchiveSync.Local(archive: store.archive, gone: gone, now: now))
        let payload = ArchiveSync.payload(archive: store.archive, gone: gone, open: open, now: now)
        // Nothing archived and nothing taken out: no record until there is (a Mac that never archived sends none).
        guard !payload.entries.isEmpty || !payload.gone.isEmpty || cloud.remoteArchive() != nil else { return }
        do {
            if try await cloud.sendArchive(ArchiveSync.encode(payload)) { CraLog.note("sync: Archive sent to iCloud") }
        } catch CloudSyncTransportError.changedOnServer {
            cloudAgain = true
        }
    }

    /// Shows why CloudKit rounds stopped under the switch (`error`), or takes the line away (nil) once a round went
    /// through. Any other error the service shows stays: only this line replaces or clears this line.
    private func showCloudFailure(_ line: String?) {
        if let line {
            if error == nil || error == cloudFailureLine { error = line }
        } else if let shown = cloudFailureLine, error == shown {
            error = nil
        }
        cloudFailureLine = line
    }

    /// The first round after "Sync with iCloud" was turned on is done: the mirror holds the zone's bundle, if it had one,
    /// and the service turns on against it as against the Documents container.
    private func enableMirror(_ cloud: CloudSyncMirror) -> Outcome {
        let outcome = enable(.iCloud, at: cloud.bundle)
        if case .failed(let reason) = outcome { error = reason }
        // The first Mac: its bundle, just written, goes up.
        sendUnsentBundle()
        return outcome
    }

    /// Whether this process is signed with `entitlement`.
    nonisolated static func signedWith(_ entitlement: String) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) != nil
    }
}
