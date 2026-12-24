import CraCore
import Foundation
import Testing

/// Max ▸ Add color to new tab groups (Cra's own): a group that first holds tabs from two or more sites gets one of Dia's
/// colors from its pages' colors, and Apple Intelligence picks one when they give more than one.
struct GroupAutoColorTests {
    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    /// A list with `group` in it and `tabs` in the group, each tab's parent set.
    func group(_ group: SidebarItem, _ urls: [String], in parent: SidebarItem) -> [SidebarItem] {
        var g = group, list = parent
        let tabs = urls.map { SidebarItem.tab($0, parent: g.id) }
        g.parentID = list.id
        g.children = tabs.map(\.id)
        list.children.append(g.id)
        return [list, g] + tabs
    }

    let today = SidebarItem(id: UUID(), parentID: nil, title: nil, children: [], isUnread: false, createdAt: Date(),
                            data: .container(.today(spaceID: UUID())))

    /// Each page color goes to the nearest of Dia's 7 by its hue and chroma, its lightness aside: sites' own colors land
    /// where people would name them, pure blue and a dark navy too, though pure blue's hue alone lies nearer purple's.
    @Test func pageColorsMapToTheNearestOfDiasColors() {
        let cases: [(String, GroupColor)] = [
            ("#FF0033", .red), ("#E50914", .red), ("#E60023", .red), // YouTube, Netflix, Pinterest
            ("#FFC0CB", .rose), // a pale pink
            ("#FF4500", .orange), ("#F48024", .orange), ("#D97757", .orange), // Reddit, Stack Overflow, Claude
            ("#FF9900", .amber), ("#FBBC05", .amber), ("#FFFF00", .amber), // Amazon, Google's yellow, pure yellow
            ("#1DB954", .green), ("#25D366", .green), // Spotify, WhatsApp
            ("#1877F2", .blue), ("#0A66C2", .blue), ("#0000FF", .blue), ("#000080", .blue), // Facebook, LinkedIn
            ("#9146FF", .purple), ("#5865F2", .purple), ("#4A154B", .purple), // Twitch, Discord, Slack
        ]
        for (hex, color) in cases {
            #expect(GroupAutoColor.swatch(hex: hex) == color, "\(hex)")
        }
        #expect(GroupAutoColor.swatch(hex: "1877f2") == .blue, "without the #, in lower case")
        #expect(!GroupAutoColor.choices.contains(.neutral) && GroupAutoColor.choices.count == 7)
    }

    /// Greys, near-whites and near-blacks have no hue to map: white and GitHub's light header, mid grey, dark themes, a
    /// pale cream, a pale alert yellow, a blue grey and a black with a violet tint.
    @Test func greysAndNearWhitesAndNearBlacksGiveNoColor() {
        for hex in ["#FFFFFF", "#F6F8FA", "#FAFAF5", "#808080", "#404040", "#24292F", "#0D1117", "#1B1B1C", "#FFF8DC",
                    "#FFF3CD", "#607D8B", "#1A0033", "#000000"] {
            #expect(GroupAutoColor.swatch(hex: hex) == nil, "\(hex)")
        }
        #expect(GroupAutoColor.swatch(hex: "not a color") == nil)
    }

    /// A tab's color is its toolbar's, and its icon's when the toolbar has none with a hue, as most pages are white at the
    /// top.
    @Test func aTabsColorIsItsToolbarsElseItsIcons() {
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 1, icon: "#FF0033") == .blue)
        #expect(GroupAutoColor.swatch(toolbar: "#FFFFFF", toolbarLoad: 1, load: 1, icon: "#FF0033") == .red)
        #expect(GroupAutoColor.swatch(toolbar: nil, toolbarLoad: 1, load: 1, icon: "#1DB954") == .green)
        #expect(GroupAutoColor.swatch(toolbar: "#FFFFFF", toolbarLoad: 1, load: 1, icon: "#F6F8FA") == nil)
        #expect(GroupAutoColor.swatch(toolbar: nil, toolbarLoad: 1, load: 1, icon: nil) == nil)
    }

    /// A tab keeps its last page's toolbar color while its next page loads, and a page that loads behind is read only on
    /// screen. Until its toolbar is read off the page it shows, a tab that left a blue site gives its icon's color, which
    /// is the site it shows now, or none while that icon has not come in: never the blue of the site it left.
    @Test func aTabWhoseToolbarIsNotReadOffItsPageGivesItsIconsColor() {
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 2, icon: "#FF0033") == .red)
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 2, icon: nil) == nil)
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 2, icon: "#F6F8FA") == nil)
        // A group of a red page and a tab that left a blue site for one still loading: red alone, with no model.
        let tabs = [GroupAutoColor.swatch(toolbar: "#E60023", toolbarLoad: 1, load: 1, icon: nil),
                    GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 2, icon: nil)]
        #expect(GroupAutoColor.candidates(tabs) == [.red])
    }

    /// A page's load ends, and its toolbar reading (a screenshot) starts; the color is stored only when the reading
    /// comes back, and never when it fails. Between the two, and after a failure, the tab still holds its last page's
    /// color, though its page no longer loads or waits to be on screen. Its toolbar counts only once a reading of the
    /// load its page is on stored it. A tab with no live page saved its color with the page it shows, so that counts.
    @Test func aToolbarReadingThatHasNotComeBackForThePageGivesTheIconsColor() {
        // Load 2 has ended. Its reading runs, or failed: the blue is load 1's, the site the tab left.
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 2, icon: "#FF0033") == .red)
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 2, icon: nil) == nil)
        // A group of a red page and that tab: red alone, with no model, and not blue and red for the model.
        let tabs = [GroupAutoColor.swatch(toolbar: "#E60023", toolbarLoad: 3, load: 3, icon: nil),
                    GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 1, load: 2, icon: nil)]
        #expect(GroupAutoColor.candidates(tabs) == [.red])
        // The reading of load 2 came back blue: the toolbar's.
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: 2, load: 2, icon: "#FF0033") == .blue)
        // No live page: the saved toolbar color.
        #expect(GroupAutoColor.swatch(toolbar: "#1877F2", toolbarLoad: nil, load: nil, icon: "#FF0033") == .blue)
    }

    /// The candidates: each color once, the one most tabs give first, a tie to the earlier tab, tabs with none skipped.
    @Test func candidatesGoByHowManyTabsGiveThemThenByTheFirstTab() {
        #expect(GroupAutoColor.candidates([.green, .blue, nil, .blue]) == [.blue, .green])
        #expect(GroupAutoColor.candidates([.red, .blue, .blue, nil, .red, .green]) == [.red, .blue, .green])
        #expect(GroupAutoColor.candidates([.amber, .purple]) == [.amber, .purple])
        #expect(GroupAutoColor.candidates([nil, nil]) == [])
        #expect(GroupAutoColor.candidates([]) == [])
    }

    /// One candidate is the color with no model; two or more go to the model.
    @Test func onlyTwoOrMoreCandidatesAskTheModel() {
        #expect(!GroupAutoColor.asksModel([]))
        #expect(!GroupAutoColor.asksModel([.blue]))
        #expect(GroupAutoColor.asksModel([.blue, .red]))
    }

    /// The model's answer counts only when it names a candidate. Anything else, a failure or no answer in time (nil),
    /// gives the first candidate; with none, nothing is written.
    @Test func anAnswerOutsideTheCandidatesFallsBackToTheFirst() {
        let candidates: [GroupColor] = [.blue, .red]
        #expect(GroupAutoColor.color(answer: "red", candidates: candidates) == .red)
        #expect(GroupAutoColor.color(answer: " Red\n", candidates: candidates) == .red)
        #expect(GroupAutoColor.usable("red", in: candidates) == .red)
        #expect(GroupAutoColor.color(answer: "purple", candidates: candidates) == .blue, "Dia's, but not a candidate")
        #expect(GroupAutoColor.usable("purple", in: candidates) == nil)
        #expect(GroupAutoColor.color(answer: "neutral", candidates: candidates) == .blue)
        #expect(GroupAutoColor.color(answer: "", candidates: candidates) == .blue)
        #expect(GroupAutoColor.color(answer: nil, candidates: candidates) == .blue, "a failure or a timeout")
        #expect(GroupAutoColor.color(answer: nil, candidates: [.green]) == .green)
        #expect(GroupAutoColor.color(answer: "red", candidates: []) == nil)
    }

    /// A group's sites are its web pages' hosts, "www." dropped, in a split or a group inside it too.
    @Test func aGroupsSitesAreItsPagesHosts() {
        var trip = SidebarItem.folder("Trip", parent: nil)
        var inner = SidebarItem.folder("Hotels", parent: trip.id)
        var split = SidebarItem.split(parent: trip.id)
        let a = SidebarItem.tab("https://www.youtube.com/watch?v=1", parent: trip.id)
        let b = SidebarItem.tab("https://youtube.com/watch?v=2", parent: split.id)
        let c = SidebarItem.tab("https://booking.com/hotel", parent: inner.id)
        let blank = SidebarItem.tab("about:blank", parent: trip.id)
        let file = SidebarItem.tab("file:///Users/me/plan.pdf", parent: trip.id)
        split.children = [b.id]
        inner.children = [c.id]
        trip.children = [a.id, split.id, inner.id, blank.id, file.id]
        let item = lookup([trip, inner, split, a, b, c, blank, file])
        #expect(GroupAutoColor.sites(of: trip, item: item) == ["youtube.com", "booking.com"])
        #expect(GroupAutoColor.tabs(in: trip, item: item).map(\.id) == [a.id, b.id, c.id, blank.id, file.id])
        #expect(GroupAutoColor.sites(of: inner, item: item) == ["booking.com"])
    }

    /// A group a person made, a ⌘-click group and a Tidy Tabs group take a color at the top of their list; a group inside a
    /// group draws the color around it, and a live folder fills itself.
    @Test func whichGroupsTakeAColor() {
        let pinned = SidebarItem(id: UUID(), parentID: nil, title: nil, children: [], isUnread: false, createdAt: Date(),
                                 data: .container(.pinned(spaceID: UUID())))
        let made = SidebarItem.folder("Trip", parent: pinned.id)
        var link = SidebarItem.folder("Group 1", parent: today.id)
        link.linkGroup = true
        let tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        let nested = SidebarItem.folder("Hotels", parent: made.id)
        var live = SidebarItem.folder("Pull requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let tab = SidebarItem.tab("https://a.com", parent: today.id)
        let item = lookup([pinned, today, made, link, tidy, nested, live, tab])
        #expect(GroupAutoColor.takes(made, item: item))
        #expect(GroupAutoColor.takes(link, item: item))
        #expect(GroupAutoColor.takes(tidy, item: item))
        #expect(!GroupAutoColor.takes(nested, item: item))
        #expect(!GroupAutoColor.takes(live, item: item))
        #expect(!GroupAutoColor.takes(tab, item: item))
    }

    /// A color is written only on cards with the switch on, on a group that takes one and has no color of its own: a
    /// color the person picked, Dia's neutral too, stays.
    @Test func aColorIsWrittenOnlyOverNoColor() {
        let list = group(.folder("Trip", parent: nil), ["https://a.com", "https://b.com"], in: today)
        let item = lookup(list)
        var trip = list[1]
        #expect(GroupAutoColor.writes(trip, item: item, cards: true, enabled: true))
        #expect(!GroupAutoColor.writes(trip, item: item, cards: false, enabled: true), "Open folders on cards off")
        #expect(!GroupAutoColor.writes(trip, item: item, cards: true, enabled: false), "the switch off")
        trip.groupColor = .green
        #expect(!GroupAutoColor.writes(trip, item: item, cards: true, enabled: true), "a color the person picked")
        trip.groupColor = .neutral
        #expect(!GroupAutoColor.writes(trip, item: item, cards: true, enabled: true), "neutral picked is a color too")
    }

    /// Once: a group is looked at when it first holds tabs from two or more sites, and never again, whatever joins or
    /// leaves. The first look after a launch only takes note, so a group that already holds several sites is not new.
    @Test func aGroupIsLookedAtOnceWhenItFirstHoldsTwoSites() {
        let old = group(.folder("Old", parent: nil), ["https://a.com", "https://b.com"], in: today)
        var list = old
        var watch = GroupAutoColor.Watch()
        func look() -> [UUID] {
            watch.groupsToLook(list.filter(\.isFolder), item: lookup(list), cards: true, enabled: true, available: true)
        }
        #expect(look().isEmpty, "the first look only takes note")

        // A new group with one site is not new yet; its second site makes it so, once.
        let made = group(.folder("Trip", parent: nil), ["https://a.com", "https://a.com/2"], in: list[0])
        list = made + list.dropFirst()
        let trip = made[1]
        #expect(look().isEmpty, "one site")
        let second = SidebarItem.tab("https://b.com", parent: trip.id)
        list[1].children.append(second.id)
        list.append(second)
        #expect(look() == [trip.id])
        #expect(look().isEmpty, "looked at once")
        let third = SidebarItem.tab("https://c.com", parent: trip.id)
        list[1].children.append(third.id)
        list.append(third)
        #expect(look().isEmpty, "a tab that joins later changes nothing")
    }

    /// A group with a color of its own when it first holds two sites is noted and left alone, and keeps being left alone
    /// once that color comes off. A group inside a group is not looked at.
    @Test func aGroupWithAColorOrInsideAGroupIsNotLookedAt() {
        var list = [today]
        var watch = GroupAutoColor.Watch()
        func look() -> [UUID] {
            watch.groupsToLook(list.filter(\.isFolder), item: lookup(list), cards: true, enabled: true, available: true)
        }
        _ = look()
        var picked = SidebarItem.folder("Picked", parent: nil)
        picked.groupColor = .amber
        list = group(picked, ["https://a.com", "https://b.com"], in: list[0])
        #expect(look().isEmpty, "a color the person picked")
        list[1].groupColor = nil
        #expect(look().isEmpty, "noted when it first held two sites")

        let outerID = list[1].id
        let inner = group(.folder("Inner", parent: nil), ["https://c.com", "https://d.com"], in: list[1])
        list[1] = inner[0]
        list += inner.dropFirst()
        #expect(inner[1].parentID == outerID)
        #expect(look().isEmpty, "a group inside a group draws the color around it")
    }

    /// Off (cards, the switch or Apple Intelligence), nothing is looked at, and the first look once all are on again only
    /// takes note: a group that got its second site meanwhile is not new.
    @Test func turningAGateOnAgainOnlyTakesNote() {
        var list = group(.folder("Trip", parent: nil), ["https://a.com"], in: today)
        var watch = GroupAutoColor.Watch()
        func look(cards: Bool = true, enabled: Bool = true, available: Bool = true) -> [UUID] {
            watch.groupsToLook(list.filter(\.isFolder), item: lookup(list), cards: cards, enabled: enabled, available: available)
        }
        _ = look()
        let second = SidebarItem.tab("https://b.com", parent: list[1].id)
        list[1].children.append(second.id)
        list.append(second)
        #expect(look(cards: false).isEmpty)
        #expect(look(enabled: false).isEmpty)
        #expect(look(available: false).isEmpty)
        #expect(look().isEmpty, "the first look with all on again takes note")
    }

    /// The model reads the titles, the name a person gave a tab first, each on one line and cut, and the candidates'
    /// names. A tab with no page or no title gives none.
    @Test func thePromptListsTheTitlesAndTheCandidates() {
        var list = group(.folder("Trip", parent: nil), ["https://a.com", "https://b.com", "about:blank", "https://c.com"],
                         in: today)
        list[2].data = .tab(TabData(url: "https://a.com", title: "Flights to\nLisbon"))
        list[3].data = .tab(TabData(url: "https://b.com", title: "Hotel Avenida"))
        list[3].title = "Our hotel"
        list[5].data = .tab(TabData(url: "https://c.com", title: String(repeating: "x", count: 300)))
        let titles = GroupAutoColor.titles(of: list[1], item: lookup(list))
        #expect(titles.count == 3)
        #expect(titles[0] == "Flights to Lisbon")
        #expect(titles[1] == "Our hotel")
        #expect(titles[2].count == GroupAutoColor.titleLength)
        let prompt = GroupAutoColor.prompt(titles: Array(titles.prefix(2)), candidates: [.blue, .amber])
        #expect(prompt == "Tab titles:\n- Flights to Lisbon\n- Our hotel\nColors: blue, amber")

        let many = group(.folder("Many", parent: nil), (0..<30).map { "https://s\($0).com" }, in: today)
        var named = many
        for i in 2..<named.count { named[i].data = .tab(TabData(url: "https://s\(i).com", title: "Page \(i)")) }
        #expect(GroupAutoColor.titles(of: named[1], item: lookup(named)).count == GroupAutoColor.maximumTitles)
    }

    /// A group whose color goes to the extension that made it gets none from its pages, also once the person removed its
    /// color: the extension would take it for the person's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aGroupSharedWithAnExtensionGetsNoColor() {
        let list = group(.folder("Claude", parent: nil), ["https://a.com", "https://b.com"], in: today)
        #expect(GroupAutoColor.writes(list[1], item: lookup(list), cards: true, enabled: true))
        #expect(!GroupAutoColor.writes(list[1], item: lookup(list), cards: true, enabled: true, shared: true))
    }

    /// settings.json from before the switch loads with it off; it is in the usage stats, as every switch is.
    @Test func theSwitchIsOffUntilTurnedOn() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"tidyGroupNames": true}"#.utf8))
        #expect(!old.groupAutoColor)
        #expect(!AppSettings().groupAutoColor)
        var on = AppSettings()
        on.groupAutoColor = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        #expect(back.groupAutoColor)
        #expect(UsageStats.reportedSettings.contains("groupAutoColor"))
        #expect(SettingsIndex.entries.contains { $0.page == .max && $0.title == "Add color to new tab groups" })
    }
}
