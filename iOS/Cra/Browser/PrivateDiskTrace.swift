import UIKit

/// For `-CraTracePrivateDisk`: whenever a UI test reads it, whether anything the app keeps on disk names an open
/// incognito tab, written since the app started (a run before may have left anything), by its id (a page's picture
/// and its place in the page are filed under it) or its site (its icon is filed under it, and the site's pages,
/// cookies or caches written down would carry it). An incognito tab is kept in memory only. Says too what of it is in
/// memory, so a test knows there was something to write.
final class PrivateDiskTrace: UIView {
    /// The open incognito tabs' ids and sites, and whether their icon and picture are in memory.
    var look: () -> (marks: [String], icon: Bool, picture: Bool) = { ([], false, false) }
    /// Made as the app starts: a file last written before then is another run's.
    private let started = Date()

    override var accessibilityValue: String? {
        get {
            let (marks, icon, picture) = look()
            let memory = [icon ? "icon" : nil, picture ? "picture" : nil].compactMap { $0 }
            let found = Self.files(naming: marks, since: started)
            return "in memory: \(memory.isEmpty ? "none" : memory.joined(separator: " "))"
                + "; on disk: \(found.isEmpty ? "none" : found.prefix(5).joined(separator: ", "))"
        }
        set {}
    }

    /// Every file under the app's home folder written since the app started whose path or bytes (UTF-8 or UTF-16) hold
    /// one of `marks`, relative to it.
    private static func files(naming marks: [String], since started: Date) -> [String] {
        guard !marks.isEmpty else { return [] }
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL
        let patterns = marks.flatMap { [Data($0.utf8), $0.data(using: .utf16LittleEndian) ?? Data()] }
        var found: [String] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        for case let file as URL in FileManager.default.enumerator(at: home, includingPropertiesForKeys: keys) ?? .init() {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  // Not Foundation's `>=`: an iOS 27.2 beta lacks it (crash-date-compare-27-2-beta).
                  (values.contentModificationDate ?? .distantFuture).isAtOrAfter(started) else { continue }
            let path = String(file.standardizedFileURL.path.dropFirst(home.path.count + 1))
            if marks.contains(where: path.contains) {
                found.append(path)
            } else if (values.fileSize ?? 0) < 50_000_000, let data = try? Data(contentsOf: file, options: .alwaysMapped),
                      patterns.contains(where: { data.range(of: $0) != nil }) {
                found.append(path)
            }
        }
        return found
    }
}
