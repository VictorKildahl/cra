import CryptoKit
import CraEngine
import Darwin
import Foundation

/// Runs the user's ABP rules in Chromium's own request pipeline. The signed bundle supplies
/// the extension code. The native host streams selected rule snapshots from the local data folder.
enum ChromiumFilterLists {
    static let extensionID = "nddccjlgchhhajchaphmkffkclfmcemb"
    static let origin = "chrome-extension://" + extensionID + "/"
    static let syncCommand = "cra-filter-sync"
    private static let host = "dk.kildahl.cra.filters"
    static var directory: URL { AppPaths.supportDir.appendingPathComponent("NetworkFilters", isDirectory: true) }
    static var available = false // set once before Chromium starts

    @MainActor static var wakeBrowsersProvider: (() -> [CraBrowser])?
    @MainActor static var onDeferredBrowserWake: (() -> Void)?
    @MainActor private static var latestRevision: String?
    @MainActor private static var syncedProfileRevisions: [String: String] = [:]

    static func install() throws -> String {
        let fm = FileManager.default
        let dir = directory
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("blocklist/chromium"),
              let executable = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.removeItem(at: dir.appendingPathComponent("applied"))
        try? fm.removeItem(at: dir.appendingPathComponent("applied-mode"))
        try? fm.removeItem(at: dir.appendingPathComponent("failed"))
        if !fm.fileExists(atPath: dir.appendingPathComponent("revision.json").path) { try publish([]) }
        let manifest: [String: Any] = ["name": host, "description": "Cra filter list updates", "path": executable.path,
                                       "type": "stdio", "allowed_origins": [origin]]
        let hosts = AppPaths.chromiumCache.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
        try fm.createDirectory(at: hosts, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: manifest).write(to: hosts.appendingPathComponent(host + ".json"), options: .atomic)
        setenv("CRA_NETWORK_FILTER_DIR", dir.path, 1)
        startHeaderBridge()
        available = true
        return source.path
    }

    /// The published framework can provision the startup profile through the installer.
    /// New frameworks set this choice during command-line installation for each profile.
    @MainActor static func finishStartupProfileInstall() {
        let marker = directory.appendingPathComponent("provisioned")
        guard available, !CraEngineRuntime.responds(to: NSSelectorFromString("setBundledNetworkRulesExpected:")),
              !CommandLine.arguments.contains("--force-enterprise-isolated-mode"),
              !FileManager.default.fileExists(atPath: marker.path),
              let source = Bundle.main.resourceURL?.appendingPathComponent("blocklist/chromium") else { return }
        Task {
            for _ in 0..<25 {
                let state = try? Data(contentsOf: AppPaths.chromiumCache.appendingPathComponent("Local State"))
                let local = state.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let name = (local?["profile"] as? [String: Any])?["last_used"] as? String ?? "Default"
                let path = name == "Default" ? nil : AppPaths.chromiumCache.appendingPathComponent(name).path
                if let json = CraEngineRuntime.extensionSettings(forProfile: path),
                   let records = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                   let entry = records[extensionID] as? [String: Any] {
                    guard entry["incognito"] == nil, entry["isolated_mode"] == nil,
                          CraEngineRuntime.preference("enterprise.isolated_mode", forProfile: path) != "1",
                          let params = try? JSONSerialization.data(withJSONObject: [
                            "path": source.path, "enableInIncognito": true
                          ]) else { return }
                    CraEngineRuntime.sendBrowserDevToolsMethod("Extensions.loadUnpacked", params: String(decoding: params, as: UTF8.self)) { result, error in
                        if error == nil, result?.contains(extensionID) == true {
                            try? Data().write(to: marker, options: .atomic)
                        }
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    /// Serializes snapshot writes so `rules.json` and `revision.json` can never interleave across threads.
    private static let snapshotQueue = DispatchQueue(label: "dk.kildahl.cra.filter-snapshot-writer")
    private static let demandLock = NSLock()
    private static var blockRulesExpected = false
    private static var headerRulesExpected = false

    enum HeaderApplyOutcome: Sendable {
        case applied
        case failed(String?)
        case superseded
        case timedOut
    }

    /// Publish the notification last, so readers always have a complete replacement.
    @discardableResult
    static func publish(_ rules: [DesktopNetworkRules.Rule], siteExceptions: [DesktopNetworkRules.Rule] = []) throws -> String {
        try snapshotQueue.sync {
            let outcome = try FilterSnapshotPublish.writeIfNeeded(rules: rules, siteExceptions: siteExceptions, in: directory,
                                                                  sha256: { Array(SHA256.hash(data: $0)) })
            expectBlockNetworkRules(!rules.isEmpty)
            return outcome.revision
        }
    }

    static func expectBlockNetworkRules(_ expected: Bool) {
        demandLock.lock()
        blockRulesExpected = expected
        let combined = blockRulesExpected || headerRulesExpected
        demandLock.unlock()
        applyExpectedNetworkRules(combined)
    }

    static func setHeaderRulesExpected(_ expected: Bool) {
        demandLock.lock()
        headerRulesExpected = expected
        let combined = blockRulesExpected || headerRulesExpected
        demandLock.unlock()
        applyExpectedNetworkRules(combined)
    }

    /// Frameworks that provision the helper per profile also wait for its first
    /// ruleset before navigating in a new profile. The setter is thread-safe.
    static func expectNetworkRules(_ expected: Bool) {
        expectBlockNetworkRules(expected)
    }

    private static func applyExpectedNetworkRules(_ expected: Bool) {
        let selector = NSSelectorFromString("setBundledNetworkRulesExpected:")
        if CraEngineRuntime.responds(to: selector) {
            CraEngineRuntime.setBundledNetworkRulesExpected(expected)
        }
    }

    static func isCurrent(_ revision: String) -> Bool {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("revision.json")) else { return false }
        return (try? JSONDecoder().decode([String: String].self, from: data))?["revision"] == revision
    }

    /// Wakes each loaded profile's sleeping filter worker via `commands.onCommand` so it pulls `revision`.
    /// Returns true if at least one profile worker is already connected or accepted the wake command.
    @MainActor
    @discardableResult
    static func wakeForRevision(_ revision: String) -> Bool {
        latestRevision = revision
        var woke = hasConnectedClient
        var seenProfiles: Set<String> = []
        for browser in wakeBrowsersProvider?() ?? [] {
            guard !browser.isClosed, !browser.isIncognito, !(browser is WebKitBrowser),
                  browser.responds(to: #selector(CraBrowser.runExtensionCommand(_:extension:))) else { continue }
            let key = browser.profilePath ?? ""
            guard seenProfiles.insert(key).inserted else { continue }
            if browser.runExtensionCommand(syncCommand, extension: extensionID) {
                syncedProfileRevisions[key] = revision
                woke = true
            }
        }
        return woke
    }

    /// Records that the startup default profile applied `revision` without a wake command.
    @MainActor
    static func noteDefaultProfileSynced(_ revision: String) {
        if syncedProfileRevisions[""] == nil {
            syncedProfileRevisions[""] = revision
        }
    }

    @MainActor
    static func clearSyncedRevisions() {
        latestRevision = nil
        syncedProfileRevisions.removeAll()
    }

    /// Wakes a profile's sleeping filter worker if filters changed while that profile had no open browser.
    @MainActor
    static func syncIfNeeded(for browser: CraBrowser) {
        guard available, let revision = latestRevision,
              !browser.isClosed, !browser.isIncognito, !(browser is WebKitBrowser) else { return }
        let key = browser.profilePath ?? ""
        guard syncedProfileRevisions[key] != revision,
              browser.responds(to: #selector(CraBrowser.runExtensionCommand(_:extension:))) else { return }
        if browser.runExtensionCommand(syncCommand, extension: extensionID) {
            syncedProfileRevisions[key] = revision
            onDeferredBrowserWake?()
        }
    }

    /// Chromium launches the app executable in native-messaging mode. Exit with the port,
    /// independently of every browser window. Messages never contain a visited URL.
    static func watch() -> Never {
        guard let path = ProcessInfo.processInfo.environment["CRA_NETWORK_FILTER_DIR"] else { exit(1) }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { exit(1) }
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        let queue = DispatchQueue(label: "dk.kildahl.cra.filter-notifications")
        let events = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
        let pending = DispatchSource.makeTimerSource(queue: queue)
        var last = Data()
        var awaiting: String?
        var awaitingHeader: String?
        func send(_ payload: Data) {
            var size = UInt32(payload.count).littleEndian
            do {
                try output.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) } + payload)
            } catch { exit(0) }
        }
        func updatePendingTimer() {
            if awaiting == nil && awaitingHeader == nil {
                pending.schedule(deadline: .distantFuture)
            } else {
                // A newly started background worker can defer promise continuations
                // until its next port event. Wake it only while an update is pending.
                pending.schedule(deadline: .now() + 1, repeating: 1)
            }
        }
        // A message from a native host is limited to 1 MiB. Read one atomic
        // file version, in chunks small enough even after Base64 encoding.
        func sendSnapshot(_ revision: String) {
            do {
                let file = try FileHandle(forReadingFrom: dir.appendingPathComponent("rules.json"))
                defer { try? file.close() }
                while let chunk = try file.read(upToCount: 384 * 1024), !chunk.isEmpty {
                    send(try JSONEncoder().encode(["id": revision, "chunk": chunk.base64EncodedString()]))
                }
                send(try JSONEncoder().encode(["id": revision, "done": "1"]))
            } catch {
                send(Data("{\"id\":\"\(revision)\",\"error\":true}".utf8))
            }
        }
        func sendHeaderPayload(_ revision: String, _ payloadData: Data) {
            do {
                send(try JSONEncoder().encode(["headerRevision": revision]))
                var offset = 0
                let chunkSize = 384 * 1024
                while offset < payloadData.count {
                    let end = min(offset + chunkSize, payloadData.count)
                    let chunk = payloadData[offset..<end]
                    send(try JSONEncoder().encode(["headerId": revision, "chunk": chunk.base64EncodedString()]))
                    offset = end
                }
                send(try JSONEncoder().encode(["headerId": revision, "done": "1"]))
            } catch {
                send(Data("{\"headerId\":\"\(revision)\",\"error\":true}".utf8))
            }
        }
        func notify() {
            guard let contents = try? Data(contentsOf: dir.appendingPathComponent("revision.json")),
                  contents != last,
                  let revision = (try? JSONDecoder().decode([String: String].self, from: contents))?["revision"],
                  UUID(uuidString: revision) != nil else { return }
            last = contents
            awaiting = revision
            if let message = try? JSONEncoder().encode(["revision": revision]) {
                send(message)
            }
            sendSnapshot(revision)
            updatePendingTimer()
        }
        let headerClient = HeaderBridgeClient(socketPath: ProcessInfo.processInfo.environment[headerSocketEnvKey]) { revision, payloadData in
            queue.async {
                awaitingHeader = revision
                sendHeaderPayload(revision, payloadData)
                updatePendingTimer()
            }
        }
        headerClient.start()
        pending.setEventHandler { send(Data("{}".utf8)) }
        pending.resume()
        events.setEventHandler { notify() }
        events.resume()
        queue.async { notify() }
        // The helper reports the outcome of Chromium’s atomic updates and tab-id probes.
        func read(_ length: Int) -> Data? {
            var data = Data()
            while data.count < length {
                guard let chunk = try? input.read(upToCount: length - data.count), !chunk.isEmpty else { return nil }
                data.append(chunk)
            }
            return data
        }
        while let header = read(4) {
            let size = header.enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
            guard (1...4096).contains(size), let payload = read(size) else { break }
            guard let reply = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else { continue }
            if let revision = reply["applied"] as? String, UUID(uuidString: revision) != nil {
                let mode = (reply["dynamicReused"] as? Bool == true) ? "reused" : "updated"
                queue.sync {
                    guard awaiting == revision else { return }
                    awaiting = nil
                    updatePendingTimer()
                    try? Data(mode.utf8).write(to: dir.appendingPathComponent("applied-mode"), options: .atomic)
                    try? Data(revision.utf8).write(to: dir.appendingPathComponent("applied"), options: .atomic)
                }
            } else if let revision = reply["failed"] as? String, UUID(uuidString: revision) != nil {
                queue.sync {
                    guard awaiting == revision else { return }
                    awaiting = nil
                    updatePendingTimer()
                    try? Data(revision.utf8).write(to: dir.appendingPathComponent("failed"), options: .atomic)
                }
            } else if let revision = reply["headerApplied"] as? String, UUID(uuidString: revision) != nil {
                queue.sync {
                    if awaitingHeader == revision {
                        awaitingHeader = nil
                        updatePendingTimer()
                    }
                }
                headerClient.sendReply(payload)
            } else if let revision = reply["headerFailed"] as? String, UUID(uuidString: revision) != nil {
                queue.sync {
                    if awaitingHeader == revision {
                        awaitingHeader = nil
                        updatePendingTimer()
                    }
                }
                headerClient.sendReply(payload)
            } else if reply["tabProbe"] is String {
                headerClient.sendReply(payload)
            }
        }
        exit(0)
    }
}
