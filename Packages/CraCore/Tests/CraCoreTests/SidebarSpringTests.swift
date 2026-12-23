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
        let overNothing = spring.blinks(at: 1, reduceMotion: false)
        _ = spring.over(UUID())
        #expect(spring.opensIn(at: 1) == 0)
        let first = spring.blinks(at: 1, reduceMotion: false), again = spring.blinks(at: 1.1, reduceMotion: false)
        #expect([overNothing, first, again] == [false, true, false])
        #expect(abs(spring.opensIn(at: 1.1) - (SidebarSpring.blink - 0.1)) < 1e-9)
        #expect(spring.opensIn(at: 3) == 0)
        // Another row has not blinked yet.
        _ = spring.over(UUID())
        let another = spring.blinks(at: 3, reduceMotion: false)
        #expect(another)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func withReduceMotionTheRowOpensWithNoBlink() {
        var spring = SidebarSpring()
        _ = spring.over(UUID())
        let blinks = spring.blinks(at: 1, reduceMotion: true)
        #expect(!blinks)
        #expect(spring.opensIn(at: 1) == 0)
    }

    /// The drag leaves a row while it blinks and is back before the blink would be over.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aRowTheDragComesBackToWaitsAgain() throws {
        let row = UUID()
        var spring = SidebarSpring()
        _ = spring.over(row)
        _ = spring.blinks(at: 1, reduceMotion: false)
        let first = try #require(spring.rest)
        #expect(spring.rowToOpen(after: first) == row)
        _ = spring.over(nil)
        #expect(spring.rowToOpen(after: first) == nil)
        _ = spring.over(row)
        #expect(spring.rowToOpen(after: first) == nil, "the first blink opens nothing")
        let second = try #require(spring.rest)
        #expect(spring.rowToOpen(after: second) == row)
        // Let go in the middle of the blink, and the next drag on the same row at once.
        _ = spring.ended()
        #expect(spring.rowToOpen(after: second) == nil)
        _ = spring.over(row)
        #expect(spring.rowToOpen(after: second) == nil)
    }

    /// The folders a drag closes again once it opened `opened` and was let go inside `landed`.
    static func closes(_ opened: [UUID], landed: [UUID]) -> [UUID] {
        var spring = SidebarSpring()
        _ = spring.over(opened.first)
        for folder in opened { spring.didOpen(folder, inSight: []) }
        spring.dropped(in: landed)
        let closing = spring.ended().map(\.folder)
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

    /// A closed folder that keeps an earlier tab in sight opens under a drag and closes again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aFolderThatClosesAgainKeepsTheTabsItKeptInSight() {
        let window = UUID(), folder = UUID(), open = UUID(), earlier = UUID(), moved = UUID(), hidden = UUID()
        var prefs = WindowPrefs(windows: [WindowSession(id: window, folders: FolderState(expandedFolders: [folder]))])
        var spring = SidebarSpring()
        spring.didOpen(folder, inSight: [moved, earlier])
        // Opened a second time under the same drag, it had no tab in sight.
        spring.didOpen(folder, inSight: [])
        let closing = spring.ended()
        #expect(closing == [SidebarSpring.Opened(folder: folder, inSight: [moved, earlier])])
        // `moved` was dragged out of it, and `open` is the tab the drag opened in it.
        for opened in closing { prefs.closeAgain(opened, in: window, tabGroup: false, openTab: open, tabsInside: [hidden, earlier, open]) }
        #expect(prefs.folders(in: window) == FolderState(peekedFolders: [folder: [earlier, open]]))
        prefs.closeAgain(.init(folder: folder, inSight: []), in: window, tabGroup: false, openTab: nil, tabsInside: [hidden])
        #expect(prefs.folders(in: window) == FolderState())
    }

    /// The window of the drag goes away before the drag ends; the same folder is open in another window.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aWindowThatIsGoneClosesNoFolderInAnother() {
        let folder = UUID(), group = UUID()
        let open = FolderState(expandedFolders: [folder])
        var prefs = WindowPrefs(windows: [WindowSession(id: UUID(), folders: open)])
        prefs.lastFolders = open
        let before = prefs
        prefs.closeAgain(.init(folder: folder, inSight: []), in: UUID(), tabGroup: false, openTab: nil, tabsInside: [])
        prefs.closeAgain(.init(folder: group, inSight: []), in: UUID(), tabGroup: true, openTab: nil, tabsInside: [])
        #expect(prefs == before)
    }
}
