import Foundation
import Testing
@testable import CraCore

/// The icon picker's emoji search (EmojiCatalog, from the snapshot scripts/make-emoji-catalog.py writes).
struct EmojiCatalogTests {
    private func found(_ query: String) -> [String] { EmojiCatalog.search(query).map(\.emoji) }

    /// Arc finds 😨 for "SCARED" as for "fearful": by what people call it, not only by Unicode's name.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"), arguments: [
        ("scared", "😨"), ("fearful", "😨"), ("office", "💼"), ("home", "🏠"), ("kitty", "🐱"), ("doctor", "👩‍⚕️"),
    ])
    func aCommonWordFindsItsEmoji(query: String, emoji: String) {
        #expect(found(query).contains(emoji))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"), arguments: ["SCARED", "  scared ", "Scared\n", "\tsCaReD"])
    func caseAndTheSpacesAroundItDontMatter(query: String) {
        #expect(found(query) == found("scared"))
        #expect(found(query).contains("😨"))
    }

    /// A name's own capitals and accents: "denmark" is Unicode's "flag: Denmark".
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"), arguments: [
        ("denmark", "🇩🇰"), ("DENMARK", "🇩🇰"), ("atm", "🏧"), ("pinata", "🪅"), ("piñata", "🪅"), ("sao tome", "🇸🇹"),
    ])
    func aNamesCapitalsAndAccentsDontMatter(query: String, emoji: String) {
        #expect(found(query).contains(emoji))
    }

    /// Every typed word has to match, each by the name or by a keyword.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aNameWordAndAKeywordCanBeMixed() {
        #expect(found("scared face").contains("😨"))
        #expect(!found("scared briefcase").contains("😨"))
        #expect(found("scared briefcase").isEmpty)
    }

    /// What the name says comes before what only a keyword says, both in the grid's order.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func namesComeBeforeKeywords() throws {
        let results = EmojiCatalog.search("house")
        let named = results.prefix { $0.name.contains("house") }
        #expect(!named.isEmpty)
        #expect(results.count > named.count)
        #expect(!results.dropFirst(named.count).contains { $0.name.contains("house") })
        let order = Dictionary(uniqueKeysWithValues: EmojiCatalog.all.enumerated().map { ($1.emoji, $0) })
        for part in [Array(named), Array(results.dropFirst(named.count))] {
            let places = part.compactMap { order[$0.emoji] }
            #expect(places == places.sorted())
        }
    }

    /// A keyword counts from its start: "ear" is no search for "bear", "year" or "heart".
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aKeywordMatchesFromItsStart() {
        #expect(found("scar").contains("😨"))
        #expect(!found("cared").contains("😨"))
    }

    @Test func nothingTypedFindsNothing() {
        #expect(found("").isEmpty)
        #expect(found("  \n").isEmpty)
        #expect(found("zzzz").isEmpty)
    }

    /// A row the parser skips, or a keyword read as part of the name, would show in the grid or its tooltips.
    @Test func everyRowOfTheSnapshotIsAnEmojiWithItsName() {
        let rows = EmojiCatalog.data.flatMap { $0.1.split(separator: "\n") }
        #expect(EmojiCatalog.all.count == rows.count)
        #expect(rows.count > 1800)
        #expect(Set(EmojiCatalog.all.map(\.emoji)).count == rows.count)
        #expect(EmojiCatalog.categories.map(\.id) == ["smileys", "nature", "food", "activities", "travel", "objects", "symbols", "flags"])
        #expect(!EmojiCatalog.all.contains { $0.name.isEmpty || $0.name.contains("|") })
        #expect(EmojiCatalog.all.first { $0.emoji == "😨" }?.name == "fearful face")
    }

    private func entry(_ emoji: String) throws -> EmojiCatalog.Entry {
        try #require(EmojiCatalog.all.first { $0.emoji == emoji }, "\(emoji)")
    }

    /// Arc's strip under a clicked 👍: the default, then light to dark. Compared by scalars, as Unicode writes them.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"), arguments: [
        ("👍", ["👍", "👍🏻", "👍🏼", "👍🏽", "👍🏾", "👍🏿"]),
        ("☝️", ["☝️", "☝🏻", "☝🏼", "☝🏽", "☝🏾", "☝🏿"]),
        ("👩‍⚕️", ["👩‍⚕️", "👩🏻‍⚕️", "👩🏼‍⚕️", "👩🏽‍⚕️", "👩🏾‍⚕️", "👩🏿‍⚕️"]),
        ("🤝", ["🤝", "🤝🏻", "🤝🏼", "🤝🏽", "🤝🏾", "🤝🏿"]),
        ("🧑‍🤝‍🧑", ["🧑‍🤝‍🧑", "🧑🏻‍🤝‍🧑🏻", "🧑🏼‍🤝‍🧑🏼", "🧑🏽‍🤝‍🧑🏽", "🧑🏾‍🤝‍🧑🏾", "🧑🏿‍🤝‍🧑🏿"]),
    ])
    func aPersonOrAHandComesInFiveTones(emoji: String, tones: [String]) throws {
        #expect(try entry(emoji).tones.map { Array($0.unicodeScalars) } == tones.map { Array($0.unicodeScalars) })
    }

    /// Families have no tones in Unicode, and wrestlers' are newer than the emoji macOS 14 draws.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"), arguments: ["🏠", "😨", "👨‍👩‍👦", "🤼", "🇩🇰"])
    func whatHasOneLookIsPickedByItsClick(emoji: String) throws {
        #expect(try entry(emoji).tones.isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func everyToneIsOneEmojiOfItsOwn() {
        let toned = EmojiCatalog.all.filter(\.hasTones)
        #expect(toned.count > 300)
        for entry in toned {
            #expect(entry.tones.count == 6 && Set(entry.tones).count == 6 && entry.tones.allSatisfy { $0.count == 1 }, "\(entry.emoji)")
        }
    }

    /// The grid opens on, and marks, the emoji of a space that wears it in a tone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aToneBelongsToItsEmoji() {
        func marked(_ icon: String) -> [String] { EmojiCatalog.all.filter { $0.isShown(by: icon) }.map(\.emoji) }
        #expect(marked("👍🏽") == ["👍"])
        #expect(marked("👍") == ["👍"])
        #expect(marked("👩🏿‍⚕️") == ["👩‍⚕️"])
        #expect(marked("🏠") == ["🏠"])
        #expect(marked("").isEmpty)
    }
}
