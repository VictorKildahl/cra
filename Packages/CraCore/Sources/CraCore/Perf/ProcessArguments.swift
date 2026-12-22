import Foundation

/// What macOS gives for a process's arguments (`KERN_PROCARGS2`): the argument count, the path, then each argument and
/// environment variable, all ending in a zero byte.
public enum ProcessArguments {
    /// The rest of the first argument that starts with `prefix` (`--type=` gives `renderer`).
    ///
    /// The C functions walk the bytes, and only the match becomes a String: the performance recorder reads every new
    /// helper this way, and splitting the whole buffer into Strings cost it up to 1 ms a helper in a debug build, most
    /// of what the recorder cost in a short run.
    public static func value(_ prefix: String, in bytes: UnsafeRawBufferPointer) -> String? {
        let countSize = MemoryLayout<Int32>.size
        guard let start = bytes.bindMemory(to: CChar.self).baseAddress, bytes.count > countSize else { return nil }
        let prefixLength = strlen(prefix)
        var at = countSize
        while at < bytes.count {
            let length = strnlen(start + at, bytes.count - at)
            if length >= prefixLength, strncmp(start + at, prefix, prefixLength) == 0 {
                return String(decoding: bytes[(at + prefixLength)..<(at + length)], as: UTF8.self)
            }
            at += length + 1
        }
        return nil
    }
}
