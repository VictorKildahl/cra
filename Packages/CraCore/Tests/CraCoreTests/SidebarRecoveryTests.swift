import CraCore
import Foundation
import Testing

struct SidebarRecoveryTests {
    @Test func acceptsAnIntactBackupWithoutRecreatingDeletedProfiles() {
        var doc = SidebarDocument.fresh()
        #expect(doc.canRecover(existingFolders: []))
        let profile = BrowserProfile(id: UUID(), name: "Work")
        doc.spaces[0].profileID = profile.id
        #expect(!doc.canRecover(existingFolders: []))
        doc.profiles = [profile]
        #expect(!doc.canRecover(existingFolders: []))
        #expect(doc.canRecover(existingFolders: [profile.directoryName]))
    }

    @Test func rejectsInvalidSpacesAndContainers() {
        let saved = SidebarDocument.fresh()
        var doc = saved
        doc.version += 1
        #expect(!doc.canRecover(existingFolders: []))
        doc = saved
        doc.spaceOrder.append(doc.spaceOrder[0])
        #expect(!doc.canRecover(existingFolders: []))
        doc = saved
        doc.spaces[0].todayContainerID = doc.spaces[0].pinnedContainerID
        #expect(!doc.canRecover(existingFolders: []))
        doc = saved
        doc.items.removeLast()
        #expect(!doc.canRecover(existingFolders: []))
    }

    @Test func rejectsDuplicateIDsAndBrokenLinks() {
        let saved = SidebarDocument.fresh()
        var doc = saved
        doc.items.append(doc.items[0])
        #expect(!doc.canRecover(existingFolders: []))
        doc = saved
        doc.items[0].children.append(UUID())
        #expect(!doc.canRecover(existingFolders: []))
        doc = saved
        let first = doc.items[0].id
        doc.items[0].children = [first]
        doc.items[0].parentID = first
        #expect(!doc.canRecover(existingFolders: []))
    }
}
