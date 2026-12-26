import CloudKit
import CraCore
import Foundation

// The zone the Macs sync through (docs/sync-cloudkit.md), as the iPhone uses it (#2814). No UIKit: scripts/test-cloud-sync.sh
// compiles this file on the Mac beside the Mac's own transport, so the two never read a record differently.

protocol SidebarZone {
    /// The records of these names that are there. Throws when iCloud can't be reached, `SidebarZoneNoAccount` without one.
    func files(_ names: [String]) async throws -> [MobileCloudSidebar.File]
    /// Saves this phone's own record over what it holds.
    func save(_ file: MobileCloudSidebar.File) async throws
}

/// No iCloud account on this phone, or one that may not use iCloud.
struct SidebarZoneNoAccount: Error {}

/// The person's own iCloud private database, which only their Apple ID can read.
final class CloudKitSidebarZone: SidebarZone {
    private let container = CKContainer(identifier: CloudSync.containerID)
    private let zoneID: CKRecordZone.ID

    /// `zone`: the one the Macs' releases sync through; a test names its own.
    init(zone: CloudSyncZone = .standard) {
        zoneID = CKRecordZone.ID(zoneName: zone.name, ownerName: CKCurrentUserDefaultName)
    }

    /// CloudKit's own limits are a minute a request and a week in all; someone is looking at the sheet.
    private static let limits: CKOperation.Configuration = {
        let limits = CKOperation.Configuration()
        limits.qualityOfService = .userInitiated
        limits.timeoutIntervalForRequest = 15
        limits.timeoutIntervalForResource = 25
        return limits
    }()

    func files(_ names: [String]) async throws -> [MobileCloudSidebar.File] {
        let ids = names.map { CKRecord.ID(recordName: $0, zoneID: zoneID) }
        do {
            let results = try await container.privateCloudDatabase.configuredWith(configuration: Self.limits) { try await $0.records(for: ids) }
            var found: [MobileCloudSidebar.File] = []
            for (_, result) in results {
                switch result {
                case .success(let record): Self.file(record).map { found.append($0) }
                case .failure(let error) where Self.isAbsent(error): break
                case .failure(let error): throw error
                }
            }
            return found
        } catch where Self.isAbsent(error) {
            return []
        } catch let error as CKError where error.code == .notAuthenticated {
            // Asked this way, not by accountStatus(), which can hang and has no limit of its own.
            throw SidebarZoneNoAccount()
        }
    }

    func save(_ file: MobileCloudSidebar.File) async throws {
        let bytes = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)")
        try file.data.write(to: bytes)
        defer { try? FileManager.default.removeItem(at: bytes) }
        let record = Self.record(file, name: CloudSync.recordName(path: file.path, hash: SidebarBundle.hash), zone: zoneID, payload: bytes)
        // Only this phone writes this record: what it holds now replaces what it held.
        let result = try await container.privateCloudDatabase.configuredWith(configuration: Self.limits) {
            try await $0.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys, atomically: true)
        }
        for (_, saved) in result.saveResults { _ = try saved.get() }
    }

    private static func isAbsent(_ error: Error) -> Bool {
        [.unknownItem, .zoneNotFound, .userDeletedZone].contains((error as? CKError)?.code)
    }

    // MARK: Records, as the Mac's CloudKitSyncTransport fills and reads them

    static func record(_ file: MobileCloudSidebar.File, name: String, zone: CKRecordZone.ID, payload: URL) -> CKRecord {
        let record = CKRecord(recordType: CloudSync.fileRecordType, recordID: CKRecord.ID(recordName: name, zoneID: zone))
        record.encryptedValues[CloudSync.pathField] = file.path as NSString
        record.encryptedValues[CloudSync.hashField] = file.hash as NSString
        record[CloudSync.payloadField] = CKAsset(fileURL: payload)
        return record
    }

    static func file(_ record: CKRecord) -> MobileCloudSidebar.File? {
        guard let path = record.encryptedValues[CloudSync.pathField] as? String,
              let hash = record.encryptedValues[CloudSync.hashField] as? String,
              let url = (record[CloudSync.payloadField] as? CKAsset)?.fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return MobileCloudSidebar.File(path: path, hash: hash, data: data)
    }
}
