import CloudKit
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
        try await onlyARoundThatMovesABundleReadsItsFiles()
        try await theDocumentsCopyIsReadOnlyWhenSomethingChanged()
        try await anIncompleteMirrorDoesNotAdvanceDocumentsSynced()
        try await copyBundleDistinguishesWaitingCopiedAndUnchanged()
        aBuildWithoutTheEntitlementMakesNoContainer()
        try await aFirstUploadOfMoreThan400RecordsGoesInChunks()
        try await aFinalSaveOverTheLimitSendsNothing()
        try await recordsLeftByAFailedRoundAreDeletedByTheNextUpload()
        try aRecordsPathAndHashAreEncrypted()
        try theIPhoneAndTheMacReadEachOthersRecords()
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

        /// Every run made two of these folders and left them in the temporary directory (1,628 of them, 1.5 GB by 18 Dec).
        deinit { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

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

    /// Every round, idle ones too, read and hashed every file of the mirror (each easel's pictures as well) three times:
    /// for the step, the progress line and the waiting count. The manifest alone answers those.
    private static func onlyARoundThatMovesABundleReadsItsFiles() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        try a.writeBundle(bundle)
        check(a.mirror.waitingRecords == bundle.count + 1 && a.mirror.progress == .sending, "the whole bundle waits")
        check(a.mirror.fullReads == 0, "counted from its manifest")
        check(try await a.mirror.sync() == .uploaded && a.mirror.fullReads == 1, "an upload reads the files once")
        check(try await b.mirror.sync() == .downloaded && b.mirror.fullReads == 1, "and so does a download")
        for mac in [a, b] {
            check(try await mac.mirror.sync() == .idle && mac.mirror.progress == .upToDate && mac.mirror.waitingRecords == 0, "in step")
            check(mac.mirror.fullReads == 1, "a settled round reads none of them")
        }

        // A save that fails: one read for the round, and what waits is still counted right.
        var next = bundle
        next["sidebar.json"] = #"{"items":["waits"]}"#
        next["Easels/\(easelID.uuidString)/Photo.png"] = nil
        try a.writeBundle(next)
        server.nextAtomicSaveError = .quotaExceeded
        do {
            _ = try await a.mirror.sync()
            check(false, "the round fails at its save")
        } catch {}
        check(a.mirror.waitingRecords == 3 && a.mirror.progress == .sending, "the sidebar, the deleted picture and the manifest wait")
        check(a.mirror.fullReads == 2, "one read for the failed round")

        // The bytes are still checked before anything goes up.
        let saves = server.saves, sidebar = a.mirror.bundle.appendingPathComponent("sidebar.json")
        try Data("damaged".utf8).write(to: sidebar)
        check(try await a.mirror.sync() == .waiting && server.saves == saves, "a file that isn't the one the manifest lists stays home")
        try FileManager.default.removeItem(at: sidebar)
        check(a.mirror.waitingRecords == 0, "half a bundle can't go, so nothing counts as waiting")
    }

    private static func theDocumentsCopyIsReadOnlyWhenSomethingChanged() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        let documents = a.folder.deletingLastPathComponent().appendingPathComponent("Documents/Cra", isDirectory: true)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        _ = await a.mirror.afterRound(documents: documents, downloaded: false)
        for (path, text) in bundle {
            check((try? Data(contentsOf: documents.appendingPathComponent(path))) == Data(text.utf8), "\(path) is copied to the Documents container")
        }
        let reads = a.mirror.fullReads
        check(try await a.mirror.sync() == .idle, "in step")
        check(await a.mirror.afterRound(documents: documents, downloaded: false) == false, "and nothing to take from there")
        check(a.mirror.fullReads == reads, "a settled round reads neither folder's files")
    }

    private static func anIncompleteMirrorDoesNotAdvanceDocumentsSynced() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        let documents = a.folder.deletingLastPathComponent().appendingPathComponent("Documents/Cra", isDirectory: true)
        func writeDocuments(_ files: [String: String], device: String) throws {
            var listed: [String: String] = [:], easels: [String: String] = [:]
            for (path, text) in files {
                let data = Data(text.utf8)
                try FileManager.default.createDirectory(at: documents.appendingPathComponent(path).deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: documents.appendingPathComponent(path))
                if SettingsSync.easelPath(path) != nil { easels[path] = CloudSyncMirror.hash(data) } else { listed[path] = CloudSyncMirror.hash(data) }
            }
            let m = SyncManifest(device: device, deviceID: device, writtenAt: Date(), files: listed, id: UUID(), parentIDs: [],
                                 easels: easels.isEmpty ? nil : easels)
            let e = JSONEncoder()
            e.dateEncodingStrategy = .iso8601
            try e.encode(m).write(to: documents.appendingPathComponent(SettingsSync.manifestName))
        }
        func docText(_ path: String) -> String? {
            (try? Data(contentsOf: documents.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
        }

        // An older whole bundle from another Mac sits in Documents and is taken first.
        var older = bundle
        older["sidebar.json"] = #"{"items":["older"]}"#
        try writeDocuments(older, device: "OlderMac")
        let olderManifest = try Data(contentsOf: documents.appendingPathComponent(SettingsSync.manifestName))
        let olderHash = CloudSyncMirror.hash(olderManifest)
        check(await a.mirror.afterRound(documents: documents, downloaded: false, deviceID: "Mac") == true, "older Documents bundle is taken")
        check(a.mirror.state.documentsSynced == olderHash, "documentsSynced records the older bundle")

        // The zone moves past the older bundle so a wrong documentsSynced later makes documentsStep choose .take.
        var base = bundle
        base["sidebar.json"] = #"{"items":["base"]}"#
        try a.writeBundle(base, device: "Mac")
        check(try await a.mirror.sync() == .uploaded, "base bundle is in the zone")

        // Mirror starts writing a newer bundle, manifest landed while settings.json is still missing.
        var newer = bundle
        newer["sidebar.json"] = #"{"items":["newer"]}"#
        try a.writeBundle(newer, device: "Mac", leaveOut: ["settings.json"])
        try FileManager.default.removeItem(at: a.mirror.bundle.appendingPathComponent("settings.json"))
        check(await a.mirror.afterRound(documents: documents, downloaded: false, deviceID: "Mac") == false,
              "an incomplete mirror is not taken")
        check(a.mirror.state.documentsSynced == olderHash,
              "an incomplete mirror must not advance documentsSynced")
        check((try? Data(contentsOf: documents.appendingPathComponent(SettingsSync.manifestName))) == olderManifest,
              "Documents keeps the older bundle while the mirror is incomplete")

        // Once the mirror finishes writing, the next round copies it to Documents instead of taking the stale bundle back.
        try a.writeBundle(newer, device: "Mac")
        let newerManifest = try Data(contentsOf: a.mirror.bundle.appendingPathComponent(SettingsSync.manifestName))
        let newerHash = CloudSyncMirror.hash(newerManifest)
        check(await a.mirror.afterRound(documents: documents, downloaded: false, deviceID: "Mac") == false,
              "a completed mirror is copied, not overwritten by stale Documents")
        check(a.text("sidebar.json") == newer["sidebar.json"], "mirror keeps its newer bundle")
        check(docText("sidebar.json") == newer["sidebar.json"], "Documents receives the newer bundle")
        check(a.mirror.state.documentsSynced == newerHash, "documentsSynced advances once the whole bundle is copied")
    }

    private static func copyBundleDistinguishesWaitingCopiedAndUnchanged() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        let documents = a.folder.deletingLastPathComponent().appendingPathComponent("Documents/Cra", isDirectory: true)

        check(try a.mirror.copyBundle(to: documents) == .waiting, "empty mirror is waiting")

        try a.writeBundle(bundle, leaveOut: ["settings.json"])
        check(try a.mirror.copyBundle(to: documents) == .waiting, "mirror missing a listed file is waiting")
        check(!FileManager.default.fileExists(atPath: documents.appendingPathComponent(SettingsSync.manifestName).path),
              "nothing is written to Documents while waiting")

        try a.writeBundle(bundle)
        check(try a.mirror.copyBundle(to: documents) == .copied, "whole mirror is copied")
        let copiedManifest = try Data(contentsOf: documents.appendingPathComponent(SettingsSync.manifestName))
        let copiedHash = CloudSyncMirror.hash(copiedManifest)
        check(try a.mirror.copyBundle(to: documents) == .unchanged, "matching Documents bundle is unchanged")

        // A matching Documents folder still advances documentsSynced cleanly without rewriting.
        let reads = a.mirror.fullReads
        check(await a.mirror.afterRound(documents: documents, downloaded: false, deviceID: "Mac") == false,
              "matching Documents is not taken")
        check(a.mirror.state.documentsSynced == copiedHash, "documentsSynced records the matching bundle")
        check(a.mirror.fullReads == reads, "matching Documents needs no full read")

        // A mirror file whose bytes no longer match its manifest is waiting and leaves Documents untouched.
        var damaged = bundle
        damaged["sidebar.json"] = #"{"items":["damaged"]}"#
        try a.writeBundle(damaged, device: "Mac")
        try Data("wrong bytes".utf8).write(to: a.mirror.bundle.appendingPathComponent("sidebar.json"))
        check(try a.mirror.copyBundle(to: documents) == .waiting, "mirror with mismatched bytes is waiting")
        check((try? Data(contentsOf: documents.appendingPathComponent(SettingsSync.manifestName))) == copiedManifest,
              "Documents keeps its previous manifest")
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

    /// The bundle with an easel of `pictures` pictures: one record each.
    private static func bundle(pictures: Int, content: String = "PNG") -> [String: String] {
        var files = bundle
        for i in 0..<pictures { files["Easels/\(easelID.uuidString)/p\(i).png"] = "\(content) \(i)" }
        return files
    }

    // promise: #1670
    /// CloudKit refuses a request of more than 400 saves and deletes (limitExceeded). The first upload of a bundle with
    /// many easels and pictures passed it in one atomic save, and every round failed for ever. Its new records now go
    /// first, 400 at a time, and the manifest last, in an atomic save of its own; the other Mac gets the whole bundle.
    private static func aFirstUploadOfMoreThan400RecordsGoesInChunks() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server), b = try Mac(server)
        let big = bundle(pictures: 900)
        try a.writeBundle(big)
        check(try await a.mirror.sync() == .uploaded, "a bundle of 906 records goes up")
        check(server.saves == 4, "in three chunks of at most 400 and the final save")
        check(Set(server.paths.values) == Set(big.keys).union([SettingsSync.manifestName]), "every record is in the zone")
        check(try await b.mirror.sync() == .downloaded, "the other Mac takes it")
        check(big.allSatisfy { b.text($0.key) == $0.value }, "every file arrives")
        check(try await a.mirror.sync() == .idle && server.saves == 4, "and nothing goes again")

        // A change to a few of them is one atomic save, as before.
        var next = big
        next["sidebar.json"] = #"{"items":["after the big one"]}"#
        next["Easels/\(easelID.uuidString)/p7.png"] = "PNG changed"
        try a.writeBundle(next, device: "A")
        check(try await a.mirror.sync() == .uploaded && server.saves == 5, "a small change is one save")
        check(try await b.mirror.sync() == .downloaded && b.text("Easels/\(easelID.uuidString)/p7.png") == "PNG changed", "and arrives")
    }

    private static func aFinalSaveOverTheLimitSendsNothing() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        try a.writeBundle(bundle(pictures: 450))
        _ = try await a.mirror.sync()
        let saves = server.saves, requests = server.requests
        // Every picture changed at once: each overwrites a record another Mac reads, so they can only go together.
        try a.writeBundle(bundle(pictures: 450, content: "JPEG"), device: "A")
        do {
            _ = try await a.mirror.sync()
            check(false, "an upload whose final save is over the limit can't go")
        } catch let error as CloudSyncTransportError {
            check(error == .tooMuchAtOnce && error.failure == .tooMuchAtOnce, "it fails with a line that says why")
        }
        check(server.saves == saves && server.requests == requests + 1, "after the fetch, nothing is sent")
        check(server.data(path: "Easels/\(easelID.uuidString)/p1.png") == Data("PNG 1".utf8), "and the zone's bundle is whole as it was")
    }

    private static func recordsLeftByAFailedRoundAreDeletedByTheNextUpload() async throws {
        let server = InMemoryCloudSyncTransport.Server()
        let a = try Mac(server)
        try a.writeBundle(bundle)
        _ = try await a.mirror.sync()
        // A big easel's new records go up, then the round stops before its manifest.
        let big = bundle(pictures: 450)
        let other = UUID().uuidString
        var bigger = big
        bigger["Easels/\(other).json"] = #"{"easel":2}"#
        try a.writeBundle(bigger, device: "A")
        server.nextAtomicSaveError = .notAvailable
        do {
            _ = try await a.mirror.sync()
            check(false, "the round fails at its final save")
        } catch {}
        check(server.paths.count > 450, "its new records are in the zone, which no manifest lists")
        let b = try Mac(server)
        check(try await b.mirror.sync() == .downloaded && !b.exists("Easels/\(easelID.uuidString)/p1.png"),
              "another Mac reads only what the zone's manifest lists")

        // The easel goes before the next round: its records in the zone go with that round's upload.
        for path in big.keys where path.contains("/p") { try FileManager.default.removeItem(at: a.mirror.bundle.appendingPathComponent(path)) }
        var after = bundle
        after["Easels/\(other).json"] = #"{"easel":2}"#
        try a.writeBundle(after, device: "A")
        check(try await a.mirror.sync() == .uploaded, "the next upload goes")
        check(Set(server.paths.values) == Set(after.keys).union([SettingsSync.manifestName]),
              "and the zone holds only what its manifest lists: no record of the failed round is left")
        check(try await b.mirror.sync() == .downloaded && b.text("Easels/\(other).json") == #"{"easel":2}"#, "the other Mac gets it")
    }

    // promise: #1670
    /// A record's path (an easel picture's name) and hash were plain fields, which Apple's servers can read; only the
    /// asset's bytes were encrypted. Both go in `encryptedValues` now, and the transport reads them back from there.
    private static func aRecordsPathAndHashAreEncrypted() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cra-cloud-asset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("PNG".utf8).write(to: file)
        let path = "Easels/\(easelID.uuidString)/Holiday.png"
        let id = CKRecord.ID(recordName: CloudSync.recordName(path: path, hash: CloudSyncMirror.hash),
                             zoneID: CKRecordZone.ID(zoneName: CloudSync.zoneName, ownerName: CKCurrentUserDefaultName))
        let record = CKRecord(recordType: CloudSync.fileRecordType, recordID: id)
        CloudKitSyncTransport.fill(record, path: path, hash: CloudSyncMirror.hash(Data("PNG".utf8)), payload: file)
        check(record[CloudSync.pathField] == nil && record[CloudSync.hashField] == nil, "no plain path or hash field")
        check(record.encryptedValues[CloudSync.pathField] as? String == path, "the path is an encrypted field")
        check(record.encryptedValues[CloudSync.hashField] as? String == CloudSyncMirror.hash(Data("PNG".utf8)), "and the hash")
        check(record[CloudSync.payloadField] is CKAsset, "the bytes stay an asset, which CloudKit encrypts")
        let read = CloudKitSyncTransport.payload(record)
        check(read?.record.path == path && read?.record.kind == .file && read?.data == Data("PNG".utf8), "and it reads back")
    }

    // promise: #2814
    /// The iPhone app has its own few lines for CloudKit (iOS/Cra/Spaces/CloudSidebarZone.swift). It reads the record a Mac
    /// fills, and a Mac reads its own, under the name the Macs would give it.
    private static func theIPhoneAndTheMacReadEachOthersRecords() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cra-cloud-asset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data("{}".utf8), hash = CloudSyncMirror.hash(Data("{}".utf8))
        try data.write(to: file)
        check(SidebarBundle.hash(data) == hash, "both hash alike")
        let zone = CKRecordZone.ID(zoneName: CloudSync.zoneName, ownerName: CKCurrentUserDefaultName)
        let macs = CKRecord(recordType: CloudSync.manifestRecordType, recordID: CKRecord.ID(recordName: CloudSync.manifestRecordName, zoneID: zone))
        CloudKitSyncTransport.fill(macs, path: SettingsSync.manifestName, hash: hash, payload: file)
        check(CloudKitSidebarZone.file(macs) == .init(path: SettingsSync.manifestName, hash: hash, data: data), "the phone reads the Mac's")
        let pins = PhonePins.fileName(device: "phone")
        let phones = CloudKitSidebarZone.record(.init(path: pins, hash: hash, data: data), name: CloudSync.recordName(path: pins, hash: SidebarBundle.hash),
                                                zone: zone, payload: file)
        check(phones[CloudSync.pathField] == nil && phones[CloudSync.hashField] == nil, "the phone's path and hash are encrypted too")
        let read = CloudKitSyncTransport.payload(phones)
        check(read?.record == CloudSyncRecord(kind: .file, path: pins, hash: hash, hashing: CloudSyncMirror.hash) && read?.data == data,
              "the Mac reads the phone's")
    }
}
