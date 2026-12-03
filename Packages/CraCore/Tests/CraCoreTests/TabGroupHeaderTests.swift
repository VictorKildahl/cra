import CraCore
import Foundation
import Testing

/// On Open folders on cards a group's header is Dia's: its icon, its name in semibold and a chevron after it.
struct TabGroupHeaderTests {
    typealias Header = TabGroupCards.Header

    /// The group, whether it is open, Open folders on cards; what its header shows and offers.
    static let headerCases: [(TabGroupCards.Group, Bool, Bool, Header)] = [
        // Arc: a folder's glyph and medium name, its tab count under the pointer while closed; a live folder has its
        // refresh button there instead; a Tidy Tabs group is a semibold name with Create Folder and ✕.
        (.folder, true, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: true, createFolder: false, close: false)),
        (.folder, false, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: true, createFolder: false, close: false)),
        (.liveFolder, true, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: false, createFolder: false, close: false)),
        (.tidyTabs, true, false, Header(icon: false, semibold: true, chevron: nil, countOnHover: false, createFolder: true, close: true)),
        // On cards, Dia: the icon, the name in semibold and a chevron after it, ⌄ open and › closed, no count; a Tidy
        // Tabs group keeps Create Folder and ✕.
        (.folder, true, true, Header(icon: true, semibold: true, chevron: .open, countOnHover: false, createFolder: false, close: false)),
        (.folder, false, true, Header(icon: true, semibold: true, chevron: .closed, countOnHover: false, createFolder: false, close: false)),
        (.liveFolder, true, true, Header(icon: true, semibold: true, chevron: .open, countOnHover: false, createFolder: false, close: false)),
        (.liveFolder, false, true, Header(icon: true, semibold: true, chevron: .closed, countOnHover: false, createFolder: false, close: false)),
        (.tidyTabs, true, true, Header(icon: true, semibold: true, chevron: .open, countOnHover: false, createFolder: true, close: true)),
        (.tidyTabs, false, true, Header(icon: true, semibold: true, chevron: .closed, countOnHover: false, createFolder: true, close: true)),
    ]

    @Test(arguments: headerCases)
    func headers(group: TabGroupCards.Group, expanded: Bool, cards: Bool, header: Header) {
        #expect(TabGroupCards.header(group, expanded: expanded, cards: cards) == header)
    }
}
