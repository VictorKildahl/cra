import CraCore
import Foundation
import Testing

/// Arc's choice per shortcut of who gets its keys, Cra or the page (GitHub #374).
struct ShortcutPriorityTests {
    static let command = KeyChord.Modifiers.command.rawValue

    /// keybindings.json stores Arc's own values, and the pop-up shows Arc's names and lines with Cra for Arc.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func arcsValuesNamesAndWording() {
        #expect(ShortcutPriority.allCases.map(\.rawValue) == ["overrideWebView", "promptAfterConsumedByWebView", "low"])
        #expect(ShortcutPriority.allCases.map(\.title) == ["Prefer Cra", "Use Both", "Prefer Websites"])
        #expect(ShortcutPriority.preferCra.subtitle == "When shortcuts conflict, Cra wins.")
        #expect(ShortcutPriority.useBoth.subtitle
            == "Press this shortcut once to use the website’s shortcut. Press it twice to use Cra’s shortcut.")
        #expect(ShortcutPriority.preferWebsites.subtitle == "When shortcuts conflict, the website wins.")
    }

    /// Prefer Cra takes the key before the page sees it; Prefer Websites never does (the page gets it,
    /// and Cra only what it leaves); Use Both only the repeat of a press the page kept.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func whoTakesTheKeyBeforeThePage() {
        #expect(ShortcutPriority.preferCra.takesBeforePage())
        #expect(ShortcutPriority.preferCra.takesBeforePage(repeatOffered: true))
        #expect(!ShortcutPriority.preferWebsites.takesBeforePage())
        #expect(!ShortcutPriority.preferWebsites.takesBeforePage(repeatOffered: true))
        #expect(!ShortcutPriority.useBoth.takesBeforePage())
        #expect(ShortcutPriority.useBoth.takesBeforePage(repeatOffered: true))
    }

    /// Until the user picks, an action Arc has starts at Arc's priority (#2135); Cra's own keep what they did
    /// before the choice: the reserved ones prefer Cra, everything else prefers websites.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"), arguments: [
        ("newTab", ShortcutPriority.preferCra), ("closeTab", .preferCra), ("editURL", .preferCra), ("toggleSidebar", .useBoth),
        ("item1", .preferWebsites), ("item9", .preferWebsites), ("space3", .preferWebsites), ("moveTabToSpace9", .preferCra),
        ("nextSpace", .preferWebsites), ("find", .preferWebsites), ("reload", .preferWebsites), ("goBack", .preferWebsites),
        ("pinTab", .useBoth), ("item10", .preferWebsites), ("someFutureAction", .preferWebsites),
    ])
    func defaultsAreTodaysBehaviour(action: String, priority: ShortcutPriority) {
        #expect(ShortcutPriority.defaultPriority(for: action) == priority)
    }

    /// Each shortcut starts where Arc 1.178's Settings ▸ Shortcuts has it, read row by row in Arc on 19 Dec 2026
    /// (GitHub #2135). Go Back and Forward stay Prefer Websites: Cra gives an action one priority, and Arc's
    /// alternate keys (⌘← and ⌘→, which move the caret in a text field) prefer websites.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2135"), arguments: [
        // Use Both in Arc
        ("toggleSidebar", ShortcutPriority.useBoth), ("toggleToolbar", .useBoth), ("addSplitView", .useBoth),
        ("closeSplitPane", .useBoth), ("devTools", .useBoth), ("inspectElement", .useBoth), ("pinTab", .useBoth),
        ("print", .useBoth), ("viewSource", .useBoth), ("joinNextMeeting", .useBoth), ("toggleDeveloperMode", .useBoth),
        ("revealTab", .useBoth),
        // Prefer Arc in Arc
        ("newTab", .preferCra), ("newWindow", .preferCra), ("newIncognitoWindow", .preferCra), ("newLittleWindow", .preferCra),
        ("closeTab", .preferCra), ("closeWindow", .preferCra), ("reopenClosedTab", .preferCra), ("editURL", .preferCra),
        ("nextTab", .preferCra), ("previousTab", .preferCra), ("recentTab", .preferCra), ("recentTabBackward", .preferCra),
        ("copyURL", .preferCra), ("copyURLMarkdown", .preferCra), ("copyURLQuote", .preferCra),
        // Prefer Websites in Arc
        ("item1", .preferWebsites), ("item8", .preferWebsites), ("item9", .preferWebsites), ("space1", .preferWebsites),
        ("space9", .preferWebsites), ("nextSpace", .preferWebsites), ("previousSpace", .preferWebsites),
        ("settings", .preferWebsites), ("newBlankWindow", .preferWebsites), ("jsConsole", .preferWebsites),
        ("openLibrary", .preferWebsites), ("clearToday", .preferWebsites), ("viewArchive", .preferWebsites),
        ("find", .preferWebsites), ("reload", .preferWebsites), ("zoomIn", .preferWebsites), ("splitPane1", .preferWebsites),
        ("goBack", .preferWebsites), ("goForward", .preferWebsites),
    ])
    func defaultsAreArcs(action: String, priority: ShortcutPriority) {
        #expect(ShortcutPriority.defaultPriority(for: action) == priority)
    }

    /// Copy URL is Cra's first, like Arc's: Google Docs takes ⇧⌘C for its word count.
    @Test(.bug("https://github.com/crabrowser/cra/issues/194"))
    func copyURLPrefersCra() {
        #expect(ShortcutPriority.defaultPriority(for: "copyURL") == .preferCra)
        #expect(ShortcutPriority.defaultPriority(for: "copyURLMarkdown") == .preferCra)
        #expect(KeyBindingOverrides().priority(for: "copyURL") == .preferCra)
    }

    // MARK: Use Both

    /// ⇧⌘D given to Developer Tools is also DevTools' own "Restore last dock position". With Use Both the open DevTools
    /// took the first press as a page would and moved between right and bottom, and only the second closed them (#2414).
    /// Their own shortcut closes them at once now; what else is typed there still goes to them first.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2414"))
    func developerToolsCloseOnTheFirstPressTypedInThem() {
        #expect(ShortcutPriority.useBoth.takesBeforeDevTools("devTools"))
        #expect(ShortcutPriority.preferCra.takesBeforeDevTools("devTools"))
        #expect(!ShortcutPriority.preferWebsites.takesBeforeDevTools("devTools"), "Prefer Websites leaves them the key")
        for action in ["print", "find", "savePageAs", "inspectElement"] {
            #expect(!ShortcutPriority.useBoth.takesBeforeDevTools(action), "\(action) stays DevTools' first")
        }
    }

    /// The page keeps the first press: Cra offers the shortcut, and the next press is Cra's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func useBothTakesTheSecondPressThePageKept() {
        var presses = UseBothPresses()
        let r1 = presses.beforePage("find", at: 10)
        #expect(!r1)
        let r2 = presses.pageKept("find", pressedAt: 10, now: 10.5, offerTime: 4.85)
        #expect(r2)
        let r3 = presses.beforePage("find", at: 12)
        #expect(r3)
        // The offer is spent: a third press goes to the page again.
        let r4 = presses.beforePage("find", at: 13)
        #expect(!r4)
    }

    /// The page leaves the press alone: it comes back, Cra runs it, and nothing is offered.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func useBothPressThePageLeftIsNotOffered() {
        var presses = UseBothPresses()
        let r5 = presses.beforePage("find", at: 10)
        #expect(!r5)
        presses.pageLeft("find")
        let r6 = presses.pageKept("find", pressedAt: 10, now: 10.5, offerTime: 4.85)
        #expect(!r6)
        let r7 = presses.beforePage("find", at: 11)
        #expect(!r7)
    }

    /// A slow page hands the press back after Cra offered it: Cra ran it then, so the offer goes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func useBothLateAnswerDropsTheOffer() {
        var presses = UseBothPresses()
        _ = presses.beforePage("find", at: 10)
        let r8 = presses.pageKept("find", pressedAt: 10, now: 10.5, offerTime: 4.85)
        #expect(r8)
        presses.pageLeft("find")
        let r9 = presses.beforePage("find", at: 11)
        #expect(!r9)
    }

    /// The "again" toast comes as soon as the page has had a moment to hand the press back, as Arc's does,
    /// not half a second later (GitHub #2135).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2135"))
    func useBothOffersWithinAFifthOfASecond() {
        #expect(UseBothPresses.offerAfter <= 0.2)
        var presses = UseBothPresses()
        _ = presses.beforePage("toggleSidebar", at: 10)
        let kept = presses.pageKept("toggleSidebar", pressedAt: 10, now: 10 + UseBothPresses.offerAfter, offerTime: 4.85)
        #expect(kept)
    }

    /// Arc's toast: the keys in a cap, then "again to <action>", with "Edit the shortcut ↗" under it (GitHub #2135).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2135"), arguments: [
        ("Hide Sidebar", "again to Hide Sidebar"),
        ("Settings…", "again to Settings"),
        ("Find…", "again to Find"),
    ])
    func useBothToastSaysItLikeArc(action: String, text: String) {
        #expect(UseBothPresses.againText(action) == text)
    }

    /// A slow page that hands the press back after the toast came: Cra ran the shortcut, so the
    /// toast that offered it goes as well (GitHub #2135).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2135"))
    func useBothLateAnswerTakesTheToastAway() {
        var presses = UseBothPresses()
        _ = presses.beforePage("find", at: 10)
        let early = presses.pageLeft("find")
        #expect(!early)
        _ = presses.beforePage("find", at: 11)
        _ = presses.pageKept("find", pressedAt: 11, now: 11.2, offerTime: 4.85)
        let late = presses.pageLeft("find")
        #expect(late)
        let again = presses.pageLeft("find")
        #expect(!again)
    }

    /// The offer ends with the toast, is for that shortcut only, and a held key's repeats aren't presses.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func useBothOfferIsForThatShortcutWhileItStands() {
        var presses = UseBothPresses()
        _ = presses.beforePage("find", at: 10)
        _ = presses.pageKept("find", pressedAt: 10, now: 10.5, offerTime: 5)
        let r10 = presses.beforePage("find", at: 10.6, isRepeat: true)
        #expect(!r10)
        let r11 = presses.beforePage("reload", at: 11)
        #expect(!r11)
        let r12 = presses.beforePage("find", at: 15.5)
        #expect(r12)

        var late = UseBothPresses()
        _ = late.beforePage("find", at: 10)
        _ = late.pageKept("find", pressedAt: 10, now: 10.5, offerTime: 5)
        let r13 = late.beforePage("find", at: 15.6)
        #expect(!r13)
    }

    /// Only the check for the press that's waiting counts: an earlier press's check finds a newer one waiting.
    @Test func useBothCheckIsForItsOwnPress() {
        var presses = UseBothPresses()
        _ = presses.beforePage("find", at: 10)
        _ = presses.beforePage("find", at: 10.2)
        let r14 = presses.pageKept("find", pressedAt: 10, now: 10.5, offerTime: 4.85)
        #expect(!r14)
        let r15 = presses.pageKept("find", pressedAt: 10.2, now: 10.7, offerTime: 4.85)
        #expect(r15)
    }

    // MARK: keybindings.json

    static let w = [KeyChord(key: "w", modifiers: command)]
    static let f = [KeyChord(key: "f", modifiers: command)]

    /// Picking a priority keeps the action's shortcuts in the file to carry it; picking the default
    /// again over default shortcuts drops the action, so its Reset turns off.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func pickingAndUnpickingAPriority() {
        var o = KeyBindingOverrides()
        o.setPriority(.preferWebsites, for: "closeTab", current: Self.w, defaults: Self.w)
        #expect(o.priority(for: "closeTab") == .preferWebsites)
        #expect(o.shortcuts["closeTab"] == Self.w)
        o.setPriority(.preferCra, for: "closeTab", current: Self.w, defaults: Self.w)
        #expect(o == KeyBindingOverrides())

        // A shortcut the user recorded stays when the priority goes back to the default.
        let mine = [KeyChord(key: "k", modifiers: Self.command)]
        o.setPriority(.useBoth, for: "find", current: mine, defaults: Self.f)
        o.setPriority(.preferWebsites, for: "find", current: mine, defaults: Self.f)
        #expect(o.shortcuts["find"] == mine && o.priorities["find"] == nil)

        // No shortcut, no keys to give: nothing to store.
        o.setPriority(.preferCra, for: "share", current: [], defaults: [])
        #expect(o.priorities["share"] == nil && o.shortcuts["share"] == nil)
    }

    /// The priority rides on every chord of its action, and the file a Cra without the choice reads
    /// (`[String: [KeyChord]]`) still loads the same shortcuts from it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func priorityRidesOnTheChords() throws {
        let tab = [KeyChord(key: KeyChord.tab, modifiers: KeyChord.Modifiers.control.rawValue),
                   KeyChord(key: "]", modifiers: Self.command | KeyChord.Modifiers.shift.rawValue)]
        let o = KeyBindingOverrides(shortcuts: ["nextTab": tab, "newTab": [KeyChord(key: "t", modifiers: Self.command)]],
                                    priorities: ["nextTab": .useBoth])
        let data = try JSONEncoder().encode(o)
        let file = try #require(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
        #expect(file["nextTab"]?.map { $0["priority"] as? String } == ["promptAfterConsumedByWebView", "promptAfterConsumedByWebView"])
        #expect(file["newTab"]?.first?["priority"] == nil)
        #expect(try JSONDecoder().decode([String: [KeyChord]].self, from: data) == o.shortcuts)
        #expect(try JSONDecoder().decode(KeyBindingOverrides.self, from: data) == o)
    }
}
