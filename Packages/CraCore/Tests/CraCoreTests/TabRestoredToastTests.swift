import CraCore
import Foundation
import Testing

/// Arc 1.176's toast after Restore in Library ▸ Archived Tabs, which stays open: it names the tab's space.
struct TabRestoredToastTests {
    @Test func namesTheSpaceInArcsWords() {
        #expect(TabRestoredToast.text(spaceTitle: "new name") == "Tab restored to new name. Click to view.")
        #expect(TabRestoredToast.text(spaceTitle: "Work") == "Tab restored to Work. Click to view.")
    }

    @Test func aSpaceWithNoNameIsSpace() {
        #expect(TabRestoredToast.text(spaceTitle: "") == "Tab restored to Space. Click to view.")
    }
}
