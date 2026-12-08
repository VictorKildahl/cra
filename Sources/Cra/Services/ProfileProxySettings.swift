import CraCEF
import CraCore
import Foundation

/// Writes each managed profile's fixed-server proxy into that Chromium profile's own `proxy`
/// preference. No command-line flag or process-wide network setting is involved; unmanaged
/// profiles, including every profile that existed before this feature, are left exactly as they were.
@MainActor
enum ProfileProxySettings {
    private static let pref = "proxy"
    private static let webRTCPref = "webrtc.ip_handling_policy"
    private static var listening = false
    private static var resetDone: Set<String> = []
    private static var webRTCResetDone: Set<String> = []

    static func apply(store: SidebarStore) {
        apply(store: store, networks: .shared)
    }

    static func apply(store: SidebarStore, networks: ProfileNetworkStore) {
        if !listening {
            listening = true
            ProfileLoads.add { [weak store] path in
                guard let store else { return }
                apply(store: store, networks: networks)
                _ = path
            }
        }
        applyOne(profileID: nil, path: nil, directoryName: "Default", networks: networks)
        for profile in store.profiles {
            let path = AppPaths.chromiumCache.appendingPathComponent(profile.directoryName, isDirectory: true).path
            applyOne(profileID: profile.id, path: path, directoryName: profile.directoryName, networks: networks)
        }
    }

    /// Writes this profile's network preferences synchronously once Chromium has loaded it. Returning
    /// true means the profile is managed, so a caller creating its first page can hold that page's
    /// initial navigation until these preferences are in place.
    @discardableResult
    static func applyBeforeInitialLoad(profileID: UUID?, path: String?) -> Bool {
        guard ProfileNetworkStore.shared.managesProxy(for: profileID) else { return false }
        let directoryName = path.flatMap { URL(fileURLWithPath: $0).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "Default"
        applyOne(profileID: profileID, path: path, directoryName: directoryName, networks: .shared)
        return true
    }

    private static func applyOne(profileID: UUID?, path: String?, directoryName: String, networks: ProfileNetworkStore) {
        let profileKey = ProfileNetworkStore.key(for: profileID)
        let controllers = ExtensionStore.shared.proxyControllers[directoryName] ?? []
        guard networks.managesProxy(for: profileID) else {
            // Cra must not present an unmanaged profile as guaranteed direct/browser-default when
            // one of its extensions already owns Chromium's effective proxy preference.
            if let controller = controllers.first {
                networks.noteProxyStatus(.controlledByExtension(controller.extensionID), profileKey: profileKey)
            } else {
                networks.noteProxyStatus(.unmanaged, profileKey: profileKey)
            }
            return
        }
        guard CraCEFRuntime.loadState(ofProfile: path) == 2 else {
            networks.noteProxyStatus(.notLoaded, profileKey: profileKey)
            return
        }

        if let proxy = networks.proxy(for: profileID) {
            // A browser-default reset only stays done while the profile remains in that state;
            // once a fixed proxy is configured, clearing it later must reset Chromium again.
            resetDone.remove(path ?? "Default")
            let desired = proxy.chromiumPreferenceJSON
            var writeRefused = false
            if !same(CraCEFRuntime.preference(pref, forProfile: path), desired) {
                let ok = CraCEFRuntime.setPreference(pref, json: desired, forProfile: path)
                writeRefused = !ok
                CraLog.note("profile proxy \(proxy.logSummary) in \(directoryName): \(ok ? "set" : "refused")")
            }
            let effective = CraCEFRuntime.preference(pref, forProfile: path)
            if let controller = controllers.first {
                networks.noteProxyStatus(.controlledByExtension(controller.extensionID), profileKey: profileKey)
            } else if writeRefused || !same(effective, desired) {
                networks.noteProxyStatus(.controlledExternally, profileKey: profileKey)
            } else {
                let policyJSON = "\"" + proxy.webRTCIPHandlingPolicy + "\""
                var webRTCProtected = same(CraCEFRuntime.preference(webRTCPref, forProfile: path), policyJSON)
                if !webRTCProtected {
                    let policySet = CraCEFRuntime.setPreference(webRTCPref, json: policyJSON, forProfile: path)
                    webRTCProtected = policySet && same(CraCEFRuntime.preference(webRTCPref, forProfile: path), policyJSON)
                    CraLog.note("profile WebRTC IP handling in \(directoryName): \(policySet ? "non-proxied UDP disabled" : "refused")")
                }
                webRTCResetDone.remove(path ?? "Default")
                networks.noteProxyStatus(webRTCProtected ? .active(proxy.logSummary) : .activeWithWebRTCRisk(proxy.logSummary), profileKey: profileKey)
            }
        } else {
            var resetRefused = false
            let resetKey = path ?? "Default"
            if !resetDone.contains(resetKey) {
                resetDone.insert(resetKey)
                resetRefused = !CraCEFRuntime.resetPreference(pref, forProfile: path)
                if resetRefused {
                    // An extension or policy can make the first reset impossible and later yield; do not
                    // remember that failed attempt as if the browser-default state had been restored.
                    resetDone.remove(resetKey)
                } else {
                    CraLog.note("profile proxy in \(directoryName): browser default")
                }
            }
            if !webRTCResetDone.contains(resetKey) {
                webRTCResetDone.insert(resetKey)
                if CraCEFRuntime.resetPreference(webRTCPref, forProfile: path) {
                    CraLog.note("profile WebRTC IP handling in \(directoryName): browser default")
                } else {
                    webRTCResetDone.remove(resetKey)
                }
            }
            if let controller = controllers.first {
                networks.noteProxyStatus(.controlledByExtension(controller.extensionID), profileKey: profileKey)
            } else if resetRefused {
                networks.noteProxyStatus(.controlledExternally, profileKey: profileKey)
            } else {
                networks.noteProxyStatus(.browserDefault, profileKey: profileKey)
            }
        }
    }

    /// Chromium writes JSON with its own escaping and key order.
    private static func same(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        let value = { (s: String) in try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .fragmentsAllowed) }
        guard let x = value(a), let y = value(b) else { return a == b }
        return (x as? NSObject)?.isEqual(y) ?? false
    }
}
