import Foundation

/// Settings ▸ Sync through CloudKit (#1670): two Macs' mirror folders kept in step through one zone, the in-memory
/// transport standing in for the person's iCloud private database (scripts/test-cloud-sync.sh).
@main
enum CloudSyncMirrorTests {
    private static var checks = 0
    private static let easelID = UUID(uuidString: "6F1C2D8E-0B5A-4C1F-9E77-1A2B3C4D5E6F")!

    static func main() async throws {
        try await twoMacsRoundTrip()
        try await bothChangedDownloadsBeforeUploading()
        try await aSaveAnotherMacBeatSavesNothing()
        try await aHalfWrittenBundleStaysHome()
        try await aPagedFetchDownloadsTheWholeBundle()
        try await anExpiredTokenFetchesEverythingAgain()
        try await aDeletedZoneGetsThisMacsBundleAgain()
        try await aDeletedEaselGoesAndConflictCopiesStay()
        try await theStateOutlivesTheMirror()
        try await aDamagedRecordIsNeverWritten()
        aBuildWithoutTheEntitlementMakesNoContainer()
        print("CloudKit sync mirror: \(checks) checks passed")
    }

    // MARK: Checks

    private static func check(_ ok: Bool, _ what: String, line: Int = #line) {
        guard ok else {
            FileHandle.standardError.write(Data("FAIL line \(line): \(what)\n".utf8))
            exit(1)
        }
        checks += 1
    }

    private final class Mac {
        let folder: URL
        let mirror: CloudSyncMirror
        init(_ server: InMemoryCloudSyncTransport.Server) throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-cloud-sync-\(UUID().uuidString)/CloudSync")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            mirror = CloudSyncMirror(folder: folder, transport: InMemoryCloudSyncTransport(server: server))
        }

        /// Writes a bundle into the mirror as SettingsSyncService does: the files, then the manifest last.
        func writeBundle(_ files: [String: String], device: String = "Mac", leaveOut: Set<String> = []) throws {
            let bundle = mirror.bundle
            var listed: [String: String] = [:], easels: [String: String] = [:]
            for (path, text) in files {
                let data = Data(text.utf8)
                if !leaveOut.contains(path) {
                    try FileManager.default.createDirectory(at: bundle.appendingPathComponent(path).deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try data.write(to: bundle.appendingPathComponent(path))
                }
                if SettingsSync.easelPath(path) != nil { easels[path] = CloudSyncMirror.hash(data) } else { listed[path] = CloudSyncMirror.hash(data) }
            }
            let m = SyncManifest(device: device, deviceID: device, writtenAt: Date(), files: listed, id: UUID(), parentIDs: [],
                                 easels: easels.isEmpty ? nil : easels)
            let e = JSONEncoder()
            e.dateEncodingStrategy = .iso8601
            try e.encode(m).write(to: bundle.appendingPathComponent(SettingsSync.manifestName))
        }

        func text(_ path: String) -> String? {
            (try? Data(contentsOf: mirror.bundle.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
        }

        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: mirror.bundle.appendingPathComponent(path).path) }
    }

    private static var bundle: [String: String] {
        ["sidebar.json": #"{"items":["a"]}"#, "settings.json": "{}", "keybindings.json": "{}",
         "Easels/\(easelID.uuidString).json": #"{"easel":1}"#, "Easels/\(easelID.uuidString)/Photo.png": "PNG"]
    }

    // MARK: Tests

    // promise: #1670
    private static func twoMacsRoundTrip() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        check(try await a.mirror.sync() == .uploaded, "a Mac's bundle goes up")
        check(Set(server.paths.values) == Set(bundle.keys).union([SettingsSync.manifestName]), "one record per file, and the manifest")
        check(try await b.mirror.sync() == .downloaded, "the other Mac takes it")
        for (path, text) in bundle { check(b.text(path) == text, "\(path) arrives whole") }
        check(b.text(SettingsSync.manifestName) == a.text(SettingsSync.manifestName), "with the same manifest")
        check(try await a.mirror.sync() == .idle, "nothing comes back to the Mac that sent it")
        check(try await b.mirror.sync() == .idle, "and a bundle just downloaded isn't sent back")
        check(server.saves == 1, "one save for one bundle")
    }

    private static func bothChangedDownloadsBeforeUploading() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        _ = try await b.mirror.sync()
        var fromA = bundle, fromB = bundle
        fromA["sidebar.json"] = #"{"items":["a","from A"]}"#
        fromB["settings.json"] = #"{"from":"B"}"#
        try a.writeBundle(fromA, device: "A")
        try b.writeBundle(fromB, device: "B")
        check(try await a.mirror.sync() == .uploaded, "the first Mac's bundle goes up")
        check(try await b.mirror.sync() == .downloaded, "the second downloads it rather than write over it")
        check(b.text("sidebar.json") == fromA["sidebar.json"], "A's bundle is in B's mirror for the service to merge")
        // The service merges (SidebarMerge) and writes the merged bundle; that one goes up.
        var merged = fromA
        merged["settings.json"] = fromB["settings.json"]
        try b.writeBundle(merged, device: "B")
        check(try await b.mirror.sync() == .uploaded, "the merged bundle goes up")
        check(try await a.mirror.sync() == .downloaded, "and reaches the first Mac")
        check(a.text("settings.json") == #"{"from":"B"}"# && a.text("sidebar.json") == fromA["sidebar.json"], "with both changes")
    }

    private static func aSaveAnotherMacBeatSavesNothing() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        _ = try await b.mirror.sync()
        var fromA = bundle, fromB = bundle
        fromA["sidebar.json"] = #"{"items":["A won"]}"#
        fromB["sidebar.json"] = #"{"items":["B lost"]}"#
        try a.writeBundle(fromA, device: "A")
        _ = try await a.mirror.sync()
        let saves = server.saves
        // B fetched just before A saved, and saves after.
        server.staleNextFetch = true
        try b.writeBundle(fromB, device: "B")
        check(try await b.mirror.sync() == .downloaded, "B's save fails on the manifest's tag, and B downloads A's bundle")
        check(server.saves == saves, "nothing of B's was saved: the save is atomic")
        check(server.data(path: "sidebar.json") == Data(fromA["sidebar.json"]!.utf8), "A's records are intact")
        check(b.text("sidebar.json") == fromA["sidebar.json"], "B has A's bundle to merge with")
    }

    private static func aHalfWrittenBundleStaysHome() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        try a.writeBundle(bundle, leaveOut: ["settings.json"])
        check(try await a.mirror.sync() == .waiting, "a manifest whose files aren't all there waits")
        check(server.paths.isEmpty && server.saves == 0, "and sends nothing")
        try a.writeBundle(bundle)
        check(try await a.mirror.sync() == .uploaded, "once whole, it goes")
    }

    private static func aPagedFetchDownloadsTheWholeBundle() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        server.pageSize = 2
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        check(try await b.mirror.sync() == .downloaded, "every page is fetched before the bundle is looked at")
        for (path, text) in bundle { check(b.text(path) == text, "\(path) arrives") }
    }

    private static func anExpiredTokenFetchesEverythingAgain() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        _ = try await b.mirror.sync()
        var next = bundle
        next["sidebar.json"] = #"{"items":["after expiry"]}"#
        try a.writeBundle(next, device: "A")
        _ = try await a.mirror.sync()
        server.expiredBefore = Int.max
        check(try await b.mirror.sync() == .downloaded, "B's old token fails, B fetches every record again and downloads")
        check(b.text("sidebar.json") == next["sidebar.json"], "the newer bundle")
        server.expiredBefore = 0
    }

    private static func aDeletedZoneGetsThisMacsBundleAgain() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        server.deleteZone()
        check(try await a.mirror.sync() == .uploaded, "the Mac forgets the zone it knew and sends its bundle again")
        check(Set(server.paths.values) == Set(bundle.keys).union([SettingsSync.manifestName]), "every record is back")
    }

    private static func aDeletedEaselGoesAndConflictCopiesStay() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        _ = try await b.mirror.sync()
        try Data("copy".utf8).write(to: b.mirror.bundle.appendingPathComponent("sidebar 2.json"))
        var without = bundle
        without["Easels/\(easelID.uuidString).json"] = nil
        without["Easels/\(easelID.uuidString)/Photo.png"] = nil
        for path in ["Easels/\(easelID.uuidString).json", "Easels/\(easelID.uuidString)/Photo.png"] {
            try FileManager.default.removeItem(at: a.mirror.bundle.appendingPathComponent(path))
        }
        try a.writeBundle(without, device: "A")
        check(try await a.mirror.sync() == .uploaded, "the bundle without the easel goes up")
        check(!server.paths.values.contains { $0.hasPrefix("Easels/") }, "and the easel's records are deleted with it")
        check(try await b.mirror.sync() == .downloaded, "the other Mac takes it")
        check(!b.exists("Easels/\(easelID.uuidString).json") && !b.exists("Easels/\(easelID.uuidString)/Photo.png"), "the easel goes")
        check(b.text("sidebar 2.json") == "copy", "a conflict copy is never touched")
        check(!server.paths.values.contains("sidebar 2.json"), "nor sent")
    }

    private static func theStateOutlivesTheMirror() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        let again = CloudSyncMirror(folder: a.folder, transport: InMemoryCloudSyncTransport(server: server))
        check(again.state == a.mirror.state, "cloud-sync.json holds the token, the records and their tags")
        check(try await again.sync() == .idle, "a relaunch neither downloads nor uploads again")
        check(server.saves == 1, "one save")
    }

    private static func aDamagedRecordIsNeverWritten() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        server.corrupt(path: "settings.json")
        check(try await b.mirror.sync() == .waiting, "a record whose bytes don't match its hash leaves the bundle unfinished")
        check(!b.exists(SettingsSync.manifestName) && !b.exists("settings.json"), "and nothing is written into the mirror")
    }

    // promise: #1670
    /// CKContainer traps in a process signed without CloudKit for Cra's container. CRA_SYNC_CLOUDKIT=1 alone made one, so
    /// a build signed without the entitlement (a local build, a profile without CloudKit) crashed at launch. This harness
    /// is signed without it: the transport stays off, however the variable is set.
    private static func aBuildWithoutTheEntitlementMakesNoContainer() {
        setenv("CRA_SYNC_CLOUDKIT", "1", 1)
        defer { unsetenv("CRA_SYNC_CLOUDKIT") }
        check(!CloudKitSyncTransport.isEnabled, "without the entitlement CloudKit stays off")
        check(CloudKitSyncTransport() == nil, "and nothing makes a CKContainer")
    }
}
