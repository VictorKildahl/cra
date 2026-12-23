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

    /// With no words before it the pill starts where the title would, and a long name leaves room for the words after.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2484")) func theWordsAfterThePillKeepTheirRoom() throws {
        let icon = CGSize(width: 11, height: 10)
        let f = try #require(CommandBarSpaceRow.frames(titleEnd: 42, iconSize: icon, nameSize: CGSize(width: 54.5, height: 17),
                                                       height: 46, maxX: 800, leads: false, tailWidth: 100))
        #expect(f.pill == CGRect(x: 42, y: 11, width: 91, height: 24))
        #expect(f.tailX == 143)
        let long = try #require(CommandBarSpaceRow.frames(titleEnd: 42, iconSize: icon, nameSize: CGSize(width: 900, height: 17),
                                                          height: 46, maxX: 300, leads: false, tailWidth: 100))
        #expect(long.pill.maxX == 190 && long.tailX + 100 == 300)
    }

    /// The space goes where the language wants it: "Finance Alanına Odaklan" has it first (#2484).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2484")) func aTranslationPutsTheSpaceWhereItsGrammarWantsIt() {
        let turkish = L10nCatalog(language: "tr", strings: ["Focus on %@": "%@ Alanına Odaklan"])
        L10n.using(turkish) {
            #expect(CommandBarSpaceRow.title(space: "Finance") == "Finance Alanına Odaklan")
            #expect(CommandBarSpaceRow.words == (lead: "", tail: "Alanına Odaklan"))
        }
    }
}
