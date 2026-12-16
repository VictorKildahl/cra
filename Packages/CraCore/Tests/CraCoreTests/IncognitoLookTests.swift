import CraCore
import Testing

/// An Incognito window's own chrome stays dark, as Arc's does.
struct IncognitoLookTests {
    /// View ▸ Appearance ▸ Light turned an Incognito window's empty card white (a light grey over its dark colours)
    /// beside its dark sidebar; Arc's stays dark (#1702).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1702"))
    func anIncognitoWindowsEmptyCardStaysDark() {
        let theme = SpaceTheme.incognito
        for forcedDark in [false, true, nil] as [Bool?] {
            for systemDark in [false, true] {
                #expect(!IncognitoLook.cardLight(theme.appearance, systemDark: systemDark, forcedDark: forcedDark, incognito: true))
            }
        }
        let veil = CardVeil.noTabCard(light: IncognitoLook.cardLight(theme.appearance, systemDark: false, forcedDark: false,
                                                                      incognito: true),
                                      groundLightness: CardVeil.lightness(of: theme.colors))
        #expect(veil < 0.2, "Arc's faint card, not the white 0.65")
    }

    /// A normal window keeps Arc's appearance: View ▸ Appearance's Light or Dark, else the space's, macOS on Auto (#669).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1702"))
    func aNormalWindowsEmptyCardKeepsItsAppearance() {
        #expect(IncognitoLook.cardLight("dark", systemDark: true, forcedDark: false, incognito: false))
        #expect(!IncognitoLook.cardLight("light", systemDark: false, forcedDark: true, incognito: false))
        #expect(IncognitoLook.cardLight("auto", systemDark: false, forcedDark: nil, incognito: false))
        #expect(!IncognitoLook.cardLight("auto", systemDark: true, forcedDark: nil, incognito: false))
        #expect(!IncognitoLook.cardLight("dark", systemDark: false, forcedDark: nil, incognito: false))
    }

    /// The Incognito window's command bar is dark on a light Mac or under View ▸ Appearance ▸ Light, as Arc's; a normal
    /// window's has no appearance of its own and follows the app (#187).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1702"))
    func anIncognitoWindowsCommandBarIsDark() {
        #expect(IncognitoLook.commandBarDark(incognito: true) == true)
        #expect(IncognitoLook.commandBarDark(incognito: false) == nil)
    }
}
