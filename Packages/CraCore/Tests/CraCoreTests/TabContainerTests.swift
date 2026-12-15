import CraCore
import Foundation
import Testing

/// Tab containers (#1535): a tab's cookies and storage kept apart in a Chromium folder of its own.
struct TabContainerTests {
    let work = TabContainer(name: "Work", color: .orange)
    let bank = TabContainer(name: "Banking", color: .green)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func eachContainerHasItsOwnFolder() {
        #expect(work.directoryName == "Container \(work.id.uuidString)")
        #expect(work.directoryName != bank.directoryName)
        // Never one of the spaces' profile folders, which Cra lists by their "Profile " prefix.
        #expect(!work.directoryName.hasPrefix("Profile "))
        #expect(work.directoryName != "Default")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func containerFoldersAreReKeyedAndDeletedLikeProfiles() {
        // A new keychain key re-encrypts every folder's cookies and passwords; a container's are no exception.
        for name in ["Default", "Profile 1A2B", work.directoryName] { #expect(ChromiumProfileFolder.holdsSiteData(name), "\(name)") }
        for name in ["System Profile", "Guest Profile", "Crashpad", "Local State", "Containers", ""] {
            #expect(!ChromiumProfileFolder.holdsSiteData(name), "\(name)")
        }
        // A removed container's folder goes at the next launch, as a deleted profile's does; Default never.
        #expect(ChromiumProfileFolder.removable(work.directoryName))
        #expect(ChromiumProfileFolder.removable("Profile 1A2B"))
        #expect(!ChromiumProfileFolder.removable("Default"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aTabLoadsInItsContainerWhileTheContainerIsThere() {
        let all = [work, bank]
        #expect(TabContainerRule.container(of: bank.id, in: all) == bank)
        #expect(TabContainerRule.container(of: nil, in: all) == nil)
        // Removed: its tabs go back to the space's profile.
        #expect(TabContainerRule.container(of: bank.id, in: TabContainerRule.removing(bank.id, from: all)) == nil)
        // Incognito keeps its own off-the-record profile.
        #expect(TabContainerRule.container(of: bank.id, in: all, incognito: true) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func linksAndPopupsStayInTheOpenersContainer() {
        #expect(TabContainerRule.inherited(from: work.id, in: [work, bank]) == work.id)
        #expect(TabContainerRule.inherited(from: nil, in: [work, bank]) == nil)
        #expect(TabContainerRule.inherited(from: UUID(), in: [work, bank]) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func startersAreFirefoxsFour() {
        #expect(TabContainer.starters().map(\.name) == ["Personal", "Work", "Banking", "Shopping"])
        #expect(Set(TabContainer.starters().map(\.id)).count == 4)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func theSidebarFileKeepsContainersAndOlderFilesHaveNone() throws {
        var doc = SidebarDocument.fresh()
        #expect(doc.tabContainers == nil)
        var tab = TabData(url: "https://mail.example.com")
        tab.containerID = work.id
        doc.tabContainers = [work]
        let back = try JSONDecoder().decode(SidebarDocument.self, from: JSONEncoder().encode(doc))
        #expect(back.tabContainers == [work])
        let tabBack = try JSONDecoder().decode(TabData.self, from: JSONEncoder().encode(tab))
        #expect(tabBack.containerID == work.id)
        // A file without them (every file before #1535) writes none back.
        let plain = String(data: try JSONEncoder().encode(TabData(url: "https://a.example")), encoding: .utf8) ?? ""
        #expect(!plain.contains("containerID"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aColourFromANewerCraReadsAsBlue() throws {
        let json = #"{"id":"\#(UUID().uuidString)","name":"Travel","color":"teal"}"#
        let c = try JSONDecoder().decode(TabContainer.self, from: Data(json.utf8))
        #expect(c.color == .blue)
        #expect(TabContainer.Color.allCases.allSatisfy { $0.hex.count == 7 && $0.hex.hasPrefix("#") })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func containersAreOnFromTheStart() {
        // Victor, 14 Dec 2026: containers are on by default. A Cra that never touched them lists Firefox's four, the
        // same four every time (Settings and Move to Container ▸ name the same containers), with no folder until used.
        let starters = TabContainer.starters()
        #expect(starters.map(\.name) == ["Personal", "Work", "Banking", "Shopping"])
        #expect(starters == TabContainer.starters())
        #expect(TabContainerRule.shown(saved: nil) == starters)
        // Once the person has their own list, it's theirs, even with every container removed.
        #expect(TabContainerRule.shown(saved: [work]) == [work])
        #expect(TabContainerRule.shown(saved: []) == [])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func theFileHoldsContainersOnlyOnceChanged() {
        // Untouched, sidebar.json stays as before (no tabContainers key), so the fixtures and older Cras read it as
        // they did; a change saves the list, an empty one included, so removed starters don't come back.
        let starters = TabContainer.starters()
        #expect(TabContainerRule.stored(starters, changed: false) == nil)
        #expect(TabContainerRule.stored(starters, changed: true) == starters)
        #expect(TabContainerRule.stored([], changed: true) == [])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func containersHaveAPageInTabsAndLinks() {
        // Victor, 14 Dec 2026: a place of their own in the new Settings. Firefox keeps containers with its tab
        // settings; containers belong to no profile, so not inside each profile's card.
        #expect(SettingsPage.containers.tab == .tabs)
        #expect(SettingsPage.containers.title == "Containers")
        #expect(SettingsSearch.results(for: "container").contains { $0.page == .containers })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aContainersDataClearsWithoutRemovingIt() {
        // The issue asks to clear a container's site data in Settings; Remove alone threw the container away. Clear Data…
        // opens Chrome's Delete browsing data in a tab in the container, which deletes that container's folder's data.
        #expect(TabContainerRule.clearDataPage == "chrome://settings/clearBrowserData")
        #expect(TabContainerRule.clearDataPage == BrowsingDataClear.pageURL)
        // History ticked there leaves Cra's own history alone: it isn't kept per container, so clearing it would empty
        // the command bar of every space. The same dialog outside a container still clears it.
        #expect(!TabContainerRule.clearsCommandBarHistory(inContainer: work))
        #expect(TabContainerRule.clearsCommandBarHistory(inContainer: nil))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aTabAnExtensionOpensFromAContainerStaysInIt() {
        let list = [work, bank]
        // 1Password's popup on a Work tab opens the site's sign-in: it goes in Work, not in a tab of the space's own
        // profile that is already signed in as someone else (Victor 15 Dec 2026).
        #expect(TabContainerRule.forExtensionTab(extensionProfile: "Default", inUse: (work.id, "Default"), in: list) == work.id)
        #expect(TabContainerRule.forExtensionTab(extensionProfile: "Profile A", inUse: (bank.id, "Profile A"), in: list) == bank.id)
        // Not from a tab outside a container, nor from no tab at all.
        #expect(TabContainerRule.forExtensionTab(extensionProfile: "Default", inUse: (nil, "Default"), in: list) == nil)
        #expect(TabContainerRule.forExtensionTab(extensionProfile: "Default", inUse: nil, in: list) == nil)
        // An extension of another profile opens in a space on its own profile (ExtensionPagePlacement), so the tab in use
        // and its container aren't its.
        #expect(TabContainerRule.forExtensionTab(extensionProfile: "Profile B", inUse: (work.id, "Default"), in: list) == nil)
        // Off the record it stays in incognito (ExtensionTabWindow); a removed container is no container.
        #expect(TabContainerRule.forExtensionTab(extensionProfile: nil, inUse: (work.id, "Default"), in: list) == nil)
        #expect(TabContainerRule.forExtensionTab(extensionProfile: "Default", inUse: (work.id, "Default"), in: [bank]) == nil)
        // An extension loaded in every profile runs in Work's own folder too: what it opens from there stays in Work,
        // whatever tab is in use; a removed container's folder is no container.
        #expect(TabContainerRule.forExtensionTab(extensionProfile: work.directoryName, inUse: (nil, "Default"), in: list) == work.id)
        #expect(TabContainerRule.forExtensionTab(extensionProfile: work.directoryName, inUse: nil, in: list) == work.id)
        #expect(TabContainerRule.forExtensionTab(extensionProfile: work.directoryName, inUse: nil, in: [bank]) == nil)
    }
}
