import Foundation
import Testing
@testable import CraCore

/// The icon picker's search over every SF Symbol (SFSymbolCatalog, from the snapshot
/// scripts/make-sf-symbol-catalog.py writes).
private func os(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
    OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
}

struct SFSymbolCatalogTests {
    private let newest = SFSymbolCatalog(platform: .macOS, version: os(99, 0))
    private let sonoma = SFSymbolCatalog(platform: .macOS, version: os(14, 0))

    /// A row the parser skips, or a release the table doesn't know, would quietly drop a symbol.
    @Test func everyRowOfTheSnapshotReachesTheNewestOS() {
        let rows = SFSymbolCatalog.rowData.split(separator: "\n").count
        #expect(newest.symbols.count == rows)
        #expect(rows > 5000)
        #expect(Set(newest.symbols).count == newest.symbols.count)
        for entry in SFSymbolCatalog.rowData.split(separator: "\n") {
            let release = String(entry.split(separator: "|", omittingEmptySubsequences: false)[1])
            #expect(SFSymbolCatalog.releaseData[release] != nil, "\(entry)")
        }
    }

    @Test func anOlderMacLeavesOutWhatItCantDraw() {
        #expect(newest.symbols.contains("envelope.and.hand.raised"))  // SF Symbols 7, macOS 26
        #expect(!sonoma.symbols.contains("envelope.and.hand.raised"))
        #expect(sonoma.symbols.contains("house"))
        #expect(!sonoma.symbols.contains("person.crop.square.badge.camera"))  // macOS 14.1
        #expect(SFSymbolCatalog(platform: .macOS, version: os(14, 1)).symbols.contains("person.crop.square.badge.camera"))
        #expect(sonoma.symbols.count < newest.symbols.count)
    }

    /// `mic.fill` became `microphone.fill` in macOS 15. An older Mac only knows the old name, so
    /// its catalog has to offer that one.
    @Test func aRenamedSymbolKeepsItsOldNameOnAnOlderMac() {
        #expect(newest.symbols.contains("microphone.fill"))
        #expect(!newest.symbols.contains("mic.fill"))
        #expect(sonoma.symbols.contains("mic.fill"))
        #expect(!sonoma.symbols.contains("microphone.fill"))
        #expect(sonoma.search("mic").contains("mic.fill"))
        #expect(sonoma.search("dictation").contains("mic"))
        let communication = sonoma.search("", in: "communication")
        #expect(communication.contains("mic.fill"))
        #expect(Set(sonoma.symbols).count == sonoma.symbols.count)
    }

    /// macOS 14 is Cra's oldest and draws the picker's whole list, so the search there should find
    /// it too. The three exceptions: an old spelling of `square.fill.on.square.fill` (found under
    /// that name) and two symbols Apple restricts to its own products.
    @Test func theOldestMacFindsThePickersOwnList() {
        let found = Set(sonoma.symbols)
        #expect(SpaceIcon.pickerSymbols.filter { !found.contains($0) } == ["square.on.square.fill", "video.fill", "iphone"])
        #expect(found.contains("square.fill.on.square.fill"))
    }

    @Test func theIPhoneGoesByItsOwnVersions() {
        // 2023.1 is macOS 14.1 and iOS 17.1.
        #expect(!SFSymbolCatalog(platform: .iOS, version: os(17, 0)).symbols.contains("person.crop.square.badge.camera"))
        #expect(SFSymbolCatalog(platform: .iOS, version: os(17, 1)).symbols.contains("person.crop.square.badge.camera"))
        #expect(!SFSymbolCatalog(platform: .iOS, version: os(14, 1)).symbols.contains("person.crop.square.badge.camera"))
    }

    @Test(arguments: [
        ("14.0", 14, 0, true), ("14.1", 14, 0, false), ("13.3", 14, 0, true), ("10.15", 11, 0, true),
        ("26.0", 15, 7, false), ("26", 26, 0, true), ("", 99, 0, false),
    ])
    func versionsCompareByMajorThenMinor(text: String, major: Int, minor: Int, drawn: Bool) {
        #expect(SFSymbolCatalog.version(text, isAtMost: os(major, minor)) == drawn)
    }

    @Test func keywordsFindSymbolsByWhatTheyShow() {
        #expect(newest.search("home").contains("house"))
        #expect(newest.search("HOME").contains("house"))
        #expect(newest.search("favorite").contains("star.fill"))
    }

    @Test func everyWordHasToMatch() {
        let both = newest.search("house fill")
        #expect(both.contains("house.fill"))
        #expect(!both.contains("house"))
        #expect(newest.search("house zzzz").isEmpty)
    }

    /// Return picks the first result, so a symbol's own name has to find it first.
    @Test(arguments: ["star", "heart", "house", "folder", "gear", "cloud", "book"])
    func theSymbolNamedAsTypedComesFirst(name: String) {
        #expect(newest.search(name).first == name)
    }

    /// Shorter names lead, and `moon.stars`, where a part only starts with the word, comes after
    /// every name that has `star` as a whole part.
    @Test func closerNamesComeFirst() throws {
        let results = newest.search("star")
        #expect(results.prefix(2) == ["star", "star.fill"])
        let lastWhole = try #require(results.lastIndex { $0.split(separator: ".").contains("star") })
        let firstPrefix = try #require(results.firstIndex(of: "moon.stars"))
        #expect(lastWhole < firstPrefix)
        #expect(newest.search("house fill").first == "house.fill")
        #expect(newest.search("fill house").first == "house.fill")
    }

    /// "home" is a keyword of `house` and also sits inside "tachometer". The keyword wins, but
    /// letters inside a word still match ("code" finds `qrcode`).
    @Test func keywordsComeBeforeLettersInsideAWord() throws {
        let results = newest.search("home")
        #expect(results.first == "house")
        let tachometer = try #require(results.firstIndex(of: "tachometer"))
        #expect(results[tachometer...].allSatisfy { $0.contains("home") })
        #expect(results[..<tachometer].contains("house.fill"))
        #expect(newest.search("code").contains("qrcode"))
    }

    /// Name matches come before keyword matches: every `star` before `sparkles`.
    @Test func nameMatchesComeBeforeKeywordMatches() throws {
        let results = newest.search("favorite")
        #expect(results.contains("star.fill"))
        let star = newest.search("star")
        let lastNamed = try #require(star.lastIndex { name in name.split(separator: ".").contains { $0.hasPrefix("star") } })
        let firstOther = star.firstIndex { name in !name.split(separator: ".").contains { $0.hasPrefix("star") } }
        if let firstOther { #expect(lastNamed < firstOther) }
    }

    /// The second word of "credit card" finds the symbol too, and keywords match in any case (COVID).
    @Test func everyWordOfAKeywordMatches() {
        let row = SFSymbolCatalog.rowData.split(separator: "\n").first { line in
            line.split(separator: "|", omittingEmptySubsequences: false)[3].split(separator: ",").contains { $0.contains(" ") }
        }
        let fields = row?.split(separator: "|", omittingEmptySubsequences: false) ?? []
        let name = String(fields.first ?? "")
        let second = (fields.count > 3 ? fields[3] : "").split(separator: ",").first { $0.contains(" ") }?.split(separator: " ").last.map(String.init) ?? ""
        #expect(!second.isEmpty)
        #expect(newest.search(second).contains(name), "\(second) should find \(name)")
        #expect(newest.search("covid").contains("syringe"))
    }

    @Test func anEmptyQueryBrowsesInOrder() {
        #expect(newest.search("") == newest.symbols)
        #expect(newest.search("   ") == newest.symbols)
    }

    @Test func aCategoryNarrowsTheSearch() throws {
        let weather = try #require(newest.categories.first { $0.id == "weather" })
        #expect(weather.title == "Weather")
        let all = newest.search("", in: weather.id)
        #expect(all.contains("cloud.sun"))
        #expect(!all.contains("house"))
        #expect(newest.search("sun", in: weather.id).allSatisfy(all.contains))
        #expect(newest.search("", in: "nosuchcategory").isEmpty)
    }

    /// What the SF Symbols app keeps apart stays out: showcase categories, symbols Apple allows only
    /// for its own products, and script or right-to-left variants.
    @Test func theSnapshotLeavesOutWhatThePickerShouldntOffer() {
        let ids = Set(newest.categories.map(\.id))
        #expect(ids.isDisjoint(with: ["all", "whatsnew", "draw", "variable", "multicolor"]))
        #expect(ids.isSuperset(of: ["communication", "weather", "objectsandtools", "nature", "arrows"]))
        #expect(newest.categories.first { $0.id == "objectsandtools" }?.title == "Objects & Tools")
        #expect(!newest.symbols.contains("iphone"))
        #expect(!newest.symbols.contains("video.fill"))
        let locales: Set<String> = ["ar", "he", "hi", "ja", "ko", "rtl", "th", "zh"]
        #expect(!newest.symbols.contains { locales.contains(String($0.split(separator: ".").last ?? "")) })
    }

    @Test func anOlderOSKeepsOnlyCategoriesItHasSymbolsFor() {
        for category in sonoma.categories { #expect(!sonoma.search("", in: category.id).isEmpty, "\(category.id)") }
        let beforeSFSymbols = SFSymbolCatalog(platform: .macOS, version: os(10, 14))
        #expect(beforeSFSymbols.symbols.isEmpty)
        #expect(beforeSFSymbols.categories.isEmpty)
    }
}

/// The Icon tab of the space icon picker: its own list until something is typed, then every symbol.
struct SFSymbolPickerScopeTests {
    private let catalog = SFSymbolCatalog(platform: .macOS, version: os(99, 0))
    private let suggestions = SpaceIcon.pickerSymbols

    @Test func theTabOpensOnThePickersOwnList() {
        #expect(catalog.pickerResults(query: "", scope: .suggested, suggestions: suggestions) == suggestions)
        #expect(catalog.pickerResults(query: "  ", scope: .suggested, suggestions: suggestions) == suggestions)
    }

    @Test func typingOnTheSuggestionsSearchesEverySymbol() {
        let results = catalog.pickerResults(query: "home", scope: .suggested, suggestions: suggestions)
        #expect(results == catalog.search("home"))
        #expect(results.contains("house"))
    }

    @Test func allAndACategoryBrowseTheCatalog() {
        #expect(catalog.pickerResults(query: "", scope: .all, suggestions: suggestions).count
            == catalog.symbols.count - ArcSpaceIcon.ioniconStandIns.count)
        #expect(catalog.pickerResults(query: "sun", scope: .category("weather"), suggestions: suggestions)
            == catalog.search("sun", in: "weather"))
    }

    @Test func aSymbolFromTheSearchOpensOnAll() {
        #expect(catalog.openingScope(current: nil, suggestions: suggestions) == .suggested)
        #expect(catalog.openingScope(current: "star.fill", suggestions: suggestions) == .suggested)
        #expect(catalog.openingScope(current: "cloud.sun.rain", suggestions: suggestions) == .all)
        // An alias or a symbol this OS can't draw isn't in the catalog either: the list is a better start.
        #expect(catalog.openingScope(current: "not.a.symbol", suggestions: suggestions) == .suggested)
    }

    /// Three names in the list are drawn as Arc's planet, pizza and skull (#944). They stay in
    /// the list but not in search results, where "cake" would show a pizza.
    @Test func arcsStandInsStayOutOfTheSearch() {
        let standIns = ["globe.americas.fill", "birthday.cake.fill", "theatermasks.fill"]
        for name in standIns {
            #expect(ArcSpaceIcon.ionicon(forSymbol: name) != nil)
            #expect(suggestions.contains(name))
            #expect(catalog.pickerResults(query: "", scope: .suggested, suggestions: suggestions).contains(name))
            #expect(!catalog.pickerResults(query: "", scope: .all, suggestions: suggestions).contains(name))
        }
        #expect(!catalog.pickerResults(query: "cake", scope: .suggested, suggestions: suggestions).contains("birthday.cake.fill"))
        #expect(catalog.pickerResults(query: "cake", scope: .suggested, suggestions: suggestions).contains("birthday.cake"))
        #expect(!catalog.pickerResults(query: "theater", scope: .all, suggestions: suggestions).contains("theatermasks.fill"))
        #expect(catalog.returnPick(query: "birthday cake fill", scope: .all, suggestions: suggestions) != "birthday.cake.fill")
    }

    /// Return picks the first match, and nothing while the field is empty.
    @Test func returnPicksTheFirstMatchOfASearch() {
        #expect(catalog.returnPick(query: "star", scope: .suggested, suggestions: suggestions) == "star")
        #expect(catalog.returnPick(query: "sun", scope: .category("weather"), suggestions: suggestions)
            == catalog.search("sun", in: "weather").first)
        #expect(catalog.returnPick(query: "", scope: .suggested, suggestions: suggestions) == nil)
        #expect(catalog.returnPick(query: "  ", scope: .all, suggestions: suggestions) == nil)
        #expect(catalog.returnPick(query: "zzzz", scope: .all, suggestions: suggestions) == nil)
    }
}
