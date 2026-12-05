import CraCore
import Foundation
import Testing

/// Open folders on cards: what a move does to a group.
struct TabGroupEditsTests {
    /// Arc unpacks a folder moved into Today, but not a Tidy Tabs group or a ⌘-click group; on cards none unpacks, as
    /// Dia's groups live in Today. A tab is no folder, so it never unpacks.
    @Test func aGroupInTodayStaysOnCards() {
        var link = SidebarItem.folder("Group 1", parent: nil)
        link.linkGroup = true
        let folder = SidebarItem.folder("Work", parent: nil), tidy = SidebarItem.tabGroup("Reading", parent: nil)
        #expect(TabGroupEdits.unpacksIntoToday(folder, cards: false))
        #expect(!TabGroupEdits.unpacksIntoToday(tidy, cards: false))
        #expect(!TabGroupEdits.unpacksIntoToday(link, cards: false))
        for f in [folder, tidy, link] { #expect(!TabGroupEdits.unpacksIntoToday(f, cards: true), "\(f.title ?? "")") }
        let tab = SidebarItem.tab("https://t.example", parent: nil)
        #expect(!TabGroupEdits.unpacksIntoToday(tab, cards: false) && !TabGroupEdits.unpacksIntoToday(tab, cards: true))
    }
}
