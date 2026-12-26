import CraCore
import Foundation

/// This phone's "Pin to Space:" requests (`PhonePins` in CraCore): `phone-pins-<device>.json` beside the Mac's bundle in
/// the sync folder. The phone writes only this file, never the Mac's; a Mac carries the requests out at its next look.
/// With the Mac's sidebar here from the iCloud Documents container and from CloudKit (#2814), the file goes to both: the
/// Macs may read either, and a Mac that finds a request twice carries it out once.
/// Every read and write runs on one queue, so a pick made while the Spaces are read is never lost.
enum PhonePinsStore {
    private static let queue = DispatchQueue(label: "dk.kildahl.cra.phone-pins")
    /// The file's requests once read. Queue only.
    private static var current: PhonePins?

    /// This phone in the file's name: made once, never the device's name or any id Apple gives it.
    static let device: String = {
        let key = "CraPhonePinsDevice"
        if let saved = UserDefaults.standard.string(forKey: key), PhonePins.isFileName(PhonePins.fileName(device: saved)) { return saved }
        let made = UUID().uuidString
        UserDefaults.standard.set(made, forKey: key)
        return made
    }()

    /// The requests still waiting after a read of the Mac's sidebar and manifest (off the main thread): the rest are
    /// dropped from the file.
    static func pending(in folders: [URL], document: SidebarDocument?, handled: Set<UUID>) -> PhonePins {
        queue.sync {
            var pins = load(in: folders)
            let waiting = pins.pending(document: document, handled: handled, now: Date())
            if waiting != pins.requests {
                pins.requests = waiting
                save(pins, in: folders)
            }
            return pins
        }
    }

    /// Changes the requests and writes the file; `done` gets them on the main thread.
    static func change(in folders: [URL], _ body: @escaping (inout PhonePins) -> Void, done: @escaping (PhonePins) -> Void) {
        queue.async {
            var pins = load(in: folders)
            body(&pins)
            save(pins, in: folders)
            DispatchQueue.main.async { done(pins) }
        }
    }

    private static func file(in folder: URL) -> URL { folder.appendingPathComponent(PhonePins.fileName(device: device)) }

    /// The file written last, where the folders hold one each.
    private static func load(in folders: [URL]) -> PhonePins {
        if let current { return current }
        func written(_ folder: URL) -> Date {
            (try? file(in: folder).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        let read = folders.sorted { written($0) > written($1) }.lazy.compactMap { folder -> PhonePins? in
            var data: Data?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: file(in: folder), options: [], error: &error) { data = try? Data(contentsOf: $0) }
            return data.flatMap(PhonePins.read)
        }.first ?? PhonePins()
        current = read
        return read
    }

    private static func save(_ pins: PhonePins, in folders: [URL]) {
        current = pins
        guard let data = try? encoder.encode(pins) else { return }
        for folder in folders {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: file(in: folder), options: .forReplacing, error: &error) { url in
                try? data.write(to: url, options: .atomic)
            }
        }
        DispatchQueue.main.async { CloudSidebar.sendPins() }
    }

    /// The Mac's way (`JSONStore`, `SettingsSyncService`): ISO 8601 dates, sorted keys.
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}
