import AppKit
import CraCEF
import CraCore

/// The production per-profile preference writer against the deterministic bridge and a throwaway
/// network store: no Chromium and no real profile directory.
@main
enum ProfileProxySettingsTests {
    private static var checks = 0

    @MainActor
    static func main() throws {
        try clearingAfterACustomProxyResetsChromiumCase()
        print("Profile proxy settings: \(checks) checks passed")
    }

    /// Saving browser default, then a fixed proxy, then browser default again must reset the
    /// profile preference each time. Remembering the first successful reset cannot suppress the
    /// later one, or Chromium keeps the custom proxy while Cra reports browser default.
    @MainActor
    private static func clearingAfterACustomProxyResetsChromiumCase() throws {
        CraCEFRuntime.profileLoadStates["Default"] = 2
        try ProfileNetworkStore.shared.clearProxy(profileID: nil)
        expect(ProfileProxySettings.applyBeforeInitialLoad(profileID: nil, path: nil),
               "the managed profile holds its first load while preferences are applied")
        expect(CraCEFRuntime.preference("proxy", forProfile: nil) == nil,
               "the initial browser-default state has no fixed proxy preference")

        let proxy = try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080)
        try ProfileNetworkStore.shared.saveProxy(profileID: nil, configuration: proxy, password: nil)
        expect(ProfileProxySettings.applyBeforeInitialLoad(profileID: nil, path: nil),
               "the managed profile holds its first load while preferences are applied")
        expect(CraCEFRuntime.preference("proxy", forProfile: nil) == proxy.chromiumPreferenceJSON,
               "the fixed proxy reaches the profile preference")

        try ProfileNetworkStore.shared.clearProxy(profileID: nil)
        expect(ProfileProxySettings.applyBeforeInitialLoad(profileID: nil, path: nil),
               "the managed profile holds its first load while preferences are applied")
        expect(CraCEFRuntime.preference("proxy", forProfile: nil) == nil,
               "clearing the proxy after one was active resets the profile preference again")
        expect(CraCEFRuntime.preference("webrtc.ip_handling_policy", forProfile: nil) == nil,
               "clearing it also restores the WebRTC routing default")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
