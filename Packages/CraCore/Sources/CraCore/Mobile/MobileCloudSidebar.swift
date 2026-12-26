import Foundation

/// The iPhone's side of the Mac's "Sync through CloudKit" (#2814, docs/sync-cloudkit.md). The phone read the Mac's sidebar
/// only from the iCloud Documents container, which a Mac with iCloud Drive off never writes. It now also reads the zone the
/// Macs sync through, by the records' names: the manifest, and the sidebar and settings when the manifest is a new one.
/// Easels and their pictures stay in iCloud. The phone keeps what it read in a folder laid out as the Mac's own bundle, so
/// the reader of the Documents container reads it too, and never writes the Mac's records. Its pins (PhonePins) go up as
/// one record of its own. Nothing here knows CloudKit: `fetch` is the app's.
public enum MobileCloudSidebar {
    /// A record of the zone: its bundle path, the hash it carries and its bytes.
    public struct File: Equatable, Sendable {
        public var path: String
        public var hash: String
        public var data: Data

        public init(path: String, hash: String, data: Data) {
            self.path = path
            self.hash = hash
            self.data = data
        }
    }

    /// What a look at the zone found.
    public enum Round: Equatable, Sendable {
        /// The bundle the phone already keeps.
        case unchanged
        /// A new whole bundle: its files by path. The manifest is written last.
        case bundle(manifest: Data, files: [String: Data])
        /// No Mac syncs through CloudKit on this Apple ID, or its data was deleted: what the phone keeps goes.
        case nothing
        /// The sidebar isn't the one the manifest lists, a Mac saving meanwhile or a damaged record: the next look asks again.
        case notWhole
    }

    /// The bundle files the phone reads.
    public static let paths = [SettingsSync.sidebarName, SettingsSync.settingsName]
    /// How often a look starts over when a Mac saved between the manifest and the files.
    public static let tries = 3

    /// One look. `kept`: the manifest the phone keeps. `fetch`: the records of these names that are there; it throws when
    /// iCloud can't be reached, and then nothing changes on the phone.
    public static func look(kept: Data?, hash: (Data) -> String, fetch: ([String]) async throws -> [File]) async rethrows -> Round {
        for _ in 0..<tries {
            guard let manifest = try await fetch([CloudSync.manifestRecordName]).first(where: { $0.path == SettingsSync.manifestName }) else {
                return .nothing
            }
            let listed = CloudSync.listedFiles(manifest.data)
            guard hash(manifest.data) == manifest.hash, listed[SettingsSync.sidebarName] != nil else { continue }
            if manifest.data == kept { return .unchanged }
            let wanted = paths.filter { listed[$0] != nil }
            var files: [String: Data] = [:]
            for file in try await fetch(wanted.map { CloudSync.recordName(path: $0, hash: hash) })
            where wanted.contains(file.path) && hash(file.data) == listed[file.path] {
                files[file.path] = file.data
            }
            if files.count == wanted.count { return .bundle(manifest: manifest.data, files: files) }
        }
        return .notWhole
    }

    // MARK: Which copy the phone shows

    public enum Copy: Equatable, Sendable {
        /// The iCloud Documents container's.
        case documents
        /// The one kept from the zone.
        case zone
    }

    /// The newer bundle by its manifest's date. A Mac with iCloud Drive on writes the same one to both, and a Mac whose
    /// iCloud Drive was turned off leaves an old one in the container. The container's sidebar without a manifest yet
    /// (iCloud brings them one by one) is shown as before.
    public static func shown(hasDocuments: Bool, documentsWrittenAt: Date?, zoneWrittenAt: Date?) -> Copy {
        guard let zoneWrittenAt else { return .documents }
        guard hasDocuments else { return .zone }
        guard let documentsWrittenAt else { return .documents }
        return zoneWrittenAt > documentsWrittenAt ? .zone : .documents
    }

    /// What the Spaces sheet says with no Spaces found: with an iCloud account there, but no iCloud Drive on this phone,
    /// it is the Mac that hasn't synced.
    public static func sheet(_ read: MobileSpacesSheet.Read, reachedICloud: Bool) -> MobileSpacesSheet.Read {
        read == .unavailable && reachedICloud ? .nothingSynced : read
    }

    // MARK: The phone's pins

    /// Whether the phone's file goes up: a Mac syncs through the zone, and it differs from the one sent last. A phone that
    /// never asked for anything sends nothing.
    public static func sendsPins(_ pins: PhonePins, hash: String, sent: String?, zoneInUse: Bool) -> Bool {
        zoneInUse && hash != sent && !(pins.requests.isEmpty && sent == nil)
    }

    // MARK: Signing

    /// Whether this copy of the iPhone app may use CloudKit, from its embedded provisioning profile: CKContainer traps in
    /// one signed without it (someone's own build of Cra with their own team). TestFlight and the App Store leave the
    /// profile out, and only Cra's own releases come from there.
    public static func signedForCloudKit(profile: Data?) -> Bool {
        guard let profile else { return true }
        guard let start = profile.range(of: Data("<?xml".utf8)), let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return false }
        func strings(_ key: String) -> [String] { entitlements[key] as? [String] ?? (entitlements[key] as? String).map { [$0] } ?? [] }
        return CloudSync.signedForCloudKit(containers: strings(CloudSync.containersEntitlement), services: strings(CloudSync.servicesEntitlement))
    }
}
