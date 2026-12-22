@testable import CraCore
import Foundation
import Testing

/// A folder's Change Icon… finds any SF Symbol, as a space's Icon tab does since PR #1185 (asked for on #1185 by
/// brady-sewall, 4 Dec 2026). Arc's 24 folder glyphs stay first in the picker, and an SF Symbol is saved under a key of
/// its own, so a Cra that knows only Arc's glyphs still reads the sidebar.
struct FolderIconPickTests {
    @Test func pickerIDsRoundTrip() {
        for symbol in FolderSymbol.allCases {
            let pick = FolderIconPick.arc(symbol)
            #expect(FolderIconPick(pickerID: pick.pickerID) == pick)
        }
        #expect(FolderIconPick.system("house.fill").pickerID == "house.fill")
        #expect(FolderIconPick(pickerID: "house.fill") == .system("house.fill"))
        // "star" is an SF Symbol too: Arc's own star is "folder:star".
        #expect(FolderIconPick(pickerID: "star") == .system("star"))
        #expect(FolderIconPick(pickerID: "folder:star") == .arc(.star))
        #expect(FolderIconPick(pickerID: "folder:rocket") == nil)
        #expect(FolderIconPick(pickerID: "") == nil)
    }

    /// Arc's 24 folder glyphs first, in Arc's order, then the space picker's symbols, so a folder can wear its
    /// space's icon. Those the space picker draws as Arc's own artwork (planet, pizza, skull, shapes) are left out: on a
    /// folder they would be the SF Symbol, not what the space shows.
    @Test func suggestionsAreArcsFolderGlyphsThenTheSpacePickers() {
        let suggestions = FolderIconPick.pickerSuggestions
        #expect(Array(suggestions.prefix(24)) == FolderSymbol.allCases.map { FolderIconPick.arc($0).pickerID })
        let rest = Array(suggestions.dropFirst(24))
        #expect(rest == SpaceIcon.pickerSymbols.filter { ArcSpaceIcon.ionicon(forSymbol: $0) == nil })
        #expect(rest.count == SpaceIcon.pickerSymbols.count - ArcSpaceIcon.ioniconStandIns.count)
        #expect(Set(suggestions).count == suggestions.count)
        #expect(suggestions.allSatisfy { FolderIconPick(pickerID: $0) != nil })
    }

    @Test func settingAPickClearsTheOtherKind() {
        var folder = SidebarItem.folder("Home", parent: nil)
        folder.folderIconPick = .arc(.code)
        #expect(folder.folderSymbol == .code && folder.folderSystemSymbol == nil)
        folder.folderIconPick = .system("house.fill")
        #expect(folder.folderSymbol == nil && folder.folderSystemSymbol == "house.fill")
        #expect(folder.folderIconPick == .system("house.fill"))
        folder.folderIconPick = .arc(.star)
        #expect(folder.folderSymbol == .star && folder.folderSystemSymbol == nil)
        folder.folderIconPick = nil
        #expect(folder.folderSymbol == nil && folder.folderSystemSymbol == nil && folder.folderIconPick == nil)
    }

    /// Only this Cra writes the SF Symbol, and it clears Arc's glyph as it does, so a folder with both was edited by
    /// hand or merged: the SF Symbol is the newer pick.
    @Test func systemSymbolWinsOverArcsGlyph() {
        var folder = SidebarItem.folder("Both", parent: nil)
        folder.folderSymbol = .star
        folder.folderSystemSymbol = "leaf.fill"
        #expect(folder.folderIconPick == .system("leaf.fill"))
    }

    @Test func systemSymbolSurvivesReloadUnderItsOwnKey() throws {
        var folder = SidebarItem.folder("Home", parent: nil)
        folder.folderIcon = .white
        folder.folderIconPick = .system("house.fill")
        let data = try JSONEncoder().encode(folder)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(json?["folderSystemSymbol"] as? String == "house.fill")
        #expect(json?["folderSymbol"] == nil)
        #expect(json?["folderIcon"] as? String == "white")
        let reloaded = try JSONDecoder().decode(SidebarItem.self, from: data)
        #expect(reloaded == folder)
        #expect(reloaded.folderIconPick == .system("house.fill"))
    }

    @Test func noSystemSymbolWritesNoKey() throws {
        var folder = SidebarItem.folder("Code", parent: nil)
        folder.folderIconPick = .arc(.code)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(folder)) as? [String: Any]
        #expect(json?["folderSystemSymbol"] == nil)
        #expect(json?["folderSymbol"] as? String == "code")
    }

    /// Sync merges the folder's icon as one field: an SF Symbol picked here and Arc's glyph picked on the other Mac
    /// don't both survive, which would leave the folder with the one neither Mac shows.
    @Test func mergeTakesTheIconAsOneField() throws {
        var base = SidebarItem.folder("Home", parent: nil)
        base.folderIconPick = .arc(.star)
        var local = base, remote = base
        local.folderIconPick = .system("house.fill")
        remote.title = "Renamed"
        let merged = try #require(SidebarMerge.mergeItem(base: base, local: local, remote: remote))
        #expect(merged.folderIconPick == .system("house.fill"))
        #expect(merged.folderSymbol == nil)
        #expect(merged.title == "Renamed")

        var remoteIcon = base
        remoteIcon.folderIconPick = .arc(.code)
        remoteIcon.title = "Other"
        let other = try #require(SidebarMerge.mergeItem(base: base, local: base, remote: remoteIcon))
        #expect(other.folderIconPick == .arc(.code))
        #expect(other.folderSystemSymbol == nil)
    }

    @Test func arcFolderIconTypesImportToArcGlyphsSymbolsAndEmojis() {
        for symbol in FolderSymbol.allCases {
            #expect(FolderSymbol.fromArcIcon(symbol.arcIconName) == symbol)
            #expect(FolderIconPick.fromArcIconType(["icon": symbol.arcIconName], symbolExists: { _ in true }) == .arc(symbol))
        }
        #expect(FolderIconPick.fromArcIconType(["icon": "airplane"], symbolExists: { _ in true }) == .arc(.airplane))
        #expect(FolderIconPick.fromArcIconType(["icon": "flash"], symbolExists: { _ in true }) == .arc(.bolt))
        #expect(FolderIconPick.fromArcIconType(["icon": "flag"], symbolExists: { _ in true }) == .system("flag.fill"))
        #expect(FolderIconPick.fromArcIconType(["icon": "github"], symbolExists: { _ in true }) == nil)
        #expect(FolderIconPick.fromArcIconType(["emoji_v2": "🚀"], symbolExists: { _ in true }) == .emoji("🚀"))
        #expect(FolderIconPick.fromArcIconType(["emoji": 0x1F680], symbolExists: { _ in true }) == .emoji("🚀"))
        #expect(FolderIconPick.fromArcIconType(["symbol": "leaf.fill"], symbolExists: { $0 == "leaf.fill" }) == .system("leaf.fill"))
        #expect(FolderIconPick.fromArcIconType(["symbol": "no.such.symbol"], symbolExists: { _ in false }) == nil)
        #expect(FolderIconPick.fromArcIconType(nil, symbolExists: { _ in true }) == nil)
    }
}
