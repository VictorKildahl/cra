import CraCore
import Foundation
import Testing

/// Each window keeps its own open and closed folders, as Arc does (#1664): StorableWindows.json holds `expandedItems` per
/// window, and a folder opened or closed in one Arc window stays as it was in the others (Arc 1.177, offline copy).
struct WindowFoldersTests {
    static let first = UUID(), second = UUID()
    static let folder = UUID(), group = UUID(), tab = UUID()

    static func twoWindows(sharing open: FolderState) -> WindowPrefs {
        var prefs = WindowPrefs(windows: [WindowSession(id: first, folders: open), WindowSession(id: second, folders: open)])
        prefs.lastFolders = open
        return prefs
    }

    /// A folder closed in one window stays open in the other, and a Tidy Tabs group closed on cards and a peek too.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1664"))
    func aFolderClosedInOneWindowStaysOpenInTheOther() {
        var prefs = Self.twoWindows(sharing: FolderState(expandedFolders: [Self.folder]))
        prefs.changeFolders(in: Self.second) {
            $0.setExpanded(Self.folder, false, tabGroup: false)
            $0.setExpanded(Self.group, false, tabGroup: true)
            $0.peekedFolders[Self.folder] = [Self.tab]
        }
        let first = prefs.folders(in: Self.first), second = prefs.folders(in: Self.second)
        #expect(first.isExpanded(Self.folder, tabGroup: false, cards: true), "still open in the first window")
        #expect(first.isExpanded(Self.group, tabGroup: true, cards: true) && first.peekedFolders.isEmpty)
        #expect(!second.isExpanded(Self.folder, tabGroup: false, cards: true), "closed in the window it was closed in")
        #expect(!second.isExpanded(Self.group, tabGroup: true, cards: true) && second.peekedFolders == [Self.folder: [Self.tab]])
        #expect(prefs.lastFolders == second, "builds before #1664 find the folders of the window changed last")
        // A change that changes nothing (a tab picked outside any folder) leaves what older builds read as it was.
        prefs.changeFolders(in: Self.first) { $0.peekedFolders = $0.peekedFolders }
        #expect(prefs.lastFolders == second)
    }

    /// Saved and loaded again, each window has its own folders back.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1664"))
    func eachWindowsFoldersAreSaved() throws {
        var prefs = Self.twoWindows(sharing: FolderState(expandedFolders: [Self.folder]))
        prefs.changeFolders(in: Self.first) { $0.setExpanded(Self.folder, false, tabGroup: false) }
        let loaded = try JSONDecoder().decode(WindowPrefs.self, from: JSONEncoder().encode(prefs))
        #expect(loaded == prefs)
        #expect(!loaded.folders(in: Self.first).expandedFolders.contains(Self.folder))
        #expect(loaded.folders(in: Self.second).expandedFolders == [Self.folder])
    }

    /// A windows.json from before #1664 kept one set of folders for every window: each window opens with it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1664"))
    func aFileFromBeforeGivesEveryWindowTheSharedFolders() throws {
        let json = """
        {"expandedFolders": ["\(Self.folder)"], "collapsedTabGroups": ["\(Self.group)"],
         "peekedFolders": ["\(Self.folder)", ["\(Self.tab)"]],
         "windows": [{"id": "\(Self.first)"}, {"id": "\(Self.second)"}]}
        """
        let prefs = try JSONDecoder().decode(WindowPrefs.self, from: Data(json.utf8))
        let shared = FolderState(expandedFolders: [Self.folder], collapsedTabGroups: [Self.group], peekedFolders: [Self.folder: [Self.tab]])
        #expect(prefs.windows.map(\.folders) == [shared, shared])
        // One saved window with folders of its own and one without: only the one without takes the shared folders.
        let mixed = """
        {"expandedFolders": ["\(Self.folder)"],
         "windows": [{"id": "\(Self.first)", "folders": {}}, {"id": "\(Self.second)"}]}
        """
        let both = try JSONDecoder().decode(WindowPrefs.self, from: Data(mixed.utf8))
        #expect(both.windows.map(\.folders.expandedFolders) == [[], [Self.folder]])
    }

    /// A folder that is gone leaves no window's folders, nor what older builds read.
    @Test func aFolderGoneLeavesEveryWindow() {
        var prefs = Self.twoWindows(sharing: FolderState(expandedFolders: [Self.folder], collapsedTabGroups: [Self.folder],
                                                         peekedFolders: [Self.folder: [Self.tab]]))
        prefs.changeFoldersEverywhere { $0.forget(Self.folder) }
        #expect(prefs.windows.allSatisfy { $0.folders == FolderState() })
        #expect(prefs.lastFolders == FolderState())
    }

    /// The rows told about a change: every folder whose open, closed or peeked state differs.
    @Test func changedListsEachFolderThatDrawsDifferently() {
        let other = UUID()
        let before = FolderState(expandedFolders: [Self.folder], peekedFolders: [other: [Self.tab]])
        let after = FolderState(collapsedTabGroups: [Self.group], peekedFolders: [other: []])
        #expect(after.changed(from: before) == [Self.folder, Self.group, other])
        #expect(before.changed(from: before).isEmpty)
    }
}
