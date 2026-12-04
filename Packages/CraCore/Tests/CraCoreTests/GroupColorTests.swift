import CraCore
import Foundation
import Testing

/// Open folders on cards: a group's color, one of Dia's 8, what it draws and what a click on its swatches leaves.
struct GroupColorTests {
    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    func luminance(_ c: RGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }

    /// Dia's 8, in the order of its swatches and saved under these names. Every color has a box over a dark and a light
    /// space and a swatch of its own in a dark and in a light menu. Neutral's name and chevron are the row's own; every
    /// other color has a name, lighter on a dark space than on a light one.
    @Test func diasEightColors() {
        #expect(GroupColor.allCases.map(\.rawValue) == ["neutral", "green", "blue", "purple", "amber", "rose", "red", "orange"])
        #expect(GroupColor.neutral.tones(dark: true).title == nil && GroupColor.neutral.tones(dark: false).title == nil)
        for color in GroupColor.allCases {
            let dark = color.tones(dark: true), light = color.tones(dark: false)
            #expect(dark.boxAlpha > 0 && dark.boxAlpha < 1 && light.boxAlpha > 0 && light.boxAlpha < 1, "\(color)")
            if color != .neutral, let darkTitle = dark.title, let lightTitle = light.title {
                #expect(luminance(darkTitle) > luminance(lightTitle), "\(color)")
            } else {
                #expect(color == .neutral, "\(color) has a name in both")
            }
        }
        for dark in [true, false] {
            #expect(Set(GroupColor.allCases.map { "\($0.swatch(dark: dark))" }).count == 8, "dark \(dark)")
        }
    }

    func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
    func hex(_ h: Int) -> [Int] { [(h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF] }

    /// Dia 1.59's swatches in Display P3, as measured on its group menu at 2x in a dark and a light appearance. Each
    /// colored one is Dia's own `--dia-color-*` value, a dark and a light one for each color; neutral's is translucent,
    /// and this is its value over a neutral space.
    @Test func diasSwatchesInADarkAndALightMenu() {
        #expect(GroupColor.allCases.map { bytes($0.swatch(dark: true)) }
                == [0x1B1B1C, 0x008B5D, 0x007FBD, 0x625DA5, 0xC98400, 0xBD556B, 0xCC4A55, 0xC95125].map(hex))
        #expect(GroupColor.allCases.map { bytes($0.swatch(dark: false)) }
                == [0xEDECEE, 0x3EB489, 0x3A88C4, 0x5F5B9E, 0xE3AC38, 0xD37B8B, 0xC1575C, 0xD87249].map(hex))
    }

    /// What a running Dia 1.59 drew on 2026-12-04, in Display P3 numbers (0-255): a group at the top level of a space
    /// with no tint, its box over the bare space beside it, and its name. Each box is the mean of a 220 x 56 px area at
    /// 2x, the space the mean of the 8 rows right above the group. The fits behind GroupColor.look come from groups
    /// inside a group, over 8 other boxes, so these are a check the values were not fitted to. Neutral is not here: its
    /// box stays #971's card (neutralKeepsTheCardOf971).
    static let measured: [(color: GroupColor, dark: Bool, space: Double, box: [Double], title: Int?)] = [
        (.green, true, 22.19, [19.12, 57.13, 43.12], 0x5BA381),
        (.blue, true, 22.19, [19.12, 48.13, 57.12], 0x599ACA),
        (.purple, true, 22.19, [48.12, 28.13, 57.12], 0x8581B7),
        (.amber, true, 22.19, [57.12, 49.12, 19.12], 0xD39E52),
        (.rose, true, 22.19, [50.12, 36.12, 36.12], 0xC97A8B),
        (.red, true, 22.19, [57.12, 19.12, 20.31], 0xD36F7A),
        (.orange, true, 22.19, [64.12, 42.82, 18.12], 0xD27654),
        (.green, false, 244.73, [221.07, 245.71, 236.73], 0x439F79),
        (.blue, false, 244.73, [215.71, 238.71, 245.73], 0x3277AC),
        (.purple, false, 244.73, [241.71, 231.71, 245.73], 0x53508B),
        (.amber, false, 244.73, [245.71, 239.60, 215.73], 0xC79732),
        (.rose, false, 244.73, [246.60, 234.07, 234.62], 0xBA6C7A),
        (.red, false, 244.73, [245.71, 221.71, 222.73], 0xAA4D51),
        (.orange, false, 244.73, [245.71, 226.74, 215.73], 0xBE6440),
    ]

    /// Each colored box, laid over the space at its share as Dia blends it, comes within 1.5 units of 255 of the box
    /// Dia drew, in a dark and a light appearance; and each name is Dia's.
    @Test func diasBoxesAndNamesAsMeasuredOnARunningDia() {
        for m in Self.measured {
            let t = m.color.tones(dark: m.dark)
            let box = [t.box.r, t.box.g, t.box.b].map { m.space + t.boxAlpha * ($0 * 255 - m.space) }
            #expect(zip(box, m.box).allSatisfy { abs($0 - $1) <= 1.5 }, "\(m.color) dark \(m.dark): \(box) for \(m.box)")
            #expect(t.title.map(bytes) == m.title.map(hex), "\(m.color) dark \(m.dark)")
        }
    }

    /// A neutral group's card and box stay the card of #971 that every user of Open folders on cards sees: white 12 % on
    /// a dark space and black 7 % on a light one, with the row's own name. Dia 1.59 draws white 10 % and black 5 % there.
    @Test func neutralKeepsTheCardOf971() {
        let dark = GroupColor.neutral.tones(dark: true), light = GroupColor.neutral.tones(dark: false)
        #expect(dark.box == .white && dark.boxAlpha == 0.12 && dark.title == nil)
        #expect(light.box == .black && light.boxAlpha == 0.07 && light.title == nil)
    }

    /// A group without a color of its own draws the color of the nearest group around it that has one, at any depth,
    /// as Dia does, and follows it when that color changes; one with its own draws it, and keeps it when a group around
    /// it changes. Neutral picked is a color of its own too. No color on the group or around it is neutral.
    @Test func aNestedGroupInheritsTheNearestColorAroundItUntilItHasItsOwn() {
        var pinned = SidebarItem.container(.pinned(spaceID: UUID()))
        var trip = SidebarItem.folder("Trip", parent: pinned.id)
        trip.groupColor = .blue
        var museums = SidebarItem.folder("Museums", parent: trip.id)
        var denmark = SidebarItem.folder("Denmark", parent: museums.id)
        var copenhagen = SidebarItem.folder("Copenhagen", parent: denmark.id)
        let tab = SidebarItem.tab("https://a.example/", title: "A", parent: copenhagen.id)
        var plain = SidebarItem.folder("Plain", parent: pinned.id)
        let inner = SidebarItem.folder("Inner", parent: plain.id)
        copenhagen.children = [tab.id]
        denmark.children = [copenhagen.id]
        museums.children = [denmark.id]
        trip.children = [museums.id]
        plain.children = [inner.id]
        pinned.children = [trip.id, plain.id]
        func drawn(_ id: UUID) -> GroupColor {
            GroupColor.drawn(id, cards: true, item: lookup([pinned, trip, museums, denmark, copenhagen, tab, plain, inner]))
        }

        #expect([trip, museums, denmark, copenhagen].map { drawn($0.id) } == [.blue, .blue, .blue, .blue],
                "one, two and three groups down draw Trip's blue")
        trip.groupColor = .purple
        #expect([trip, museums, denmark, copenhagen].map { drawn($0.id) } == [.purple, .purple, .purple, .purple],
                "and follow it when it changes")
        museums.groupColor = .green
        #expect([trip, museums, denmark, copenhagen].map { drawn($0.id) } == [.purple, .green, .green, .green],
                "a color of its own, which the groups inside it inherit")
        trip.groupColor = .red
        #expect([trip, museums, denmark, copenhagen].map { drawn($0.id) } == [.red, .green, .green, .green],
                "kept when the group around it changes")
        copenhagen.groupColor = .amber
        #expect([museums, denmark, copenhagen].map { drawn($0.id) } == [.green, .green, .amber], "the nearest one wins")
        museums.groupColor = .neutral
        #expect([trip, museums, denmark, copenhagen].map { drawn($0.id) } == [.red, .neutral, .neutral, .amber],
                "neutral picked is a color of its own")
        museums.groupColor = nil
        #expect([trip, museums, denmark, copenhagen].map { drawn($0.id) } == [.red, .red, .red, .amber],
                "no color of its own: it inherits again")
        trip.groupColor = nil
        #expect([trip, museums, denmark].map { drawn($0.id) } == [.neutral, .neutral, .neutral],
                "no color anywhere around: neutral")
        #expect(drawn(plain.id) == .neutral && drawn(inner.id) == .neutral && drawn(UUID()) == .neutral)
    }

    /// With Open folders on cards off, folders and groups are Arc's flat rows: no group draws a color, its own or one it
    /// would inherit, and the saved colors stay for when cards are back.
    @Test func aColorIsDrawnOnlyOnCards() {
        var today = SidebarItem.container(.today(spaceID: UUID()))
        var trip = SidebarItem.folder("Trip", parent: today.id)
        trip.groupColor = .green
        var museums = SidebarItem.folder("Museums", parent: trip.id)
        let denmark = SidebarItem.folder("Denmark", parent: museums.id)
        var reading = SidebarItem.folder("Reading", parent: today.id)
        reading.tabGroup = true
        reading.groupColor = .orange
        museums.children = [denmark.id]
        trip.children = [museums.id]
        today.children = [trip.id, reading.id]
        let item = lookup([today, trip, museums, denmark, reading])
        let groups = [trip, museums, denmark, reading].map(\.id)

        #expect(groups.map { GroupColor.drawn($0, cards: true, item: item) } == [.green, .green, .green, .orange])
        #expect(groups.map { GroupColor.drawn($0, cards: false, item: item) } == [.neutral, .neutral, .neutral, .neutral])
        #expect(item(trip.id)?.groupColor == .green && item(reading.id)?.groupColor == .orange, "kept")
    }

    /// A click on a swatch makes its color the group's own, also the color it inherits and neutral. A second click on
    /// the group's own color, the ringed swatch, removes it: the group inherits again, or has none at the top level.
    /// Only that swatch shows a × under the pointer; a swatch ringed for a color the group inherits has none, as a
    /// click there removes nothing.
    @Test func aSecondClickOnTheGroupsOwnColorRemovesIt() {
        for color in GroupColor.allCases {
            #expect(GroupColor.clicked(color, own: nil) == color, "\(color) on a group with none")
            #expect(GroupColor.clicked(color, own: color) == nil, "\(color) clicked again")
            #expect(GroupColor.removes(color, own: color), "\(color): its × shows")
            #expect(!GroupColor.removes(color, own: nil), "\(color) inherited: no ×")
            for other in GroupColor.allCases where other != color {
                #expect(GroupColor.clicked(color, own: other) == color, "\(color) over \(other)")
                #expect(!GroupColor.removes(color, own: other), "\(color) over \(other): no ×")
            }
        }
    }
}
