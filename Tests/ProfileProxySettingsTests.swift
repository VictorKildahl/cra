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
        unmanagedExtensionControlIsVisibleCase()
        try externallyManagedWebRTCProtectionIsVisibleCase()
        try externallyChangedBrowserDefaultIsVisibleCase()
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
        expect(CraCEFRuntime.preference("proxy", forProfile: nil) == #"{"mode":"system"}"#,
               "the initial browser-default state reads as Chromium's system proxy preference")

        let proxy = try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080)
        try ProfileNetworkStore.shared.saveProxy(profileID: nil, configuration: proxy, password: nil)
        expect(ProfileProxySettings.applyBeforeInitialLoad(profileID: nil, path: nil),
               "the managed profile holds its first load while preferences are applied")
        expect(CraCEFRuntime.preference("proxy", forProfile: nil) == proxy.chromiumPreferenceJSON,
               "the fixed proxy reaches the profile preference")

        try ProfileNetworkStore.shared.clearProxy(profileID: nil)
        expect(ProfileProxySettings.applyBeforeInitialLoad(profileID: nil, path: nil),
               "the managed profile holds its first load while preferences are applied")
        expect(CraCEFRuntime.preference("proxy", forProfile: nil) == #"{"mode":"system"}"#,
               "clearing the proxy after one was active resets the profile preference again")
        expect(CraCEFRuntime.preference("webrtc.ip_handling_policy", forProfile: nil) == nil,
               "clearing it also restores the WebRTC routing default")
    }

    /// A profile Cra does not manage must not look like a guaranteed direct/browser-default
    /// connection when one of its extensions controls Chromium's proxy preference.
    @MainActor
    private static func unmanagedExtensionControlIsVisibleCase() {
        let profileID = UUID()
        let directory = BrowserProfile(id: profileID, name: "Work").directoryName
        let path = AppPaths.chromiumCache.appendingPathComponent(directory, isDirectory: true).path
        CraCEFRuntime.profileLoadStates[path] = 2
        ExtensionStore.shared.proxyControllers[directory] = [ExtensionStore.Entry(extensionID: "proxy-extension")]
        let sidebar = SidebarStore()
        sidebar.profiles = [BrowserProfile(id: profileID, name: "Work")]

        ProfileProxySettings.apply(store: sidebar)

        expect(ProfileNetworkStore.shared.proxyStatus(for: profileID) == .controlledByExtension("proxy-extension"),
               "extension control is visible even when Cra has no user-entered proxy")
        ExtensionStore.shared.proxyControllers.removeAll()
    }


    /// A proxy can be active while policy blocks Cra's WebRTC direct-IP protection. Settings must
    /// expose that combination instead of silently implying the leak prevention is in effect.
    @MainActor
    private static func externallyManagedWebRTCProtectionIsVisibleCase() throws {
        let profileID = UUID()
        let directory = BrowserProfile(id: profileID, name: "WebRTC").directoryName
        let path = AppPaths.chromiumCache.appendingPathComponent(directory, isDirectory: true).path
        CraCEFRuntime.profileLoadStates[path] = 2
        let proxy = try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080)
        try ProfileNetworkStore.shared.saveProxy(profileID: profileID, configuration: proxy, password: nil)
        CraCEFRuntime.refusedPreferences.insert("webrtc.ip_handling_policy")
        let sidebar = SidebarStore()
        sidebar.profiles = [BrowserProfile(id: profileID, name: "WebRTC")]

        ProfileProxySettings.apply(store: sidebar)

        expect(ProfileNetworkStore.shared.proxyStatus(for: profileID) == .activeWithWebRTCRisk(proxy.logSummary),
               "externally blocked WebRTC protection is visible beside the active proxy")
        CraCEFRuntime.refusedPreferences.removeAll()
    }

    /// Browser Default is an effective-state report, not a memory of Cra's last write. If another
    /// controller subsequently puts a fixed proxy into the profile preference, Settings must stop
    /// claiming the profile is on the browser default.
    @MainActor
    private static func externallyChangedBrowserDefaultIsVisibleCase() throws {
        let profileID = UUID()
        let directory = BrowserProfile(id: profileID, name: "External").directoryName
        let path = AppPaths.chromiumCache.appendingPathComponent(directory, isDirectory: true).path
        CraCEFRuntime.profileLoadStates[path] = 2
        try ProfileNetworkStore.shared.clearProxy(profileID: profileID)
        let sidebar = SidebarStore()
        sidebar.profiles = [BrowserProfile(id: profileID, name: "External")]

        ProfileProxySettings.apply(store: sidebar)
        expect(ProfileNetworkStore.shared.proxyStatus(for: profileID) == .browserDefault,
               "the explicit browser-default state starts as browser default")

        let proxy = try ProfileNetworkConfiguration(scheme: .http, host: "other.example.com", port: 8080)
        _ = CraCEFRuntime.setPreference("proxy", json: proxy.chromiumPreferenceJSON, forProfile: path)
        ProfileProxySettings.apply(store: sidebar)

        expect(ProfileNetworkStore.shared.proxyStatus(for: profileID) == .controlledExternally,
               "an externally rewritten proxy preference is not reported as browser default")
        try? ProfileNetworkStore.shared.removeProfile(profileID)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
