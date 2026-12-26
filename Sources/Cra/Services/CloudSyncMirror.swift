import CryptoKit
import Foundation

/// Keeps the mirror folder (`<data folder>/CloudSync/Cra`) and the CloudKit zone in step, one whole bundle at a time
/// (#1670, docs/sync-cloudkit.md). SettingsSyncService treats the mirror as its bundle folder, as it treats the iCloud
/// Documents folder, so its merge, conflict copies, easels and the iPhone's pins work as they do there. A round fetches
/// what changed in the zone, then downloads a newer bundle into the mirror (manifest last) or uploads the mirror's
/// (all records in one atomic save), never both: a bundle another Mac saved is always downloaded and merged before
/// this Mac's goes up (CloudSync.nextStep).
final class CloudSyncMirror {
    /// What a round did.
    enum Outcome: Equatable {
        case downloaded, uploaded, idle
        /// A bundle is half there (in the zone or the mirror): the next round looks again.
        case waiting
    }

    /// What `copyBundle(to:)` did: a mirror that isn't whole must not look like a Documents folder that already matched.
    enum CopyOutcome: Equatable {
        case copied, unchanged, waiting
    }

    /// The folder SettingsSyncService reads and writes.
    let bundle: URL
    private let remote: URL
    private let stateURL: URL
    private let archiveStateURL: URL
    private let transport: CloudSyncTransport
    /// This Mac's Archive as the last round saw it, and what left it (ArchiveSync.Local, #2166).
    private(set) var archiveLocal: ArchiveSync.Local
    private(set) var state: CloudSyncState
    /// Records the last round saved or deleted in the zone, and fetched from it (Settings ▸ Sync ▸ Details…).
    private(set) var lastSent = 0
    private(set) var lastReceived = 0
    /// Times every file of a bundle folder was read and hashed (`read`): only a round that moves a bundle needs that.
    private(set) var fullReads = 0

    /// `folder`: `<data folder>/CloudSync`.
    init(folder: URL, transport: CloudSyncTransport) {
        bundle = folder.appendingPathComponent(SettingsSync.folderName, isDirectory: true)
        remote = folder.appendingPathComponent("Remote", isDirectory: true)
        stateURL = folder.appendingPathComponent(CloudSync.stateFileName)
        self.transport = transport
        state = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(CloudSyncState.self, from: $0) } ?? CloudSyncState()
        archiveStateURL = folder.appendingPathComponent("archive-sync.json")
        archiveLocal = (try? Data(contentsOf: archiveStateURL)).flatMap { try? JSONDecoder().decode(ArchiveSync.Local.self, from: $0) }
            ?? ArchiveSync.Local()
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// One round: fetch, then download or upload. An upload another Mac beat is undone by CloudKit (nothing saved) and
    /// the round downloads instead; the service merges, writes, and the next round uploads that.
    @discardableResult
    func sync() async throws -> Outcome {
        lastSent = 0
        lastReceived = 0
        try await pull()
        switch nextStep(Self.manifest(in: bundle)) {
        case .idle:
            return .idle
        case .download:
            return try download(local: readMirror())
        case .upload:
            do {
                return try await upload(local: readMirror())
            } catch CloudSyncTransportError.changedOnServer {
                try await pull()
                // Read again: the service may have written into the mirror while the save was out.
                return try download(local: readMirror())
            } catch CloudSyncTransportError.zoneGone {
                forgetZone()
                state.synced = nil
                try saveState()
                return .waiting
            }
        }
    }

    /// What CloudKit says of the iCloud account.
    func account() async -> CloudSyncAvailability.Account { await transport.account() }

    /// The zone the rounds go through: CraSync, or a test copy's (CRA_SYNC_CLOUDKIT_ZONE).
    var zone: CloudSyncZone { transport.zone }

    /// A test copy is done (`cra://debug?sync=deleteTestZone`): its zone goes from iCloud, and cloud-sync.json and the
    /// fetched records forget it. Never CraSync: false, and nothing is asked of CloudKit.
    func deleteTestZone() async throws -> Bool {
        guard zone.isTest else { return false }
        try await transport.deleteZone()
        state.forgetDeletedTestZone()
        try? FileManager.default.removeItem(at: remote)
        try saveState()
        return true
    }

    /// Posted when the iCloud account changes.
    var accountChanged: Notification.Name? { transport.accountChanged }

    /// Makes the zone's subscription once, and again after the zone was deleted (CloudSyncState.subscribed). A failure
    /// leaves it for the next round: without it the poll still runs the rounds.
    func subscribeOnce() async {
        guard !state.subscribed else { return }
        do {
            try await transport.subscribe()
            state.subscribed = true
            try saveState()
        } catch {}
    }

    /// Copies the mirror's bundle into `folder` (the iCloud Documents container's `Cra`), for readers that know only it:
    /// the iPhone and an older Cra on another Mac. Only a whole bundle, files first and the manifest last, as a Mac writes
    /// one; bundle files the manifest doesn't list go, anything else in the folder stays. `.waiting` when the mirror has
    /// no whole bundle yet (or changes mid-copy), distinct from `.unchanged` when `folder` already matches.
    @discardableResult
    func copyBundle(to folder: URL) throws -> CopyOutcome {
        let local = readMirror()
        guard let manifest = local.manifest, let all = CloudSync.wholeBundle(local) else { return .waiting }
        let there = read(folder)
        guard there.manifest != manifest || there.files != all else { return .unchanged }
        for (path, hash) in all.sorted(by: { $0.key < $1.key }) where there.files[path] != hash {
            let data = try Data(contentsOf: bundleURL(path))
            // The service wrote again since this round read the mirror: the next round copies the new bundle whole.
            guard Self.hash(data) == hash else { return .waiting }
            try write(data, to: folder.appendingPathComponent(path))
        }
        for path in there.files.keys where all[path] == nil { try? FileManager.default.removeItem(at: folder.appendingPathComponent(path)) }
        try write(manifest, to: folder.appendingPathComponent(SettingsSync.manifestName))
        return .copied
    }

    /// Brings the bundle in `folder` (the Documents container's `Cra`, written by an older Cra) into the mirror, files first
    /// and the manifest last, as a zone download does; bundle files it doesn't list go, conflict copies stay. False when
    /// it isn't whole: files iCloud hasn't downloaded are asked for, and the next round looks again.
    func takeBundle(from folder: URL) throws -> Bool {
        let there = read(folder)
        guard let manifest = there.manifest, let all = CloudSync.wholeBundle(there) else {
            if let manifest = there.manifest {
                for path in CloudSync.listedPaths(manifest) {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(path))
                }
            }
            return false
        }
        let local = readMirror()
        for (path, hash) in all.sorted(by: { $0.key < $1.key }) where local.files[path] != hash {
            try write(Data(contentsOf: folder.appendingPathComponent(path)), to: bundleURL(path))
        }
        for path in local.files.keys where all[path] == nil { try? FileManager.default.removeItem(at: bundleURL(path)) }
        try write(manifest, to: bundle.appendingPathComponent(SettingsSync.manifestName))
        return true
    }

    /// After a round: the subscription, once, and the Documents container kept in step for its readers (CloudSyncRoute,
    /// CloudSync.documentsStep): this Mac's bundle copied there, or an older Cra's taken from there. `downloaded`: this
    /// round downloaded into the mirror. `deviceID`: this Mac's, so a bundle it wrote there itself is never taken as an
    /// older Cra's. True when it took a bundle: the service looks at the mirror next.
    @discardableResult
    func afterRound(documents folder: URL?, downloaded: Bool, deviceID: String? = nil) async -> Bool {
        await subscribeOnce()
        guard let folder else { return false }
        let there = Self.manifest(in: folder)
        let mirror = Self.manifest(in: bundle).map(Self.hash), documents = there.map(Self.hash)
        let own = deviceID != nil && there.flatMap(CloudSync.writtenBy) == deviceID
        let step = CloudSync.documentsStep(mirror: mirror, documents: documents, documentsWhole: CloudSync.wholeBundle(read(folder)) != nil,
                                           documentsSynced: state.documentsSynced, zone: state.remoteManifest, synced: state.synced,
                                           mirrorUnlooked: downloaded, documentsOwn: own)
        var done = step
        switch step {
        case .take: if (try? takeBundle(from: folder)) != true { done = .wait }
        case .copy:
            switch try? copyBundle(to: folder) {
            case .copied, .unchanged: break
            case .waiting, nil: done = .wait
            }
        case .wait, .idle: break
        }
        let seen = CloudSync.documentsSynced(after: done, mirror: mirror, documents: documents, previous: state.documentsSynced)
        if seen != state.documentsSynced {
            state.documentsSynced = seen
            try? saveState()
        }
        return done == .take
    }

    /// Where the mirror stands against the zone, as this Mac last saw the zone.
    var progress: CloudSyncProgress {
        CloudSyncProgress.of(mirror: Self.manifest(in: bundle).map(Self.hash), zone: state.remoteManifest, synced: state.synced)
    }

    /// A round left this Mac and the zone in step at `date`: kept for Settings ▸ Sync's "Synced", across launches.
    func noteUpToDate(_ date: Date) {
        state.upToDateAt = date
        try? saveState()
    }

    /// Records the next round would send (CloudSync.waitingRecords), counted from the hashes the manifest lists: the main
    /// thread asks, so files are only looked for, not read. The upload itself checks their bytes.
    var waitingRecords: Int {
        guard let manifest = Self.manifest(in: bundle), nextStep(manifest) == .upload else { return 0 }
        let there = CloudSync.listedFiles(manifest).filter { FileManager.default.fileExists(atPath: bundleURL($0.key).path) }
        return CloudSync.waitingRecords(local: CloudSyncSide(manifest: manifest, files: there), remote: CloudSyncSide(files: state.remoteFiles),
                                        remoteManifest: state.remoteManifest, synced: state.synced, hash: Self.hash)
    }

    private func nextStep(_ manifest: Data?) -> CloudSync.Step {
        CloudSync.nextStep(local: manifest.map(Self.hash), remote: state.remoteManifest, synced: state.synced)
    }

    /// Settings ▸ Sync ▸ Details… ▸ Fetch Everything Again: the next round reads every record in the zone again
    /// (CloudSyncState.refetch), for a download that never became whole. Not while a round runs (the service waits).
    func fetchEverythingAgain() {
        state.refetch()
        try? FileManager.default.removeItem(at: remote)
        try? saveState()
    }

    /// Whether the mirror holds a bundle the zone hasn't had from this Mac: a round would upload it.
    var hasUnsentBundle: Bool {
        guard let manifest = Self.manifest(in: bundle) else { return false }
        return Self.hash(manifest) != state.synced
    }

    // MARK: Fetch

    private func pull() async throws {
        var more = true
        while more {
            let changes: CloudSyncChanges
            do {
                changes = try await transport.fetchChanges(since: state.changeToken)
            } catch CloudSyncTransportError.tokenExpired {
                forgetZone()
                continue
            } catch CloudSyncTransportError.zoneGone {
                forgetZone()
                state.synced = nil
                continue
            }
            // The Archive's record (#2166) is no bundle file: kept apart, for the service to merge.
            for p in changes.changed where p.record.kind == .file && p.record.path == ArchiveSync.path && Self.hash(p.data) == p.record.hash {
                try write(p.data, to: remoteURL(p.record.name))
                state.archive = .init(path: p.record.path, hash: p.record.hash, tag: changes.tags[p.record.name])
            }
            if changes.deleted.contains(archiveRecordName) {
                state.archive = nil
                try? FileManager.default.removeItem(at: remoteURL(archiveRecordName))
            }
            // An iPhone's pins (PhonePins, #2814), a record of its own: no Mac's bundle lists it, so it is kept apart from
            // the plans, beside the bundle, where the service reads the phones' files.
            for p in changes.changed where p.record.kind == .file && PhonePins.isFileName(p.record.path) && Self.hash(p.data) == p.record.hash {
                try write(p.data, to: bundleURL(p.record.path))
            }
            var kept: [CloudSyncRecord] = []
            for p in changes.changed where Self.hash(p.data) == p.record.hash
                && (p.record.kind == .manifest || CloudSync.isBundlePath(p.record.path)) {
                try write(p.data, to: remoteURL(p.record.name))
                kept.append(p.record)
            }
            for name in changes.deleted { try? FileManager.default.removeItem(at: remoteURL(name)) }
            state.apply(changed: kept, tags: changes.tags, deleted: changes.deleted, token: changes.token)
            lastReceived += changes.changed.count
            more = changes.moreComing
        }
        try saveState()
    }

    // MARK: Archive

    private var archiveRecordName: String { CloudSync.recordName(path: ArchiveSync.path, hash: Self.hash) }

    /// The zone's Archive record as the last fetch left it (ArchiveSync, #2166), or nil when there is none.
    func remoteArchive() -> Data? {
        guard state.archive != nil else { return nil }
        return try? Data(contentsOf: remoteURL(archiveRecordName))
    }

    func rememberArchive(_ local: ArchiveSync.Local) throws {
        guard local != archiveLocal else { return }
        archiveLocal = local
        try write(JSONEncoder().encode(local), to: archiveStateURL)
    }

    /// Sends this Mac's Archive record over the version this Mac last fetched, unless the zone already holds those bytes.
    /// Another Mac sent first: CloudKit refuses it (changedOnServer), and the next round fetches theirs and merges.
    @discardableResult
    func sendArchive(_ data: Data) async throws -> Bool {
        let hash = Self.hash(data)
        guard hash != state.archive?.hash else { return false }
        let record = CloudSyncRecord(kind: .file, path: ArchiveSync.path, hash: hash, hashing: Self.hash)
        let tags = state.archive?.tag.map { [record.name: $0] } ?? [:]
        let saved = try await transport.save([CloudSyncPayload(record: record, data: data)], tags: tags, delete: [], atomically: true)
        try write(data, to: remoteURL(record.name))
        state.archive = .init(path: ArchiveSync.path, hash: hash, tag: saved[record.name])
        lastSent += 1
        try saveState()
        return true
    }

    private func forgetZone() {
        state.forgetZone()
        try? FileManager.default.removeItem(at: remote)
    }

    // MARK: Download

    private func download(local: CloudSyncSide) throws -> Outcome {
        let manifest = try? Data(contentsOf: remoteURL(CloudSync.manifestRecordName))
        let side = CloudSyncSide(manifest: manifest, files: state.remoteFiles)
        guard let manifest, let plan = CloudSync.downloadPlan(remote: side, local: local, hash: Self.hash) else { return .waiting }
        let names = Dictionary(state.records.map { ($0.value.path, $0.key) }) { a, _ in a }
        for path in plan.write {
            guard let name = names[path] else { return .waiting }
            try write(Data(contentsOf: remoteURL(name)), to: bundleURL(path))
        }
        for path in plan.remove { try? FileManager.default.removeItem(at: bundleURL(path)) }
        try write(manifest, to: bundle.appendingPathComponent(SettingsSync.manifestName))
        state.synced = Self.hash(manifest)
        try saveState()
        return .downloaded
    }

    // MARK: Upload

    private func upload(local: CloudSyncSide) async throws -> Outcome {
        let side = CloudSyncSide(manifest: try? Data(contentsOf: remoteURL(CloudSync.manifestRecordName)), files: state.remoteFiles)
        guard let manifest = local.manifest, let plan = CloudSync.uploadPlan(local: local, remote: side, hash: Self.hash) else {
            return .waiting
        }
        var payloads: [CloudSyncPayload] = []
        for path in plan.save {
            let data = try Data(contentsOf: bundleURL(path))
            // The service wrote again since this round read the folder: the next round takes the new bundle whole.
            guard Self.hash(data) == local.files[path] else { return .waiting }
            payloads.append(CloudSyncPayload(record: CloudSyncRecord(kind: .file, path: path, hash: Self.hash(data), hashing: Self.hash),
                                             data: data))
        }
        payloads.append(CloudSyncPayload(record: CloudSyncRecord(kind: .manifest, path: SettingsSync.manifestName,
                                                                 hash: Self.hash(manifest), hashing: Self.hash), data: manifest))
        let delete = plan.delete.map { CloudSync.recordName(path: $0, hash: Self.hash) }
        // At most CloudSync.maxItemsPerSave a request: new records first, in chunks; then what another Mac reads, in one
        // atomic save with the manifest; then records no manifest lists. A final save over the limit sends nothing.
        let listed = Set(((try? Data(contentsOf: remoteURL(CloudSync.manifestRecordName))).map(CloudSync.listedPaths) ?? [])
            .map { CloudSync.recordName(path: $0, hash: Self.hash) })
        guard let batches = CloudSync.saveBatches(save: payloads.map(\.record.name), known: Set(state.records.keys), delete: delete,
                                                  listed: listed) else {
            throw CloudSyncTransportError.tooMuchAtOnce
        }
        let byName = Dictionary(payloads.map { ($0.record.name, $0) }) { a, _ in a }
        for chunk in batches.fresh {
            // Saved on their own: if the round stops after, they're records no manifest lists, deleted by a later upload.
            let sending = chunk.compactMap { byName[$0] }
            let saved = try await transport.save(sending, tags: [:], delete: [], atomically: false)
            lastSent += sending.count
            for p in sending { try write(p.data, to: remoteURL(p.record.name)) }
            state.apply(changed: sending.map(\.record), tags: saved, deleted: [], token: nil)
            try saveState()
        }
        let sending = batches.save.compactMap { byName[$0] }
        let tags = Dictionary(uniqueKeysWithValues: sending.compactMap { p in state.tag(for: p.record.name).map { (p.record.name, $0) } })
        let saved = try await transport.save(sending, tags: tags, delete: batches.delete, atomically: true)
        lastSent += sending.count + batches.delete.count
        for p in sending { try write(p.data, to: remoteURL(p.record.name)) }
        for name in batches.delete { try? FileManager.default.removeItem(at: remoteURL(name)) }
        state.apply(changed: sending.map(\.record), tags: saved, deleted: batches.delete, token: nil)
        state.synced = Self.hash(manifest)
        try saveState()
        for chunk in batches.orphans {
            // The bundle is up; a delete that fails now is tried again with the next upload. Only a limit stops the round.
            do {
                _ = try await transport.save([], tags: [:], delete: chunk, atomically: false)
            } catch CloudSyncTransportError.rateLimited(let after) {
                throw CloudSyncTransportError.rateLimited(retryAfter: after)
            } catch {
                break
            }
            lastSent += chunk.count
            for name in chunk { try? FileManager.default.removeItem(at: remoteURL(name)) }
            state.apply(changed: [], deleted: chunk, token: nil)
            try saveState()
        }
        return .uploaded
    }

    // MARK: Files

    /// The mirror as it is now: the manifest's bytes and the hash of every bundle file in it.
    private func readMirror() -> CloudSyncSide { read(bundle) }

    private static func manifest(in folder: URL) -> Data? {
        try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.manifestName))
    }

    /// A bundle folder as it is now. Reads every file in it: `manifest(in:)` is enough to know whether anything changed.
    private func read(_ bundle: URL) -> CloudSyncSide {
        fullReads += 1
        let fm = FileManager.default
        var files: [String: String] = [:]
        var paths = SettingsSync.fileNames
        let easels = bundle.appendingPathComponent(SettingsSync.easelsName, isDirectory: true)
        for name in (try? fm.contentsOfDirectory(atPath: easels.path)) ?? [] {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: easels.appendingPathComponent(name).path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                for picture in (try? fm.contentsOfDirectory(atPath: easels.appendingPathComponent(name).path)) ?? [] {
                    paths.append("\(SettingsSync.easelsName)/\(name)/\(picture)")
                }
            } else {
                paths.append("\(SettingsSync.easelsName)/\(name)")
            }
        }
        for path in paths where CloudSync.isBundlePath(path) {
            if let data = try? Data(contentsOf: bundle.appendingPathComponent(path)) { files[path] = Self.hash(data) }
        }
        return CloudSyncSide(manifest: Self.manifest(in: bundle), files: files)
    }

    private func bundleURL(_ path: String) -> URL { bundle.appendingPathComponent(path) }

    /// A record's bytes as last fetched or saved, under the hash of its name (names hold "/" and "%").
    private func remoteURL(_ name: String) -> URL { remote.appendingPathComponent(Self.hash(Data(name.utf8))) }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func saveState() throws {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        try write(try e.encode(state), to: stateURL)
    }
}
