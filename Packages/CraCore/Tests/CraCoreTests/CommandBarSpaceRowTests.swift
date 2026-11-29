import CoreGraphics
import Testing
@testable import CraCore

/// Arc's "Focus on <space>" row, from Arc 1.176.0's 2x capture in PR #911: on a 46 pt row the pill starts 10 pt after
/// "Focus on", is 24 pt tall and centred, the space's 11 pt icon sits 6.5 pt in, its name 10 pt after the icon and 9 pt
/// from the pill's end ("FINANCE": a 91 pt pill).
struct CommandBarSpaceRowTests {
    @Test func theSpaceSitsInAPillAfterFocusOn() throws {
        #expect(CommandBarSpaceRow.title(space: "Finance") == "Focus on Finance")
        let f = try #require(CommandBarSpaceRow.frames(titleEnd: 96.5, iconSize: CGSize(width: 11, height: 10),
                                                       nameSize: CGSize(width: 54.5, height: 17), height: 46, maxX: 800))
        #expect(f.pill == CGRect(x: 106.5, y: 11, width: 91, height: 24))
        #expect(f.icon == CGRect(x: 113, y: 18, width: 11, height: 10))
        #expect(f.name == CGRect(x: 134, y: 14.5, width: 54.5, height: 17))
    }

    @Test func aLongNameIsCutShortAtTheRowsEnd() throws {
        let f = try #require(CommandBarSpaceRow.frames(titleEnd: 96.5, iconSize: CGSize(width: 11, height: 10),
                                                       nameSize: CGSize(width: 900, height: 17), height: 46, maxX: 300))
        #expect(f.pill.maxX == 300 && f.name.maxX == 291)
        #expect(CommandBarSpaceRow.frames(titleEnd: 96.5, iconSize: CGSize(width: 11, height: 10),
                                          nameSize: CGSize(width: 50, height: 17), height: 46, maxX: 140) == nil)
    }
}
