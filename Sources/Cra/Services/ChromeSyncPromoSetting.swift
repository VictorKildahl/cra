import CraCEF
import CraCore
import Foundation

/// Hides Chrome's "Sync history" card on chrome://history in every profile (GitHub #1344; CraCore ChromeSyncPromos):
/// its button opens Google's Chrome-only sync sign-in, a 404 page in Cra. Run at launch, on each minute's pass, and as a
/// profile loads, so a profile's first chrome://history is already without it.
@MainActor
enum ChromeSyncPromoSetting {
    private static var listening = false

    static func apply(store: SidebarStore) {
        if !listening {
            listening = true
            ProfileLoads.add { path in write(profilePath: path) }
        }
        let paths: [String?] = [nil] + store.profiles.map {
            AppPaths.chromiumCache.appendingPathComponent($0.directoryName, isDirectory: true).path
        }
        for path in paths where CraCEFRuntime.loadState(ofProfile: path) == 2 { write(profilePath: path) }
    }

    private static func write(profilePath: String?) {
        let pref = ChromeSyncPromos.historyPageShownCountPref
        guard let json = ChromeSyncPromos.historyPageCountJSON(current: CraCEFRuntime.preference(pref, forProfile: profilePath))
        else { return }
        let ok = CraCEFRuntime.setPreference(pref, json: json, forProfile: profilePath)
        // No "<profile>: …" here: "Default:" holds "fault:", which every scenario's reject-log fault: refuses.
        CraLog.note("history sync card in \(profilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Default") hidden: \(ok ? "set" : "refused")")
    }
}
