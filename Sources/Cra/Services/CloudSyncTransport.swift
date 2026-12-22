import Foundation

// How Settings ▸ Sync's bundle reaches CloudKit (#1670, docs/sync-cloudkit.md): CloudSyncMirror moves whole bundles
// between the mirror folder and a CloudSyncTransport. The real one is CloudKitSyncTransport (the person's iCloud
// private database); InMemoryCloudSyncTransport stands in for it in the harness, and for two Macs at once.

/// A record and its bytes.
struct CloudSyncPayload: Equatable {
    var record: CloudSyncRecord
    var data: Data
}

/// One page of changes in the zone since a change token.
struct CloudSyncChanges: Equatable {
    var changed: [CloudSyncPayload]
    var deleted: [String]
    /// Record name → tag (CloudSyncState.Entry.tag) of every changed record.
    var tags: [String: String]
    var token: Data?
    var moreComing: Bool
}

enum CloudSyncTransportError: Error, Equatable {
    /// Another Mac saved first: a record this save would write over changed on the server. Nothing was saved.
    case changedOnServer
    /// The change token is too old: fetch every record again.
    case tokenExpired
    /// The zone was deleted since the last fetch (the person deleted Cra's iCloud data): forget it, and send this Mac's
    /// bundle again.
    case zoneGone
    /// No iCloud account, or CloudKit can't be reached: try again later.
    case notAvailable
    /// CloudKit asked Cra to slow down (requestRateLimited, serviceUnavailable, zoneBusy), for `retryAfter` seconds when
    /// it said: no round until then (CloudSyncPause).
    case rateLimited(retryAfter: TimeInterval?)
    /// quotaExceeded: the person's iCloud storage is full.
    case quotaExceeded
    /// notAuthenticated: CloudKit doesn't take the iCloud account.
    case notAuthenticated
    /// One request would hold more than CloudKit takes (limitExceeded, CloudSync.maxItemsPerSave). Nothing was saved.
    case tooMuchAtOnce

    /// What the line under the switch says of it (CloudSyncFailure.line).
    var failure: CloudSyncFailure {
        switch self {
        case .rateLimited: return .rateLimited
        case .quotaExceeded: return .storageFull
        case .notAuthenticated: return .notSignedIn
        case .tooMuchAtOnce: return .tooMuchAtOnce
        case .changedOnServer, .tokenExpired, .zoneGone, .notAvailable: return .transient
        }
    }
}

protocol CloudSyncTransport: AnyObject {
    /// The changes since `token` (nil: every record in the zone). A zone not made yet has none.
    func fetchChanges(since token: Data?) async throws -> CloudSyncChanges
    /// Saves and deletes, each record over the version its `tags` entry names (none: only when the server has no such
    /// record), at most CloudSync.maxItemsPerSave of them. `atomically`: all or nothing; else each on its own, and a
    /// record refused makes it throw after the others were saved. Returns record name → new tag for every saved record.
    func save(_ records: [CloudSyncPayload], tags: [String: String], delete: [String], atomically: Bool) async throws -> [String: String]
    /// What CloudKit says of the iCloud account (CloudSyncAvailability.choose).
    func account() async -> CloudSyncAvailability.Account
    /// The zone it syncs through: CraSync, or a test copy's (CloudSyncZone, CRA_SYNC_CLOUDKIT_ZONE).
    var zone: CloudSyncZone { get }
    /// Makes the zone's subscription (CloudSyncZone.subscriptionID): a silent push when another Mac saves.
    func subscribe() async throws
    /// Deletes the zone, its records and its subscription. Only for a test zone (CloudSyncMirror.deleteTestZone); a zone
    /// that isn't there counts as deleted.
    func deleteZone() async throws
    /// Posted when the iCloud account changes (CKAccountChanged); nil for a transport whose account doesn't.
    var accountChanged: Notification.Name? { get }
}

/// The zone, in memory: what one CloudKit private database holds for every Mac that syncs with it.
final class InMemoryCloudSyncTransport: CloudSyncTransport {
    /// The server, shared by the transports of every Mac in a test.
    final class Server {
        fileprivate struct Stored { var payload: CloudSyncPayload; var tag: String; var sequence: Int }
        fileprivate var records: [String: Stored] = [:]
        fileprivate var deletions: [String: Int] = [:]
        fileprivate var sequence = 0
        /// A token from before this sequence has expired.
        var expiredBefore = 0
        /// A token from before this sequence names a deleted zone.
        fileprivate var zoneMadeAt = 0
        /// How many records a fetch returns at most before saying more are coming.
        var pageSize = Int.max
        /// What the next fetch or save throws instead, once.
        var nextError: CloudSyncTransportError?
        /// What the next atomic save throws instead, once: a round that fails after its non-atomic chunks went.
        var nextAtomicSaveError: CloudSyncTransportError?
        /// The most saves and deletes one request takes, as CloudKit's limit: more throws tooMuchAtOnce.
        var maxItemsPerSave = CloudSync.maxItemsPerSave
        /// What `account()` says, for every Mac on this server.
        var account: CloudSyncAvailability.Account = .available
        /// How many times a Mac made the subscription.
        private(set) var subscriptions = 0
        fileprivate func countSubscription() { subscriptions += 1 }
        /// The next fetch is served as it would have been before the last save: a Mac that fetched just before another
        /// Mac saved, and saves after it.
        var staleNextFetch = false
        fileprivate var beforeLastSave = 0
        private(set) var saves = 0
        /// Every fetch and save asked of the server, refused or not.
        private(set) var requests = 0
        private let lock = NSLock()

        init() {}

        /// Record name → path, for a test's view of the zone.
        var paths: [String: String] { lock.withLock { records.mapValues(\.payload.record.path) } }

        func data(path: String) -> Data? { lock.withLock { records.values.first { $0.payload.record.path == path }?.payload.data } }

        fileprivate func take<T>(_ body: (Server) throws -> T) throws -> T {
            try lock.withLock {
                requests += 1
                if let error = nextError { nextError = nil; throw error }
                return try body(self)
            }
        }

        fileprivate func countSave() { saves += 1 }

        /// A record whose bytes don't match its hash, as a broken upload or a damaged asset would leave it.
        func corrupt(path: String) {
            lock.withLock {
                guard let name = records.first(where: { $0.value.payload.record.path == path })?.key else { return }
                sequence += 1
                records[name]?.payload.data = Data("damaged".utf8)
                records[name]?.sequence = sequence
            }
        }

        /// What deleting Cra's data in System Settings ▸ iCloud does.
        func deleteZone() {
            lock.withLock {
                records = [:]
                deletions = [:]
                sequence += 1
                zoneMadeAt = sequence
            }
        }
    }

    let server: Server
    let zone: CloudSyncZone

    init(server: Server, zone: CloudSyncZone = .standard) {
        self.server = server
        self.zone = zone
    }

    private static func token(_ n: Int) -> Data { withUnsafeBytes(of: Int64(n).littleEndian) { Data($0) } }

    private static func sequence(_ token: Data?) -> Int {
        guard let token, token.count == 8 else { return 0 }
        return Int(token.withUnsafeBytes { Int64(littleEndian: $0.loadUnaligned(as: Int64.self)) })
    }

    func account() async -> CloudSyncAvailability.Account { server.account }

    func subscribe() async throws { server.countSubscription() }

    func deleteZone() async throws {
        try server.take { _ in }
        server.deleteZone()
    }

    var accountChanged: Notification.Name? { nil }

    func fetchChanges(since token: Data?) async throws -> CloudSyncChanges {
        try server.take { s in
            let after = Self.sequence(token)
            let upTo = s.staleNextFetch ? s.beforeLastSave : s.sequence
            s.staleNextFetch = false
            if token != nil, after < s.zoneMadeAt { throw CloudSyncTransportError.zoneGone }
            if token != nil, after < s.expiredBefore { throw CloudSyncTransportError.tokenExpired }
            let changed = s.records.values.filter { $0.sequence > after && $0.sequence <= upTo }.sorted { $0.sequence < $1.sequence }
            let page = Array(changed.prefix(s.pageSize))
            let more = changed.count > page.count
            let last = more ? page.last!.sequence : max(upTo, after)
            let deleted = s.deletions.filter { $0.value > after && $0.value <= last }.map(\.key).sorted()
            return CloudSyncChanges(changed: page.map(\.payload), deleted: deleted,
                                    tags: Dictionary(uniqueKeysWithValues: page.map { ($0.payload.record.name, $0.tag) }),
                                    token: Self.token(last), moreComing: more)
        }
    }

    func save(_ records: [CloudSyncPayload], tags: [String: String], delete: [String], atomically: Bool) async throws -> [String: String] {
        try server.take { s in
            if atomically, let error = s.nextAtomicSaveError { s.nextAtomicSaveError = nil; throw error }
            guard records.count + delete.count <= s.maxItemsPerSave else { throw CloudSyncTransportError.tooMuchAtOnce }
            let refused = records.filter { s.records[$0.record.name]?.tag != tags[$0.record.name] }
            if atomically, !refused.isEmpty { throw CloudSyncTransportError.changedOnServer }
            s.countSave()
            s.beforeLastSave = s.sequence
            var saved: [String: String] = [:]
            for name in delete where s.records[name] != nil {
                s.sequence += 1
                s.records[name] = nil
                s.deletions[name] = s.sequence
            }
            let refusedNames = Set(refused.map(\.record.name))
            for p in records where !refusedNames.contains(p.record.name) {
                s.sequence += 1
                let tag = UUID().uuidString
                s.records[p.record.name] = Server.Stored(payload: p, tag: tag, sequence: s.sequence)
                s.deletions[p.record.name] = nil
                saved[p.record.name] = tag
            }
            if !refused.isEmpty { throw CloudSyncTransportError.changedOnServer }
            return saved
        }
    }
}
