import CraCore
import Foundation
import Testing

struct QuickActionsTests {
    @Test func onlyTheWholeAliasOpensItsPage() {
        var actions = QuickActions()
        #expect(actions.destinations.isEmpty)
        #expect(actions.save(alias: " Doc ", url: " https://docs.new ") == nil)
        #expect(actions.url(for: "DOC") == "https://docs.new")
        for query in ["do", "docs", "doc ", "doc notes", " doc"] {
            #expect(actions.url(for: query) == nil)
        }
    }

    @Test func editingCannotOverwriteAnotherAlias() {
        var actions = QuickActions(["doc": "https://docs.new", "team": "https://example.com/team"])
        #expect(actions.save(alias: "DOC", url: "https://example.com") != nil)
        #expect(actions.save(alias: "doc", url: "https://example.com", replacing: "team") != nil)
        #expect(actions.url(for: "doc") == "https://docs.new")
        #expect(actions.url(for: "team") == "https://example.com/team")
        let url = "http://example.com:8080/Team?q=a%20b#today"
        #expect(actions.save(alias: "team-2", url: url, replacing: "team") == nil)
        #expect(actions.url(for: "team") == nil)
        #expect(QuickActions(actions.destinations).url(for: "team-2") == url)
        actions.remove("team-2")
        #expect(actions.destinations == ["doc": "https://docs.new"])
    }

    @Test func invalidEntriesStayOutOfTheBarEvenWhenLoadedFromDisk() {
        for alias in ["", "%", "two words", "example.com", "localhost", "--", String(repeating: "a", count: 33)] {
            #expect(QuickActions([alias: "https://example.com"]).destinations.isEmpty)
        }
        for url in ["", "example.com", "https://", "http:///path", "https://bad host", "https://example.com:99999",
                    "https://user@example.com", "file:///tmp", "javascript:alert(1)", "cra://settings", "data:text/plain,hi"] {
            #expect(QuickActions(["doc": url]).destinations.isEmpty)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2181"))
    func dynamicAliasesReceiveOnlyTheirArgumentsAndThePageURL() throws {
        var actions = QuickActions(["work": "https://example.com/team"])
        #expect(actions.save(alias: " GH ", action: .javaScript("return currentURL;")) == nil)
        let query = " \tGH  issue\n123  "
        let invocation = try #require(actions.invocation(for: query, currentURL: "https://github.com/team/app/pulls"))
        #expect(invocation.alias == "gh")
        #expect(invocation.args == ["issue", "123"])
        #expect(invocation.currentURL == "https://github.com/team/app/pulls")
        #expect(actions.invocation(for: "gh", currentURL: "")?.currentURL == nil)
        #expect(actions.invocation(for: "gh", currentURL: nil)?.args == [])
        for query in ["g", "github", "other gh", "work", "work notes", " \n\t "] {
            #expect(actions.invocation(for: query, currentURL: nil) == nil)
        }
        #expect(actions.url(for: "gh") == nil)
        #expect(actions.url(for: "work") == "https://example.com/team")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2181"))
    func aliasesAreUniqueAcrossBothDestinationTypes() {
        var actions = QuickActions(["work": "https://example.com/team"])
        #expect(actions.save(alias: "work", action: .javaScript("return currentURL;")) != nil)
        #expect(actions.save(alias: "gh", action: .javaScript("return currentURL;")) == nil)
        #expect(actions.save(alias: "gh", url: "https://github.com") != nil)
        #expect(actions.save(alias: "work", action: .javaScript("return currentURL;"), replacing: "work") == nil)
        #expect(actions.url(for: "work") == nil)
        #expect(actions.invocation(for: "work", currentURL: nil) != nil)
        #expect(actions.save(alias: "repo", url: "https://github.com", replacing: "work") == nil)
        #expect(actions.invocation(for: "work", currentURL: nil) == nil)
        #expect(actions.url(for: "repo") == "https://github.com")
        #expect(actions.save(alias: "gh", action: .javaScript("  "), replacing: "gh") != nil)
        #expect(actions.entries["gh"] == .javaScript("return currentURL;"))
        actions.remove("gh")
        #expect(actions.invocation(for: "gh 123", currentURL: nil) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2181"))
    func legacyAliasesKeepTheirStringFormatWhenSaved() throws {
        let legacy = ["doc": "https://docs.new", "team": "https://example.com/team"]
        let actions = QuickActions(try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(legacy)))
        #expect(actions.destinations == legacy)
        #expect(try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(actions.destinations)) == legacy)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2181"))
    func separateFilesShareOneAliasNamespace() throws {
        let urls = ["doc": "https://docs.new", "work": "https://example.com/team"]
        let scripts = ["work": "return currentURL;", "gh": "return 'https://github.com';",
                       "empty": " \n ", "two words": "return null;", "UPPER": "return null;"]
        let actions = QuickActions(urls, scripts: scripts)
        #expect(actions.destinations == urls)
        #expect(actions.scripts == ["gh": scripts["gh"]!])
        #expect(actions.entries.count == 3)
        #expect(actions.invocation(for: "work", currentURL: nil) == nil)

        let savedURLs = try JSONEncoder().encode(actions.destinations)
        let savedScripts = try JSONEncoder().encode(actions.scripts)
        let older = try JSONDecoder().decode([String: String].self, from: savedURLs)
        let reloaded = QuickActions(older, scripts: try JSONDecoder().decode([String: String].self, from: savedScripts))
        #expect(older == urls)
        #expect(reloaded == actions)
    }
}
