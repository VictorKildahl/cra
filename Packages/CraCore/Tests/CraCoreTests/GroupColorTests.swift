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

    /// Dia's 8, in the order of its swatches and saved under these names. Neutral draws the card and the header as they
    /// are; every other color has its tones over a dark and a light space, with a name lighter on a dark space than on
    /// a light one, and a swatch of its own in a dark and in a light menu.
    @Test func diasEightColors() {
        #expect(GroupColor.allCases.map(\.rawValue) == ["neutral", "green", "blue", "purple", "amber", "rose", "red", "orange"])
        #expect(GroupColor.neutral.tones(dark: true) == nil && GroupColor.neutral.tones(dark: false) == nil)
        for color in GroupColor.allCases where color != .neutral {
            let dark = color.tones(dark: true), light = color.tones(dark: false)
            #expect(dark != nil && light != nil, "\(color)")
            if let dark, let light {
                #expect(luminance(dark.title) > luminance(light.title), "\(color)")
                #expect(dark.boxAlpha > 0 && dark.boxAlpha < 1 && light.boxAlpha > 0 && light.boxAlpha < 1, "\(color)")
            }
        }
        for dark in [true, false] {
            #expect(Set(GroupColor.allCases.map { "\($0.swatch(dark: dark))" }).count == 8, "dark \(dark)")
        }
    }

    func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
    func hex(_ h: Int) -> [Int] { [(h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF] }

    /// Dia 1.59's swatches, measured on screenshots of a group's menu at 2x in a dark and a light appearance and
    /// converted from Display P3 to sRGB. Each is Dia's own `--dia-color-*` value, a dark and a light one for each color.
    @Test func diasSwatchesInADarkAndALightMenu() {
        #expect(GroupColor.allCases.map { bytes($0.swatch(dark: true)) }
                == [0x262E32, 0x008E59, 0x0081C2, 0x635DAA, 0xD58000, 0xCC4D6A, 0xDD3D51, 0xD94608].map(hex))
        #expect(GroupColor.allCases.map { bytes($0.swatch(dark: false)) }
                == [0xE2EFF2, 0x00B786, 0x008AC9, 0x605BA3, 0xEDA900, 0xE1758A, 0xD04E59, 0xE86B3D].map(hex))
    }

    /// Rose and orange as Dia draws them, measured on its screenshots at 2x and converted to sRGB: the box laid over the
    /// space it was measured on comes within 6/255 of the box Dia drew, and the name is Dia's. Rose's box is #494750
    /// over #2C3F4B dark and #DBD7E1 over #D1DFEA light, its name #D7758C and #C66779. Orange's box is #4C4130 over
    /// #1E323E dark and #BAC9CE over #ABD8EC light, a group inside a group over that group's box, its name #E1704C and
    /// #CB5D35.
    @Test func roseAndOrangeAsDiaDrawsThem() {
        func box(_ color: GroupColor, dark: Bool, over space: Int) -> [Int] {
            guard let t = color.tones(dark: dark) else { return [] }
            return zip(bytes(t.box), hex(space)).map { Int((Double($1) + t.boxAlpha * Double($0 - $1)).rounded()) }
        }
        func near(_ a: [Int], _ b: Int) -> Bool { a.count == 3 && zip(a, hex(b)).allSatisfy { abs($0 - $1) <= 6 } }
        #expect(near(box(.rose, dark: true, over: 0x2C3F4B), 0x494750))
        #expect(near(box(.rose, dark: false, over: 0xD1DFEA), 0xDBD7E1))
        #expect(near(box(.orange, dark: true, over: 0x1E323E), 0x4C4130))
        #expect(near(box(.orange, dark: false, over: 0xABD8EC), 0xBAC9CE))
        #expect(GroupColor.rose.tones(dark: true).map { bytes($0.title) } == hex(0xD7758C))
        #expect(GroupColor.rose.tones(dark: false).map { bytes($0.title) } == hex(0xC66779))
        #expect(GroupColor.orange.tones(dark: true).map { bytes($0.title) } == hex(0xE1704C))
        #expect(GroupColor.orange.tones(dark: false).map { bytes($0.title) } == hex(0xCB5D35))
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
