@testable import CraCore
import Foundation
import Testing

struct MobileKagiSessionLinkTests {
    /// The iPhone's Kagi engine takes Kagi's private session link too (GitHub #1284, that1keroppi): searches carry the
    /// token, so Kagi needn't take the one custom engine's place just to search signed in. The token stays out of
    /// settings.json, and other engines and a custom one never get it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1284"))
    func kagiSearchesCarryTheSessionToken() throws {
        var settings = MobileSettings()
        settings.searchEngine = .kagi
        #expect(settings.search.searchURL("a b") == "https://kagi.com/search?q=a%20b", "no token: Kagi's own address")
        let token = try #require(KagiSessionLink.token(in: "https://kagi.com/search?token=AbC123.xyz-_9&q=%s"))
        settings.kagiToken = token
        #expect(settings.search.searchURL("a b") == "https://kagi.com/search?token=AbC123.xyz-_9&q=a%20b")
        #expect(settings.search.searchURL("x&y") == "https://kagi.com/search?token=AbC123.xyz-_9&q=x%26y")
        #expect(settings.search.query(fromResultsURL: settings.search.searchURL("pizza ovens")) == "pizza ovens",
                "the results page still reads as Kagi's search")
        #expect(settings.search.suggestURL("a")?.absoluteString.contains("token") == false, "suggestions need no session")

        // Other engines and a custom one never carry it.
        settings.searchEngine = .google
        #expect(!settings.search.searchURL("a").contains("token"))
        settings.searchEngine = .kagi
        settings.customSearchURL = "https://search.example/?q=%s"
        settings.searchesWithCustom = true
        #expect(settings.search.searchURL("a") == "https://search.example/?q=a")
        settings.searchesWithCustom = false

        // Never in settings.json.
        let json = try #require(String(data: JSONEncoder().encode(settings), encoding: .utf8))
        #expect(!json.contains(token) && !json.contains("kagiToken"))
        let back = try JSONDecoder().decode(MobileSettings.self, from: Data(json.utf8))
        #expect(back.kagiToken == nil)

        // A token that can't go in an address, or one already there, changes nothing.
        #expect(KagiSessionLink.address("https://kagi.com/search?q=a", token: "bad token!") == "https://kagi.com/search?q=a")
        #expect(KagiSessionLink.address("https://kagi.com/search?token=AbC123.xyz-_9&q=a", token: token)
                == "https://kagi.com/search?token=AbC123.xyz-_9&q=a")
        #expect(KagiSessionLink.address("https://example.com/search?q=a", token: token) == "https://example.com/search?q=a")
        // The file keeps exactly the token.
        #expect(KagiSessionLink.saved(fromFile: KagiSessionLink.fileContents(token)) == token)
    }
}
