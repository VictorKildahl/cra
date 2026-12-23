import CraCore
import Foundation
import Testing

struct PinnedTabShortcutTests {
    private let keys = KeyChord(key: "w", modifiers: KeyChord.Modifiers.control.rawValue | KeyChord.Modifiers.option.rawValue)

    private func space(_ name: String, favorites: UUID = UUID()) -> Space {
        Space(id: UUID(), title: name, emoji: "", theme: .firstSpace, favoritesContainerID: favorites,
              pinnedContainerID: UUID(), todayContainerID: UUID(), createdAt: Date())
    }

    private func tab(_ url: String = "https://web.whatsapp.com/", name: String = "WhatsApp", live: Bool = false) -> SidebarItem {
        var data = TabData(url: url, title: name)
        if live { data.liveItemURL = url }
        return SidebarItem(id: UUID(), parentID: nil, title: nil, children: [], isUnread: false, createdAt: Date(), data: .tab(data))
    }

    @Test func identitySurvivesRenamingReorderingAndMovingBetweenSpaces() throws {
        let home = space("Home"), work = space("Work")
        var target = tab()
        let other = tab()
        let action = PinnedTabShortcut.actionID(for: target.id)
        let saved = [action: [keys]]
        let original = PinnedTabShortcut.targets(in: [home, work], assigned: saved) { root in
            root == work.pinnedContainerID ? [other, target] : []
        }
        #expect(original.map(\.shortcuts) == [[], [keys]])
        #expect(original.last?.kind == .pinned)
        target.title = "Clients"
        let moved = PinnedTabShortcut.targets(in: [work, home], assigned: saved) { root in
            if root == home.favoritesContainerID { return [target] }
            return root == work.pinnedContainerID ? [other] : []
        }
        let row = try #require(moved.first { $0.id == action })
        #expect(row.kind == .favorite)
        #expect(row.shortcuts == [keys])
        #expect(row.matches("clients") && row.matches("home") && row.matches("web.whatsapp.com"))
        #expect(row.matches("ctrl opt w"))
        #expect(!row.matches("Work"))
        #expect(PinnedTabShortcut.tabID(for: row.id) == target.id)
    }

    @Test func sharedFavoritesAppearOnceAndTodayLiveAndPrivateTabsStayOut() {
        let home = space("Home")
        let work = space("Work", favorites: home.favoritesContainerID)
        var standalone = space("Blank")
        standalone.standaloneWindowID = UUID()
        var visited: [UUID] = []
        let favorite = tab()
        let rows = PinnedTabShortcut.targets(in: [home, work, standalone], assigned: [:]) { root in
            visited.append(root)
            return root == home.favoritesContainerID ? [favorite] : [tab("about:blank"), tab(live: true)]
        }
        #expect(visited == [home.favoritesContainerID, home.pinnedContainerID, work.pinnedContainerID])
        #expect(rows.count == 1)
        #expect(rows.first?.matches("home") == true && rows.first?.matches("work") == true)
    }

    @Test func onlyRestoringTheOriginalTabReactivatesTheShortcut() {
        let work = space("Work")
        let original = tab(), duplicate = tab()
        let action = PinnedTabShortcut.actionID(for: original.id)
        let assigned = [action: [keys], "newTab": [keys]]
        let rows = PinnedTabShortcut.targets(in: [work], assigned: assigned) { root in
            root == work.pinnedContainerID ? [duplicate] : []
        }
        #expect(rows.map(\.kind) == [.pinned, .unavailable])
        #expect(rows.map(\.kind.title) == [L10n.tr("Pinned Tabs"), L10n.tr("Unavailable Tabs")])
        #expect(rows.first?.shortcuts.isEmpty == true)
        #expect(rows.last?.id == action && rows.last?.shortcuts == [keys])
        let restored = PinnedTabShortcut.targets(in: [work], assigned: assigned) { root in
            root == work.favoritesContainerID ? [original] : [duplicate]
        }
        #expect(restored.map(\.kind.title) == [L10n.tr("Favorites"), L10n.tr("Pinned Tabs")])
        #expect(restored.map(\.shortcuts) == [[keys], []])
    }

    @Test func textEditingKeepsControlWithOrWithoutShift() {
        let control = KeyChord.Modifiers.control
        #expect(PinnedTabShortcut.leavesKeyToEditor(control.rawValue))
        #expect(PinnedTabShortcut.leavesKeyToEditor(control.union(.shift).rawValue))
        #expect(!PinnedTabShortcut.leavesKeyToEditor(control.union(.option).rawValue))
        #expect(!PinnedTabShortcut.leavesKeyToEditor(control.union(.command).rawValue))
        #expect(!PinnedTabShortcut.leavesKeyToEditor(KeyChord.Modifiers.command.rawValue))
    }

    @Test func recordingExplainsWhichPartOfTheShortcutIsMissing() {
        let control = KeyChord.Modifiers.control.rawValue
        #expect(PinnedTabShortcut.recordingIssue(key: "w", modifiers: 0) == .missingModifier)
        #expect(PinnedTabShortcut.recordingIssue(key: nil, modifiers: control) == .unsupportedKey)
        #expect(PinnedTabShortcut.recordingIssue(key: "ab", modifiers: control) == .unsupportedKey)
        #expect(!PinnedTabShortcut.accepts(KeyChord(key: "ab", modifiers: control)))
        for key in [KeyChord.space, KeyChord.left, "\u{F704}"] {
            #expect(PinnedTabShortcut.recordingIssue(key: key, modifiers: control) == nil)
        }
    }

    @Test func onlyValidIDsAndModifiedShortcutsAreAccepted() {
        let id = PinnedTabShortcut.actionID(for: UUID())
        #expect(PinnedTabShortcut.tabID(for: "pinnedTab:") == nil)
        #expect(PinnedTabShortcut.tabID(for: id + "x") == nil)
        #expect(PinnedTabShortcut.tabID(for: UUID().uuidString) == nil)
        #expect(ShortcutPriority.defaultPriority(for: id) == .preferCra)
        #expect(PinnedTabShortcut.accepts(keys))
        #expect(!PinnedTabShortcut.accepts(KeyChord(key: "w", modifiers: 0)))
        #expect(!PinnedTabShortcut.accepts(KeyChord(key: "w", modifiers: KeyChord.Modifiers.option.rawValue)))
        #expect(!PinnedTabShortcut.accepts(KeyChord(key: KeyChord.tab, modifiers: 0)))
    }
}
