import CraCore
import Testing

/// The Cra menu has Arc's rows: Share Cra right under Settings…, where Arc's app menu has Share Arc, above Set as
/// Default Browser (Arc 1.170, read over Accessibility).
struct AppMenuTests {
    @Test func shareCraSitsWhereArcsShareArcDoes() {
        let first = AppMenu.sections[0]
        #expect(Array(first.prefix(3)) == ["settings", "shareCra", "setDefaultBrowser"])
        #expect(AppMenu.sections.flatMap { $0 }.filter { $0 == "shareCra" }.count == 1, "one Share Cra row")
        #expect(ShareCra.menuTitle == "Share Cra")
    }

    @Test func importAndUpdatesKeepTheirSection() {
        #expect(AppMenu.sections.count == 2)
        #expect(AppMenu.sections[1].first == "importData")
        #expect(AppMenu.sections[1].last == "checkForUpdates")
    }
}
