import Foundation

/// Where Settings ▸ Sync keeps its bundle: the iCloud switch, or a folder a provider syncs.
public enum SyncLocation: Codable, Equatable, Sendable {
    case iCloud
    case folder(String)
}

/// sync.json: what survives a relaunch of Settings ▸ Sync on this Mac (SettingsSyncService). The location and the last
/// bundle written or applied, so a bundle seen before is not applied again and an unchanged sidebar is not written again.
/// It never syncs: settings.json goes to the other Macs, this file stays on this one. The decoder is the synthesized one
/// the app's type had before it moved here (`devices` required, the rest optional); unknown keys are ignored, so a newer
/// Cra's file reads in an older one.
public struct SyncState: Codable, Equatable {
    public var location: SyncLocation?
    public var lastApplied: SyncManifest?
    public var lastWritten: SyncManifest?
    public var devices: [String] = []
    /// The iPhone's pin requests this Mac handled, or saw a manifest list, by id string → when (PhonePins).
    /// Missing in a sync.json from an older Cra.
    public var phonePins: [String: Date]?
    /// Settings ▸ Sync ▸ "Sync through CloudKit" (#1670, CloudKitSwitch): per Mac, so it lives here and not in the
    /// settings.json that syncs. Saved only while on; missing (off) in a sync.json from an older Cra, and an older Cra
    /// reading this file ignores it.
    public var cloudKit: Bool?

    public init(location: SyncLocation? = nil, lastApplied: SyncManifest? = nil, lastWritten: SyncManifest? = nil,
                devices: [String] = [], phonePins: [String: Date]? = nil, cloudKit: Bool? = nil) {
        self.location = location
        self.lastApplied = lastApplied
        self.lastWritten = lastWritten
        self.devices = devices
        self.phonePins = phonePins
        self.cloudKit = cloudKit
    }

    /// The switch as a Bool: false while the key is missing.
    public var throughCloudKit: Bool {
        get { cloudKit == true }
        set { cloudKit = newValue ? true : nil }
    }

    /// `phonePins` by id.
    public var phonePinsHandled: [UUID: Date] {
        get {
            var out: [UUID: Date] = [:]
            for (k, v) in phonePins ?? [:] { if let id = UUID(uuidString: k) { out[id] = v } }
            return out
        }
        set { phonePins = newValue.isEmpty ? nil : Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.uuidString, $0.value) }) }
    }
}
