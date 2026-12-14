import CraCore
import Foundation
import Testing

/// Tabs & Links ▸ New tabs ▸ "New folders at the top" (GitHub #1649): New Folder puts its folder first in Pinned, as
/// Cra always did, or with the switch off after the last pinned tab or folder, where the reporter says Arc does.
struct NewFolderPlacementTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1649")) func onByDefaultKeptAndReported() throws {
        #expect(AppSettings().newFoldersAtTop, "on by default: a new folder stays first, as before")
        let decoder = JSONDecoder()
        #expect(try decoder.decode(AppSettings.self, from: Data("{}".utf8)).newFoldersAtTop, "older settings.json files keep the top")
        #expect(try !decoder.decode(AppSettings.self, from: Data(#"{"newFoldersAtTop": false}"#.utf8)).newFoldersAtTop,
                "kept once switched off")
        #expect(UsageStats.reportedSettings.contains("newFoldersAtTop"), "reported like every switch")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1649")) func topIsFirstOffIsAfterTheLastRow() {
        #expect(NewFolderPlacement.index(pinnedCount: 3, atTop: true) == 0)
        #expect(NewFolderPlacement.index(pinnedCount: 3, atTop: false) == 3, "after the last pinned tab or folder")
        #expect(NewFolderPlacement.index(pinnedCount: 0, atTop: false) == 0, "an empty Pinned has one place")
        #expect(NewFolderPlacement.index(pinnedCount: 0, atTop: true) == 0)
    }
}
