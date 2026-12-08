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

    static func test(_ configuration: ProfileNetworkConfiguration, completion: @escaping @MainActor (ProxyConnectionResult) -> Void) throws {
        guard active == nil else { throw ProxyConnectionTestError.alreadyRunning }
        let path = try prepare(configuration)
        let token = UUID()
        active = token

        func finish(_ result: ProxyConnectionResult) {
            guard active == token else { return }
            active = nil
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

    private static var testProfile: URL {
        AppPaths.supportDir.appendingPathComponent(".proxy-connection-test", isDirectory: true)
    }

    private static func prepare(_ configuration: ProfileNetworkConfiguration) throws -> String {
        let url = testProfile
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
