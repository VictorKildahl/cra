import CraCore
import Foundation
import Testing

/// Settings ▸ General ▸ Web engine: the engine every page gets unless a rule says otherwise. Chromium
/// (the default) still sends the streaming services to WebKit; WebKit sends every web page there,
/// except the sites the user took back to Chromium with the Safari's Engine switch.
struct DefaultWebEngineTests {
    @Test func chromiumIsTheDefaultAndStreamingStillOpensInWebKit() {
        let sites = ProtectedMediaSites()
        #expect(sites.defaultEngine == .chromium)
        #expect(ProtectedMediaChoices().defaultEngine == .chromium)
        #expect(sites.engine(for: "https://example.com/") == .chromium)
        #expect(sites.engine(for: "https://www.netflix.com/browse") == .webKit)
        #expect(sites.engine(for: "https://open.spotify.com/") == .webKit)
    }

    @Test(arguments: [
        "https://example.com/",
        "http://news.ycombinator.com/item?id=1",
        "https://www.google.com/search?q=x",
        "https://www.youtube.com/watch?v=x",
        "https://www.netflix.com/browse",
        "https://open.spotify.com/",
    ])
    func webKitSendsEveryWebPageToWebKit(url: String) {
        let sites = ProtectedMediaSites(defaultEngine: .webKit)
        #expect(sites.engine(for: url) == .webKit)
        #expect(sites.engine(for: url, switched: nil) == .webKit)
    }

    /// Only Chromium shows these: they stay there whatever the setting.
    @Test(arguments: ["about:blank", "chrome://settings", "file:///Users/x/a.html", "data:text/html,x",
                      "view-source:https://example.com/", "cra://debug", ""])
    func webKitLeavesWhatOnlyChromiumShows(url: String) {
        #expect(ProtectedMediaSites(defaultEngine: .webKit).engine(for: url) == .chromium)
    }

    /// Even with Cra's own WebKit list switched off (`webKitProtectedMedia` NO), the user's choice holds.
    @Test func webKitHoldsWithTheStreamingListOff() {
        let sites = ProtectedMediaSites(isEnabled: false, defaultEngine: .webKit)
        #expect(sites.engine(for: "https://example.com/") == .webKit)
        #expect(ProtectedMediaSites(isEnabled: false).engine(for: "https://www.netflix.com/") == .chromium)
    }

    /// A Chromium page (one that was open before the switch) moves on its next navigation; a POST can't.
    @Test func chromiumPagesMoveWhenTheyNavigate() {
        let sites = ProtectedMediaSites(defaultEngine: .webKit)
        #expect(sites.handoff(from: .chromium, to: "https://example.com/next", method: "GET") == .webKit)
        #expect(sites.handoff(from: .chromium, to: "https://example.com/next", method: "POST") == nil)
        #expect(sites.handoff(from: .chromium, to: "chrome://settings", method: "GET") == nil)
        #expect(ProtectedMediaSites().handoff(from: .chromium, to: "https://example.com/next", method: "GET") == nil)
    }

    /// A page already in WebKit has no protected video to move and no Widevine to fail.
    @Test func webKitHasNoMixedSitesOrWidevineMoves() {
        let sites = ProtectedMediaSites(defaultEngine: .webKit)
        #expect(sites.mixedSite(for: "https://www.youtube.com/watch?v=x") == nil)
        #expect(!sites.playsVideo(at: "https://www.youtube.com/watch?v=x"))
        #expect(!sites.movesWhenWidevineFails(at: "https://example.com/", choices: ProtectedMediaChoices(), incognito: false))
        #expect(ProtectedMediaSites().mixedSite(for: "https://www.youtube.com/watch?v=x")?.name == "YouTube")
    }

    /// The Safari's Engine switch on a page in WebKit mode takes the site (and its subdomains) back to
    /// Chromium; switching it on again sends it back to WebKit.
    @Test func theSwitchKeepsASiteInChromium() {
        var choices = ProtectedMediaChoices()
        choices.defaultEngine = .webKit
        let kept = choices.choosing(.chromium, for: "https://example.com/page")
        #expect(kept.defaultEngine == .webKit)
        let sites = ProtectedMediaSites(choices: kept)
        #expect(sites.engine(for: "https://example.com/other") == .chromium)
        #expect(sites.engine(for: "https://sub.example.com/") == .chromium)
        #expect(sites.engine(for: "https://notexample.com/") == .webKit)
        #expect(sites.engine(for: "https://www.wikipedia.org/") == .webKit)
        // A kept site is a Chromium site again: YouTube taken back asks about its protected videos.
        let youTube = ProtectedMediaSites(choices: choices.choosing(.chromium, for: "https://www.youtube.com/watch?v=x"))
        #expect(youTube.engine(for: "https://www.youtube.com/watch?v=x") == .chromium)
        #expect(youTube.mixedSite(for: "https://www.youtube.com/watch?v=x")?.name == "YouTube")

        let back = kept.choosing(.webKit, for: "https://example.com/page")
        #expect(ProtectedMediaSites(choices: back).engine(for: "https://example.com/other") == .webKit)
    }

    /// `kept` only stops Widevine moves while the default is Chromium: those sites stay Chromium's as before.
    @Test func keptSitesInChromiumModeAreUnchanged() {
        let choices = ProtectedMediaChoices().choosing(.chromium, for: "https://www.netflix.com/browse")
        let sites = ProtectedMediaSites(choices: choices)
        #expect(sites.engine(for: "https://www.netflix.com/browse") == .chromium)
        #expect(sites.engine(for: "https://example.com/") == .chromium)
        #expect(sites.engine(for: "https://open.spotify.com/") == .webKit)
    }

    /// `ProtectedMediaSites(choices:)` is what PageEngines loads: the user's added and removed sites too.
    @Test func choicesCarryTheirLists() {
        let choices = ProtectedMediaChoices(added: ["www.viaplay.dk"], removed: ["netflix.com"])
        let sites = ProtectedMediaSites(choices: choices, extraHosts: ["127.0.0.1"], mixedHosts: ["localhost"])
        #expect(sites.engine(for: "https://www.viaplay.dk/") == .webKit)
        #expect(sites.engine(for: "http://127.0.0.1:8080/") == .webKit)
        #expect(sites.engine(for: "https://www.netflix.com/") == .chromium)
        #expect(sites.mixedSite(for: "http://localhost:8080/") != nil)
        #expect(sites == ProtectedMediaSites(extraHosts: ["127.0.0.1", "www.viaplay.dk"], removedHosts: ["netflix.com"],
                                             mixedHosts: ["localhost"]))
    }

    /// protected-media.json keeps the choice as `defaultEngine`, written only for WebKit, so a file from
    /// before it (and every Chromium one) stays as it was.
    @Test func theChoiceIsSavedOnlyWhenItIsWebKit() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try String(decoding: encoder.encode(ProtectedMediaChoices()), as: UTF8.self) == #"{"added":[],"removed":[],"told":[]}"#)
        var webKit = ProtectedMediaChoices()
        webKit.defaultEngine = .webKit
        let data = try encoder.encode(webKit)
        #expect(String(decoding: data, as: UTF8.self) == #"{"added":[],"defaultEngine":"webKit","removed":[],"told":[]}"#)
        #expect(try JSONDecoder().decode(ProtectedMediaChoices.self, from: data) == webKit)
        let old = try JSONDecoder().decode(ProtectedMediaChoices.self, from: Data(#"{"added":[],"removed":[],"told":[]}"#.utf8))
        #expect(old.defaultEngine == .chromium)
        // An engine a later Cra adds loads as the default rather than losing the file.
        let later = try JSONDecoder().decode(ProtectedMediaChoices.self, from: Data(#"{"added":["a.com"],"removed":[],"told":[],"defaultEngine":"gecko"}"#.utf8))
        #expect(later.defaultEngine == .chromium && later.added == ["a.com"])
    }

    /// The choice survives the file's other edits (the switch, a closed toast, Always on YouTube).
    @Test func otherEditsKeepTheChoice() {
        var choices = ProtectedMediaChoices()
        choices.defaultEngine = .webKit
        #expect(choices.telling("Spotify").defaultEngine == .webKit)
        #expect(choices.choosing(.webKit, for: "https://a.com/").defaultEngine == .webKit)
        #expect(choices.switchingProtectedVideos(true, on: ProtectedMediaSites.defaultMixedSites[0]).defaultEngine == .webKit)
        #expect(choices.forgetting("a.com").defaultEngine == .webKit)
    }
}
