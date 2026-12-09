import Foundation

/// The production network-settings store on a throwaway data folder, with real login-Keychain
/// items under random profile keys. This covers the persistence and credential lifecycle that
/// CraCore's pure protocol tests cannot reach; every item it makes is deleted before exit.
@main
enum ProfileNetworkStoreTests {
    private static var checks = 0

    @MainActor
    static func main() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-profile-network-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        setenv("CRA_DATA_DIR", data.path, 1)

        try independentProfilesRoundTrip()
        try credentialLifecycle()
        print("Profile network store: \(checks) checks passed")
    }

    /// Three profile keys keep independent settings in one local file: the default profile and
    /// two numbered profiles correspond to the required direct/HTTP/SOCKS isolation shape.
    @MainActor
    private static func independentProfilesRoundTrip() throws {
        let name = "test-profile-network-independent.json"
        let store = ProfileNetworkStore(file: JSONStore(name))
        let first = UUID()
        let second = UUID()
        let direct = try ProfileNetworkConfiguration(scheme: .http, host: "192.0.2.10", port: 18081)
        let http = try ProfileNetworkConfiguration(scheme: .http, host: "192.0.2.11", port: 18082)
        let socks = try ProfileNetworkConfiguration(scheme: .socks5, host: "192.0.2.12", port: 11080)
        let emulation = try ProfileEmulationConfiguration(timezoneID: "Europe/Paris")

        try store.saveProxy(profileID: nil, configuration: direct, password: nil)
        try store.saveProxy(profileID: first, configuration: http, password: nil)
        try store.saveProxy(profileID: second, configuration: socks, password: nil)
        store.saveEmulation(profileID: first, configuration: emulation)

        expect(store.proxy(for: nil) == direct, "the default profile keeps its own proxy")
        expect(store.proxy(for: first) == http, "the first numbered profile keeps a different HTTP proxy")
        expect(store.proxy(for: second) == socks, "the second numbered profile keeps a different SOCKS proxy")
        expect(store.emulation(for: first) == emulation, "emulation persists beside proxy settings")
        expect(store.emulation(for: second) == nil, "emulation does not leak into another profile")
        expect(store.managesProxy(for: nil) && store.managesProxy(for: first) && store.managesProxy(for: second),
               "all three profiles are independently managed")

        let emulationOnly = UUID()
        store.saveEmulation(profileID: emulationOnly, configuration: emulation)
        expect(!store.managesProxy(for: emulationOnly), "saving emulation alone does not take over a profile's proxy")

        let reloaded = ProfileNetworkStore(file: JSONStore(name))
        expect(reloaded.proxy(for: nil) == direct && reloaded.proxy(for: first) == http && reloaded.proxy(for: second) == socks,
               "a relaunch reads each profile's own proxy back")
        expect(reloaded.emulation(for: first) == emulation, "a relaunch reads emulation back")
    }

    @MainActor
    private static func credentialLifecycle() throws {
        let name = "test-profile-network-credentials.json"
        let file = JSONStore<[String: ProfileNetworkSettings]>(name)
        let store = ProfileNetworkStore(file: file)
        let profile = UUID()
        let secret = "test-secret-\(UUID().uuidString)"
        let config = try ProfileNetworkConfiguration(scheme: .https, host: "192.0.2.20", port: 18443, username: "alice/test")
        let account = ProxyCredentialKey.account(profileKey: ProxyCredentialKey.profileKey(profile), configuration: config)
        expect(account != nil, "a slash-containing username still has one stable credential account")
        defer { if let account { try? KeychainProxyCredentials.delete(account: account) } }

        try store.saveProxy(profileID: profile, configuration: config, password: secret)
        expect(store.password(profileID: profile, configuration: config) == secret, "the exact account returns its password")
        let json = try String(contentsOf: file.url, encoding: .utf8)
        expect(!json.contains(secret), "the persisted profile JSON never contains the password")
        expect(json.contains("alice"), "non-secret endpoint metadata can persist for editing")

        try store.clearProxy(profileID: profile)
        expect(store.managesProxy(for: profile), "clearing the proxy keeps an explicit browser-default record")
        expect(store.proxy(for: profile) == nil, "clearing removes the fixed-server configuration")
        if let account {
            let removed = try !KeychainProxyCredentials.has(account: account)
            expect(removed, "clearing removes the password from the Keychain")
        }

        try store.saveProxy(profileID: profile, configuration: config, password: secret)
        store.removeProfile(profile)
        expect(!store.managesProxy(for: profile), "deleting a profile removes its network record")
        if let account {
            let removed = try !KeychainProxyCredentials.has(account: account)
            expect(removed, "deleting a profile removes its proxy password")
        }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
    }
}
