import Foundation

/// The Apple Intelligence row of "More folder icons" (Discussion #915): with Apple Intelligence on, a folder's or a
/// group's Icon tab shows a few SF Symbols that fit its name and its tabs above the grid. The Mac's model never names a
/// symbol of its own: it turns the folder's name and tab titles into a few English keywords, Cra searches the SF
/// Symbols catalog for them (`SFSymbolCatalog`, the picker's own search), and the model then picks from those
/// candidates, in a schema that holds only their names. So every suggestion is a symbol this Mac draws, and the few
/// candidates fit the model's small window. Asking the model is the app's (FolderIconSuggestionService).
public enum FolderIconSuggestion {
    public static let maximumKeywords = 5
    public static let maximumCandidates = 12
    public static let maximumSuggestions = 5
    /// How far down each keyword's search results the candidates go: the best matches come first.
    static let resultsPerKeyword = 4

    /// The row shows only with the switch on and the model there, as every Apple Intelligence feature hides without it.
    public static func offered(enabled: Bool, available: Bool) -> Bool { enabled && available }

    /// The symbol the Icon tab's grid opens on, centred: the folder's own, as a space's Icon tab opens on its symbol,
    /// unless the row shows. The row sits at the top of the grid, so a grid that opened on a symbol further down would
    /// hide it; the grid then opens at its top, and the folder's symbol keeps its marked cell below.
    public static func gridOpensOn(current: String?, rowShown: Bool) -> String? { rowShown ? nil : current }

    /// What the model reads about a folder: its name and its tabs' titles (`GroupAutoColor.titles`).
    public struct Input: Equatable, Sendable {
        public let name: String
        public let titles: [String]

        /// nil for a folder with no name and no tab with a title: nothing to suggest from.
        public init?(name: String?, titles: [String]) {
            let name = (name ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
            guard !name.isEmpty || !titles.isEmpty else { return nil }
            self.name = TidyTitles.clip(name, GroupAutoColor.titleLength, bytes: GroupAutoColor.titleLength * 4)
            self.titles = titles
        }
    }

    // MARK: Keywords

    /// The first call's instructions. The name and the titles come in the prompt, one line each, so a title cannot add an
    /// instruction.
    public static let keywordInstructions = """
    You help pick an icon for a folder of tabs in a web browser. You get the folder's name and the titles of its tabs. \
    Answer with up to 5 short English words for things an icon could show for this folder, the best first: objects or \
    signs, such as airplane, book, music or cart. One word each, also when the name is in another language.
    """

    public static func keywordPrompt(_ input: Input) -> String {
        (["Folder name: " + (input.name.isEmpty ? "none" : input.name), "Tab titles:"] + input.titles.map { "- " + $0 })
            .joined(separator: "\n")
    }

    /// The model's words as search terms: lowercased, letters and digits only, each once, at most `maximumKeywords`.
    public static func keywords(_ answer: [String]) -> [String] {
        var out: [String] = []
        for word in answer {
            let term = word.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
            guard !term.isEmpty, !out.contains(term) else { continue }
            out.append(term)
            if out.count == maximumKeywords { break }
        }
        return out
    }

    // MARK: Candidates

    /// The symbols the model picks from: each keyword's best match in the keywords' order, then each one's second best, and
    /// so on, so every keyword has a place before any has two; each symbol once, at most `maximumCandidates`. The three
    /// names a space draws as Arc's artwork (`ArcSpaceIcon.ionicon`) are left out, as the picker's search leaves them out.
    public static func candidates(keywords: [String], catalog: SFSymbolCatalog) -> [String] {
        let results = keywords.map { catalog.search($0).filter { ArcSpaceIcon.ionicon(forSymbol: $0) == nil } }
        var out: [String] = []
        for rank in 0..<resultsPerKeyword {
            for found in results where rank < found.count && !out.contains(found[rank]) {
                out.append(found[rank])
                if out.count == maximumCandidates { return out }
            }
        }
        return out
    }

    // MARK: The pick

    public static let pickInstructions = """
    You pick icons for a folder of tabs in a web browser. You get the folder's name, the titles of its tabs and a list of \
    SF Symbols names. Answer with the names that fit the folder, the best first, at most 5, only from the list.
    """

    public static func pickPrompt(_ input: Input, candidates: [String]) -> String {
        keywordPrompt(input) + "\nSymbols: " + candidates.joined(separator: ", ")
    }

    /// The row: the names the model gave that are candidates, in its order, each once, at most `maximumSuggestions`. The
    /// schema allows only candidates; this holds for an answer that came another way.
    public static func suggestions(_ answer: [String], candidates: [String]) -> [String] {
        var out: [String] = []
        for name in answer where candidates.contains(name) && !out.contains(name) {
            out.append(name)
            if out.count == maximumSuggestions { break }
        }
        return out
    }
}
