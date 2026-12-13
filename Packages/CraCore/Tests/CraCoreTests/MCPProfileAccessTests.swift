import CraCore
import Foundation
import Testing

/// Settings ▸ AI ▸ Agents ▸ Profiles agents can access (Discussion #1183).
struct MCPProfileAccessTests {
    let work = UUID(uuidString: "D0000000-0000-0000-0000-0000000000B1")!
    let personal = UUID(uuidString: "D0000000-0000-0000-0000-0000000000B2")!
    let added = UUID(uuidString: "D0000000-0000-0000-0000-0000000000B3")!

    @Test func openerRequiresTwoListedTabsInOneAllowedProfile() {
        let child = UUID(), source = UUID()
        let all = MCPProfileAccess()
        let limited = MCPProfileAccess(allowed: [work.uuidString])
        let cases: [(MCPProfileAccess, UUID?, UUID?, Set<UUID>, Bool)] = [
            (all, nil, nil, [child, source], true),
            (limited, work, work, [child, source], true),
            (all, work, personal, [child, source], false),
            (all, nil, work, [child, source], false),
            (limited, personal, personal, [child, source], false),
            (all, nil, nil, [child], false),
            (all, nil, nil, [source], false)
        ]
        for (access, profile, origin, listed, expected) in cases {
            #expect(access.allowsOpener(source, profile: origin, of: child, profile: profile, listed: listed) == expected)
        }
        #expect(!all.allowsOpener(child, profile: nil, of: child, profile: nil, listed: [child]))
    }

    @Test func observedChildTabIdsReportsOnlyNewLiveAllowedChildrenInOrder() {
        let parent = UUID(), otherParent = UUID()
        let oldChild = UUID(), newChild1 = UUID(), newChild2 = UUID()
        let otherChild = UUID(), noOpener = UUID(), crossProfileChild = UUID(), hiddenOldChild = UUID()
        let all = MCPProfileAccess()
        let workOnly = MCPProfileAccess(allowed: [work.uuidString])

        let beforeAll: Set<UUID> = [parent, otherParent, oldChild, hiddenOldChild]
        let after: [MCPProfileAccess.ObservedTab] = [
            .init(id: oldChild, profile: work, opener: parent),
            .init(id: newChild1, profile: work, opener: parent),
            .init(id: otherChild, profile: work, opener: otherParent),
            .init(id: noOpener, profile: work, opener: nil),
            .init(id: crossProfileChild, profile: personal, opener: parent),
            .init(id: hiddenOldChild, profile: work, opener: parent),
            .init(id: newChild2, profile: work, opener: parent),
            .init(id: newChild1, profile: work, opener: parent),
            .init(id: parent, profile: work, opener: parent),
            .init(id: otherParent, profile: work, opener: nil)
        ]

        // Only new live children of `parent` in the same allowed profile are reported, deduplicated in sidebar order.
        #expect(workOnly.observedChildTabIds(of: parent, profile: work, beforeAllTabIDs: beforeAll, after: after)
                == [newChild1.uuidString, newChild2.uuidString])

        // Permission change mid-action: an old child hidden before must not look new after access expands.
        #expect(all.observedChildTabIds(of: parent, profile: work, beforeAllTabIDs: beforeAll, after: [
            .init(id: parent, profile: work, opener: nil),
            .init(id: hiddenOldChild, profile: work, opener: parent)
        ]).isEmpty)

        // Revoked permission at the end of the observation window omits new children.
        let personalOnly = MCPProfileAccess(allowed: [personal.uuidString])
        #expect(personalOnly.observedChildTabIds(of: parent, profile: work, beforeAllTabIDs: beforeAll, after: after).isEmpty)

        // A child closed before the end of the window (absent from `after`) is omitted.
        #expect(workOnly.observedChildTabIds(of: parent, profile: work, beforeAllTabIDs: beforeAll, after: [
            .init(id: parent, profile: work, opener: nil)
        ]).isEmpty)

        // Windowless or private parent (absent from `after` sidebar listing) reports nothing.
        let withoutParent = after.filter { $0.id != parent }
        #expect(workOnly.observedChildTabIds(of: parent, profile: work, beforeAllTabIDs: beforeAll, after: withoutParent).isEmpty)

        // Restored tab (live opener cleared to nil) is never reported even if its ID was absent before.
        let restored = UUID()
        #expect(all.observedChildTabIds(of: parent, profile: work, beforeAllTabIDs: beforeAll, after: [
            .init(id: parent, profile: work, opener: nil),
            .init(id: restored, profile: work, opener: nil)
        ]).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1361"))
    func aDamagedFieldElsewhereKeepsTheCheckedProfiles() {
        let inputs = [
            #"{"profiles":["default"],"allowsHistory":true,"agents":[{"id":"a|team:X","name":"A","via":"","allowed":true}]}"#,
            #"{"profiles":["default"],"allowsScripts":"yes"}"#,
            #"{"profiles":["default"],"approvesAgents":1}"#,
            #"{"profiles":["default"],"agents":{}}"#
        ]
        for (index, json) in inputs.enumerated() {
            let settings = MCPSettings.decode(Data(json.utf8))
            #expect(settings.profileAccess == MCPProfileAccess(allowed: ["default"]), "\(json)")
            if index == 0 { #expect(settings.allowsHistory) }
            if index == 1 { #expect(!settings.allowsScripts) }
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func allProfilesIsTheDefaultAndCoversProfilesAddedLater() {
        let access = MCPProfileAccess()
        #expect(!access.isLimited)
        #expect(access.allows(nil) && access.allows(work) && access.allows(added))
        // Every mcp.json from before the setting.
        #expect(MCPSettings.decode(Data(#"{"allowsHistory":true}"#.utf8)).profileAccess == access)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func uncheckingAllProfilesKeepsEveryProfileUntilOneIsUnchecked() {
        var access = MCPProfileAccess()
        access.setAll(false, profiles: [work, personal])
        #expect(access.isLimited)
        #expect(access.allows(nil) && access.allows(work) && access.allows(personal))
        access.set(personal, allowed: false)
        #expect(access.allows(work) && !access.allows(personal))
        // A profile made after the selection starts unchecked.
        #expect(!access.allows(added))
        access.set(added, allowed: true)
        #expect(access.allows(added))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func boxesChangeOnlyWhileAllProfilesIsUnchecked() {
        var access = MCPProfileAccess()
        access.set(work, allowed: false)
        #expect(access == MCPProfileAccess())
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func allProfilesRemembersTheSelectionItReplaced() {
        var access = MCPProfileAccess()
        access.setAll(false, profiles: [work, personal])
        access.set(personal, allowed: false)
        access.setAll(true, profiles: [work, personal])
        #expect(access.allows(personal) && access.allows(added))
        // Kept in mcp.json across launches.
        var settings = MCPSettings()
        settings.profileAccess = access
        access = MCPSettings.decode(settings.encoded()).profileAccess
        access.setAll(false, profiles: [work, personal, added])
        #expect(access.allows(nil) && access.allows(work))
        #expect(!access.allows(personal) && !access.allows(added))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func everyProfileCanBeUnchecked() {
        var access = MCPProfileAccess()
        access.setAll(false, profiles: [work])
        access.set(nil, allowed: false)
        access.set(work, allowed: false)
        #expect(!access.allowsAny(of: [nil, work]))
        var settings = MCPSettings()
        settings.profileAccess = access
        let saved = MCPSettings.decode(settings.encoded()).profileAccess
        #expect(saved.isLimited && !saved.allowsAny(of: [nil, work]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func aDamagedListOpensNoProfile() {
        for json in [#"{"profiles":null}"#, #"{"profiles":"default"}"#, #"{"profiles":[1,2]}"#] {
            let access = MCPSettings.decode(Data(json.utf8)).profileAccess
            #expect(access.isLimited && !access.allows(nil) && !access.allows(work), "\(json)")
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func historyShowsOnlyAllowedProfilesAndOldEntriesOnlyWithAllProfiles() {
        var access = MCPProfileAccess()
        #expect(access.allowsVisit(in: nil) && access.allowsVisit(in: [personal.uuidString]))
        access.setAll(false, profiles: [work, personal])
        access.set(personal, allowed: false)
        #expect(access.allowsVisit(in: ["default"]) && access.allowsVisit(in: [work.uuidString]))
        #expect(access.allowsVisit(in: [personal.uuidString, work.uuidString]))
        #expect(!access.allowsVisit(in: [personal.uuidString]))
        #expect(!access.allowsVisit(in: nil))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func anUnnamedSpaceIsTheOneInFrontIfAllowedElseTheFirstAllowed() {
        let spaces: [(id: Int, profile: UUID?)] = [(1, nil), (2, personal), (3, work)]
        var access = MCPProfileAccess()
        #expect(access.defaultSpace(focused: 2, spaces: spaces) == 2)
        access.setAll(false, profiles: [work, personal])
        access.set(personal, allowed: false)
        #expect(access.defaultSpace(focused: 2, spaces: spaces) == 1)
        #expect(access.spaces(spaces) == [1, 3])
        access.set(nil, allowed: false)
        #expect(access.defaultSpace(focused: 2, spaces: spaces) == 3)
        access.set(work, allowed: false)
        #expect(access.defaultSpace(focused: 2, spaces: spaces) == nil)
        #expect(access.spaces(spaces).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func notesStaySharedUntilProfilesAreLimited() {
        // All profiles: the shared folder, as before, unless the profile has its own file.
        #expect(MCPNotesLocation.of(profile: work, profileFileExists: false, limited: false) == .shared)
        #expect(MCPNotesLocation.of(profile: work, profileFileExists: true, limited: false) == .profile(work.uuidString))
        // Limited: always the profile's own; the shared notes can't say whose they were.
        #expect(MCPNotesLocation.of(profile: nil, profileFileExists: false, limited: true) == .profile("default"))
        #expect(MCPNotesLocation.shared.folder == nil && MCPNotesLocation.profile("default").folder == "default")
    }

    /// A clean windowless tab (tab_open clean=true) has no site notes: its folder isn't one of the user's
    /// profiles, and read as Default it reached Default's notes (or the shared ones) with Default closed to agents.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1362"))
    func aCleanTabHasNoSiteNotes() {
        let chromium = "/Users/me/Library/Application Support/Cra/Chromium"
        let clean = chromium + "/" + MCPCleanProfile.folderName(connection: UUID())
        for limited in [false, true] {
            #expect(MCPNotesLocation.forTab(profilePath: clean, profile: nil, profileFileExists: false, limited: limited) == nil)
            #expect(MCPNotesLocation.forTab(profilePath: clean + "/", profile: nil, profileFileExists: true, limited: limited) == nil)
        }
        // The user's own profiles keep their notes as before.
        #expect(MCPNotesLocation.forTab(profilePath: chromium + "/Default", profile: nil, profileFileExists: false, limited: true) == .profile("default"))
        #expect(MCPNotesLocation.forTab(profilePath: chromium + "/Profile 1", profile: work, profileFileExists: false, limited: false) == .shared)
        #expect(MCPNotesLocation.forTab(profilePath: nil, profile: work, profileFileExists: true, limited: false) == .profile(work.uuidString))
        #expect(MCPNotesLocation.forTab(profilePath: chromium + "/Agent Clean not-a-uuid", profile: nil, profileFileExists: false, limited: true) == .profile("default"))
    }

    /// mcp.json keys profiles as history does, so a visit's profiles and the checked ones compare.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func profilesAreKeyedAsHistoryKeysThem() {
        #expect(MCPProfileAccess.key(nil) == CommandBarProfileScope.key(nil))
        #expect(MCPProfileAccess.key(work) == CommandBarProfileScope.key(work))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1183"))
    func claudeInChromePausesWhileProfilesAreLimited() {
        var access = MCPProfileAccess()
        #expect(access.allowsClaudeInChrome(localAgentsOn: true))
        #expect(!access.allowsClaudeInChrome(localAgentsOn: false))
        access.setAll(false, profiles: [])
        #expect(!access.allowsClaudeInChrome(localAgentsOn: true))
    }
}
