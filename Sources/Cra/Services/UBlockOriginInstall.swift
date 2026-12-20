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

    /// uBlock Origin as installed in some profile, nil when it isn't.
    var installed: ExtensionStore.Entry? {
        ExtensionStore.shared.entries.first { $0.extensionID == UBlockOrigin.extensionID }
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
                let message = (error as? Failure)?.message ?? "Couldn’t download uBlock Origin. Check the connection and try again."
                phase = .failed(message)
                CraLog.note("uBlock Origin: not installed: \(error)")
            }
        }
    }

    /// The choice in Settings: uBlock Origin on in every loaded profile it is installed in, or off. Chrome keeps the switch
    /// across launches.
    func setOn(_ on: Bool) {
        guard let entry = installed else { return }
        for profile in ExtensionStore.profileFolders where entry.isInstalled(inProfile: profile) {
            let path = ExtensionStore.profilePath(profile)  // nil: the default profile
            guard CraEngineRuntime.loadState(ofProfile: path) == 2 else { continue }
            let done = CraEngineRuntime.setExtensionEnabled(UBlockOrigin.extensionID, enabled: on, profilePath: path)
            CraLog.note("uBlock Origin: \(on ? "on" : "off") in \(profile)\(done ? "" : " failed")")
        }
        ExtensionStore.shared.reload()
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
            throw Failure("uBlock Origin’s update manifest didn’t name a package from its releases.")
        }
        let data = try await get(package.url)
        guard CrxPackage.extensionID([UInt8](data.prefix(64 << 10))) == UBlockOrigin.extensionID else {
            throw Failure("The downloaded package isn’t uBlock Origin’s.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-ublock-origin", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(package.url.lastPathComponent)
        try data.write(to: file, options: .atomic)
        return file
    }
}
