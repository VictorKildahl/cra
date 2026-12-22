import CraCore
import Foundation
import Testing

/// Arc space icons import as the same icon in Cra: emoji, and the Icon tab's glyphs as the SF Symbol
/// in the same slot of Cra's Icon tab, which used to come over as 🗂️.
struct ArcSpaceIconTests {
    static let any: (String) -> Bool = { _ in true }

    /// Arc's Icon tab has 56 glyphs (7 rows of 8), each once; Cra's grid keeps them first, then extras.
    @Test
    func pickerHasArcsFiftySixGlyphs() {
        #expect(ArcSpaceIcon.picker.count == 56)
        #expect(Set(ArcSpaceIcon.picker.map(\.arc)).count == 56)
        #expect(SpaceIcon.pickerSymbols.prefix(56).elementsEqual(ArcSpaceIcon.picker.map(\.symbol)))
        #expect(SpaceIcon.extraPickerSymbols.count == 64)
        #expect(Set(SpaceIcon.pickerSymbols).count == 56 + 64)
        #expect(Set(SpaceIcon.extraPickerSymbols).isDisjoint(with: ArcSpaceIcon.picker.map(\.symbol)))
    }

    @Test(arguments: [
        ("star", "star.fill"), ("flash", "bolt.fill"), ("planet", "globe.americas.fill"), ("cloudOutline", "cloud"),
        ("train", "tram.fill"), ("rss", "dot.radiowaves.up.forward"), ("search", "magnifyingglass"),
    ])
    func iconTabGlyphsBecomeTheirSymbol(arc: String, symbol: String) {
        #expect(ArcSpaceIcon.icon(["icon": arc], symbolExists: Self.any) == .symbol(symbol))
    }

    /// A glyph Cra has no symbol for (Arc's brand marks, a name from a later Arc) keeps an icon.
    @Test(arguments: ["github", "linear", "figma", "someFutureGlyph"])
    func unknownGlyphsGetTheFallback(arc: String) {
        #expect(ArcSpaceIcon.icon(["icon": arc], symbolExists: Self.any) == .emoji("🗂️"))
    }

    /// Emoji read as before: `emoji_v2` first (it holds ZWJ sequences the number can't), then the number.
    @Test
    func emojiReadAsBefore() {
        #expect(ArcSpaceIcon.icon(["emoji_v2": "🧑‍💻", "emoji": 11036], symbolExists: Self.any) == .emoji("🧑‍💻"))
        #expect(ArcSpaceIcon.icon(["emoji": 128038], symbolExists: Self.any) == .emoji("🐦"))
        #expect(ArcSpaceIcon.icon(nil, symbolExists: Self.any) == .none)
        #expect(ArcSpaceIcon.icon([:], symbolExists: Self.any) == .emoji("🗂️"))
    }

    /// Arc's `symbol` case names an SF Symbol: kept when macOS has it, the fallback otherwise.
    @Test
    func symbolCaseNeedsARealSymbol() {
        #expect(ArcSpaceIcon.icon(["symbol": "leaf.fill"], symbolExists: { $0 == "leaf.fill" }) == .symbol("leaf.fill"))
        #expect(ArcSpaceIcon.icon(["symbol": "no.such.symbol"], symbolExists: { $0 == "leaf.fill" }) == .emoji("🗂️"))
    }
}

/// Arc's planet, pizza and skull, which have no SF Symbol (GitHub #944).
struct ArcSpaceIconIoniconTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/944"))
    func arcsGlyphsWithoutAnSFSymbolAreDrawnFromIonicons() {
        // Stored as the stand-in in Arc's slot, so older Cra and the iPhone still draw something.
        #expect(ArcSpaceIcon.symbol(forArcIcon: "planet") == "globe.americas.fill")
        #expect(ArcSpaceIcon.symbol(forArcIcon: "pizza") == "birthday.cake.fill")
        #expect(ArcSpaceIcon.symbol(forArcIcon: "skull") == "theatermasks.fill")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "globe.americas.fill") == "planet")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "birthday.cake.fill") == "pizza")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "theatermasks.fill") == "skull")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "star.fill") == nil)
        // Every stand-in is one of the picker's Arc slots, and none of Cra's extras.
        for name in ArcSpaceIcon.ioniconStandIns.keys {
            #expect(ArcSpaceIcon.picker.contains { $0.symbol == name })
            #expect(!SpaceIcon.extraPickerSymbols.contains(name))
        }
    }
}

/// Arc's shapes icon, a triangle over a circle, came over as `triangle.circle.fill`, a triangle inside a circle
/// (@MadLadLol on X, 21 Dec 2026: "The triangle circle fill icon doesnt look the same in arc").
struct ArcSpaceIconShapesTests {
    @Test func arcsShapesIconIsDrawnFromIonicons() {
        // Stored under the same name as before, so a space imported by an older Cra gets Arc's glyph too.
        #expect(ArcSpaceIcon.icon(["icon": "shapes"], symbolExists: { _ in true }) == .symbol("triangle.circle.fill"))
        #expect(ArcSpaceIcon.ionicon(forSymbol: "triangle.circle.fill") == "shapes")
        // A plain triangle and a plain circle are SF Symbols that look as Arc's do.
        #expect(ArcSpaceIcon.ionicon(forSymbol: "triangle.fill") == nil)
        #expect(ArcSpaceIcon.ionicon(forSymbol: "circle.fill") == nil)
    }
}

/// Arc's albums icon, a stack of cards, came over as an archive box though SF Symbols has the same picture (found
/// 22 Dec 2026 while fixing shapes).
struct ArcSpaceIconAlbumsTests {
    @Test func arcsAlbumsIconIsAStackOfCards() {
        #expect(ArcSpaceIcon.icon(["icon": "albums"], symbolExists: { _ in true }) == .symbol("rectangle.stack.fill"))
        #expect(SpaceIcon.pickerSymbols.contains("rectangle.stack.fill"))
        // A space that has the archive box keeps it, and the picker's search still finds it.
        #expect(ArcSpaceIcon.ionicon(forSymbol: "archivebox.fill") == nil)
        let catalog = SFSymbolCatalog(platform: .macOS, version: OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0))
        #expect(catalog.pickerResults(query: "archive", scope: .suggested, suggestions: SpaceIcon.pickerSymbols).contains("archivebox.fill"))
    }
}
