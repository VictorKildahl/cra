import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Open folders on cards" covers Tidy Tabs groups too (#1093): on cards a group sits on a card with its
/// tabs one level in, and opens and closes as a folder does, open until a person closes it.
struct TabGroupCardsTests {
    /// A Tidy Tabs group or a folder, whether a person has it open (`expandedFolders`) or closed (`collapsedTabGroups`),
    /// Open folders on cards; whether it is open.
    static let expansionCases: [(Bool, Bool, Bool, Bool, Bool)] = [
        // A folder is open while a person has it open, with cards or without them.
        (false, true, false, false, true),
        (false, false, false, false, false),
        (false, true, false, true, true),
        (false, false, false, true, false),
        // With cards off a Tidy Tabs group is Arc's, always open, whatever was recorded.
        (true, false, false, false, true),
        (true, false, true, false, true),
        // On cards a group with no record is open, as is one made before the switch was turned on.
        (true, false, false, true, true),
        // On cards a group a person closed is closed.
        (true, false, true, true, false),
        (true, true, true, true, false),
    ]

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1093"), arguments: expansionCases)
    func aTidyTabsGroupOnCardsIsOpenUntilClosed(tabGroup: Bool, opened: Bool, closed: Bool, cards: Bool, expanded: Bool) {
        let id = UUID()
        var prefs = WindowPrefs()
        if opened { prefs.expandedFolders.insert(id) }
        if closed { prefs.collapsedTabGroups.insert(id) }
        #expect(prefs.isExpanded(id, tabGroup: tabGroup, cards: cards) == expanded)
    }

    /// On cards a Tidy Tabs group's tabs sit one level in, so the group's card holds them as an open folder's holds its
    /// rows (SidebarFolderCards). With cards off they sit at the header's depth, as in Arc; a folder's are always one in.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1093"))
    func aTidyTabsGroupAndItsTabsAreOneCard() {
        let d = TabGroupCards.childDepth(tabGroup: true, depth: 0, cards: true)
        // Reading (open), Fixture wiki, Fixture news, then a loose tab.
        let plan = SidebarFolderCards.plan(depths: [0, d, d, 0], open: [true, false, false, false])
        #expect(plan.cards == [SidebarFolderCards.Card(first: 0, last: 2, level: 0, bottomPads: 1)])
        #expect(TabGroupCards.childDepth(tabGroup: true, depth: 0, cards: false) == 0)
        #expect(TabGroupCards.childDepth(tabGroup: false, depth: 0, cards: false) == 1)
    }

    /// A Tidy Tabs group closed on cards, cards turned off, a tab in the group picked, cards on again: the group is closed
    /// and lists the picked tab, as it would had cards stayed on. FolderPeek reads the group as recorded, closed, while
    /// the list draws it open.
    @Test func aTabPickedWhileCardsAreOffIsInSightWhenTheyAreBack() {
        let group = UUID(), picked = UUID(), other = UUID(), folder = UUID()
        var prefs = FolderState()
        prefs.setExpanded(group, false, tabGroup: true)
        #expect(prefs.isExpanded(group, tabGroup: true, cards: false), "with cards off the closed group is drawn open")
        let peeks = FolderPeek.opening(picked, folders: [group], isExpanded: { prefs.isRecordedExpanded($0, tabGroup: true) },
                                       peeks: prefs.peekedFolders)
        prefs.peekedFolders = peeks
        #expect(!prefs.isExpanded(group, tabGroup: true, cards: true), "with cards back it is closed")
        #expect(FolderPeek.listed(in: group, peeks: prefs.peekedFolders, tabsInside: [other, picked]) == [picked],
                "and lists the tab picked while cards were off")

        // A group left open, and a folder, read as recorded too.
        #expect(FolderState().isRecordedExpanded(group, tabGroup: true))
        #expect(!prefs.isRecordedExpanded(folder, tabGroup: false))
        prefs.setExpanded(folder, true, tabGroup: false)
        #expect(prefs.isRecordedExpanded(folder, tabGroup: false))
    }

    /// Opening and closing record a folder in `expandedFolders` and a Tidy Tabs group in `collapsedTabGroups`, which
    /// windows.json keeps; a windows.json from before has no closed group.
    @Test func aClosedTidyTabsGroupIsRecordedAndSaved() throws {
        let folder = UUID(), group = UUID()
        var prefs = FolderState()
        prefs.setExpanded(folder, true, tabGroup: false)
        prefs.setExpanded(group, false, tabGroup: true)
        #expect(prefs.expandedFolders == [folder])
        #expect(prefs.collapsedTabGroups == [group])
        #expect(!prefs.isExpanded(group, tabGroup: true, cards: true))
        #expect(prefs.isExpanded(group, tabGroup: true, cards: false))
        let saved = try JSONDecoder().decode(FolderState.self, from: JSONEncoder().encode(prefs))
        #expect(saved.collapsedTabGroups == [group])
        prefs.setExpanded(group, true, tabGroup: true)
        prefs.setExpanded(folder, false, tabGroup: false)
        #expect(prefs.expandedFolders.isEmpty)
        #expect(prefs.collapsedTabGroups.isEmpty)
        #expect(try JSONDecoder().decode(FolderState.self, from: Data("{}".utf8)).collapsedTabGroups.isEmpty)
        #expect(try JSONDecoder().decode(WindowPrefs.self, from: Data("{}".utf8)).collapsedTabGroups.isEmpty)
    }
}
