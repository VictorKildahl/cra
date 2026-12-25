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
        #expect(GroupColor.dias.map(\.rawValue) == ["neutral", "green", "blue", "purple", "amber", "rose", "red", "orange"])
        #expect(GroupColor.neutral.tones(dark: true).title == nil && GroupColor.neutral.tones(dark: false).title == nil)
        for color in GroupColor.dias {
            let dark = color.tones(dark: true), light = color.tones(dark: false)
            #expect(dark.boxAlpha > 0 && dark.boxAlpha < 1 && light.boxAlpha > 0 && light.boxAlpha < 1, "\(color)")
            if color != .neutral, let darkTitle = dark.title, let lightTitle = light.title {
                #expect(luminance(darkTitle) > luminance(lightTitle), "\(color)")
            } else {
                #expect(color == .neutral, "\(color) has a name in both")
            }
        }
        for dark in [true, false] {
            #expect(Set(GroupColor.dias.map { "\($0.swatch(dark: dark))" }).count == 8, "dark \(dark)")
        }
    }

    func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
    func hex(_ h: Int) -> [Int] { [(h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF] }

    /// Dia 1.59's swatches in Display P3, as measured on its group menu at 2x in a dark and a light appearance. Each
    /// colored one is Dia's own `--dia-color-*` value, a dark and a light one for each color; neutral's is translucent,
    /// and this is its value over a neutral space.
    @Test func diasSwatchesInADarkAndALightMenu() {
        #expect(GroupColor.dias.map { bytes($0.swatch(dark: true)) }
                == [0x1B1B1C, 0x008B5D, 0x007FBD, 0x625DA5, 0xC98400, 0xBD556B, 0xCC4A55, 0xC95125].map(hex))
        #expect(GroupColor.dias.map { bytes($0.swatch(dark: false)) }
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

    /// The WCAG 2 ratio of two Display P3 colors, worked out here apart from GroupColor: the sRGB curve, then the Y row
    /// of linear Display P3.
    func ratio(_ a: RGB, _ b: RGB) -> Double {
        func y(_ c: RGB) -> Double {
            func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2289746 * lin(c.r) + 0.6917385 * lin(c.g) + 0.0792869 * lin(c.b)
        }
        let (x, z) = (y(a), y(b))
        return (max(x, z) + 0.05) / (min(x, z) + 0.05)
    }

    /// A color's card over a space: its box laid over it at its share, channel by channel in Display P3 numbers.
    func card(_ color: GroupColor, dark: Bool, over space: RGB) -> RGB {
        let t = color.tones(dark: dark)
        return space.mixed(with: t.box, t.boxAlpha)
    }

    func rgb(_ h: Int) -> RGB { RGB(Double((h >> 16) & 0xFF) / 255, Double((h >> 8) & 0xFF) / 255, Double(h & 0xFF) / 255) }

    /// The spaces Dia's names were measured on, its near-black and its near-white.
    static let diasDark = RGB(22.19 / 255, 22.19 / 255, 22.19 / 255)
    static let diasLight = RGB(244.73 / 255, 244.73 / 255, 244.73 / 255)

    /// The dark spaces a running Dia 1.62.2 drew for its 8 profile colors on 2026-12-20, none to orange in the order of
    /// `dias`, in Display P3, and the ratio its purple name read at on its card over each, from the pixels.
    static let diasDarkSpaces: [(space: Int, purple: Double)] = [
        (0x1A1A1A, 4.10), (0x1F2D25, 3.44), (0x1D2A35, 3.48), (0x262530, 3.54),
        (0x362C1C, 3.27), (0x332527, 3.41), (0x352324, 3.44), (0x35241D, 3.47),
    ]

    /// #1268: on a mid-tone space the card follows the space, and Dia's fixed name does not. Purple's name #8581B7 on
    /// its card over a teal space, #547C7B, read at 1.3 : 1, the card #65738F as it was drawn. The name keeps purple's
    /// hue and gets lighter until it reads at 3 : 1 there, and no lighter: #CBC8FF.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1268"))
    func aColoredNameGetsLighterInItsOwnHueUntilItReadsOnAMidToneSpace() {
        let teal = rgb(0x547C7B), under = card(.purple, dark: true, over: teal)
        #expect(zip(bytes(under), hex(0x65738F)).allSatisfy { abs($0 - $1) <= 1 }, "the card as drawn: \(bytes(under))")
        guard let dia = GroupColor.purple.tones(dark: true).title, let name = GroupColor.purple.title(dark: true, over: [teal])
        else {
            Issue.record("no name")
            return
        }
        #expect(ratio(dia, under) < 1.4, "Dia's name there: \(ratio(dia, under))")
        #expect(ratio(name, under) >= 3 && ratio(name, under) < 3.05, "\(ratio(name, under))")
        #expect(abs(GroupColor.oklch(name).h - GroupColor.oklch(dia).h) < 1, "\(GroupColor.oklch(name)) for \(GroupColor.oklch(dia))")
        #expect(bytes(name) == hex(0xCBC8FF), "\(bytes(name))")
    }

    /// On a light space the name gets darker in its own hue until it reads, and no darker. On Dia's own light space
    /// green's #439F79 read at 2.9 : 1 and amber's #C79732 at 2.3 : 1; on a mid-grey light space, #B4B4B4, red's
    /// #AA4D51 read at 2.4 : 1, and on a grey at the switch to dark, #737373, rose's #BA6C7A at 1.0 : 1.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1268"))
    func aColoredNameGetsDarkerInItsOwnHueUntilItReadsOnALightSpace() {
        let light = Self.diasLight, grey = rgb(0xB4B4B4), middle = rgb(0x737373)
        let cases: [(GroupColor, RGB, Int)] = [
            (.green, light, 0x409C76), (.amber, light, 0xB18212), (.blue, grey, 0x1B6397), (.rose, grey, 0x974C5B),
            (.red, grey, 0x993D42), (.orange, grey, 0x9A431E), (.purple, middle, 0x2D285F), (.rose, middle, 0x682133),
        ]
        for (color, space, expected) in cases {
            let under = card(color, dark: false, over: space)
            guard let dia = color.tones(dark: false).title, let name = color.title(dark: false, over: [space]) else {
                Issue.record("\(color) has no name")
                continue
            }
            #expect(ratio(dia, under) < 3, "\(color): Dia's name already read there")
            #expect(ratio(name, under) >= 3 && ratio(name, under) < 3.05, "\(color): \(ratio(name, under))")
            #expect(abs(GroupColor.oklch(name).h - GroupColor.oklch(dia).h) < 1, "\(color): \(GroupColor.oklch(name))")
            #expect(GroupColor.oklch(name).l < GroupColor.oklch(dia).l, "\(color) got darker")
            #expect(bytes(name) == hex(expected), "\(color): \(bytes(name))")
        }
    }

    /// A light imported theme shows its backdrop's lifted desktop, about 0.56 grey, through its colors, not a dark
    /// material's 0.2 (#1268). On #F8D558 at an intensity of 0.25 over a mid-grey desktop purple reads, so it stays Dia's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1268"))
    func aNameOnALightImportedThemeIsJudgedOverTheBackdropItHas() {
        let grey = SidebarBackdrop.lightImportActive.grey(over: 0.5)
        #expect(abs(grey - 0.565) < 0.001, "\(grey)")
        let c = rgb(0xF8D558)
        let stops = [0.425, 0.5875].map { SpaceGradient.RGBA(r: c.r, g: c.g, b: c.b, a: $0) }
        let grounds = SpaceGradient.grounds(stops, overlay: nil, over: grey, along: 0...1)
        #expect(GroupColor.purple.title(dark: false, over: grounds) == GroupColor.purple.tones(dark: false).title)
    }

    /// Over a gradient the name reads on the part under the sidebar. From near-black to teal, a 1728×1084 window's
    /// sidebar ends two thirds of the way, where purple gets lighter to #A8A4DC; counted to the teal itself, which only
    /// the page's side shows, it went on to #CCC9FF. A sidebar on the right does reach the teal, and so does the floating
    /// panel: in a 900×900 window its name is not the docked sidebar's #C0BDF6.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1268"))
    func aNameOverAGradientReadsWhereTheSidebarEnds() {
        let stops = [0x1A1A1A, 0x547C7B].map { h -> SpaceGradient.RGBA in
            let c = rgb(h)
            return SpaceGradient.RGBA(r: c.r, g: c.g, b: c.b)
        }
        for (right, floating, width, height, expected) in [
            (false, false, 1728.0, 1084.0, 0xA8A4DC), (true, false, 1728, 1084, 0xCCC9FF),
            (false, false, 900, 900, 0xC0BDF6), (false, true, 900, 900, 0xCCC9FF),
        ] {
            let under = SpaceGradient.stretch(sidebar: 328, right: right, floating: floating, width: width, height: height)
            let grounds = SpaceGradient.grounds(stops, overlay: nil, over: 0, along: under)
            guard let name = GroupColor.purple.title(dark: true, over: grounds) else {
                Issue.record("no name")
                continue
            }
            #expect(bytes(name) == hex(expected), "right \(right) floating \(floating): \(bytes(name))")
            let least = grounds.map { ratio(name, card(.purple, dark: true, over: $0)) }.min() ?? 0
            #expect(least >= 3 && least < 3.05, "right \(right) floating \(floating): \(least)")
        }
    }

    /// Translucent sidebar with Sidebar follows the page: the page's color is opaque at the sidebar's top and fades into
    /// the glass below it, so a name reads on both, not on the darker glass alone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1268"))
    func aNameReadsOnBothEndsOfAPagesColorFadingIntoTheGlass() {
        let page = rgb(0x547C7B)
        let stops = [SpaceGradient.RGBA(r: page.r, g: page.g, b: page.b), SpaceGradient.RGBA(r: page.r, g: page.g, b: page.b)]
        func least(_ name: RGB, on grounds: [RGB]) -> Double {
            grounds.map { ratio(name, card(.purple, dark: true, over: $0)) }.min() ?? 0
        }
        let opaque = SpaceGradient.grounds(stops, overlay: nil, over: 0.1, along: 0...1)
        let grounds = SpaceGradient.grounds(stops, overlay: nil, over: 0.1, along: 0...1, fadingTo: 0.444)
        guard let name = GroupColor.purple.title(dark: true, over: grounds) else {
            Issue.record("no name")
            return
        }
        #expect(least(name, on: opaque) >= 3, "\(least(name, on: opaque)) at the opaque top")
        #expect(least(name, on: grounds) >= 3, "\(least(name, on: grounds)) down the fade")
        #expect(grounds.count == 4 && grounds.prefix(2) == opaque.prefix(2))
    }

    /// Each of Dia's 7 dark names stays exactly Dia's on every dark space Dia draws: the near-black one its names were
    /// measured on, and those of its 8 profile colors.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1268"))
    func diasDarkNamesStayDiasOnEveryDarkSpaceDiaDraws() {
        for space in [Self.diasDark] + Self.diasDarkSpaces.map({ rgb($0.space) }) {
            for color in GroupColor.dias where color != .neutral {
                #expect(color.title(dark: true, over: [space]) == color.tones(dark: true).title, "\(color) over \(bytes(space))")
            }
        }
        // The cards here are the ones Dia drew: its purple name reads on each as it did in the pixels.
        for (space, seen) in Self.diasDarkSpaces {
            guard let name = GroupColor.purple.tones(dark: true).title else { continue }
            let here = ratio(name, card(.purple, dark: true, over: rgb(space)))
            #expect(abs(here - seen) < 0.05, "purple over \(hex(space)): \(here) for \(seen)")
        }
    }

    /// A light name that reads at 3 : 1 on its card stays Dia's own, exactly: blue, purple, rose, red and orange on Dia's
    /// light space (3.2 to 6.0 : 1). With no space given, every name is Dia's. Neutral and a grey custom color keep the
    /// row's own name on any space.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1268"))
    func aNameThatAlreadyReadsStaysDiasOwn() {
        for color in [GroupColor.blue, .purple, .rose, .red, .orange] {
            #expect(color.title(dark: false, over: [Self.diasLight]) == color.tones(dark: false).title, "\(color)")
        }
        for color in GroupColor.dias + [.custom(0x4AC925)] {
            for dark in [true, false] {
                #expect(color.title(dark: dark, over: []) == color.tones(dark: dark).title, "\(color) dark \(dark)")
            }
        }
        for color in [GroupColor.neutral, .custom(0x808080)] {
            for dark in [true, false] {
                #expect(color.title(dark: dark, over: [rgb(0x547C7B), Self.diasDark, Self.diasLight]) == nil, "\(color) dark \(dark)")
            }
        }
    }

    /// Over dark and light spaces from Dia's own to the greys at the switch, each of Dia's 7 names and a custom one reads
    /// at 3 : 1 on its card, and moves only as far as that needs: under 3.05 : 1 where it moved. Over a space whose top
    /// and bottom differ, as a gradient's do, the name reads on the card over each. Where no tone of the hue reads, as
    /// over a bright green that counts as dark, the name is white.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1268"))
    func everyColoredNameReadsOnItsCardOverEverySpaceAsFarAsTheSpaceAllows() {
        let spaces: [(dark: Bool, grounds: [RGB])] = [
            (true, [Self.diasDark]), (true, [rgb(0x547C7B)]), (true, [rgb(0x727272)]), (true, [Self.diasDark, rgb(0x547C7B)]),
            (false, [Self.diasLight]), (false, [rgb(0xB4B4B4)]), (false, [rgb(0x737373)]), (false, [Self.diasLight, rgb(0x737373)]),
        ]
        for (dark, grounds) in spaces {
            for color in GroupColor.dias.filter({ $0 != .neutral }) + [.custom(0x4AC925)] {
                guard let dia = color.tones(dark: dark).title, let name = color.title(dark: dark, over: grounds) else {
                    Issue.record("\(color) has no name")
                    continue
                }
                let least = grounds.map { ratio(name, card(color, dark: dark, over: $0)) }.min() ?? 0
                #expect(least >= 3, "\(color) dark \(dark) over \(grounds.map(bytes)): \(least)")
                if name != dia { #expect(least < 3.05, "\(color) dark \(dark): moved past 3 : 1, \(least)") }
            }
        }
        #expect(GroupColor.green.title(dark: true, over: [rgb(0x00BF00)]).map(bytes) == hex(0xFFFFFF))
    }

    /// A neutral group's card and box stay the card of #971 that every user of Open folders on cards sees: white 12 % on
    /// a dark space and black 7 % on a light one, with the row's own name. Dia 1.59 draws white 10 % and black 5 % there.
    @Test func neutralKeepsTheCardOf971() {
        let dark = GroupColor.neutral.tones(dark: true), light = GroupColor.neutral.tones(dark: false)
        #expect(dark.box == .white && dark.boxAlpha == 0.12 && dark.title == nil)
        #expect(light.box == .black && light.boxAlpha == 0.07 && light.title == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2178"))
    func tabColorsAreOptIn() throws {
        #expect(!AppSettings().tabColors)
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!settings.tabColors)
        settings.tabColors = true
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).tabColors)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2178"))
    func tabTintRoundTripsAndClearsWithoutChangingOlderFiles() throws {
        var tab = SidebarItem.tab("https://a.example/", title: "A", parent: UUID())
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let original = try encoder.encode(tab)
        #expect(!String(decoding: original, as: UTF8.self).contains("tabColor"))

        for color in [GroupColor.blue, .custom(0x12A5A8)] {
            tab.tabColor = color
            let saved = try encoder.encode(tab)
            tab = try JSONDecoder().decode(SidebarItem.self, from: saved)
            #expect(tab.tabColor == color)
            #expect(tab.groupColor == nil)
            tab.tabColor = GroupColor.clicked(color, own: tab.tabColor)
            #expect(try encoder.encode(tab) == original)
        }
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
        trip.groupColor = .custom(0x12A5A8)
        #expect([trip, museums, denmark, copenhagen].map { drawn($0.id) } == [.custom(0x12A5A8), .custom(0x12A5A8), .custom(0x12A5A8), .amber],
                "a custom color is inherited as Dia's are")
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
    /// click there removes nothing. A custom color under Recent in the ring's picker does the same.
    @Test func aSecondClickOnTheGroupsOwnColorRemovesIt() {
        let colors = GroupColor.dias + [.custom(0x12A5A8), .custom(0xA0B020)]
        for color in colors {
            #expect(GroupColor.clicked(color, own: nil) == color, "\(color) on a group with none")
            #expect(GroupColor.clicked(color, own: color) == nil, "\(color) clicked again")
            #expect(GroupColor.removes(color, own: color), "\(color): its × shows")
            #expect(!GroupColor.removes(color, own: nil), "\(color) inherited: no ×")
            for other in colors where other != color {
                #expect(GroupColor.clicked(color, own: other) == color, "\(color) over \(other)")
                #expect(!GroupColor.removes(color, own: other), "\(color) over \(other): no ×")
            }
        }
    }

    /// The ring after Dia's 8 removes the group's own color when it is a custom color, as the swatch of the group's own
    /// color does: it shows the × and a click leaves the group none. On a group with no color, one of Dia's 8, or a custom
    /// color it inherits, the ring opens the picker.
    @Test func theRingRemovesTheGroupsOwnCustomColorAndElseOpensThePicker() {
        for own in [GroupColor.custom(0x12A5A8), .custom(0xA0B020)] {
            #expect(GroupColor.ringRemoves(own: own), "\(own)")
            #expect(GroupColor.clicked(own, own: own) == nil, "\(own): the click removes it")
        }
        #expect(!GroupColor.ringRemoves(own: nil), "none of its own, a custom color inherited too")
        for dia in GroupColor.dias { #expect(!GroupColor.ringRemoves(own: dia), "\(dia)") }
    }

    /// A custom color is saved under the group's key as its Display P3 value in hex, and read back as the same color;
    /// Dia's 8 by name. Anything else is no color. A color from the picker, in P3 numbers, is kept to 8 bits a channel.
    @Test func aCustomColorIsSavedAsItsDisplayP3Hex() {
        #expect(GroupColor(rawValue: "#12A5A8") == .custom(0x12A5A8))
        #expect(GroupColor.custom(0x12A5A8).rawValue == "#12A5A8" && GroupColor.custom(0x0000FF).rawValue == "#0000FF")
        #expect(GroupColor(rawValue: "#12a5a8") == .custom(0x12A5A8), "lowercase reads too")
        #expect(GroupColor.dias.allSatisfy { GroupColor(rawValue: $0.rawValue) == $0 && !$0.isCustom })
        for bad in ["12A5A8", "#12A5A", "#12A5A80", "#12A5AZ", "#+2A5A8", "#-2A5A8", "teal", ""] {
            #expect(GroupColor(rawValue: bad) == nil, "\(bad)")
        }
        #expect(GroupColor(p3: RGB(18 / 255, 165 / 255, 168 / 255)) == .custom(0x12A5A8))
        #expect(GroupColor(p3: RGB(1.2, -0.1, 0.5)) == .custom(0xFF0080), "outside 0...1 is kept to the edge")
        let json = try? JSONEncoder().encode([GroupColor.custom(0x12A5A8), .blue])
        #expect(json.flatMap { String(data: $0, encoding: .utf8) } == ##"["#12A5A8","blue"]"##)
    }

    func median(_ dark: Bool) -> Double {
        let a = GroupColor.dias.filter { $0 != .neutral }.map { $0.tones(dark: dark).boxAlpha }.sorted()
        return a[a.count / 2]
    }

    /// A custom color is its own swatch in both menus. Its box is the color at full brightness, the same hue and
    /// saturation, at the median share of Dia's 7 colored boxes, dark and light, or less where that card would be more
    /// colorful than Dia's (aCustomCardIsNoMoreColorfulThanDiasMostColorfulCard). Its name is lighter on a dark space
    /// than on a light one, as Dia's are.
    @Test func aCustomColorTakesTonesDerivedAsDiasFollowTheirSwatches() {
        let teal = GroupColor.custom(0x12A5A8), c = RGB(18 / 255, 165 / 255, 168 / 255)
        #expect(teal.swatch(dark: true) == c && teal.swatch(dark: false) == c)
        #expect(median(true) == 0.1522 && median(false) == 0.1293)
        #expect(teal.tones(dark: true).boxAlpha == median(true), "teal's dark card is no more colorful than Dia's")
        for dark in [true, false] {
            let t = teal.tones(dark: dark)
            #expect(t.boxAlpha <= median(dark), "dark \(dark)")
            #expect(abs(t.box.b - 1) < 1e-9 && abs(t.box.r - 18.0 / 168) < 1e-9 && abs(t.box.g - 165.0 / 168) < 1e-9, "dark \(dark)")
            let hsb = (SpaceTheme.hsb(c.r, c.g, c.b), SpaceTheme.hsb(t.box.r, t.box.g, t.box.b))
            #expect(abs(hsb.0.h - hsb.1.h) < 1e-9 && abs(hsb.0.s - hsb.1.s) < 1e-9 && hsb.1.v == 1, "dark \(dark)")
        }
        #expect(GroupColor.custom(0x000000).tones(dark: true).box == .white, "black has no hue: its box is white")
        if let dark = teal.tones(dark: true).title, let light = teal.tones(dark: false).title {
            #expect(luminance(dark) > luminance(light))
        }
    }

    /// GroupColor.oklch agrees with an OKLCH worked out apart from it, through CIE XYZ: #4AC925 in Display P3 is
    /// lightness 0.724, chroma 0.274, hue 143.1.
    @Test func oklchOfADisplayP3Color() {
        let o = GroupColor.oklch(RGB(0x4A / 255.0, 0xC9 / 255.0, 0x25 / 255.0))
        #expect(abs(o.l - 0.724) < 0.0005 && abs(o.c - 0.274) < 0.0005 && abs(o.h - 143.1) < 0.05, "\(o)")
        #expect(GroupColor.oklch(.white).c < 1e-4 && abs(GroupColor.oklch(.white).l - 1) < 1e-4)
    }

    /// A custom color's name and chevron take the OKLCH lightness and chroma of Dia's name nearest it in hue, at the
    /// color's own hue. #4AC925, a pure green, drew its name at lightness 0.767 and chroma 0.204 on a dark space, made
    /// from the color itself; now it takes green's dark name's 0.652 and 0.113, which is #72A067.
    @Test func aCustomColorsNameTakesTheLightnessAndChromaOfDiasNearestName() {
        let pick = GroupColor.custom(0x4AC925)
        guard let name = pick.tones(dark: true).title, let green = GroupColor.green.tones(dark: true).title else {
            Issue.record("no name")
            return
        }
        let o = GroupColor.oklch(name), g = GroupColor.oklch(green), own = GroupColor.oklch(pick.swatch(dark: true))
        #expect(abs(o.l - g.l) < 0.002 && abs(o.c - g.c) < 0.002 && abs(o.h - own.h) < 0.5, "\(o) for \(g) at \(own.h)")
        #expect(bytes(name) == hex(0x72A067))
        let light = pick.tones(dark: false).title.map(GroupColor.oklch), gl = GroupColor.oklch(GroupColor.green.tones(dark: false).title ?? .black)
        #expect(light.map { abs($0.l - gl.l) < 0.002 && abs($0.c - gl.c) < 0.002 } == true, "light: green's light name")
    }

    /// The names of all 360 hues at full saturation and brightness, in Display P3, stay inside the lightness and chroma
    /// of Dia's 7 names, dark and light.
    @Test func theNamesOfEveryHueStayInsideDiasRange() {
        for dark in [true, false] {
            let dia = GroupColor.dias.compactMap { $0.tones(dark: dark).title.map(GroupColor.oklch) }
            let l = (dia.map(\.l).min() ?? 0, dia.map(\.l).max() ?? 0), c = (dia.map(\.c).min() ?? 0, dia.map(\.c).max() ?? 0)
            var outside = [String]()
            for h in 0..<360 {
                let p = SpaceTheme.rgb(h: Double(h) / 360, s: 1, v: 1)
                guard let name = GroupColor(p3: RGB(p.0, p.1, p.2)).tones(dark: dark).title else { outside.append("\(h) none"); continue }
                let o = GroupColor.oklch(name)
                if o.l < l.0 - 0.001 || o.l > l.1 + 0.001 || o.c < c.0 - 0.001 || o.c > c.1 + 0.001 { outside.append("\(h): \(o)") }
            }
            #expect(outside.isEmpty, "dark \(dark), Dia's L \(l) C \(c): \(outside.prefix(5))")
        }
    }

    /// A grey custom color, chroma under 0.04, has no hue to give a name: it keeps the row's own name and chevron, as
    /// neutral does, dark and light. #172212, a very dark green at chroma 0.039, is one.
    @Test func aGreyCustomColorKeepsTheRowsName() {
        for grey in [0x808080, 0x000000, 0xFFFFFF, 0x172212] as [UInt32] {
            #expect(GroupColor.custom(grey).tones(dark: true).title == nil && GroupColor.custom(grey).tones(dark: false).title == nil,
                    "\(String(format: "#%06X", grey))")
        }
        #expect(GroupColor.custom(0x4AC925).tones(dark: true).title != nil)
    }

    /// A custom color's card, laid over the space Dia's boxes were measured over, is no more colorful in OKLCH than Dia's
    /// most colorful card there, dark and light: its share drops to where it is as colorful. #FF00FF drew a dark card of
    /// chroma 0.104 at the median share; now it takes a lower share, at the cap.
    @Test func aCustomCardIsNoMoreColorfulThanDiasMostColorfulCard() {
        for (dark, space) in [(true, 22.19 / 255), (false, 244.73 / 255)] {
            func chroma(_ t: GroupColor.Tones) -> Double {
                GroupColor.oklch(RGB(space + t.boxAlpha * (t.box.r - space), space + t.boxAlpha * (t.box.g - space),
                                     space + t.boxAlpha * (t.box.b - space))).c
            }
            let cap = GroupColor.dias.filter { $0 != .neutral }.map { chroma($0.tones(dark: dark)) }.max() ?? 0
            var over = [String]()
            for h in 0..<360 {
                let p = SpaceTheme.rgb(h: Double(h) / 360, s: 1, v: 1), t = GroupColor(p3: RGB(p.0, p.1, p.2)).tones(dark: dark)
                if chroma(t) > cap + 1e-6 { over.append("\(h): \(chroma(t))") }
            }
            #expect(over.isEmpty, "dark \(dark), cap \(cap): \(over.prefix(5))")
            let magenta = GroupColor.custom(0xFF00FF).tones(dark: dark)
            #expect(magenta.boxAlpha < median(dark) && abs(chroma(magenta) - cap) < 0.001, "dark \(dark): \(magenta.boxAlpha)")
        }
    }

    /// Through the name rule, Dia's 7 swatches, taken as custom colors, get Dia's own 7 names back: within 2 units of
    /// 255 in light, and in dark within 2 but for rose's and red's blue, whose swatches lie a few degrees of hue from
    /// their names. Measured on a running Dia 1.59, Display P3.
    @Test func theNameRuleGivesDiasSevenNamesBack() {
        var over = [String]()
        for color in GroupColor.dias where color != .neutral {
            for dark in [true, false] {
                let derived = GroupColor(p3: color.swatch(dark: dark)).tones(dark: dark).title
                let measured = color.tones(dark: dark).title
                guard let derived, let measured else { Issue.record("\(color) has no name"); continue }
                for (channel, (a, b)) in zip(["r", "g", "b"], zip(bytes(derived), bytes(measured))) {
                    #expect(abs(a - b) <= 7, "\(color) dark \(dark) \(channel)")
                    if abs(a - b) > 2 { over.append("\(color)\(dark ? "D" : "L").\(channel)") }
                }
            }
        }
        #expect(over.sorted() == ["redD.b", "roseD.b"])
    }

    /// The ring's picker keeps the last 3 custom colors picked, newest first, each once: one picked again moves to the
    /// front. Dia's 8 never join them, as the menu row always holds those.
    @Test func theRecentCustomColorsAreTheLastThreeNewestFirst() {
        let a = GroupColor.custom(0x12A5A8), b = GroupColor.custom(0xA0B020), c = GroupColor.custom(0xB040C0), d = GroupColor.custom(0x2050E0)
        var recents: [GroupColor] = []
        for color in [a, b, c] { recents = GroupColor.recents(recents, adding: color) }
        #expect(recents == [c, b, a])
        recents = GroupColor.recents(recents, adding: a)
        #expect(recents == [a, c, b], "picked again: to the front, once")
        recents = GroupColor.recents(recents, adding: d)
        #expect(recents == [d, a, c], "at most 3: the oldest goes")
        for dia in GroupColor.dias { #expect(GroupColor.recents(recents, adding: dia) == recents, "\(dia) never joins") }
        #expect(GroupColor.recentLimit == 3)
    }

    /// Chromium's 9 colors as Dia's 8, for the groups extensions make: grey is neutral, yellow amber, pink rose, and
    /// cyan, which has no swatch, blue. `Chromium` is `tab_groups::TabGroupColorId`, so its raw values are the
    /// engine's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func chromiumsNineColorsMapOntoDiasEight() {
        let mapped = GroupColor.Chromium.allCases.map { ($0.rawValue, GroupColor($0)) }
        #expect(mapped.map(\.0) == Array(0...8))
        #expect(mapped.map(\.1) == [.neutral, .blue, .red, .amber, .green, .rose, .purple, .blue, .orange])
        #expect(Set(mapped.map(\.1)) == Set(GroupColor.dias), "every one of Dia's colors is reached")
    }
}
