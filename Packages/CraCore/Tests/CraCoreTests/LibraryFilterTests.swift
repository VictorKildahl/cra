import CraCore
import Foundation
import Testing

/// Arc's Filter chips on Archived Tabs and Downloads.
struct LibraryFilterTests {
    static let space = UUID(), other = UUID()

    static func entry(_ reason: ArchiveReason, space: UUID?, little: Bool = false) -> ArchivedItem {
        ArchivedItem(archivedAt: Date(), reason: reason, sourceSpaceID: space, wasPinned: false,
                     item: SidebarItem(id: UUID(), parentID: nil, title: nil, children: [], isUnread: false, createdAt: Date(), data: .tab(TabData(url: "https://example.com"))), fromLittleWindow: little)
    }

    @Test func nothingPickedShowsAll() {
        #expect(ArchiveFilter().shows(Self.entry(.auto, space: Self.space)))
    }

    @Test func howItClosed() {
        var f = ArchiveFilter()
        f.closed = [.auto]
        #expect(f.shows(Self.entry(.auto, space: nil)))
        #expect(!f.shows(Self.entry(.manual, space: nil)))
        #expect(!f.shows(Self.entry(.clear, space: nil)), "a Clear is by hand")
        f.closed = [.auto, .manual]
        #expect(f.shows(Self.entry(.clear, space: nil)))
    }

    @Test func whereItWasNarrowsHowItClosed() {
        var f = ArchiveFilter()
        f.places = [.space(Self.space), .littleWindow]
        #expect(f.shows(Self.entry(.manual, space: Self.space)))
        #expect(f.shows(Self.entry(.manual, space: nil, little: true)))
        #expect(!f.shows(Self.entry(.manual, space: Self.other)))
        f.closed = [.auto]
        #expect(!f.shows(Self.entry(.manual, space: Self.space)))
    }

    /// Arc's "How was the tab closed?" is one choice: Auto-Closed after Manually Closed takes its place, and the
    /// place picked stays (giladgd, #2320). Cra kept both reasons picked, which shows every archived tab again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aReasonPickedReplacesTheOtherAndKeepsThePlace() {
        var f = ArchiveFilter()
        f.toggle(.littleWindow)
        f.pick(.manual)
        #expect(f.closed == [.manual])
        f.pick(.auto)
        #expect(f.closed == [.auto])
        #expect(f.places == [.littleWindow])
        #expect(!f.shows(Self.entry(.manual, space: nil, little: true)))
        f.pick(.auto)
        #expect(f.closed.isEmpty, "the picked reason clicked again lets go of it")
        f.toggle(.space(Self.space))
        #expect(f.places == [.littleWindow, .space(Self.space)], "places still widen each other")
        f.toggle(.littleWindow)
        #expect(f.places == [.space(Self.space)])
    }

    @Test func downloadsByProfile() {
        var f = DownloadFilter()
        #expect(f.shows(profile: "Profile 2"))
        f.profiles = [""]
        #expect(f.shows(profile: nil))
        #expect(!f.shows(profile: "Profile 2"))
    }
}

@Test func libraryFilterButtonsFitTranslatedLabelsWithinTheRow() {
    #expect(LibraryFilterButton.filter.width(labelWidth: 32, availableWidth: 286) == 73)
    #expect(LibraryFilterButton.done.width(labelWidth: 32, availableWidth: 284) == 59)
    #expect(LibraryFilterButton.filter.width(labelWidth: 41.5, availableWidth: 286) == 81)
    #expect(LibraryFilterButton.done.width(labelWidth: 48, availableWidth: 284) == 72)
    #expect(LibraryFilterButton.filter.width(labelWidth: 200, availableWidth: 286) == 120)
    #expect(LibraryFilterButton.filter.width(labelWidth: 200, availableWidth: 189) == 94)
    #expect(LibraryFilterButton.done.width(labelWidth: 200, availableWidth: 400) == 120)
}
