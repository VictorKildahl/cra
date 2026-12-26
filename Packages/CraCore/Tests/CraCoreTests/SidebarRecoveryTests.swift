import CraCore
import Foundation
import Testing

struct SidebarRecoveryTests {
    @Test func acceptsAnIntactBackupWithoutRecreatingDeletedProfiles() {
        var doc = SidebarDocument.fresh()
        #expect(doc.canRecover(deletedProfiles: []))
        let profile = BrowserProfile(id: UUID(), name: "Work")
        doc.spaces[0].profileID = profile.id
        #expect(!doc.canRecover(deletedProfiles: []))
        doc.profiles = [profile]
        // Never opened, or another Mac's: it has no folder here, and nothing deleted it.
        #expect(doc.canRecover(deletedProfiles: []))
        #expect(doc.canRecover(deletedProfiles: ["Profile \(UUID().uuidString)"]))
        #expect(!doc.canRecover(deletedProfiles: [profile.directoryName]))
    }

    /// What an ordinary launch puts right doesn't keep a backup from being offered.
    @Test func acceptsWhatALaunchPutsRight() {
        var doc = SidebarDocument.fresh()
        doc.spaceOrder.insert(UUID(), at: 0)
        #expect(doc.canRecover(deletedProfiles: []))
        doc.spaceOrder = []
        #expect(doc.canRecover(deletedProfiles: []))
        doc.spaces = []
        #expect(!doc.canRecover(deletedProfiles: []))
    }

    /// Every sidebar.json an older Cra left, which today's opens (ModelFixtureTests), is offered.
    @Test func acceptsEveryOlderSidebar() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Model/input")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar") && $0.pathExtension == "json" }
        #expect(files.count > 5)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for file in files {
            let doc = try decoder.decode(SidebarDocument.self, from: Data(contentsOf: file))
            #expect(doc.canRecover(deletedProfiles: []), "\(file.lastPathComponent)")
        }
    }

    @Test func rejectsInvalidSpacesAndContainers() {
        let saved = SidebarDocument.fresh()
        var doc = saved
        doc.version += 1
        #expect(!doc.canRecover(deletedProfiles: []))
        doc = saved
        doc.spaceOrder.append(doc.spaceOrder[0])
        #expect(!doc.canRecover(deletedProfiles: []))
        doc = saved
        doc.spaces[0].todayContainerID = doc.spaces[0].pinnedContainerID
        #expect(!doc.canRecover(deletedProfiles: []))
        doc = saved
        doc.items.removeLast()
        #expect(!doc.canRecover(deletedProfiles: []))
    }

    @Test func rejectsDuplicateIDsAndBrokenLinks() {
        let saved = SidebarDocument.fresh()
        var doc = saved
        doc.items.append(doc.items[0])
        #expect(!doc.canRecover(deletedProfiles: []))
        doc = saved
        doc.items[0].children.append(UUID())
        #expect(!doc.canRecover(deletedProfiles: []))
        doc = saved
        let first = doc.items[0].id
        doc.items[0].children = [first]
        doc.items[0].parentID = first
        #expect(!doc.canRecover(deletedProfiles: []))
    }
}
