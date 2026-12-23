import CraEngine
import Foundation

/// The zoom each site got from a Boost's Size (BoostZooms), kept in boost-zooms.json; an incognito session's in memory.
@MainActor
final class BoostZoomStore {
    static let shared = BoostZoomStore()
    private let file = JSONStore<BoostZooms>("boost-zooms.json")
    private var saved: BoostZooms
    private var incognito = BoostZooms()

    private init() { saved = file.load(or: { BoostZooms() }) }

    func needsChange(to size: Double?, host: String, in browser: CraBrowser) -> Bool {
        (browser.isIncognito ? incognito : saved).needsChange(to: size, host: host, profile: Self.profile(of: browser))
    }

    /// Zooms the page's site to what its Boosts ask for now. The page must be on `host`: Chromium zooms the site the
    /// page is on.
    func change(to size: Double?, host: String, in browser: CraBrowser) {
        guard needsChange(to: size, host: host, in: browser) else { return }
        let profile = Self.profile(of: browser), level = browser.zoomLevel()
        let new: Double?
        if browser.isIncognito {
            new = incognito.change(to: size, host: host, profile: profile, level: level)
        } else {
            new = saved.change(to: size, host: host, profile: profile, level: level)
            file.save(saved)
        }
        if let new { browser.setZoomLevel(new) }
    }

    func endIncognitoSession() { incognito = BoostZooms() }

    /// A deleted profile's folder went (ProfileCleanup).
    func removeProfile(folderName: String) {
        guard saved.sizes[folderName] != nil else { return }
        saved.forget(profile: folderName)
        file.save(saved)
    }

    private static func profile(of browser: CraBrowser) -> String { WebKitStores.profileKey(browser.profilePath) }
}
