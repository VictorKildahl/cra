import CraCore
import Foundation
import Testing

/// The command bar's "Pin to <space> / <folder path>" rows, as Arc 1.174.3 offers them (#1040).
struct FolderMoveTargetTests {
    /// Two spaces: Work's pinned holds Blandet > Release > Deep, a live folder and a tab; Home's holds Tourr > Mulige
    /// links; Work's Today holds a tab group.
    private static func sidebar() -> (spaces: [Space], items: [UUID: SidebarItem], ids: [String: UUID]) {
        var items: [UUID: SidebarItem] = [:]
        var ids: [String: UUID] = [:]
        func space(_ title: String) -> Space {
            let id = UUID()
            let containers = [SidebarItem.container(.favorites(spaceID: id)), .container(.pinned(spaceID: id)), .container(.today(spaceID: id))]
            for c in containers { items[c.id] = c }
            return Space(id: id, title: title, emoji: "", theme: SpaceTheme.presets[0], favoritesContainerID: containers[0].id,
                         pinnedContainerID: containers[1].id, todayContainerID: containers[2].id, createdAt: Date())
        }
        @discardableResult
        func add(_ item: SidebarItem, _ name: String) -> UUID {
            var item = item
            items[item.id] = item
            if let parent = item.parentID { items[parent]!.children.append(item.id) }
            item = items[item.id]!
            ids[name] = item.id
            return item.id
        }
        let work = space("Work"), home = space("")
        let blandet = add(.folder("Blandet", parent: work.pinnedContainerID), "Blandet")
        add(.tab("https://example.com/a", title: "A", parent: blandet), "A")
        let release = add(.folder("Release", parent: blandet), "Release")
        add(.folder("Deep", parent: release), "Deep")
        var live = SidebarItem.folder("PRs", parent: work.pinnedContainerID)
        live.liveFolder = LiveFolderData()
        let liveID = add(live, "PRs")
        add(.folder("Inside live", parent: liveID), "Inside live")
        add(.tab("https://example.com/b", title: "B", parent: work.pinnedContainerID), "B")
        var group = SidebarItem.folder("Group", parent: work.todayContainerID)
        group.tabGroup = true
        add(group, "Group")
        let tourr = add(.folder("Tourr", parent: home.pinnedContainerID), "Tourr")
        add(.folder("Mulige links", parent: tourr), "Mulige links")
        return ([work, home], items, ids)
    }

    private static func targets() -> (targets: [FolderMoveTarget], ids: [String: UUID], spaces: [Space]) {
        let s = sidebar()
        let all = FolderMoveTarget.all(in: s.spaces) { id in (s.items[id]?.children ?? []).compactMap { s.items[$0] } }
        return (all, s.ids, s.spaces)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1040"))
    func nestedFoldersAndOtherSpacesAreOffered() {
        let (all, ids, spaces) = Self.targets()
        #expect(all.map(\.path) == [["Work", "Blandet"], ["Work", "Blandet", "Release"], ["Work", "Blandet", "Release", "Deep"],
                                    ["Space", "Tourr"], ["Space", "Tourr", "Mulige links"]])
        #expect(all.map(\.folderID) == [ids["Blandet"], ids["Release"], ids["Deep"], ids["Tourr"], ids["Mulige links"]])
        #expect(all.map(\.spaceID) == [spaces[0].id, spaces[0].id, spaces[0].id, spaces[1].id, spaces[1].id])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1040"))
    func rowsReadAsArcsPinTo() {
        let release = Self.targets().targets[1]
        #expect(release.title == "Pin to Work / Blandet / Release")
        #expect(release.name == "Release")
    }

    /// The tab's right-click menu ▸ Move to Folder (discussion #987): its own space's folders, each nested one right
    /// after its parent and indented under it, named by its own name.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/987"))
    func theTabMenuListsItsOwnSpacesFoldersIndentedUnderTheirParent() {
        let s = Self.sidebar()
        let menu = FolderMoveTarget.menu(in: s.spaces[0]) { id in (s.items[id]?.children ?? []).compactMap { s.items[$0] } }
        #expect(menu.map(\.folderID) == [s.ids["Blandet"], s.ids["Release"], s.ids["Deep"]])
        #expect(menu.map(\.name) == ["Blandet", "Release", "Deep"])
        #expect(menu.map(\.depth) == [0, 1, 2])
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/987"))
    func theTabMenuLeavesOutOtherSpacesLiveFoldersAndTabGroups() {
        let s = Self.sidebar()
        let offered = Set(FolderMoveTarget.menu(in: s.spaces[0]) { id in (s.items[id]?.children ?? []).compactMap { s.items[$0] } }.map(\.folderID))
        for name in ["Tourr", "Mulige links", "PRs", "Inside live", "Group"] { #expect(!offered.contains(s.ids[name]!), "\(name)") }
        let home = FolderMoveTarget.menu(in: s.spaces[1]) { id in (s.items[id]?.children ?? []).compactMap { s.items[$0] } }
        #expect(home.map(\.name) == ["Tourr", "Mulige links"])
        #expect(home.map(\.depth) == [0, 1])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1040"))
    func liveFoldersTabGroupsAndTabsAreNot() {
        let (all, ids, _) = Self.targets()
        let offered = Set(all.map(\.folderID))
        for name in ["PRs", "Inside live", "Group", "A", "B"] { #expect(!offered.contains(ids[name]!), "\(name)") }
    }
    /// #1832 (ericljiang): the row is found by its own words too. "pin to rel" and "pin to work / bl" find it, "pin to"
    /// alone lists every folder, and the folder's name still finds it by itself; a parent's name doesn't find the folders
    /// inside it, and "pin" alone (Pin Tab's word) doesn't list them all.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1832"))
    func typingTheRowsPinToWordsFindsIt() {
        let (all, _, _) = Self.targets()
        let release = all.first { $0.name == "Release" }!, blandet = all.first { $0.name == "Blandet" }!
        #expect(release.score(query: "release") == 80)
        #expect(release.score(query: "rel") == 80)
        #expect(all.first { $0.name == "Mulige links" }!.score(query: "links") == 68)
        #expect(release.score(query: "bland") == 0)
        #expect(release.score(query: "pin to rel") == 70)
        #expect(release.score(query: "pin to work / blandet / rel") == 70)
        #expect(release.score(query: "pin to bland") == 0)
        #expect(blandet.score(query: "pin to bland") == 70)
        #expect(all.allSatisfy { $0.score(query: "pin to") == 70 })
        #expect(all.allSatisfy { $0.score(query: "pin to ") == 70 })
        #expect(all.allSatisfy { $0.score(query: "pin") == 0 })
        #expect(release.score(query: "pin to deep") == 0)
        #expect(release.score(query: "") == 0)
    }

    private static func score(_ query: String, _ path: String...) -> Double {
        FolderMoveTarget(folderID: UUID(), spaceID: UUID(), path: path).score(query: query)
    }

    /// #2798 (softwarefollower): after "pin to", any word of the folder's name finds it, not only its first, and words of
    /// the folders above it narrow it down in any order.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2798"))
    func pinToFindsAnyWordOfTheName() {
        #expect(Self.score("pin to links", "Home", "Mulige links") > 0)
        #expect(Self.score("pin to recipes", "Home", "🍝 Recipes") > 0)
        #expect(Self.score("pin to work rel", "Work", "Blandet", "Release") > 0)
        #expect(Self.score("pin to rel work", "Work", "Blandet", "Release") > 0)
        #expect(Self.score("pin to links mul", "Home", "Mulige links") > 0)
        // Neither the order of the words nor an accent is a slip, so by the name alone these rank as real matches too.
        #expect(Self.score("links mul", "Home", "Mulige links") == 60)
        #expect(Self.score("cafe", "Home", "Café") == 60)
        // Letters spread over the name are a guess: listed, but under the search engine's suggestions.
        for (typed, name) in [("mail", "Marketing ideas list"), ("mlinks", "Mulige links")] {
            let guess = Self.score(typed, "Home", name)
            #expect(guess > 0 && guess < FolderMoveTarget.looseBelow, "\(typed)")
            #expect(Self.score("pin to " + typed, "Home", name) >= FolderMoveTarget.looseBelow, "pin to \(typed)")
        }
        // The start of the name stays the better match, and a parent's name alone still finds only the parent.
        #expect(Self.score("pin to links", "Home", "Links") >= Self.score("pin to links", "Home", "Mulige links"))
        #expect(Self.score("pin to work bland", "Work", "Blandet", "Release") == 0)
    }

    /// #2798: a slip or a left out letter still finds the folder, after "pin to" and by its name alone, where it ranks
    /// under a folder the text really names and over the search engine's suggestions.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2798"), arguments: [
        ("relese", "Release"), ("realease", "Release"), ("relaese", "Release"), ("rlease", "Release"), ("blndet", "Blandet"),
        ("documnets", "Work documents"), ("resarch pap", "Research papers"),
    ])
    func aSlipStillFindsTheFolder(typed: String, name: String) {
        let pinned = Self.score("pin to " + typed, "Work", name), bare = Self.score(typed, "Work", name)
        #expect(pinned > 0 && pinned < 70, "pin to \(typed)")
        #expect(bare >= FolderMoveTarget.looseBelow && bare < 60, "\(typed)")
    }

    /// #2798: other words don't find it: two letters, letters scattered over the name, the middle of a word, or a word that
    /// only looks a little like it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2798"), arguments: [
        ("rl", "Release"), ("ease", "Release"), ("rse", "Release"), ("please", "Release"), ("news", "Notes"), ("work", "World"),
        ("google", "Goals"), ("weather", "Work files"), ("github", "Gifts"), ("reddit", "Release"),
    ])
    func otherWordsDoNot(typed: String, name: String) {
        #expect(Self.score(typed, "Home", name) == 0, "\(typed)")
    }

    /// #2798: after "pin to" the folders come right under the typed row, in their order, over the pages that rank above
    /// them. "pin" alone, a folder's bare name and other text keep the ranking, and what is above the typed row stays.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2798"))
    func pinToListsTheFoldersFirst() {
        let rows = ["done", "typed", "page 1", "folder A", "page 2", "folder B"]
        func listed(_ query: String, typed: Int = 1) -> [String] {
            FolderMoveTarget.leading(rows, query: query, typed: typed) { $0.hasPrefix("folder") }
        }
        let first = ["done", "typed", "folder A", "folder B", "page 1", "page 2"]
        #expect(listed("pin to") == first && listed("pin to ") == first && listed("pin to rel") == first)
        #expect(listed("pin") == rows && listed("pin tomorrow") == rows && listed("release") == rows && listed("") == rows)
        #expect(listed("pin to", typed: 9) == rows, "no typed row: nothing moves")
    }
}
