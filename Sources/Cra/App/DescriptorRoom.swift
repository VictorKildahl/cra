import Darwin

/// Scenarios only: takes away the descriptors Cra could still open, so a page has to start with none left
/// (crash-no-descriptors-left). It lowers this copy's own limit, never the Mac's, and fills the rest with /dev/null.
@MainActor enum DescriptorRoom {
    /// Above what a scenario's Cra has open, below what the whole Mac would notice.
    private static let limit: rlim_t = 2048
    private static var held: [Int32] = []
    private static var before: rlimit?

    /// Leaves `free` descriptors, or gives every held one back with Cra's own limit (nil). Asked again, it also takes the
    /// ones Cra closed since. Says what happened.
    static func leave(_ free: Int?) -> String {
        guard let free else {
            for fd in held { close(fd) }
            let gave = held.count
            held = []
            if var own = before { setrlimit(RLIMIT_NOFILE, &own) }
            before = nil
            return "gave back \(gave)"
        }
        if before == nil {
            var now = rlimit()
            guard getrlimit(RLIMIT_NOFILE, &now) == 0 else { return "no limit read" }
            before = now
            now.rlim_cur = min(now.rlim_cur, limit)
            setrlimit(RLIMIT_NOFILE, &now)
        }
        while case let fd = open("/dev/null", O_RDONLY | O_CLOEXEC), fd >= 0 { held.append(fd) }
        let reason = errno
        for _ in 0..<min(free, held.count) { close(held.removeLast()) }
        return "holding \(held.count), errno \(reason)"
    }
}
