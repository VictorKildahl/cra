import CraCore
import CraEngine
import Foundation
import Observation

/// Settings ▸ Privacy ▸ Ad blocker ▸ uBlock Origin: installs uBlock Origin's own signed package and turns it on or off
/// with the choice (UBlockOrigin, AdBlocker). Cra fetches the package uBlock Origin's update manifest names, from its
/// GitHub releases only, and hands it to Chrome's installer as Install from .crx File… does (#1065): Chrome asks, checks
/// the signature, and from then on updates it from the same manifest. Cra keeps no updater of its own.
@MainActor
@Observable
final class UBlockOriginInstall {
    static let shared = UBlockOriginInstall()

    enum Phase: Equatable {
        case idle, fetching
        case failed(String)
    }

    private(set) var phase: Phase = .idle

    /// A package bigger than this isn't uBlock Origin (1.77.4's is 6 MB).
    private static let maxBytes = 32 << 20

    /// The releases' copy's ID. A scenario's stand-in for it, with the package it installs (CRA_UBLOCK_PACKAGE): only
    /// uBlock Origin's own key can sign one with its ID.
    static let currentID = ProcessInfo.processInfo.environment["CRA_UBLOCK_ID"] ?? UBlockOrigin.extensionID

    /// The old copy's ID. A scenario's stand-in for it: the Web Store no longer has the package to install.
    private static let oldCopyID = ProcessInfo.processInfo.environment["CRA_UBLOCK_OLD_ID"] ?? UBlockOrigin.webStoreID

    /// Replace… was pressed: the old copy goes where the new one arrives.
    private var replacing = false

    /// uBlock Origin as installed in some profile, nil when it isn't.
    var installed: ExtensionStore.Entry? { entry(Self.currentID) }

    /// The Web Store's old copy, nil without it.
    var oldCopy: ExtensionStore.Entry? { entry(Self.oldCopyID) }

    var copies: UBlockOrigin.Copies { UBlockOrigin.copies(current: profiles(installed), old: profiles(oldCopy)) }

    /// The profiles that have both copies.
    var profilesWithBoth: [String] { profiles(installed).intersection(profiles(oldCopy)).sorted() }

    /// The profiles where the copy Replace… asked for has arrived and is on, next to the old one.
    var replacedIn: [String] {
        guard replacing, let installed else { return [] }
        return profilesWithBoth.filter(installed.isEnabled(inProfile:))
    }

    private func entry(_ id: String) -> ExtensionStore.Entry? { ExtensionStore.shared.entries.first { $0.extensionID == id } }

    private func profiles(_ entry: ExtensionStore.Entry?) -> Set<String> {
        guard let entry else { return [] }
        return Set(ExtensionStore.profileFolders.filter(entry.isInstalled(inProfile:)))
    }

    /// Replace… on the old copy: installs the current package as Install… does, and the old copy goes once it is in.
    func replaceOldCopy(using installCrx: @escaping (URL) -> String?) {
        replacing = true
        install(using: installCrx)
    }

    /// Takes the old copy out of `profiles`, with its settings there. A shared one stops being shared with them first, or
    /// Cra would put it back.
    func removeOldCopy(from profiles: [String]) {
        guard let oldCopy else { return }
        replacing = false
        phase = .idle
        let extensions = ExtensionStore.shared
        for profile in profiles {
            if extensions.shares.isShared(oldCopy.extensionID) {
                let id = oldCopy.extensionID
                if extensions.shares.canExclude(id, profile: profile, allProfiles: ExtensionStore.profileFolders) {
                    extensions.setShared(oldCopy, profile: profile, included: false)
                } else {
                    extensions.removeShared(oldCopy)
                }
                continue
            }
            let done = CraEngineRuntime.uninstallExtension(oldCopy.extensionID, profilePath: ExtensionStore.profilePath(profile))
            CraLog.note("uBlock Origin: the Web Store copy \(done ? "removed from" : "could not be removed from") \(profile)")
            if !done { phase = .failed(L10n.tr("Couldn’t remove the old copy. Remove it on the Extensions page.")) }
        }
        extensions.reload()
    }

    /// Fetches the current package and hands it to Chrome's installer (`installCrx`, which asks first).
    func install(using installCrx: @escaping (URL) -> String?) {
        guard phase != .fetching else { return }
        phase = .fetching
        Task {
            do {
                let file = try await Self.download()
                if let why = installCrx(file) { throw Failure(why) }
                phase = .idle
                CraLog.note("uBlock Origin: \(file.lastPathComponent) handed to Chrome's installer")
            } catch {
                let message = (error as? Failure)?.message ?? L10n.tr("Couldn’t download uBlock Origin. Check the connection and try again.")
                phase = .failed(message)
                CraLog.note("uBlock Origin: not installed: \(error)")
            }
        }
    }

    /// The choice in Settings: uBlock Origin on in every loaded profile it is installed in, or off, and never two copies on
    /// (UBlockOrigin.switches). Chrome keeps the switches across launches.
    func choose(_ blocker: AdBlocker) {
        let current = profiles(installed), old = profiles(oldCopy)
        for profile in current.union(old).sorted() {
            let path = ExtensionStore.profilePath(profile)  // nil: the default profile
            guard CraEngineRuntime.loadState(ofProfile: path) == 2 else { continue }
            let switches = UBlockOrigin.switches(for: blocker, hasCurrent: current.contains(profile), hasOld: old.contains(profile))
            for (copy, on) in switches.sorted(by: { $0.key < $1.key }) {
                let id = copy == UBlockOrigin.webStoreID ? Self.oldCopyID : Self.currentID
                let done = CraEngineRuntime.setExtensionEnabled(id, enabled: on, profilePath: path)
                CraLog.note("uBlock Origin: \(id) \(on ? "on" : "off") in \(profile)\(done ? "" : " failed")")
            }
        }
        ExtensionStore.shared.reload()
    }

    /// The package being fetched for the profiles uBlock Origin is shared with: they all wait for the same one.
    private var fetching: Task<URL, Error>?

    /// The current package, for another profile (ExtensionStore.installShared).
    func package() async throws -> URL {
        if let file = ProcessInfo.processInfo.environment["CRA_UBLOCK_PACKAGE"] { return URL(fileURLWithPath: file) }
        let task = fetching ?? Task { try await Self.download() }
        fetching = task
        defer { if fetching == task { fetching = nil } }
        return try await task.value
    }

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpShouldHandleCookies = false
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
        guard data.count <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }

    /// The package the update manifest names, checked to say uBlock Origin's ID, in a file for Chrome's installer.
    private static func download() async throws -> URL {
        let manifest = try await get(UBlockOrigin.updateManifest)
        guard let package = UBlockOrigin.package(updateManifest: String(decoding: manifest, as: UTF8.self)) else {
            throw Failure(L10n.tr("uBlock Origin’s update manifest didn’t name a package from its releases."))
        }
        let data = try await get(package.url)
        guard CrxPackage.extensionID([UInt8](data.prefix(64 << 10))) == UBlockOrigin.extensionID else {
            throw Failure(L10n.tr("The downloaded package isn’t uBlock Origin’s."))
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-ublock-origin", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(package.url.lastPathComponent)
        try data.write(to: file, options: .atomic)
        return file
    }
}
