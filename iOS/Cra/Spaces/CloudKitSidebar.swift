import CloudKit
import CraCore
import CryptoKit
import Foundation

/// The Mac's sidebar through CloudKit (#2814, docs/sync-cloudkit.md, Rollout 3): a Mac with Settings ▸ Sync ▸ Sync
/// through CloudKit on and iCloud Drive off syncs only into the zone, and writes nothing to the Documents container
/// SyncedSidebar reads first. The phone reads the zone by change token, keeps the records it fetched in
/// `<data folder>/CloudSync/Remote`, and writes each bundle that became whole into `<data folder>/CloudSync/Cra`, which
/// SyncedSidebar then reads as it reads the container's folder. The rules are the Mac mirror's, from CraCore:
/// CloudSyncState for what was fetched, CloudSync.downloadPlan for when a bundle is whole and what to write.
///
/// Read only: the phone saves nothing in the zone. Its pins and tabs sent to a Space still go to the Documents container,
/// which a Mac on CloudKit reads only while its own iCloud Drive is on (CloudSyncRoute.phonePinsFolders).
enum CloudKitSidebar {
    /// `<data folder>/CloudSync`.
    private static var root: URL {
        LaunchOptions.dataDirectory.appendingPathComponent(CloudSync.mirrorFolderName, isDirectory: true)
    }

    /// The last whole bundle from the zone: what SyncedSidebar reads when the Documents container has no sidebar.
    static var folder: URL { root.appendingPathComponent(SettingsSync.folderName, isDirectory: true) }

    private static var remote: URL { root.appendingPathComponent("Remote", isDirectory: true) }
    private static var stateURL: URL { root.appendingPathComponent(CloudSync.stateFileName) }

    /// Whether this launch reads the zone: not in a test or screenshot that points SyncedSidebar at a folder
    /// (`-CraSyncDir`), which never touches iCloud.
    static var isOn: Bool { LaunchOptions.value("CraSyncDir") == nil }

    /// Whether `url` is this copy's folder, where nothing the phone writes reaches a Mac.
    static func holds(_ url: URL) -> Bool { url.standardizedFileURL == folder.standardizedFileURL }

    /// SHA-256 hex, as the Mac lists hashes in its manifest and names records (CloudSyncMirror.hash).
    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private static let queue = Reader()

    /// Fetches what changed in the zone since the last time and writes a bundle that became whole into `folder`.
    /// True when it wrote one, so a read now finds the Mac's newer sidebar. One refresh at a time; a call while one runs
    /// waits for it and then fetches again. Any failure (no iCloud account, no network, no Mac on CloudKit yet) leaves the
    /// folder as it was and returns false.
    static func refresh() async -> Bool {
        guard isOn else { return false }
        return await queue.refresh()
    }

    private actor Reader {
        func refresh() async -> Bool {
            let container = CKContainer(identifier: CloudSync.containerID)
            guard (try? await container.accountStatus()) == .available else { return false }
            var state = loadState()
            guard await fetch(container.privateCloudDatabase, into: &state) else { return false }
            try? saveState(state)
            return (try? download(state)) ?? false
        }

        /// Every page of changes since the state's token. False when the zone can't be read now.
        private func fetch(_ database: CKDatabase, into state: inout CloudSyncState) async -> Bool {
            let zoneID = CKRecordZone.ID(zoneName: CloudSync.zoneName, ownerName: CKCurrentUserDefaultName)
            var more = true
            while more {
                let since = state.changeToken.flatMap {
                    try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
                }
                let result: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, Error>],
                             deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
                do {
                    result = try await database.recordZoneChanges(inZoneWith: zoneID, since: since)
                } catch let error as CKError where error.code == .changeTokenExpired && state.changeToken != nil {
                    forgetZone(&state)
                    continue
                } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
                    // No Mac on CloudKit has made the zone, or the person deleted Cra's iCloud data: nothing to show from it.
                    if state.changeToken != nil || !state.records.isEmpty { forgetZone(&state) }
                    return true
                } catch {
                    return false
                }
                var kept: [CloudSyncRecord] = []
                for (_, modification) in result.modificationResultsByID {
                    guard let record = try? modification.get().record, let (entry, data) = Self.payload(record),
                          entry.kind == .manifest || CloudSync.isBundlePath(entry.path),
                          CloudKitSidebar.hash(data) == entry.hash else { continue }
                    do { try write(data, to: remote.appendingPathComponent(entry.name)) } catch { return false }
                    kept.append(entry)
                }
                let deleted = result.deletions.map(\.recordID.recordName)
                for name in deleted { try? FileManager.default.removeItem(at: remote.appendingPathComponent(name)) }
                state.apply(changed: kept, deleted: deleted,
                            token: try? NSKeyedArchiver.archivedData(withRootObject: result.changeToken, requiringSecureCoding: true))
                more = result.moreComing
            }
            return true
        }

        /// Writes the zone's bundle into the folder when it is whole and differs from what is there: its files first, the
        /// manifest last, as the Mac mirror does. True when it wrote.
        private func download(_ state: CloudSyncState) throws -> Bool {
            guard let manifest = try? Data(contentsOf: remote.appendingPathComponent(CloudSync.manifestRecordName)) else { return false }
            let there = CloudSyncSide(manifest: manifest, files: state.remoteFiles)
            let localManifest = try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.manifestName))
            if let localManifest, CloudKitSidebar.hash(localManifest) == CloudKitSidebar.hash(manifest) { return false }
            guard let plan = CloudSync.downloadPlan(remote: there, local: localSide(localManifest), hash: CloudKitSidebar.hash) else {
                return false
            }
            let names = Dictionary(state.records.map { ($0.value.path, $0.key) }) { a, _ in a }
            for path in plan.write {
                guard let name = names[path] else { return false }
                try write(Data(contentsOf: remote.appendingPathComponent(name)), to: folder.appendingPathComponent(path))
            }
            for path in plan.remove { try? FileManager.default.removeItem(at: folder.appendingPathComponent(path)) }
            try write(manifest, to: folder.appendingPathComponent(SettingsSync.manifestName))
            return true
        }

        /// The files the folder's own manifest lists, with the hash of the bytes there now.
        private func localSide(_ manifest: Data?) -> CloudSyncSide {
            guard let manifest else { return CloudSyncSide() }
            var files: [String: String] = [:]
            for path in CloudSync.listedPaths(manifest) {
                if let data = try? Data(contentsOf: folder.appendingPathComponent(path)) { files[path] = CloudKitSidebar.hash(data) }
            }
            return CloudSyncSide(manifest: manifest, files: files)
        }

        private func forgetZone(_ state: inout CloudSyncState) {
            state.forgetZone()
            try? FileManager.default.removeItem(at: remote)
        }

        private func loadState() -> CloudSyncState {
            guard let data = try? Data(contentsOf: stateURL),
                  let state = try? JSONDecoder().decode(CloudSyncState.self, from: data) else { return CloudSyncState() }
            return state
        }

        private func saveState(_ state: CloudSyncState) throws {
            try write(JSONEncoder().encode(state), to: stateURL)
        }

        private func write(_ data: Data, to url: URL) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }

        /// A record as the Mac saved it (CloudKitSyncTransport.fill): path and hash in `encryptedValues`, bytes as an asset.
        private static func payload(_ record: CKRecord) -> (CloudSyncRecord, Data)? {
            guard let path = record.encryptedValues[CloudSync.pathField] as? String,
                  let hash = record.encryptedValues[CloudSync.hashField] as? String,
                  let url = (record[CloudSync.payloadField] as? CKAsset)?.fileURL,
                  let data = try? Data(contentsOf: url) else { return nil }
            let kind: CloudSyncRecord.Kind = record.recordType == CloudSync.manifestRecordType ? .manifest : .file
            return (CloudSyncRecord(name: record.recordID.recordName, kind: kind, path: path, hash: hash), data)
        }
    }
}
