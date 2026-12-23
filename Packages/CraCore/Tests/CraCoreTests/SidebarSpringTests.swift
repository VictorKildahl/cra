import CraCore
import Foundation
import Testing

/// A drag that rests on a closed folder, a closed group or a tab opens it, as in the Finder (#2320, item 24).
struct SidebarSpringTests {
    static let middle = 0.5

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aRestOnAClosedFolderOpensIt() {
        #expect(SidebarSpring.opens(.folder(open: false, takes: true), fraction: Self.middle, sidebarItem: true))
        #expect(!SidebarSpring.opens(.folder(open: true, takes: true), fraction: Self.middle, sidebarItem: true))
        // A live folder, or a group that holds no groups, takes nothing: a dragged row leaves it closed.
        #expect(!SidebarSpring.opens(.folder(open: false, takes: false), fraction: Self.middle, sidebarItem: true))
        // A file is on its way to a page, so it can look inside any folder.
        #expect(SidebarSpring.opens(.folder(open: false, takes: false), fraction: Self.middle, sidebarItem: false))
    }

    /// A tab on a tab's middle offers a split (#942), so only a file, a link or text opens the page.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aFileOrALinkOpensATabAndADraggedTabDoesNot() {
        #expect(SidebarSpring.opens(.page(shown: false), fraction: Self.middle, sidebarItem: false))
        #expect(!SidebarSpring.opens(.page(shown: true), fraction: Self.middle, sidebarItem: false))
        #expect(!SidebarSpring.opens(.page(shown: false), fraction: Self.middle, sidebarItem: true))
    }

    @Test(arguments: [(0.0, false), (0.24, false), (0.25, true), (0.74, true), (0.75, false), (1.0, false)])
    func onlyTheMiddleOfARowOpensIt(fraction: Double, opens: Bool) {
        #expect(SidebarSpring.opens(.folder(open: false, takes: true), fraction: fraction, sidebarItem: true) == opens)
        #expect(SidebarSpring.opens(.page(shown: false), fraction: fraction, sidebarItem: false) == opens)
    }

    @Test func anotherRowStartsTheWaitOver() {
        let a = UUID(), b = UUID()
        var spring = SidebarSpring()
        let rows: [UUID?] = [a, a, b, nil, nil]
        let startsOver = rows.map { spring.over($0) }
        #expect(startsOver == [true, false, true, true, false])
        _ = spring.over(b)
        #expect(spring.row == b)
    }

    @Test func aRowBlinksTwiceAndThenOpens() {
        #expect(SidebarSpring.blinkLevels.filter { $0 == 0 }.count == 2)
        #expect(SidebarSpring.blinkLevels.last == 1)
        var spring = SidebarSpring()
        let overNothing = spring.blinks(at: 1)
        _ = spring.over(UUID())
        #expect(spring.opensIn(at: 1) == 0)
        let first = spring.blinks(at: 1), again = spring.blinks(at: 1.1)
        #expect([overNothing, first, again] == [false, true, false])
        #expect(abs(spring.opensIn(at: 1.1) - (SidebarSpring.blink - 0.1)) < 1e-9)
        #expect(spring.opensIn(at: 3) == 0)
        // Another row has not blinked yet.
        _ = spring.over(UUID())
        let another = spring.blinks(at: 3)
        #expect(another)
    }

    /// The folders a drag closes again once it opened `opened` and was let go inside `landed`.
    static func closes(_ opened: [UUID], landed: [UUID]) -> [UUID] {
        var spring = SidebarSpring()
        _ = spring.over(opened.first)
        for folder in opened { spring.didOpen(folder) }
        spring.dropped(in: landed)
        let closing = spring.ended()
        // The next drag starts with nothing open and nothing under it.
        #expect(spring == SidebarSpring())
        return closing
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aDropElsewhereClosesTheFolderAndItsSubfolders() {
        let folder = UUID(), subfolder = UUID()
        #expect(Self.closes([folder, subfolder, folder], landed: [UUID()]) == [subfolder, folder])
        #expect(Self.closes([folder, subfolder], landed: []) == [subfolder, folder])
        #expect(Self.closes([], landed: []).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func theFoldersAroundTheDropStayOpen() {
        let other = UUID(), folder = UUID(), subfolder = UUID()
        #expect(Self.closes([other, folder, subfolder], landed: [folder]) == [subfolder, other])
        #expect(Self.closes([other, folder, subfolder], landed: [folder, subfolder]) == [other])
    }
}
