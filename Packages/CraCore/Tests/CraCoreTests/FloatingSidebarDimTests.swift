import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Darker floating sidebar" (GitHub #1153): a panel on Cra's dark material is darker than
/// the page it floats over. A light panel keeps Cra's look, and the switch is off by default.
struct FloatingSidebarDimTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1153"))
    func theSwitchIsOffUntilItIsTurnedOn() {
        #expect(AppSettings().darkerFloatingSidebar == false)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1153"))
    func offKeepsCrasLook() {
        #expect(FloatingSidebarDim.amount(enabled: false, isDark: true) == nil)
        #expect(FloatingSidebarDim.amount(enabled: false, isDark: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1153"))
    func aLightPanelIsNotTouchedEvenWithTheSwitchOn() {
        #expect(FloatingSidebarDim.amount(enabled: true, isDark: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1153"))
    func forcingLightOnADarkThemeDrawsNoScrim() {
        // The theme's colours are dark, but View ▸ Appearance ▸ Light (or the editor's sun) gives the panel
        // light material, so it must keep the look it has (#455, #1144).
        let dark = SidebarBackdrop.floatingMaterialDark(paletteDark: true, overMaterial: true, lightMaterial: true)
        #expect(dark == false)
        #expect(FloatingSidebarDim.amount(enabled: true, isDark: dark) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1153"))
    func aDarkPanelIsDimmed() throws {
        let dark = try #require(FloatingSidebarDim.amount(enabled: true, isDark: true))
        #expect(dark > 0 && dark <= 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1153"))
    func theSettingIsSavedAndOlderSettingsKeepThePanelAsItWas() throws {
        var settings = AppSettings()
        settings.darkerFloatingSidebar = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.darkerFloatingSidebar)

        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(older.darkerFloatingSidebar == false)
    }
}
