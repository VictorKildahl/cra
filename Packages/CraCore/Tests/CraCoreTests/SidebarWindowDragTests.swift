import CraCore
import Foundation
import Testing

/// Settings ▸ System ▸ About ▸ "Disable window dragging from empty sidebar space" (GitHub #2437,
/// off by default): when on, dragging the sidebar's empty space leaves the window where it is,
/// while the sidebar's top strip and the page's toolbar still move it.
struct SidebarWindowDragTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2437"))
    func settingStartsOffAndSurvivesASave() throws {
        #expect(!AppSettings().disableSidebarEmptyWindowDrag)
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!fresh.disableSidebarEmptyWindowDrag)

        var settings = AppSettings()
        settings.disableSidebarEmptyWindowDrag = true
        let reloaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(reloaded.disableSidebarEmptyWindowDrag)

        #expect(UsageStats.reportedSettings.contains("disableSidebarEmptyWindowDrag"))
        #expect(UsageStats.changedSettings(settings)["disableSidebarEmptyWindowDrag"] == "true")
        #expect(SettingsIndex.entries.contains {
            $0.tab == .system && $0.page == .about && $0.section == "Opening and quitting"
                && $0.title == "Disable window dragging from empty sidebar space"
        })
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2437"))
    func disablingOnlyStopsEmptySpaceDrags() {
        #expect(SidebarWindowDrag.movesWindow(in: .emptySpace, disableEmptySpaceDrag: false))
        #expect(!SidebarWindowDrag.movesWindow(in: .emptySpace, disableEmptySpaceDrag: true))

        #expect(SidebarWindowDrag.movesWindow(in: .topStrip, disableEmptySpaceDrag: false))
        #expect(SidebarWindowDrag.movesWindow(in: .topStrip, disableEmptySpaceDrag: true))

        #expect(SidebarWindowDrag.movesWindow(in: .toolbar, disableEmptySpaceDrag: false))
        #expect(SidebarWindowDrag.movesWindow(in: .toolbar, disableEmptySpaceDrag: true))
    }
}
