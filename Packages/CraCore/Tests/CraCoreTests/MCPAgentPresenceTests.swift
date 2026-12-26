import CraCore
import Foundation
import Testing

struct MCPAgentPresenceTests {
    @Test func toastSaysWhatTheAgentDoes() {
        func say(_ tool: String, _ arguments: [String: Any] = [:], target: String? = nil, site: String? = "grindnotes.com") -> String {
            MCPAgentPresence.activity(agent: "Claude Code", tool: tool, arguments: arguments, target: target, site: site)
        }
        #expect(say("page_click", target: "See review") == "Claude Code is clicking “See review”")
        #expect(say("page_click") == "Claude Code is clicking on grindnotes.com")
        #expect(say("page_click", site: nil) == "Claude Code is clicking")
        #expect(say("page_fill", target: "Search") == "Claude Code is typing in “Search”")
        #expect(say("page_type") == "Claude Code is typing on grindnotes.com")
        #expect(say("page_press", ["key": "Enter"]) == "Claude Code is pressing Enter")
        #expect(say("page_press", ["key": "k", "modifiers": "Meta + Shift"]) == "Claude Code is pressing ⇧⌘K")
        #expect(say("page_press", ["key": "Tab", "modifiers": "Control+Alt"]) == "Claude Code is pressing ⌃⌥Tab")
        #expect(say("page_hover") == "Claude Code is moving the pointer on grindnotes.com")
        #expect(say("page_hover", target: "Menu") == "Claude Code is pointing at “Menu”")
        #expect(say("page_scroll") == "Claude Code is scrolling grindnotes.com")
        #expect(say("page_navigate", ["url": "https://www.example.com/a?b"]) == "Claude Code is opening example.com")
        #expect(say("tab_open", ["url": "javascript:alert(1)"]) == "Claude Code is opening a page")
        #expect(say("page_history", ["action": "back"]) == "Claude Code is going back")
        #expect(say("page_history", ["action": "reload"]) == "Claude Code is reloading grindnotes.com")
        #expect(say("page_viewport", ["width": 390]) == "Claude Code is adjusting the viewport on grindnotes.com")
        #expect(say("page_viewport", ["colorScheme": "dark"], site: nil) == "Claude Code is adjusting the viewport")
        #expect(say("page_viewport", ["reset": true]) == "Claude Code is resetting the viewport on grindnotes.com")
        #expect(say("page_viewport", ["reset": true], site: nil) == "Claude Code is resetting the viewport")
        #expect(say("page_evaluate") == "Claude Code is running a script on grindnotes.com")
        #expect(say("page_mock", ["action": "set"], site: "localhost") == "Claude Code is mocking requests on localhost")
        #expect(say("page_mock", ["action": "clear"], site: "localhost") == "Claude Code is clearing mocks on localhost")
        #expect(say("page_mock", ["action": "list"], site: "localhost") == "Claude Code is checking mocks on localhost")
        #expect(say("page_mock", ["action": "set"], site: nil) == "Claude Code is mocking requests")
        // Upload paths are the user's files: never in the toast.
        #expect(say("page_upload", ["paths": ["/Users/me/secret.pdf"]]) == "Claude Code is uploading a file to grindnotes.com")
        #expect(say("something_new") == "Claude Code is using Cra")
    }

    @Test func pageTextIsQuotedOnOneShortLine() {
        func click(_ target: String) -> String {
            MCPAgentPresence.activity(agent: "A", tool: "page_click", arguments: [:], target: target, site: "x.com")
        }
        #expect(click("  Sign\n  in  ") == "A is clicking “Sign in”")
        // Direction overrides can't flip Cra's own words around the page's.
        #expect(click("\u{202E}nimda\u{202C}") == "A is clicking “nimda”")
        let long = click(String(repeating: "word ", count: 20))
        #expect(long.hasSuffix("…”"))
        #expect(long.count <= "A is clicking “”".count + MCPAgentPresence.targetLimit)
        // A name with nothing to show falls back to the site.
        #expect(click(" \n\t ") == "A is clicking on x.com")
        #expect(MCPAgentPresence.activity(agent: "A", tool: "page_press", arguments: ["key": String(repeating: "x", count: 40)], target: nil, site: nil)
                == "A is pressing a key")
    }

    @Test func commandPeriodTakesOver() {
        #expect(MCPAgentPresence.isTakeOverKey(keyCode: 47, characters: ".", command: true, shift: false, option: false, control: false))
        // A layout with "." elsewhere still has ⌘. by the character.
        #expect(MCPAgentPresence.isTakeOverKey(keyCode: 12, characters: ".", command: true, shift: false, option: false, control: false))
        #expect(!MCPAgentPresence.isTakeOverKey(keyCode: 47, characters: ".", command: false, shift: false, option: false, control: false))
        #expect(!MCPAgentPresence.isTakeOverKey(keyCode: 47, characters: ".", command: true, shift: true, option: false, control: false))
        #expect(!MCPAgentPresence.isTakeOverKey(keyCode: 47, characters: ".", command: true, shift: false, option: true, control: false))
        #expect(!MCPAgentPresence.isTakeOverKey(keyCode: 37, characters: "l", command: true, shift: false, option: false, control: false))
    }

    @Test func sites() {
        #expect(MCPAgentPresence.site("https://WWW.Example.com/path") == "example.com")
        #expect(MCPAgentPresence.site("http://localhost:8080/") == "localhost")
        #expect(MCPAgentPresence.site("file:///etc/passwd") == nil)
        #expect(MCPAgentPresence.site("chrome://settings") == nil)
        #expect(MCPAgentPresence.site("not a url") == nil)
    }

    @Test func aWatchedPointerGlidesSlowEnoughToFollow() throws {
        for end in [CGPoint(x: 30, y: 0), CGPoint(x: 400, y: 300), CGPoint(x: 3000, y: 2000)] {
            let glide = MCPAgentPresence.watchedGlide(from: .zero, to: end, variation: 0.3)
            let total = glide.reduce(0) { $0 + $1.delay }
            #expect(total >= 0.29 && total <= 0.61)
            #expect(try #require(glide.last).point == end)
            // Slower than the unwatched path to the same place.
            #expect(total > MCPInputPlan.movement(from: .zero, to: end, variation: 0.3).reduce(0) { $0 + $1.delay })
        }
        // Farther takes longer, up to the cap.
        #expect(MCPAgentPresence.glideDuration(distance: 100) < MCPAgentPresence.glideDuration(distance: 800))
        #expect(MCPAgentPresence.glideDuration(distance: 100_000) == 0.6)
        // Already there: one step, no wait.
        let still = MCPAgentPresence.watchedGlide(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 6, y: 5), variation: 0.5)
        #expect(still.count == 1 && still[0].delay == 0 && still[0].point == CGPoint(x: 6, y: 5))
    }

    @Test func quickStepsDontPileUpInThePill() {
        // Each step's words land before the next slide starts (it outlasts the 0.07 + 0.32 s slide in).
        #expect(MCPAgentPresence.pillHold >= 0.4 && MCPAgentPresence.pillHold <= 1)
        #expect(MCPAgentPresence.pillWait(shownFor: 0.001) > 0.69)
        #expect(MCPAgentPresence.pillWait(shownFor: 0.3) == MCPAgentPresence.pillHold - 0.3)
        #expect(MCPAgentPresence.pillWait(shownFor: 5) == 0)
        #expect(MCPAgentPresence.pillWait(shownFor: -1) == MCPAgentPresence.pillHold)
        // Words that come within the hold wait, only the latest, and show when it is over.
        var words = MCPAgentPresence.PillWords("Claude Code is clicking on example.com", at: 10)
        #expect(words.step("Claude Code is clicking on example.com", at: 10.1) == nil)
        #expect(words.step("Claude Code is typing on example.com", at: 10.2)! > 0)
        #expect(words.step("Claude Code is pressing Enter", at: 10.3)! > 0)
        #expect(words.text == "Claude Code is clicking on example.com")
        #expect(words.due(at: 10.7) == "Claude Code is pressing Enter")
        #expect(words.due(at: 10.8) == nil)
        // After the hold, at once.
        #expect(words.step("Claude Code is scrolling example.com", at: 12) == 0)
        #expect(words.text == "Claude Code is scrolling example.com" && words.waiting == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func wordsWaitingForTheHoldNeverComeOverTheTabTheUserGoesTo() {
        // The agent clicks in the tab in front and in another tab on the same site: the same words. Then it points in
        // the tab in front within the hold, and the user goes to the other tab before those words show.
        var words = MCPAgentPresence.PillWords("Claude Code is clicking on example.com", at: 10)
        #expect(words.step("Claude Code is moving the pointer on example.com", at: 10.2)! > 0)
        #expect(words.follow("Claude Code is clicking on example.com", at: 10.4) == false)
        // The pointer move was in the tab the user left: it never comes over this one.
        #expect(words.waiting == nil)
        #expect(words.due(at: 10.7) == nil)
        #expect(words.text == "Claude Code is clicking on example.com")
        // Other words show at once, without the hold, and what waited goes too.
        #expect(words.step("Claude Code is typing on example.com", at: 10.5)! > 0)
        #expect(words.follow("Claude Code is pressing Enter", at: 10.6) == true)
        #expect(words.text == "Claude Code is pressing Enter" && words.due(at: 11.4) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func theAgentClosesTheTabInFrontThenStepsInTheTabNowInFront() {
        // Tests/mcp_agent.py: the agent clicked in its tab out of sight, then closed the tab in front, and its tab
        // came to the front. Its words came at once, 6 ms after "closing a tab": two slides within the hold.
        let agent = UUID(), user = UUID(), mine = UUID()
        func at(_ t: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: t) }
        var tabs = MCPAgentPresence.PillTabs<String>()
        #expect(tabs.step(.init(session: agent, tab: mine, at: at(8), words: "Claude Code is clicking on example.com"),
                          watched: [user], linger: 10) == .face)
        var words = MCPAgentPresence.PillWords("Claude Code is clicking on example.com", at: 8)
        #expect(tabs.step(.init(session: agent, tab: user, at: at(10), words: "Claude Code is closing a tab"),
                          watched: [user], linger: 10) == .full)
        #expect(words.step("Claude Code is closing a tab", at: 10) == 0)
        // The close brought the agent's tab to the front: its words wait for the hold, as a step's do.
        let front = tabs.follow(shown: [mine], before: [user], watched: [mine], at: at(10.006), linger: 10)
        #expect(front?.look == .full && front?.newStep?.words == "Claude Code is clicking on example.com")
        #expect(words.follow("Claude Code is clicking on example.com", at: 10.006, byAgent: true)! > 0)
        #expect(words.text == "Claude Code is closing a tab")
        // Its next step there, within the hold: only the latest words show, once the hold is over.
        #expect(tabs.step(.init(session: agent, tab: mine, at: at(10.1), words: "Claude Code is typing in “Search”"),
                          watched: [mine], linger: 10) == .full)
        #expect(words.step("Claude Code is typing in “Search”", at: 10.1)! > 0)
        #expect(words.due(at: 10.7) == "Claude Code is typing in “Search”")
        // The user's own switch still shows a tab's words at once, within the hold too.
        #expect(words.follow("Claude Code is clicking on example.com", at: 10.8, byAgent: false) == 0)
        #expect(words.text == "Claude Code is clicking on example.com")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/862"))
    func theAgentStaysOnScreenWhileItThinks() {
        // Agents think 5–15 s between steps: by default the pill, cursor and row face outlast that.
        typealias Linger = MCPAgentPresence.Linger
        #expect(Linger.standard == .ten)
        #expect(Linger.standard.seconds >= 10)
        #expect(Linger.allCases.map(\.seconds) == [5, 10, 30, 60])
        #expect(Linger.allCases.map(\.title) == ["5 seconds", "10 seconds", "30 seconds", "1 minute"])
        // A saved choice comes back; nothing saved, or a number that isn't a choice, is the standard.
        #expect(Linger(saved: 30) == .thirty)
        #expect(Linger(saved: nil) == .standard)
        #expect(Linger(saved: 7) == .standard)
        #expect(Linger(saved: -1) == .standard)
        #expect(MCPAgentPresence.revealLimit > 0.5 && MCPAgentPresence.revealLimit < 2)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func onlyTheFaceForATabOutOfSight() {
        // The tab the user looks at: every step and Take Over.
        #expect(MCPAgentPresence.pillLook(tabWatched: true, opened: false) == .full)
        // A tab out of sight: the face alone, still, where the pill would be.
        #expect(MCPAgentPresence.pillLook(tabWatched: false, opened: false) == .face)
        // A click on the face opens the pill until it goes.
        #expect(MCPAgentPresence.pillLook(tabWatched: false, opened: true) == .full)
        #expect(MCPAgentPresence.pillLook(tabWatched: true, opened: true) == .full)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func thePillFollowsTheTabInFrontAtOnce() {
        let agents = UUID(), mail = UUID(), notes = UUID()
        func look(_ shown: [UUID], before: [UUID], watched: Bool) -> MCPAgentPresence.PillLook? {
            MCPAgentPresence.pillLook(shown: shown, before: before, tabWatched: watched)
        }
        // Away from the agent's tab: its face at once. The whole pill, with the agent's words about
        // another site, stayed over the page the user went to until the agent's next step.
        #expect(look([mail], before: [agents], watched: false) == .face)
        // Back to the agent's tab, or to a split with it in a pane: the whole pill at once.
        #expect(look([agents], before: [mail], watched: true) == .full)
        #expect(look([mail, agents], before: [mail], watched: true) == .full)
        // From one tab out of sight to another: the face, also when the user had opened the whole
        // pill from it, since that click opened it over the page they have left.
        #expect(look([notes], before: [mail], watched: false) == .face)
        // The same tabs in front (the window drew again for something else, or its panes swapped):
        // nothing changes, so a pill opened from the face stays open.
        #expect(look([mail], before: [mail], watched: false) == nil)
        #expect(look([agents, mail], before: [mail, agents], watched: true) == nil)
    }

    /// A window's pill as the app draws it from `PillTabs`: an agent's step 3 s after the one
    /// before, and the user going to another tab.
    struct Pill {
        var tabs = MCPAgentPresence.PillTabs<String>()
        var look: MCPAgentPresence.PillLook?
        var words: String?
        var front: [UUID]
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        let linger: TimeInterval = 10

        init(front: UUID) { self.front = [front] }

        /// The step, then the pill's look and words.
        mutating func step(_ words: String, by session: UUID, in tab: UUID) -> String {
            clock += 3
            if let look = tabs.step(.init(session: session, tab: tab, at: clock, words: words), watched: Set(front), linger: linger) {
                self.look = look
                self.words = words
            }
            return shows
        }

        /// The user goes to `tab`, then the pill's look and words.
        mutating func go(to tab: UUID) -> String {
            let before = front
            front = [tab]
            if look != nil, let follow = tabs.follow(shown: front, before: before, watched: Set(front), at: clock, linger: linger) {
                look = follow.look
                if let step = follow.newStep { words = step.words }
            }
            return shows
        }

        var shows: String { "\(look.map { $0 == .full ? "full" : "face" } ?? "none"): \(words ?? "")" }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func aStepInATabOutOfSightLeavesThePillWholeOverTheAgentsTabInFront() {
        let agent = UUID(), inbox = UUID(), search = UUID()
        var pill = Pill(front: inbox)
        // The agent works in two tabs by turns while the user reads the first. The whole pill
        // stays, with the words of the tab in front; it grew and shrank at each turn.
        #expect(pill.step("Claude Code is clicking “Inbox”", by: agent, in: inbox) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.step("Claude Code is typing in “Search”", by: agent, in: search) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.step("Claude Code is clicking “Compose”", by: agent, in: inbox) == "full: Claude Code is clicking “Compose”")
        #expect(pill.step("Claude Code is pressing Enter", by: agent, in: search) == "full: Claude Code is clicking “Compose”")
        #expect(pill.step("Claude Code is clicking “Send”", by: agent, in: inbox) == "full: Claude Code is clicking “Send”")
        #expect(pill.step("Claude Code is scrolling example.com", by: agent, in: search) == "full: Claude Code is clicking “Send”")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func theAgentsOtherTabInFrontKeepsThePillWholeToo() {
        let agent = UUID(), inbox = UUID(), search = UUID()
        var pill = Pill(front: search)
        // Its first step is out of sight: the face, as before.
        #expect(pill.step("Claude Code is clicking “Inbox”", by: agent, in: inbox) == "face: Claude Code is clicking “Inbox”")
        // From its first step in the tab in front, the whole pill with that tab's words.
        #expect(pill.step("Claude Code is typing in “Search”", by: agent, in: search) == "full: Claude Code is typing in “Search”")
        #expect(pill.step("Claude Code is clicking “Compose”", by: agent, in: inbox) == "full: Claude Code is typing in “Search”")
        #expect(pill.step("Claude Code is pressing Enter", by: agent, in: search) == "full: Claude Code is pressing Enter")
        #expect(pill.step("Claude Code is clicking “Send”", by: agent, in: inbox) == "full: Claude Code is pressing Enter")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func onATabNoAgentWorksInThePillIsTheFaceAndAnAgentsTabMakesItWhole() {
        let agent = UUID(), inbox = UUID(), search = UUID(), news = UUID()
        var pill = Pill(front: news)
        // Out of sight: the face, its words those of the latest step, as before.
        #expect(pill.step("Claude Code is clicking “Inbox”", by: agent, in: inbox) == "face: Claude Code is clicking “Inbox”")
        #expect(pill.step("Claude Code is typing in “Search”", by: agent, in: search) == "face: Claude Code is typing in “Search”")
        #expect(pill.step("Claude Code is clicking “Compose”", by: agent, in: inbox) == "face: Claude Code is clicking “Compose”")
        #expect(pill.step("Claude Code is pressing Enter", by: agent, in: search) == "face: Claude Code is pressing Enter")
        // To the tab of an earlier step: the whole pill at once, with that tab's words, and the
        // next step elsewhere changes nothing. The face stayed until the agent's next step there.
        #expect(pill.go(to: inbox) == "full: Claude Code is clicking “Compose”")
        #expect(pill.step("Claude Code is scrolling example.com", by: agent, in: search) == "full: Claude Code is clicking “Compose”")
        // Back to a tab no agent works in: the face.
        #expect(pill.go(to: news) == "face: Claude Code is clicking “Compose”")
        #expect(pill.step("Claude Code is clicking “Send”", by: agent, in: inbox) == "face: Claude Code is clicking “Send”")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func withTwoAgentsThePillIsTheAgentsWhoseTabIsInFront() {
        let claude = UUID(), codex = UUID(), inbox = UUID(), search = UUID(), news = UUID()
        var pill = Pill(front: inbox)
        // Two agents in one window, the user on the first one's tab: its whole pill, its words
        // and its Take Over at every step. The pill grew, shrank and changed its agent at each turn.
        #expect(pill.step("Claude Code is clicking “Inbox”", by: claude, in: inbox) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.step("Codex is typing in “Search”", by: codex, in: search) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.tabs.shown?.session == claude)
        #expect(pill.step("Claude Code is clicking “Compose”", by: claude, in: inbox) == "full: Claude Code is clicking “Compose”")
        #expect(pill.step("Codex is pressing Enter", by: codex, in: search) == "full: Claude Code is clicking “Compose”")
        #expect(pill.tabs.shown?.session == claude)
        // To the other agent's tab: its whole pill at once, and Take Over stops that agent.
        #expect(pill.go(to: search) == "full: Codex is pressing Enter")
        #expect(pill.tabs.shown?.session == codex)
        #expect(pill.step("Claude Code is clicking “Send”", by: claude, in: inbox) == "full: Codex is pressing Enter")
        // Neither agent's tab in front: the face of the latest step's agent, as before.
        #expect(pill.go(to: news) == "face: Codex is pressing Enter")
        #expect(pill.step("Claude Code is clicking “Inbox”", by: claude, in: inbox) == "face: Claude Code is clicking “Inbox”")
        #expect(pill.tabs.shown?.session == claude)
        #expect(pill.step("Codex is typing in “Search”", by: codex, in: search) == "face: Codex is typing in “Search”")
        #expect(pill.tabs.shown?.session == codex)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"))
    func aTabIsTheAgentsForTheLingerAfterItsLastStepThere() {
        let agent = UUID(), inbox = UUID(), search = UUID()
        var pill = Pill(front: inbox)
        // One step in the tab in front, then only steps in another tab, 3 s apart: the whole pill
        // until the step in front is older than the linger (10 s here), then the face, once, as
        // the tab's row loses its face. The pill shrank at the first step in the other tab.
        #expect(pill.step("Claude Code is clicking “Inbox”", by: agent, in: inbox) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.step("Claude Code is typing in “Search”", by: agent, in: search) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.step("Claude Code is pressing Enter", by: agent, in: search) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.step("Claude Code is scrolling example.com", by: agent, in: search) == "full: Claude Code is clicking “Inbox”")
        #expect(pill.step("Claude Code is clicking “Result”", by: agent, in: search) == "face: Claude Code is clicking “Result”")
        // A switch back to that tab finds no step of the agent there within the linger: the face.
        #expect(pill.go(to: UUID()) == "face: Claude Code is clicking “Result”")
        #expect(pill.go(to: inbox) == "face: Claude Code is clicking “Result”")
    }

    @Test func clearingASessionDropsItsRecordedPillSteps() {
        let s1 = UUID(), s2 = UUID(), t1 = UUID(), t2 = UUID()
        func at(_ t: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: t) }
        var tabs = MCPAgentPresence.PillTabs<String>()
        #expect(tabs.step(.init(session: s1, tab: t1, at: at(1), words: "A"), watched: [t1], linger: 10) == .full)
        #expect(tabs.step(.init(session: s2, tab: t2, at: at(2), words: "B"), watched: [t1], linger: 10) == nil)
        tabs.clear(session: s1)
        #expect(tabs.shown == nil)
        // Switching to s2's tab still surfaces s2's step cleanly.
        let follow = tabs.follow(shown: [t2], before: [t1], watched: [t2], at: at(3), linger: 10)
        #expect(follow?.look == .full && follow?.newStep?.session == s2)
        tabs.removeTabs([t2])
        #expect(tabs.shown == nil)
    }

    /// Settings ▸ AI ▸ Agents ▸ "Show the pill only on pages the agent works in" on (Discussion #1123): a pill per tab the
    /// agent works in, drawn only while that tab is on screen; a page the agent doesn't work in shows nothing, and a
    /// step that names no tab has no pill. Off, #579's look above.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"), .bug("https://github.com/crabrowser/cra/discussions/1123"))
    func aPillOnlyOverATabTheAgentWorksIn() {
        let pulls = UUID(), flights = UUID(), bank = UUID()
        // The agent works in two tabs; the user reads a third (their bank). On the bank: nothing at all. #579 put the
        // agent's face there, and a click on it showed another tab's step and Take Over over the bank's page.
        let agentTabs = [pulls, flights]
        #expect(MCPAgentPresence.drawnPills(agentTabs, watched: { $0 == bank }).isEmpty)
        // On an agent's tab: its own pill. In a split with both agent tabs: both, each over its own pane.
        #expect(MCPAgentPresence.drawnPills(agentTabs, watched: { $0 == flights }) == [flights])
        #expect(MCPAgentPresence.drawnPills(agentTabs, watched: { $0 == pulls || $0 == flights }) == [pulls, flights])
    }

    /// ⌘. takes over only from the tab with the keys when its pill is drawn; on a page the agent doesn't work in it
    /// stops that page loading, as without an agent (#579 took over from any tab in the window).
    @Test(.bug("https://github.com/crabrowser/cra/discussions/579"), .bug("https://github.com/crabrowser/cra/discussions/1123"))
    func theStopKeyTakesOverOnlyOnTheAgentsTab() {
        let agent = UUID(), bank = UUID()
        #expect(MCPAgentPresence.takeOverTab(focused: agent, drawn: [agent]) == agent)
        #expect(MCPAgentPresence.takeOverTab(focused: bank, drawn: [agent]) == nil)
        #expect(MCPAgentPresence.takeOverTab(focused: bank, drawn: []) == nil)
        #expect(MCPAgentPresence.takeOverTab(focused: nil, drawn: [agent]) == nil)
    }

    @Test func aWatchedPageScrollsOnlyToWhatIsOutOfView() throws {
        let view = CGSize(width: 1000, height: 800)
        // In view: nothing moves.
        #expect(MCPAgentPresence.revealDirection(element: CGRect(x: 100, y: 100, width: 80, height: 30), viewport: view) == nil)
        #expect(MCPAgentPresence.revealDirection(element: CGRect(x: 0, y: 770, width: 1000, height: 30), viewport: view) == nil)
        // A box taller than the view that covers it is in view; one that starts below isn't.
        #expect(MCPAgentPresence.revealDirection(element: CGRect(x: 0, y: -200, width: 500, height: 2000), viewport: view) == nil)
        // Below the fold: the page scrolls down, toward it.
        let below = try #require(MCPAgentPresence.revealDirection(element: CGRect(x: 100, y: 2400, width: 80, height: 30), viewport: view))
        #expect(below.dx == 0 && below.dy > 0)
        // Partly cut off at the top: up.
        let above = try #require(MCPAgentPresence.revealDirection(element: CGRect(x: 100, y: -10, width: 80, height: 30), viewport: view))
        #expect(above.dx == 0 && above.dy < 0)
        // Off to the right and below: both.
        let corner = try #require(MCPAgentPresence.revealDirection(element: CGRect(x: 1400, y: 900, width: 50, height: 20), viewport: view))
        #expect(corner.dx > 0 && corner.dy > 0)
        // Nothing to measure: no scroll.
        #expect(MCPAgentPresence.revealDirection(element: .zero, viewport: view) == nil)
        #expect(MCPAgentPresence.revealDirection(element: CGRect(x: 0, y: 2000, width: 10, height: 10), viewport: .zero) == nil)
    }

    @Test func aWatchedWheelScrollIsPacedToFollow() {
        // Unwatched: at most 8 notches at once, as before.
        func unwatched(_ dx: Int, _ dy: Int) -> [Double] {
            let plan = MCPAgentPresence.wheel(dx: dx, dy: dy, watched: false)
            return [Double(plan.steps), plan.gap]
        }
        #expect(unwatched(0, 12) == [1, 0])
        #expect(unwatched(0, 600) == [8, 0])
        #expect(unwatched(-5000, 0) == [8, 0])
        // Watched: finer notches spread over a quarter to six tenths of a second.
        for (dx, dy) in [(0, 12), (0, 300), (0, -800), (2000, 0), (0, 100_000)] {
            let plan = MCPAgentPresence.wheel(dx: dx, dy: dy, watched: true)
            let total = Double(plan.steps) * plan.gap
            #expect(plan.steps >= 1 && plan.steps <= 16)
            #expect(total >= 0.249 && total <= 0.601)
            #expect(plan.steps >= MCPAgentPresence.wheel(dx: dx, dy: dy, watched: false).steps)
        }
        #expect(MCPAgentPresence.wheel(dx: 0, dy: 600, watched: true).steps == 15)
    }

    @Test func thePageGlowsOnlyWithItsSwitchOverTheAgentsTabWhileThePillIsUp() {
        typealias Glow = MCPAgentPresence.PageGlow
        // The switch on, the pill up, the agent's tab in front: the page glows.
        #expect(Glow.shows(enabled: true, pillUp: true, tabWatched: true))
        // The switch off, which it is until the user turns it on: Cra as it was, the pill alone.
        #expect(!Glow.shows(enabled: false, pillUp: true, tabWatched: true))
        // Another tab in front: no glow over a page the agent doesn't touch; the pill's face says where it is.
        #expect(!Glow.shows(enabled: true, pillUp: true, tabWatched: false))
        // The pill gone (after the agent's last step, with its ×, or at Take Over): the glow goes with it.
        #expect(!Glow.shows(enabled: true, pillUp: false, tabWatched: true))
        #expect(!Glow.shows(enabled: true, pillUp: false, tabWatched: false))
        #expect(!Glow.shows(enabled: false, pillUp: false, tabWatched: false))
    }

    /// The glow follows its page five times a second only while it could be seen. Before, once it had come in it looked
    /// for as long as the pill was up, 300 times a minute, with the agent's tab behind and the window covered too.
    @Test func thePageGlowLooksOnlyWhileItCouldBeSeen() {
        func looks(enabled: Bool = true, pillUp: Bool = true, tabInFront: Bool = true, windowSeen: Bool = true) -> Int {
            MCPAgentPresence.PageGlow.lookInterval(enabled: enabled, pillUp: pillUp, tabInFront: tabInFront, windowSeen: windowSeen)
                .map { Int((60 / $0).rounded()) } ?? 0
        }
        #expect(looks() == 300)
        #expect(looks(tabInFront: false) == 0)
        #expect(looks(windowSeen: false) == 0)
        #expect(looks(pillUp: false) == 0)
        #expect(looks(enabled: false) == 0)
    }

    /// Victor, 3 Dec 2026: the glow went in and out at every step. Several agents in one window (a Discord run in the
    /// tab in front, an X run in tabs out of sight) took the glow off the front page at each step of the other, and its
    /// looks brought it back over the page they last knew of; a step that named no tab (tab_open) took it away too.
    @Test func thePageGlowMarksATabInFrontThatAnAgentWorksInWhateverTheLastStepNamed() {
        typealias Glow = MCPAgentPresence.PageGlow
        let front = UUID(), hidden = UUID(), other = UUID(), right = UUID()
        // The step's tab in front: that page.
        #expect(Glow.tab(stepped: front, shown: [front], working: [front]) == front)
        // A step in a tab out of sight, while an agent works in the page in front: the glow stays on that page.
        #expect(Glow.tab(stepped: hidden, shown: [front], working: [front, hidden]) == front)
        // A step that names no tab (tab_open) leaves it there as well: the row in front still wears the face.
        #expect(Glow.tab(stepped: nil, shown: [front], working: [front]) == front)
        // No agent works in the page in front (another tab came to the front, or its time ran out): no glow.
        #expect(Glow.tab(stepped: hidden, shown: [other], working: [hidden]) == nil)
        #expect(Glow.tab(stepped: nil, shown: [other], working: []) == nil)
        // In a split the step's own pane comes first, else the first pane an agent works in.
        #expect(Glow.tab(stepped: right, shown: [front, right], working: [front, right]) == right)
        #expect(Glow.tab(stepped: hidden, shown: [front, right], working: [right, hidden]) == right)
    }

    @Test func thePageGlowBrightensAtAStepUnlessMotionIsReduced() {
        typealias Glow = MCPAgentPresence.PageGlow
        let moving = Glow.strength(reduceMotion: false)
        // A step brightens it a little and it settles back: brighter, yet never past full strength.
        #expect(moving.rest > 0 && moving.rest < moving.step && moving.step <= 1)
        #expect(moving.step - moving.rest < 0.5)
        // Reduce Motion: one strength throughout, no brightening at the steps.
        let still = Glow.strength(reduceMotion: true)
        #expect(still.rest == still.step && still.rest > 0 && still.rest <= 1)
        // Take Over hands the page back at once; the pill's own going fades it out.
        #expect(Glow.fadeOut(tookOver: true) == 0)
        #expect(Glow.fadeOut(tookOver: false) > 0 && Glow.fadeOut(tookOver: false) < 1)
        // A step's rise is quick and its settle slower, and both are over well within the agent's usual
        // pause between steps.
        #expect(Glow.rise < Glow.settle && Glow.rise + Glow.settle < 1.5)
        // Strongest at the page's edge, gone at its depth: a thin 16 pt edge with a long soft tail, never over the page.
        #expect(Glow.falloff.first?.inset == 0 && Glow.falloff.last?.inset == Glow.depth && Glow.falloff.last?.alpha == 0)
        #expect(zip(Glow.falloff, Glow.falloff.dropFirst()).allSatisfy { $0.inset < $1.inset && $0.alpha > $1.alpha })
        #expect(Glow.depth == 16)
    }

    /// The glow Victor picked on 3 Dec 2026 from captures in the running app: Dia's own default theme gradient
    /// (Dia 1.59.0, Themes/Default/Background/Gradient Stop1–6), subtle: 16 pt deep, soft falloff, 0.45 at rest.
    @Test func thePageGlowIsDiasThemeGradientSubtle() {
        typealias Glow = MCPAgentPresence.PageGlow
        let hex = Glow.colours.map { String(format: "%02X%02X%02X", Int(($0.red * 255).rounded()), Int(($0.green * 255).rounded()),
                                                  Int(($0.blue * 255).rounded())) }
        #expect(hex == ["FFFFFF", "FFFADE", "F0A775", "A869A3", "865FEF", "4160FF"])
        #expect(Glow.depth == 16)
        #expect(Glow.falloff.map(\.alpha) == [0.8, 0.5, 0.18, 0])
        #expect(Glow.falloff.map(\.inset) == [0, 4, 9.6, 16])
        let moving = Glow.strength(reduceMotion: false), still = Glow.strength(reduceMotion: true)
        #expect(moving.rest == 0.45 && moving.step == 0.67)
        #expect(still.rest == 0.52 && still.step == 0.52)
    }


    @Test func eyesLookWhereTheFaceGoes() {
        let right = MCPAgentPresence.gaze(dx: 50, dy: 0, reach: 2)
        #expect(right.dx == 2 && right.dy == 0)
        let downLeft = MCPAgentPresence.gaze(dx: -30, dy: 40, reach: 2.5)
        #expect(abs(downLeft.dx + 1.5) < 0.0001 && abs(downLeft.dy - 2) < 0.0001)
        #expect(MCPAgentPresence.gaze(dx: 0.1, dy: 0.2, reach: 2) == CGVector(dx: 0, dy: 0))
        #expect(MCPAgentPresence.gaze(dx: 10, dy: 10, reach: 0) == CGVector(dx: 0, dy: 0))
    }

    @Test func aFavoritesTileWearsTheFaceWhileAnAgentWorksInItsTab() {
        let gmail = UUID(), left = UUID(), right = UUID(), elsewhere = UUID()
        #expect(MCPAgentPresence.tileShowsFace(panes: [gmail], working: [gmail]))
        #expect(MCPAgentPresence.tileShowsFace(panes: [gmail], working: [elsewhere, gmail]))
        #expect(!MCPAgentPresence.tileShowsFace(panes: [gmail], working: [elsewhere]))
        #expect(!MCPAgentPresence.tileShowsFace(panes: [gmail], working: []))
        // A split favorite is one tile: an agent in any of its panes puts the face on it.
        #expect(MCPAgentPresence.tileShowsFace(panes: [left, right], working: [right]))
        #expect(!MCPAgentPresence.tileShowsFace(panes: [left, right], working: [gmail]))
    }

    /// A split favorite is one tile with an icon per pane (FavoriteTileCells). On a tile shorter than 47 pt the right
    /// pane's icon reaches the corner: the face goes between the icons, or smaller, and only covers an icon's corner on
    /// the narrowest tiles, where nothing 8 pt fits beside them (as a Peek's badge does on "Fit more" tiles).
    @Test func aSplitTilesFaceKeepsClearOfEveryPanesIcon() {
        func face(_ w: CGFloat, _ h: CGFloat, _ n: Int, vertical: Bool = false) -> (CGRect, [CGRect]) {
            let icons = FavoriteTileCells.iconFrames(tile: CGSize(width: w, height: h), count: n, vertical: vertical)
            return (MCPAgentPresence.tileFaceFrame(tile: CGSize(width: w, height: h), icons: icons), icons)
        }
        func clear(_ f: CGRect, _ icons: [CGRect]) -> Bool { icons.allSatisfy { !f.intersects($0.insetBy(dx: -1, dy: -1)) } }
        // The case from the review: 70 x 36, two panes side by side. The right icon is at 45...61 x 10...26, the
        // corner's face would be at 55...66 x 21...32; it goes over the cut, between the icons.
        #expect(FavoriteTileCells.frames(in: CGRect(x: 0, y: 0, width: 70, height: 36), count: 2, vertical: false)
            == [CGRect(x: 0, y: 0, width: 34, height: 36), CGRect(x: 36, y: 0, width: 34, height: 36)])
        let (between, icons) = face(70, 36, 2)
        #expect(between == CGRect(x: 29, y: 21, width: 11, height: 11) && clear(between, icons))
        // A 47 pt tall tile keeps the corner.
        #expect(face(70, 47, 2).0 == CGRect(x: 55, y: 32, width: 11, height: 11))
        // Every tile of Arc's grid: one icon or panes one above the other, the corner, clear; panes side by side,
        // clear on every tile from 56 pt wide; on narrower ones (four to a row), where nothing fits, the corner.
        for sidebar in stride(from: SidebarWidth.minimum, through: 480, by: 2) {
            for count in 1...12 {
                for height in stride(from: TabSize.heightRange.lowerBound, through: TabSize.heightRange.upperBound, by: 1) {
                    let tile = FavoritesLayout(count: count, width: CGFloat(sidebar) - 16, size: TabSize(height: height)).frame(at: 0).size
                    for panes in 1...3 {
                        let (f, icons) = face(tile.width, tile.height, panes, vertical: true)
                        #expect(clear(f, icons) && f.width == MCPAgentPresence.tileFaceSide, "\(panes) stacked on \(tile)")
                    }
                    let (f, icons) = face(tile.width, tile.height, 2)
                    #expect(clear(f, icons) || tile.width < 56, "2 side by side on \(tile)")
                    #expect(clear(f, icons) || f == MCPAgentPresence.tileFaceFrame(tile: tile), "falls back to the corner on \(tile)")
                    #expect(f.width >= MCPAgentPresence.tileFaceMinimum)
                }
            }
        }
    }

    @Test func theTilesFaceSitsInItsBottomRightCornerClearOfTheIconAndTheMarks() {
        // Arc's 47 pt tile: 11 pt, 4 pt in from the right and the bottom, a point clear of the 16 pt icon at 15...31.
        #expect(MCPAgentPresence.tileFaceFrame(tile: CGSize(width: 47, height: 47)) == CGRect(x: 32, y: 32, width: 11, height: 11))
        #expect(MCPAgentPresence.tileFaceFrame(tile: CGSize(width: 70, height: 36)) == CGRect(x: 55, y: 21, width: 11, height: 11))
        // Every tile Arc's grid lays out, from the narrowest sidebar up and at every Tab height.
        for sidebar in stride(from: SidebarWidth.minimum, through: 480, by: 2) {
            for count in 1...12 {
                for height in stride(from: TabSize.heightRange.lowerBound, through: TabSize.heightRange.upperBound, by: 1) {
                    let tile = FavoritesLayout(count: count, width: CGFloat(sidebar) - 16, size: TabSize(height: height)).frame(at: 0).size
                    let face = MCPAgentPresence.tileFaceFrame(tile: tile)
                    // The 16 pt icon at the middle, half points dropped (FavoriteTileMetrics): a point clear of it.
                    let icon = CGRect(x: (tile.width / 2 - 8).rounded(.down), y: (tile.height / 2 - 8).rounded(.down), width: 16, height: 16)
                    #expect(face.minX >= icon.maxX + 1 || face.minY >= icon.maxY + 1, "icon on \(tile)")
                    // Under a Peek's badge, a 20 pt square from 4 pt above the top (FavoritePeekBadge), and so under the
                    // unread dot and Live Calendar's countdown at the top right.
                    #expect(face.minY >= 16, "badge on \(tile)")
                    // Inside the open tile's 2 pt rim, which follows its 13 pt corner: the face's round corner stays
                    // within 11 pt of that corner's centre.
                    let corner = CGPoint(x: tile.width - 13, y: tile.height - 13)
                    #expect(hypot(face.midX - corner.x, face.midY - corner.y) + face.width / 2 <= 11, "rim on \(tile)")
                }
            }
        }
    }
}
