import Foundation

/// The walk behind Library ▸ Media (MediaScanner): each folder's top level, one name at a time, so a folder of a
/// million files is never held whole, and only a picture or video the search wants is looked at further
/// (MediaLibrary.Newest). readdir rather than FileManager, whose URL for each entry made a folder of 100,000 files that
/// aren't pictures take 0.6 s instead of 0.09 s. What FileManager's `.skipsHiddenFiles` and `isRegularFile` left out
/// stays out: names starting with a dot, files flagged hidden, folders, packages and links. Foundation only, so
/// scripts/test-policies.sh runs it on a folder of its own.
enum MediaFolderScan {
    static func newest(in folders: [URL], query: String, hidden: Set<String> = [], limit: Int = 500) -> [MediaLibrary.File] {
        var newest = MediaLibrary.Newest(query: query, hidden: hidden, limit: limit)
        var read = Set<String>()
        for dir in folders {
            // The real path, as FileManager listed it: the hidden are remembered by the paths it gave.
            guard let real = realpath(dir.path, nil) else { continue }
            let base = String(cString: real)
            free(real)
            // A folder ticked twice (Screenshots is often the Desktop) is read once.
            guard read.insert(base).inserted, let d = opendir(base) else { continue }
            defer { closedir(d) }
            let prefix = base.hasSuffix("/") ? base : base + "/"
            while let entry = readdir(d) {
                let type = entry.pointee.d_type
                guard type == DT_REG || type == DT_UNKNOWN else { continue }
                let name = withUnsafeBytes(of: entry.pointee.d_name) {
                    String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
                }
                guard !name.hasPrefix(".") else { continue }
                // `wants` reads the name through NSString: without a pool of its own a million names stay until the end.
                autoreleasepool {
                    let path = prefix + name
                    guard newest.wants(path) else { return }
                    var info = stat()
                    guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(UF_HIDDEN) == 0 else { return }
                    let modified = info.st_mtimespec
                    newest.add(.init(path: path, date: Date(timeIntervalSince1970: Double(modified.tv_sec) + Double(modified.tv_nsec) / 1e9)))
                }
            }
        }
        return newest.files
    }
}
