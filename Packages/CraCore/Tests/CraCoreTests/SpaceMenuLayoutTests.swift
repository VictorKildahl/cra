import CraCore
import Testing

/// The space menu: one menu for the header, the Library's cards and the dock's icons (#339).
struct SpaceMenuLayoutTests {
    /// Arc 1.172.2's menu on a dock icon is the header's, item for item: no Edit Space…, Move
    /// Left or Move Right.
    @Test(.bug("https://github.com/crabrowser/cra/issues/339"))
    func dockShowsArcsWholeSpaceMenu() {
        #expect(SpaceMenuLayout.sections(spaceCount: 3) == [
            [.changeIcon, .rename, .editTheme, .setProfile, .searchEngine],
            [.newFolder, .liveFolders],
            [.lock],
            [.export],
            [.manageSpaces],
            [.delete],
        ])
        // With one space Arc adds Hide Space Header after Manage Spaces….
        #expect(SpaceMenuLayout.sections(spaceCount: 1)[4] == [.manageSpaces, .hideSpaceHeader])
    }

    /// An incognito window's space menu leaves out what an incognito space can't do, as Spaces ▸
    /// Change Profile, Delete Space and Manage Spaces… are off in its window: its pages load in
    /// one off-the-record context whatever profile it names, its tabs never move into a saved
    /// space (Export), and live folders aren't made there (#413).
    @Test(.bug("https://github.com/crabrowser/cra/issues/413"))
    func incognitoSpaceOffersNoProfile() {
        for count in [1, 3] {
            #expect(SpaceMenuLayout.sections(spaceCount: count, incognito: true) == [
                [.changeIcon, .rename, .editTheme, .searchEngine],
                [.newFolder],
            ])
        }
    }

    /// Arc 1.176.0 opens the header's menu from the sidebar's empty part too (captured 30 Nov 2026). With one
    /// space and its header hidden that is the only way to it: Show Space Header takes Hide Space Header's place,
    /// and Change Space Icon… goes, with no icon on screen for its popover to point at. Rename Space… stays: from
    /// there it opens a dialog, which needs no header.
    @Test func hiddenHeaderMenuOffersTheHeaderBack() {
        #expect(SpaceMenuLayout.sections(spaceCount: 1, headerHidden: true) == [
            [.rename, .editTheme, .setProfile, .searchEngine],
            [.newFolder, .liveFolders],
            [.lock],
            [.export],
            [.manageSpaces, .showSpaceHeader],
            [.delete],
        ])
        #expect(SpaceMenuLayout.sections(spaceCount: 1, headerHidden: false) == SpaceMenuLayout.sections(spaceCount: 1))
    }

    /// Settings ▸ Tabs ▸ Space header off hides the header with any number of spaces, and Show Space Header, which
    /// turns the switch back on, is offered with three spaces as with one, wherever the menu opens.
    @Test func spaceHeaderSwitchOffOffersTheHeaderBackWithAnyNumberOfSpaces() {
        #expect(SpaceMenuLayout.sections(spaceCount: 3, headerHidden: true) == [
            [.rename, .editTheme, .setProfile, .searchEngine],
            [.newFolder, .liveFolders],
            [.lock],
            [.export],
            [.manageSpaces, .showSpaceHeader],
            [.delete],
        ])
        #expect(SpaceMenuLayout.sections(spaceCount: 3, headerHidden: true, from: .dock)[4] == [.manageSpaces, .showSpaceHeader])
        #expect(SpaceMenuLayout.sections(spaceCount: 3, headerHidden: true, from: .library)[4] == [.showSpaceHeader])
    }

    /// With the header hidden, Change Space Icon… goes only where no icon is on screen for its popover to point at:
    /// the list's empty part and the top bar. The dock's icon and a Library card's are on screen, so they keep it.
    @Test func changeSpaceIconStaysWhereAnIconIsOnScreen() {
        for count in [1, 3] {
            #expect(SpaceMenuLayout.sections(spaceCount: count, headerHidden: true)[0].first == .rename, "\(count)")
            for origin: SpaceMenuLayout.Origin in [.dock, .library] {
                #expect(SpaceMenuLayout.sections(spaceCount: count, headerHidden: true, from: origin)[0]
                        == [.changeIcon, .rename, .editTheme, .setProfile, .searchEngine], "\(origin) \(count)")
            }
        }
    }

    /// Arc 1.176.0's card menu in the Spaces manager (Library ▸ Spaces, 30 Nov 2026) is the header's without Manage
    /// Spaces…, the page it is already on, and without the separator only that row needs: Export, a separator, Delete
    /// Space. With one space, Hide Space Header keeps its group.
    @Test func spacesManagerCardLeavesOutManageSpaces() {
        #expect(SpaceMenuLayout.sections(spaceCount: 3, from: .library) == [
            [.changeIcon, .rename, .editTheme, .setProfile, .searchEngine],
            [.newFolder, .liveFolders],
            [.lock],
            [.export],
            [.delete],
        ])
        #expect(SpaceMenuLayout.sections(spaceCount: 1, from: .library) == [
            [.changeIcon, .rename, .editTheme, .setProfile, .searchEngine],
            [.newFolder, .liveFolders],
            [.lock],
            [.export],
            [.hideSpaceHeader],
            [.delete],
        ])
        #expect(SpaceMenuLayout.sections(spaceCount: 1, headerHidden: true, from: .library)[4] == [.showSpaceHeader])
    }

    /// Everywhere else Manage Spaces… stays: the header's •••, the list under its rows and the top bar (`.header`),
    /// and the dock.
    @Test func manageSpacesStaysOutsideTheSpacesManager() {
        for origin: SpaceMenuLayout.Origin in [.header, .dock] {
            for count in [1, 3] {
                let sections = SpaceMenuLayout.sections(spaceCount: count, from: origin)
                #expect(sections == SpaceMenuLayout.sections(spaceCount: count), "\(origin) \(count)")
                #expect(sections[4].first == .manageSpaces, "\(origin) \(count)")
            }
            #expect(SpaceMenuLayout.sections(spaceCount: 1, headerHidden: true, from: origin)[4] == [.manageSpaces, .showSpaceHeader],
                    "\(origin)")
        }
    }

    /// From the dock on another space, Edit Theme Color…, Rename Space… and New Folder open that
    /// space first; Change Space Icon… points at the icon and the open space stays open.
    @Test(.bug("https://github.com/crabrowser/cra/issues/339"))
    func dockOpensTheSpaceForItsListAndHeader() {
        let switching: [SpaceMenuLayout.Item] = [.rename, .editTheme, .newFolder]
        for item in SpaceMenuLayout.sections(spaceCount: 1).flatMap({ $0 }) {
            #expect(SpaceMenuLayout.opensSpaceFirst(item, from: .dock, spaceIsOpen: false) == switching.contains(item), "\(item)")
            #expect(!SpaceMenuLayout.opensSpaceFirst(item, from: .dock, spaceIsOpen: true), "\(item)")
            #expect(!SpaceMenuLayout.opensSpaceFirst(item, from: .header, spaceIsOpen: false), "\(item)")
            #expect(!SpaceMenuLayout.opensSpaceFirst(item, from: .library, spaceIsOpen: false), "\(item)")
        }
    }

    /// Discussion #1749: a space on Default picks its default container from its menu, right after Set Profile; a space
    /// on a profile, or with no containers left, has no such row.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1749"))
    func aSpaceOnDefaultOffersADefaultContainer() {
        #expect(SpaceMenuLayout.sections(spaceCount: 3, containers: true)[0]
            == [.changeIcon, .rename, .editTheme, .setProfile, .defaultContainer, .searchEngine])
        #expect(!SpaceMenuLayout.sections(spaceCount: 3)[0].contains(.defaultContainer))
        #expect(!SpaceMenuLayout.sections(spaceCount: 3, incognito: true, containers: true).joined().contains(.defaultContainer))
    }

    /// Discussion #929: a space with a lock that is open now offers Lock Space Now and Remove Space Lock in Lock Space's place.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929"))
    func anOpenSpaceWithALockOffersToLockItNow() {
        #expect(SpaceMenuLayout.sections(spaceCount: 3)[2] == [.lock])
        #expect(SpaceMenuLayout.sections(spaceCount: 3, lock: .open)[2] == [.lockNow, .removeLock])
        #expect(!SpaceMenuLayout.sections(spaceCount: 3, incognito: true).joined().contains(.lock))
    }

    /// While it is locked nothing in its menu shows, moves or archives its tabs, from wherever the menu opens.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929"))
    func aLockedSpacesMenuKeepsItsTabsIn() {
        for origin: SpaceMenuLayout.Origin in [.header, .dock, .library] {
            let items = SpaceMenuLayout.sections(spaceCount: 3, from: origin, containers: true, lock: .locked).flatMap { $0 }
            #expect(items == [.changeIcon, .rename, .editTheme, .unlock, .removeLock] + (origin == .library ? [] : [.manageSpaces]))
        }
        #expect(SpaceMenuLayout.sections(spaceCount: 1, headerHidden: true, lock: .locked)
            == [[.rename, .editTheme], [.unlock, .removeLock], [.manageSpaces, .showSpaceHeader]])
    }
}
