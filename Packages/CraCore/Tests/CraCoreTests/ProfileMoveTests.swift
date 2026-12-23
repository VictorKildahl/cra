import Testing
@testable import CraCore

/// Arc asks before a tab moves to a space on another profile (#2320, item 02).
struct ProfileMoveTests {
    private func tab(_ profile: String?, container: Bool = false) -> ProfileMove.Tab { .init(profile: profile, inContainer: container) }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func anotherProfileAsks() {
        #expect(ProfileMove.question(moving: [tab(nil)], to: "Work", on: "Profile 2") == ProfileMove(space: "Work", several: false))
        #expect(ProfileMove.question(moving: [tab("Profile 2")], to: "Home", on: nil) == ProfileMove(space: "Home", several: false))
        // One of them is enough.
        #expect(ProfileMove.question(moving: [tab(nil), tab("Profile 2")], to: "Work", on: "Profile 2") == ProfileMove(space: "Work", several: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func pagesThatStayInTheirProfileMoveUnasked() {
        #expect(ProfileMove.question(moving: [tab(nil)], to: "Work", on: nil) == nil)
        #expect(ProfileMove.question(moving: [tab("Profile 2")], to: "Work", on: "Profile 2") == nil)
        // A container's tab keeps its container, and that has a question of its own.
        #expect(ProfileMove.question(moving: [tab("Container", container: true)], to: "Work", on: "Profile 2") == nil)
        #expect(ProfileMove.question(moving: [], to: "Work", on: "Profile 2") == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func theWordsAreArcs() {
        let one = ProfileMove(space: "Space 1", several: false)
        #expect(one.title == "Move tab to Space 1?")
        #expect(one.message == "Space 1 is using a different Profile, so you might get logged out or lose your progress in this tab.\n\nThis can’t be undone!")
        #expect(one.confirm == "Move it")
        let some = ProfileMove(space: "Space 1", several: true)
        #expect(some.title == "Move tabs to Space 1?" && some.confirm == "Move them")
        #expect(some.message.contains("in these tabs."))
    }
}
