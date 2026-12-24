import Foundation

/// The folder a file provider syncs (iCloud Drive, Dropbox, OneDrive or a similar service) holds a `Cra` folder
/// with a copy of the sidebar, the settings and the shortcut overrides, plus this manifest.
/// Each Mac writes the three files, then the manifest last, so a reader that sees a manifest
/// whose hashes match the files has a whole bundle. Nothing leaves the Mac but through the
/// folder the user chose, and the Chromium profile (logins, cookies, history) never does.
/// Easels go under `easels`, not `files`, which an older Cra reads alone and so still finds whole
/// rather than waiting and writing over; a manifest without the key comes from an older Cra.
public struct SyncManifest: Codable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    /// The Mac that wrote the bundle, by its computer name: what the question on another Mac shows.
    public var device: String
    /// The Mac that wrote the bundle, so it never applies its own write. Not the computer name:
    /// Migration Assistant gives the new Mac the old one's, and those two are the Macs that sync.
    public var deviceID: String
    public var writtenAt: Date
    /// File name → hash of its bytes, for every file in the bundle.
    public var files: [String: String]
    /// This bundle, and the bundles the writing Mac had written or applied when it wrote it, newest
    /// first (its SyncHistory): the first is the one it was written from. A Mac that has one of
    /// them merges this bundle with what changed there since the newest it has (SidebarMerge). The
    /// whole list, not only the first: a Mac that writes twice before the other looks (iCloud
    /// delivers the later bundle only) would otherwise name a parent the other Mac never saw.
    /// Missing in a bundle from an older Cra, which is applied whole.
    public var id: UUID?
    public var parentIDs: [UUID]?
    /// Tabs the writing Mac's archive pass took lately, by id string → when (SyncAutoArchive): the other Mac keeps one it
    /// had looked at meanwhile. Missing in a bundle from an older Cra.
    public var autoArchived: [String: Date]?
    /// Bundle path → hash of its bytes, for every easel file and picture in the bundle (`SettingsSync.easelPath`).
    /// Missing in a bundle from an older Cra: its easels are unknown, and none is deleted for it.
    public var easels: [String: String]?
    /// The `parentIDs` whose easels the writing Mac had (SyncHistory.easelIDs): only those are a base for its
    /// easels. A bundle an older Cra applied or wrote vouches for none. Missing: no easel base, nothing deleted.
    public var easelParentIDs: [UUID]?
    /// The iPhone's pin requests the writing Mac handled, and those the manifests it read listed (PhonePins), by id
    /// string → when: a phone drops a request listed here, and another Mac doesn't carry it out again. Missing in a
    /// bundle from an older Cra.
    public var phonePins: [String: Date]?

    public init(version: Int = SyncManifest.currentVersion, device: String, deviceID: String, writtenAt: Date, files: [String: String],
                id: UUID? = nil, parentIDs: [UUID]? = nil, autoArchived: [UUID: Date]? = nil, easels: [String: String]? = nil,
                easelParentIDs: [UUID]? = nil, phonePins: [UUID: Date]? = nil) {
        self.version = version
        self.device = device
        self.deviceID = deviceID
        self.writtenAt = writtenAt
        self.files = files
        self.id = id
        self.parentIDs = parentIDs
        self.autoArchived = autoArchived.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.uuidString, $0.value) }) }
        self.easels = easels
        self.easelParentIDs = easelParentIDs
        self.phonePins = phonePins.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.uuidString, $0.value) }) }
    }

    /// `autoArchived` by id.
    public var autoArchivedTabs: [UUID: Date] {
        var out: [UUID: Date] = [:]
        for (k, v) in autoArchived ?? [:] { if let id = UUID(uuidString: k) { out[id] = v } }
        return out
    }
}

/// What the sync folder holds and when a bundle found there is applied.
public enum SettingsSync {
    /// The subfolder Cra makes inside the folder the user picks, so a folder with other files
    /// in it is never written over.
    public static let folderName = "Cra"
    public static let manifestName = "manifest.json"
    public static let sidebarName = "sidebar.json"
    public static let settingsName = "settings.json"
    public static let keybindingsName = "keybindings.json"
    /// Every file in a bundle besides the manifest.
    public static let fileNames = [sidebarName, settingsName, keybindingsName]

    /// iCloud keeps a file it has not downloaded as `.<name>.icloud`. A bundle whose file is
    /// only a placeholder is not applied; Cra asks iCloud to download it and looks again.
    public static func placeholderName(for name: String) -> String { ".\(name).icloud" }

    /// Whether `name`, at the bundle's root, is a copy a file provider made of one of the bundle's four files when two writes
    /// to it crossed (#1562): OneDrive's `sidebar-<computer>[-n].json`, Dropbox's `sidebar (<computer>'s conflicted copy
    /// <date>).json`, iCloud Drive's, Finder's or Google Drive's `sidebar 2.json` or `sidebar (1).json`, Syncthing's
    /// `sidebar.sync-conflict-<…>.json`. Cra never reads one, and a write removes them.
    public static func isConflictCopy(_ name: String) -> Bool {
        guard name.hasSuffix(".json"), !name.contains("/") else { return false }
        let core = name.dropLast(5)
        for file in [manifestName] + fileNames {
            let stem = file.dropLast(5)
            guard core.hasPrefix(stem) else { continue }
            let rest = core.dropFirst(stem.count)
            // Something after the mark: `sidebar-.json` or `sidebars.json` is no copy.
            for mark in ["-", ".sync-conflict-"] where rest.hasPrefix(mark) && rest.count > mark.count { return true }
            // After a space only what providers write: ` 2`, ` (1)`, ` (… conflicted copy …)`. `settings backup.json`, a
            // file of the user's in a folder they named Cra, stays.
            if rest.hasPrefix(" ") {
                let tail = rest.dropFirst()
                if !tail.isEmpty, tail.allSatisfy(\.isNumber) { return true }
                if tail.hasPrefix("("), tail.hasSuffix(")") {
                    let inner = tail.dropFirst().dropLast()
                    if !inner.isEmpty, inner.allSatisfy(\.isNumber) || inner.contains("conflicted copy") { return true }
                }
            }
        }
        return false
    }

    /// The folder of easels, in the bundle as in the data folder: `<id>.json`, and its pictures in `<id>/`.
    public static let easelsName = "Easels"

    /// What a write does with an easel file on this Mac: `readable`, this Mac read and decoded it now; `lastCopy`, a copy
    /// it listed or sent before is at hand; `remembered`, a bundle in its history held that easel (SyncHistory.remembers).
    public static func easelChoice(readable: Bool, lastCopy: Bool, remembered: Bool) -> SyncEaselChoice {
        if readable { return .send }
        if lastCopy { return .carry }
        return remembered ? .hold : .leaveOut
    }

    /// What a write does when this Mac's `Easels` folder can't be listed: `missing`, no easel was made yet and the folder
    /// lists as none. Else no bundle goes up: one without easels would delete every easel on the other Mac.
    public static func unlistedEaselsChoice(missing: Bool) -> SyncEaselChoice { missing ? .leaveOut : .hold }

    /// The easel a path in `SyncManifest.easels` names, and its picture when it names one:
    /// `Easels/<id>.json` or `Easels/<id>/<plain name>`. Nil for any other path, which is never read or written.
    public static func easelPath(_ path: String) -> (id: UUID, picture: String?)? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == easelsName else { return nil }
        switch parts.count {
        case 2:
            guard let id = UUID(uuidString: String(parts[1].dropLast(5))), parts[1] == id.uuidString + ".json" else { return nil }
            return (id, nil)
        case 3:
            guard let id = UUID(uuidString: parts[1]), parts[1] == id.uuidString, Easel.isPlainFileName(parts[2]) else { return nil }
            return (id, parts[2])
        default:
            return nil
        }
    }

    /// Whether `a` sorts before `b` as their `uuidString`s do, from their 16 bytes (#615).
    public static func precedes(_ a: UUID, _ b: UUID) -> Bool {
        withUnsafeBytes(of: a.uuid) { x in
            withUnsafeBytes(of: b.uuid) { y in
                for i in 0..<16 where x[i] != y[i] { return x[i] < y[i] }
                return false
            }
        }
    }

    /// Whether a manifest read from the folder is applied: written by another Mac, by a Cra
    /// that writes a format this one reads, and later than the one applied last.
    public static func shouldApply(remote: SyncManifest, lastApplied: SyncManifest?, deviceID: String) -> Bool {
        if remote.deviceID == deviceID { return false }
        if remote.version > SyncManifest.currentVersion { return false }
        if let last = lastApplied, remote.writtenAt.isAtOrBefore(last.writtenAt) { return false }
        return true
    }

    /// What a Mac's `SyncManifest.deviceID` hashes: its hardware UUID and the macOS user Cra runs as. Two users of one
    /// Mac each have their own data folder and write their own bundle, so they sync as two Macs; with the hardware alone
    /// each took the other's bundle for its own write, never applied it and wrote over it, and a provider like OneDrive
    /// kept both as "settings 2.json" and "sidebar 2.json".
    public static func deviceSeed(hardwareUUID: String, user: UInt32) -> String { "cra-sync:\(hardwareUUID):user-\(user)" }

    /// What a Cra before `deviceSeed` hashed, the hardware alone: what its bundles in the folder name.
    public static func legacyDeviceSeed(hardwareUUID: String) -> String { "cra-sync:\(hardwareUUID)" }

    /// Whether a manifest in the folder is this Mac's own write, which is never applied here: under its ID, or under the
    /// ID an older Cra gave it (`legacyDeviceSeed`) when it is the very bundle this Mac wrote last. Any other bundle under
    /// that ID is another macOS user's on this Mac, and is applied like another Mac's.
    public static func isOwn(_ manifest: SyncManifest, deviceID: String, legacyDeviceID: String?, lastWritten: SyncManifest?) -> Bool {
        if manifest.deviceID == deviceID { return true }
        guard let legacyDeviceID, manifest.deviceID == legacyDeviceID, let last = lastWritten else { return false }
        return last.deviceID == legacyDeviceID && last.id == manifest.id && last.writtenAt == manifest.writtenAt
    }

    /// Whether the files on disk are the ones the manifest names: a provider delivers a bundle
    /// file by file, and the manifest may land before a file it names has finished downloading.
    public static func isComplete(_ manifest: SyncManifest, hashes: [String: String]) -> Bool {
        !manifest.files.isEmpty && manifest.files.allSatisfy { hashes[$0.key] == $0.value }
            && (manifest.easels ?? [:]).allSatisfy { easelPath($0.key) != nil && hashes[$0.key] == $0.value }
    }

    /// The version in a manifest this Cra can't otherwise read: a newer Cra may have changed the rest.
    public static func manifestVersion(in data: Data) -> Int? {
        struct Versioned: Decodable { var version: Int }
        return (try? JSONDecoder().decode(Versioned.self, from: data))?.version
    }

    /// What a look at the folder found (#378). Only a file still on its way is waited for without
    /// end. Every file there but not the ones the manifest names is a mix of two writes (two Macs
    /// at once, or a provider that kept one Mac's file and the other's manifest), and it stays that
    /// way until a Mac writes a whole bundle again. `readable` is whether the manifest's files
    /// decode; it only counts when they are the manifest's.
    public static func folderState(manifest: SyncManifestState, files: [String: SyncFileState], readable: Bool) -> SyncFolderState {
        if case .downloading = manifest { return .arriving }
        if files.values.contains(.downloading) { return .arriving }
        let m: SyncManifest
        switch manifest {
        case .missing, .downloading: return .empty
        case .unreadable(let version):
            return (version ?? 0) > SyncManifest.currentVersion ? .newer : .mixed
        case .read(let read): m = read
        }
        // A newer Cra's bundle is never written over, whole or not: that Cra puts it right.
        if m.version > SyncManifest.currentVersion { return .newer }
        if lacksFile(m, files) { return .arriving }
        let hashes = files.compactMapValues { if case .present(let h) = $0 { h } else { nil } }
        guard isComplete(m, hashes: hashes) else { return .mixed }
        // The very files the manifest names, which this Cra can't decode: a format from a newer Cra.
        return readable ? .whole : .newer
    }

    /// Whether a folder that `folderState` finds `.arriving` lacks a file the manifest names with
    /// nothing on its way: no iCloud placeholder, no download (#378). The file was deleted, or a
    /// provider left it out, or one that only lists a file once it has downloaded is still
    /// delivering it. Waited for like a mix, but longer (SyncMixWait), and then written over.
    public static func isLacking(manifest: SyncManifestState, files: [String: SyncFileState]) -> Bool {
        guard case .read(let m) = manifest, m.version <= SyncManifest.currentVersion,
              !files.values.contains(.downloading) else { return false }
        return lacksFile(m, files)
    }

    /// Whether a file the manifest names isn't there. A path in `easels` that names no easel counts as not there.
    private static func lacksFile(_ m: SyncManifest, _ files: [String: SyncFileState]) -> Bool {
        let gone = { (name: String) in files[name] == nil || files[name] == .missing }
        return m.files.keys.contains(where: gone) || (m.easels ?? [:]).keys.contains { easelPath($0) == nil || gone($0) }
    }
}

/// A bundle file as a look finds it.
public enum SyncFileState: Equatable {
    case missing
    /// An iCloud placeholder, or a file iCloud or a File Provider has not downloaded yet.
    case downloading
    case present(hash: String)
}

/// The manifest as a look finds it.
public enum SyncManifestState: Equatable {
    case missing
    case downloading
    /// There, but not a manifest this Cra reads; `version` if that much decodes.
    case unreadable(version: Int?)
    case read(SyncManifest)
}

/// What the sync folder holds, which decides what a look does.
public enum SyncFolderState: Equatable {
    /// No manifest: this Mac's bundle goes there.
    case empty
    /// A file is still on its way: nothing is applied or written until it is there.
    case arriving
    /// The manifest's files, readable: a bundle to apply.
    case whole
    /// Every file there, but not the ones the manifest names: files from different writes. Waited
    /// for a little (SyncMixWait), in case a provider is still delivering, then written over.
    case mixed
    /// Written by a newer Cra: neither applied nor written over.
    case newer
}

/// How long the folder has held the same mix (#378). A provider still delivering a bundle
/// changes a file on the way, and every change starts the wait again; a mix that stays put for
/// two looks of the 30-second poll is no download, and waiting longer changes nothing. Then this
/// Mac writes its own sidebar, settings and shortcuts as a whole bundle, which the other Mac
/// applies. The Mac whose manifest is in the folder wrote last, so it writes first; another Mac
/// waits twice as long, so that the writer's bundle lands first and is applied there instead.
///
/// A file the manifest names that isn't there at all (`SettingsSync.isLacking`) is waited for the
/// same way, but another Mac gives it ten minutes: a provider may only list a file once it has
/// downloaded. A Mac that has not synced in this folder yet never writes over another Mac's
/// bundle: it hasn't been asked which sidebar to keep, and its bundle would replace the other
/// Mac's. It waits for the writer, then asks.
public struct SyncMixWait: Equatable {
    public static let writerDelay: TimeInterval = 60
    public static let otherDelay: TimeInterval = 120
    public static let otherLackingDelay: TimeInterval = 600

    /// The files' hashes when the mix was first seen, and when that was.
    public private(set) var seen: [String: String]?
    public private(set) var since: Date?

    public init() {}

    /// A look found a mix of these files (name → hash, the manifest's own included), or a file
    /// lacking (`lacking`): whether this Mac writes its bundle now. `synced` is whether this Mac has
    /// written or applied a bundle since sync was turned on.
    public mutating func shouldRewrite(_ files: [String: String], at now: Date, wroteManifest: Bool,
                                       lacking: Bool = false, synced: Bool = true) -> Bool {
        if files != seen || since.map({ now < $0 }) ?? true {
            seen = files
            since = now
        }
        guard wroteManifest || synced else { return false }
        let delay = wroteManifest ? Self.writerDelay : lacking ? Self.otherLackingDelay : Self.otherDelay
        return now.timeIntervalSince(since!) >= delay
    }

    /// The folder holds something else now: a later mix waits from the start.
    public mutating func reset() {
        seen = nil
        since = nil
    }
}

/// What a bundle found in the folder holds, for the question the second Mac gets.
public struct SyncBundleSummary: Equatable {
    public var device: String
    public var writtenAt: Date
    public var spaces: Int
    public var tabs: Int

    public init(device: String, writtenAt: Date, spaces: Int, tabs: Int) {
        self.device = device
        self.writtenAt = writtenAt
        self.spaces = spaces
        self.tabs = tabs
    }

    public init(manifest: SyncManifest, document: SidebarDocument) {
        self.init(device: manifest.device, writtenAt: manifest.writtenAt, spaces: document.spaces.count,
                  tabs: document.items.filter { $0.tab != nil }.count)
    }
}

public extension SidebarDocument {
    /// The items in the order the sync bundle writes them, so the same sidebar encodes to the same
    /// bytes: by id, the order `uuidString` sorts in. Compared as the id's 16 bytes, which upper-case
    /// hex keeps in order, with no string made per comparison (#615).
    mutating func sortItemsForSync() {
        items.sort { SettingsSync.precedes($0.id, $1.id) }
    }

    /// The sidebar as written to the sync folder: without Blank Windows (#220), which are this
    /// Mac's windows (each holds its own space outside `spaceOrder`, with its tabs).
    func forSync() -> SidebarDocument {
        let blank = spaces.filter { $0.standaloneWindowID != nil }
        guard !blank.isEmpty else { return self }
        let roots = Set(blank.flatMap { [$0.favoritesContainerID, $0.pinnedContainerID, $0.todayContainerID] })
        let parents = Dictionary(items.map { ($0.id, $0.parentID) }, uniquingKeysWith: { a, _ in a })
        /// Up the parent chain to a container (as deep as the store nests, with a bound for a cycle).
        func inBlankWindow(_ id: UUID) -> Bool {
            var cur: UUID? = id
            for _ in 0..<64 {
                guard let c = cur else { return false }
                if roots.contains(c) { return true }
                cur = parents[c] ?? nil
            }
            return false
        }
        var doc = self
        doc.spaces = spaces.filter { $0.standaloneWindowID == nil }
        doc.items = items.filter { !inBlankWindow($0.id) }
        return doc
    }
}

public extension AppSettings {
    /// The settings as written to the sync folder: what is the same on every Mac. Download
    /// folders, the engine choice and Cra's language (a restart), the performance recorder, what the Mac shares
    /// (each Mac's own consent) and the one-time prompts and migrations are each Mac's own.
    func forSync() -> AppSettings {
        var s = self
        s.sendAnonymousData = true
        s.shareUsageStats = false
        s.crashReports = .ask
        s.askedToShare = false
        s.downloadLocations = [:]
        s.hasSeenImportPrompt = false
        s.introPlayed = false
        s.chromeEngine = AppSettings().chromeEngine
        s.language = nil
        s.perfRecording = AppSettings.perfRecordingDefault
        s.perfHidesSiteNames = false
        s.toolbarDefaultMigrated = true
        s.newTabButtonDefaultMigrated = true
        s.commandBarScopeMigrated = true
        s.splitStacksDefaultMigrated = true
        s.backgroundTabsBelowCurrentDefaultMigrated = true
        s.littleWindowOnOptionCommandClickDefaultMigrated = true
        s.warnBeforeQuittingDefaultMigrated = true
        s.siteSearchHistoryDefaultMigrated = true
        return s
    }

    /// Settings from another Mac, with this Mac's own fields kept.
    func applyingSynced(_ remote: AppSettings) -> AppSettings {
        var s = remote
        s.sendAnonymousData = sendAnonymousData
        s.shareUsageStats = shareUsageStats
        s.crashReports = crashReports
        s.askedToShare = askedToShare
        s.downloadLocations = downloadLocations
        s.hasSeenImportPrompt = hasSeenImportPrompt
        s.introPlayed = introPlayed
        s.chromeEngine = chromeEngine
        s.language = language
        s.perfRecording = perfRecording
        s.perfHidesSiteNames = perfHidesSiteNames
        // The home page's Default Browser bar is about this Mac (its week's try names an app here), and so is the version
        // it updated to; the cards and switches sync.
        s.homePage.defaultBrowserTrial = homePage.defaultBrowserTrial
        s.homePage.defaultBrowserSnoozedUntil = homePage.defaultBrowserSnoozedUntil
        s.homePage.whatsNewVersion = homePage.whatsNewVersion
        s.toolbarDefaultMigrated = true
        s.newTabButtonDefaultMigrated = true
        s.commandBarScopeMigrated = true
        s.splitStacksDefaultMigrated = true
        s.backgroundTabsBelowCurrentDefaultMigrated = true
        s.littleWindowOnOptionCommandClickDefaultMigrated = true
        s.warnBeforeQuittingDefaultMigrated = true
        s.siteSearchHistoryDefaultMigrated = true
        return s
    }
}

// MARK: Writing soon after a change (#598)

extension SettingsSync {
    /// How long after the last change here this Mac writes its bundle. The 30-second look stays, for
    /// the other Mac's bundles and as the fallback; a change made here no longer waits for it (#598).
    public static let writeSoonDelay: TimeInterval = 3

    /// How long a change only the pages made waits: where a tab has browsed to, its title, icon and colour. Browsing
    /// changes them at every page, and the next tab switch then wrote and uploaded the whole bundle, about once a minute
    /// in a day of use. Several pages now go up in one write; the 30-second look may bring them sooner. What the user
    /// did still goes up after `writeSoonDelay` (#598).
    public static let pagesSettleDelay: TimeInterval = 30

    /// Whether a look writes what changed here since this Mac's last write (#1707). A look the folder watcher or
    /// iCloud's metadata query asked for, which found this Mac's own bundle there, saw this Mac's own write (or iCloud
    /// uploading it): writing again from it fed the watcher back, so a page that keeps changing its title rewrote the
    /// whole bundle every 2 s and iCloud never finished uploading. What changed here goes up from the write soon after
    /// a change, or from the 30-second look. A look that found another Mac's bundle writes, so a merge that kept a
    /// change made here goes up with it.
    public static func writesLocalChanges(afterFolderChange: Bool, folderHoldsOwnBundle: Bool) -> Bool {
        !(afterFolderChange && folderHoldsOwnBundle)
    }
}

// MARK: How often the poller looks (#2224)

/// How often sync looks at its folder, or runs a CloudKit round, besides when the folder's watcher, iCloud's metadata
/// query or CloudKit's push asks it to: a provider may change a file without telling. Every 30 seconds for as long as Cra
/// ran was 120 wake-ups an hour behind other apps too, most finding nothing (#2224). There those others still bring other
/// Macs' changes in, and a change made here is still written a few seconds after it (#598), so the poller looks every 5
/// minutes, and coming forward once right away.
public struct SyncPollPace: Equatable, Sendable {
    public static let active: TimeInterval = 30
    public static let background: TimeInterval = 300

    public private(set) var appIsActive: Bool

    public init(appIsActive: Bool = true) {
        self.appIsActive = appIsActive
    }

    public var interval: TimeInterval { appIsActive ? Self.active : Self.background }

    /// Cra came forward or went behind other apps. Returns whether the poller looks right away: only coming forward.
    public mutating func appBecame(active: Bool) -> Bool {
        defer { appIsActive = active }
        return active && !appIsActive
    }

    /// Whether a look due now runs. With Cra in front and nobody at the Mac (no key, click or movement for `background`)
    /// it looks as often as behind other apps: a Mac left on with Cra in front ran a CloudKit round every 30 seconds all
    /// night. The first look after someone is back runs.
    public func looks(secondsSinceInput: TimeInterval, sinceLastLook: TimeInterval) -> Bool {
        secondsSinceInput < Self.background || sinceLastLook >= Self.background
    }
}

extension SidebarDocument {
    /// The document as a write soon sees it: without when each tab and split was last active, or which
    /// pane of a split has focus. Switching tabs changes only those, and with a write on every switch
    /// each one would upload the whole sidebar (about 210 KB for 229 tabs); they go up with the next
    /// 30-second look, as before (#598).
    public func withoutActivity() -> SidebarDocument {
        var doc = self
        for i in doc.items.indices {
            switch doc.items[i].data {
            case .tab(var t):
                t.timeLastActiveAt = nil
                doc.items[i].data = .tab(t)
            case .split(var s):
                s.timeLastActiveAt = nil
                s.focusTabID = nil
                doc.items[i].data = .split(s)
            case .folder:
                doc.items[i].liveFolder?.lastFetch = nil
            case .container: break
            }
        }
        return doc
    }

    /// Whether all that differs, last-active times aside, is what the tabs' pages set by themselves as they loaded or
    /// browsed on (`SettingsSync.pagesSettleDelay`): nothing the user did to the sidebar. Both in the order sync sorts
    /// their items.
    public func differsOnlyInPages(from other: SidebarDocument) -> Bool {
        var mine = withoutActivity()
        let theirs = other.withoutActivity()
        guard mine.items.count == theirs.items.count else { return false }
        for i in mine.items.indices {
            guard case .tab(var t) = mine.items[i].data, case .tab(let o) = theirs.items[i].data, t != o else { continue }
            // A Today tab's own address follows its page; a pinned tab's stays until the user changes it.
            if t.savedURL == t.url, o.savedURL == o.url { t.savedURL = o.savedURL }
            t.url = o.url
            t.savedTitle = o.savedTitle
            t.homeTitle = o.homeTitle
            t.faviconKey = o.faviconKey
            t.themeColor = o.themeColor
            mine.items[i].data = .tab(t)
        }
        return mine == theirs
    }
}

/// SettingsSync.easelChoice. An easel file this Mac can't read is never sent as deleted: the other Mac would delete its copy.
public enum SyncEaselChoice: Equatable, Sendable {
    /// The file as read now.
    case send
    /// The copy listed or sent before, until a look reads the file.
    case carry
    /// No copy to send, and the other Mac may have it: this Mac writes no bundle until the file reads again.
    case hold
    /// No bundle held it, so no Mac merges against it and leaving it out deletes nothing.
    case leaveOut
}

/// The line under Settings ▸ Sync's "Sync with iCloud" switch when the switch can't turn on.
public enum ICloudSyncUnavailable {
    /// `hasIdentity` is whether macOS gives Cra an iCloud identity (`ubiquityIdentityToken`). It
    /// gives none when nobody is signed in and also when iCloud Drive is off, and Cra can't tell
    /// the two apart, so the line names both (#1167).
    public static func reason(hasIdentity: Bool) -> String {
        hasIdentity
            ? L10n.tr("This build of Cra cannot use iCloud. The signed release can.")
            : L10n.tr("Sign in to iCloud and turn on iCloud Drive in System Settings to sync this way.")
    }
}
