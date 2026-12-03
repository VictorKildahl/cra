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
        expect(f.group(of: link.id)?.title == "Group 1", "still Group 1")
        f.store.updateTab(link.id, title: "Breville Die-Cast 4-Slice Toaster")
        await f.settle()
        expect(f.model.asked.count == 1 && f.model.asked.first?.count == 2, "asked once its title came, with both tabs")
        let group = f.group(of: link.id)
        expect(group?.title == "Toaster Shopping", "named by the model")
        expect(group?.isLinkGroup == true, "and still a link group")
        let more = f.click(from: page.id, "https://www.breville.com/kettle", title: "Breville kettle")
        expect(more.flatMap { f.group(of: $0.id)?.id } == group?.id, "a further ⌘-click still joins it")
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
}
