import CraCore
import Foundation
import Testing

struct ProfileSearchEngineTests {
    private let duck = ChromiumSearchEngine(id: 7, name: "DuckDuckGo", keyword: "duckduckgo.com", url: "https://duckduckgo.com/?q={searchTerms}",
                                            prepopulateID: 92)

    /// A profile's card moves Cra's own engine setting only for Default, so a pick on another profile can't reach a
    /// profile that has no engine of its own yet (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func onlyDefaultsPickMovesTheAppSetting() {
        #expect(ProfileSearchEngine.appSettingFollows(profile: nil))
        #expect(!ProfileSearchEngine.appSettingFollows(profile: UUID()))
    }

    /// A profile that hasn't loaded shows the engine it had when it last ran: a pick Chromium hasn't taken yet, else
    /// its mirror of the default; nothing when the file holds neither (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func aProfileThatHasntLoadedReadsItsFile() throws {
        let picked = try JSONSerialization.data(withJSONObject: ["default_search_provider_data": ["template_url_data": duck.templateURLData]])
        #expect(ProfileSearchEngine.engine(inPreferencesFile: picked)?.keyword == "duckduckgo.com")
        #expect(ProfileSearchEngine.engine(inPreferencesFile: Data(#"{"profile":{}}"#.utf8)) == nil)
        #expect(ProfileSearchEngine.engine(inPreferencesFile: Data("not json".utf8)) == nil)
    }

    /// Once Chromium has taken a pick it keeps only its mirror of the default: a profile that ran before reads that
    /// back (#1057).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1057"))
    func aProfileThatRanBeforeReadsItsMirroredDefault() throws {
        let bing = ChromiumSearchEngine(name: "Bing", keyword: "bing.com", url: "https://www.bing.com/search?q={searchTerms}", prepopulateID: 3)
        let ran = try JSONSerialization.data(withJSONObject: ["default_search_provider": ["guid": "x"],
                                                              "default_search_provider_data": ["mirrored_template_url_data": bing.templateURLData]])
        #expect(ProfileSearchEngine.engine(inPreferencesFile: ran)?.keyword == "bing.com")
        var both = ["mirrored_template_url_data": bing.templateURLData]
        both["template_url_data"] = duck.templateURLData
        let waiting = try JSONSerialization.data(withJSONObject: ["default_search_provider_data": both])
        #expect(ProfileSearchEngine.engine(inPreferencesFile: waiting)?.keyword == "duckduckgo.com", "a pick not taken yet comes first")
    }
}
