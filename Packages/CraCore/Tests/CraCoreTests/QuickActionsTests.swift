import CraCore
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
}
