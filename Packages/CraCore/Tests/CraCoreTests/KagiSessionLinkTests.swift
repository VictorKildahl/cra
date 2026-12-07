@testable import CraCore
import Foundation
import Testing

struct KagiSessionLinkTests {
    typealias K = KagiSessionLink

    /// Kagi's private session link, pasted once, makes the built-in Kagi engine search signed in wherever the profile
    /// searches, its incognito spaces included, as Orion's key button does (GitHub #1284, fraluc06).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1284"))
    func aPastedSessionLinkPutsItsTokenOnKagisSearches() throws {
        let kagi = ChromiumSearchEngine(.kagi)
        let token = try #require(K.token(in: "https://kagi.com/search?token=AbC123.xyz-_9&q=%s"))
        #expect(token == "AbC123.xyz-_9")
        let signed = K.engine(kagi, token: token)
        #expect(signed.searchURL("a b") == "https://kagi.com/search?token=AbC123.xyz-_9&q=a%20b")
        #expect(signed.keyword == "kagi.com" && signed.name == "Kagi", "still the Kagi row the picker shows")
        #expect(signed.suggestURL == kagi.suggestURL, "suggestions need no session")
        #expect(K.token(of: signed) == token)
        // Clear: back to the address it had.
        let cleared = K.engine(signed, token: nil)
        #expect(cleared.url == kagi.url && K.token(of: cleared) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1284"))
    func whatCountsAsALinkOrAToken() {
        // The link as Kagi's Account page copies it, a bare token, and either with spaces around it.
        #expect(K.token(in: "https://kagi.com/search?token=abcdefgh1234") == "abcdefgh1234")
        #expect(K.token(in: "  kagi.com/search?token=abcdefgh1234\n") == "abcdefgh1234")
        #expect(K.token(in: "https://www.kagi.com/search?q=x&token=abcdefgh1234") == "abcdefgh1234")
        #expect(K.token(in: "abcdefgh1234.QRS") == "abcdefgh1234.QRS")
        // Not a session: empty, too short, another site's link, a link without a token, characters a token never has.
        #expect(K.token(in: "") == nil)
        #expect(K.token(in: "abc") == nil)
        #expect(K.token(in: "https://evil.example/search?token=abcdefgh1234") == nil)
        #expect(K.token(in: "https://kagi.com/search?q=cats") == nil)
        #expect(K.token(in: "abcd efgh 1234") == nil)
        #expect(K.token(in: "abcdefgh&q=1234") == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1284"))
    func onlyKagiOffersAToken() {
        #expect(K.offers(ChromiumSearchEngine(.kagi)))
        #expect(K.offers(K.engine(ChromiumSearchEngine(.kagi), token: "abcdefgh1234")))
        #expect(!K.offers(ChromiumSearchEngine(.google)))
        #expect(!K.offers(ChromiumSearchEngine(.duckduckgo)))
        // A custom engine someone named kagi on another site.
        #expect(!K.offers(ChromiumSearchEngine(name: "Kagi", keyword: "kagi", url: "https://evil.example/?q={searchTerms}")))
        // The row the card shows keeps the token's end only.
        #expect(K.masked("abcdefgh1234") == "••••1234")
    }

    /// The Kagi Search extension's own provider (keyword @kagi, no prepopulate id) as the profile's default carries no
    /// token, and replacing or removing it took the link with it: the saved token goes on any Kagi engine that has
    /// none, and only on Kagi's (GitHub #1297).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1297"))
    func theSavedTokenSurvivesAnotherKagiProvider() throws {
        let saved = try #require(K.saved(fromFile: Data("CraTest1297abc\n".utf8)))
        #expect(saved == "CraTest1297abc")
        var provider = ChromiumSearchEngine(.kagi)
        provider.keyword = "@kagi"
        let searched = K.searching(provider, saved: saved)
        #expect(searched.searchURL("a b") == "https://kagi.com/search?token=CraTest1297abc&q=a%20b")
        #expect(searched.keyword == "@kagi", "still the provider's own row")
        // A token of the engine's own stays; nothing saved changes nothing; other engines never get it.
        let own = K.engine(provider, token: "OwnToken1297")
        #expect(K.searching(own, saved: saved).url == own.url)
        #expect(K.searching(provider, saved: nil).url == provider.url)
        let google = ChromiumSearchEngine(.google)
        #expect(K.searching(google, saved: saved).url == google.url)
        // What the file holds back: the token alone, else nothing.
        #expect(K.fileContents("CraTest1297abc") == Data("CraTest1297abc".utf8))
        #expect(K.saved(fromFile: nil) == nil)
        #expect(K.saved(fromFile: Data("not a token!".utf8)) == nil)
        #expect(K.saved(fromFile: Data()) == nil)
    }
}
