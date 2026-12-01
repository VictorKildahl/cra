import CraCore
import Testing

struct ExtensionIconsTests {
    /// Google Translate's manifest has 16, 48 and 128 px icons. A 16 pt button on a Retina screen
    /// needs 32 px: Chrome draws the 48 px file there, Cra drew the 16 px one doubled.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/349"))
    func retinaTakesTheNextSizeUp() {
        let icons = ["16": "icons/16.png", "48": "icons/48.png", "128": "icons/128.png"]
        #expect(ExtensionIcons.files(icons, points: 16) == ["icons/16.png", "icons/48.png"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/349"), arguments: [
        // An exact 2x file is the one.
        (["16": "a", "32": "b", "48": "c", "128": "d"], ["a", "b"]),
        // Only large files: the smallest that is big enough serves both scales.
        (["48": "c", "128": "d"], ["c"]),
        (["128": "d"], ["d"]),
        // Only a small one: it is all there is (MATCH_SMALLER).
        (["16": "a"], ["a"]),
        // MV2 browser actions' 19 and 38 px.
        (["19": "s", "38": "l"], ["s", "l"]),
        // Keys that aren't sizes are ignored; nothing left is no icon.
        (["16": "a", "large": "x", "0": "z"], ["a"]),
        ([:], []),
    ] as [([String: String], [String])])
    func choice(icons: [String: String], files: [String]) {
        #expect(ExtensionIcons.files(icons, points: 16) == files)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/349"))
    func threeTimesTakesTheLargerStill() {
        let icons = ["16": "a", "32": "b", "48": "c", "128": "d"]
        #expect(ExtensionIcons.files(icons, points: 16, scales: [3, 1, 2]) == ["a", "b", "c"])
    }
}

/// Settings ▸ Extensions puts each extension's logo before its name, as chrome://extensions does: the manifest's
/// `icons` at 32 pt, not the toolbar's action icon, which can be a grey "inactive" picture (React DevTools).
struct ExtensionLogoTests {
    @Test func theManifestIconsComeBeforeTheActionIcon() {
        let manifest = ["16": "icons/16.png", "48": "icons/48.png", "128": "icons/128.png"]
        let action = ["16": "icons/disabled-16.png", "32": "icons/disabled-32.png"]
        #expect(ExtensionIcons.logo(manifest: manifest, action: action) == manifest)
    }

    @Test func anExtensionWithOnlyAnActionIconShowsThat() {
        let action = ["19": "button.png", "38": "button@2x.png"]
        #expect(ExtensionIcons.logo(manifest: nil, action: action) == action)
        // Manifest icons none of whose keys are sizes are no icons, as files(_:points:) reads them.
        #expect(ExtensionIcons.logo(manifest: ["large": "x.png"], action: action) == action)
    }

    @Test func noIconsAtAllIsNoLogo() {
        #expect(ExtensionIcons.logo(manifest: nil, action: nil).isEmpty)
        #expect(ExtensionIcons.logo(manifest: [:], action: [:]).isEmpty)
    }

    /// 32 pt takes the 48 px file on a 1x screen and the 128 px one on Retina, never the 16 px one scaled up.
    @Test func thirtyTwoPointsTakeFilesThatAreBigEnough() {
        #expect(ExtensionIcons.settingsPoints == 32)
        let icons = ["16": "16.png", "48": "48.png", "128": "128.png"]
        #expect(ExtensionIcons.files(icons, points: ExtensionIcons.settingsPoints) == ["48.png", "128.png"])
    }
}
