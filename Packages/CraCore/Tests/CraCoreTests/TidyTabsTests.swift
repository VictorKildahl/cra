import CraCore
import Foundation
import Testing

/// Arc's Tidy Tabs with the Mac's own model: what the sidebar makes of the model's answer.
struct TidyTabsTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2180"))
    func manualHeaderSettingIsOptInAndSurvivesSavingAndSync() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!AppSettings().manualTabHeaders && !older.manualTabHeaders)
        var enabled = older
        enabled.manualTabHeaders = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(enabled))
        #expect(saved.manualTabHeaders)
        #expect(older.applyingSynced(saved).manualTabHeaders)
        #expect(UsageStats.reportedSettings.contains("manualTabHeaders"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2180"))
    func manualHeaderRequiresLooseTodayTabsAndKeepsSidebarOrder() {
        let sid = UUID()
        var today = SidebarItem.container(.today(spaceID: sid))
        let a = SidebarItem.tab("https://a.example", parent: today.id)
        let b = SidebarItem.tab("https://b.example", parent: today.id)
        let folder = SidebarItem.tabGroup("Existing", parent: today.id)
        let nested = SidebarItem.tab("https://nested.example", parent: folder.id)
        let pinned = SidebarItem.container(.pinned(spaceID: sid))
        let p = SidebarItem.tab("https://p.example", parent: pinned.id)
        today.children = [a.id, folder.id, b.id]
        let all = Dictionary(uniqueKeysWithValues: [today, a, b, folder, nested, pinned, p].map { ($0.id, $0) })
        let item: (UUID) -> SidebarItem? = { all[$0] }

        #expect(TidyTabs.headerTabs([b.id, a.id, b.id], today: today, item: item) == [a.id, b.id])
        #expect(TidyTabs.headerTabs([a.id], today: today, item: item) == [a.id])
        for picks in [[], [UUID()], [a.id, p.id], [a.id, nested.id], [folder.id]] {
            #expect(TidyTabs.headerTabs(picks, today: today, item: item) == nil)
        }
        #expect(TidyTabs.headerTabs([p.id], today: pinned, item: item) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2526"))
    func aSingleLooseTodayTabCanStartAHeader() {
        let sid = UUID()
        var today = SidebarItem.container(.today(spaceID: sid))
        let tab = SidebarItem.tab("https://one.example", parent: today.id)
        let group = SidebarItem.tabGroup("Existing", parent: today.id)
        let nested = SidebarItem.tab("https://nested.example", parent: group.id)
        let pinned = SidebarItem.container(.pinned(spaceID: sid))
        let pin = SidebarItem.tab("https://pinned.example", parent: pinned.id)
        today.children = [tab.id, group.id]
        let all = Dictionary(uniqueKeysWithValues: [today, tab, group, nested, pinned, pin].map { ($0.id, $0) })

        #expect(TidyTabs.headerTabs([tab.id], today: today, item: { all[$0] }) == [tab.id])
        for id in [nested.id, pin.id, group.id, UUID()] {
            #expect(TidyTabs.headerTabs([id], today: today, item: { all[$0] }) == nil)
        }
    }

    @Test func offeredFromSixTodayTabsUntilTidied() {
        let six = ["a", "b", "c", "d", "e", "f"]
        #expect(TidyTabs.offers(todayTabs: 6, looseTabs: six, tidied: nil))
        #expect(!TidyTabs.offers(todayTabs: 5, looseTabs: Array(six.prefix(5)), tidied: nil))
        // Grouped tabs count (Arc: two loose and six grouped offered Tidy); nothing loose, nothing to do.
        #expect(TidyTabs.offers(todayTabs: 8, looseTabs: ["a", "b"], tidied: nil))
        #expect(!TidyTabs.offers(todayTabs: 8, looseTabs: [String](), tidied: nil))
        // After a run (even one that grouped nothing) the tabs it saw don't bring it back…
        #expect(!TidyTabs.offers(todayTabs: 6, looseTabs: six.reversed(), tidied: Set(six)))
        #expect(!TidyTabs.offers(todayTabs: 6, looseTabs: ["a"], tidied: Set(six)))
        // …a new tab does.
        #expect(TidyTabs.offers(todayTabs: 7, looseTabs: ["a", "g"], tidied: Set(six)))
    }

    @Test func requestOrderPrioritizesUnseenIdsWithoutReorderingEitherPart() {
        let loose = ["old1", "new1", "old2", "new2"]
        #expect(TidyTabs.requestOrder(looseTabs: loose, tidied: nil) == loose)
        #expect(TidyTabs.requestOrder(looseTabs: loose, tidied: []) == loose)
        #expect(TidyTabs.requestOrder(looseTabs: loose, tidied: Set(loose)) == loose)
        #expect(TidyTabs.requestOrder(looseTabs: loose, tidied: ["old1", "old2", "gone"]) == ["new1", "new2", "old1", "old2"])
    }

    @Test func promptListsCapturedIdsTitlesAndExistingNames() throws {
        let tabs = [TidyTabs.Tab(id: UUID(), title: "Mars - Wikipedia", host: "en.wikipedia.org"),
                    .init(id: UUID(), title: "", host: "example.com"),
                    .init(id: UUID(), title: "Line one\nline two", host: "")]
        let bread = TidyTabs.ExistingGroup(id: UUID(), name: "Bread")
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [bread]))
        #expect(request.tabIDs == tabs.map(\.id))
        #expect(request.prompt == """
        Here are my tabs, in the format 'id: title':
        0: Mars - Wikipedia
        1: example.com
        2: Line one line two
        """)
        #expect(!request.prompt.contains("en.wikipedia.org"))
        #expect(request.plan([.init(name: "bread", tabs: [1])]).joins == [bread.id: [1]])
    }

    @Test func combinedPromptContextIsBounded() throws {
        let tabs = (0..<60).map { _ in TidyTabs.Tab(id: UUID(), title: String(repeating: "予定", count: 80),
                                                    host: String(repeating: "host", count: 500)) }
        let groups = (0..<100).map { _ in TidyTabs.ExistingGroup(id: UUID(), name: String(repeating: "group", count: 500)) }
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: groups))
        #expect(request.promptBytes <= 2304)
        #expect(request.tabIDs == Array(tabs.prefix(request.tabs.count).map(\.id)))
        #expect(request.tabs.allSatisfy { $0.title.utf8.count <= 160 && $0.host.utf8.count <= 160 })
        #expect(!request.prompt.contains("group"))
    }

    @Test func fittingBoundsCJKEmojiControlsAndCombiningRuns() throws {
        for title in [String(repeating: "予定", count: 1000), String(repeating: "🧹", count: 1000),
                      "e" + String(repeating: "\u{301}", count: 10000), "Quote\"\n99: fake\t\0row"] {
            let tabs = (0..<100).map { _ in TidyTabs.Tab(id: UUID(), title: title, host: "host") }
            let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [], maximumBytes: TidyTabs.maximumPromptBytes))
            #expect(request.tabs.count <= TidyTabs.maximumTabs)
            #expect(request.promptBytes <= TidyTabs.maximumPromptBytes)
            #expect(request.tabs.allSatisfy { $0.title.count <= 80 && $0.title.utf8.count <= 160 })
            #expect(request.prompt.split(separator: "\n").count == request.tabs.count + 1)
            #expect(!request.prompt.contains("\n99: fake"))
        }
    }

    @Test func fittingPreservesMeaningfulUnicodeJoiners() throws {
        for title in ["Family 👨‍👩‍👧‍👦", "می\u{200C}روم"] {
            let tab = TidyTabs.Tab(id: UUID(), title: title, host: "")
            let request = try #require(TidyTabs.request(tabs: [tab], existingGroups: []))
            #expect(request.tabs[0].title == title)
            #expect(request.prompt.contains("0: \(title)"))
        }
    }

    @Test func answerNamesJoinTheFirstMatchingGroupOnly() throws {
        let tabs = [TidyTabs.Tab(id: UUID(), title: "A", host: "")]
        let long = TidyTabs.ExistingGroup(id: UUID(), name: String(repeating: "n", count: 40))
        let safe = TidyTabs.ExistingGroup(id: UUID(), name: String(repeating: "n", count: 31))
        let first = TidyTabs.ExistingGroup(id: UUID(), name: "Bréad")
        let duplicate = TidyTabs.ExistingGroup(id: UUID(), name: "BREAD")
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [long, safe, first, duplicate]))
        #expect(request.plan([.init(name: safe.name, tabs: [0])]).joins == [safe.id: [0]])
        #expect(request.plan([.init(name: "bread", tabs: [0])]).joins == [first.id: [0]])
        // An answer's name is capped at 32, so it can't land in a longer group by its clipped prefix.
        #expect(request.plan([.init(name: long.name, tabs: [0])]).joins.isEmpty)
    }

    @Test func reducedRequestsKeepPriorityAndMappingUntilNoSmallerInputFits() throws {
        let tabs = (0..<12).map { TidyTabs.Tab(id: UUID(), title: "Tab \($0)", host: "h") }
        let groups = (0..<4).map { TidyTabs.ExistingGroup(id: UUID(), name: "Group \($0)") }
        var request = try #require(TidyTabs.request(tabs: tabs, existingGroups: groups))
        while let reduced = request.reduced() {
            #expect(reduced.tabIDs == Array(request.tabIDs.prefix(max(1, request.tabs.count / 2))))
            #expect(reduced.existingGroups == groups)
            #expect(reduced.promptBytes < request.promptBytes)
            #expect(reduced.prompt.split(separator: "\n")[1].hasPrefix("0: "))
            request = reduced
        }
        #expect(request.tabs.count == 1)
        #expect(TidyTabs.request(tabs: [], existingGroups: groups) == nil)
        #expect(TidyTabs.request(tabs: tabs, existingGroups: groups, maximumBytes: 1) == nil)
    }

    /// Arc's example tabs, answered the way Arc asks for its answer: one assignment per tab. The
    /// on-device model files tabs far more accurately this way than by listing each group's ids
    /// (docs/arc-reverse-engineering.md, "Tidy Tabs").
    @Test func arcExampleIsAnsweredOneTabAtATime() {
        #expect(TidyTabs.instructions.contains("0: nitehawk cinema - Google Search\n"))
        #expect(TidyTabs.instructions.contains("1: Amazon: Amazing Deals on Home Goods, Gifts and More\n"))
        #expect(TidyTabs.instructions.contains(
            #"{"assignments":[{"tab":0,"group":"Movies"},{"tab":1,"group":"Toaster Shopping"},"#
            + #"{"tab":2,"group":"Toaster Shopping"},{"tab":3,"group":"Toaster Shopping"},"#
            + #"{"tab":4,"group":"Calendar"},{"tab":5,"group":"Movies"}]}"#))
        #expect(!TidyTabs.instructions.contains("two to six"))
    }

    /// One assignment per tab becomes one group per name: Arc's Calendar stays on its own.
    @Test func assignmentsBecomeGroupsByName() {
        let plan = TidyTabs.plan(TidyTabs.proposals([(0, "Movies"), (1, "Toaster Shopping"), (2, "toaster shopping"),
                                                     (3, "Toaster Shopping"), (4, "Calendar"), (5, "Movies")]),
                                 tabCount: 6, existingGroups: [])
        #expect(plan.newGroups == [.init(name: "Movies", tabs: [0, 5]),
                                   .init(name: "Toaster Shopping", tabs: [1, 2, 3]),
                                   .init(name: "Calendar", tabs: [4])])
    }

    /// Unless asked (macOS 26), Today's groups stay out of the prompt: listed, macOS 26's model filed almost
    /// every tab into them (16 Nov 2026, 35 of 41 tabs into a listed group they had nothing to do with). A
    /// name the model comes up with on its own still joins the group that has it.
    @Test func existingGroupsJoinByNameWithoutBeingListed() throws {
        let tabs = (0..<8).map { TidyTabs.Tab(id: UUID(), title: "Lisbon tab \($0)", host: "") }
        let lisbon = TidyTabs.ExistingGroup(id: UUID(), name: "Lisbon Trip")
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [lisbon]))
        #expect(!request.prompt.contains("Lisbon Trip"))
        #expect(request.plan([.init(name: "lisbon trip", tabs: [0, 1])]).joins == [lisbon.id: [0, 1]])
        #expect(try #require(request.reduced()).plan([.init(name: "Lisbon Trip", tabs: [0])]).joins == [lisbon.id: [0]])
    }

    /// #2167: unlisted, a later tidy names its tabs afresh, so they land in new groups beside the ones Today
    /// has (4 of 22 tabs of a second tidy joined one). Listed before the tabs, quoted, 46 of 46 joined, and
    /// an unrelated "Lisbon Trip" and "Gardening" got 0 of 174 tabs (20 Dec 2026, macOS 27.3). macOS 26's
    /// model filed 35 of 41 tabs into listed groups (#443), so a request lists them only when asked.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2167"))
    func existingGroupsAreListedBeforeTheTabsWhenAsked() throws {
        let tabs = [TidyTabs.Tab(id: UUID(), title: "Alfama hotels", host: "booking.com"),
                    .init(id: UUID(), title: "Tomato seedlings", host: "")]
        let lisbon = TidyTabs.ExistingGroup(id: UUID(), name: "Lisbon Trip")
        let quoted = TidyTabs.ExistingGroup(id: UUID(), name: "Say \"hi\", Bob")
        let duplicate = TidyTabs.ExistingGroup(id: UUID(), name: "LISBON TRIP")
        let long = TidyTabs.ExistingGroup(id: UUID(), name: String(repeating: "n", count: 33))
        let combining = TidyTabs.ExistingGroup(id: UUID(), name: "e" + String(repeating: "\u{301}", count: 200))
        let empty = TidyTabs.ExistingGroup(id: UUID(), name: "  ")
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [lisbon, quoted, duplicate, long, combining, empty],
                                                    listingExistingGroups: true))
        #expect(request.prompt == """
        Groups I already have: "Lisbon Trip", "Say \\"hi\\", Bob". Give a tab one of these names when it fits.

        Here are my tabs, in the format 'id: title':
        0: Alfama hotels
        1: Tomato seedlings
        """)
        // A reduced request still lists them, and an answer naming one still joins it.
        let reduced = try #require(request.reduced())
        #expect(reduced.tabs.count == 1)
        #expect(reduced.prompt.hasPrefix("Groups I already have: \"Lisbon Trip\""))
        #expect(reduced.plan([.init(name: "Lisbon Trip", tabs: [0])]).joins == [lisbon.id: [0]])
        // Unasked, or with no group to name, the prompt is the tabs alone.
        #expect(try #require(TidyTabs.request(tabs: tabs, existingGroups: [lisbon])).prompt.hasPrefix("Here are my tabs"))
        #expect(try #require(TidyTabs.request(tabs: tabs, existingGroups: [empty], listingExistingGroups: true))
            .prompt.hasPrefix("Here are my tabs"))
    }

    @Test func listedGroupsAreCappedAndCountInThePromptBudget() throws {
        let groups = (0..<40).map { TidyTabs.ExistingGroup(id: UUID(), name: "Group \($0)") }
        let tabs = (0..<60).map { TidyTabs.Tab(id: UUID(), title: "Tab \($0) " + String(repeating: "x", count: 60), host: "") }
        let listed = try #require(TidyTabs.request(tabs: tabs, existingGroups: groups, listingExistingGroups: true))
        let unlisted = try #require(TidyTabs.request(tabs: tabs, existingGroups: groups))
        #expect(listed.prompt.contains("\"Group 11\""))
        #expect(!listed.prompt.contains("\"Group 12\""))
        #expect(listed.promptBytes <= TidyTabs.fallbackPromptBytes)
        #expect(listed.tabs.count < unlisted.tabs.count)
        // Every group can still be joined by name, listed or not.
        #expect(listed.plan([.init(name: "Group 39", tabs: [0])]).joins == [groups[39].id: [0]])
    }

    /// #1929: the model names a tab's group shorter or longer than the group Today has: "Rust" for a Rust
    /// page beside a "Rust Programming" group made by an earlier tidy. Every word of one name in the other
    /// joins the group; with two groups that fit, neither is a better answer, so the tab gets a new group.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1929"))
    func aNameInsideAnExistingGroupsNameJoinsIt() throws {
        let tabs = (0..<4).map { TidyTabs.Tab(id: UUID(), title: "Tab \($0)", host: "") }
        let rust = TidyTabs.ExistingGroup(id: UUID(), name: "Rust Programming")
        let trip = TidyTabs.ExistingGroup(id: UUID(), name: "Trip")
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [rust, trip]))
        let plan = request.plan([.init(name: "Rust", tabs: [0]), .init(name: "Arc", tabs: [1, 2]),
                                 .init(name: "Lisbon Trip!", tabs: [3])])
        #expect(plan.joins == [rust.id: [0], trip.id: [3]])
        #expect(plan.newGroups == [.init(name: "Arc", tabs: [1, 2])])
        // A word inside a word is not one: "Rusty" and "Art" stay apart.
        #expect(request.plan([.init(name: "Rusty", tabs: [0])]).joins.isEmpty)
        #expect(request.plan([.init(name: "Programming Rust", tabs: [0])]).joins == [rust.id: [0]])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1929"))
    func aNameThatFitsTwoGroupsMakesItsOwn() throws {
        let tabs = [TidyTabs.Tab(id: UUID(), title: "A", host: "")]
        let games = TidyTabs.ExistingGroup(id: UUID(), name: "Rust Games")
        let code = TidyTabs.ExistingGroup(id: UUID(), name: "Rust Programming")
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [games, code]))
        let plan = request.plan([.init(name: "Rust", tabs: [0])])
        #expect(plan.joins.isEmpty)
        #expect(plan.newGroups == [.init(name: "Rust", tabs: [0])])
        // An exact name still wins over a looser fit.
        let exact = TidyTabs.ExistingGroup(id: UUID(), name: "rust")
        let withExact = try #require(TidyTabs.request(tabs: tabs, existingGroups: [games, code, exact]))
        #expect(withExact.plan([.init(name: "Rust", tabs: [0])]).joins == [exact.id: [0]])
    }

    @Test func fallbackReserveAccountsForManyPotentialSingletons() throws {
        let tabs = (0..<60).map { TidyTabs.Tab(id: UUID(), title: "Tab \($0)", host: "") }
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [], maximumBytes: TidyTabs.maximumPromptBytes))
        #expect(request.tabs.count == 60 && request.responseTokens == 1920)
        let fallback = try #require(request.fittingEstimatedContext(4096))
        #expect(fallback.estimatedTokens <= 4096)
        #expect(fallback.tabIDs == Array(request.tabIDs.prefix(fallback.tabs.count)))
        #expect(fallback.responseTokens >= TidyTabs.minimumResponseTokens)
        #expect(request.fittingEstimatedContext(1) == nil)
    }

    /// GitHub #594: Tidy on 24 mixed reading-list tabs made 22 groups, 21 of them one tab ("Coding",
    /// "Course", "Model", "Telepathy"…). When the model names the tabs rather than grouping them, the
    /// one-tab groups are left out and those tabs stay loose; the real group stays, and a name Today
    /// already has still takes its tab.
    @Test(.bug("https://github.com/crabrowser/cra/issues/594"))
    func aModelThatNamesEveryTabLeavesThemLoose() {
        let ai = TidyTabs.ExistingGroup(id: UUID(), name: "Reading")
        var assignments: [(tab: Int, group: String)] = [(0, "AI"), (1, "AI"), (2, "AI"), (3, "Coding"), (4, "Course"),
                                                        (5, "Model"), (6, "Telepathy"), (7, "Music"), (8, "reading")]
        let plan = TidyTabs.plan(TidyTabs.proposals(assignments), tabCount: 9, existingGroups: [ai])
        #expect(plan.newGroups == [.init(name: "AI", tabs: [0, 1, 2])])
        #expect(plan.joins == [ai.id: [8]])
        // The reporter's numbers: 22 names for 24 tabs, 21 of them alone.
        assignments = (0..<24).map { ($0, $0 < 3 ? "AI" : "Topic \($0)") }
        let reported = TidyTabs.plan(TidyTabs.proposals(assignments), tabCount: 24, existingGroups: [])
        #expect(TidyTabs.distinctNames(TidyTabs.proposals(assignments)) == 22)
        #expect(reported.newGroups == [.init(name: "AI", tabs: [0, 1, 2])])
    }

    /// Two one-tab groups beside a real one, or a lone tab Tidy files on its own, are still groups (Arc's
    /// Calendar): only three or more singles that outnumber the real groups are the model naming tabs.
    @Test func aFewSinglesStayGroups() {
        #expect(!TidyTabs.namesEachTab([.init(name: "Calendar", tabs: [4])]))
        #expect(!TidyTabs.namesEachTab([.init(name: "A", tabs: [0]), .init(name: "B", tabs: [1]), .init(name: "C", tabs: [2, 3])]))
        #expect(!TidyTabs.namesEachTab([.init(name: "A", tabs: [0]), .init(name: "B", tabs: [1]), .init(name: "C", tabs: [2]),
                                        .init(name: "D", tabs: [3, 4]), .init(name: "E", tabs: [5, 6]), .init(name: "F", tabs: [7, 8])]))
        #expect(TidyTabs.namesEachTab([.init(name: "A", tabs: [0]), .init(name: "B", tabs: [1]), .init(name: "C", tabs: [2]),
                                       .init(name: "D", tabs: [3, 4])]))
    }

    @Test func decodedAssignmentsRetainTheCalendarSingleton() {
        let plan = TidyTabs.plan([.init(name: "Movies", tabs: [0, 5]),
                                  .init(name: "Toaster Shopping", tabs: [1, 2, 3]),
                                  .init(name: "Calendar", tabs: [4])], tabCount: 6, existingGroups: [])
        #expect(plan.newGroups == [.init(name: "Movies", tabs: [0, 5]),
                                   .init(name: "Toaster Shopping", tabs: [1, 2, 3]),
                                   .init(name: "Calendar", tabs: [4])])
    }

    @Test func planDropsBadIdsDuplicatesAndEmptyNames() {
        let plan = TidyTabs.plan([.init(name: "Planets", tabs: [6, 0, 3, 99, -1]),
                                  .init(name: "Bread", tabs: [1, 4, 7, 0]),
                                  .init(name: "Email", tabs: [8]),
                                  .init(name: "  ", tabs: [2, 5])],
                                 tabCount: 9, existingGroups: [])
        #expect(plan.newGroups == [.init(name: "Planets", tabs: [0, 3, 6]), .init(name: "Bread", tabs: [1, 4, 7]), .init(name: "Email", tabs: [8])])
        #expect(plan.joins.isEmpty)
    }

    @Test func planMergesSameNamesAndJoinsExistingGroups() {
        let planets = TidyTabs.ExistingGroup(id: UUID(), name: "Planets")
        let bread = TidyTabs.ExistingGroup(id: UUID(), name: "Bread")
        let plan = TidyTabs.plan([.init(name: "Python", tabs: [4]),
                                  .init(name: "bread.", tabs: [0]),
                                  .init(name: "python", tabs: [2]),
                                  .init(name: "Travel", tabs: [3, 1])],
                                 tabCount: 5, existingGroups: [planets, bread])
        #expect(plan.joins == [bread.id: [0]])
        // New groups follow their first tab's place.
        #expect(plan.newGroups == [.init(name: "Travel", tabs: [1, 3]), .init(name: "Python", tabs: [2, 4])])
    }

    @Test func duplicateExistingNamesKeepTheFirstOriginalIdentity() {
        let first = TidyTabs.ExistingGroup(id: UUID(), name: "Bréad")
        let duplicate = TidyTabs.ExistingGroup(id: UUID(), name: "BREAD")
        let plan = TidyTabs.plan([.init(name: "bread", tabs: [0])], tabCount: 1, existingGroups: [first, duplicate])
        #expect(plan.joins == [first.id: [0]])
        #expect(plan.newGroups.isEmpty)
    }

    @Test func planCapsNames() {
        let plan = TidyTabs.plan([.init(name: String(repeating: "n", count: 50), tabs: [0, 1])], tabCount: 2, existingGroups: [])
        #expect(plan.newGroups.first?.name.count == 32)
        #expect(TidyTabs.plan([], tabCount: 3, existingGroups: []).isEmpty)
    }

    @Test func orderKeepsLooseTabsAboveTheGroups() {
        let today = ["t1", "G", "t2", "t3", "t4"]
        let order = TidyTabs.order(today: today, isGroup: { $0.hasPrefix("G") || $0.hasPrefix("N") },
                                   grouped: ["t2", "t4"], newGroups: ["N1", "N2"])
        #expect(order == ["t1", "t3", "G", "N1", "N2"])
    }
}

/// A tab group is a folder with a mark, so a Cra from before groups still reads the file.
struct TabGroupItemTests {
    @Test func groupRoundTripsAndPlainFoldersWriteNoMark() throws {
        let group = SidebarItem.tabGroup("Planets", parent: nil)
        #expect(group.isFolder && group.isTabGroup && group.title == "Planets")
        let data = try JSONEncoder().encode(group)
        #expect(try JSONDecoder().decode(SidebarItem.self, from: data) == group)
        let folder = try JSONEncoder().encode(SidebarItem.folder("F", parent: nil))
        #expect(!String(decoding: folder, as: UTF8.self).contains("tabGroup"))
        #expect(try !JSONDecoder().decode(SidebarItem.self, from: folder).isTabGroup)
    }
}

struct TidyOffersLazilyTests {
    /// GitHub #618: the sidebar asked whether to offer Tidy on every rebuild and read every Today tab to
    /// answer. The lazy form reads only as far as it needs and gives the old answer, checked on random Todays.
    @Test(.bug("https://github.com/crabrowser/cra/issues/618"))
    func theLazyAnswerIsTheOldOne() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<2_000 {
            let today = Int.random(in: 0...12, using: &rng)
            let loose = (0..<Int.random(in: 0...today, using: &rng)).map { $0 }
            let tidied: Set<Int>? = Bool.random(using: &rng) ? nil : Set(loose.filter { _ in Bool.random(using: &rng) })
            let old = TidyTabs.offers(todayTabs: today, looseTabs: loose, tidied: tidied)
            #expect(TidyTabs.offers(todayTabs: 0..<today, looseTabs: loose, tidied: tidied) == old)
        }
        // It stops counting at the minimum.
        var read = 0
        let counted = (0..<5_000).lazy.map { i -> Int in read += 1; return i }
        #expect(TidyTabs.offers(todayTabs: counted, looseTabs: [1], tidied: nil) && read == TidyTabs.minimumTabs)
    }
}

/// Tidy Tabs' new groups are named from their own tabs once the groups are settled (#2167).
struct TidyGroupNamingTests {
    private func tabs(_ titles: String...) -> [TidyTabs.Tab] {
        titles.map { TidyTabs.Tab(id: UUID(), title: $0, host: "en.wikipedia.org") }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2167"))
    func aGroupIsNamedFromItsOwnTabs() {
        let all = tabs("Matrix diagonalization", "Used bike Aarhus", "Eigenvalues and eigenvectors")
        let asked = TidyTabs.namingTabs(for: .init(name: "Mathematics", tabs: [0, 2]), in: all)
        #expect(asked?.map(\.title) == ["Matrix diagonalization", "Eigenvalues and eigenvectors"])
        #expect(asked.map(LinkGroupNames.prompt)?.contains("0: Matrix diagonalization (en.wikipedia.org)") == true)
        // One tab, or one tab with a title, keeps the name it has.
        #expect(TidyTabs.namingTabs(for: .init(name: "Bikes", tabs: [1]), in: all) == nil)
        let untitled = [all[0], TidyTabs.Tab(id: UUID(), title: "en.wikipedia.org", host: "en.wikipedia.org")]
        #expect(TidyTabs.namingTabs(for: .init(name: "Mathematics", tabs: [0, 1]), in: untitled) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2167"))
    func theNameThatComesReplacesTheBroadOne() {
        let plan = TidyTabs.Plan(newGroups: [.init(name: "Mathematics", tabs: [0, 1]), .init(name: "Shopping", tabs: [2, 3]),
                                             .init(name: "Entertainment", tabs: [4, 5]), .init(name: "Calendar", tabs: [6])], joins: [:])
        let named = plan.named(["\"Linear Algebra\".", nil, "  ", nil], existingGroups: [])
        #expect(named.newGroups.map(\.name) == ["Linear Algebra", "Shopping", "Entertainment", "Calendar"])
        #expect(named.newGroups.map(\.tabs) == [[0, 1], [2, 3], [4, 5], [6]])
        // Too few names, or none: the groups keep theirs.
        #expect(plan.named([], existingGroups: []) == plan)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2167"))
    func groupsGivenOneNameBecomeOne() {
        let plan = TidyTabs.Plan(newGroups: [.init(name: "Home", tabs: [0, 5]), .init(name: "Music", tabs: [1, 2]),
                                             .init(name: "Boiler", tabs: [3, 4])], joins: [:])
        let named = plan.named(["Heat Pump", nil, "heat pump"], existingGroups: [])
        #expect(named.newGroups == [.init(name: "Heat Pump", tabs: [0, 3, 4, 5]), .init(name: "Music", tabs: [1, 2])])
    }

    /// A second tidy: the group's own name is one Today has, where the broad one it came with matched nothing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2167"))
    func aNameTodayHasJoinsThatGroup() {
        let algebra = TidyTabs.ExistingGroup(id: UUID(), name: "Linear Algebra")
        let film = TidyTabs.ExistingGroup(id: UUID(), name: "Dune")
        let plan = TidyTabs.Plan(newGroups: [.init(name: "Mathematics", tabs: [3, 4]), .init(name: "Movies", tabs: [5, 6])],
                                 joins: [film.id: [0]])
        let named = plan.named(["linear algebra", nil], existingGroups: [algebra, film])
        #expect(named.joins == [film.id: [0], algebra.id: [3, 4]])
        #expect(named.newGroups == [.init(name: "Movies", tabs: [5, 6])])
    }

    /// A French Mac's groups are asked for in French, so they join its French-named groups; every other language
    /// keeps the English wording.
    @Test func aFrenchMacsGroupsAreAskedForInFrench() throws {
        let tabs = [TidyTabs.Tab(id: UUID(), title: "Movie showtimes", host: "example.com"),
                    TidyTabs.Tab(id: UUID(), title: "Toaster reviews", host: "example.org")]
        let french = LinkGroupNames.language(preferred: ["fr-FR", "en-US"])
        let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [], language: french))
        #expect(request.modelInstructions.contains("en français"))
        #expect(request.modelInstructions.contains("Grille-pain"))
        #expect(request.promptBytes == request.modelInstructions.utf8.count + request.prompt.utf8.count)
        #expect(request.reduced()?.modelInstructions == request.modelInstructions)
        #expect(LinkGroupNames.instructions(language: french).contains("nom court en français"))
        for other in ["English", "Danish", "Russian"] {
            let request = try #require(TidyTabs.request(tabs: tabs, existingGroups: [], language: other))
            #expect(request.modelInstructions == TidyTabs.instructions)
            #expect(LinkGroupNames.instructions(language: other).contains("Write the name in \(other)."))
        }
    }

    @Test func namesAreInTheMacsLanguage() {
        #expect(LinkGroupNames.language(preferred: ["da-DK", "en-DK"]) == "Danish")
        #expect(LinkGroupNames.language(preferred: []) == "English")
    }

    /// A name cut to 32 characters with "…" is not the model's full wording, so it joins only an exact match.
    @Test func aClippedNameJoinsOnlyAnExactGroup() {
        let rust = TidyTabs.ExistingGroup(id: UUID(), name: "Rust")
        let tutor = TidyTabs.ExistingGroup(id: UUID(), name: "Tutor")
        let raw = "Rust Programming Language Tutorial"
        let clipped = "Rust Programming Language Tutor…"
        let plan = TidyTabs.Plan(newGroups: [.init(name: "Code", tabs: [0, 1]),
                                             .init(name: "Docs", tabs: [2, 3])], joins: [:])
        // Must not loose-match a whole-word subset ("Rust") or a mid-word clipped prefix ("Tutor").
        let againstRust = plan.named([raw, nil], existingGroups: [rust])
        #expect(againstRust.joins.isEmpty)
        #expect(againstRust.newGroups == [.init(name: clipped, tabs: [0, 1]), .init(name: "Docs", tabs: [2, 3])])
        let againstTutor = plan.named([raw, nil], existingGroups: [tutor])
        #expect(againstTutor.joins.isEmpty)
        #expect(againstTutor.newGroups == [.init(name: clipped, tabs: [0, 1]), .init(name: "Docs", tabs: [2, 3])])
        // Exact match for the clipped name still joins.
        let exact = TidyTabs.ExistingGroup(id: UUID(), name: "rust programming language tutor…")
        let joined = plan.named([raw, nil], existingGroups: [rust, tutor, exact])
        #expect(joined.joins == [exact.id: [0, 1]])
        #expect(joined.newGroups == [.init(name: "Docs", tabs: [2, 3])])
        // A Unicode Prepend scalar right before the clip ellipsis merges into one grapheme cluster (hasSuffix is false),
        // so clipping must be detected by trailing scalar.
        let prependRaw = "Rust " + String(repeating: "x", count: 25) + "\u{0600}\u{200B}extra"
        let prependClipped = "Rust " + String(repeating: "x", count: 25) + "\u{0600}\u{2026}"
        #expect(!prependClipped.hasSuffix("…"))
        #expect(prependClipped.unicodeScalars.last == "\u{2026}")
        let againstPrepend = plan.named([prependRaw, nil], existingGroups: [rust])
        #expect(againstPrepend.joins.isEmpty)
        #expect(againstPrepend.newGroups == [.init(name: prependClipped, tabs: [0, 1]), .init(name: "Docs", tabs: [2, 3])])
    }

    /// An unclipped name (including one whose trailing "…" or "..." was stripped) still loose-matches.
    @Test func anUnclippedNameStillLooseMatches() {
        let rustProgramming = TidyTabs.ExistingGroup(id: UUID(), name: "Rust Programming")
        let rust = TidyTabs.ExistingGroup(id: UUID(), name: "Rust")
        let plan = TidyTabs.Plan(newGroups: [.init(name: "Code", tabs: [0, 1])], joins: [:])
        for raw in ["Rust…", "Rust..."] {
            let named = plan.named([raw], existingGroups: [rustProgramming])
            #expect(named.joins == [rustProgramming.id: [0, 1]])
            #expect(named.newGroups.isEmpty)
        }
        // Exactly 32 characters is not clipped, so loose-matching stays enabled.
        let thirtyTwo = "Rust Programming Language Guides"
        #expect(thirtyTwo.count == 32)
        let exactBound = plan.named([thirtyTwo], existingGroups: [rust])
        #expect(exactBound.joins == [rust.id: [0, 1]])
        #expect(exactBound.newGroups.isEmpty)
    }
}
