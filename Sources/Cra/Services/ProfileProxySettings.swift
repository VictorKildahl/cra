import CraCEF
import CraCore
import Foundation

enum ProfileProxyStatus: Equatable {
    case unmanaged
    case notLoaded
    case active(String)
    case browserDefault
    case controlledByExtension(String)
    case controlledExternally

    var text: String {
        switch self {
        case .unmanaged: return "Not configured"
        case .notLoaded: return "Applies when the profile loads"
        case .active(let proxy): return "Active: \(proxy)"
        case .browserDefault: return "Browser default"
        case .controlledByExtension(let extensionID): return "Controlled by extension \(extensionID)"
        case .controlledExternally: return "Controlled by Chromium policy or another extension"
        }
    }
}

/// Writes each managed profile's fixed-server proxy into that Chromium profile's own `proxy`
/// preference. No command-line flag or process-wide network setting is involved; unmanaged
/// profiles, including every profile that existed before this feature, are left exactly as they were.
@MainActor
enum ProfileProxySettings {
    private static let pref = "proxy"
    private static var listening = false
    private static var resetDone: Set<String> = []

    static func apply(store: SidebarStore, networks: ProfileNetworkStore = .shared) {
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

    private static func applyOne(profileID: UUID?, path: String?, directoryName: String, networks: ProfileNetworkStore) {
        let profileKey = ProfileNetworkStore.key(for: profileID)
        guard networks.managesProxy(for: profileID) else {
            networks.noteProxyStatus(.unmanaged, profileKey: profileKey)
            return
        }
        guard CraCEFRuntime.loadState(ofProfile: path) == 2 else {
            networks.noteProxyStatus(.notLoaded, profileKey: profileKey)
            return
        }

        let controllers = ExtensionStore.shared.proxyControllers[directoryName] ?? []
        if let proxy = networks.proxy(for: profileID) {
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
                networks.noteProxyStatus(.active(proxy.logSummary), profileKey: profileKey)
            }
        } else {
            var resetRefused = false
            let resetKey = path ?? "Default"
            if !resetDone.contains(resetKey) {
                resetDone.insert(resetKey)
                resetRefused = !CraCEFRuntime.resetPreference(pref, forProfile: path)
                if !resetRefused { CraLog.note("profile proxy in \(directoryName): browser default") }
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
