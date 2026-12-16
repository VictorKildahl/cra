import CraCore
import Foundation
import Testing

/// Each space uses a profile or containers, never both (Discussion #1749, way 3, Victor 16 Dec 2026).
struct SpaceContainerRuleTests {
    let profile = UUID()
    let work = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func onlySpacesOnDefaultOfferContainers() {
        #expect(SpaceContainerRule.offers(spaceProfile: nil, incognito: false))
        // A space on a profile shows none, as in Arc.
        #expect(!SpaceContainerRule.offers(spaceProfile: profile, incognito: false))
        // Incognito keeps its own off-the-record profile, whatever its space names.
        #expect(!SpaceContainerRule.offers(spaceProfile: nil, incognito: true))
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
        #expect(SpaceContainerRule.asks(spaceProfile: profile, incognito: false, containerTabs: 2, asked: false))
        // Asked already this session (the sheet was closed unanswered): not again until the next launch.
        #expect(!SpaceContainerRule.asks(spaceProfile: profile, incognito: false, containerTabs: 2, asked: true))
        // Answered: no container tabs are left, so it never comes back.
        #expect(!SpaceContainerRule.asks(spaceProfile: profile, incognito: false, containerTabs: 0, asked: false))
        // A Default space keeps its containers without a word; incognito has none.
        #expect(!SpaceContainerRule.asks(spaceProfile: nil, incognito: false, containerTabs: 3, asked: false))
        #expect(!SpaceContainerRule.asks(spaceProfile: profile, incognito: true, containerTabs: 3, asked: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1749"))
    func theQuestionNamesBothWays() {
        let q = SpaceContainerRule.question(space: "Work", profile: "Acme", tabs: 2, target: "Home")
        #expect(q.title == "Containers Work in Spaces on Default")
        #expect(q.move == "Move to a space on Default")
        #expect(q.keep == "Keep in Work")
        #expect(q.message == "2 tabs in “Work” are in containers, but “Work” uses the Acme profile. Move them to “Home”, a space "
            + "on Default, to keep their containers and sign-ins, or keep them here: they leave their containers and load again with Acme’s sign-ins.")
        let one = SpaceContainerRule.question(space: "Work", profile: "Acme", tabs: 1, target: nil)
        #expect(one.message == "1 tab in “Work” is in a container, but “Work” uses the Acme profile. Move it to a new space on Default "
            + "to keep its container and sign-ins, or keep it here: it leaves its container and loads again with Acme’s sign-ins.")
    }
}
