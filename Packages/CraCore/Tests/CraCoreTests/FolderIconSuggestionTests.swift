@testable import CraCore
import Foundation
import Testing

/// More folder icons' Apple Intelligence row (Discussion #915): the model turns a folder's name and tabs into keywords,
/// the SF Symbols search turns those into candidates, and the model picks only among them.
struct FolderIconSuggestionTests {
    private let catalog = SFSymbolCatalog(platform: .macOS, version: OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0))

    @Test func theRowNeedsTheSwitchAndTheModel() {
        #expect(FolderIconSuggestion.offered(enabled: true, available: true))
        #expect(!FolderIconSuggestion.offered(enabled: false, available: true))
        #expect(!FolderIconSuggestion.offered(enabled: true, available: false))
    }

    /// The row sits at the top of the grid, so a grid that opened on a symbol far down would hide it.
    @Test func theGridOpensAtItsTopWhileTheRowShows() {
        #expect(FolderIconSuggestion.gridOpensOn(current: "music.note", rowShown: true) == nil)
        #expect(FolderIconSuggestion.gridOpensOn(current: "music.note", rowShown: false) == "music.note")
        #expect(FolderIconSuggestion.gridOpensOn(current: nil, rowShown: false) == nil)
    }

    @Test func aFolderWithNoNameAndNoTitlesGivesNothingToAsk() {
        #expect(FolderIconSuggestion.Input(name: nil, titles: []) == nil)
        #expect(FolderIconSuggestion.Input(name: "  \n ", titles: []) == nil)
        #expect(FolderIconSuggestion.Input(name: nil, titles: ["Lisbon - Wikipedia"])?.name == "")
        #expect(FolderIconSuggestion.Input(name: " Lisbon \n trip ", titles: [])?.name == "Lisbon trip")
    }

    /// The name and the titles go in the prompt, each on its own line, never in the instructions.
    @Test func thePromptsCarryTheNameTheTitlesAndTheCandidates() throws {
        let input = try #require(FolderIconSuggestion.Input(name: "Travel", titles: ["Lisbon - Wikipedia", "Tram 28"]))
        #expect(FolderIconSuggestion.keywordPrompt(input) == "Folder name: Travel\nTab titles:\n- Lisbon - Wikipedia\n- Tram 28")
        #expect(FolderIconSuggestion.pickPrompt(input, candidates: ["airplane", "tram"])
            == "Folder name: Travel\nTab titles:\n- Lisbon - Wikipedia\n- Tram 28\nSymbols: airplane, tram")
        let unnamed = try #require(FolderIconSuggestion.Input(name: nil, titles: ["Tram 28"]))
        #expect(FolderIconSuggestion.keywordPrompt(unnamed).hasPrefix("Folder name: none\n"))
        #expect(!FolderIconSuggestion.keywordInstructions.contains("Travel"))
    }

    @Test func keywordsAreCleanSearchTermsEachOnce() {
        #expect(FolderIconSuggestion.keywords(["Airplane", " suit-case! ", "airplane", "", "?!", "map"])
            == ["airplane", "suit case", "map"])
        #expect(FolderIconSuggestion.keywords(["a", "b", "c", "d", "e", "f"]).count == FolderIconSuggestion.maximumKeywords)
    }

    /// Each keyword's best match first, in the keywords' order, then each one's second best.
    @Test func candidatesTakeEachKeywordsBestMatchInTurn() {
        let air = catalog.search("airplane"), music = catalog.search("music")
        let found = FolderIconSuggestion.candidates(keywords: ["airplane", "music"], catalog: catalog)
        #expect(found.first == "airplane")
        #expect(Array(found.prefix(4)) == [air[0], music[0], air[1], music[1]])
        #expect(found.count == min(8, Set(air.prefix(4) + music.prefix(4)).count))
        #expect(Set(found).count == found.count)
        #expect(found.allSatisfy { catalog.symbols.contains($0) })
    }

    @Test func candidatesStopAtTwelveAndSkipArcsArtwork() {
        let words = ["airplane", "music", "book", "cart", "house"]
        let found = FolderIconSuggestion.candidates(keywords: words, catalog: catalog)
        #expect(found.count == FolderIconSuggestion.maximumCandidates)
        // birthday.cake.fill is drawn as Arc's pizza in a space, not as its SF Symbol, so the search leaves it out.
        #expect(catalog.search("birthday cake").contains("birthday.cake.fill"))
        #expect(!FolderIconSuggestion.candidates(keywords: ["birthday cake"], catalog: catalog).contains("birthday.cake.fill"))
        #expect(FolderIconSuggestion.candidates(keywords: [], catalog: catalog).isEmpty)
        #expect(FolderIconSuggestion.candidates(keywords: ["zzqqxx"], catalog: catalog).isEmpty)
    }

    @Test func suggestionsAreOnlyCandidatesInTheModelsOrder() {
        let candidates = ["airplane", "suitcase", "map", "tram", "bed.double", "globe"]
        #expect(FolderIconSuggestion.suggestions(["map", "rocket", "airplane", "map"], candidates: candidates) == ["map", "airplane"])
        #expect(FolderIconSuggestion.suggestions(candidates, candidates: candidates).count == FolderIconSuggestion.maximumSuggestions)
        #expect(FolderIconSuggestion.suggestions([], candidates: candidates).isEmpty)
    }
}
