import CraCore
import Foundation
import Testing

/// The iPhone reads the zone a Mac syncs through with iCloud Drive off (#2814).
struct MobileCloudSidebarTests {
    private typealias File = MobileCloudSidebar.File

    private func hash(_ data: Data) -> String { "h" + data.map { String($0, radix: 16) }.joined() }

    private func file(_ path: String, _ text: String) -> File { File(path: path, hash: hash(Data(text.utf8)), data: Data(text.utf8)) }

    /// The manifest of a bundle with these files, as a Mac writes it.
    private func manifest(_ files: [File]) -> File {
        let listed = files.map { "\"\($0.path)\":\"\($0.hash)\"" }.joined(separator: ",")
        return file(SettingsSync.manifestName, "{\"version\":1,\"files\":{\(listed)}}")
    }

    /// A zone that answers by record name, one state per manifest read, and notes what was asked.
    private final class Zone {
        var states: [[File]]
        var asked: [[String]] = []
        let hash: (Data) -> String
        init(_ states: [[File]], hash: @escaping (Data) -> String) { self.states = states; self.hash = hash }

        func fetch(_ names: [String]) -> [File] {
            asked.append(names)
            let now = states[0]
            // A Mac saves right after the manifest was read.
            if names == [CloudSync.manifestRecordName], states.count > 1 { states.removeFirst() }
            return now.filter { names.contains($0.path == SettingsSync.manifestName ? CloudSync.manifestRecordName : CloudSync.recordName(path: $0.path, hash: hash)) }
        }
    }

    private func look(_ zone: Zone, kept: Data? = nil) async -> MobileCloudSidebar.Round {
        await MobileCloudSidebar.look(kept: kept, hash: hash, fetch: { zone.fetch($0) })
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2814"))
    func theMacsSidebarAndSettingsComeFromTheZone() async {
        let files = [file("sidebar.json", "S"), file("settings.json", "T"), file("keybindings.json", "K"), file("Easels/A.json", "E")]
        let zone = Zone([files + [manifest(files)]], hash: hash)
        let found = await look(zone)
        #expect(found == .bundle(manifest: manifest(files).data, files: ["sidebar.json": Data("S".utf8), "settings.json": Data("T".utf8)]))
        #expect(!zone.asked.flatMap { $0 }.contains(CloudSync.recordName(path: "Easels/A.json", hash: hash)), "easels stay in iCloud")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2814"))
    func aManifestThePhoneKeepsAsksForNothingMore() async {
        let files = [file("sidebar.json", "S")]
        let zone = Zone([files + [manifest(files)]], hash: hash)
        #expect(await look(zone, kept: manifest(files).data) == .unchanged)
        #expect(zone.asked == [[CloudSync.manifestRecordName]])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2814"))
    func aMacSavingMeanwhileIsReadAgain() async {
        let old = [file("sidebar.json", "old")], new = [file("sidebar.json", "new")]
        let zone = Zone([old + [manifest(old)], new + [manifest(new)]], hash: hash)
        #expect(await look(zone) == .bundle(manifest: manifest(new).data, files: ["sidebar.json": Data("new".utf8)]))
    }

    @Test
    func aSidebarThatIsNotTheListedOneIsNeverKept() async {
        let listed = [file("sidebar.json", "S")]
        let zone = Zone([[file("sidebar.json", "other"), manifest(listed)]], hash: hash)
        #expect(await look(zone) == .notWhole)
        // The bytes don't match the record's own hash.
        var damaged = file("sidebar.json", "S")
        damaged.data = Data("damaged".utf8)
        #expect(await look(Zone([[damaged, manifest(listed)]], hash: hash)) == .notWhole)
    }

    @Test
    func noManifestMeansNoMacSyncsThroughCloudKit() async {
        #expect(await look(Zone([[]], hash: hash), kept: Data("old".utf8)) == .nothing)
    }

    @Test
    func iCloudOutOfReachChangesNothing() async {
        struct Offline: Error {}
        await #expect(throws: Offline.self) {
            _ = try await MobileCloudSidebar.look(kept: nil, hash: hash, fetch: { _ in throw Offline() })
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2814"))
    func theNewerCopyIsShown() {
        let old = Date(timeIntervalSince1970: 1000), new = Date(timeIntervalSince1970: 2000)
        func shown(_ has: Bool, _ documents: Date?, _ zone: Date?) -> MobileCloudSidebar.Copy {
            MobileCloudSidebar.shown(hasDocuments: has, documentsWrittenAt: documents, zoneWrittenAt: zone)
        }
        #expect(shown(false, nil, new) == .zone, "the Mac's iCloud Drive was never on")
        #expect(shown(true, old, new) == .zone, "it was turned off and left an old copy")
        #expect(shown(true, new, old) == .documents, "Sync through CloudKit was turned off again")
        #expect(shown(true, new, new) == .documents, "a Mac that writes both")
        #expect(shown(true, nil, new) == .documents, "its manifest hasn't come down yet")
        #expect(shown(true, new, nil) == .documents)
        #expect(shown(false, nil, nil) == .documents)
    }

    @Test
    func withoutICloudDriveOnThePhoneTheSheetSaysWhatTheMacHasToDo() {
        #expect(MobileCloudSidebar.sheet(.unavailable, reachedICloud: true) == .nothingSynced)
        #expect(MobileCloudSidebar.sheet(.unavailable, reachedICloud: false) == .unavailable)
        #expect(MobileCloudSidebar.sheet(.nothingSynced, reachedICloud: false) == .nothingSynced)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2814"))
    func thePhonesPinsGoUpOnceEach() {
        let some = PhonePins(requests: [.unpin(tabID: UUID(), at: Date())]), none = PhonePins()
        #expect(MobileCloudSidebar.sendsPins(some, hash: "a", sent: nil, zoneInUse: true))
        #expect(!MobileCloudSidebar.sendsPins(some, hash: "a", sent: "a", zoneInUse: true))
        #expect(!MobileCloudSidebar.sendsPins(some, hash: "a", sent: nil, zoneInUse: false), "no Mac there to read them")
        #expect(!MobileCloudSidebar.sendsPins(none, hash: "b", sent: nil, zoneInUse: true), "a phone that never pinned")
        #expect(MobileCloudSidebar.sendsPins(none, hash: "b", sent: "a", zoneInUse: true), "handled pins leave the record")
    }

    @Test
    func onlyACopySignedForCloudKitUsesIt() throws {
        func profile(_ entitlements: [String: Any]) throws -> Data {
            let plist = try PropertyListSerialization.data(fromPropertyList: ["Entitlements": entitlements], format: .xml, options: 0)
            // A profile is the property list inside a signature.
            return Data([0x30, 0x82, 0xFF]) + plist + Data([0x00, 0x31, 0xFE])
        }
        let containers = CloudSync.containersEntitlement, services = CloudSync.servicesEntitlement
        #expect(MobileCloudSidebar.signedForCloudKit(profile: nil), "TestFlight and the App Store")
        #expect(MobileCloudSidebar.signedForCloudKit(profile: try profile([containers: [CloudSync.containerID], services: "*"])))
        #expect(!MobileCloudSidebar.signedForCloudKit(profile: try profile([containers: [CloudSync.containerID], services: ["CloudDocuments"]])))
        #expect(!MobileCloudSidebar.signedForCloudKit(profile: try profile([:])))
        #expect(!MobileCloudSidebar.signedForCloudKit(profile: Data("not a profile".utf8)))
    }
}
