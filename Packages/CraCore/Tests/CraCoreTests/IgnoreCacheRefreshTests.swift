import CraCore
import Foundation
import Testing

/// Arc's per-site Refresh (Ignore Cache) (#942): picked in Developer Mode's ⌄ menu, it sticks to the site.
struct IgnoreCacheRefreshTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func ignoringTheCacheSticksToTheSite() throws {
        var s = AppSettings()
        #expect(!s.refreshesIgnoringCache(url: "https://app.example.com/a"))
        s.setRefreshIgnoresCache(true, url: "https://app.example.com/a")
        #expect(s.refreshesIgnoringCache(url: "https://app.example.com/b?x=1"), "every page of the site")
        #expect(!s.refreshesIgnoringCache(url: "https://other.example.org/"), "only that site")
        // Saved with the settings, and an older settings.json without it loads as before.
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).refreshesIgnoringCache(url: "https://app.example.com/"))
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).ignoreCacheHosts.isEmpty)
        s.setRefreshIgnoresCache(false, url: "https://app.example.com/c")
        #expect(!s.refreshesIgnoringCache(url: "https://app.example.com/a"), "Reload in the menu puts it back")
        #expect(UsageStats.unreportedSettings.contains("ignoreCacheHosts"), "sites never go into a report")
    }
}
