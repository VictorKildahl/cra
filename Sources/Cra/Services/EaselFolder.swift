import Foundation

/// The files one easel has in its folder: `<id>.json`, the `.bak` JSONStore keeps beside it, and its
/// pictures in `<id>/`. Library ▸ Easels ▸ Delete and sync remove an easel through it.
enum EaselFolder {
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
