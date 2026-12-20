import CraCore
import Foundation
import Testing

/// Containers per space (Discussion #1749); since #2012 (Victor 19 Dec 2026) each profile has its own, where way 3 (16 Dec)
/// gave containers to spaces on Default only.
struct SpaceContainerRuleTests {
    let profile = UUID()
    let work = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func onlySpacesOnDefaultOfferContainers() {
        #expect(SpaceContainerRule.offers(spaceProfile: nil, incognito: false))
        // Since #2012 a space on a profile offers its profile's containers too.
        #expect(SpaceContainerRule.offers(spaceProfile: profile, incognito: false))
        // Incognito keeps its own off-the-record profile, whatever its space names.
        #expect(!SpaceContainerRule.offers(spaceProfile: nil, incognito: true))
    }

    /// Macstein23 on Discord, 18 Dec 2026: in a space on a profile the menu showed no Move to Container, so containers
    /// looked broken there. Since #2012 the row is there, with the profile's containers and New Container.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func aProfileSpaceDimsMoveToContainerAndSaysWhy() {
        #expect(SpaceContainerRule.menuRow(spaceProfile: nil, incognito: false) == .offered)
        #expect(SpaceContainerRule.menuRow(spaceProfile: profile, incognito: false) == .offered)
        // Incognito has no containers to point to: no row.
        #expect(SpaceContainerRule.menuRow(spaceProfile: nil, incognito: true) == .hidden)
        #expect(SpaceContainerRule.menuRow(spaceProfile: profile, incognito: true) == .hidden)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func aTabInAProfileSpaceTakesItsProfile() {
        // A link from a Work tab stays in Work in a space on Default…
        #expect(SpaceContainerRule.kept(work, spaceProfile: nil) == work)
        // …and takes the profile of a profile space it lands in (Air Traffic Control, a drag, Move to).
        #expect(SpaceContainerRule.kept(work, spaceProfile: profile) == nil)
        #expect(SpaceContainerRule.kept(nil, spaceProfile: nil) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func aTabMovedIntoAProfileSpaceAsksUnlessRouted() {
        // A drag or Move to into a profile space asks (Victor 16 Dec 2026); the tab keeps Work until it is answered.
        #expect(SpaceContainerRule.arrival(container: work, spaceProfile: profile, routed: false) == .asks)
        // Air Traffic Control's link takes the space's profile, unasked, as Toni asked.
        #expect(SpaceContainerRule.arrival(container: work, spaceProfile: profile, routed: true) == .takesProfile)
        // A space on Default keeps it, and a tab in no container has nothing to ask about.
        #expect(SpaceContainerRule.arrival(container: work, spaceProfile: nil, routed: false) == .keeps)
        #expect(SpaceContainerRule.arrival(container: work, spaceProfile: nil, routed: true) == .keeps)
        #expect(SpaceContainerRule.arrival(container: nil, spaceProfile: profile, routed: false) == .keeps)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func containerLinksLandInASpaceOnDefault() {
        let a = UUID(), b = UUID(), c = UUID()
        let spaces: [(id: UUID, profile: UUID?)] = [(a, profile), (b, nil), (c, nil)]
        // The window's own space when it is on Default.
        #expect(SpaceContainerRule.spaceForContainerTab(focused: c, spaces: spaces) == c)
        // From a profile space: the first on Default in the sidebar's order.
        #expect(SpaceContainerRule.spaceForContainerTab(focused: a, spaces: spaces) == b)
        // Every space on a profile: none, so one is made.
        #expect(SpaceContainerRule.spaceForContainerTab(focused: a, spaces: [(a, profile), (b, UUID())]) == nil)
        #expect(SpaceContainerRule.newSpaceTitle == "Containers")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func aProfileSpaceWithContainerTabsAsksOnce() {
        // Tabs in another profile's containers (Default's, from 1.0, in a space on a profile) ask (#2012).
        #expect(SpaceContainerRule.asks(incognito: false, otherProfileTabs: 2, asked: false))
        // Asked already this session (the sheet was closed unanswered): not again until the next launch.
        #expect(!SpaceContainerRule.asks(incognito: false, otherProfileTabs: 2, asked: true))
        // Answered: no such tabs are left, so it never comes back; a space's own profile's containers ask nothing.
        #expect(!SpaceContainerRule.asks(incognito: false, otherProfileTabs: 0, asked: false))
        // Incognito has none.
        #expect(!SpaceContainerRule.asks(incognito: true, otherProfileTabs: 3, asked: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func theQuestionNamesBothWays() {
        let q = SpaceContainerRule.question(space: "Work", profile: "Acme", containerProfile: "Default", tabs: 2, target: "Home")
        #expect(q.title == "Containers Belong to a Profile")
        #expect(q.move == "Move to a space on Default")
        #expect(q.keep == "Keep in Work")
        #expect(q.message == "2 tabs in “Work” are in containers of Default, but “Work” uses the Acme profile. Move them to “Home”, a space "
            + "on Default, to keep their containers and sign-ins, or keep them here: they leave their containers and load again with Acme’s sign-ins.")
        let one = SpaceContainerRule.question(space: "Work", profile: "Acme", containerProfile: "Default", tabs: 1, target: nil)
        #expect(one.message == "1 tab in “Work” is in a container of Default, but “Work” uses the Acme profile. Move it to a new space on Default "
            + "to keep its container and sign-ins, or keep it here: it leaves its container and loads again with Acme’s sign-ins.")
    }

    // Discussion #1749 (YamauchiT, Victor 17 Dec 2026): each space on Default may pick a default container.

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func aFreshTabOpensInTheSpacesDefaultContainer() {
        // ⌘T, the command bar, a link from another app: the space's container.
        #expect(SpaceContainerRule.newTab(inherited: nil, fresh: true, spaceDefault: work) == work)
        // No default: none, as before.
        #expect(SpaceContainerRule.newTab(inherited: nil, fresh: true, spaceDefault: nil) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func aTabOpenedFromAnotherKeepsItsContainer() {
        let personal = UUID()
        // A link from a Personal tab in a space whose default is Work stays in Personal.
        #expect(SpaceContainerRule.newTab(inherited: personal, fresh: false, spaceDefault: work) == personal)
        // A link from a tab moved out of the default stays out: the opener's none, not the space's Work.
        #expect(SpaceContainerRule.newTab(inherited: nil, fresh: false, spaceDefault: work) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func onlyASpaceOnDefaultHasADefaultContainer() {
        let containers = TabContainer.starters()
        let starter = containers[1].id
        #expect(SpaceContainerRule.defaultContainer(starter, spaceProfile: nil, incognito: false, in: containers) == starter)
        // A space on a profile keeps the profile's sign-ins (way 3); incognito its off-the-record profile.
        #expect(SpaceContainerRule.defaultContainer(starter, spaceProfile: profile, incognito: false, in: containers) == nil)
        #expect(SpaceContainerRule.defaultContainer(starter, spaceProfile: nil, incognito: true, in: containers) == nil)
        // A removed container leaves the space with none.
        #expect(SpaceContainerRule.defaultContainer(starter, spaceProfile: nil, incognito: false,
                                                    in: TabContainerRule.removing(starter, from: containers)) == nil)
        #expect(SpaceContainerRule.defaultContainer(nil, spaceProfile: nil, incognito: false, in: containers) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func aSpaceKeepsItsDefaultContainerInSidebarJSON() throws {
        var space = Space(id: UUID(), title: "Work", emoji: "💼", theme: SpaceTheme.firstSpace, favoritesContainerID: UUID(),
                          pinnedContainerID: UUID(), todayContainerID: UUID(), createdAt: Date(timeIntervalSince1970: 0))
        // Untouched, the file is as older Cras wrote it.
        #expect(!String(decoding: try JSONEncoder().encode(space), as: UTF8.self).contains("defaultContainerID"))
        space.defaultContainerID = work
        let back = try JSONDecoder().decode(Space.self, from: try JSONEncoder().encode(space))
        #expect(back.defaultContainerID == work)
    }

    /// buldezir, #2047: a switch turns tab containers off, so they don't fill the menus. Off, no space offers them, a tab's
    /// menu has no Move to Container (dimmed or not) and a space's default container isn't used; a tab still in a
    /// container keeps the row, to be taken out of it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2047"))
    func turnedOffContainersLeaveTheMenus() {
        #expect(!SpaceContainerRule.offers(spaceProfile: nil, incognito: false, enabled: false))
        #expect(SpaceContainerRule.offers(spaceProfile: nil, incognito: false, enabled: true))
        #expect(SpaceContainerRule.menuRow(spaceProfile: nil, incognito: false, enabled: false) == .hidden)
        #expect(SpaceContainerRule.menuRow(spaceProfile: profile, incognito: false, enabled: false) == .hidden)
        #expect(SpaceContainerRule.menuRow(spaceProfile: nil, incognito: false, enabled: false, inContainer: true) == .offered)
        #expect(SpaceContainerRule.menuRow(spaceProfile: nil, incognito: true, enabled: false, inContainer: true) == .hidden)
        // On, as since 1.0, nothing changes.
        #expect(SpaceContainerRule.menuRow(spaceProfile: nil, incognito: false) == .offered)
        // A space on a profile offers its profile's containers since #2012 (Victor 19 Dec 2026), no longer a dimmed row.
        #expect(SpaceContainerRule.menuRow(spaceProfile: profile, incognito: false) == .offered)
        let containers = TabContainer.starters()
        let first = containers[0].id
        #expect(SpaceContainerRule.defaultContainer(first, spaceProfile: nil, incognito: false, in: containers) == first)
        #expect(SpaceContainerRule.defaultContainer(first, spaceProfile: nil, incognito: false, in: containers, enabled: false) == nil)
    }

    /// The switch is on unless turned off: a settings.json from before it has it on, and turned off it comes back off.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2047"))
    func theSwitchIsOnUntilTurnedOff() throws {
        let before = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(before.tabContainersEnabled)
        var off = AppSettings()
        off.tabContainersEnabled = false
        let back = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(off))
        #expect(!back.tabContainersEnabled)
    }
}

/// Each profile has its own containers (GitHub #2012, hightechdad23, Victor 19 Dec 2026).
struct ProfileContainerTests {
    let acme = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2012"))
    func aSpaceListsItsProfilesContainers() {
        let client = TabContainer(name: "Client", color: .purple, profileID: acme)
        let all = TabContainer.starters() + [client]
        #expect(SpaceContainerRule.containers(forProfile: nil, in: all).map(\.name) == ["Personal", "Work", "Banking", "Shopping"])
        #expect(SpaceContainerRule.containers(forProfile: acme, in: all) == [client])
        #expect(SpaceContainerRule.containers(forProfile: UUID(), in: all).isEmpty)
        // A space on Acme may make Client its default, not Default's Work; a Default space the other way round.
        let work = all[1].id
        #expect(SpaceContainerRule.defaultContainer(client.id, spaceProfile: acme, incognito: false, in: all) == client.id)
        #expect(SpaceContainerRule.defaultContainer(work, spaceProfile: acme, incognito: false, in: all) == nil)
        #expect(SpaceContainerRule.defaultContainer(client.id, spaceProfile: nil, incognito: false, in: all) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2012"))
    func aTabKeepsAContainerOnlyInItsProfilesSpaces() {
        let client = UUID()
        #expect(SpaceContainerRule.kept(client, spaceProfile: acme, containerProfile: acme) == client)
        #expect(SpaceContainerRule.kept(client, spaceProfile: nil, containerProfile: acme) == nil)
        #expect(SpaceContainerRule.arrival(container: client, spaceProfile: acme, routed: false, containerProfile: acme) == .keeps)
        #expect(SpaceContainerRule.arrival(container: client, spaceProfile: nil, routed: false, containerProfile: acme) == .asks)
        #expect(SpaceContainerRule.arrival(container: client, spaceProfile: nil, routed: true, containerProfile: acme) == .takesProfile)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2012"))
    func aContainerLinkLandsInASpaceOnItsProfile() {
        let home = UUID(), side = UUID(), other = UUID()
        let spaces: [(id: UUID, profile: UUID?)] = [(home, nil), (side, acme), (other, UUID())]
        #expect(SpaceContainerRule.spaceForContainerTab(focused: home, spaces: spaces, containerProfile: acme) == side)
        #expect(SpaceContainerRule.spaceForContainerTab(focused: side, spaces: spaces, containerProfile: acme) == side)
        #expect(SpaceContainerRule.spaceForContainerTab(focused: side, spaces: spaces, containerProfile: nil) == home)
        #expect(SpaceContainerRule.spaceForContainerTab(focused: home, spaces: [(home, nil)], containerProfile: acme) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2012"))
    func aContainersProfileIsKeptAndAnOlderFileReadsAsDefaults() throws {
        let client = TabContainer(name: "Client", color: .purple, profileID: acme)
        let back = try JSONDecoder().decode(TabContainer.self, from: JSONEncoder().encode(client))
        #expect(back.profileID == acme)
        // Default's leaves the key out, so sidebar.json reads as older Cras wrote it.
        let work = TabContainer.starters()[1]
        #expect(!String(decoding: try JSONEncoder().encode(work), as: UTF8.self).contains("profileID"))
        let old = try JSONDecoder().decode(TabContainer.self, from: Data(#"{"id":"C0A7A1E5-0000-4000-8000-000000000002","name":"Work","color":"orange"}"#.utf8))
        #expect(old.profileID == nil)
    }
}
