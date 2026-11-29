import CraCore
import Foundation
import Testing

/// Arc Search's "Pin to Space:" from the iPhone: the requests a phone writes beside the sync bundle, what a Mac does
/// with them, and what the phone shows while they wait (#829).
struct PhonePinsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 24 * 3600

    /// "Work" with a pinned tab, a folder "Docs" holding a folder "Specs", a live folder and a Today tab; and "Play".
    struct Sidebar {
        var doc = SidebarDocument.fresh()
        let work: Space
        var play: Space
        let mail: SidebarItem
        let docs: SidebarItem
        let specs: SidebarItem
        let live: SidebarItem
        let story: SidebarItem

        init() {
            work = doc.spaces[0]
            mail = .tab("https://mail.example/", title: "Mail", parent: work.pinnedContainerID)
            docs = .folder("Docs", parent: work.pinnedContainerID)
            specs = .folder("Specs", parent: docs.id)
            var l = SidebarItem.folder("PRs", parent: work.pinnedContainerID)
            l.liveFolder = LiveFolderData()
            live = l
            story = .tab("https://news.example/story", title: "Story", parent: work.todayContainerID)
            doc.items += [mail, docs, specs, live, story]
            let id = UUID()
            let boxes = [SidebarItem.container(.favorites(spaceID: id)), .container(.pinned(spaceID: id)), .container(.today(spaceID: id))]
            doc.items += boxes
            play = Space(id: id, title: "Play", emoji: "🎮", theme: work.theme, favoritesContainerID: boxes[0].id,
                         pinnedContainerID: boxes[1].id, todayContainerID: boxes[2].id, createdAt: Date())
            doc.spaces.append(play)
            doc.spaceOrder.append(id)
            set(children: [mail.id, docs.id, live.id], of: work.pinnedContainerID)
            set(children: [specs.id], of: docs.id)
            set(children: [story.id], of: work.todayContainerID)
        }

        mutating func set(children: [UUID], of id: UUID) {
            doc.items[doc.items.firstIndex { $0.id == id }!].children = children
        }

        func children(of id: UUID) -> [UUID] { doc.items.first { $0.id == id }!.children }
    }

    func pin(_ url: String, in space: UUID, folder: UUID? = nil, ago: TimeInterval = 60) -> PhonePins.Request {
        .pin(url: url, title: "Page", spaceID: space, folderID: folder, at: now.addingTimeInterval(-ago))
    }

    // MARK: A Mac carries out the requests

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func aPinLandsAtTheEndOfTheSpacesPinnedTabsAsTheRequestsTab() throws {
        let s = Sidebar()
        let request = pin("https://phone.example/a", in: s.work.id)
        let plan = PhonePins.plan([request], in: s.doc, handled: [], now: now)
        #expect(plan.handled == [request.id])
        guard case .add(let item)? = plan.steps.first, plan.steps.count == 1 else { Issue.record("one tab to add"); return }
        #expect(item.id == request.id, "the tab takes the request's id, so two Macs make the same tab")
        #expect(item.parentID == s.work.pinnedContainerID)
        #expect(item.createdAt == request.createdAt)
        #expect(item.tab?.url == "https://phone.example/a" && item.tab?.savedURL == "https://phone.example/a" && item.tab?.savedTitle == "Page")
        var doc = s.doc
        PhonePins.apply(plan.steps[0], to: &doc)
        #expect(doc.items.first { $0.id == s.work.pinnedContainerID }!.children == [s.mail.id, s.docs.id, s.live.id, request.id],
                "phone pins land at the bottom of the pinned tabs, as in Arc")
        #expect(PhonePins.plan([request], in: s.doc, handled: [], now: now) == plan, "the same requests make the same tab on every Mac")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func aPinGoesIntoItsFolderOrElseTheSpace() {
        let s = Sidebar()
        func parent(_ request: PhonePins.Request) -> UUID? {
            guard case .add(let item)? = PhonePins.plan([request], in: s.doc, handled: [], now: now).steps.first else { return nil }
            return item.parentID
        }
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.docs.id)) == s.docs.id)
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.specs.id)) == s.specs.id, "a folder inside a folder")
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: UUID())) == s.work.pinnedContainerID, "a folder deleted on the Mac")
        #expect(parent(pin("https://a.example/", in: s.play.id, folder: s.docs.id)) == s.play.pinnedContainerID, "another Space's folder")
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.live.id)) == s.work.pinnedContainerID, "a live folder fills itself")
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.story.id)) == s.work.pinnedContainerID, "a tab is no folder")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func aRequestIsHandledOnceAndSomeWithNothingToDo() {
        var s = Sidebar()
        let done = pin("https://a.example/", in: s.work.id)
        #expect(PhonePins.plan([done], in: s.doc, handled: [done.id], now: now) == PhonePins.Plan(), "handled here or listed by a manifest")
        let old = pin("https://a.example/", in: s.work.id, ago: PhonePins.lifetime + 1)
        #expect(PhonePins.plan([old], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [old.id]), "too old: dropped")
        let gone = pin("https://a.example/", in: UUID())
        #expect(PhonePins.plan([gone], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [gone.id]), "its Space was deleted")
        let twice = pin("https://mail.example/", in: s.work.id)
        #expect(PhonePins.plan([twice], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [twice.id]), "pinned there already")
        for address in ["file:///etc/passwd", "javascript:alert(1)", "cra://settings", "data:text/html,hi", "https://"] {
            let odd = pin(address, in: s.work.id)
            #expect(PhonePins.plan([odd], in: s.doc, handled: [], now: now).steps.isEmpty, "only web pages: \(address)")
        }
        // Another Mac carried it out, and its bundle is applied here: the tab is there.
        let other = pin("https://b.example/", in: s.work.id)
        var item = SidebarItem.tab("https://b.example/", parent: s.work.pinnedContainerID)
        item.id = other.id
        s.doc.items.append(item)
        #expect(PhonePins.plan([other], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [other.id]))
        // A blank window's space is this Mac's alone.
        s.doc.spaces[1].standaloneWindowID = UUID()
        let blank = pin("https://c.example/", in: s.play.id)
        #expect(PhonePins.plan([blank], in: s.doc, handled: [], now: now).steps.isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func anUnpinArchivesOnlyAPinnedTab() {
        let s = Sidebar()
        let unpin = PhonePins.Request.unpin(tabID: s.mail.id, at: now)
        #expect(PhonePins.plan([unpin], in: s.doc, handled: [], now: now) == PhonePins.Plan(steps: [.unpin(s.mail.id)], handled: [unpin.id]))
        let today = PhonePins.Request.unpin(tabID: s.story.id, at: now)
        #expect(PhonePins.plan([today], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [today.id]), "a Today tab isn't pinned")
        let folder = PhonePins.Request.unpin(tabID: s.docs.id, at: now)
        #expect(PhonePins.plan([folder], in: s.doc, handled: [], now: now).steps.isEmpty, "never a folder")
        // Pinned, unpinned, pinned again: in the order the phone made them.
        let first = pin("https://a.example/", in: s.work.id, ago: 30)
        let away = PhonePins.Request.unpin(tabID: first.id, at: now.addingTimeInterval(-20))
        let again = pin("https://a.example/", in: s.work.id, ago: 10)
        let plan = PhonePins.plan([again, away, first], in: s.doc, handled: [], now: now)
        #expect(plan.steps.count == 3 && plan.steps[1] == .unpin(first.id))
        if case .add(let item) = plan.steps[2] { #expect(item.id == again.id) } else { Issue.record("pinned again") }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func aMacsHandledListKeepsWhatItAndManifestsHandled() {
        let a = UUID(), b = UUID(), c = UUID()
        let list = PhonePins.handledList([a: now.addingTimeInterval(-PhonePins.remembered - 1), b: now.addingTimeInterval(-day)],
                                         adding: [c, b], listed: [b: now.addingTimeInterval(-2 * day)], now: now)
        #expect(list == [b: now.addingTimeInterval(-2 * day), c: now], "the oldest date stays; past `remembered` it goes")
        #expect(PhonePins.remembered > PhonePins.lifetime, "a request a Mac forgot can't be carried out again")
    }

    // MARK: The phone

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func thePhoneShowsItsPinsWhileTheyWait() {
        let s = Sidebar()
        var pins = PhonePins()
        let a = pins.toggle(url: "https://a.example/", title: "A", spaceID: s.play.id, folderID: nil, existing: nil, now: now)
        let b = pins.toggle(url: "https://b.example/", title: "B", spaceID: s.work.id, folderID: s.docs.id, existing: nil, now: now)
        let mail = pins.toggle(url: "https://mail.example/", title: "Mail", spaceID: s.work.id, folderID: nil, existing: s.mail.id, now: now)
        #expect(a && b && !mail)
        let shown = pins.applied(to: s.doc, handled: [], now: now)
        #expect(shown.items.first { $0.id == s.play.pinnedContainerID }!.children == [pins.requests[0].id])
        #expect(shown.items.first { $0.id == s.docs.id }!.children == [s.specs.id, pins.requests[1].id])
        #expect(!shown.items.contains { $0.id == s.mail.id }, "the unpinned tab is gone at once")
        // A Mac carried out the pin to Play and lists the rest as handled.
        var mac = s.doc
        if case .add(let item)? = PhonePins.plan([pins.requests[0]], in: mac, handled: [], now: now).steps.first {
            PhonePins.apply(.add(item), to: &mac)
        }
        #expect(pins.pending(document: mac, handled: [], now: now).map(\.id) == pins.requests.dropFirst().map(\.id), "a pin done is dropped")
        #expect(pins.pending(document: mac, handled: Set(pins.requests.map(\.id)), now: now).isEmpty, "a manifest lists them")
        #expect(pins.pending(document: nil, handled: [], now: now.addingTimeInterval(PhonePins.lifetime + 1)).isEmpty, "too old")
        // An unpin waits for a Mac even when the phone's copy doesn't hold the tab: a Mac may have pinned it since.
        let unpin = pins.requests[2]
        #expect(pins.pending(document: SidebarDocument.fresh(), handled: [], now: now).contains(unpin))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func unpinningAWaitingPinTakesItBackAndAsksAMacToo() {
        let s = Sidebar()
        var pins = PhonePins()
        pins.toggle(url: "https://a.example/", title: "A", spaceID: s.work.id, folderID: nil, existing: nil, now: now)
        let id = pins.requests[0].id
        pins.toggle(url: "https://a.example/", title: "A", spaceID: s.work.id, folderID: nil, existing: id, now: now)
        #expect(pins.requests.count == 1 && pins.requests[0].action == .unpin && pins.requests[0].tabID == id,
                "no Mac pins it now, and one that did unpins it")
        pins.toggle(url: "https://a.example/", title: "A", spaceID: s.work.id, folderID: nil, existing: id, now: now)
        #expect(pins.requests.count == 1, "asked once")
        #expect(pins.applied(to: s.doc, handled: [], now: now) == s.doc)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func thePinMenuListsSpacesAndFoldersWithWhereThePageIs() throws {
        var s = Sidebar()
        let menu = try #require(MobilePinMenu.menu(for: "https://mail.example/", in: s.doc))
        #expect(menu.spaces.map(\.title) == [s.work.title, "Play"])
        #expect(menu.spaces.map(\.pinnedTab) == [s.mail.id, nil])
        #expect(menu.isPinned)
        #expect(menu.folders.map(\.space.title) == [s.work.title], "Play has no folders")
        #expect(menu.folders[0].folders.map(\.title) == ["Docs", "Docs › Specs"], "the live folder is left out")
        #expect(MobilePinMenu.menu(for: "https://other.example/", in: s.doc)?.isPinned == false)
        #expect(MobilePinMenu.menu(for: "data:text/html,hi", in: s.doc) == nil, "only web pages")
        s.doc.spaces[1].standaloneWindowID = UUID()
        #expect(MobilePinMenu.menu(for: "https://mail.example/", in: s.doc)?.spaces.count == 1, "never a blank window's space")
        // In a folder: checked there, not in the Space.
        var pins = PhonePins()
        pins.toggle(url: "https://d.example/", title: "D", spaceID: s.work.id, folderID: s.specs.id, existing: nil, now: now)
        let shown = try #require(MobilePinMenu.menu(for: "https://d.example/", in: pins.applied(to: s.doc, handled: [], now: now)))
        #expect(shown.spaces[0].pinnedTab == nil && shown.folders[0].folders[1].pinnedTab == pins.requests[0].id)
    }

    // MARK: The file

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func onlyAPhonesOwnNamesAreRead() {
        #expect(PhonePins.fileName(device: "0A1B-2C") == "phone-pins-0A1B-2C.json")
        #expect(PhonePins.isFileName("phone-pins-0A1B-2C.json"))
        for name in ["phone-pins-.json", "phone-pins-../x.json", "phone-pins-a/b.json", "phone-pins-a.json.tmp", "sidebar.json",
                     "phone-pins-\(String(repeating: "a", count: 65)).json", "phone-pins-ä.json"] {
            #expect(!PhonePins.isFileName(name), "\(name)")
        }
        #expect(PhonePins.fileName(placeholder: ".phone-pins-AB.json.icloud") == "phone-pins-AB.json")
        #expect(PhonePins.fileName(placeholder: ".sidebar.json.icloud") == nil)
    }

    /// The file as a phone writes it: a newer phone's request this Cra can't read is left out, never the whole file,
    /// and a manifest from an older Cra, without the handled list, still reads.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/829"))
    func theFileAndTheManifestRead() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let (loaded, recorded) = try ModelFixtureTests.load("phone-pins.json", as: PhonePins.self)
        #expect(loaded == recorded)
        #expect(loaded.requests.map(\.action) == [.pin, .unpin])
        #expect(try ModelFixtureTests.roundTrips(loaded))
        let saved = try ModelFixtureTests.encoder.encode(loaded)
        #expect(String(decoding: saved, as: UTF8.self) == String(decoding: try ModelFixtureTests.data("recorded", "phone-pins.json"), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines))

        let id = UUID()
        let manifest = SyncManifest(device: "Studio", deviceID: "studio", writtenAt: now, files: [:], phonePins: [id: now])
        let read = try decoder.decode(SyncManifest.self, from: ModelFixtureTests.encoder.encode(manifest))
        #expect(read == manifest && read.phonePinsHandled == [id: now])
        let older = #"{"version":1,"device":"Mini","deviceID":"mini","writtenAt":"2026-11-01T10:00:00Z","files":{}}"#
        #expect(try decoder.decode(SyncManifest.self, from: Data(older.utf8)).phonePinsHandled.isEmpty)
    }
}
