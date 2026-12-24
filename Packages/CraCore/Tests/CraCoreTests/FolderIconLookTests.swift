@testable import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "More folder icons" (Discussion #915), off by default: a folder takes an emoji, and its icon sits
/// inside the folder, as in Arc, or replaces it. Off, every folder looks as in Arc.
struct FolderIconLookTests {
    /// Labels that fit leave the picker as Arc's: 272 pt and eight columns. "Dans le dossier | À la place du dossier"
    /// needs 290 pt, and the picker grows with it.
    @Test func thePickerGrowsOnlyForLabelsThatDoNotFit() {
        for footer in [220.0, 226, 248] {
            #expect(IconPickerWidth.fitting(footer: footer) == 272)
        }
        #expect(IconPickerWidth.columns(in: 272) == 8)
        #expect(IconPickerWidth.fitting(footer: 250) == 303, "never wider without a whole column more")
        #expect(IconPickerWidth.columns(in: 303) == 9)
        #expect(IconPickerWidth.fitting(footer: 290) == 314)
        #expect(IconPickerWidth.columns(in: 314) == 9)
        #expect(IconPickerWidth.columns(in: 340) == 10)
    }

    /// "Эмодзи | Значок | Изображение" needs 243 pt where English has 160: the tabs ran under the trash button, which was
    /// drawn over the last word. English, French and Chinese keep Arc's 160 and 272.
    @Test func thePickerGrowsForTabsThatWouldReachTheTrashButton() {
        for labels in [[34.6, 26.8, 38.7], [35, 35, 39], [52, 26, 26]] {
            #expect(IconPickerWidth.tabs(labels: labels, standard: 160) == 160)
        }
        #expect(IconPickerWidth.fitting(header: 160 + 30) == 272)
        let russian = IconPickerWidth.tabs(labels: [51.2, 48, 92], standard: 160)
        #expect(russian == 243)
        #expect(IconPickerWidth.fitting(header: russian + 30) == 303)
        #expect(IconPickerWidth.fitting(header: russian + 30, footer: 290) == 314, "the wider of the two decides")
        #expect(IconPickerWidth.tabs(labels: [51.2, 48], standard: 108) == 134, "a folder's two tabs")
    }

    @Test func theSwitchIsOffUntilTurnedOn() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"folderCards": true}"#.utf8))
        #expect(!old.moreFolderIcons)
        #expect(!AppSettings().moreFolderIcons)
        var on = AppSettings()
        on.moreFolderIcons = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        #expect(back.moreFolderIcons)
        #expect(UsageStats.reportedSettings.contains("moreFolderIcons"))
        #expect(SettingsIndex.entries.contains { $0.title == "More folder icons" })
    }

    @Test func anEmojiHasAPickerIDOfItsOwn() {
        #expect(FolderIconPick.emoji("🍕").pickerID == "emoji:🍕")
        #expect(FolderIconPick(pickerID: "emoji:🍕") == .emoji("🍕"))
        #expect(FolderIconPick(pickerID: "emoji:") == nil)
        // An SF Symbol and Arc's glyph keep theirs.
        #expect(FolderIconPick(pickerID: "folder:star") == .arc(.star))
        #expect(FolderIconPick(pickerID: "star") == .system("star"))
    }

    @Test func anEmojiClearsTheSymbolsAndASymbolClearsTheEmoji() {
        var folder = SidebarItem.folder("Food", parent: nil)
        folder.folderIconPick = .system("fork.knife")
        folder.folderIconPick = .emoji("🍕")
        #expect(folder.folderEmoji == "🍕" && folder.folderSymbol == nil && folder.folderSystemSymbol == nil)
        #expect(folder.folderIconPick == .emoji("🍕"))
        folder.folderIconPick = .arc(.cutlery)
        #expect(folder.folderEmoji == nil && folder.folderSymbol == .cutlery)
        folder.folderIconPick = .emoji("🍕")
        folder.folderIconPick = nil
        #expect(folder.folderEmoji == nil && folder.folderSymbol == nil && folder.folderSystemSymbol == nil)
    }

    /// Only a Cra with the switch writes the emoji, and it clears the symbols as it does: a folder with both was edited by
    /// hand or merged, and the emoji is the newest pick.
    @Test func anEmojiWinsOverASymbol() {
        var folder = SidebarItem.folder("Both", parent: nil)
        folder.folderSystemSymbol = "leaf.fill"
        folder.folderSymbol = .star
        folder.folderEmoji = "🌿"
        #expect(folder.folderIconPick == .emoji("🌿"))
    }

    /// Keys of their own, written only when set, so a Cra from before them reads the folder as one with no icon.
    @Test func theEmojiAndReplaceAreSavedUnderKeysOfTheirOwn() throws {
        var folder = SidebarItem.folder("Food", parent: nil)
        folder.folderIconPick = .emoji("🍕")
        folder.folderIconReplaces = true
        let data = try JSONEncoder().encode(folder)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(json?["folderEmoji"] as? String == "🍕")
        #expect(json?["folderIconReplaces"] as? Bool == true)
        #expect(json?["folderSymbol"] == nil && json?["folderSystemSymbol"] == nil)
        let reloaded = try JSONDecoder().decode(SidebarItem.self, from: data)
        #expect(reloaded == folder)

        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SidebarItem.folder("Plain", parent: nil))) as? [String: Any]
        #expect(plain?["folderEmoji"] == nil && plain?["folderIconReplaces"] == nil)
    }

    @Test func mergeKeepsAReplaceChosenOnThisMac() throws {
        var base = SidebarItem.folder("Food", parent: nil)
        base.folderIconPick = .emoji("🍕")
        var local = base, remote = base
        local.folderIconReplaces = true
        remote.title = "Dinner"
        let merged = try #require(SidebarMerge.mergeItem(base: base, local: local, remote: remote))
        #expect(merged.folderIconReplaces == true)
        #expect(merged.folderIconPick == .emoji("🍕"))
        #expect(merged.title == "Dinner")
    }

    @Test func offAFolderLooksAsInArc() {
        var folder = SidebarItem.folder("Food", parent: nil)
        folder.folderIconPick = .emoji("🍕")
        folder.folderIconReplaces = true
        #expect(FolderIconLook.drawn(folder, enabled: false) == FolderIconLook(pick: nil, replacesFolder: false))
        folder.folderIconPick = .system("fork.knife")
        #expect(FolderIconLook.drawn(folder, enabled: false) == FolderIconLook(pick: .system("fork.knife"), replacesFolder: false))
    }

    @Test func onAFolderShowsItsEmojiAndItsPlace() {
        var folder = SidebarItem.folder("Food", parent: nil)
        folder.folderIconPick = .emoji("🍕")
        #expect(FolderIconLook.drawn(folder, enabled: true) == FolderIconLook(pick: .emoji("🍕"), replacesFolder: false))
        folder.folderIconReplaces = true
        #expect(FolderIconLook.drawn(folder, enabled: true) == FolderIconLook(pick: .emoji("🍕"), replacesFolder: true))
        // Replace with nothing picked leaves the plain folder.
        folder.folderIconPick = nil
        #expect(FolderIconLook.drawn(folder, enabled: true) == FolderIconLook(pick: nil, replacesFolder: false))
    }
}
