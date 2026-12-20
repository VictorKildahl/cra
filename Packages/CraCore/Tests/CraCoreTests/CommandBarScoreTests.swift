import CraCore
@testable import CraCore
import Testing

struct CommandBarScoreTests {
    func key(_ title: String, _ url: String, _ host: String) -> CommandBarScore.Key {
        CommandBarScore.Key(title: title.lowercased(), url: url.lowercased(), host: host.lowercased())
    }

    /// GitHub #617: scoring 5,000 tabs on Swift strings took about 16 ms a keystroke. The byte path gives
    /// the String path's score for every query and text, checked here on 20,000 random pairs.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/617"))
    func bytesScoreAsStringsDo() {
        var rng = SplitMix(seed: 617)
        let alphabet = Array("abcdefghij klmnop-./:_0123456789".utf8)
        func word(_ n: Int) -> String { String(decoding: (0..<n).map { _ in alphabet[Int(rng.next() % UInt64(alphabet.count))] }, as: UTF8.self) }
        for _ in 0..<20_000 {
            let title = word(Int(rng.next() % 40)), url = word(Int(rng.next() % 50)), host = word(Int(rng.next() % 12))
            let k = key(title, url, host)
            // Queries from the text itself (prefixes, slices) and random ones.
            let source = [title, url, host][Int(rng.next() % 3)]
            let start = source.isEmpty ? 0 : Int(rng.next() % UInt64(source.count))
            let slice = String(source.dropFirst(start).prefix(1 + Int(rng.next() % 6)))
            for q in [slice, word(1 + Int(rng.next() % 5)), String(title.prefix(3))] where !q.isEmpty {
                let q = q.trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else { continue }
                #expect(CommandBarScore.score(q, k) == CommandBarScore.stringScore(q, k), "\(q) in \(title) | \(url) | \(host)")
            }
        }
    }

    /// Typing a few words with an accent in them ("è possibile che…") made the bar lag: any text that isn't all ASCII
    /// was scored on Swift strings, whose `contains` walks Characters, and at 5,000 history rows that was hundreds of
    /// milliseconds a keystroke. `unicodeScore` skips the rows the NFC bytes rule out and must give `stringScore`'s
    /// answer for every query and text: accents precomposed and not, combining marks with no precomposed form, joined
    /// emoji, "\r\n", a space with a mark on it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/974"))
    func unicodeScoresAsStringsDo() {
        var rng = SplitMix(seed: 1)
        let pieces = ["a", "e", "o", "i", "q", " ", "-", "/", ".", "è", "é", "e\u{301}", "q\u{303}", "à", "ò", "ü", "ß", "ı", "\u{301}",
                      "👨", "👨\u{200D}👩\u{200D}👧", "\u{200D}", "🇮🇹", "\r\n", "\r", "\n", " \u{301}", "ab", "che", "possibile", "仮名", "ح"]
        func text(_ n: Int) -> String { (0..<n).map { _ in pieces[Int(rng.next() % UInt64(pieces.count))] }.joined() }
        for _ in 0..<20_000 {
            let title = text(Int(rng.next() % 16)), url = text(Int(rng.next() % 16)), host = text(Int(rng.next() % 5))
            let k = key(title, url, host)
            let source = [title, url, host][Int(rng.next() % 3)]
            let start = source.isEmpty ? 0 : Int(rng.next() % UInt64(source.count))
            let slice = String(source.dropFirst(start).prefix(1 + Int(rng.next() % 6)))
            for q in [slice, text(1 + Int(rng.next() % 4)), String(title.prefix(3)), slice + " " + text(1 + Int(rng.next() % 3))] {
                let q = q.lowercased().trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else { continue }
                #expect(CommandBarScore.score(q, k) == CommandBarScore.stringScore(q, k), "\(q.debugDescription) in \(title.debugDescription) | \(url.debugDescription)")
            }
        }
    }

    @Test func knownScores() {
        let k = key("React Hooks Guide - GitHub", "github.com/facebook/react", "www.github.com")
        #expect(CommandBarScore.score("react", k) == 100)
        #expect(CommandBarScore.score("hooks", k) == 85)
        #expect(CommandBarScore.score("ooks", k) == 65)
        #expect(CommandBarScore.score("rhg", k) > 25)
        #expect(CommandBarScore.score("git", k) == 95)
        #expect(CommandBarScore.score("react guide", k) == 75)
        #expect(CommandBarScore.score("react -", k) == CommandBarScore.stringScore("react -", k))
        // A word's prefix never reaches past the word.
        #expect(CommandBarScore.score("hooks-", key("react hooks- x", "", "")) == CommandBarScore.stringScore("hooks-", key("react hooks- x", "", "")))
        // Other text goes through String.
        let accented = key("Café Crème", "cafe.example", "cafe.example")
        #expect(CommandBarScore.score("café", accented) == 100 && CommandBarScore.score("crè", accented) == 85)
        #expect(CommandBarScore.score("line", key("first\r\nline", "", "")) == CommandBarScore.stringScore("line", key("first\r\nline", "", "")))
    }

    /// Pasting a page of text into the command bar froze Cra: every word of it was looked for in every row's title
    /// and address, on the main thread, over a minute for 100 KB at 5,000 rows. Text that long was pasted to be
    /// searched or opened, not to find a tab, so it matches no row; text up to the limit matches as before.
    @Test func pastedTextPastTheLimitMatchesNoRow() {
        let page = String(repeating: "lorem ipsum ", count: 200)
        let row = key(page, "https://example.com/" + page.replacingOccurrences(of: " ", with: "-"), "example.com")
        #expect(CommandBarScore.score(page, row) == 0)
        #expect(CommandBarScore.score(page + "\n" + page, key(page + "\n" + page, "", "")) == 0)
        #expect(CommandBarScore.score(String(page.prefix(CommandBarScore.maxQueryBytes)), row) > 0)
        // Text past the limit still has its words: no space is named by a page of text.
        #expect(!CommandBarRanking.namesSpace(page, name: "Work"))
    }

    @Test func canNarrowPreservesEveryMatch() {
        #expect(CommandBarScore.canNarrow(from: "g", to: "g"))
        #expect(CommandBarScore.canNarrow(from: "g", to: "gi"))
        // Crossing from <3 to >=3 turns fuzzy matching on and cannot reuse prior hits.
        #expect(!CommandBarScore.canNarrow(from: "gi", to: "git"))
        #expect(CommandBarScore.canNarrow(from: "git", to: "gith"))
        #expect(CommandBarScore.canNarrow(from: "gith", to: "github"))
        #expect(!CommandBarScore.canNarrow(from: "git", to: "git hub"))
        #expect(!CommandBarScore.canNarrow(from: "git hub", to: "git hubx"))
        #expect(!CommandBarScore.canNarrow(from: "café", to: "caféx"))

        let corpus = [
            key("GitHub - Build software", "github.com/home", "github.com"),
            key("g-i-t fuzzy title", "example.com/1", "example.com"),
            key("React Hooks Guide", "react.dev/hooks", "react.dev"),
            key("GitLab Pipelines", "gitlab.com/ci", "www.gitlab.com"),
            key("Café Crème", "cafe.example/menu", "cafe.example"),
        ]
        for (prev, next) in [("g", "gi"), ("git", "gith"), ("gith", "githu"), ("rea", "reac")] {
            #expect(CommandBarScore.canNarrow(from: prev, to: next))
            let prevHits = corpus.indices.filter { CommandBarScore.score(prev, corpus[$0]) > 0 }
            let narrowed = prevHits.filter { CommandBarScore.score(next, corpus[$0]) > 0 }
            let full = corpus.indices.filter { CommandBarScore.score(next, corpus[$0]) > 0 }
            #expect(narrowed == full, "narrowed \(prev) -> \(next) matches full scan")
        }
    }

    /// The bar searches only the last keystroke's hits when `canNarrow` says it may: a row that matches the longer
    /// query but not the shorter one would be missing from the list. Checked on 20,000 random rows, each with queries
    /// grown one character at a time from its own text and from random letters, against the real scorer.
    @Test func narrowingNeverLosesARow() {
        var rng = SplitMix(seed: 1996)
        let alphabet = Array("abcdefghij klmnop-./:_0123456789".utf8)
        func word(_ n: Int) -> String { String(decoding: (0..<n).map { _ in alphabet[Int(rng.next() % UInt64(alphabet.count))] }, as: UTF8.self) }
        var narrowed = 0
        for _ in 0..<20_000 {
            let title = word(Int(rng.next() % 40)), url = word(Int(rng.next() % 50)), host = word(Int(rng.next() % 12))
            let k = key(title, url, host)
            let source = [title, url, host][Int(rng.next() % 3)]
            let start = source.isEmpty ? 0 : Int(rng.next() % UInt64(source.count))
            for full in [String(source.dropFirst(start).prefix(8)), word(1 + Int(rng.next() % 7))] {
                var previous = ""
                for q in (1...max(1, full.count)).map({ String(full.prefix($0)) }) {
                    defer { previous = q }
                    guard CommandBarScore.canNarrow(from: previous, to: q), CommandBarScore.score(q, k) > 0 else { continue }
                    narrowed += 1
                    #expect(CommandBarScore.score(previous, k) > 0, "\"\(q)\" matches \(title) | \(url) | \(host) but \"\(previous)\" doesn't")
                }
            }
        }
        #expect(narrowed > 1_000, "the queries reached the narrowing path")
    }

    @Test func compactKeyMatchesEdgeCases() {
        // Word-start match appearing after a mid-word occurrence still scores 85.
        let repeatWord = key("foobar bar", "example.com/foobar", "example.com")
        #expect(CommandBarScore.score("bar", repeatWord) == 85)
        #expect(CommandBarScore.score("bar", repeatWord) == CommandBarScore.stringScore("bar", repeatWord))

        // Truncated humanURL with trailing ellipsis stays exact for ASCII and Unicode queries.
        let truncated = key("React Hooks Guide", "github.com/organizations/acme/projects/browser-core/issues/123456…", "www.github.com")
        #expect(truncated.bareHost == "github.com")
        #expect(truncated.words.map(String.init) == ["react", "hooks", "guide"])
        for q in ["react", "hooks", "acme", "123456", "react issues", "…", "git", "www.git"] {
            #expect(CommandBarScore.score(q, truncated) == CommandBarScore.stringScore(q, truncated), "query \(q)")
        }

        // Mixed ASCII title with combining-mark URL never produces false positives.
        let mixed = key("Notes", "example.com/q\u{303}e\u{301}", "example.com")
        for q in ["q", "e", "notes q", "notes e", "é", "q\u{303}"] {
            #expect(CommandBarScore.score(q, mixed) == CommandBarScore.stringScore(q, mixed), "query \(q)")
        }
    }
}

/// A small seeded generator, so the random pairs are the same every run.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
