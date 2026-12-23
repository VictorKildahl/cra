import Foundation

/// The captures the capture menu's Save to Library keeps (#2154), in a folder of Cra's own that Library ▸ Media shows as
/// Cra Captures, as Arc's Media has Arc Captures.
enum LibraryCaptures {
    static var folder: URL { AppPaths.supportDir.appendingPathComponent("Captures", isDirectory: true) }

    /// The file it is kept in, or nil when it couldn't be written. Never over another capture: two taken in the same second
    /// would have one name.
    static func save(_ png: Data, at date: Date = Date()) -> URL? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = String(fileName(at: date).dropLast(4))
            var file = folder.appendingPathComponent(name + ".png")
            var n = 2
            while FileManager.default.fileExists(atPath: file.path) {
                file = folder.appendingPathComponent("\(name) \(n).png")
                n += 1
            }
            try png.write(to: file, options: .withoutOverwriting)
            return file
        } catch {
            NSLog("Cra: saving a capture to the Library failed: %@", error.localizedDescription)
            return nil
        }
    }

    static func replace(_ file: URL, with png: Data) {
        do { try png.write(to: file, options: .atomic) } catch {
            NSLog("Cra: updating a capture in the Library failed: %@", error.localizedDescription)
        }
    }

    /// Whether it's gone, also when it was already (deleted in the Finder meanwhile).
    static func remove(_ file: URL) -> Bool {
        try? FileManager.default.removeItem(at: file)
        return !FileManager.default.fileExists(atPath: file.path)
    }

    /// Every capture's file name: the capture menu's Save… offers it too.
    static func fileName(at date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Cra Capture \(f.string(from: date)).png"
    }
}
