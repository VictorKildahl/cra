import Foundation

/// Whether this Cra owns its data folder: no other live process holds Chromium's profile lock in it
/// (`SingletonLock`, a symbolic link to "<host>-<pid>" that Chrome's process singleton makes). Another Cra with a
/// data folder of its own (a test copy with CRA_DATA_DIR, while the installed Cra runs) doesn't count: launch
/// migrations of this folder (extension copies, staged imports, removed profiles) need only the folder to be free
/// (GitHub #299's unpacked-extension-copy failed locally because any running Cra counted).
public enum DataFolderOwner {
    /// `lockTarget`: where `SingletonLock` points, nil without one. `host`: this Mac's host name. `isAlive`: whether
    /// a process id runs. A lock from another host, or one this can't read, counts as held.
    public static func isFree(lockTarget: String?, host: String, me: Int32, isAlive: (Int32) -> Bool) -> Bool {
        guard let target = lockTarget else { return true }
        guard let pid = pid(in: target, host: host) else { return false }
        return pid == me || !isAlive(pid)
    }

    /// The other Cra that has this folder open: the one Chromium handed this launch's addresses to, when it ends without
    /// ever being ready (it reports that as a plain success). nil when no other one runs on it, so Chromium failed.
    public static func other(lockTarget: String?, host: String, me: Int32, isAlive: (Int32) -> Bool) -> Int32? {
        guard let target = lockTarget, let pid = pid(in: target, host: host), pid != me, isAlive(pid) else { return nil }
        return pid
    }

    /// The process a lock names; nil when it can't be read or is another Mac's.
    private static func pid(in target: String, host: String) -> Int32? {
        guard let dash = target.lastIndex(of: "-"), let pid = Int32(target[target.index(after: dash)...]), pid > 0,
              target[..<dash] == host else { return nil }
        return pid
    }
}
