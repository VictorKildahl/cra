import CraCore
import Foundation
import Testing

struct TabReuseTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2179"))
    func matchesOnlyTheFullAddressAndSignInContext() {
        let url = "https://example.test/inbox?account=1#unread"
        let source = UUID(), work = UUID(), personal = UUID(), other = UUID()
        let candidates = [
            TabReuse.Candidate(id: source, url: url, profile: "Work"),
            TabReuse.Candidate(id: personal, url: url, profile: nil),
            TabReuse.Candidate(id: other, url: url + "2", profile: "Work"),
            TabReuse.Candidate(id: work, url: url, profile: "Work"),
        ]
        #expect(TabReuse.match(url, profile: "Work", excluding: source, candidates: candidates) == work)
        #expect(TabReuse.match(url, profile: nil, candidates: candidates) == personal)
        #expect(TabReuse.match(url, profile: "Missing", candidates: candidates) == nil)
        #expect(TabReuse.match("https://example.test/inbox?account=2#unread", profile: "Work", candidates: candidates) == nil)
        #expect(TabReuse.match("https://example.test/inbox?account=1", profile: "Work", candidates: candidates) == nil)
        #expect(TabReuse.match("http://example.test/inbox?account=1#unread", profile: "Work", candidates: candidates) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2179"))
    func choosesTheFirstCandidateWithoutMergingDuplicates() {
        let first = UUID(), second = UUID()
        let candidates = [first, second].map { TabReuse.Candidate(id: $0, url: "https://example.test/", profile: nil) }
        #expect(TabReuse.match("https://example.test/", profile: nil, candidates: candidates) == first)
        #expect(TabReuse.match("https://example.test/", profile: nil, excluding: first, candidates: candidates) == second)
        #expect(TabReuse.match("https://example.test/", profile: nil, candidates: []) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2179"),
          arguments: ["", "about:blank", "chrome://settings", "cra://settings", "javascript:alert(1)", "https:"])
    func neverReusesAnEmptyPopupOrInternalPage(url: String) {
        let candidate = TabReuse.Candidate(id: UUID(), url: url, profile: nil)
        #expect(TabReuse.match(url, profile: nil, candidates: [candidate]) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2179"))
    func settingIsOptInAndSurvivesSavingAndSync() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!AppSettings().reuseExistingTabs && !older.reuseExistingTabs)
        var enabled = older
        enabled.reuseExistingTabs = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(enabled))
        #expect(saved.reuseExistingTabs)
        #expect(older.applyingSynced(saved).reuseExistingTabs)
        #expect(UsageStats.reportedSettings.contains("reuseExistingTabs"))
    }
}
