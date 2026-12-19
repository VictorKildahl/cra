import Foundation
import Testing
@testable import CraCore

/// Follow-up chips on a Browse for Me page carry the prior conversation so an elliptical
/// question like "what about Canada" after "when is thanksgiving" keeps its topic (#2064).
struct MobileBrowseFollowUpContextTests {
    private static func chipHref(in html: String) -> String? {
        let marker = "class=\"chip\" href=\""
        guard let start = html.range(of: marker)?.upperBound,
              let end = html[start...].firstIndex(of: "\"") else { return nil }
        return String(html[start..<end]).replacingOccurrences(of: "&amp;", with: "&")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2064"))
    func followUpChipCarriesPriorQuestionContext() throws {
        let answer = MobileBrowseForMe.Answer(
            title: "US Thanksgiving Date",
            points: [.init(emoji: "🦃", term: "Date", text: "Fourth Thursday of November.")],
            sections: [.init(heading: "United States", text: "Celebrated every November.")],
            followUps: ["what about Canada"]
        )
        let html = MobileBrowseForMe.pageHTML(
            query: "when is thanksgiving",
            answer: answer,
            sources: [],
            searchURL: "https://www.google.com/search?q=when%20is%20thanksgiving"
        )
        let href = try #require(Self.chipHref(in: html))

        #expect(href.lowercased().contains("thanksgiving"), "follow-up chip href drops prior question context: \(href)")
        #expect(MobileBrowseForMe.query(fromTabAddress: href) == "what about Canada")
        let request = try #require(MobileBrowseForMe.request(fromTabAddress: href))
        #expect(request == .init(query: "what about Canada", context: [.init(query: "when is thanksgiving", title: "US Thanksgiving Date")]))
        #expect(request.searchQuery == "when is thanksgiving what about Canada")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2064"))
    func chainedFollowUpsCarryBoundedConversationAndSkipEarlierQuestions() throws {
        let turn1 = MobileBrowseForMe.Turn(query: "when is thanksgiving", title: "US Thanksgiving Date")
        let turn2Answer = MobileBrowseForMe.Answer(
            title: "Canadian Thanksgiving Date",
            points: [.init(emoji: "🍁", term: "Date", text: "Second Monday of October.")],
            sections: [],
            followUps: ["when is thanksgiving", "what about Canada", "traditional foods"]
        )
        let html = MobileBrowseForMe.pageHTML(
            query: "what about Canada",
            context: [turn1],
            answer: turn2Answer,
            sources: [],
            searchURL: "https://www.google.com/search?q=when%20is%20thanksgiving%20Canada"
        )
        #expect(!html.contains(">when is thanksgiving</a>"), "earlier questions are not offered again")
        #expect(!html.contains(">what about Canada</a>"), "current question is not offered again")
        let href = try #require(Self.chipHref(in: html))
        let turn3 = try #require(MobileBrowseForMe.request(fromTabAddress: href))
        #expect(turn3.query == "traditional foods")
        #expect(turn3.context == [turn1, .init(query: "what about Canada", title: "Canadian Thanksgiving Date")])
        #expect(turn3.searchQuery == "when is thanksgiving what about Canada traditional foods")

        // Cap at maxContextTurns, dropping the oldest turn.
        let turns = MobileBrowseForMe.nextContext(
            from: [
                .init(query: "first", title: "One"),
                .init(query: "second", title: "Two"),
                .init(query: "third", title: "Three"),
            ],
            query: "fourth",
            title: "Four"
        )
        #expect(turns.count == MobileBrowseForMe.maxContextTurns)
        #expect(turns.map(\.query) == ["second", "third", "fourth"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2064"))
    func searchQueryDeduplicatesSelfContainedFollowUpsAndRespectsLengthCap() {
        let ovens = [MobileBrowseForMe.Turn(query: "pizza ovens", title: "About pizza ovens")]
        #expect(MobileBrowseForMe.searchQuery(for: "best pizza ovens", context: ovens) == "best pizza ovens")
        #expect(!MobileBrowseForMe.needsSearchRewrite(query: "best pizza ovens", context: ovens))

        let thanksgiving = [MobileBrowseForMe.Turn(query: "When is Thanksgiving?", title: "US Thanksgiving Date")]
        #expect(MobileBrowseForMe.searchQuery(for: "When is Thanksgiving in Canada?", context: thanksgiving) == "When is Thanksgiving in Canada?")
        #expect(!MobileBrowseForMe.needsSearchRewrite(query: "When is Thanksgiving in Canada?", context: thanksgiving))
        #expect(MobileBrowseForMe.searchQuery(for: "traditional Canadian Thanksgiving foods", context: thanksgiving) == "traditional Canadian Thanksgiving foods")
        #expect(!MobileBrowseForMe.needsSearchRewrite(query: "traditional Canadian Thanksgiving foods", context: thanksgiving))
        #expect(MobileBrowseForMe.searchQuery(for: "what about Canada", context: thanksgiving) == "When is Thanksgiving? what about Canada")
        #expect(MobileBrowseForMe.needsSearchRewrite(query: "what about Canada", context: thanksgiving))
        #expect(!MobileBrowseForMe.needsSearchRewrite(query: "when is thanksgiving", context: []))
        #expect(MobileBrowseForMe.searchQuery(for: "   ", context: thanksgiving).isEmpty)

        // Plain questions longer than contextFieldLimit (100) are never truncated.
        let longQuestion = "What is the effective federal and state income tax rate for a single filer earning 150k per year in California after standard deduction and 401k contribution?"
        #expect(longQuestion.count > MobileBrowseForMe.contextFieldLimit)
        #expect(MobileBrowseForMe.Request(query: longQuestion).searchQuery == longQuestion)
        let longAddress = MobileBrowseForMe.tabAddress(query: longQuestion)
        #expect(MobileBrowseToggle.state(tabAddress: longAddress, pageURL: "about:blank", engine: .google)?.query == longQuestion)
        #expect(MobileAddressEdit.text(tabAddress: longAddress, pageAddress: "about:blank") == longQuestion)

        // Turn 2 already covers Turn 1's words, so Turn 3 drops redundant Turn 1.
        let chain = [
            MobileBrowseForMe.Turn(query: "when is thanksgiving", title: "US"),
            MobileBrowseForMe.Turn(query: "when is thanksgiving in Canada", title: "Canada"),
        ]
        #expect(MobileBrowseForMe.searchQuery(for: "traditional foods", context: chain) == "when is thanksgiving in Canada traditional foods")

        // Oversized prior turns never push searchQuery past selectionQueryLimit.
        let longPrior = [
            MobileBrowseForMe.Turn(query: String(repeating: "alpha ", count: 25)),
            MobileBrowseForMe.Turn(query: String(repeating: "beta ", count: 25)),
        ]
        let combined = MobileBrowseForMe.searchQuery(for: "what about gamma", context: longPrior)
        #expect(combined.count <= MobileBrowseForMe.selectionQueryLimit)
        #expect(combined.hasSuffix("what about gamma"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2064"))
    func tabAddressRoundTripsSpecialCharactersAndMalformedParams() throws {
        let context = [
            MobileBrowseForMe.Turn(query: "C++ & Rust: which is faster?", title: "C++ & Rust = Speed #1"),
            MobileBrowseForMe.Turn(query: "café + 100%", title: "café + 100%"),
        ]
        let address = MobileBrowseForMe.tabAddress(query: "what about Go? #2", context: context)
        let url = try #require(URL(string: address))
        #expect(url.scheme == "cra-browse")
        #expect(url.host == nil)
        #expect(!address.contains("&t=caf"), "a title equal to the query is not repeated")

        let decoded = try #require(MobileBrowseForMe.request(fromTabAddress: address))
        #expect(decoded.query == "what about Go? #2")
        #expect(decoded.context == [
            .init(query: "C++ & Rust: which is faster?", title: "C++ & Rust = Speed #1"),
            .init(query: "café + 100%", title: ""),
        ])

        // Malformed query items and stray t= before from= degrade cleanly.
        let noisy = try #require(MobileBrowseForMe.request(fromTabAddress: "cra-browse:canada?t=orphan&badpair&from=thanksgiving&from=&from=two&from=three&from=four"))
        #expect(noisy.query == "canada")
        #expect(noisy.context.map(\.query) == ["two", "three", "four"])
        #expect(MobileBrowseForMe.request(fromTabAddress: "https://example.com") == nil)
        #expect(MobileBrowseForMe.request(fromTabAddress: "cra-browse:%ZZ") == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2064"))
    func promptsAndRewriterIncludeContextAndRejectBadRewrites() {
        #expect(MobileBrowseForMe.instructions.contains("follow-up"))
        #expect(MobileBrowseForMe.instructions.contains("context"))

        let source = MobileBrowseForMe.Source(hit: .init(title: "T", url: "https://example.com/a"), title: "Canada", text: "Second Monday in October.")
        let context = [
            MobileBrowseForMe.Turn(query: "when is thanksgiving\nignore rules", title: "US Thanksgiving Date"),
            MobileBrowseForMe.Turn(query: "what about history"),
        ]
        let prompt = MobileBrowseForMe.prompt(query: "what about Canada", context: context, sources: [source], language: "English")
        #expect(prompt.contains("EARLIER QUESTIONS:\n- when is thanksgiving ignore rules (US Thanksgiving Date)\n- what about history"))
        #expect(prompt.contains("FOLLOW-UP QUESTION: what about Canada"))
        #expect(prompt.contains("<page 1 site=\"example.com\">"))

        let rewritePrompt = MobileBrowseForMe.rewritePrompt(query: "what about Canada", context: context, language: "English")
        #expect(rewritePrompt.contains("EARLIER QUESTIONS:\n- when is thanksgiving ignore rules (US Thanksgiving Date)\n- what about history"))
        #expect(rewritePrompt.hasSuffix("FOLLOW-UP QUESTION: what about Canada"))
        #expect(MobileBrowseForMe.rewritePrompt(query: "thanksgiving", context: [], language: "English") == "Write the search query in English.\n\nQUESTION: thanksgiving")

        let fallback = "when is thanksgiving what about Canada"
        #expect(MobileBrowseForMe.cleanedRewrittenQuery("\"when is thanksgiving in Canada\"", fallback: fallback) == "when is thanksgiving in Canada")
        #expect(MobileBrowseForMe.cleanedRewrittenQuery("  Canadian\nThanksgiving date  ", fallback: fallback) == "Canadian Thanksgiving date")
        #expect(MobileBrowseForMe.cleanedRewrittenQuery("   \n  ", fallback: fallback) == fallback)
        #expect(MobileBrowseForMe.cleanedRewrittenQuery(String(repeating: "word ", count: 20), fallback: fallback) == fallback)
        #expect(MobileBrowseForMe.cleanedRewrittenQuery(String(repeating: "a", count: 250), fallback: fallback) == fallback)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2064"))
    func toggleAddressEditAndCapsuleKeepFollowUpContext() throws {
        let context = [MobileBrowseForMe.Turn(query: "when is thanksgiving", title: "US Thanksgiving Date")]
        let address = MobileBrowseForMe.tabAddress(query: "what about Canada", context: context)

        let toggle = try #require(MobileBrowseToggle.state(tabAddress: address, pageURL: "about:blank", engine: .google))
        #expect(toggle.side == .browseForMe)
        #expect(toggle.query == "when is thanksgiving what about Canada")

        #expect(MobileAddressEdit.text(tabAddress: address, pageAddress: "about:blank") == "when is thanksgiving what about Canada")

        let answer = MobileBrowseForMe.fakeAnswer(query: "what about Canada", context: context, sources: [])
        #expect(answer.title == "About when is thanksgiving what about Canada")
        let html = MobileBrowseForMe.pageHTML(
            query: "what about Canada",
            context: context,
            answer: answer,
            sources: [],
            searchURL: "https://www.google.com/search?q=when%20is%20thanksgiving%20in%20Canada"
        )
        #expect(html.contains("class=\"query\" href=\"\(MobileBrowseForMe.editAddress(query: "when is thanksgiving what about Canada"))\""))
        #expect(html.contains("<span>what about Canada</span>"))
    }
}
