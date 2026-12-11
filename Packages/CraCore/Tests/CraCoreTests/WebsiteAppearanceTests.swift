import CraCore
import Foundation
import Testing

/// Arc's View ▸ Appearance (Automatic / Light / Dark for websites) and Settings ▸ Advanced "Play Arc
/// sound effects", added in the Arc parity sweep: settings from before them load as Arc's defaults,
/// and a choice survives a save.
struct WebsiteAppearanceTests {
    @Test func olderSettingsLoadAsArcsDefaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"httpsOnly": true}"#.utf8))
        #expect(s.websiteAppearance == .automatic)
        #expect(s.soundEffects)
        #expect(s.restoreWindows, "Arc restores windows unless told not to")
        #expect(!s.allowAppleEventsJavaScript, "AppleScript runs no JavaScript until it is turned on, as in Arc")
    }

    @Test func aChoiceSurvivesASave() throws {
        var s = AppSettings()
        s.websiteAppearance = .dark
        s.soundEffects = false
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.websiteAppearance == .dark && !back.soundEffects)
    }

    @Test func anUnknownValueFallsBackToAutomatic() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"websiteAppearance": "sepia"}"#.utf8))
        #expect(s.websiteAppearance == .automatic)
    }

    @Test func chromiumModes() {
        #expect(WebsiteAppearance.allCases.map(\.chromiumMode) == [0, 1, 2])
    }

    /// Arc's Switch to Light Mode / Dark Mode turn Arc itself, not only its pages; Automatic hands
    /// the browser back to the Mac (#362).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/362"))
    func lightAndDarkTurnTheBrowserToo() {
        #expect(WebsiteAppearance.allCases.map(\.forcesDark) == [nil, false, true])
    }

    /// Chromium's own Mode (chrome://settings/appearance: Device, Light, Dark) is the same setting:
    /// a choice made there comes back as Cra's, so the next launch doesn't put Device back (#630).
    /// Values Chromium may add later change nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/630"))
    func chromiumsModeComesBack() {
        for appearance in WebsiteAppearance.allCases {
            #expect(WebsiteAppearance(chromiumMode: appearance.chromiumMode) == appearance)
        }
        #expect(WebsiteAppearance(chromiumMode: 3) == nil)
        #expect(WebsiteAppearance(chromiumMode: -1) == nil)
    }

    /// The theme editor's sun and moon are Arc's View ▸ Appearance, one setting for the whole browser, websites
    /// included. While Cra's was set to Light or Dark it decided every space's sidebar (#700), so a press that left it
    /// alone changed the editor's card and nothing else: the reporter's sidebar stayed light under the moon. Now every
    /// press sets it, from Automatic too, as in Arc (Victor, 4 Dec 2026), and Auto hands it back to the Mac.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1144"))
    func theEditorsSunAndMoonMoveAForcedAppearance() {
        #expect(WebsiteAppearance.light.pressedInThemeEditor("dark") == .dark)
        #expect(WebsiteAppearance.dark.pressedInThemeEditor("light") == .light)
        #expect(WebsiteAppearance.light.pressedInThemeEditor("light") == .light)
        #expect(WebsiteAppearance.dark.pressedInThemeEditor("auto") == .automatic)
        #expect(WebsiteAppearance.automatic.pressedInThemeEditor("light") == .light)
        #expect(WebsiteAppearance.automatic.pressedInThemeEditor("dark") == .dark)
        #expect(WebsiteAppearance.automatic.pressedInThemeEditor("auto") == .automatic)
        // It opens on what the sidebar shows: View ▸ Appearance while that is set, else the space's own.
        #expect(SpaceTheme.themeEditorAppearance("dark", forcedDark: WebsiteAppearance.light.forcesDark) == "light")
        #expect(SpaceTheme.themeEditorAppearance("auto", forcedDark: WebsiteAppearance.dark.forcesDark) == "dark")
        #expect(SpaceTheme.themeEditorAppearance("dark", forcedDark: WebsiteAppearance.automatic.forcesDark) == "dark")
        #expect(SpaceTheme.themeEditorAppearance("auto", forcedDark: nil) == "auto")
    }

    @Test func editorAppearanceRefreshSeesNewPreviewInTheSameUpdate() {
        for (old, next) in [("dark", "light"), ("light", "dark"), ("dark", "auto")] {
            let previous = SpaceThemeVariants.colourless(appearance: old)
            let nextTheme = SpaceThemeVariants.colourless(appearance: next)
            var shown = previous
            var refreshes = [String]()

            SpaceThemeVariants.applyEditorPreview(nextTheme, previousAppearance: old, appearance: next,
                                                 preview: { shown = $0 }, applyAppearance: { appearance in
                #expect(shown == nextTheme, "The native refresh must see the new palette, not the previous one")
                refreshes.append(appearance)
            })

            #expect(shown == nextTheme)
            #expect(refreshes == [next])
        }
    }

    @Test func changingOnlyTheEditorTintDoesNotChangeWebsiteAppearance() {
        let nextTheme = SpaceThemeVariants.theme(key: ["#0067A5"], intensity: 0.6, noise: 0, appearance: "light")
        var shown: SpaceTheme?
        SpaceThemeVariants.applyEditorPreview(nextTheme, previousAppearance: "light", appearance: "light",
                                             preview: { shown = $0 }, applyAppearance: { _ in
            Issue.record("A tint edit must not set the browser-wide appearance again")
        })
        #expect(shown == nextTheme)
    }
}
