import CraCore
import Foundation
import Testing

/// On Open folders on cards a group's header is Dia's: its icon, its name in semibold and a chevron after it. A closed
/// group is a plain row, and the pointer gives it a box.
struct TabGroupHeaderTests {
    typealias Header = TabGroupCards.Header

    /// The group, whether it is open, Open folders on cards; what its header shows and offers.
    static let headerCases: [(TabGroupCards.Group, Bool, Bool, Header)] = [
        // Arc: a folder's glyph and medium name, its tab count under the pointer while closed, three dots in the glyph
        // while it keeps a tab in sight; a live folder has its refresh button there instead; a Tidy Tabs group is a
        // semibold name with Create Folder and ✕.
        (.folder, true, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: true, createFolder: false, close: false,
                                      peekDots: true, boxOnHover: false)),
        (.folder, false, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: true, createFolder: false, close: false,
                                       peekDots: true, boxOnHover: false)),
        (.liveFolder, true, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: false, createFolder: false, close: false,
                                          peekDots: true, boxOnHover: false)),
        (.tidyTabs, true, false, Header(icon: false, semibold: true, chevron: nil, countOnHover: false, createFolder: true, close: true,
                                        peekDots: false, boxOnHover: false)),
        // On cards, Dia: the icon, the name in semibold and a chevron after it, ⌄ open and › closed, no count; a Tidy
        // Tabs group keeps Create Folder and ✕. A closed group is a plain row, no dots in its icon, and the pointer gives
        // it a box.
        (.folder, true, true, Header(icon: true, semibold: true, chevron: .open, countOnHover: false, createFolder: false, close: false,
                                     peekDots: false, boxOnHover: false)),
        (.folder, false, true, Header(icon: true, semibold: true, chevron: .closed, countOnHover: false, createFolder: false, close: false,
                                      peekDots: false, boxOnHover: true)),
        (.liveFolder, true, true, Header(icon: true, semibold: true, chevron: .open, countOnHover: false, createFolder: false, close: false,
                                         peekDots: false, boxOnHover: false)),
        (.liveFolder, false, true, Header(icon: true, semibold: true, chevron: .closed, countOnHover: false, createFolder: false, close: false,
                                          peekDots: false, boxOnHover: true)),
        (.tidyTabs, true, true, Header(icon: true, semibold: true, chevron: .open, countOnHover: false, createFolder: true, close: true,
                                       peekDots: false, boxOnHover: false)),
        (.tidyTabs, false, true, Header(icon: true, semibold: true, chevron: .closed, countOnHover: false, createFolder: true, close: true,
                                        peekDots: false, boxOnHover: true)),
    ]

    @Test(arguments: headerCases)
    func headers(group: TabGroupCards.Group, expanded: Bool, cards: Bool, header: Header) {
        #expect(TabGroupCards.header(group, expanded: expanded, cards: cards) == header)
    }

    /// On cards every open folder and group is a card, so a closed group's box at depth d lies on d cards and rounds as a
    /// card at that level does: 10 pt on the sidebar, 4 pt less per card, never under 4.
    @Test func aClosedGroupsBoxRoundsAsACardAtItsDepth() {
        #expect([0, 1, 2, 3].map { SidebarFolderCards.cornerRadius(level: $0) } == [10, 6, 4, 4])
        #expect(SidebarFolderCards.Card(first: 0, last: 1, level: 1, bottomPads: 1).cornerRadius == SidebarFolderCards.cornerRadius(level: 1))
    }
}
