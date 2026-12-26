import CraCore
import UIKit

/// The Mac's sidebar through CloudKit, for a Mac whose iCloud Drive is off (#2814): the zone, and the copy of it on this
/// phone (`SidebarBundle`) that `SyncedSidebar` reads beside the iCloud Documents container's. One look at a time, on
/// the main actor's queue; the work itself is off it.
@MainActor
enum CloudSidebar {
    /// Nil where CloudKit may not be used: a copy signed without it, the Simulator, and a test's launch unless it names a
    /// folder to stand in for the zone (`-CraCloudZone <folder>`).
    nonisolated static let bundle: SidebarBundle? = {
        let folder = LaunchOptions.dataDirectory.appendingPathComponent(CloudSync.mirrorFolderName, isDirectory: true)
            .appendingPathComponent(SettingsSync.folderName, isDirectory: true)
        if let path = LaunchOptions.value("CraCloudZone") {
            return SidebarBundle(folder: folder, zone: FolderSidebarZone(folder: URL(fileURLWithPath: path, isDirectory: true)))
        }
        guard LaunchOptions.value("CraSyncDir") == nil, LaunchOptions.value("CraDataDir") == nil else { return nil }
        #if targetEnvironment(simulator)
        return nil
        #else
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }
        guard MobileCloudSidebar.signedForCloudKit(profile: profile) else { return nil }
        return SidebarBundle(folder: folder, zone: CloudKitSidebarZone())
        #endif
    }()

    /// The kept bundle's folder, once a Mac's bundle is in it.
    nonisolated static var folder: URL? { bundle.flatMap { $0.isThere ? $0.folder : nil } }

    /// How long a quiet look (the tab row coming up) leaves the last one be.
    private static let quiet: TimeInterval = 60
    private static var lastLook: Date?
    private static var looking: Task<SidebarBundle.Outcome, Never>?

    /// Looks at the zone, or waits for the look already out. `quietly`: not when one ended a moment ago.
    static func refresh(quietly: Bool = false, _ done: @escaping (SidebarBundle.Outcome) -> Void) {
        guard let bundle else { return done(.noAccount) }
        if quietly, looking == nil, let lastLook, Date().timeIntervalSince(lastLook) < quiet { return done(.same) }
        let look = looking ?? Task.detached {
            let outcome = await bundle.refresh()
            await bundle.sendPins(PhonePins.fileName(device: PhonePinsStore.device))
            return outcome
        }
        looking = look
        Task {
            let outcome = await look.value
            if looking == look {
                looking = nil
                lastLook = Date()
            }
            done(outcome)
        }
    }

    private static var sending = false
    private static var sendsAgain = false

    /// The phone's pins changed. A tab left as the app goes to the background is sent then too, so iOS is asked for the time.
    static func sendPins() {
        guard let bundle, bundle.isThere else { return }
        guard !sending else { return sendsAgain = true }
        sending = true
        var time = UIBackgroundTaskIdentifier.invalid
        let end = { if time != .invalid { UIApplication.shared.endBackgroundTask(time); time = .invalid } }
        time = UIApplication.shared.beginBackgroundTask(withName: "phone-pins") { end() }
        Task {
            repeat {
                sendsAgain = false
                await bundle.sendPins(PhonePins.fileName(device: PhonePinsStore.device))
            } while sendsAgain
            sending = false
            end()
        }
    }
}

/// `-CraCloudZone <folder>`: a folder standing in for the zone, its files named by their bundle paths, for a UI test.
private struct FolderSidebarZone: SidebarZone {
    let folder: URL

    func files(_ names: [String]) async throws -> [MobileCloudSidebar.File] {
        ([SettingsSync.manifestName] + MobileCloudSidebar.paths).compactMap { path in
            let name = path == SettingsSync.manifestName ? CloudSync.manifestRecordName : CloudSync.recordName(path: path, hash: SidebarBundle.hash)
            guard names.contains(name), let data = try? Data(contentsOf: folder.appendingPathComponent(path)) else { return nil }
            return MobileCloudSidebar.File(path: path, hash: SidebarBundle.hash(data), data: data)
        }
    }

    func save(_ file: MobileCloudSidebar.File) async throws {
        try file.data.write(to: folder.appendingPathComponent(file.path), options: .atomic)
    }
}
