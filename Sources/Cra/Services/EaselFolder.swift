import Foundation

struct EaselEntry: Equatable, Sendable {
    let id: UUID
    var title: String
    let edited: Date
}

/// The files one easel has in its folder: `<id>.json`, the `.bak` JSONStore keeps beside it, and its
/// pictures in `<id>/`. Library ▸ Easels ▸ Delete and sync remove an easel through it.
enum EaselFolder {
    /// Listing a board doesn't need its cards, paths or images. A scan is read-only, even for
    /// a half-written file from sync. The editor and visible thumbnails read the full drawing.
    private struct Header: Decodable {
        let id: UUID
        let title: String
    }

    static func entries(in folder: URL) -> [EaselEntry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let decoder = JSONDecoder()
        var entries: [EaselEntry] = []
        for url in files where url.pathExtension == "json" {
            if Task.isCancelled { return [] }
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: url),
                  let header = try? decoder.decode(Header.self, from: data), header.id == id else { continue }
            let edited = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            entries.append(EaselEntry(id: id, title: header.title, edited: edited))
        }
        return entries
    }

    /// The whole drawing, for a thumbnail: nil when it can't be read now. Only reads, where JSONStore sets a damaged
    /// file aside: sync may be half way through writing it. Dates as JSONStore writes them, or every capture is left out.
    static func drawing(_ id: UUID, in folder: URL) -> Easel? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(id.uuidString + ".json")),
              let easel = try? decoder.decode(Easel.self, from: data), easel.id == id else { return nil }
        return easel
    }

    /// A shared link makes a new board. Its pictures are already in place when the document is saved.
    static func saveShared(_ easel: Easel, to store: JSONStore<Easel>, pictures: URL) -> Bool {
        guard !easel.items.isEmpty, store.saveNow(easel) else {
            try? FileManager.default.removeItem(at: pictures)
            return false
        }
        return true
    }

    static func remove(_ id: UUID, in folder: URL) {
        for name in [id.uuidString + ".json", id.uuidString + ".json.bak", id.uuidString] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
