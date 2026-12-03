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
    /// a light one, and a swatch of its own.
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
        #expect(Set(GroupColor.allCases.map { "\($0.look.swatch)" }).count == 8)
    }

    /// Blue and orange as Dia draws them over a dark space, measured on its screenshots at 2x: the box laid over the
    /// space it was measured on, and the name. Blue's box is #155068 over #202D38, its name #B1CFE6; orange's box
    /// #493F31 over #23323D, its name #D47755.
    @Test func blueAndOrangeAsDiaDrawsThem() {
        func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
        func hex(_ h: Int) -> [Int] { [(h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF] }
        func box(_ color: GroupColor, over space: Int) -> [Int] {
            guard let t = color.tones(dark: true) else { return [] }
            return zip(bytes(t.box), hex(space)).map { Int((Double($1) + t.boxAlpha * Double($0 - $1)).rounded()) }
        }
        #expect(box(.blue, over: 0x202D38) == hex(0x155068))
        #expect(GroupColor.blue.tones(dark: true).map { bytes($0.title) } == hex(0xB1CFE6))
        #expect(box(.orange, over: 0x23323D) == hex(0x493F31))
        #expect(GroupColor.orange.tones(dark: true).map { bytes($0.title) } == hex(0xD47755))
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
