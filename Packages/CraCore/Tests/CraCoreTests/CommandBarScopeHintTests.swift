import CoreGraphics
import CraCore
import Testing

/// The trailing shortcut hint on the command bar ("Search <name> Tab" vs "Search <name> Tab or Space", #2048).
struct CommandBarScopeHintTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2048"))
    func keysAndSummaryReflectWhetherSpaceIsAccepted() {
        let tabOnly = CommandBarScopeHint(text: "Search YouTube", acceptsSpace: false)
        #expect(tabOnly.text == "Search YouTube")
        #expect(tabOnly.keys == ["Tab"])
        #expect(!tabOnly.showsSpace)
        #expect(tabOnly.summary == "Search YouTube Tab")

        let tabOrSpace = CommandBarScopeHint(text: "Search YouTube", acceptsSpace: true)
        #expect(tabOrSpace.text == "Search YouTube")
        #expect(tabOrSpace.keys == ["Tab", "Space"])
        #expect(tabOrSpace.showsSpace)
        #expect(CommandBarScopeHint.connector == "or")
        #expect(tabOrSpace.summary == "Search YouTube Tab or Space")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2048"))
    func layoutPlacesTabOnlyWithoutConnectorOrSpaceKeycap() {
        let layout = CommandBarScopeHint.layout(
            rightEdge: 658, midY: 32,
            hintSize: CGSize(width: 100, height: 16),
            tabKeycapSize: CGSize(width: 32, height: 23),
            connectorSize: nil,
            spaceKeycapSize: nil)
        #expect(layout.spaceKeycap == nil)
        #expect(layout.connector == nil)
        #expect(layout.tabKeycap == CGRect(x: 626, y: 20.5, width: 32, height: 23))
        #expect(layout.hint == CGRect(x: 516, y: 24, width: 100, height: 16))
        #expect(layout.fieldMaxX == 502)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2048"))
    func layoutPlacesHintTabOrSpaceRightToLeftWithoutOverlap() {
        let layout = CommandBarScopeHint.layout(
            rightEdge: 658, midY: 32,
            hintSize: CGSize(width: 100, height: 16),
            tabKeycapSize: CGSize(width: 32, height: 23),
            connectorSize: CGSize(width: 14, height: 16),
            spaceKeycapSize: CGSize(width: 48, height: 23))
        let space = layout.spaceKeycap
        let conn = layout.connector
        #expect(space == CGRect(x: 610, y: 20.5, width: 48, height: 23))
        #expect(conn == CGRect(x: 586, y: 24, width: 14, height: 16))
        #expect(layout.tabKeycap == CGRect(x: 544, y: 20.5, width: 32, height: 23))
        #expect(layout.hint == CGRect(x: 434, y: 24, width: 100, height: 16))
        #expect(layout.fieldMaxX == 420)
        #expect(layout.hint.maxX + CommandBarScopeHint.hintToKeycapGap == layout.tabKeycap.minX)
        #expect(layout.tabKeycap.maxX + CommandBarScopeHint.hintToKeycapGap == conn?.minX)
        #expect((conn?.maxX ?? 0) + CommandBarScopeHint.hintToKeycapGap == space?.minX)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2048"))
    func layoutHonorsCustomGapsForHomeSearchBar() {
        let layout = CommandBarScopeHint.layout(
            rightEdge: 500, midY: 30.5,
            hintSize: CGSize(width: 104, height: 16),
            tabKeycapSize: CGSize(width: 28, height: 19),
            connectorSize: CGSize(width: 18, height: 16),
            spaceKeycapSize: CGSize(width: 40, height: 19),
            hintToKeycapGap: CommandBarScopeHint.homeHintToKeycapGap,
            leadingGap: CommandBarScopeHint.homeLeadingGap)
        #expect(layout.spaceKeycap == CGRect(x: 460, y: 21, width: 40, height: 19))
        #expect(layout.connector == CGRect(x: 434, y: 22.5, width: 18, height: 16))
        #expect(layout.tabKeycap == CGRect(x: 398, y: 21, width: 28, height: 19))
        #expect(layout.hint == CGRect(x: 286, y: 22.5, width: 104, height: 16))
        #expect(layout.fieldMaxX == 276)
    }
}
