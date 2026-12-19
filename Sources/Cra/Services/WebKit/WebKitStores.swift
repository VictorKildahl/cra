import CryptoKit
import Foundation
import WebKit

/// WebKit's cookies, storage and cache, one persistent store per Cra profile (like Chromium's
/// profile folders) and one throwaway store per incognito session. Stores live under
/// ~/Library/WebKit/<bundle id>/WebsiteDataStore/<uuid>; the uuid is derived from the data
/// folder and the profile, so a test instance (CRA_DATA_DIR) never shares the daily one's.
@MainActor
enum WebKitStores {
    private static var persistent: [String: WKWebsiteDataStore] = [:]
    private static var incognito: WKWebsiteDataStore?

    static func store(profilePath: String?, incognito isIncognito: Bool) -> WKWebsiteDataStore {
        if isIncognito {
            if let s = incognito { return s }
            let s = WKWebsiteDataStore.nonPersistent()
            incognito = s
            return s
        }
        let key = profileKey(profilePath)
        if let s = persistent[key] { return s }
        let s = WKWebsiteDataStore(forIdentifier: identifier(forProfileKey: key))
        persistent[key] = s
        return s
    }

    /// Cookies copied in from the same profile's Chromium (a page moving here for a protected
    /// video, signed in): into that profile's store, or the incognito session's throwaway one.
    static func add(_ cookies: [HTTPCookie], profilePath: String?, incognito isIncognito: Bool, done: @escaping @MainActor () -> Void) {
        guard !cookies.isEmpty else { return done() }
        let cookieStore = store(profilePath: isIncognito ? nil : profilePath, incognito: isIncognito).httpCookieStore
        var left = cookies.count
        for cookie in cookies {
            cookieStore.setCookie(cookie) {
                MainActor.assumeIsolated {
                    left -= 1
                    if left == 0 { done() }
                }
            }
        }
    }

    /// Chrome's Delete browsing data in a tab of this folder (a profile's or a container's, #1753): the same from its
    /// WebKit store. Site data is everything WebKit keeps for a site but its caches.
    static func clear(_ clear: BrowsingDataClear.WebKitClear, profilePath: String?, done: (@MainActor () -> Void)? = nil) {
        let all = WKWebsiteDataStore.allWebsiteDataTypes()
        let caches: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
        var types: Set<String> = []
        if clear.kinds.contains(.siteData) { types.formUnion(all.subtracting(caches)) }
        if clear.kinds.contains(.cache) { types.formUnion(all.intersection(caches)) }
        let key = profileKey(profilePath)
        store(profilePath: profilePath, incognito: false).removeData(ofTypes: types, modifiedSince: clear.since) {
            MainActor.assumeIsolated {
                CraLog.note("webkit data cleared: \(key) \(clear.kinds.contains(.siteData) ? "site data" : "")\(clear.kinds.count == 2 ? " and " : "")\(clear.kinds.contains(.cache) ? "cache" : "")")
                done?()
            }
        }
    }

    /// The last incognito window closed (CraEngineRuntime.endIncognitoSession): the next incognito
    /// page starts with nothing.
    static func endIncognitoSession() { incognito = nil }

    /// A Cra profile was deleted with its Chromium folder (`name` "Profile <id>"): its WebKit data goes too.
    static func removeProfile(folderName name: String, done: (@MainActor () -> Void)? = nil) {
        let key = profileKey(AppPaths.chromiumCache.appendingPathComponent(name, isDirectory: true).path)
        persistent[key] = nil
        // At launch (ProfileCleanup) nothing has started WebKit yet, and remove(forIdentifier:)
        // doesn't: its reply goes to WebKit's main run loop, unset until WebKit's first object,
        // and crashed Cra (0.1.42–0.1.44). Any WebKit object sets it up.
        _ = WKWebsiteDataStore.nonPersistent()
        WKWebsiteDataStore.remove(forIdentifier: identifier(forProfileKey: key)) { error in
            if let error { NSLog("Cra: removing WebKit data of %@ failed: %@", name, error.localizedDescription) }
            MainActor.assumeIsolated { done?() }
        }
    }

    /// "Default", or the profile's folder name ("Profile <id>").
    static func profileKey(_ profilePath: String?) -> String {
        guard let p = profilePath, !p.isEmpty else { return "Default" }
        return URL(fileURLWithPath: p).lastPathComponent
    }

    /// A stable UUID (version 8, name-based) for the data folder plus the profile.
    static func identifier(forProfileKey key: String) -> UUID {
        let digest = SHA256.hash(data: Data("cra-webkit|\(AppPaths.supportDir.standardizedFileURL.path)|\(key)".utf8))
        var b = Array(digest.prefix(16))
        b[6] = (b[6] & 0x0F) | 0x80
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
