import AppKit
import Observation

/// Puts the screenshots the system takes into the downloads list by themselves, as Arc's Library
/// button did (`ScreenshotFeed`). Spotlight finds them by macOS's screen-capture mark, live, in the
/// folders Arc watches for them: the screenshot folder (Screenshot ▸ Options ▸ Save to), the Desktop,
/// Documents and Downloads. Cra reads no folder to list them, so a launch asks macOS for nothing (#757).
@MainActor
final class ScreenshotWatcher {
    static let shared = ScreenshotWatcher()

    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private weak var store: SidebarStore?
    private var shots: [ScreenshotFeed.Shot] = []
    /// Scenarios' screenshots, as Spotlight would report them (cra://debug?spotlitScreenshot=, #1468).
    private var testShots: [ScreenshotFeed.Shot] = []
    private var refresh: ScheduledWork?
    private var scheduler: Scheduler = LiveScheduler.shared

    func start(store: SidebarStore, scheduler: Scheduler = LiveScheduler.shared) {
        guard self.store == nil else { return }
        self.store = store
        self.scheduler = scheduler
        DownloadHistory.shared.hideScreenshot = { [weak store] path in
            guard let store, !store.settings.mediaHidden.contains(path) else { return }
            store.settings.mediaHidden.append(path)
        }
        observeChanges(of: { [weak store] in
            Pair(on: store.map { ScreenshotFeed.enabled($0.settings) } ?? false, hidden: store?.settings.mediaHidden ?? [])
        }) { [weak self] pair in
            self?.settingsChanged(on: pair.on)
        }
        // The list's day moves on: what aged out leaves it.
        refresh = scheduler.every(15 * 60) { [weak self] in self?.publish() }
    }

    private struct Pair: Equatable {
        var on: Bool
        var hidden: [String]
    }

    private func settingsChanged(on: Bool) {
        if on {
            // A screenshot hidden just now gives its place in the update's cut to the next one (ScreenshotFeed.shots).
            if query == nil { restartQuery() } else { collect() }
        } else {
            stopQuery()
            publish()
        }
    }

    /// Spotlight leaves out what macOS doesn't let Cra read, without asking: screenshots on the
    /// Desktop (where the system saves them unless Screenshot ▸ Options says otherwise) stay hidden
    /// until Cra may read the Desktop. Opening the Library is when Cra reads the screenshot folder,
    /// once a launch, so macOS asks that the first time (as Arc's Library did, Show Media's question
    /// in Arc 1.172.1) and never at launch (#757). Granted, the screenshots there join the list.
    private var askedThisLaunch = false

    func libraryOpened() {
        // The query keeps the folders it started with; the screenshot folder may have moved, or a folder come or gone.
        if let query, Self.paths(Self.searchScopes()) != Self.paths(query.searchScopes) { restartQuery() }
        guard !askedThisLaunch, let store, ScreenshotFeed.enabled(store.settings),
              let folder = Self.screenshotFolder else { return }
        askedThisLaunch = true
        Task.detached(priority: .utility) {
            let readable = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
            await MainActor.run {
                CraLog.note("screenshot folder readable: \(readable)")
                if readable { ScreenshotWatcher.shared.restartQuery() }
            }
        }
    }

    /// The screenshot folder, the Desktop unless Screenshot ▸ Options says otherwise (or a test run names one).
    static var screenshotFolder: URL? {
        ScreenshotFeed.folder(environment: ProcessInfo.processInfo.environment, system: MediaScanner.url(.screenshots)?.path)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func restartQuery() {
        guard let store, ScreenshotFeed.enabled(store.settings) else { return }
        stopQuery()
        let since = Date().addingTimeInterval(-ScreenshotFeed.window)
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemFSCreationDate >= %@", since as NSDate)
        q.searchScopes = Self.searchScopes()
        // Spotlight gathers these dates with its results, so reading them asks it nothing. An NSMetadataItem carries
        // only its path: value(forAttribute:) asks Spotlight for each date, one synchronous round trip per result.
        q.valueListAttributes = ScreenshotFeed.valueListAttributes
        q.notificationBatchingInterval = 0.3
        let center = NotificationCenter.default
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(center.addObserver(forName: name, object: q, queue: .main) { _ in
                MainActor.assumeIsolated { ScreenshotWatcher.shared.collect() }
            })
        }
        query = q
        q.start()
    }

    /// Where the query looks: the folders Arc watches that are there now, or the home folder (ScreenshotFeed.scope).
    private static func searchScopes() -> [Any] {
        let scope = ScreenshotFeed.scope(screenshotFolder: screenshotFolder?.path, desktop: MediaScanner.url(.desktop)?.path,
                                         documents: MediaScanner.url(.documents)?.path,
                                         downloads: MediaScanner.url(.downloads)?.path) { path in
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
        }
        switch scope {
        case .home: return [NSMetadataQueryUserHomeScope]
        case .folders(let paths): return paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
    }

    private static func paths(_ scopes: [Any]) -> [String] { scopes.map { ($0 as? URL)?.path ?? "\($0)" } }

    private func stopQuery() {
        query?.stop()
        query = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        shots = []
    }

    private func collect() {
        guard let q = query, let store else { return }
        q.disableUpdates()
        defer { q.enableUpdates() }
        // `listed` reads the query's value list, `item` a result's NSMetadataItem; ScreenshotFeed.shots picks which.
        shots = ScreenshotFeed.shots(count: q.resultCount, hidden: Set(store.settings.mediaHidden),
                                     downloaded: Set(DownloadHistory.shared.entries.map(\.path)),
                                     listed: { q.value(ofAttribute: $0, forResultAt: $1) },
                                     item: { (q.result(at: $1) as? NSMetadataItem)?.value(forAttribute: $0) })
        publish()
    }

    /// For scenarios: where the query looks, the dates it gathers with its results, how many results Spotlight has, and
    /// how many the list read.
    func logQuery(_ label: String) {
        let scopes = query.map { Self.paths($0.searchScopes) } ?? []
        let values = query?.valueListAttributes ?? []
        CraLog.note("screenshot query \(label): scope=\(scopes.joined(separator: ",")) values=\(values.joined(separator: ","))"
                    + " results=\(query?.resultCount ?? 0) read=\(shots.count)")
    }

    private func publish() {
        guard let store else { return }
        let entries = ScreenshotFeed.entries(shots + testShots, enabled: ScreenshotFeed.enabled(store.settings),
                                             hidden: Set(store.settings.mediaHidden), downloads: DownloadHistory.shared.entries,
                                             now: scheduler.now)
        if entries != DownloadHistory.shared.screenshots {
            DownloadHistory.shared.screenshots = entries
            CraLog.note("screenshots in the downloads list: \(entries.count)")
        }
    }

    /// For scenarios (#1468): a screenshot Spotlight reported just now, whatever Spotlight finds. The picture is written to
    /// the temporary folder, as the list shows only files that are there.
    func addSpotlitForTests(named name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((name as NSString).lastPathComponent)
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let png = image?.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil else {
            CraLog.note("spotlit screenshot: could not write \(url.path)")
            return
        }
        testShots.append(.init(path: url.path, date: scheduler.now))
        CraLog.note("spotlit screenshot: \(url.lastPathComponent)")
        publish()
    }

    /// For the `downloads-tray-screenshots` scenario: a picture as the system's screenshot tool saves
    /// one (the `com.apple.metadata:kMDItemIsScreenCapture` mark), where Spotlight indexes it. A name
    /// starting with "-" deletes that picture instead.
    static func writeFakeScreenshot(named name: String) {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        if name.hasPrefix("-") {
            try? FileManager.default.removeItem(at: pictures.appendingPathComponent(String(name.dropFirst())))
            return
        }
        let url = pictures.appendingPathComponent((name as NSString).lastPathComponent)
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let png = image?.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil,
              let mark = try? PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0) else {
            CraLog.note("fake screenshot: could not write \(url.path)")
            return
        }
        _ = mark.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, mark.count, 0, 0) }
        CraLog.note("fake screenshot: \(url.lastPathComponent)")
    }
}
