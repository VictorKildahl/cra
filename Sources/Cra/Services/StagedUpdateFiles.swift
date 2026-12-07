import Darwin
import Foundation

/// The files of an update Sparkle staged, as macOS sees them (CraCore `UpdatePrewarm`): what it decides
/// about a file stays with that file, and Sparkle installs by moving the staged files into place.
enum StagedUpdateFiles {
    /// For a staged copy run with CRA_PREWARM=1, at the top of main.swift: 0 when this copy's Cra
    /// Framework loaded, `UpdatePrewarm.frameworkRefusedStatus` (and dyld's reason on stderr) when it
    /// didn't. The main program links the framework weakly, so dyld goes on without it. A bundle
    /// without Cra Framework (CEF builds, which load theirs later) has nothing to check.
    static func prewarmStatus() -> Int32 {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return 0 }
        let framework = frameworks.appendingPathComponent("Cra Framework.framework/Cra Framework")
        guard FileManager.default.fileExists(atPath: framework.deletingLastPathComponent().path) else { return 0 }
        for i in 0..<_dyld_image_count() where String(cString: _dyld_get_image_name(i)).hasSuffix("/Cra Framework") {
            return 0
        }
        if dlopen(framework.path, RTLD_LAZY) != nil { return 0 }
        let reason = dlerror().map { String(cString: $0) } ?? "no reason given"
        FileHandle.standardError.write(Data("Cra Framework did not load: \(reason)\n".utf8))
        return UpdatePrewarm.frameworkRefusedStatus
    }

    /// Replaces the app bundle at `path` with a clone of itself: the same bytes in files macOS has not
    /// judged, at the same path, so whatever it decided about the old files isn't installed with them.
    /// The swap is atomic, so Sparkle finds either copy whole; false when the bundle couldn't be cloned
    /// or was gone (Sparkle took it) before the swap.
    static func renew(_ path: String) -> Bool {
        let fresh = path + ".fresh"
        let fm = FileManager.default
        try? fm.removeItem(atPath: fresh)
        guard clonefile(path, fresh, UInt32(CLONE_NOFOLLOW)) == 0 else {
            CraLog.note("update prewarm: couldn't clone \(path): \(String(cString: strerror(errno)))")
            return false
        }
        defer { try? fm.removeItem(atPath: fresh) }
        guard renamex_np(fresh, path, UInt32(RENAME_SWAP)) == 0 else {
            CraLog.note("update prewarm: couldn't swap in fresh files at \(path): \(String(cString: strerror(errno)))")
            return false
        }
        return true
    }

    /// The file's inode number, which a renewed file doesn't share with the one it replaced.
    static func fileNumber(_ path: String) -> UInt64? {
        var st = stat()
        return stat(path, &st) == 0 ? UInt64(st.st_ino) : nil
    }
}
