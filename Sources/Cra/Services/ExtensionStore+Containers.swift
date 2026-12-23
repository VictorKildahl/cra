import CraEngine
import Foundation

/// A tab container's folder has the profiles' extensions, with their data (ContainerExtensions; Discord, Macstein23
/// 15 Dec 2026: 1Password in a container). One folder for every space (Victor, 15 Dec 2026).
extension ExtensionStore {
    nonisolated static var containerRecordFile: URL { AppPaths.file("container-extensions.json") }

    nonisolated static func loadContainerRecord() -> ContainerExtensions {
        guard let data = try? Data(contentsOf: containerRecordFile) else { return ContainerExtensions() }
        return (try? JSONDecoder().decode(ContainerExtensions.self, from: data)) ?? ContainerExtensions()
    }

    func saveContainerRecord(_ next: ContainerExtensions) {
        guard next != containerRecord else { return }
        containerRecord = next
        do {
            if next.isEmpty {
                if FileManager.default.fileExists(atPath: Self.containerRecordFile.path) { try FileManager.default.removeItem(at: Self.containerRecordFile) }
            } else {
                try JSONEncoder().encode(next).write(to: Self.containerRecordFile, options: .atomic)
            }
        } catch { CraLog.note("container extensions: could not save (\(error.localizedDescription))") }
    }

    /// The extensions each profile folder has that Cra can put in a container: the Web Store's, and uBlock Origin.
    var installableIDsByProfile: [String: Set<String>] {
        var byProfile: [String: Set<String>] = [:]
        for e in entries where e.managedByChrome && e.source != nil {
            for p in e.profiles ?? [] { byProfile[p, default: []].insert(e.extensionID) }
        }
        return byProfile
    }

    /// What every container's folder gets: each profile's Web Store extensions, off where every profile has it off.
    var containerWanted: (has: Set<String>, off: Set<String>) {
        let byProfile = installableIDsByProfile
        var off: [String: Set<String>] = [:]
        for e in entries { for p in e.disabledProfiles { off[p, default: []].insert(e.extensionID) } }
        return ContainerExtensions.wanted(profileHas: byProfile, profileOff: off)
    }

    /// Whose chrome.storage each extension uses: the shared ones', and in a container's folder a profile's (Default's
    /// first). Only container folders on disk count.
    func containerStorageHomes(folders: [String]) -> [String: (home: String, profiles: [String])] {
        let base = shares.storageHomes(allProfiles: folders)
        let onDisk = Set((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.chromiumCache.path)) ?? [])
        let containers = folders.filter { ChromiumProfileFolder.isContainer($0) && onDisk.contains($0) }
        guard !containers.isEmpty else { return base }
        let profiles = Self.profileFolders.filter { !ChromiumProfileFolder.isContainer($0) }
        var installedIn: [String: Set<String>] = [:]
        for e in entries { installedIn[e.extensionID, default: []].formUnion(e.profiles ?? Set(profiles)) }
        return ContainerExtensions.storageHomes(base: base, installedIn: installedIn, profiles: profiles, folders: containers)
    }

    /// A loaded container folder gets every profile's Web Store extensions, switched as there, and loses one no profile
    /// has any more that Cra put there. `browser`, a page in that folder, installs on an engine from before #595.
    func reconcileContainer(_ folder: String, using browser: CraBrowser? = nil) {
        guard Self.canShare, !reconcilingContainers, ChromiumProfileFolder.isContainer(folder),
              let live = Self.liveExtensionSettings(inProfile: folder) else { return }
        reconcilingContainers = true
        defer { reconcilingContainers = false }
        // A container folder made since the last push: Chrome keeps its extensions too.
        pushManagedExtensions()
        let has = Self.installedIDs(live)
        let wanted = containerWanted
        let refusals = Self.loadRefusals()
        let plan = containerRecord.plan(container: folder, wanted: wanted.has, wantedOff: wanted.off, containerHas: has,
                                        containerOff: ExtensionImporter.disabledIDs(settings: live),
                                        refused: Set(wanted.has.filter { refusals.isRefused(folder: $0, inProfile: folder) }))
        guard !plan.isEmpty else {
            var next = containerRecord
            next.settle(container: folder, wanted: wanted.has, containerHas: has)
            saveContainerRecord(next)
            return
        }
        let removed = Set(plan.uninstall.filter { uninstallShared($0, profile: folder, using: browser) })
        for id in plan.turnOn + plan.turnOff {
            let on = plan.turnOn.contains(id)
            let ok = CraEngineRuntime.setExtensionEnabled(id, enabled: on, profilePath: Self.profilePath(folder))
            CraLog.note("container extension \(id): \(on ? "on" : "off") in \(folder) as in the profiles\(ok ? "" : " (refused)")")
        }
        for id in plan.install where !sharedAsked.contains("\(folder)/\(id)") {
            CraLog.note("container extension \(id): into \(folder)")
            installShared(id, profile: folder, using: browser)
        }
        var next = containerRecord
        next.settle(container: folder, wanted: wanted.has, containerHas: has.subtracting(removed))
        saveContainerRecord(next)
    }

    /// Every container folder that has loaded, after a change in a profile's extensions.
    func reconcileLoadedContainers() {
        guard !reconcilingContainers else { return }
        let containers = Self.profileFolders.filter(ChromiumProfileFolder.isContainer)
        var next = containerRecord
        // A container that's gone: what Cra put in its folder is no one's to remove now.
        if next.keep(only: Set(containers)) { saveContainerRecord(next) }
        for folder in containers where CraEngineRuntime.loadState(ofProfile: Self.profilePath(folder)) == 2 {
            reconcileContainer(folder)
        }
    }

    /// The container folders --cra-load-extension-profiles names at launch, before the sidebar is read: those on disk.
    /// A container opened for the first time loads an unpacked extension of some profiles from the next launch.
    nonisolated static func containerFoldersForLoadList() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.chromiumCache.path)) ?? [])
            .filter(ChromiumProfileFolder.isContainer).sorted()
    }
}
