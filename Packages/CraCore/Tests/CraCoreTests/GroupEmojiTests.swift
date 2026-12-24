import CraCore
import Foundation
import Testing

/// Settings ▸ Max ▸ "Add emoji to new tab groups", Cra's own and off by default: on Open folders on cards and with Apple
/// Intelligence on the Mac, a group in Today that first holds tabs from two or more sites gets one emoji, once, picked
/// from its tab titles and nothing else.
struct GroupEmojiTests {
    /// A sidebar the tests change between the watch's looks: Pinned and Today, and the groups in them.
    struct Sidebar {
        var items: [UUID: SidebarItem] = [:]
        let space = UUID()
        let today: SidebarItem
        let pinned: SidebarItem

        init() {
            today = SidebarItem.container(.today(spaceID: space))
            pinned = SidebarItem.container(.pinned(spaceID: space))
            items[today.id] = today
            items[pinned.id] = pinned
        }

        func item(_ id: UUID) -> SidebarItem? { items[id] }
        var groups: [SidebarItem] {
            (items[pinned.id]!.children + items[today.id]!.children).compactMap { items[$0] }.filter(\.isFolder)
        }

        mutating func group(_ name: String, _ urls: [String], pinned inPinned: Bool = false,
                            change: (inout SidebarItem) -> Void = { _ in }) -> UUID {
            let parent = inPinned ? pinned.id : today.id
            var g = SidebarItem.folder(name, parent: parent)
            change(&g)
            items[g.id] = g
            items[parent]!.children.append(g.id)
            for url in urls { _ = add(url, to: g.id) }
            return g.id
        }

        @discardableResult
        mutating func add(_ url: String, title: String = "", to parent: UUID) -> UUID {
            let t = SidebarItem.tab(url, title: title, parent: parent)
            items[t.id] = t
            items[parent]!.children.append(t.id)
            return t.id
        }

        mutating func remove(_ id: UUID) {
            guard let p = items[id]?.parentID else { return }
            items[p]!.children.removeAll { $0 == id }
            items[id] = nil
        }

        mutating func move(_ id: UUID, to parent: UUID) {
            guard var it = items[id], let from = it.parentID else { return }
            items[from]!.children.removeAll { $0 == id }
            it.parentID = parent
            items[id] = it
            items[parent]!.children.append(id)
        }
    }

    /// Off on a new Mac and in a settings.json that predates it, saved when on, and reported like the other settings.
    @Test func theSwitchStartsOffAndIsReportedLikeTheOthers() throws {
        #expect(!AppSettings().groupEmoji)
        #expect(!(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))).groupEmoji)
        var on = AppSettings()
        on.groupEmoji = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).groupEmoji)
        #expect(UsageStats.reportedSettings.contains("groupEmoji"))
        #expect(!UsageStats.unreportedSettings.contains("groupEmoji"))
        #expect(UsageStats.changedSettings(on)["groupEmoji"] == "true")
    }

    /// Cra asks only on cards, with the switch on and Apple Intelligence available, for a group in Today that is not a
    /// ⌘-click group, a Tidy Tabs group or a live folder, has no icon, holds tabs from two or more sites and was not asked
    /// about before. A pinned folder is no new tab group, so it gets none, though it shows its first tab's logo on cards.
    @Test func asksOnlyWhenEveryConditionHolds() {
        var s = Sidebar()
        let trip = s.group("Trip", [])
        let work = s.group("Work", [], pinned: true)
        let group = s.item(trip)!
        func asks(_ g: SidebarItem = group, sites: Int = 2, cards: Bool = true, enabled: Bool = true, available: Bool = true,
                  askedBefore: Bool = false, makerIcon: Bool = false) -> Bool {
            GroupEmoji.asks(g, item: s.item, sites: sites, cards: cards, enabled: enabled, available: available,
                            askedBefore: askedBefore, makerIcon: { id, group in makerIcon && id == "claude" && group == g.id })
        }
        #expect(asks())
        #expect(asks(sites: 5))
        #expect(!asks(sites: 1), "one site: the first tab's logo")
        #expect(!asks(sites: 0))
        #expect(!asks(cards: false), "only on Open folders on cards")
        #expect(!asks(enabled: false), "the switch is off")
        #expect(!asks(available: false), "without Apple Intelligence, the first tab's logo")
        #expect(!asks(askedBefore: true), "once")
        var link = group
        link.linkGroup = true
        #expect(!asks(link), "a ⌘-click group shows the tab clicked from")
        var picked = group
        picked.groupIconKey = "custom-emoji-trip"
        #expect(!asks(picked), "a picked icon stays")
        var made = group
        made.groupMaker = "claude"
        #expect(!asks(made, makerIcon: true), "a group an extension made shows the extension's icon")
        #expect(asks(made), "and takes an emoji once the extension is removed")
        var live = group
        live.liveFolder = LiveFolderData()
        #expect(!asks(live), "a live folder keeps its glyph")
        #expect(!asks(SidebarItem.tabGroup("Reading", parent: s.today.id)), "a Tidy Tabs group has no Change Icon…")
        #expect(!asks(s.item(work)!), "a pinned folder is no new tab group")
        #expect(!asks(SidebarItem.tab("https://a.example/", parent: s.today.id)))
    }

    /// The emoji rule counts sites as the color rule does (`GroupAutoColor.sites`): the hosts of a group's web pages,
    /// "www." and case dropped, in a split and a group inside it too. A tab with no page, or an address that is not a
    /// web page, adds none.
    @Test func sitesAreTheHostsOfTheGroupsPages() {
        var s = Sidebar()
        let trip = s.group("Trip", ["https://en.wikipedia.org/wiki/Rome", "https://EN.Wikipedia.org/wiki/Florence"])
        #expect(GroupAutoColor.sites(of: s.item(trip)!, item: s.item) == ["en.wikipedia.org"])
        s.add("https://www.booking.com/hotel", to: trip)
        s.add("https://booking.com/flights", to: trip)
        s.add("", to: trip)
        s.add("about:blank", to: trip)
        s.add("file:///Users/someone/notes.txt", to: trip)
        s.add("cra://easel/0", to: trip)
        #expect(GroupAutoColor.sites(of: s.item(trip)!, item: s.item) == ["en.wikipedia.org", "booking.com"])
        var split = SidebarItem.split(parent: trip)
        let pane = SidebarItem.tab("https://maps.example/rome", parent: split.id)
        split.children = [pane.id]
        s.items[split.id] = split
        s.items[pane.id] = pane
        s.items[trip]!.children.append(split.id)
        var inner = SidebarItem.folder("Food", parent: trip)
        let food = SidebarItem.tab("https://food.example/pasta", parent: inner.id)
        inner.children = [food.id]
        s.items[inner.id] = inner
        s.items[food.id] = food
        s.items[trip]!.children.append(inner.id)
        #expect(GroupAutoColor.sites(of: s.item(trip)!, item: s.item) == ["en.wikipedia.org", "booking.com", "maps.example", "food.example"])
    }

    /// The model gets the titles of the group's tabs and nothing else: no address, no host. Each title is one line, the
    /// name a person gave a tab first; a tab with no page or no title yet gives none. At most 20, each cut to 100
    /// characters.
    @Test func theModelGetsOnlyTheTabTitles() {
        var s = Sidebar()
        let trip = s.group("Trip", [])
        s.add("https://en.wikipedia.org/wiki/Rome?token=secret", title: "Rome - Wikipedia", to: trip)
        s.add("https://www.booking.com/hotels", title: "Hotels in\nRome |\tBooking.com", to: trip)
        let renamed = s.add("https://hotel.example/rooms", title: "Rooms - Hotel Example", to: trip)
        s.items[renamed]!.title = "My hotel"
        s.add("", to: trip)
        s.add("https://maps.example/rome", to: trip)
        let titles = GroupEmoji.titles(of: s.item(trip)!, item: s.item)
        #expect(titles == ["Rome - Wikipedia", "Hotels in Rome | Booking.com", "My hotel"])
        let prompt = GroupEmoji.prompt(titles: titles)
        #expect(prompt == "Tab titles:\n- Rome - Wikipedia\n- Hotels in Rome | Booking.com\n- My hotel")
        for leak in ["wikipedia.org", "secret", "booking.com/", "hotel.example", "maps.example", "Rooms"] {
            #expect(!prompt.contains(leak), "\(leak) is not a tab title")
        }
        #expect(!GroupEmoji.instructions.isEmpty)

        let many = s.group("Many", [])
        for i in 1...25 { s.add("https://site\(i).example/", title: "Page \(i) " + String(repeating: "x", count: 150), to: many) }
        let cut = GroupEmoji.titles(of: s.item(many)!, item: s.item)
        #expect(cut.count == GroupAutoColor.maximumTitles)
        #expect(cut.allSatisfy { $0.count == GroupAutoColor.titleLength })
        #expect(cut.first?.hasPrefix("Page 1 ") == true && cut.last?.hasPrefix("Page 20 ") == true)
    }

    /// The watch asks about a group once, when it first holds tabs from two or more sites. Its first look only takes note:
    /// a group that holds two sites already is not new. Tabs that join or leave later ask nothing more, nor does a group
    /// with a picked icon once its icon is removed. A ⌘-click group and a pinned folder take none and are not noted: a
    /// ⌘-click group that becomes the person's, and a pinned folder let go in Today, are new groups there. While cards,
    /// the switch or Apple Intelligence is off, nothing is asked, and the first look after that only takes note again.
    @Test func aGroupIsAskedAboutOnceWhenItFirstHoldsTwoSites() {
        var s = Sidebar()
        var watch = GroupEmoji.Watch()
        func look(cards: Bool = true, enabled: Bool = true, available: Bool = true) -> [UUID] {
            watch.groupsToAsk(s.groups, item: s.item, cards: cards, enabled: enabled, available: available)
        }
        let old = s.group("Old", ["https://wiki.example/a", "https://news.example/b"])
        let trip = s.group("Trip", ["https://wiki.example/rome"])
        #expect(look() == [], "the first look takes note: Old holds two sites already, and Trip one")

        s.add("https://wiki.example/florence", to: trip)
        #expect(look() == [], "two tabs of one site")
        let hotel = s.add("https://booking.example/hotel", to: trip)
        #expect(look() == [trip], "Trip now holds two sites")
        #expect(look() == [], "once")
        let maps = s.add("https://maps.example/rome", to: trip)
        #expect(look() == [], "a third site changes nothing")
        s.remove(hotel)
        s.remove(maps)
        #expect(look() == [], "back to one site")
        s.add("https://booking.example/hotel", to: trip)
        #expect(look() == [], "back to two sites: asked before")
        #expect(!look().contains(old))

        let fresh = s.group("Fresh", ["https://a.example/", "https://b.example/"])
        #expect(look() == [fresh], "a group made with two sites is new")

        let link = s.group("Group 1", ["https://search.example/"]) { $0.linkGroup = true }
        s.add("https://result.example/", to: link)
        #expect(look() == [], "a ⌘-click group")
        s.items[link]!.linkGroup = nil
        #expect(look() == [link], "once it is the person's, it is a new group with two sites")

        let work = s.group("Work", ["https://a.example/", "https://b.example/"], pinned: true)
        #expect(look() == [], "a pinned folder")
        s.move(work, to: s.today.id)
        #expect(look() == [work], "let go in Today with two sites, it is a new group there")

        let picked = s.group("Picked", ["https://a.example/"]) { $0.groupIconKey = "custom-emoji-picked" }
        s.add("https://b.example/", to: picked)
        #expect(look() == [], "a picked icon")
        s.items[picked]!.groupIconKey = nil
        #expect(look() == [], "its icon removed later: it held two sites before")

        let quiet = s.group("Quiet", ["https://a.example/"])
        let late = s.group("Late", ["https://a.example/"])
        s.add("https://b.example/", to: quiet)
        #expect(look(enabled: false) == [], "the switch is off")
        s.add("https://b.example/", to: late)
        #expect(look(available: false) == [], "Apple Intelligence is off")
        #expect(look(cards: false) == [], "cards are off")
        #expect(look() == [], "on again, the first look takes note: Quiet and Late are not new")

        let after = s.group("After", ["https://a.example/"])
        #expect(look() == [])
        s.add("https://b.example/", to: after)
        #expect(look() == [after], "and the watch acts again")
    }

    /// One emoji from the model's answer: the first emoji in it, a flag, a keycap or a sequence whole. No emoji, none.
    static let answers: [(String, String?)] = [
        ("🍝", "🍝"), (" 🇮🇹\n", "🇮🇹"), ("👩‍💻 Coding", "👩‍💻"), ("Trip ✈️", "✈️"), ("1️⃣", "1️⃣"), ("Room 101 🛏️", "🛏️"),
        ("Pasta", nil), ("1", nil), ("©", nil), ("", nil),
    ]

    @Test(arguments: answers)
    func theAnswerGivesOneEmoji(answer: String, emoji: String?) {
        #expect(GroupEmoji.emoji(in: answer) == emoji)
    }
}
