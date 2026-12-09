import Foundation

/// Max ▸ Tidy Group Names with the real store and service, a manual clock and a controlled model: a ⌘-click link group
/// gets the model's name once its tabs have titles, keeps being a link group, and never takes a name over the user's.
@main
enum TidyGroupNamesServiceTests {
    private static var checks = 0

    @MainActor
    static func main() async {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-group-names-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        setenv("CRA_DATA_DIR", data.path, 1)
        setenv("CRA_ARC_DIR", data.appendingPathComponent("NoArcProfile").path, 1)
        await namesTheGroupOnceItsTabsHaveTitles()
        await offOrUnavailableNamesNothing()
        await aRenameWhileTheModelThinksWins()
        await aNameMaxGaveStays()
        await noUsableAnswerWaitsForNewTabs()
        await aGroupIsNamedAfterItsSiteWithoutMax()
        await aSplitsPanesCountForTheName()
        await aPanesLateTitleNamesTheGroup()
        print("Tidy group names: \(checks) checks passed")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    /// The model's side: answers what `answer` says and counts the questions; `hold` keeps it thinking until `release`.
    @MainActor
    final class Model {
        var answer: String? = "Toaster Shopping"
        var asked: [[LinkGroupNames.Tab]] = []
        var available = true
        var hold = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func generate(_ tabs: [LinkGroupNames.Tab], _ language: String) async -> String? {
            asked.append(tabs)
            if hold { await withCheckedContinuation { waiting.append($0) } }
            return answer
        }
        func release() { waiting.forEach { $0.resume() }; waiting.removeAll() }
    }

    @MainActor
    final class Fixture {
        let clock = ManualScheduler()
        let store: SidebarStore
        let model = Model()
        let service: TidyGroupNamesService
        init(enabled: Bool = true) {
            store = SidebarStore(clock: clock)
            store.settings.groupCommandClickedLinks = true
            store.settings.tidyGroupNames = enabled
            let model = self.model
            service = TidyGroupNamesService(generate: { await model.generate($0, $1) }, modelAvailable: { model.available })
            store.linkGroupChanged = { [unowned self] in self.service.groupChanged($0, store: self.store) }
        }
        /// A link ⌘-clicked in `source`: its tab goes where the group says, titled once its page loads.
        @discardableResult
        func click(from source: UUID, _ url: String, title: String?) -> SidebarItem? {
            guard let slot = store.linkGroupSlot(for: source) else { return nil }
            let tab = store.createTab(url: url, select: false, parent: slot.parent, index: slot.index, referrer: source)
            if let title { store.updateTab(tab.id, title: title) }
            return tab
        }
        func group(of tab: UUID) -> SidebarItem? { store.item(tab)?.parentID.flatMap { store.item($0) } }
        /// The settle wait passes and the service's task runs to its end.
        func settle() async {
            clock.advance(by: TidyGroupNamesService.settle + 0.1)
            for _ in 0..<50 { await Task.yield() }
        }
    }

    @MainActor
    private static func namesTheGroupOnceItsTabsHaveTitles() async {
        let f = Fixture()
        let page = f.store.createTab(url: "https://www.nytimes.com/wirecutter/toasters", select: false)
        f.store.updateTab(page.id, title: "Best toasters of 2026 | Wirecutter")
        guard let link = f.click(from: page.id, "https://www.breville.com/toaster", title: nil) else {
            return expect(false, "the ⌘-click makes a group")
        }
        await f.settle()
        expect(f.model.asked.isEmpty, "the link's page has no title yet: not asked")
        expect(f.group(of: link.id)?.title == "nytimes.com", "still named after its site (#999)")
        f.store.updateTab(link.id, title: "Breville Die-Cast 4-Slice Toaster")
        await f.settle()
        expect(f.model.asked.count == 1 && f.model.asked.first?.count == 2, "asked once its title came, with both tabs")
        let group = f.group(of: link.id)
        expect(group?.title == "Toaster Shopping", "named by the model")
        expect(group?.isLinkGroup == true, "and still a link group")
        let more = f.click(from: page.id, "https://www.breville.com/kettle", title: "Breville kettle")
        expect(more.flatMap { f.group(of: $0.id)?.id } == group?.id, "a further ⌘-click still joins it")
    }

    // promise: #1339
    /// A ⌘-click in a split's pane groups the whole split with the link (#1339): the split is one row of the group, and
    /// its panes are tabs the name reads, as the group shows them. Read only as direct rows, the group held one titled
    /// tab and was never asked about (Greptile on #1352).
    @MainActor
    private static func aSplitsPanesCountForTheName() async {
        let f = Fixture()
        let a = f.store.createTab(url: "https://www.nytimes.com/wirecutter/toasters", select: false)
        f.store.updateTab(a.id, title: "Best toasters of 2026 | Wirecutter")
        let b = f.store.createTab(url: "https://www.seriouseats.com/toaster-review", select: false)
        f.store.updateTab(b.id, title: "The best toasters, tested")
        guard f.store.createSplit(with: [a.id, b.id]) != nil else { return expect(false, "set up: a split") }
        guard let link = f.click(from: a.id, "https://www.breville.com/toaster", title: "Breville Die-Cast 4-Slice Toaster"),
              let group = f.group(of: link.id) else {
            return expect(false, "the ⌘-click in a pane makes a group")
        }
        expect(f.store.children(of: group.id).contains { $0.isSplit }, "the split is in the group, whole")
        await f.settle()
        expect(f.model.asked.count == 1 && f.model.asked.first?.count == 3, "asked once, with both panes and the link")
        expect(f.store.item(group.id)?.title == "Toaster Shopping", "named by the model")
    }

    // promise: #1339
    /// A pane's title that comes in after the link's (a slow page) tells the ⌘-click group its split is in (#1339), as
    /// the link's does. With only the link's title in, the group is not asked; the pane's title makes two. Told only
    /// through the pane's parent, the split, the group was never looked at again and kept its site's name.
    @MainActor
    private static func aPanesLateTitleNamesTheGroup() async {
        let f = Fixture()
        let a = f.store.createTab(url: "https://www.nytimes.com/wirecutter/toasters", select: false)
        let b = f.store.createTab(url: "https://www.seriouseats.com/toaster-review", select: false)
        guard f.store.createSplit(with: [a.id, b.id]) != nil else { return expect(false, "set up: a split") }
        guard let link = f.click(from: a.id, "https://www.breville.com/toaster", title: "Breville Die-Cast 4-Slice Toaster"),
              let group = f.group(of: link.id) else {
            return expect(false, "the ⌘-click in a pane makes a group")
        }
        await f.settle()
        expect(f.model.asked.isEmpty, "only the link's page has its title: not asked")
        f.store.updateTab(b.id, title: "The best toasters, tested")
        await f.settle()
        expect(f.model.asked.count == 1 && f.model.asked.first?.count == 3, "asked once the pane's title came, with both panes and the link")
        expect(f.store.item(group.id)?.title == "Toaster Shopping", "named by the model")
    }

    @MainActor
    private static func offOrUnavailableNamesNothing() async {
        let off = Fixture(enabled: false)
        let a = off.store.createTab(url: "https://a.example/x", select: false)
        off.store.updateTab(a.id, title: "Alpha article")
        let l = off.click(from: a.id, "https://b.example/y", title: "Beta article")
        await off.settle()
        expect(off.model.asked.isEmpty && l.flatMap { off.group(of: $0.id)?.title } == "Group 1", "switch off: Group 1 stays")

        let unavailable = Fixture()
        unavailable.model.available = false
        let b = unavailable.store.createTab(url: "https://a.example/x", select: false)
        unavailable.store.updateTab(b.id, title: "Alpha article")
        let m = unavailable.click(from: b.id, "https://b.example/y", title: "Beta article")
        await unavailable.settle()
        expect(unavailable.model.asked.isEmpty && m.flatMap { unavailable.group(of: $0.id)?.title } == "Group 1",
               "Apple Intelligence off: Group 1 stays")
    }

    @MainActor
    private static func aRenameWhileTheModelThinksWins() async {
        let f = Fixture()
        f.model.hold = true
        let a = f.store.createTab(url: "https://a.example/x", select: false)
        f.store.updateTab(a.id, title: "Alpha article")
        guard let l = f.click(from: a.id, "https://b.example/y", title: "Beta article"), let group = f.group(of: l.id) else {
            return expect(false, "grouped")
        }
        await f.settle()
        expect(f.model.asked.count == 1, "asked")
        f.store.rename(group.id, to: "Mine")
        f.model.release()
        for _ in 0..<50 { await Task.yield() }
        expect(f.store.item(group.id)?.title == "Mine", "the name the user typed stays")
        expect(f.store.item(group.id)?.isLinkGroup == false, "a plain folder, as any renamed link group")
    }

    @MainActor
    private static func aNameMaxGaveStays() async {
        let f = Fixture()
        let a = f.store.createTab(url: "https://a.example/x", select: false)
        f.store.updateTab(a.id, title: "Alpha article")
        guard let l = f.click(from: a.id, "https://b.example/y", title: "Beta article") else { return expect(false, "grouped") }
        await f.settle()
        expect(f.group(of: l.id)?.title == "Toaster Shopping", "named once")
        f.model.answer = "Something Else"
        f.click(from: a.id, "https://c.example/z", title: "Gamma article")
        await f.settle()
        expect(f.model.asked.count == 1 && f.group(of: l.id)?.title == "Toaster Shopping", "a tab joining doesn't rename it")
        f.store.rename(f.group(of: l.id)!.id, to: "Ours")
        f.click(from: a.id, "https://d.example/w", title: "Delta article")
        await f.settle()
        expect(f.model.asked.count == 1, "a folder the user renamed is never asked about")
    }

    @MainActor
    private static func noUsableAnswerWaitsForNewTabs() async {
        let f = Fixture()
        f.model.answer = "  ...  "
        let a = f.store.createTab(url: "https://a.example/x", select: false)
        f.store.updateTab(a.id, title: "Alpha article")
        guard let l = f.click(from: a.id, "https://b.example/y", title: "Beta article") else { return expect(false, "grouped") }
        await f.settle()
        expect(f.model.asked.count == 1 && f.group(of: l.id)?.title == "Group 1", "nothing usable: Group 1 stays")
        f.store.updateTab(l.id, title: "Beta article, part 2")
        await f.settle()
        expect(f.model.asked.count == 1, "the same tabs aren't asked about again")
        f.model.answer = "Alphabet"
        f.click(from: a.id, "https://c.example/z", title: "Gamma article")
        await f.settle()
        expect(f.model.asked.count == 2 && f.group(of: l.id)?.title == "Alphabet", "a new tab: asked again, and named")
    }

    // promise: #999
    /// brady-sewall on #999, Victor 4 Dec 2026: without Max, or before it answers, a ⌘-click group is named after the site its
    /// links came from, not "Group N": a Today tab's group after that tab's site, a pinned tab's or a favorite's after
    /// the pinned tab's or favorite's. Max then replaces the site's name as it replaces "Group N", and a page that isn't
    /// a site (an IP address here) keeps "Group N".
    @MainActor
    private static func aGroupIsNamedAfterItsSiteWithoutMax() async {
        let off = Fixture(enabled: false)
        let video = off.store.createTab(url: "https://www.youtube.com/watch?v=a", select: false)
        guard let v1 = off.click(from: video.id, "https://www.youtube.com/watch?v=b", title: "Second video") else {
            return expect(false, "grouped")
        }
        await off.settle()
        expect(off.group(of: v1.id)?.title == "YouTube" && off.model.asked.isEmpty, "Max off: the group is YouTube")

        let pinned = off.store.createTab(url: "https://www.amazon.com/s?k=PIAA+94045", pinned: true, select: false)
        expect(off.click(from: pinned.id, "https://www.amazon.com/dp/1", title: "Wiper 1") == nil, "a pinned tab's first link opens loose")
        let p1 = off.store.createTab(url: "https://www.amazon.com/dp/1", select: false, referrer: pinned.id)
        off.store.linkOpenedUngrouped(p1.id, from: pinned.id)
        let p2 = off.click(from: pinned.id, "https://www.amazon.com/dp/2", title: "Wiper 2")
        expect(p2.flatMap { off.group(of: $0.id)?.title } == "Amazon" && off.group(of: p1.id)?.id == p2.flatMap { off.group(of: $0.id)?.id },
               "its second gathers both in Amazon")

        let ip = off.store.createTab(url: "http://192.168.1.10/admin", select: false)
        let i1 = off.click(from: ip.id, "http://192.168.1.10/logs", title: "Logs")
        expect(i1.flatMap { off.group(of: $0.id)?.title }.map(LinkGroupNames.isDefaultName) == true, "no site: Group N")

        let on = Fixture()
        let page = on.store.createTab(url: "https://www.youtube.com/watch?v=a", select: false)
        on.store.updateTab(page.id, title: "First video")
        guard let l = on.click(from: page.id, "https://www.youtube.com/watch?v=b", title: "Second video") else {
            return expect(false, "grouped with Max on")
        }
        expect(on.group(of: l.id)?.title == "YouTube", "YouTube until Max answers")
        await on.settle()
        expect(on.model.asked.count == 1 && on.group(of: l.id)?.title == "Toaster Shopping", "then Max's name replaces it")
    }
}
