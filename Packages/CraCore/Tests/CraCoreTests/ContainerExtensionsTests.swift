import CraCore
import Foundation
import Testing

/// A tab container has the spaces' profiles' extensions and their data (Discord, Macstein23 15 Dec 2026: 1Password in a
/// container), in one folder for every space, so its logins are the same in each (Victor, 15 Dec 2026).
struct ContainerExtensionsTests {
    let work = TabContainer(name: "Work", color: .orange)
    let bank = TabContainer(name: "Banking", color: .green)
    let hobbies = "Profile 1A2B3C4D-0000-4000-8000-000000000001"

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aContainerIsOneFolderForEverySpace() {
        // The folder containers had in 1.0, whatever the space's profile, so its cookies and logins stay.
        #expect(work.directoryName == "Container \(work.id.uuidString)")
        #expect(ChromiumProfileFolder.isContainer(work.directoryName) && ChromiumProfileFolder.isContainer(bank.directoryName))
        for name in ["Default", hobbies, "Container nope", "Container \(work.id.uuidString) \(hobbies)", "Container \(work.id.uuidString)x"] {
            #expect(!ChromiumProfileFolder.isContainer(name), "\(name)")
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aContainerGetsEveryProfilesExtensionsOffOnlyWhereAllHaveItOff() {
        // 1Password (op) in both profiles, off in Hobbies only; uBlock (ub) in Hobbies only, off there; Grammarly (gr) in Default.
        let wanted = ContainerExtensions.wanted(profileHas: ["Default": ["op", "gr"], hobbies: ["op", "ub"]],
                                                profileOff: ["Default": ["unrelated"], hobbies: ["op", "ub"]])
        #expect(wanted.has == ["op", "ub", "gr"])
        #expect(wanted.off == ["ub"], "on where any profile that has it has it on")
        #expect(ContainerExtensions.wanted(profileHas: [:], profileOff: [:]).has.isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aContainerFollowsTheProfilesExtensionsAndKeepsItsOwn() {
        let folder = work.directoryName
        var record = ContainerExtensions()
        // 1Password (op) and uBlock (ub) wanted, uBlock off: both installed in the container, nothing to switch yet.
        var plan = record.plan(container: folder, wanted: ["op", "ub"], wantedOff: ["ub"], containerHas: [], containerOff: [])
        #expect(plan == .init(install: ["op", "ub"]))
        // Installed (on, as a new install is): uBlock turns off; an extension added in the container stays.
        plan = record.plan(container: folder, wanted: ["op", "ub"], wantedOff: ["ub"], containerHas: ["op", "ub", "own"], containerOff: [])
        #expect(plan == .init(turnOff: ["ub"]))
        let changed = record.settle(container: folder, wanted: ["op", "ub"], containerHas: ["op", "ub", "own"])
        #expect(changed)
        #expect(record.installed == [folder: ["op", "ub"]])
        // Turned on in a profile: on in the container.
        plan = record.plan(container: folder, wanted: ["op", "ub"], wantedOff: [], containerHas: ["op", "ub", "own"], containerOff: ["ub"])
        #expect(plan == .init(turnOn: ["ub"]))
        // Gone from every profile: it leaves the container; the container's own stays, as does one the store refused.
        plan = record.plan(container: folder, wanted: ["ub", "new"], wantedOff: [], containerHas: ["op", "ub", "own"], containerOff: [],
                           refused: ["new"])
        #expect(plan == .init(uninstall: ["op"]))
        // Not removed yet (the folder hadn't loaded): still owed. Removed: forgotten.
        record.settle(container: folder, wanted: ["ub"], containerHas: ["op", "ub", "own"])
        #expect(record.installed == [folder: ["op", "ub"]])
        record.settle(container: folder, wanted: ["ub"], containerHas: ["ub", "own"])
        #expect(record.installed == [folder: ["ub"]])
        // A container deleted: its folder is forgotten.
        let forgot = record.keep(only: [])
        #expect(forgot)
        #expect(record.isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func chromeKeepsAContainersExtensionsInstalledThere() {
        let managed = ContainerExtensions.managedIDs(base: ["Default": ["shared"]], wanted: ["op", "ub"],
                                                     folders: ["Default", hobbies, work.directoryName, bank.directoryName])
        #expect(managed == ["Default": ["shared"], work.directoryName: ["op", "ub"], bank.directoryName: ["op", "ub"]])
        #expect(ContainerExtensions.managedIDs(base: ["Default": ["shared"]], wanted: [], folders: [work.directoryName]) == ["Default": ["shared"]])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func aContainersExtensionsUseAProfilesData() {
        let containers = [work.directoryName, bank.directoryName]
        let profiles = ["Default", hobbies]
        // 1Password in Hobbies only: every container uses Hobbies' data, so it is signed in there, in every space.
        var homes = ContainerExtensions.storageHomes(base: [:], installedIn: ["op": [hobbies]], profiles: profiles, folders: ["Default", hobbies] + containers)
        #expect(homes["op"]! == (hobbies, ([hobbies] + containers).sorted()))
        // Installed apart in both: Default's account.
        homes = ContainerExtensions.storageHomes(base: [:], installedIn: ["op": ["Default", hobbies]], profiles: profiles, folders: containers)
        #expect(homes["op"]! == ("Default", (["Default"] + containers).sorted()))
        // Shared from Hobbies with Default: the containers join the share and use Hobbies'.
        homes = ContainerExtensions.storageHomes(base: ["op": (hobbies, ["Default", hobbies])], installedIn: ["op": ["Default", hobbies]],
                                                 profiles: profiles, folders: containers)
        #expect(homes["op"]! == (hobbies, (["Default", hobbies] + containers).sorted()))
        // No containers: as before.
        #expect(ContainerExtensions.storageHomes(base: [:], installedIn: ["op": ["Default"]], profiles: profiles, folders: profiles).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func anUnpackedExtensionOfSomeProfilesLoadsInTheContainers() {
        let scopes = ExtensionProfiles(folders: ["one": ["Default"], "two": [hobbies], "none": []])
        #expect(scopes.commandLineValue(forFolders: ["one", "two", "none", "all"], containers: [work.directoryName])
                == [["Default", work.directoryName], [hobbies, work.directoryName], [], ["*"]]
                .map { $0.sorted().joined(separator: "|") }.joined(separator: ","))
        #expect(scopes.commandLineValue(forFolders: ["one"]) == "Default")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1535"))
    func theRecordReadsWhatItWrites() throws {
        let record = ContainerExtensions(installed: [work.directoryName: ["op"]])
        let data = try JSONEncoder().encode(record)
        #expect(try JSONDecoder().decode(ContainerExtensions.self, from: data) == record)
        #expect(try JSONDecoder().decode(ContainerExtensions.self, from: Data("{}".utf8)).isEmpty)
    }
}
