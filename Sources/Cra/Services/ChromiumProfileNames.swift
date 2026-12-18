import CraEngine
import CraCore
import Foundation

/// Chromium calls each profile what Cra does (GitHub #666), as Arc's Chromium does: Arc keeps its
/// names in Local State's profile list. Cra writes a loaded profile's `profile.name`, which Chromium
/// copies there itself, so chrome:// pages and extensions show "Work", not "Person 2". Run at launch,
/// after a rename and on each minute's pass, which reaches a profile that loaded since.
@MainActor
enum ChromiumProfileNames {
    private static var listening = false

    static func apply(store: SidebarStore) {
        if !listening {
            listening = true
            ProfileLoads.add { [weak store] path in
                guard let store else { return }
                let folder = URL(fileURLWithPath: path).lastPathComponent
                guard let id = store.profiles.first(where: { $0.directoryName == folder })?.id else { return }
                write(name: store.profileName(id), profilePath: path)
            }
        }
        let profiles: [(id: UUID?, path: String?)] = [(nil, nil)] + store.profiles.map {
            ($0.id, AppPaths.chromiumCache.appendingPathComponent($0.directoryName, isDirectory: true).path)
        }
        for (id, path) in profiles where CraEngineRuntime.loadState(ofProfile: path) == 2 {
            write(name: store.profileName(id), profilePath: path)
        }
    }

    private static func write(name: String, profilePath path: String?) {
        for (pref, json) in ProfileNames.chromiumPrefs(name: name)
        where !same(CraEngineRuntime.preference(pref, forProfile: path), json) {
            if !CraEngineRuntime.setPreference(pref, json: json, forProfile: path) {
                CraLog.note("profile names: Chromium refused \(pref) for a profile")
            }
        }
    }

    /// The same JSON value however it is escaped (Chromium writes "✨" as "\u2728").
    private static func same(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        let value = { (s: String) in try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .fragmentsAllowed) }
        guard let x = value(a), let y = value(b) else { return a == b }
        return (x as? NSObject)?.isEqual(y) ?? false
    }
}
