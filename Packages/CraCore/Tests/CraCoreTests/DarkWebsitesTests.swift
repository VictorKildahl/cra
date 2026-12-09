import CraCore
import Foundation
import Testing

/// Settings ▸ General ▸ Pages ▸ "Dark websites" (GitHub Discussion #751, not in Arc): Chromium's force dark, on only
/// while the switch is on and websites are dark, as Blink would darken light pages in a light browser too.
struct DarkWebsitesTests {
    @Test func darkensOnlyWhileWebsitesAreDark() {
        #expect(DarkWebsites.pref == "webkit.webprefs.force_dark_mode_enabled")
        // Automatic follows the Mac.
        #expect(DarkWebsites.darkens(enabled: true, appearance: .automatic, macDark: true))
        #expect(!DarkWebsites.darkens(enabled: true, appearance: .automatic, macDark: false))
        // View ▸ Appearance's Dark and Light decide whatever the Mac shows.
        #expect(DarkWebsites.darkens(enabled: true, appearance: .dark, macDark: false))
        #expect(!DarkWebsites.darkens(enabled: true, appearance: .light, macDark: true))
        // Off, never.
        for appearance in WebsiteAppearance.allCases {
            for macDark in [true, false] {
                #expect(!DarkWebsites.darkens(enabled: false, appearance: appearance, macDark: macDark))
            }
        }
        #expect(DarkWebsites.json(true) == "true" && DarkWebsites.json(false) == "false")
    }

    @Test func offByDefaultAndKeptInSettings() throws {
        #expect(!AppSettings().darkenWebsites)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.darkenWebsites, "a settings.json from before the switch keeps pages as they were")
        var settings = AppSettings()
        settings.darkenWebsites = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.darkenWebsites)
    }

    /// What a page in Safari's engine is told (#1449): the websites' Light or Dark, as Chromium's pages see it, never
    /// the space's colour. Automatic follows the Mac both ways.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1449"))
    func pagesSeeTheWebsitesAppearance() {
        #expect(WebsiteAppearance.automatic.pagesDark(macDark: true))
        #expect(!WebsiteAppearance.automatic.pagesDark(macDark: false))
        #expect(WebsiteAppearance.dark.pagesDark(macDark: false))
        #expect(!WebsiteAppearance.light.pagesDark(macDark: true))
        // Dark websites darkens exactly while pages see Dark.
        for appearance in WebsiteAppearance.allCases {
            for macDark in [true, false] {
                #expect(DarkWebsites.darkens(enabled: true, appearance: appearance, macDark: macDark)
                        == appearance.pagesDark(macDark: macDark))
            }
        }
    }
}
