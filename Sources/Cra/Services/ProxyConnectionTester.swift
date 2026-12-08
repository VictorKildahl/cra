import CraCEF
import CraCore
import Foundation

enum ProxyConnectionTestError: Error {
    case alreadyRunning
    case profileSetupFailed
}

/// One explicit proxy test at a time. The test uses a dedicated hidden Chromium profile rather
/// than the profile being edited, so trying an unsaved endpoint never changes an active profile.
@MainActor
enum ProxyConnectionTester {
    static let endpoint = "https://api.ipify.org?format=json"
    private static var active: UUID?
    private static var activeProfilePath: String?
    private static var temporaryAccount: String?

    static func test(_ configuration: ProfileNetworkConfiguration, profileKey: String, password: String?, completion: @escaping @MainActor (ProxyConnectionResult) -> Void) throws {
        guard active == nil else { throw ProxyConnectionTestError.alreadyRunning }
        let path = try prepare(configuration, profileKey: profileKey)
        // An app build can temporarily meet an engine predating this bridge while a contributor
        // builds one side before the other; without the method the test still runs, but answers 407.
        if let password, !password.isEmpty,
           let account = ProxyCredentialKey.account(profileKey: profileKey, configuration: configuration),
           CraCEFRuntime.responds(to: #selector(CraCEFRuntime.setTemporaryProxyCredential(_:password:))) {
            CraCEFRuntime.setTemporaryProxyCredential(account, password: password)
            temporaryAccount = account
        }
        let token = UUID()
        active = token
        activeProfilePath = path

        func finish(_ result: ProxyConnectionResult) {
            guard active == token else { return }
            active = nil
            activeProfilePath = nil
            if let account = temporaryAccount {
                temporaryAccount = nil
                CraCEFRuntime.clearTemporaryProxyCredential(account)
            }
            completion(result)
        }

        CraCEFRuntime.fetchURL(endpoint, headers: ["Accept": "application/json,text/plain"], profilePath: path) { status, _, _, body in
            MainActor.assumeIsolated {
                finish(ProxyConnectionResult.completed(status: status, body: body))
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(25))
            finish(.unreachable)
        }
    }

    /// User cancellation is logical in Swift and physical where the engine exposes fetch
    /// cancellation: the completion is ignored, the ephemeral credential is cleared immediately,
    /// and Chromium drops the hidden profile's unanswered request.
    static func cancel() {
        guard active != nil else { return }
        active = nil
        if let path = activeProfilePath {
            activeProfilePath = nil
            if CraCEFRuntime.responds(to: #selector(CraCEFRuntime.cancelFetches(forProfile:))) {
                CraCEFRuntime.cancelFetches(forProfile: path)
            }
        }
        if let account = temporaryAccount {
            temporaryAccount = nil
            CraCEFRuntime.clearTemporaryProxyCredential(account)
        }
    }

    private static func testProfile(profileKey: String) -> URL {
        AppPaths.chromiumCache.appendingPathComponent(ProxyConnectionTestProfile.directoryName(profileKey: profileKey), isDirectory: true)
    }

    private static func prepare(_ configuration: ProfileNetworkConfiguration, profileKey: String) throws -> String {
        let url = testProfile(profileKey: profileKey)
        let path = url.path
        if CraCEFRuntime.loadState(ofProfile: path) == 2 {
            let desired = configuration.chromiumPreferenceJSON
            if CraCEFRuntime.preference("proxy", forProfile: path) != desired,
               !CraCEFRuntime.setPreference("proxy", json: desired, forProfile: path) {
                throw ProxyConnectionTestError.profileSetupFailed
            }
            return path
        }

        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let proxy = try JSONSerialization.jsonObject(with: Data(configuration.chromiumPreferenceJSON.utf8))
        let root = try JSONSerialization.data(withJSONObject: ["proxy": proxy], options: [.sortedKeys])
        try root.write(to: url.appendingPathComponent("Preferences"), options: .atomic)
        return path
    }
}
