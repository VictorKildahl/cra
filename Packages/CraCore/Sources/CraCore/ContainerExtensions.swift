import Foundation

/// container-extensions.json: a tab container has the extensions of the spaces' profiles (Discord, Macstein23 15 Dec
/// 2026: "is there a way to get containers to still use the spaces extensions? I am an avid 1Password user"). A
/// container has one Chromium folder for every space, so its logins are the same whatever the space's profile (Victor,
/// 15 Dec 2026). In it Cra installs every Web Store extension a profile has, keeps them installed (Cra's management
/// policy), turns each off only where every profile that has it has it off, and points their chrome.storage at one
/// profile's: Default's when Default has it, else the first profile's that does. So 1Password is signed in and set up
/// there already. Sites' cookies and logins stay the container's own.
///
/// `{"installed": {"Container <id>": ["<extension id>"]}}`: what Cra put in each container folder because a profile
/// had it. Only those leave the container when no profile has one any more; an extension the person added in a
/// container tab themselves stays.
public struct ContainerExtensions: Codable, Equatable, Sendable {
    /// By container folder: the extensions Cra keeps there for its profile.
    public var installed: [String: [String]]

    public init(installed: [String: [String]] = [:]) {
        self.installed = installed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        installed = try c.decodeIfPresent([String: [String]].self, forKey: .installed) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case installed }

    public var isEmpty: Bool { installed.isEmpty }

    public struct Plan: Equatable, Sendable {
        public var install: [String]
        public var uninstall: [String]
        public var turnOn: [String]
        public var turnOff: [String]

        public init(install: [String] = [], uninstall: [String] = [], turnOn: [String] = [], turnOff: [String] = []) {
            self.install = install
            self.uninstall = uninstall
            self.turnOn = turnOn
            self.turnOff = turnOff
        }

        public var isEmpty: Bool { install.isEmpty && uninstall.isEmpty && turnOn.isEmpty && turnOff.isEmpty }
    }

    /// The extensions a container gets from the profiles: every Web Store extension one has (`profileHas`, by profile
    /// folder), off only when every profile that has it has it off (`profileOff`).
    public static func wanted(profileHas: [String: Set<String>], profileOff: [String: Set<String>]) -> (has: Set<String>, off: Set<String>) {
        let has = profileHas.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let off = has.filter { id in profileHas.allSatisfy { p, ids in !ids.contains(id) || profileOff[p]?.contains(id) == true } }
        return (has, off)
    }

    /// What a loaded container folder needs. `wanted`: the extensions it gets from the profiles, `wantedOff` the ones
    /// off there (`wanted(profileHas:profileOff:)`); `containerHas`: every extension the folder holds, `containerOff`
    /// those turned off there; `refused`: ones the store already said no to in this folder (#491).
    public func plan(container folder: String, wanted: Set<String>, wantedOff: Set<String>,
                     containerHas: Set<String>, containerOff: Set<String>, refused: Set<String> = []) -> Plan {
        let both = wanted.intersection(containerHas)
        return Plan(install: wanted.subtracting(containerHas).subtracting(refused).sorted(),
                    uninstall: Set(installed[folder] ?? []).intersection(containerHas).subtracting(wanted).sorted(),
                    turnOn: both.intersection(containerOff).subtracting(wantedOff).sorted(),
                    turnOff: both.intersection(wantedOff).subtracting(containerOff).sorted())
    }

    /// Notes what `folder` holds of the profiles' now. One owed a removal that didn't happen stays noted, so it goes
    /// once the folder has loaded; one the folder no longer holds is forgotten. True when anything changed.
    @discardableResult
    public mutating func settle(container folder: String, wanted: Set<String>, containerHas: Set<String>) -> Bool {
        let before = installed
        let kept = Set(installed[folder] ?? []).union(wanted).intersection(containerHas)
        installed[folder] = kept.isEmpty ? nil : kept.sorted()
        return installed != before
    }

    /// A container folder that is gone (its container deleted) is forgotten. True when anything changed.
    @discardableResult
    public mutating func keep(only folders: Set<String>) -> Bool {
        let before = installed
        installed = installed.filter { folders.contains($0.key) }
        return installed != before
    }

    /// The extensions Chrome keeps installed in each folder (CraEngineRuntime.setManagedExtensionIDs): `base`, the shared
    /// extensions by folder (SharedExtensions.managedIDs), and in each container folder among `folders` what it gets
    /// from the profiles (`wanted`).
    public static func managedIDs(base: [String: [String]], wanted: Set<String>, folders: [String]) -> [String: [String]] {
        var byFolder = base
        guard !wanted.isEmpty else { return byFolder }
        for folder in folders where ChromiumProfileFolder.isContainer(folder) {
            byFolder[folder] = Array(Set(byFolder[folder] ?? []).union(wanted)).sorted()
        }
        return byFolder
    }

    /// Whose chrome.storage each extension uses (CraEngineRuntime.setSharedExtensionStorage): `base`, the shared ones
    /// (SharedExtensions.storageHomes), with the container folders among `folders` added. A shared extension's
    /// containers use its home's data; one nobody shared uses the first of `profiles` (Default first) that has it, so
    /// with 1Password installed apart in two profiles the containers are signed in as Default's. `installedIn`: the
    /// profile folders each extension is installed in.
    public static func storageHomes(base: [String: (home: String, profiles: [String])], installedIn: [String: Set<String>],
                                    profiles: [String], folders: [String]) -> [String: (home: String, profiles: [String])] {
        var homes = base
        let containers = folders.filter(ChromiumProfileFolder.isContainer)
        guard !containers.isEmpty else { return homes }
        for (id, inProfiles) in installedIn where !inProfiles.isEmpty {
            if let shared = base[id] {
                homes[id] = (shared.home, Array(Set(shared.profiles + containers)).sorted())
            } else if let home = profiles.first(where: inProfiles.contains) {
                homes[id] = (home, ([home] + containers).sorted())
            }
        }
        return homes
    }
}
