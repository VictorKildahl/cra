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

    /// A ⌘-click group (Settings ▸ Links ▸ "Group links you ⌘-click") is a folder whose header offers Tidy's ✕ under the
    /// pointer, as Dia's group header does, on cards and off (Discussion #1104, barad1tos). The ✕ takes the place of a
    /// closed folder's tab count; everything else is a folder's.
    static let linkGroupCases: [(Bool, Bool, Header)] = [
        (true, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: false, createFolder: false, close: true,
                             peekDots: true, boxOnHover: false)),
        (false, false, Header(icon: true, semibold: false, chevron: nil, countOnHover: false, createFolder: false, close: true,
                              peekDots: true, boxOnHover: false)),
        (true, true, Header(icon: true, semibold: true, chevron: .open, countOnHover: false, createFolder: false, close: true,
                            peekDots: false, boxOnHover: false)),
        (false, true, Header(icon: true, semibold: true, chevron: .closed, countOnHover: false, createFolder: false, close: true,
                             peekDots: false, boxOnHover: true)),
    ]

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1104"), arguments: linkGroupCases)
    func aCommandClickGroupOffersTheCloseButton(expanded: Bool, cards: Bool, header: Header) {
        #expect(TabGroupCards.header(.linkGroup, expanded: expanded, cards: cards) == header)
    }

    /// On cards a group a person made below the line, in Today, shows Dia's ✕ under the pointer, as a ⌘-click group's and a
    /// Tidy Tabs group's do; a pinned one shows none, as in Dia, where it goes by Delete in its menu. A live folder shows
    /// none. With cards off a folder is Arc's, with its tab count and no ✕, below the line too.
    @Test func aGroupBelowTheLineOffersTheCloseButtonOnCards() {
        for expanded in [true, false] {
            #expect(TabGroupCards.header(.folder, expanded: expanded, cards: true, belowLine: true).close)
            #expect(!TabGroupCards.header(.folder, expanded: expanded, cards: true, belowLine: false).close)
            #expect(!TabGroupCards.header(.liveFolder, expanded: expanded, cards: true, belowLine: true).close)
            #expect(TabGroupCards.header(.folder, expanded: expanded, cards: false, belowLine: true)
                == TabGroupCards.header(.folder, expanded: expanded, cards: false))
            for group in [TabGroupCards.Group.linkGroup, .tidyTabs] {
                #expect(TabGroupCards.header(group, expanded: expanded, cards: true, belowLine: true)
                    == TabGroupCards.header(group, expanded: expanded, cards: true))
            }
        }
    }

    /// Arc's − on a closed folder's row, "Close This Folder" (#1493, Arc 1.177.0 measured 10 Dec 2026, Discussion #1337):
    /// only on Arc's folder, closed, while it keeps tabs in sight under it. Open, or closed with nothing in sight, it has
    /// none and shows its tab count. A ⌘-click group and a Tidy Tabs group have their ✕, a live folder its refresh button,
    /// and Dia's header on cards neither.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1493"))
    func aClosedFolderWithTabsInSightOffersArcsMinus() {
        #expect(TabGroupCards.closesTabsInSight(.folder, expanded: false, cards: false, inSight: true))
        #expect(!TabGroupCards.closesTabsInSight(.folder, expanded: false, cards: false, inSight: false))
        #expect(!TabGroupCards.closesTabsInSight(.folder, expanded: true, cards: false, inSight: true))
        #expect(!TabGroupCards.closesTabsInSight(.folder, expanded: false, cards: true, inSight: true))
        for group in [TabGroupCards.Group.linkGroup, .liveFolder, .tidyTabs] {
            #expect(!TabGroupCards.closesTabsInSight(group, expanded: false, cards: false, inSight: true))
        }
    }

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

    /// Dia 1.59, 2026-12-04, a neutral group holding 8 closed groups, one in each of Dia's colors: each colored one
    /// draws its box at rest, the pointer on the page, and the neutral one draws none. So on cards a closed group with a
    /// color, one of Dia's 7 or a custom one, draws its box at rest on a card and under the pointer, and a closed neutral
    /// group only under the pointer, as before. On no card Dia 1.60 draws a closed group's box only under the pointer (#2055). An open group's row draws none, its card is the box, and with cards off no row
    /// draws one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2055")) func aClosedGroupWithAColorDrawsItsBoxAtRest() {
        let colored = GroupColor.dias.filter { $0 != .neutral } + [.custom(0x12A5A8)]
        for group: TabGroupCards.Group in [.folder, .linkGroup, .liveFolder, .tidyTabs] {
            let closed = TabGroupCards.header(group, expanded: false, cards: true)
            for color in colored {
                #expect(closed.showsBox(color: color, hovered: false, onCard: true), "\(group) \(color) closed on a card, at rest")
                #expect(closed.showsBox(color: color, hovered: true, onCard: true), "\(group) \(color) closed, under the pointer")
                #expect(!closed.showsBox(color: color, hovered: false, onCard: false), "\(group) \(color) closed on no card, at rest (#2055)")
                #expect(closed.showsBox(color: color, hovered: true, onCard: false), "\(group) \(color) closed on no card, under the pointer")
            }
            #expect(!closed.showsBox(color: .neutral, hovered: false, onCard: true), "\(group) neutral closed, at rest")
            #expect(closed.showsBox(color: .neutral, hovered: true, onCard: true), "\(group) neutral closed, under the pointer")
            for color in colored + [.neutral] {
                for hovered in [false, true] {
                    let open = TabGroupCards.header(group, expanded: true, cards: true)
                    #expect(!open.showsBox(color: color, hovered: hovered, onCard: true), "\(group) \(color) open, hovered \(hovered)")
                    for expanded in [false, true] {
                        let arc = TabGroupCards.header(group, expanded: expanded, cards: false)
                        #expect(!arc.showsBox(color: color, hovered: hovered, onCard: true), "\(group) \(color) cards off, open \(expanded)")
                    }
                }
            }
        }
    }

    /// On cards a closed group's preview ends in a + row that opens a new tab at the group's end. A live folder fills
    /// itself and has none, and Arc's preview has none.
    @Test func thePreviewOffersANewTabOnCards() {
        #expect(TabGroupCards.previewAddsTab(.folder, cards: true))
        #expect(TabGroupCards.previewAddsTab(.tidyTabs, cards: true))
        #expect(TabGroupCards.previewAddsTab(.linkGroup, cards: true))
        #expect(!TabGroupCards.previewAddsTab(.liveFolder, cards: true))
        for group: TabGroupCards.Group in [.folder, .liveFolder, .tidyTabs, .linkGroup] {
            #expect(!TabGroupCards.previewAddsTab(group, cards: false))
        }
    }

    /// The + row opens ⌘T's bar for its group: the typed address opens at the group's end, also with an empty split
    /// pane in front, which it would otherwise fill. A route to another space still takes it there, as it takes every
    /// typed address; the address counts in the space in use.
    @Test func thePlusRowsTabGoesToItsGroup() {
        let home = UUID(), work = UUID(), group = UUID()
        #expect(TypedDestination.of(loadsInSelectedTab: false, route: nil, focused: home, group: group) == .group(group))
        #expect(TypedDestination.of(loadsInSelectedTab: false, route: home, focused: home, group: group) == .group(group))
        #expect(TypedDestination.of(loadsInSelectedTab: true, route: nil, focused: home, group: group) == .group(group))
        #expect(TypedDestination.of(loadsInSelectedTab: false, route: work, focused: home, group: group) == .routed(space: work))
        #expect(TypedDestination.group(group).space(focused: home) == home)
    }
}
