import Foundation
import Testing
@testable import CraCore

/// Victor, 5 Dec 2026: the home page's extras, each switched on and off from the page to try combinations.
struct HomeExtrasTests {
    /// Victor, 10 Dec 2026: the greeting and the site cards start off and What's New on; right-click the page to change
    /// them. From Your iPhone went, and the Default Browser bar and the shortcut tip are no switches: always on.
    @Test func theGreetingAndTheSitesStartOffAndOnlyThreeAreSwitches() {
        let c = HomePageChoices()
        #expect(HomeExtra.allCases == [.greeting, .sites, .whatsNew])
        #expect(HomeExtra.allCases.filter(c.shows) == [.whatsNew])
        var d = c
        d.set(.greeting, true)
        d.set(.whatsNew, false)
        #expect(d.shows(.greeting) && !d.shows(.whatsNew))
        #expect(Set(HomeExtra.allCases.map(\.title)).count == HomeExtra.allCases.count)
    }

    /// ikoshura's tighter corners (Discord #ideas, 12 Dec 2026) in Cra's own measures: the search bar as Cra's panels
    /// (12 pt, not 20), its buttons as the rows inside them (8 pt, not round).
    @Test func theSearchHasCrasPanelCornersAndItsButtonsCrasRowCorners() {
        #expect(RiseLayout.barRadius == 12)
        #expect(RiseLayout.buttonRadius == 8)
        #expect(FloatingSidebarGeometry.cornerRadius == RiseLayout.barRadius)
        #expect(LittleExtensionsMenu.rowRadius == RiseLayout.buttonRadius)
    }

    /// settings.json without "homePage", or with only some of it, loads the rest as the defaults, and what's stored
    /// comes back as it was.
    @Test func theChoicesLoadWithDefaultsForWhatIsMissingAndRoundTrip() throws {
        let none = try JSONDecoder().decode(HomePageChoices.self, from: Data("{}".utf8))
        #expect(none == HomePageChoices())
        // Switches an older try wrote (tip, defaultBrowser, iPhoneTabs) are passed over.
        let some = try JSONDecoder().decode(HomePageChoices.self, from: Data(#"{"greeting": true, "whatsNew": "nonsense", "tip": false, "defaultBrowser": false, "iPhoneTabs": true}"#.utf8))
        #expect(some.greeting && some.whatsNew && !some.sites)
        var c = HomePageChoices()
        c.add(FrequentSites.Site(host: "figma.com", url: "https://figma.com/", title: "Figma"))
        c.defaultBrowserTrial = DefaultBrowserTrial(started: Date(timeIntervalSince1970: 1_800_000_000), previousApp: "/Applications/Safari.app")
        c.whatsNewDismissed = "0.1.70"
        c.noteUpdate(to: "0.1.71")
        c.defaultBrowserSnoozedUntil = Date(timeIntervalSince1970: 1_800_100_000)
        let back = try JSONDecoder().decode(HomePageChoices.self, from: JSONEncoder().encode(c))
        #expect(back == c)
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.homePage == HomePageChoices())
    }

    /// Review, 11 Dec 2026: one hand-edited or damaged site in settings.json drops only that one, not every card.
    @Test func aBadAddedSiteLosesOnlyItself() throws {
        let json = #"{"pinnedSites": [{"host": "a.com", "url": "https://a.com/", "title": "A"}, {"host": "b.com"}, 7, {"host": "c.com", "url": "https://c.com/", "title": "C"}]}"#
        let c = try JSONDecoder().decode(HomePageChoices.self, from: Data(json.utf8))
        #expect(c.pinnedSites.map(\.host) == ["a.com", "c.com"])
        let notAList = try JSONDecoder().decode(HomePageChoices.self, from: Data(#"{"pinnedSites": "x"}"#.utf8))
        #expect(notAList.pinnedSites.isEmpty)
    }

    /// Review, 11 Dec 2026: the row shows eight at most, so Add Website… stops at eight rather than saving a ninth that
    /// never shows; a site already there can still be added again (it moves to the end).
    @Test func addingStopsAtEight() {
        func s(_ h: String) -> FrequentSites.Site { .init(host: h, url: "https://\(h)/", title: h) }
        var c = HomePageChoices()
        for i in 0..<FrequentSites.limit { #expect(c.canAdd(s("s\(i)"))); c.add(s("s\(i)")) }
        #expect(!c.canAdd(s("ninth")))
        c.add(s("ninth"))
        #expect(c.pinnedSites.count == FrequentSites.limit && !c.pinnedSites.contains(s("ninth")))
        #expect(c.canAdd(s("s0")))
        c.add(s("s0"))
        #expect(c.pinnedSites.last == s("s0") && c.pinnedSites.count == FrequentSites.limit)
    }

    /// Review, 11 Dec 2026: Set Cra as Default ends a week's try left from before, so the page never asks "You've had Cra
    /// as your default browser for a week" right after it, and the bar's snooze goes too.
    @Test func settingCraAsDefaultEndsAnOldTry() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var c = HomePageChoices()
        c.defaultBrowserTrial = DefaultBrowserTrial(started: start, previousApp: "/Applications/Safari.app")
        c.defaultBrowserSnoozedUntil = start
        let later = start.addingTimeInterval(9 * 86_400)
        #expect(HomeDefaultBrowser.bar(isDefault: true, snoozedUntil: nil, trial: c.defaultBrowserTrial, previousName: "Safari", now: later)
                == .trialEnded(previous: "Safari"))
        c.choseCraAsDefault()
        #expect(c.defaultBrowserTrial == nil && c.defaultBrowserSnoozedUntil == nil)
        #expect(HomeDefaultBrowser.bar(isDefault: true, snoozedUntil: nil, trial: c.defaultBrowserTrial, previousName: "Safari", now: later) == .none)
    }

    /// Review, 11 Dec 2026: What's New stays until dismissed, not only on the first launch after the update; a later
    /// update replaces it, and a dismissed one stays away.
    @Test func whatsNewStaysUntilDismissed() {
        var c = HomePageChoices()
        #expect(HomeWhatsNew.version(updatedTo: nil, choices: c) == nil)
        c.noteUpdate(to: "1.0.0")
        #expect(HomeWhatsNew.version(updatedTo: "1.0.0", choices: c) == "1.0.0")
        // The next launch: the updater no longer says, the line still shows.
        #expect(HomeWhatsNew.version(updatedTo: nil, choices: c) == "1.0.0")
        c.whatsNewDismissed = "1.0.0"
        #expect(HomeWhatsNew.version(updatedTo: nil, choices: c) == nil)
        #expect(HomeWhatsNew.version(updatedTo: "1.0.0", choices: c) == nil)
        c.noteUpdate(to: "1.0.1")
        #expect(HomeWhatsNew.version(updatedTo: nil, choices: c) == "1.0.1")
        c.noteUpdate(to: "")
        #expect(c.whatsNewVersion == "1.0.1")
    }

    /// Add Website… (right-click the page): what's typed becomes a card at the end of the row, and the row turns on.
    @Test func aTypedWebsiteBecomesACardAndTurnsTheRowOn() {
        let figma = HomePage.site(typed: " figma.com ")
        #expect(figma == FrequentSites.Site(host: "figma.com", url: "https://figma.com/", title: "Figma"))
        // The page as typed, and the name given (11 Dec 2026: a card can open a page, not only a front page).
        #expect(HomePage.site(typed: "http://www.example.org/page?x=1") == FrequentSites.Site(host: "example.org", url: "http://www.example.org/page?x=1", title: "Example"))
        #expect(HomePage.site(typed: "GitHub.com/VictorKildahl/cra", name: " Cra repo ")
            == FrequentSites.Site(host: "github.com", url: "https://github.com/VictorKildahl/cra", title: "Cra repo"))
        #expect(HomePage.site(typed: "") == nil)
        #expect(HomePage.site(typed: "not a site") == nil)
        #expect(HomePage.site(typed: "word") == nil)
        #expect(HomePage.site(typed: "ftp://files.example.com") == nil)
        var c = HomePageChoices()
        #expect(!c.sites)
        c.add(figma!)
        c.add(FrequentSites.Site(host: "github.com", url: "https://github.com/", title: "GitHub"))
        c.add(figma!)
        #expect(c.sites && c.pinnedSites.map(\.host) == ["github.com", "figma.com"])
    }

    /// A card's right-click (Victor, 10 Dec 2026): Edit… changes its address and name where it sits, Remove keeps it
    /// away, Move Left and Move Right step it along the row.
    @Test func aCardIsEditedInPlaceRemovedAndMoved() {
        let alpha = FrequentSites.Site(host: "alpha.example", url: "https://alpha.example/", title: "Alpha")
        let mail = FrequentSites.Site(host: "mail.example", url: "https://mail.example/inbox", title: "Mail")
        let beta = FrequentSites.Site(host: "beta.example", url: "https://beta.example/", title: "Beta")
        // A visited card edited to another site: pinned in its place, the old host hidden, the row's order kept.
        var e = HomeSites.edit(alpha, to: mail, row: ["beta.example", "alpha.example", "gamma.example"], pinned: [beta], hidden: ["mail.example"])
        #expect(e.pinned == [beta, mail])
        #expect(e.order == ["beta.example", "mail.example", "gamma.example"])
        #expect(e.hidden == ["alpha.example"])
        #expect(HomeSites.arrange(top: [alpha, beta], pinned: e.pinned, hidden: e.hidden, order: e.order).map(\.host) == ["beta.example", "mail.example"])
        // A pinned card renamed: the same pin, its name changed, nothing hidden.
        let renamed = FrequentSites.Site(host: "beta.example", url: "https://beta.example/", title: "B")
        e = HomeSites.edit(beta, to: renamed, row: ["beta.example"], pinned: [beta, mail], hidden: [])
        #expect(e.pinned == [renamed, mail] && e.order == ["beta.example"] && e.hidden.isEmpty)
        // Edited to a site already on the row: one card for it, where the edited one was.
        e = HomeSites.edit(alpha, to: beta, row: ["beta.example", "alpha.example"], pinned: [beta], hidden: [])
        #expect(e.pinned == [beta] && e.order == ["beta.example"] && e.hidden == ["alpha.example"])
        let r = HomeSites.remove(mail, pinned: [beta, mail], hidden: ["x.example"])
        #expect(r.pinned == [beta] && r.hidden == ["x.example", "mail.example"])
        #expect(HomeSites.move("b", by: 1, in: ["a", "b", "c"]) == ["a", "c", "b"])
        #expect(HomeSites.move("b", by: -1, in: ["a", "b", "c"]) == ["b", "a", "c"])
        #expect(HomeSites.move("c", by: 1, in: ["a", "b", "c"]) == nil)
        #expect(HomeSites.move("a", by: -1, in: ["a", "b", "c"]) == nil)
    }

    /// What's New is the line under the search, Victor's pick of five (10 Dec 2026); the pick the trial kept goes.
    @Test func whatsNewIsOneLineAndAPickFromBeforeIsIgnored() throws {
        #expect(HomeWhatsNew.text(version: "0.1.71") == "Cra 0.1.71 is here")
        #expect(HomeWhatsNew.seeLabel == "See What's New")
        // A file written while the five designs were tried still loads, its pick left out.
        let old = try JSONDecoder().decode(HomePageChoices.self, from: Data(#"{"whatsNewDesign": "corner", "whatsNew": false}"#.utf8))
        #expect(!old.whatsNew)
        #expect(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("whatsNewDesign") == false)
    }

    /// The Default Browser bar (after Dia's, Victor 10 Dec 2026): it asks while another browser has the links, until its
    /// × or its switch puts it away; a week's try runs quietly, then asks whether to keep Cra or switch back.
    @Test func theDefaultBrowserBarAsksTriesForAWeekThenAsksToKeepIt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func bar(_ isDefault: Bool, snoozedUntil: Date? = nil, trial: DefaultBrowserTrial? = nil, at t: Date = now) -> HomeDefaultBrowser.Bar {
            HomeDefaultBrowser.bar(isDefault: isDefault, snoozedUntil: snoozedUntil, trial: trial, previousName: "Google Chrome", now: t)
        }
        #expect(bar(false) == .ask)
        #expect(bar(true) == .none)
        // Its × keeps it away for a week, then it asks again: it can't be switched off (Victor, 10 Dec 2026).
        let snoozed = HomeDefaultBrowser.snooze(from: now)
        #expect(bar(false, snoozedUntil: snoozed, at: now.addingTimeInterval(6 * 86400)) == .none)
        #expect(bar(false, snoozedUntil: snoozed, at: now.addingTimeInterval(7 * 86400)) == .ask)
        let trial = DefaultBrowserTrial(started: now, previousApp: "/Applications/Google Chrome.app")
        #expect(bar(true, trial: trial, at: now.addingTimeInterval(6 * 86400)) == .none)
        #expect(bar(true, trial: trial, at: now.addingTimeInterval(7 * 86400)) == .trialEnded(previous: "Google Chrome"))
        // Another browser took the links back during the week: the bar asks again as before.
        #expect(bar(false, trial: trial, at: now.addingTimeInterval(86400)) == .ask)
        #expect(HomeDefaultBrowser.switchBackLabel(previous: "Google Chrome") == "Switch Back to Chrome")
        #expect(HomeDefaultBrowser.switchBackLabel(previous: "Brave Browser") == "Switch Back to Brave")
        #expect(HomeDefaultBrowser.switchBackLabel(previous: nil) == "Switch Back")
    }

    @Test func theGreetingFollowsTheHour() {
        #expect(HomeGreeting.text(hour: 4) == "Good night")
        #expect(HomeGreeting.text(hour: 5) == "Good morning")
        #expect(HomeGreeting.text(hour: 13) == "Good afternoon")
        #expect(HomeGreeting.text(hour: 18) == "Good evening")
        #expect(HomeGreeting.text(hour: 23) == "Good night")
    }

    @Test func aDraggedRowKeepsItsOrderAheadOfNewSitesAndSkipsOnesThatWent() {
        func site(_ h: String) -> FrequentSites.Site { .init(host: h, url: "https://\(h)/", title: h) }
        let top = ["a", "b", "c", "d"].map(site)
        // No order: the pins first, then the most visited.
        #expect(HomeSites.arrange(top: top, pinned: [site("p")], hidden: []).map(\.host) == ["p", "a", "b", "c", "d"])
        // Dragged into c, p, a: those first in that order, then the others as they rank; a host that went is skipped.
        #expect(HomeSites.arrange(top: top, pinned: [site("p")], hidden: [], order: ["c", "gone", "p", "a"]).map(\.host)
                == ["c", "p", "a", "b", "d"])
        // Hidden stays hidden whatever the order, and the limit still holds.
        #expect(HomeSites.arrange(top: top, pinned: [], hidden: ["c"], order: ["c", "d"], limit: 3).map(\.host) == ["d", "a", "b"])
    }

    @Test func aDraggedCardLandsInTheNearestSlotAndTheOthersCloseUp() {
        let slots = (0..<4).map { CGRect(x: CGFloat($0) * 92, y: 0, width: 84, height: 86) }
        #expect(HomeSites.dropIndex(x: -50, slots: slots) == 0)
        #expect(HomeSites.dropIndex(x: 92 + 42 + 40, slots: slots) == 1)
        #expect(HomeSites.dropIndex(x: 2 * 92 + 42 - 20, slots: slots) == 2)
        #expect(HomeSites.dropIndex(x: 10_000, slots: slots) == 3)
        #expect(HomeSites.dropIndex(x: 10, slots: []) == 0)
        #expect(HomeSites.moving(["a", "b", "c", "d"], from: 0, to: 2) == ["b", "c", "a", "d"])
        #expect(HomeSites.moving(["a", "b", "c", "d"], from: 3, to: 0) == ["d", "a", "b", "c"])
        #expect(HomeSites.moving(["a", "b"], from: 0, to: 9) == ["b", "a"])
        #expect(HomeSites.moving(["a", "b"], from: 5, to: 0) == ["a", "b"])
    }

    @Test func theBarsButtonsGiveWayOneByOneOnANarrowBarAndNeverOverlap() {
        func row(_ w: CGFloat) -> RiseLayout.ButtonRow {
            RiseLayout.buttonRow(barWidth: w, chip: 150, scopes: [70, 82], mic: 32, go: 72)
        }
        // Wide: everything, Go at its 99 pt.
        #expect(row(652) == .init(scopes: 2, chipCompact: false, mic: true, goWidth: 99))
        // Narrower: Actions goes, then Tabs, then Go narrows, then the chip keeps its arrow, then the mic goes.
        #expect(row(420).scopes == 1)
        #expect(row(340) == .init(scopes: 0, chipCompact: false, mic: true, goWidth: 99))
        #expect(row(300) == .init(scopes: 0, chipCompact: false, mic: true, goWidth: 72))
        #expect(row(250) == .init(scopes: 0, chipCompact: true, mic: true, goWidth: 72))
        #expect(row(150) == .init(scopes: 0, chipCompact: true, mic: false, goWidth: 72))
        // What shows always fits, down to the arrow and Go.
        for w in stride(from: 160, through: 700, by: 7) {
            let r = row(CGFloat(w))
            var used = (r.chipCompact ? RiseLayout.compactChip : 150) + 8 + r.goWidth + (r.mic ? 40 : 0)
            used += [70, 82].prefix(r.scopes).reduce(0) { $0 + 8 + $1 }
            #expect(used <= CGFloat(w) - 29)
        }
    }

    /// The search bar's buttons are Cra's DialogButtons (Victor, 17 Dec 2026): Go keeps its own width, and the chip that
    /// keeps only its arrow is as wide as that button is.
    @Test func dialogButtonsKeepTheirOwnWidths() {
        func row(_ w: CGFloat) -> RiseLayout.ButtonRow {
            RiseLayout.buttonRow(barWidth: w, chip: 140, scopes: [], mic: 30, go: 74, goMinimum: 0, compactChip: 38)
        }
        #expect(row(652) == .init(scopes: 0, chipCompact: false, mic: true, goWidth: 74))
        // 140 + 8 + 74 + 38 = 260 fits 289; 38 + 8 + 74 + 38 = 158 fits 187, not 186.
        #expect(row(289) == .init(scopes: 0, chipCompact: false, mic: true, goWidth: 74))
        #expect(row(288).chipCompact)
        #expect(row(187) == .init(scopes: 0, chipCompact: true, mic: true, goWidth: 74))
        #expect(row(186) == .init(scopes: 0, chipCompact: true, mic: false, goWidth: 74))
    }


    @Test func extrasStackUnderTheSitesAndStopWhereTheyNoLongerFit() {
        let tops = RiseLayout.stack(heights: [20, 60, 40, 20], top: 100, bottom: 200, gap: 10)
        #expect(tops == [100, 130, nil, nil])
        #expect(RiseLayout.stack(heights: [20], top: 100, bottom: 110) == [nil])
    }
}

struct HomeExtrasContentTests {
    /// The tip's shortcut comes as key caps (Victor, 10 Dec 2026: keycaps like the tooltips').
    @Test func theTipTurnsOverOnlyThoseWithAShortcut() {
        let keys: (String) -> [String]? = { ["copyURL": ["⇧", "⌘", "C"], "toggleSidebar": ["⌘", "S"]][$0] }
        let first = HomeTips.tip(0, keys: keys)
        #expect(first?.keys == ["⌘", "S"] && first?.text == "hides the sidebar")
        #expect(HomeTips.tip(1, keys: keys)?.keys == ["⇧", "⌘", "C"])
        #expect(HomeTips.tip(2, keys: keys)?.keys == ["⌘", "S"])
        #expect(HomeTips.tip(-1, keys: keys)?.keys == ["⇧", "⌘", "C"])
        #expect(HomeTips.tip(0, keys: { (_: String) -> [String]? in nil }) == nil)
    }

    @Test func tipsTranslateTheSelectedActionAndKeepCustomKeys() {
        let catalog = L10nCatalog(language: "zh-Hans", strings: ["copies the page's link": "复制当前网页的链接"])
        let keys: (String) -> String? = { ["toggleSidebar": "⌘S", "copyURL": "⌥C"][$0] }
        let tip = HomeTips.tip(1, catalog: catalog, keys: keys)
        #expect(tip?.keys == "⌥C")
        #expect(tip?.text == "复制当前网页的链接")
        #expect(HomeTips.tip(2, catalog: catalog, keys: keys)?.text == "hides the sidebar")
    }

    /// Victor's list (10 Dec 2026): Hide Sidebar first, and no split view, recent tab, capture or meeting tips.
    @Test func theTipsStartWithTheSidebarAndLeaveOutFour() {
        #expect(HomeTips.all.first?.action == "toggleSidebar")
        #expect(HomeTips.tip(0, keys: { _ in "⌘S" })?.text == "hides the sidebar")
        let actions = Set(HomeTips.all.map(\.action))
        #expect(actions.isDisjoint(with: ["addSplitView", "recentTab", "capturePage", "joinNextMeeting"]))
        #expect(HomeTips.all.map(\.action) == ["toggleSidebar", "newLittleWindow", "reopenClosedTab", "copyURL", "nextSpace", "pinTab",
                                                "pasteAndGo", "pictureInPicture"])
    }

    /// Victor, 11 Dec 2026: the row isn't filled up to eight from history. Nothing shows until a site is added, then only
    /// the sites added, in the order they were added or dragged into, however few (siteFrames centres them).
    @Test func theRowHoldsOnlyTheSitesAdded() {
        func s(_ h: String) -> FrequentSites.Site { .init(host: h, url: "https://\(h)/", title: h) }
        #expect(HomeSites.row(added: []).isEmpty)
        #expect(HomeSites.row(added: [s("a"), s("b")]).map(\.host) == ["a", "b"])
        #expect(HomeSites.row(added: [s("a"), s("b"), s("c")], order: ["c", "gone", "a"]).map(\.host) == ["c", "a", "b"])
        // Still no more than eight, the most the row is ever drawn with.
        #expect(HomeSites.row(added: (0..<10).map { s("s\($0)") }).count == FrequentSites.limit)
        let two = RiseLayout.siteFrames(cardWidth: 1000, cardHeight: 800, count: 2)
        #expect(two.count == 2 && abs((two[0].minX + two[1].maxX) / 2 - 500) <= 1)
    }

    @Test func pinnedSitesComeFirstAndTheRowStaysItsLength() {
        func s(_ h: String) -> FrequentSites.Site { .init(host: h, url: "https://\(h)/", title: h) }
        let row = HomeSites.arrange(top: [s("a"), s("b"), s("c")], pinned: [s("c"), s("z"), s("h")], hidden: ["h"], limit: 3)
        #expect(row.map(\.host) == ["c", "z", "a"])
    }
}
