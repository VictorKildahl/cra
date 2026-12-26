import CraCore
import CryptoKit
import Foundation

/// The Mac's bundle as the iPhone keeps it from the zone (#2814): `sidebar.json`, `settings.json` and `manifest.json` in one
/// folder, laid out as the iCloud Documents container's, so one reader reads both. No UIKit, for scripts/test-cloud-sync.sh.
struct SidebarBundle {
    let folder: URL
    let zone: SidebarZone

    /// What a look at the zone changed here.
    enum Outcome: Equatable { case changed, same, nothing, noAccount, failed }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private var manifest: URL { folder.appendingPathComponent(SettingsSync.manifestName) }
    /// The hash of the pins the zone has from this phone, outside the bundle's folder.
    private var sent: URL { folder.deletingLastPathComponent().appendingPathComponent("phone-pins-sent") }

    /// Whether a Mac's bundle is kept here.
    var isThere: Bool { FileManager.default.fileExists(atPath: manifest.path) }

    /// One look at the zone. Without iCloud, or when no Mac syncs through it, what was kept goes; when it can't be reached,
    /// what was kept stays.
    func refresh() async -> Outcome {
        do {
            switch try await MobileCloudSidebar.look(kept: try? Data(contentsOf: manifest), hash: Self.hash, fetch: zone.files) {
            case .unchanged, .notWhole:
                return .same
            case .bundle(let manifest, let files):
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (path, data) in files { try data.write(to: folder.appendingPathComponent(path), options: .atomic) }
                try manifest.write(to: self.manifest, options: .atomic)
                return .changed
            case .nothing:
                return forget() ? .changed : .nothing
            }
        } catch is SidebarZoneNoAccount {
            return forget() ? .changed : .noAccount
        } catch {
            return .failed
        }
    }

    /// Whether anything was kept.
    private func forget() -> Bool {
        let had = isThere
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: sent)
        return had
    }

    /// Sends this phone's pins when the zone hasn't had them. One that fails goes with the next look.
    func sendPins(_ name: String) async {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)), let pins = PhonePins.read(data) else { return }
        let hash = Self.hash(data)
        guard MobileCloudSidebar.sendsPins(pins, hash: hash, sent: try? String(contentsOf: sent, encoding: .utf8), zoneInUse: isThere) else { return }
        do {
            try await zone.save(MobileCloudSidebar.File(path: name, hash: hash, data: data))
            try Data(hash.utf8).write(to: sent, options: .atomic)
        } catch {}
    }
}

extension PhonePins {
    static func read(_ data: Data) -> PhonePins? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PhonePins.self, from: data)
    }
}
