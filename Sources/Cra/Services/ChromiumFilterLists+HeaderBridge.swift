import CraCore
import CraEngine
import Darwin
import Foundation

extension ChromiumFilterLists {
    static let headerSocketEnvKey = "CRA_HEADER_RULES_SOCK"

    struct TabTarget: Sendable, Equatable {
        let tabID: Int
        let clientID: Int
    }

    private struct HeaderPushPayload: Encodable {
        let headerRevision: String
        let headerRules: [BrowserHeaders.DNRModifyHeadersRule]
        let keepSentinel: Bool
    }

    private final class ClientConn {
        let id: Int
        let fd: Int32
        var readBuffer = Data()
        var source: DispatchSourceRead?

        init(id: Int, fd: Int32) {
            self.id = id
            self.fd = fd
        }
    }

    private final class PendingPush {
        let revision: String
        let keepSentinel: Bool
        let requiredClients: Set<Int>
        var awaitingClients: Set<Int>
        var appliedCount = 0
        var disconnectedRequiredClient: Bool
        var timeoutItem: DispatchWorkItem?
        private var continuation: CheckedContinuation<HeaderApplyOutcome, Never>?

        init(revision: String, keepSentinel: Bool, requiredClients: Set<Int>, awaitingClients: Set<Int>, disconnectedRequiredClient: Bool, continuation: CheckedContinuation<HeaderApplyOutcome, Never>) {
            self.revision = revision
            self.keepSentinel = keepSentinel
            self.requiredClients = requiredClients
            self.awaitingClients = awaitingClients
            self.disconnectedRequiredClient = disconnectedRequiredClient
            self.continuation = continuation
        }

        func finish(_ outcome: HeaderApplyOutcome) {
            timeoutItem?.cancel()
            timeoutItem = nil
            let cont = continuation
            continuation = nil
            cont?.resume(returning: outcome)
        }
    }

    private final class ProbeWaiter {
        var timeoutItem: DispatchWorkItem?
        private var continuation: CheckedContinuation<TabTarget?, Never>?

        init(continuation: CheckedContinuation<TabTarget?, Never>) {
            self.continuation = continuation
        }

        func finish(_ target: TabTarget?) {
            timeoutItem?.cancel()
            timeoutItem = nil
            let cont = continuation
            continuation = nil
            cont?.resume(returning: target)
        }
    }

    @MainActor
    private struct CachedTabID {
        weak var browser: CraBrowser?
        let tabID: Int
        let clientID: Int
    }

    private static let bridgeQueue = DispatchQueue(label: "dk.kildahl.cra.header-bridge")
    private static var listenFD: Int32 = -1
    private static var acceptSource: DispatchSourceRead?
    private static var socketPath: String?
    private static var nextClientID = 1
    private static var clients: [Int: ClientConn] = [:]
    private static var latestKeepSentinel = false
    private static var pendingPush: PendingPush?
    private static var probeWaiters: [String: ProbeWaiter] = [:]
    private static var earlyProbeReplies: [String: TabTarget] = [:]
    private static var onClientConnectedCallback: (@Sendable () -> Void)?

    @MainActor private static var tabIDCache: [ObjectIdentifier: CachedTabID] = [:]

    static func setOnHeaderBridgeClientConnected(_ callback: (@Sendable () -> Void)?) {
        bridgeQueue.sync {
            onClientConnectedCallback = callback
        }
    }

    /// Starts the in-memory Unix domain socket used to stream runtime `browser_headers` session rules
    /// and `chrome.commands` tab-ID probes between Cra and each profile's filter native host.
    static func startHeaderBridge() {
        bridgeQueue.sync {
            guard listenFD < 0 else { return }
            let candidate = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("cra-hdr-\(getpid()).sock").path
            let path: String
            if (try? MCPConnection.address(candidate)) != nil {
                path = candidate
            } else {
                path = AppPaths.file("hdr-\(getpid()).sock").path
            }
            var previous = stat()
            if lstat(path, &previous) == 0 {
                guard previous.st_uid == getuid(), previous.st_mode & S_IFMT == S_IFSOCK else { return }
                _ = unlink(path)
            }
            guard var addr = try? MCPConnection.address(path) else { return }
            let fd = MCPConnection.socket()
            guard fd >= 0 else { return }
            let bound = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
                close(fd)
                return
            }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            listenFD = fd
            socketPath = path
            setenv(headerSocketEnvKey, path, 1)

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: bridgeQueue)
            source.setEventHandler { acceptPendingClients() }
            source.setCancelHandler {
                if listenFD == fd { listenFD = -1 }
                close(fd)
            }
            acceptSource = source
            source.resume()
        }
    }

    static func stopHeaderBridge() {
        bridgeQueue.sync {
            pendingPush?.finish(.superseded)
            pendingPush = nil
            for waiter in probeWaiters.values { waiter.finish(nil) }
            probeWaiters.removeAll()
            earlyProbeReplies.removeAll()
            for client in clients.values {
                client.source?.cancel()
            }
            clients.removeAll()
            acceptSource?.cancel()
            acceptSource = nil
            if let path = socketPath {
                _ = unlink(path)
                socketPath = nil
            }
            latestKeepSentinel = false
        }
    }

    private static func isClientConnected(_ clientID: Int) -> Bool {
        bridgeQueue.sync { clients[clientID] != nil }
    }

    static var hasConnectedClient: Bool {
        bridgeQueue.sync { !clients.isEmpty }
    }

    /// Streams per-profile rules strictly in memory to each connected filter worker (`updateSessionRules`).
    /// Profiles with no rules in `byClient` receive `headerRules: []` (zero agent rule data ever crosses profiles).
    static func pushHeaderRules(
        byClient: [Int: [BrowserHeaders.DNRModifyHeadersRule]],
        keepSentinel: Bool,
        timeout: TimeInterval = BrowserHeaders.dnrApplyTimeout
    ) async -> HeaderApplyOutcome {
        let revision = UUID().uuidString
        let encoder = JSONEncoder()
        var encodedByClient: [Int: Data] = [:]
        for (cid, rules) in byClient {
            guard let data = try? encoder.encode(HeaderPushPayload(headerRevision: revision, headerRules: rules, keepSentinel: keepSentinel)) else {
                return .failed("Could not encode header rules.")
            }
            encodedByClient[cid] = data
        }
        guard let emptyPayload = try? encoder.encode(HeaderPushPayload(headerRevision: revision, headerRules: [], keepSentinel: keepSentinel)) else {
            return .failed("Could not encode header rules.")
        }
        return await withCheckedContinuation { cont in
            bridgeQueue.async {
                pendingPush?.finish(.superseded)
                pendingPush = nil
                latestKeepSentinel = keepSentinel

                let hasRulesToApply = byClient.values.contains { !$0.isEmpty }
                if clients.isEmpty {
                    cont.resume(returning: hasRulesToApply ? .timedOut : .applied)
                    return
                }

                var targets = Set<Int>()
                var failedClientIDs: [Int] = []
                for (id, client) in clients {
                    let payload = encodedByClient[id] ?? emptyPayload
                    if writeFrame(fd: client.fd, payload: payload) {
                        targets.insert(id)
                    } else {
                        failedClientIDs.append(id)
                    }
                }
                for id in failedClientIDs { disconnectClient(id) }
                let requiredTargets = Set(targets.filter { byClient[$0]?.isEmpty == false })
                let missedRequired = byClient.contains { cid, rules in !rules.isEmpty && !targets.contains(cid) }
                if targets.isEmpty {
                    cont.resume(returning: (hasRulesToApply || missedRequired) ? .timedOut : .applied)
                    return
                }

                let push = PendingPush(revision: revision, keepSentinel: keepSentinel, requiredClients: requiredTargets, awaitingClients: targets, disconnectedRequiredClient: missedRequired, continuation: cont)
                let timer = DispatchWorkItem {
                    if pendingPush === push {
                        pendingPush = nil
                        push.finish(.timedOut)
                    }
                }
                push.timeoutItem = timer
                pendingPush = push
                bridgeQueue.asyncAfter(deadline: .now() + timeout, execute: timer)
            }
        }
    }

    /// Resolves Chromium's extension `tabId` (`SessionTabHelper::IdForTab`) and owning profile worker `clientID`
    /// for `browser` without touching the page DOM or focus. Re-probes automatically if that profile's worker restarted.
    @MainActor
    static func probeTabTarget(for browser: CraBrowser, timeout: TimeInterval = 2.0) async -> TabTarget? {
        guard !browser.isClosed,
              !(browser is WebKitBrowser),
              browser.responds(to: #selector(CraBrowser.runExtensionCommand(_:extension:))) else { return nil }
        let key = ObjectIdentifier(browser)
        if let cached = tabIDCache[key], cached.browser === browser, isClientConnected(cached.clientID) {
            return TabTarget(tabID: cached.tabID, clientID: cached.clientID)
        }
        tabIDCache.removeValue(forKey: key)
        tabIDCache = tabIDCache.filter { $0.value.browser != nil }

        setHeaderRulesExpected(true)
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !browser.isClosed && ProcessInfo.processInfo.systemUptime < deadline {
            let token = "cra-tab-probe:\(UUID().uuidString)"
            let remaining = max(0.15, deadline - ProcessInfo.processInfo.systemUptime)
            let attemptTimeout = min(0.55, remaining)
            let dispatched = browser.runExtensionCommand(token, extension: extensionID)
            if !dispatched {
                try? await Task.sleep(nanoseconds: 80_000_000)
                continue
            }
            if let target = await awaitTabProbe(token: token, timeout: attemptTimeout), target.tabID > 0 {
                if !browser.isClosed {
                    tabIDCache[key] = CachedTabID(browser: browser, tabID: target.tabID, clientID: target.clientID)
                }
                return target
            }
        }
        return nil
    }

    @MainActor
    static func hasLiveCachedTab(for browser: CraBrowser) -> Bool {
        guard !browser.isClosed, let cached = tabIDCache[ObjectIdentifier(browser)], cached.browser === browser else {
            return false
        }
        return isClientConnected(cached.clientID)
    }

    private static func awaitTabProbe(token: String, timeout: TimeInterval) async -> TabTarget? {
        await withCheckedContinuation { cont in
            bridgeQueue.async {
                if let early = earlyProbeReplies.removeValue(forKey: token) {
                    cont.resume(returning: early.tabID > 0 ? early : nil)
                    return
                }
                let waiter = ProbeWaiter(continuation: cont)
                let timer = DispatchWorkItem {
                    if probeWaiters[token] === waiter {
                        probeWaiters.removeValue(forKey: token)
                        waiter.finish(nil)
                    }
                }
                waiter.timeoutItem = timer
                probeWaiters[token] = waiter
                bridgeQueue.asyncAfter(deadline: .now() + timeout, execute: timer)
            }
        }
    }

    /// The process at the other end of a connected Unix socket.
    static func peerPID(_ fd: Int32) -> pid_t? {
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return nil }
        return pid
    }

    static func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    private static func acceptPendingClients() {
        while listenFD >= 0 {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                break
            }
            var euid: uid_t = 0
            var egid: gid_t = 0
            // Same user is not enough: any process of the user could connect. Only Cra's own native
            // hosts, which Chromium starts as children of this process, may take part.
            guard getpeereid(clientFD, &euid, &egid) == 0, euid == getuid(),
                  let peer = peerPID(clientFD), parentPID(of: peer) == getpid() else {
                close(clientFD)
                continue
            }
            var one: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(clientFD, F_SETFD, FD_CLOEXEC)
            _ = fcntl(clientFD, F_SETFL, O_NONBLOCK)

            let id = nextClientID
            nextClientID += 1
            let client = ClientConn(id: id, fd: clientFD)
            let source = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: bridgeQueue)
            source.setEventHandler { readFromClient(id) }
            source.setCancelHandler { close(clientFD) }
            client.source = source
            clients[id] = client
            source.resume()

            // Never push another profile's agent rules to a newly connected profile worker;
            // only keep the inert sentinel if another profile has active session rules, and let
            // BrowserHeadersService re-sync if an active profile's worker restarted.
            if latestKeepSentinel {
                let sentinelPayload = try? JSONEncoder().encode(
                    HeaderPushPayload(headerRevision: UUID().uuidString, headerRules: [], keepSentinel: true)
                )
                if let sentinelPayload, !writeFrame(fd: clientFD, payload: sentinelPayload) {
                    disconnectClient(id)
                    continue
                }
                if let cb = onClientConnectedCallback {
                    DispatchQueue.main.async { cb() }
                }
            }
        }
    }

    private static func readFromClient(_ id: Int) {
        guard let client = clients[id] else { return }
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(client.fd, &buf, buf.count)
            if n > 0 {
                client.readBuffer.append(buf, count: n)
            } else if n == 0 {
                disconnectClient(id)
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                disconnectClient(id)
                return
            }
        }
        while client.readBuffer.count >= 4 {
            let size = client.readBuffer.prefix(4).enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
            guard (1...65_536).contains(size) else {
                disconnectClient(id)
                return
            }
            guard client.readBuffer.count >= 4 + size else { break }
            let frame = Data(client.readBuffer[4..<(4 + size)])
            client.readBuffer.removeSubrange(0..<(4 + size))
            handleClientMessage(frame, from: id)
        }
    }

    private static func disconnectClient(_ id: Int) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.source?.cancel()
        if let push = pendingPush, push.awaitingClients.remove(id) != nil {
            if push.requiredClients.contains(id) {
                push.disconnectedRequiredClient = true
            }
            if push.awaitingClients.isEmpty {
                if push.disconnectedRequiredClient {
                    pendingPush = nil
                    push.finish(.timedOut)
                } else if push.appliedCount > 0 || push.requiredClients.isEmpty {
                    pendingPush = nil
                    push.finish(.applied)
                }
            }
        }
    }

    private static func handleClientMessage(_ data: Data, from clientID: Int) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if let token = obj["tabProbe"] as? String {
            let rawID = (obj["tabId"] as? Int) ?? (obj["tabId"] as? NSNumber)?.intValue
            let resolved = (rawID ?? -1) > 0 ? rawID! : -1
            let target = TabTarget(tabID: resolved, clientID: clientID)
            if let waiter = probeWaiters.removeValue(forKey: token) {
                waiter.finish(resolved > 0 ? target : nil)
            } else {
                if earlyProbeReplies.count >= 32 { earlyProbeReplies.removeAll() }
                earlyProbeReplies[token] = target
            }
            return
        }
        if let rev = obj["headerApplied"] as? String, let push = pendingPush, push.revision == rev {
            push.awaitingClients.remove(clientID)
            push.appliedCount += 1
            if push.awaitingClients.isEmpty {
                pendingPush = nil
                push.finish(push.disconnectedRequiredClient ? .timedOut : .applied)
            }
            return
        }
        if let rev = obj["headerFailed"] as? String, let push = pendingPush, push.revision == rev {
            let err = obj["error"] as? String
            pendingPush = nil
            push.finish(.failed(err))
        }
    }

    static func writeFrame(fd: Int32, payload: Data) -> Bool {
        var size = UInt32(payload.count).littleEndian
        var framed = withUnsafeBytes(of: &size) { Data($0) }
        framed.append(payload)
        return framed.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, base.advanced(by: sent), raw.count - sent)
                if n > 0 {
                    sent += n
                } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let ready = Darwin.poll(&pfd, 1, 500)
                    if ready <= 0 { return false }
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    /// Native-host side client that connects to Cra's in-memory header bridge socket.
    final class HeaderBridgeClient {
        private let socketPath: String?
        private let onRules: (String, Data) -> Void
        private let writeQueue = DispatchQueue(label: "dk.kildahl.cra.header-bridge-client-write")
        private var currentFD: Int32 = -1
        private var pendingReplies: [Data] = []

        init(socketPath: String?, onRules: @escaping (String, Data) -> Void) {
            self.socketPath = socketPath
            self.onRules = onRules
        }

        func start() {
            guard let path = socketPath, !path.isEmpty else { return }
            DispatchQueue(label: "dk.kildahl.cra.header-bridge-client-read").async { [self] in
                connectLoop(path: path)
            }
        }

        func sendReply(_ payload: Data) {
            writeQueue.async { [self] in
                if currentFD >= 0 {
                    if !ChromiumFilterLists.writeFrame(fd: currentFD, payload: payload) {
                        shutdown(currentFD, SHUT_RDWR)
                    }
                } else {
                    if pendingReplies.count >= 32 { pendingReplies.removeFirst() }
                    pendingReplies.append(payload)
                }
            }
        }

        private func connectLoop(path: String) {
            while true {
                guard var addr = try? MCPConnection.address(path) else { return }
                let fd = MCPConnection.socket()
                guard fd >= 0 else {
                    usleep(150_000)
                    continue
                }
                let connected = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                // Whoever owns the path could have replaced Cra's socket with its own. Rules are
                // taken only from the process that started this host: the Cra that runs Chromium.
                guard connected == 0, ChromiumFilterLists.peerPID(fd) == getppid() else {
                    close(fd)
                    usleep(150_000)
                    continue
                }
                writeQueue.sync {
                    currentFD = fd
                    let queued = pendingReplies
                    pendingReplies.removeAll()
                    for item in queued {
                        _ = ChromiumFilterLists.writeFrame(fd: fd, payload: item)
                    }
                }
                readFrames(fd: fd)
                writeQueue.sync {
                    if currentFD == fd { currentFD = -1 }
                }
                close(fd)
                usleep(150_000)
            }
        }

        private func readFrames(fd: Int32) {
            func readExact(_ count: Int) -> Data? {
                var data = Data()
                var buf = [UInt8](repeating: 0, count: min(count, 16_384))
                while data.count < count {
                    let want = min(buf.count, count - data.count)
                    let n = Darwin.read(fd, &buf, want)
                    if n > 0 {
                        data.append(buf, count: n)
                    } else if n < 0 && errno == EINTR {
                        continue
                    } else {
                        return nil
                    }
                }
                return data
            }
            while let header = readExact(4) {
                let size = header.enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
                guard (1...(8 * 1024 * 1024)).contains(size), let payload = readExact(size) else { return }
                if let obj = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
                   let revision = obj["headerRevision"] as? String, UUID(uuidString: revision) != nil {
                    onRules(revision, payload)
                }
            }
        }
    }
}
