import Foundation

/// A folder entry that `readdir` returned.
public enum DirectoryEntry {
    /// The entry's name, read as far as its length and no further. readdir packs entries only as long as their names, so
    /// `d_name` is rarely its declared 1024 bytes: copying it whole read past the last entry of readdir's buffer, which
    /// crashed when that buffer ended at the end of mapped memory.
    public static func name(_ entry: UnsafePointer<dirent>) -> String {
        let bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + MemoryLayout<dirent>.offset(of: \dirent.d_name)!,
                                           count: Int(entry.pointee.d_namlen))
        return String(decoding: bytes, as: UTF8.self)
    }
}
