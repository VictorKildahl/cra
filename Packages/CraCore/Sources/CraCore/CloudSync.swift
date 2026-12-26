import Foundation

// Sync through CloudKit records (#1670, docs/sync-cloudkit.md). Settings ▸ Sync's bundle (SettingsSync: sidebar.json,
// settings.json, keybindings.json, Easels/…, manifest.json written last) is kept in a mirror folder in the data folder,
// and each file of it is one record in a zone of the person's own iCloud private database. The service reads and writes
// the mirror as it reads and writes the iCloud Documents folder today, so its merge (SidebarMerge), conflict copies,
// easels and the iPhone's pins don't change; these rules only move whole bundles between the mirror and the zone.
// Nothing here knows CloudKit: the app's transport turns these records into CKRecords.

/// Which way Settings ▸ Sync's "Sync with iCloud" goes on this Mac, or why it can't turn on.
public enum CloudSyncAvailability: Equatable, Sendable {
    /// Records in the person's iCloud private database: needs the iCloud account, not iCloud Drive.
    case cloudKit
    /// The iCloud Documents container (iCloud.dk.kildahl.cra): needs iCloud Drive.
    case documents
    /// The line under the switch.
    case unavailable(String)

    /// CloudKit's account status, as CKAccountStatus gives it.
    public enum Account: Equatable, Sendable {
        case available, noAccount, restricted, temporarilyUnavailable, couldNotDetermine

        /// How long Cra waits for CloudKit's answer about the account: `accountStatus()` can hang (no network, a stuck
        /// daemon), and the switch would stay as it was with no line. No answer by then counts as `couldNotDetermine`.
        public static let deadline: TimeInterval = 10

        /// Whether to ask again on the next poll by itself: iCloud couldn't say this time. Without an account, or with a
        /// restricted one, CloudKit says when that changes (CKAccountChanged), and nothing asks until then.
        public var asksAgain: Bool { self == .temporarilyUnavailable || self == .couldNotDetermine }
    }

    public var reason: String? {
        if case .unavailable(let line) = self { return line }
        return nil
    }

    /// The line under "Sync with iCloud": what the switch does, or why it can't turn on.
    public var switchDetail: String {
        switch self {
        case .cloudKit:
            return L10n.tr("Your spaces, pinned tabs, favorites, easels, settings and shortcuts stay the same on every Mac signed in to this iCloud account, with iCloud Drive on or off.")
        case .documents:
            return L10n.tr("Your spaces, pinned tabs, favorites, easels, settings and shortcuts stay the same on every Mac signed in to this iCloud account.")
        case .unavailable(let line):
            return line
        }
    }

    /// `cloudKit`: this build syncs through CloudKit (signed with the CloudKit entitlement, and switched on). `account`:
    /// what CloudKit says of the iCloud account; ignored without `cloudKit`. `hasDriveIdentity`: macOS gives Cra an
    /// iCloud Drive identity (`ubiquityIdentityToken`), which a profile that turns iCloud Drive off takes away (#1670).
    /// With CloudKit the Documents container is never used instead, so two Macs never sync through different stores.
    ///
    /// `zone`: what `CRA_SYNC_CLOUDKIT_ZONE` says (CloudSyncZone.Setting). A test zone syncs only through CloudKit, and a
    /// value that isn't a test zone's name syncs nowhere: the switch stays off with a line that says why, rather than reach
    /// the zone or the Documents container a released Cra syncs through.
    public static func choose(cloudKit: Bool, account: Account, hasDriveIdentity: Bool,
                              zone: CloudSyncZone.Setting = .standard) -> CloudSyncAvailability {
        if let line = zone.blocks(cloudKit: cloudKit) { return .unavailable(line) }
        guard cloudKit else {
            return hasDriveIdentity ? .documents : .unavailable(ICloudSyncUnavailable.reason(hasIdentity: false))
        }
        switch account {
        case .available: return .cloudKit
        case .noAccount: return .unavailable(L10n.tr("Sign in to iCloud in System Settings to sync this way."))
        case .restricted: return .unavailable("iCloud is restricted on this Mac, by its administrator or Screen Time.")
        case .temporarilyUnavailable, .couldNotDetermine: return .unavailable("iCloud can't be reached right now. Cra tries again by itself.")
        }
    }
}

/// Settings ▸ Sync ▸ "Sync through CloudKit" (#1670): whether "Sync with iCloud" goes through CloudKit records on this
/// Mac rather than the iCloud Documents container. Per Mac (sync.json's `cloudKit`, SyncState), off by default while
/// CloudKit sync is new: the person whose Mac has iCloud Drive off turns it on. A later release makes CloudKit the only
/// way and drops the switch and the Documents path (docs/sync-cloudkit.md, "Rollout").
public struct CloudKitSwitch: Equatable, Sendable {
    /// The switch, as sync.json keeps it.
    public var setting: Bool
    /// `CRA_SYNC_CLOUDKIT=1`: a test copy syncs through CloudKit whatever the switch says.
    public var forced: Bool
    /// Signed for CloudKit (CloudSync.signedForCloudKit). CKContainer traps in a build that isn't, so there nothing makes
    /// one, whatever the switch or the environment says.
    public var signed: Bool

    public init(setting: Bool, forced: Bool, signed: Bool) {
        self.setting = setting
        self.forced = forced
        self.signed = signed
    }

    /// `environment`: the process's, for `CRA_SYNC_CLOUDKIT`.
    public init(setting: Bool, environment: [String: String], signed: Bool) {
        self.init(setting: setting, forced: environment[Self.environmentKey] == "1", signed: signed)
    }

    /// The environment variable that turns CloudKit on for a test copy, as it did before the switch.
    public static let environmentKey = "CRA_SYNC_CLOUDKIT"

    /// Whether "Sync with iCloud" goes through CloudKit on this Mac: the switch or the environment asks for it, and the
    /// build is signed for it.
    public var usesCloudKit: Bool { signed && (setting || forced) }

    /// Whether the person can flip the switch: only in a build signed for CloudKit, and not while the environment
    /// holds it on.
    public var canChange: Bool { signed && !forced }

    /// The line under the switch's description when it can't be flipped, or nil.
    public var note: String? {
        if !signed { return Self.unsignedLine }
        if forced { return L10n.tr("On for this copy of Cra, which was opened with \(Self.environmentKey)=1.") }
        return nil
    }

    public static let unsignedLine = L10n.tr("This build of Cra isn't signed for CloudKit, so it can't sync this way. The signed release can.")

    /// The line under "Sync with iCloud" when it can't turn on (ICloudSyncUnavailable). With iCloud Drive off (or nobody
    /// signed in: macOS doesn't tell the two apart) and this switch off but there to turn on, it points at the switch,
    /// which syncs with iCloud Drive off.
    public func unavailableLine(hasIdentity: Bool) -> String {
        let line = ICloudSyncUnavailable.reason(hasIdentity: hasIdentity)
        guard !hasIdentity, canChange, !usesCloudKit else { return line }
        return L10n.tr("\(line) Or turn on Sync through CloudKit below, which works with iCloud Drive off.")
    }
}

/// Where "Sync with iCloud" keeps its bundle on this Mac. SettingsSyncService syncs with one folder; with CloudKit that is
/// the mirror (CloudSyncMirror moves it to and from the zone), else the iCloud Documents container.
public struct CloudSyncRoute: Equatable, Sendable {
    public enum Folder: Equatable, Sendable {
        /// `<data folder>/CloudSync/Cra`, kept in step with the zone.
        case mirror
        /// `<iCloud container>/Documents/Cra`, which iCloud Drive moves.
        case documents
    }

    /// Nil: "Sync with iCloud" can't run here (the switch's line says why).
    public var folder: Folder?
    /// Keep the Documents container in step as well: each whole bundle from the mirror is copied there, and a bundle an
    /// older Cra wrote there is taken into the mirror (CloudSync.documentsStep, option A). The iPhone (SyncedSidebar) and
    /// an older Cra on another Mac read only there, so a Mac on CloudKit keeps it while iCloud Drive lets it.
    public var copiesToDocuments: Bool

    public init(folder: Folder?, copiesToDocuments: Bool) {
        self.folder = folder
        self.copiesToDocuments = copiesToDocuments
    }

    /// Where a Mac reads the iPhone's "Pin to Space:" requests (PhonePins): the folder it syncs, and the Documents
    /// container too while it keeps a copy there: an iPhone app from before #2814 writes its file only into the Documents
    /// container. A newer one sends it to the zone as well, and a round puts it in the mirror (CloudSyncMirror.pull).
    /// A request seen in both is carried out once (PhonePins.plan skips a repeated id).
    public var phonePinsFolders: [Folder] {
        guard let folder else { return [] }
        return folder == .mirror && copiesToDocuments ? [.mirror, .documents] : [folder]
    }

    /// `testZone`: the zone is a test zone (CloudSyncZone.isTest). Then the Documents container is never copied to or
    /// taken from, whatever iCloud Drive is: it is the folder a released Cra syncs through, and a test copy's bundle
    /// stays out of it.
    public static func choose(_ availability: CloudSyncAvailability, hasDriveIdentity: Bool, testZone: Bool = false) -> CloudSyncRoute {
        switch availability {
        case .cloudKit: return CloudSyncRoute(folder: .mirror, copiesToDocuments: hasDriveIdentity && !testZone)
        case .documents: return CloudSyncRoute(folder: .documents, copiesToDocuments: false)
        case .unavailable: return CloudSyncRoute(folder: nil, copiesToDocuments: false)
        }
    }
}

/// The zone a copy of Cra syncs through: `CloudSync.zoneName`, or a test zone named by `CRA_SYNC_CLOUDKIT_ZONE`, so two
/// test copies on the person's own Mac and Apple ID sync with each other and never touch the zone a released Cra uses.
/// The subscription is the test zone's own too. Read once, at launch (`from(environment:)`).
public struct CloudSyncZone: Equatable, Sendable {
    /// What `CRA_SYNC_CLOUDKIT_ZONE` says.
    public enum Setting: Equatable, Sendable {
        /// Not set: CraSync.
        case standard
        /// A test zone.
        case test(CloudSyncZone)
        /// Set, but not a name a test zone takes (`CraSync` itself included): this copy doesn't sync at all, rather than
        /// fall back to CraSync, the zone a released Cra on the same Apple ID uses.
        case invalid(String)

        /// The zone to sync through; nil when the setting is invalid.
        public var zone: CloudSyncZone? {
            switch self {
            case .standard: return .standard
            case .test(let zone): return zone
            case .invalid: return nil
            }
        }

        /// `zone=` in `cra://debug?sync=`: the zone's name, or `invalid`.
        public var readout: String { zone?.name ?? "invalid" }

        /// Why "Sync with iCloud" can't turn on, or nil: an invalid setting never syncs, and a test zone only through
        /// CloudKit (`cloudKit`), never the Documents container.
        public func blocks(cloudKit: Bool) -> String? {
            switch self {
            case .standard: return nil
            case .test: return cloudKit ? nil : CloudSyncZone.withoutCloudKit
            case .invalid(let value): return CloudSyncZone.invalidLine(value)
            }
        }
    }

    /// The environment variable that names a test zone.
    public static let environmentKey = "CRA_SYNC_CLOUDKIT_ZONE"
    /// The zone every released Cra syncs through.
    public static let standard = CloudSyncZone(name: CloudSync.zoneName)
    /// The line under the switch when a copy names a test zone but doesn't sync through CloudKit.
    public static let withoutCloudKit = L10n.tr("This copy names a test zone (\(environmentKey)), which syncs only through CloudKit, and CloudKit is off in it.")

    /// The line under the switch, and the launch log's, when `CRA_SYNC_CLOUDKIT_ZONE` is set to something that isn't a test
    /// zone's name.
    public static func invalidLine(_ value: String) -> String {
        L10n.tr("\(environmentKey)=\"\(value)\" isn't a test zone's name (1 to 64 of A-Z, a-z, 0-9, _ and -, not CraSync), so this copy doesn't sync.")
    }

    public let name: String

    private init(name: String) { self.name = name }

    /// A test zone, or nil when `value` doesn't name one: 1 to 64 of A-Z, a-z, 0-9, "_" and "-", not starting with "_"
    /// (CloudKit's own zones do, as `_defaultZone`), and not `CloudSync.zoneName` in any case.
    public static func test(_ value: String?) -> CloudSyncZone? {
        guard let value, (1...64).contains(value.utf8.count), !value.hasPrefix("_"),
              value.utf8.allSatisfy({ isNameByte($0) }),
              value.lowercased() != CloudSync.zoneName.lowercased() else { return nil }
        return CloudSyncZone(name: value)
    }

    /// What a copy launched with `environment` does: CraSync when the variable isn't set, a test zone when it names one,
    /// and `invalid` for anything else, which never falls back to CraSync.
    public static func from(environment: [String: String]) -> Setting {
        guard let value = environment[environmentKey] else { return .standard }
        return test(value).map(Setting.test) ?? .invalid(value)
    }

    /// Whether this is a test zone: never copied to the Documents container (CloudSyncRoute), and the one zone
    /// `cra://debug?sync=deleteTestZone` may delete.
    public var isTest: Bool { name != CloudSync.zoneName }

    /// The zone's subscription: `CloudSync.subscriptionID`, or the test zone's own beside it.
    public var subscriptionID: String { isTest ? "\(CloudSync.subscriptionID)-\(name)" : CloudSync.subscriptionID }

    private static func isNameByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F || b == 0x2D
    }
}

/// One record of the zone: a bundle file or the manifest. The app adds the bytes (a CKAsset) when it saves one.
public struct CloudSyncRecord: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// `CloudSync.fileRecordType`.
        case file
        /// `CloudSync.manifestRecordType`.
        case manifest
    }

    /// The CKRecord.ID's name: `CloudSync.recordName` for a file, `CloudSync.manifestRecordName` for the manifest.
    public var name: String
    public var kind: Kind
    /// The path in the bundle; `manifest.json` for the manifest.
    public var path: String
    /// The hash of the bytes, as the manifest lists it (SHA-256 hex in the app).
    public var hash: String

    public init(name: String, kind: Kind, path: String, hash: String) {
        self.name = name
        self.kind = kind
        self.path = path
        self.hash = hash
    }

    /// Named for its path.
    public init(kind: Kind, path: String, hash: String, hashing: (Data) -> String) {
        self.init(name: kind == .manifest ? CloudSync.manifestRecordName : CloudSync.recordName(path: path, hash: hashing),
                  kind: kind, path: path, hash: hash)
    }
}

/// What one side holds: the manifest's bytes and the hash of every bundle file, by path. The mirror folder on this Mac,
/// or the zone as the last fetch left it.
public struct CloudSyncSide: Equatable, Sendable {
    public var manifest: Data?
    public var files: [String: String]

    public init(manifest: Data? = nil, files: [String: String] = [:]) {
        self.manifest = manifest
        self.files = files
    }
}

/// Moves a whole bundle up: files whose bytes changed, then the manifest, in one atomic save (the zone is a custom zone,
/// so CloudKit saves all of them or none). Paths, not record names.
public struct CloudSyncUploadPlan: Equatable, Sendable {
    public var save: [String]
    public var delete: [String]
    public var manifest: Bool
}

/// One upload in the requests CloudKit takes: no request holds more than `CloudSync.maxItemsPerSave` saves and deletes
/// (CloudKit refuses more with limitExceeded). Record names. In order: `fresh`, then the final atomic save (`save`,
/// `delete`), then `orphans`. A bundle that fits in one request is one atomic save, as it always was.
public struct CloudSyncSaveBatches: Equatable, Sendable {
    /// Records the zone has never held, in chunks sent first, each on its own (not atomic). A record name no manifest in
    /// the zone lists can't change what another Mac reads, so saving these early is harmless if the round fails after:
    /// a download reads only paths a manifest lists.
    public var fresh: [[String]]
    /// The final atomic save: every record saved over another version, the manifest last. All or nothing, so another
    /// Mac never reads a half-changed bundle.
    public var save: [String]
    /// Deleted in the final save: records the zone's manifest lists, so they go with the manifest that drops them.
    public var delete: [String]
    /// Deleted after the final save, in chunks: records no manifest lists (left by a round that failed after `fresh`).
    public var orphans: [[String]]

    public init(fresh: [[String]] = [], save: [String], delete: [String], orphans: [[String]] = []) {
        self.fresh = fresh
        self.save = save
        self.delete = delete
        self.orphans = orphans
    }
}

/// Moves a whole bundle down into the mirror: write and remove the files, then the manifest last, as a Mac writes a
/// bundle (SettingsSync), so the service never reads a manifest whose files aren't there yet.
public struct CloudSyncDownloadPlan: Equatable, Sendable {
    public var write: [String]
    public var remove: [String]
    public var manifest: Bool
}

public enum CloudSync {
    /// The CloudKit container: the same identifier as the iCloud Documents container, so one App ID capability holds both.
    public static let containerID = "iCloud.dk.kildahl.cra"
    /// The custom zone in the private database. Custom, for atomic saves and change tokens. A test copy uses another
    /// (CloudSyncZone).
    public static let zoneName = "CraSync"
    /// The subscription that wakes Cra when another Mac saves (a silent push).
    public static let subscriptionID = "cra-sync-changes"
    public static let fileRecordType = "BundleFile"
    public static let manifestRecordType = "Manifest"
    public static let manifestRecordName = "manifest"
    /// Record fields.
    public static let pathField = "path"
    public static let hashField = "hash"
    public static let payloadField = "payload"
    /// The mirror folder, in the data folder: `CloudSync/Cra` is the bundle folder the service syncs with.
    public static let mirrorFolderName = "CloudSync"
    /// What this Mac knows of the zone (CloudSyncState), beside the mirror.
    public static let stateFileName = "cloud-sync.json"

    /// The record a bundle path is saved as, the same on every Mac: `file-` and the hash of the path (SHA-256 hex). A
    /// record's name is the one part of it CloudKit doesn't encrypt, so it says nothing of the file it holds (an easel
    /// picture's name stays in the encrypted `path` field), and it is always a name CloudKit takes: ASCII, well under
    /// 255 bytes, never starting with "_" or equal to the manifest's.
    public static func recordName(path: String, hash: (Data) -> String) -> String {
        "file-" + hash(Data(path.utf8))
    }

    /// Whether a path is a bundle file that travels as a record: the three files and the easels' (SettingsSync.easelPath).
    /// Not the manifest (a record of its own), conflict copies, iCloud placeholders or anything else in the folder.
    public static func isBundlePath(_ path: String) -> Bool {
        SettingsSync.fileNames.contains(path) || SettingsSync.easelPath(path) != nil
    }

    /// What a manifest lists, without its dates and the rest, which these rules don't read.
    private struct Listing: Decodable {
        var files: [String: String]
        var easels: [String: String]?
        var all: [String: String] { files.merging(easels ?? [:]) { a, _ in a } }
    }

    /// Every path the manifest lists, with its hash, when the side holds all of them with those bytes: a whole bundle.
    /// Nil for a bundle still being written or fetched, a manifest that doesn't decode, or one listing a path that isn't
    /// a bundle file (it's never written to the mirror).
    public static func wholeBundle(_ side: CloudSyncSide) -> [String: String]? {
        guard let data = side.manifest, let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return nil }
        let all = listing.all
        guard !listing.files.isEmpty, all.keys.allSatisfy(isBundlePath), all.allSatisfy({ side.files[$0.key] == $0.value }) else { return nil }
        return all
    }

    /// The records a whole bundle is saved as, the manifest last. Empty for a bundle that isn't whole.
    public static func records(for side: CloudSyncSide, hash: (Data) -> String) -> [CloudSyncRecord] {
        guard let all = wholeBundle(side), let manifest = side.manifest else { return [] }
        return all.keys.sorted().map { CloudSyncRecord(kind: .file, path: $0, hash: all[$0]!, hashing: hash) }
            + [CloudSyncRecord(kind: .manifest, path: SettingsSync.manifestName, hash: hash(manifest), hashing: hash)]
    }

    /// The upload of the mirror's bundle over the zone's, or nil when the mirror holds no whole bundle.
    public static func uploadPlan(local: CloudSyncSide, remote: CloudSyncSide, hash: (Data) -> String) -> CloudSyncUploadPlan? {
        guard let all = wholeBundle(local) else { return nil }
        return CloudSyncUploadPlan(save: all.keys.filter { remote.files[$0] != all[$0] }.sorted(),
                                   delete: remote.files.keys.filter { all[$0] == nil }.sorted(),
                                   manifest: true)
    }

    /// How many records the next round would send: the upload plan's saves and deletes and the manifest, when the mirror
    /// holds a whole bundle the zone hasn't had; else none. `remoteManifest`: the hash of the zone's manifest.
    public static func waitingRecords(local: CloudSyncSide, remote: CloudSyncSide, remoteManifest: String?, synced: String?,
                                      hash: (Data) -> String) -> Int {
        guard nextStep(local: local.manifest.map(hash), remote: remoteManifest, synced: synced) == .upload,
              let plan = uploadPlan(local: local, remote: remote, hash: hash) else { return 0 }
        return plan.save.count + plan.delete.count + 1
    }

    /// The most saves and deletes CloudKit takes in one request.
    public static let maxItemsPerSave = 400

    /// How an upload goes in requests of at most `limit` items. `save`: the record names it saves, the manifest last;
    /// `known`: the record names the zone holds; `delete`: the ones it deletes; `listed`: the ones the zone's manifest
    /// lists. A first upload of a bundle with many easels and pictures can pass the limit: its new records go first, in
    /// chunks. Nil when the final save alone, what overwrites or deletes records another Mac reads plus the manifest,
    /// is over the limit: it can't be split without another Mac reading half of it, so nothing is sent.
    public static func saveBatches(save: [String], known: Set<String>, delete: [String], listed: Set<String>,
                                   limit: Int = maxItemsPerSave) -> CloudSyncSaveBatches? {
        if save.count + delete.count <= limit { return CloudSyncSaveBatches(save: save, delete: delete) }
        let fresh = save.filter { !known.contains($0) && $0 != manifestRecordName }
        let isFresh = Set(fresh)
        let final = save.filter { !isFresh.contains($0) }
        let finalDelete = delete.filter(listed.contains)
        guard final.count + finalDelete.count <= limit else { return nil }
        return CloudSyncSaveBatches(fresh: chunks(fresh, of: limit), save: final, delete: finalDelete,
                                    orphans: chunks(delete.filter { !listed.contains($0) }, of: limit))
    }

    private static func chunks(_ names: [String], of size: Int) -> [[String]] {
        stride(from: 0, to: names.count, by: max(size, 1)).map { Array(names[$0..<min($0 + max(size, 1), names.count)]) }
    }

    /// The download of the zone's bundle into the mirror, or nil when the zone holds no whole bundle (empty, or a fetch
    /// that stopped between pages). Removes only bundle files the new manifest doesn't list: conflict copies stay.
    public static func downloadPlan(remote: CloudSyncSide, local: CloudSyncSide, hash: (Data) -> String) -> CloudSyncDownloadPlan? {
        guard let all = wholeBundle(remote) else { return nil }
        return CloudSyncDownloadPlan(write: all.keys.filter { local.files[$0] != all[$0] }.sorted(),
                                     remove: local.files.keys.filter { all[$0] == nil && isBundlePath($0) }.sorted(),
                                     manifest: true)
    }

    /// The entitlements CloudKit needs: the containers the process may use, and the iCloud services it may use.
    public static let containersEntitlement = "com.apple.developer.icloud-container-identifiers"
    public static let servicesEntitlement = "com.apple.developer.icloud-services"

    /// Whether this process may make a CKContainer for Cra's container: signed with `containers` listing
    /// `containerID` and `services` holding "CloudKit" (or "*", as a profile grants it). CKContainer traps in a process
    /// signed without them, so without both nothing makes one, whatever CRA_SYNC_CLOUDKIT says. Each is the
    /// entitlement's value, a list or one string, as the signature carries it; empty when it isn't there.
    public static func signedForCloudKit(containers: [String], services: [String]) -> Bool {
        containers.contains(containerID) && (services.contains("CloudKit") || services.contains("*"))
    }

    /// The push entitlement a Mac app is signed with (scripts/build.sh claims it when the profile grants it). The iPhone's
    /// is plain "aps-environment"; asking a Mac for that one finds nothing, and pushes never registered (#1670).
    public static let pushEntitlement = "com.apple.developer.aps-environment"

    /// Whether this build is signed for push: `isSigned` says whether the process carries an entitlement.
    public static func signedForPush(_ isSigned: (String) -> Bool) -> Bool {
        isSigned(pushEntitlement)
    }

    /// Whether Cra registers for remote notifications: a silent push from the zone's subscription runs a round as soon as
    /// another Mac saves. Only with CloudKit, and only in a build signed with `pushEntitlement` (registering without it
    /// fails); otherwise the service's 30-second poll runs the rounds.
    public static func registersForPush(_ availability: CloudSyncAvailability, hasPushEntitlement: Bool) -> Bool {
        availability == .cloudKit && hasPushEntitlement
    }

    public enum Step: Equatable, Sendable { case download, upload, idle }

    /// What a sync round does, from the hashes of three manifests: the mirror's (`local`), the zone's (`remote`) and the
    /// one this Mac last uploaded or downloaded (`synced`). A zone that changed is always downloaded first, even when the
    /// mirror changed too: the service merges the other Mac's bundle with its own (SidebarMerge, as with the Documents
    /// container) and writes a new one, and only that goes up. So no Mac writes over a bundle it hasn't seen, and a
    /// bundle just downloaded isn't sent back.
    public static func nextStep(local: String?, remote: String?, synced: String?) -> Step {
        if let remote, remote != synced, remote != local { return .download }
        if let local, local != remote { return .upload }
        return .idle
    }

    /// What a round does with the iCloud Documents container while this Mac keeps a copy there (CloudSyncRoute
    /// `copiesToDocuments`). Option A (Victor, 15 Dec 2026): an older Cra on another Mac syncs only through that container,
    /// so a Mac on CloudKit reads it as well as writing it, until older Cras are gone.
    public enum DocumentsStep: Equatable, Sendable {
        /// Bring the container's bundle into the mirror: the service merges it as it merges a zone download, and what it
        /// writes goes up to the zone and back into the container.
        case take
        /// Copy the mirror's whole bundle into the container, for the iPhone and older Cra.
        case copy
        /// Leave the container alone this round: a bundle there isn't whole yet, the zone is about to bring it, or the
        /// service hasn't looked at the mirror's new download.
        case wait
        case idle
    }

    /// The Documents step, from manifest hashes: the mirror's (`mirror`), the container's (`documents`, whole or not),
    /// the container bundle this Mac last copied or took (`documentsSynced`), the zone's (`zone`) and the one this Mac
    /// last moved through the zone (`synced`). `mirrorUnlooked`: this round downloaded into the mirror, and the service
    /// looks at that before anything replaces it.
    /// A bundle there that isn't this Mac's last copy, nor the mirror's, was written by someone else. When the zone holds
    /// it, another Mac on CloudKit copied it, and it comes through the zone. Otherwise an older Cra wrote it: it's taken,
    /// once whole. Only a container whose bundle this Mac has seen is written over, so nothing there is lost unseen.
    ///
    /// `documentsOwn`: this Mac wrote the container's bundle (its manifest's `deviceID`, `writtenBy`): before it synced
    /// through CloudKit, on the Documents container itself (#1670: Sync through CloudKit turned on while Sync with iCloud
    /// ran there). Not an older Cra's to take: taken, the service found its own old bundle in the mirror, wrote nothing
    /// over it, and the next round sent it up over the newer one. It's seen, and written over once the mirror is looked at.
    /// `documentsWhole` reads the whole container, so it's asked only when the step depends on it.
    public static func documentsStep(mirror: String?, documents: String?, documentsWhole: @autoclosure () -> Bool, documentsSynced: String?,
                                     zone: String?, synced: String?, mirrorUnlooked: Bool, documentsOwn: Bool = false) -> DocumentsStep {
        if let documents, documents != documentsSynced, documents != mirror {
            if documentsOwn { return mirror != nil && !mirrorUnlooked ? .copy : .wait }
            if documents == zone { return zone == synced && mirror != nil ? .copy : .wait }
            return !mirrorUnlooked && documentsWhole() ? .take : .wait
        }
        if let mirror, mirror != documents { return .copy }
        return .idle
    }

    /// The container bundle this Mac has seen after `step`: what it took or copied, or the mirror's when the two are in step.
    public static func documentsSynced(after step: DocumentsStep, mirror: String?, documents: String?, previous: String?) -> String? {
        switch step {
        case .take: return documents
        case .copy: return mirror
        case .idle: return documents != nil && documents == mirror ? documents : previous
        case .wait: return previous
        }
    }

    /// The Mac that wrote a manifest (SyncManifest.deviceID), or nil for one that doesn't decode.
    public static func writtenBy(_ manifest: Data) -> String? {
        struct Writer: Decodable { var deviceID: String }
        return (try? JSONDecoder().decode(Writer.self, from: manifest))?.deviceID
    }

    /// Every path a manifest lists, sorted: the files a container bundle still being downloaded asks iCloud for.
    public static func listedPaths(_ manifest: Data) -> [String] { listedFiles(manifest).keys.sorted() }

    /// Every path a manifest lists, with its hash; empty for one that doesn't decode.
    public static func listedFiles(_ manifest: Data) -> [String: String] {
        (try? JSONDecoder().decode(Listing.self, from: manifest))?.all ?? [:]
    }
}

/// Why a CloudKit round stopped, as far as the person can do something about it or should know: Settings ▸ Sync's red
/// line under the switch (SettingsSyncService.error) says it in plain words until a round goes through.
public enum CloudSyncFailure: Equatable, Sendable {
    /// quotaExceeded: the person's iCloud storage is full. Fetching still works; nothing more can be saved.
    case storageFull
    /// notAuthenticated: CloudKit doesn't take the account, though macOS still shows one signed in.
    case notSignedIn
    /// requestRateLimited, serviceUnavailable, zoneBusy: rounds wait (CloudSyncPause).
    case rateLimited
    /// The final save of an upload holds more than CloudKit takes in one request (CloudSync.saveBatches), or CloudKit
    /// said limitExceeded: nothing was sent.
    case tooMuchAtOnce
    /// The network, a blip, anything a later round gets past by itself: no line.
    case transient
    /// Reading or writing the mirror on this Mac failed (the log has the file): no line, the next round tries again.
    case onThisMac

    /// The line under the switch, or nil for a failure that passes by itself.
    public var line: String? {
        switch self {
        case .storageFull:
            return L10n.tr("Your iCloud storage is full, so Sync with iCloud can't save. Free up space or get more in System Settings ▸ Apple Account ▸ iCloud.")
        case .notSignedIn:
            return L10n.tr("iCloud didn't let Cra in, so Sync with iCloud can't save. Check that you're signed in to iCloud in System Settings.")
        case .rateLimited:
            return L10n.tr("iCloud asked Cra to wait a little, so Sync with iCloud tries again in a few minutes by itself.")
        case .tooMuchAtOnce:
            return L10n.tr("So much changed at once that iCloud can't take it in one go, so Sync with iCloud can't send it.")
        case .transient, .onThisMac:
            return nil
        }
    }

    /// What Settings ▸ Sync ▸ Details… says of it: the line, or a plain sentence for one that has none.
    public var detail: String {
        switch self {
        case .transient: return L10n.tr("iCloud couldn't be reached. The next round tries again.")
        case .onThisMac: return L10n.tr("Cra couldn't read or write its copy of the bundle on this Mac. The next round tries again.")
        default: return line ?? ""
        }
    }
}

/// Settings ▸ Sync ▸ Details…, with CloudKit: what the rounds did, for the person and for a report they send. The same
/// fields are in `cra://debug?sync=` (`readout`). Nothing in it is a file's contents or a path on this Mac.
public struct CloudSyncDetails: Equatable, Sendable {
    /// What the last round did.
    public enum Round: String, Equatable, Sendable {
        case downloaded, uploaded, idle, waiting, failed, rateLimited
    }

    /// When the last round started.
    public var lastAttempt: Date?
    /// When a round last went through (whatever it did).
    public var lastSuccess: Date?
    public var lastRound: Round?
    /// Records the last round saved or deleted in iCloud, and fetched from it.
    public var sent = 0
    public var received = 0
    /// Records the next round would send (CloudSync.waitingRecords).
    public var waiting = 0
    /// Why the last round failed; nil once one goes through.
    public var lastFailure: CloudSyncFailure?
    /// What CloudKit last said of the iCloud account.
    public var account: CloudSyncAvailability.Account?
    /// Registered for CloudKit's pushes; without, the 30-second poll runs the rounds.
    public var push = false

    public init() {}

    public struct Row: Equatable, Sendable {
        public var label: String
        public var value: String
    }

    /// The sheet's rows, dates written by `date`.
    public func rows(date: (Date) -> String) -> [Row] {
        [Row(label: L10n.tr("Last attempt"), value: lastAttempt.map(date) ?? L10n.tr("Never")),
         Row(label: L10n.tr("Last success"), value: lastSuccess.map(date) ?? L10n.tr("Never")),
         Row(label: L10n.tr("Last round"), value: lastRound.map(Self.describe) ?? L10n.tr("None yet")),
         Row(label: L10n.tr("Sent in the last round"), value: Self.records(sent)),
         Row(label: L10n.tr("Received in the last round"), value: Self.records(received)),
         Row(label: L10n.tr("Waiting to send"), value: Self.records(waiting)),
         Row(label: L10n.tr("Last error"), value: lastFailure?.detail ?? L10n.tr("None")),
         Row(label: L10n.tr("iCloud account"), value: account.map(Self.describe) ?? L10n.tr("Not checked yet")),
         Row(label: L10n.tr("Push"), value: push ? L10n.tr("On: changes from other Macs arrive right away") : L10n.tr("Off: Cra checks every 30 seconds"))]
    }

    /// Copy Report: the rows as plain text, one per line.
    public func report(date: (Date) -> String) -> String {
        (["Cra: Sync with iCloud (CloudKit)"] + rows(date: date).map { "\($0.label): \($0.value)" }).joined(separator: "\n") + "\n"
    }

    /// The same fields for `cra://debug?sync=`: one word each, dates as seconds since 1970.
    public var readout: String {
        func time(_ d: Date?) -> String { d.map { String(Int($0.timeIntervalSince1970)) } ?? "-" }
        return "lastAttempt=\(time(lastAttempt)) lastSuccess=\(time(lastSuccess)) lastRound=\(lastRound?.rawValue ?? "-") "
            + "sent=\(sent) received=\(received) waiting=\(waiting) lastError=\(lastFailure.map { "\($0)" } ?? "-") "
            + "account=\(account.map { "\($0)" } ?? "-") push=\(push)"
    }

    private static func records(_ n: Int) -> String { L10n.plural("%lld records", one: "%lld record", n) }

    private static func describe(_ round: Round) -> String {
        switch round {
        case .downloaded: return L10n.tr("Got another Mac's changes from iCloud")
        case .uploaded: return L10n.tr("Sent this Mac's changes to iCloud")
        case .idle: return L10n.tr("Nothing to send or get")
        case .waiting: return L10n.tr("Waited for a bundle still being written or fetched")
        case .failed: return L10n.tr("Failed")
        case .rateLimited: return L10n.tr("iCloud asked Cra to wait")
        }
    }

    private static func describe(_ account: CloudSyncAvailability.Account) -> String {
        switch account {
        case .available: return L10n.tr("Signed in")
        case .noAccount: return L10n.tr("Not signed in")
        case .restricted: return L10n.tr("Restricted")
        case .temporarilyUnavailable: return L10n.tr("Temporarily unavailable")
        case .couldNotDetermine: return L10n.tr("iCloud couldn't say")
        }
    }
}

/// Where this Mac's bundle stands against iCloud, with CloudKit. Settings ▸ Sync says "Synced <time>" only for a round
/// that left nothing to send and nothing to get: with CloudKit the service's folder is the mirror on this Mac, and a
/// bundle written there hasn't reached iCloud yet.
public enum CloudSyncProgress: Equatable, Sendable {
    /// Every change here is in iCloud, and iCloud holds nothing newer.
    case upToDate
    /// The mirror holds a bundle the zone hasn't had (a round uploads it).
    case sending
    /// The zone holds a bundle this Mac hasn't taken (a round downloads it).
    case receiving
    /// No bundle on either side yet.
    case empty

    /// From manifest hashes: the mirror's, the zone's and the one this Mac last moved (CloudSyncState.synced), as
    /// CloudSync.nextStep reads them.
    public static func of(mirror: String?, zone: String?, synced: String?) -> CloudSyncProgress {
        switch CloudSync.nextStep(local: mirror, remote: zone, synced: synced) {
        case .download: return .receiving
        case .upload: return .sending
        case .idle: return mirror == nil && zone == nil ? .empty : .upToDate
        }
    }

    /// The status line in its place, or nil where the line says when it last synced.
    public var line: String? {
        switch self {
        case .sending: return L10n.tr("Sending to iCloud…")
        case .receiving: return L10n.tr("Getting changes from iCloud…")
        case .upToDate, .empty: return nil
        }
    }
}

/// How long CloudKit rounds wait after CloudKit asked Cra to slow down (requestRateLimited, serviceUnavailable, zoneBusy).
/// Until then no round runs, whether the poll, a push or a write asks for one: each would be refused again and keep the
/// limit going. CloudKit says how long (`retryAfterSeconds`); when it doesn't, the wait doubles with each limit in a row.
public struct CloudSyncPause: Equatable, Sendable {
    /// No round before this. Nil: rounds run.
    public private(set) var until: Date?
    /// Limits in a row without a round that went through.
    public private(set) var strikes = 0

    /// The first wait when CloudKit gives none: one poll.
    public static let firstWait: TimeInterval = 30
    /// The longest wait, whatever CloudKit says: a retry-after of hours (or a wrong one) doesn't stop sync for longer.
    public static let longestWait: TimeInterval = 60 * 60

    public init() {}

    /// CloudKit refused a request and asked for `retryAfter` seconds (nil: it didn't say). Returns how long rounds wait.
    @discardableResult
    public mutating func limited(retryAfter: TimeInterval?, at now: Date) -> TimeInterval {
        strikes += 1
        let wait: TimeInterval
        if let retryAfter, retryAfter.isFinite {
            wait = min(max(retryAfter, 1), Self.longestWait)
        } else {
            wait = min(Self.firstWait * pow(2, Double(min(strikes - 1, 16))), Self.longestWait)
        }
        until = now.addingTimeInterval(wait)
        return wait
    }

    /// Whether a round may run at `now`.
    public func allows(_ now: Date) -> Bool { until.map { now.isAtOrAfter($0) } ?? true }

    /// A round went through: the next limit starts from the first wait again.
    public mutating func reset() {
        until = nil
        strikes = 0
    }
}

/// What this Mac knows of the zone, kept in `CloudSync.stateFileName` beside the mirror: the change token of the last
/// fetch, every record it has seen with its tag, and the manifest it last uploaded or downloaded.
public struct CloudSyncState: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var path: String
        public var hash: String
        /// What the transport needs to save over this record and only this version of it (CloudKit: the record's
        /// archived system fields, which carry its change tag). Nil for a record this Mac hasn't fetched or saved.
        public var tag: String?

        public init(path: String, hash: String, tag: String?) {
            self.path = path
            self.hash = hash
            self.tag = tag
        }
    }

    /// CKServerChangeToken, archived.
    public var changeToken: Data?
    /// Record name → path, hash and tag, files and the manifest.
    public var records: [String: Entry]
    /// The hash of the manifest last uploaded or downloaded.
    public var synced: String?
    /// The zone's subscription (CloudSync.subscriptionID) is made: once, and again after the zone was deleted.
    public var subscribed = false
    /// The hash of the Documents container's manifest this Mac last copied there or took from there (CloudSync.documentsStep).
    public var documentsSynced: String?
    /// When a round last left this Mac and iCloud in step (CloudSyncProgress.upToDate): Settings ▸ Sync's "Synced".
    public var upToDateAt: Date?
    /// The Archive's record (ArchiveSync, #2166), kept apart from `records`: it is no bundle file, so an upload's plan
    /// never deletes it and a download never writes it into the mirror.
    public var archive: Entry?

    public init() { records = [:] }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        changeToken = try c.decodeIfPresent(Data.self, forKey: .changeToken)
        records = try c.decodeIfPresent([String: Entry].self, forKey: .records) ?? [:]
        synced = try c.decodeIfPresent(String.self, forKey: .synced)
        subscribed = try c.decodeIfPresent(Bool.self, forKey: .subscribed) ?? false
        documentsSynced = try c.decodeIfPresent(String.self, forKey: .documentsSynced)
        upToDateAt = try c.decodeIfPresent(Date.self, forKey: .upToDateAt)
        archive = try c.decodeIfPresent(Entry.self, forKey: .archive)
    }

    /// The zone's bundle files, by path.
    public var remoteFiles: [String: String] {
        Dictionary(records.filter { $0.key != CloudSync.manifestRecordName }.values.map { ($0.path, $0.hash) }) { a, _ in a }
    }

    /// The hash of the zone's manifest.
    public var remoteManifest: String? { records[CloudSync.manifestRecordName]?.hash }

    /// The manifest record's tag: an upload saves over that version of it, or fails and downloads first.
    public var manifestTag: String? { records[CloudSync.manifestRecordName]?.tag }

    public func tag(for name: String) -> String? { records[name]?.tag }

    /// One page of fetched changes, or what an upload saved and deleted (`token` nil: the next fetch starts where the
    /// last one did, and finds the same records). `tags`: record name → its new tag.
    public mutating func apply(changed: [CloudSyncRecord], tags: [String: String] = [:], deleted: [String], token: Data?) {
        for name in deleted { records[name] = nil }
        for record in changed { records[record.name] = Entry(path: record.path, hash: record.hash, tag: tags[record.name]) }
        if let token { changeToken = token }
    }

    /// Settings ▸ Sync ▸ Details… ▸ Fetch Everything Again: the next fetch reads every record in the zone again, for a
    /// download that never became whole. What this Mac last moved (`synced`), the subscription and the Documents copy
    /// stay: nothing is sent again that the zone already has.
    public mutating func refetch() {
        changeToken = nil
        records = [:]
        archive = nil
    }

    /// The test zone was deleted on purpose (`cra://debug?sync=deleteTestZone`): nothing of it is kept, not even what this
    /// Mac last moved, so turning sync on again starts as on a new Mac.
    public mutating func forgetDeletedTestZone() {
        self = CloudSyncState()
    }

    /// Forget the zone: its change token expired, or the zone was deleted. The next fetch reads every record again.
    public mutating func forgetZone() {
        changeToken = nil
        records = [:]
        archive = nil
        subscribed = false
    }
}
