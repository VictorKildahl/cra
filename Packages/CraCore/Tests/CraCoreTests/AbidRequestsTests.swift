import CraCore
import Foundation
import Testing

/// Sites kept light (#1452): the Site Control Center's Dark Website row and Settings' list leave a site's pages as the
/// site draws them while Dark websites is on.
struct DarkWebsitesKeptLightTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1452"))
    func theRowTogglesTheSiteWithItsSubdomains() {
        var s = AppSettings()
        s.darkenWebsites = true
        #expect(s.lightWebsites == nil && !s.keepsLight(url: "https://www.example.com/a"))
        // Off for the site: example.com joins the list, www. dropped, its subdomains included.
        s.toggleDarkWebsite(url: "https://www.example.com/a")
        #expect(s.lightWebsites?.map(\.host) == ["example.com"])
        #expect(s.keepsLight(url: "https://www.example.com/b"))
        #expect(s.keepsLight(url: "https://docs.example.com/"))
        #expect(s.keepsLight(url: "https://example.com/"))
        #expect(!s.keepsLight(url: "https://notexample.com/"))
        #expect(!s.keepsLight(url: "https://other.test/"))
        // A page on a subdomain turns it back on: every entry keeping it light goes, and nil once empty.
        s.toggleDarkWebsite(url: "https://docs.example.com/")
        #expect(s.lightWebsites == nil)
        #expect(!s.keepsLight(url: "https://www.example.com/"))
        // A page with no web host changes nothing.
        s.toggleDarkWebsite(url: "about:blank")
        s.toggleDarkWebsite(url: "file:///Users/x/a.html")
        #expect(s.lightWebsites == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1452"))
    func pagesGetTheStylesheetOnlyWhileDarkWebsitesIsOn() {
        var s = AppSettings()
        s.lightWebsites = [KeepActiveSite(host: "example.com")]
        // Dark websites off: nothing to opt out of, and an earlier sheet is emptied.
        #expect(s.keptLightCSS(url: "https://example.com/") == "")
        s.darkenWebsites = true
        #expect(s.keptLightCSS(url: "https://example.com/") == KeptLightPage.css)
        #expect(s.keptLightCSS(url: "https://other.test/") == "")
        // Blink's auto dark mode leaves `only light` alone; :where keeps a site's own color-scheme winning.
        #expect(KeptLightPage.css.contains(":where(:root)") && KeptLightPage.css.contains("only light"))
        let script = KeptLightPage.script(KeptLightPage.css)
        #expect(script.contains("window.__craKeptLight") && script.contains("adoptedStyleSheets"))
        #expect(script.contains("meta[name=\"color-scheme\" i]"), "a page offering its own dark look keeps it")
        #expect(KeptLightPage.script("").contains("const css=[\"\"][0]"))
    }

    /// settings.json: nil writes nothing, so files saved before the list load and save as they were; a list round-trips,
    /// and stays out of usage reports.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1452"))
    func keptInSettingsAndNeverReported() throws {
        let plain = try JSONEncoder().encode(AppSettings())
        #expect(!String(decoding: plain, as: UTF8.self).contains("lightWebsites"))
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.lightWebsites == nil)
        var s = AppSettings()
        s.toggleDarkWebsite(url: "https://example.com/")
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(saved.lightWebsites?.map(\.host) == ["example.com"])
        // A list written by hand with hosts alone still loads.
        let hand = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"lightWebsites":[{"host":"a.test"}]}"#.utf8))
        #expect(hand.keepsLight(url: "https://www.a.test/"))
        #expect(!UsageStats.reportedSettings.contains("lightWebsites"), "only listed switches are reported")
    }
}

/// The theme editor's hex field (#1454, Discussion #1308).
struct SpaceThemeHexTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1454"))
    func readsOneToThreeCodes() {
        #expect(SpaceThemeHex.parse("#3b5ba5") == ["#3B5BA5"])
        #expect(SpaceThemeHex.parse(" 3B5BA5 ") == ["#3B5BA5"])
        #expect(SpaceThemeHex.parse("#f0a") == ["#FF00AA"])
        #expect(SpaceThemeHex.parse("#112233, #445566 #778899") == ["#112233", "#445566", "#778899"])
        for bad in ["", "#", "#12345", "#1234567", "#GG0000", "red", "#111 #222 #333 #444", "#11223", "##112233"] {
            #expect(SpaceThemeHex.parse(bad) == nil, "\(bad)")
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1454"))
    func oneCodeIsTheFirstColourExactly() throws {
        // The empty pad: the code becomes its one colour.
        #expect(SpaceThemeHex.entered("#3B5BA5", key: [], wheel: .complimentary) == ["#3B5BA5"])
        #expect(SpaceThemeHex.entered("3b5ba5", key: ["#FF0000"], wheel: .complimentary) == ["#3B5BA5"])
        // With companions: the first is the code as typed, the others where the wheel puts them from it, as + would.
        let pair = try #require(SpaceThemeHex.entered("#3B5BA5", key: ["#FF0000", "#00FFFF"], wheel: .complimentary))
        #expect(pair.count == 2 && pair[0] == "#3B5BA5")
        #expect(pair == SpaceColorWheel.adding(to: ["#3B5BA5"], wheel: .complimentary).key)
        let three = try #require(SpaceThemeHex.entered("#3B5BA5", key: ["#FF0000", "#00FF00", "#0000FF"], wheel: .analogous))
        #expect(three.count == 3 && three[0] == "#3B5BA5")
        // Several codes: those colours exactly.
        #expect(SpaceThemeHex.entered("#112233 #445566", key: ["#FF0000"], wheel: .complimentary) == ["#112233", "#445566"])
        // The code already shown keeps an Arc import's companions where they were.
        let imported = ["#3B5BA5", "#123456"]
        #expect(SpaceThemeHex.entered("#3b5ba5", key: imported, wheel: .complimentary) == imported)
        // Nothing usable: nil, and the field shows the pad's colour again.
        #expect(SpaceThemeHex.entered("blue", key: imported, wheel: .complimentary) == nil)
        #expect(SpaceThemeHex.shown(imported) == "#3B5BA5" && SpaceThemeHex.shown([]) == "")
    }
}

/// Create a new Profile's line about sync (#1453).
struct ProfileSyncNoteTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1453"))
    func saysWhatSyncCarries() {
        let off = ProfileSyncNote.text(syncOn: false)
        #expect(ProfileSyncNote.plain(syncOn: false) == "Profiles are *not synced* between computers.", "Arc's line while Sync is off")
        #expect(off.bold == "not synced")
        let on = ProfileSyncNote.text(syncOn: true)
        let onPlain = ProfileSyncNote.plain(syncOn: true)
        #expect(!onPlain.contains("not synced"))
        #expect(on.bold == "sync" && onPlain.contains("logins") && onPlain.contains("history"))
    }
}
