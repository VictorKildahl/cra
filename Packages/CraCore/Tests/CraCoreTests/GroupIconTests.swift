import CraCore
import Foundation
import Testing

/// Open folders on cards: the icon a group in Today or in Pinned shows, a site's logo or one the person picked, never a
/// folder; a live folder and a Tidy Tabs group keep their glyph, and with cards off every group keeps Arc's look.
struct GroupIconTests {
    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    func tab(_ host: String, parent: UUID, custom: String? = nil) -> SidebarItem {
        var t = SidebarItem.tab("https://\(host)/", parent: parent)
        if var d = t.tab {
            d.faviconKey = host
            d.customIconKey = custom
            t.data = .tab(d)
        }
        return t
    }

    /// A space's Pinned and Today. In Today: Project holds a split first, then the group Design; Trip has an icon picked;
    /// Group 1 is a ⌘-click group a Today tab started, the tab first in it; Group 2 a ⌘-click group of a pinned tab's
    /// links; Reading a Tidy Tabs group; Empty holds only the empty group Inner. In Pinned: Work, a folder with a tab
    /// and an icon saved, and Pull Requests, a live folder with an icon saved as well.
    struct Sidebar {
        var items: [SidebarItem] = []
        var project, design, trip, group1, group2, reading, empty, inner, work, live: SidebarItem
        var pane, designTab, tripTab, source, link, pinnedSource, readingTab, workTab: SidebarItem
    }

    func sidebar() -> Sidebar {
        var pinned = SidebarItem.container(.pinned(spaceID: UUID()))
        var today = SidebarItem.container(.today(spaceID: UUID()))
        var project = SidebarItem.folder("Project", parent: today.id)
        var split = SidebarItem.split(parent: project.id)
        let pane = tab("docs.example", parent: split.id, custom: "custom-emoji-docs")
        split.children = [pane.id]
        var design = SidebarItem.folder("Design", parent: project.id)
        let designTab = tab("figma.example", parent: design.id)
        design.children = [designTab.id]
        project.children = [split.id, design.id]
        var trip = SidebarItem.folder("Trip", parent: today.id)
        trip.groupIconKey = "custom-emoji-trip"
        let tripTab = tab("booking.example", parent: trip.id)
        trip.children = [tripTab.id]
        var group1 = SidebarItem.folder("Group 1", parent: today.id)
        group1.linkGroup = true
        let source = tab("search.example", parent: group1.id), link = tab("wiki.example", parent: group1.id)
        group1.children = [source.id, link.id]
        let pinnedSource = tab("news.example", parent: pinned.id)
        var group2 = SidebarItem.folder("Group 2", parent: today.id)
        group2.linkGroup = true
        group2.linkGroupSource = pinnedSource.id
        let a = tab("a.example", parent: group2.id), b = tab("b.example", parent: group2.id)
        group2.children = [a.id, b.id]
        var reading = SidebarItem.tabGroup("Reading", parent: today.id)
        let readingTab = tab("blog.example", parent: reading.id)
        reading.children = [readingTab.id]
        var empty = SidebarItem.folder("Empty", parent: today.id)
        let inner = SidebarItem.folder("Inner", parent: empty.id)
        empty.children = [inner.id]
        var work = SidebarItem.folder("Work", parent: pinned.id)
        work.groupIconKey = "custom-emoji-work"
        let workTab = tab("mail.example", parent: work.id)
        work.children = [workTab.id]
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        live.groupIconKey = "custom-emoji-live"
        let prTab = tab("github.com", parent: live.id)
        live.children = [prTab.id]
        pinned.children = [pinnedSource.id, work.id, live.id]
        today.children = [project.id, trip.id, group1.id, group2.id, reading.id, empty.id]
        var s = Sidebar(project: project, design: design, trip: trip, group1: group1, group2: group2, reading: reading, empty: empty,
                        inner: inner, work: work, live: live, pane: pane, designTab: designTab, tripTab: tripTab, source: source,
                        link: link, pinnedSource: pinnedSource, readingTab: readingTab, workTab: workTab)
        s.items = [pinned, today, project, split, pane, design, designTab, trip, tripTab, group1, source, link, pinnedSource,
                   group2, a, b, reading, readingTab, empty, inner, work, workTab, live, prTab]
        return s
    }

    /// On cards, a group in Today: the icon picked first; any other group, a ⌘-click group too, its first tab as that
    /// tab's row shows it, its own icon too, through a split or a group inside it; a group with no tab and nothing picked
    /// is empty. None of them shows a folder.
    @Test func onCardsAGroupInTodayShowsALogoOrItsPickedIconNeverAFolder() {
        let s = sidebar(), all = lookup(s.items)
        func shown(_ g: SidebarItem) -> GroupIcon { GroupIcon.shown(g, item: all, cards: true) }
        #expect(shown(s.trip) == .picked("custom-emoji-trip"))
        #expect(shown(s.group1) == .tab(s.source.id, key: "search.example"))
        #expect(shown(s.group2) == .tab(s.group2.children[0], key: "a.example"))
        #expect(shown(s.project) == .tab(s.pane.id, key: "custom-emoji-docs"))
        #expect(shown(s.design) == .tab(s.designTab.id, key: "figma.example"))
        #expect(shown(s.empty) == .empty)
        #expect(shown(s.inner) == .empty)
        for g in [s.trip, s.group1, s.group2, s.project, s.design, s.empty, s.inner] {
            #expect(shown(g) != .folder, "\(g.title ?? "")")
        }
    }

    /// On cards a folder or group in Pinned shows its icon by the rule a group in Today follows: the icon picked for it,
    /// else its first tab as that tab's row shows it, through a group inside it too, and an empty slot with no tab and
    /// nothing picked. A folder in Favorites, which only a damaged file holds, keeps Arc's glyph.
    @Test func onCardsAFolderInPinnedShowsItsIconAsAGroupInTodayDoes() {
        let s = sidebar(), all = lookup(s.items)
        #expect(GroupIcon.shown(s.work, item: all, cards: true) == .picked("custom-emoji-work"))
        var plain = s.work
        plain.groupIconKey = nil
        #expect(GroupIcon.shown(plain, item: all, cards: true) == .tab(s.workTab.id, key: "mail.example"))
        guard let pinned = s.work.parentID else { return #expect(Bool(false), "Work is in Pinned") }
        var reading = SidebarItem.folder("Reading", parent: pinned)
        var papers = SidebarItem.folder("Papers", parent: reading.id)
        let paper = tab("arxiv.example", parent: papers.id)
        papers.children = [paper.id]
        reading.children = [papers.id]
        let fresh = SidebarItem.folder("New Folder", parent: pinned)
        var favorites = SidebarItem.container(.favorites(spaceID: UUID()))
        var odd = SidebarItem.folder("Odd", parent: favorites.id)
        let oddTab = tab("odd.example", parent: odd.id)
        odd.children = [oddTab.id]
        favorites.children = [odd.id]
        let more = lookup(s.items + [reading, papers, paper, fresh, favorites, odd, oddTab])
        #expect(GroupIcon.shown(reading, item: more, cards: true) == .tab(paper.id, key: "arxiv.example"))
        #expect(GroupIcon.shown(papers, item: more, cards: true) == .tab(paper.id, key: "arxiv.example"))
        #expect(GroupIcon.shown(fresh, item: more, cards: true) == .empty)
        #expect(GroupIcon.shown(odd, item: more, cards: true) == .folder)
        #expect(GroupIcon.shown(reading, item: more, cards: false) == .folder, "cards off: Arc's glyph")
    }

    /// On cards a live folder keeps its glyph with its service's mark, whatever is saved on it, and a Tidy Tabs header
    /// keeps the glyph #1093 gives it, with no logo and no emoji.
    @Test func onCardsALiveFolderAndATidyTabsGroupKeepTheirGlyph() {
        let s = sidebar(), all = lookup(s.items)
        #expect(GroupIcon.shown(s.live, item: all, cards: true) == .folder)
        #expect(GroupIcon.shown(s.reading, item: all, cards: true) == .folder)
        var moved = s.live
        moved.parentID = s.trip.parentID
        #expect(GroupIcon.shown(moved, item: all, cards: true) == .folder, "a live folder in Today too")
    }

    /// Cards off: every group keeps Arc's look, a picked icon and a ⌘-click group's tab aside.
    @Test func withCardsOffEveryGroupKeepsArcsLook() {
        let s = sidebar(), all = lookup(s.items)
        for g in [s.trip, s.group1, s.group2, s.project, s.design, s.reading, s.empty, s.work, s.live] {
            #expect(GroupIcon.shown(g, item: all, cards: false) == .folder, "\(g.title ?? "")")
        }
    }

    /// Site icons on folders off (Discord, Ady): on cards every folder and group keeps Arc's folder in place of its first
    /// tab's logo, a ⌘-click group's tab and an empty group's slot, in Today as in Pinned; an icon picked for it still
    /// shows, and only that one opens a tab's picker, whose Remove gives the folder back. The switch is on by default,
    /// changes nothing with cards off, and the emoji Max adds still lands, as a pick of its own.
    @Test func withSiteIconsOffAFolderOnCardsKeepsArcsFolderSaveAnIconPicked() throws {
        let s = sidebar(), all = lookup(s.items)
        func shown(_ g: SidebarItem, cards: Bool = true) -> GroupIcon {
            GroupIcon.shown(g, item: all, cards: cards, siteIcons: false)
        }
        for g in [s.group1, s.group2, s.project, s.design, s.empty, s.inner, s.live, s.reading] {
            #expect(shown(g) == .folder, "\(g.title ?? "")")
            #expect(!GroupIcon.picksLikeATab(g, item: all, cards: true, siteIcons: false), "\(g.title ?? "")")
        }
        var plainWork = s.work
        plainWork.groupIconKey = nil
        #expect(shown(plainWork) == .folder)
        #expect(shown(s.trip) == .picked("custom-emoji-trip"))
        #expect(shown(s.work) == .picked("custom-emoji-work"))
        #expect(GroupIcon.picksLikeATab(s.trip, item: all, cards: true, siteIcons: false))
        var trip = s.trip
        GroupIcon.choose(.logo, on: &trip)
        #expect(shown(trip) == .folder, "Remove gives Arc's folder back")
        #expect(shown(s.trip, cards: false) == .folder)
        #expect(GroupIcon.shown(s.design, item: all, cards: true) == .tab(s.designTab.id, key: "figma.example"),
                "the default is Dia's logo")

        #expect(AppSettings().siteIconsOnFolders)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"folderCards": true}"#.utf8))
        #expect(old.siteIconsOnFolders, "a settings.json from before the switch keeps the logos")
        var off = AppSettings()
        off.siteIconsOnFolders = false
        #expect(try !JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off)).siteIconsOnFolders)
        #expect(UsageStats.reportedSettings.contains("siteIconsOnFolders"))
        #expect(SettingsIndex.entries.contains { $0.title == "Site icons on folders" })
        #expect(GroupEmoji.takes(s.design, item: all, cards: true), "the emoji Max adds is a pick of its own")
    }

    /// A ⌘-click group of a pinned tab's or a favorite's links shows its first link, as any group shows its first tab:
    /// the pinned tab or favorite is not in the group, so its logo (Gmail's, with its unread count) names none of its
    /// pages, and Dia 1.61.0 shows no site's logo on such a group either. A picked icon wins; a group whose pinned tab is
    /// gone, or that is no longer a ⌘-click group, shows its first tab as well.
    @Test func aCommandClickGroupOfAPinnedTabOrFavoriteShowsItsFirstLink() {
        let s = sidebar(), all = lookup(s.items), first = s.group2.children[0]
        #expect(GroupIcon.shown(s.group2, item: all, cards: true) == .tab(first, key: "a.example"))
        var favorites = SidebarItem.container(.favorites(spaceID: UUID()))
        let mail = tab("mail.example", parent: favorites.id)
        favorites.children = [mail.id]
        var fromFavorite = s.group2
        fromFavorite.linkGroupSource = mail.id
        #expect(GroupIcon.shown(fromFavorite, item: lookup(s.items + [favorites, mail]), cards: true)
                == .tab(first, key: "a.example"))
        var picked = s.group2
        picked.groupIconKey = "custom-emoji-picked"
        #expect(GroupIcon.shown(picked, item: all, cards: true) == .picked("custom-emoji-picked"))
        let gone = lookup(s.items.filter { $0.id != s.pinnedSource.id })
        #expect(GroupIcon.shown(s.group2, item: gone, cards: true) == .tab(first, key: "a.example"))
        var kept = s.group2
        kept.linkGroup = nil
        #expect(GroupIcon.shown(kept, item: all, cards: true) == .tab(first, key: "a.example"))
    }

    /// The command bar's Show in Sidebar row of a group draws the icon its sidebar row does: a picked icon's or a tab's
    /// picture, the globe while that is not on hand, and an empty group's dashed square, in Pinned too; a folder for a live
    /// folder, a Tidy Tabs group and with cards off.
    @Test func theCommandBarShowsAGroupAsTheSidebarDoes() {
        let s = sidebar(), all = lookup(s.items)
        func bar(_ g: SidebarItem, cards: Bool = true) -> String {
            let icon = GroupIcon.shown(g, item: all, cards: cards).commandBar
            return "\(icon.key ?? "-") \(icon.symbol)"
        }
        #expect(bar(s.trip) == "custom-emoji-trip globe")
        #expect(bar(s.design) == "figma.example globe")
        #expect(bar(s.group2) == "a.example globe")
        #expect(bar(s.empty) == "- square.dashed")
        #expect(bar(s.work) == "custom-emoji-work globe")
        for g in [s.live, s.reading] { #expect(bar(g) == "- folder", "\(g.title ?? "")") }
        #expect(bar(s.trip, cards: false) == "- folder")
        #expect(GroupIcon.easel(UUID()).commandBar.symbol == "pencil.and.scribble")
    }

    /// A group whose first tab is an easel shows Easel's glyph, as the easel's row does, and the icon picked for the
    /// easel once one is; a ⌘-click group of an easel's links shows its first link, as any ⌘-click group does.
    @Test func anEaselShowsAsItsRowDoes() {
        var today = SidebarItem.container(.today(spaceID: UUID()))
        var group = SidebarItem.folder("Sketches", parent: today.id)
        var easel = SidebarItem.tab(Easel(id: UUID()).url, title: "Plan", parent: group.id)
        let page = tab("a.example", parent: group.id)
        group.children = [easel.id, page.id]
        var links = SidebarItem.folder("Group 1", parent: today.id)
        links.linkGroup = true
        links.linkGroupSource = easel.id
        let a = tab("b.example", parent: links.id), b = tab("c.example", parent: links.id)
        links.children = [a.id, b.id]
        today.children = [group.id, links.id]
        let items = [today, group, page, links, a, b]
        #expect(GroupIcon.shown(group, item: lookup(items + [easel]), cards: true) == .easel(easel.id))
        #expect(GroupIcon.shown(links, item: lookup(items + [easel]), cards: true) == .tab(a.id, key: "b.example"))
        if var d = easel.tab {
            d.customIconKey = "custom-emoji-plan"
            easel.data = .tab(d)
        }
        #expect(GroupIcon.shown(group, item: lookup(items + [easel]), cards: true) == .tab(easel.id, key: "custom-emoji-plan"))
    }

    /// #1426: the logo a group gets on cards is only the icon it starts with. Arc's folder picked in Change Icon… shows,
    /// and stays, with the tab's logo still there to go back to; the picker keeps opening for it, so the folder can be
    /// changed again; and an emoji picked, or Remove, replaces the folder.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1426"))
    func theFolderCanBePickedInPlaceOfTheLogoAndChangedBack() {
        let s = sidebar(), all = lookup(s.items)
        var group1 = s.group1
        #expect(GroupIcon.shown(group1, item: all, cards: true) == .tab(s.source.id, key: "search.example"))
        #expect(GroupIcon.choose(.folder, on: &group1) == nil)
        #expect(GroupIcon.shown(group1, item: all, cards: true) == .folder)
        #expect(GroupIcon.picksLikeATab(group1, item: all, cards: true), "Change Icon… still offers the logo and icons")
        #expect(GroupEmoji.takes(group1, item: all, cards: true) == false, "no emoji asked for over the folder picked")
        #expect(GroupIcon.choose(.picked("custom-emoji-g1"), on: &group1) == nil)
        #expect(GroupIcon.shown(group1, item: all, cards: true) == .picked("custom-emoji-g1"))
        #expect(group1.groupShowsFolder == nil)
        #expect(GroupIcon.choose(.folder, on: &group1) == "custom-emoji-g1", "the emoji it replaces is thrown away")
        #expect(group1.groupIconKey == nil)
        #expect(GroupIcon.choose(.logo, on: &group1) == nil)
        #expect(GroupIcon.shown(group1, item: all, cards: true) == .tab(s.source.id, key: "search.example"))
        var trip = s.trip
        #expect(GroupIcon.choose(.logo, on: &trip) == "custom-emoji-trip")
        #expect(GroupIcon.shown(trip, item: all, cards: true) == .tab(s.tripTab.id, key: "booking.example"))
        var off = s.group1
        GroupIcon.choose(.folder, on: &off)
        #expect(GroupIcon.shown(off, item: all, cards: false) == .folder)
        #expect(!GroupIcon.picksLikeATab(s.live, item: all, cards: true), "a live folder keeps Arc's folder picker")
        #expect(!GroupIcon.picksLikeATab(s.group1, item: all, cards: false), "cards off: Arc's folder picker")
    }

    /// #1426: the folder picked is saved in sidebar.json, only when picked, and loads back; a sidebar.json without it
    /// loads as a group that shows its logo.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1426"))
    func theFolderPickedIsSavedOnlyWhenPicked() throws {
        var group = SidebarItem.folder("Trip", parent: UUID())
        let plain = String(decoding: try JSONEncoder().encode(group), as: UTF8.self)
        #expect(!plain.contains("groupShowsFolder"))
        GroupIcon.choose(.folder, on: &group)
        let data = try JSONEncoder().encode(group)
        #expect(String(decoding: data, as: UTF8.self).contains("\"groupShowsFolder\":true"))
        #expect(try JSONDecoder().decode(SidebarItem.self, from: data).groupShowsFolder == true)
        group.groupShowsFolder = false
        #expect(!String(decoding: try JSONEncoder().encode(group), as: UTF8.self).contains("groupShowsFolder"))
    }

    /// A group an extension made (Claude in Chrome's, `groupMaker`) shows that extension's icon in place of its first
    /// tab's logo, in Today and in Pinned, and with Site icons on folders off in place of Arc's folder, also in the command
    /// bar. A group with no maker, and any group with cards off, shows what it did.
    @Test func aGroupAnExtensionMadeShowsTheExtensionsIcon() {
        let s = sidebar(), all = lookup(s.items)
        func shown(_ g: SidebarItem, cards: Bool = true, siteIcons: Bool = true) -> GroupIcon {
            GroupIcon.shown(g, item: all, cards: cards, siteIcons: siteIcons, makerIcon: { $0 == "claude" })
        }
        var today = s.design, pinned = s.work, empty = s.empty
        today.groupMaker = "claude"
        pinned.groupMaker = "claude"
        pinned.groupIconKey = nil
        empty.groupMaker = "claude"
        for g in [today, pinned, empty] {
            #expect(shown(g) == .maker("claude"))
            #expect(shown(g, siteIcons: false) == .maker("claude"))
            #expect(shown(g, cards: false) == .folder)
        }
        #expect(shown(s.design) == .tab(s.designTab.id, key: "figma.example"), "a group the person made")
        #expect(shown(s.design, siteIcons: false) == .folder)
        #expect(shown(today).commandBar.key == ExtensionCommand.iconKey("claude"))
        #expect(shown(today).commandBar.symbol == "puzzlepiece.extension")
    }

    /// The extension removed, or its icon not readable: the group shows what it would without a maker.
    @Test func withoutItsExtensionsIconAGroupShowsItsLogoOrFolderAgain() {
        let s = sidebar(), all = lookup(s.items)
        var group = s.design
        group.groupMaker = "claude"
        #expect(GroupIcon.shown(group, item: all, cards: true, makerIcon: { _ in false }) == .tab(s.designTab.id, key: "figma.example"))
        #expect(GroupIcon.shown(group, item: all, cards: true, siteIcons: false, makerIcon: { _ in false }) == .folder)
        #expect(!GroupIcon.picksLikeATab(group, item: all, cards: true, siteIcons: false, makerIcon: { _ in false }))
    }

    /// What the person picks for an extension's group wins over the extension's icon: an icon, Arc's folder, or with Site
    /// icons on folders off a folder symbol. Remove gives the extension's icon back.
    @Test func anIconPickedWinsOverTheExtensions() {
        let s = sidebar(), all = lookup(s.items)
        func shown(_ g: SidebarItem, siteIcons: Bool = true) -> GroupIcon {
            GroupIcon.shown(g, item: all, cards: true, siteIcons: siteIcons, makerIcon: { _ in true })
        }
        func picksLikeATab(_ g: SidebarItem) -> Bool {
            GroupIcon.picksLikeATab(g, item: all, cards: true, siteIcons: false, makerIcon: { _ in true })
        }
        var group = s.design
        group.groupMaker = "claude"
        #expect(picksLikeATab(group), "with site icons off too, so the pick shows and Remove is there")
        GroupIcon.choose(.picked("custom-emoji-robot"), on: &group)
        #expect(shown(group) == .picked("custom-emoji-robot"))
        GroupIcon.choose(.folder, on: &group)
        #expect(shown(group) == .folder)
        GroupIcon.choose(.logo, on: &group)
        #expect(shown(group) == .maker("claude"))
        group.folderIconPick = .system("star")
        #expect(shown(group, siteIcons: false) == .folder)
        #expect(!picksLikeATab(group), "Arc's folder symbols, where the symbol is changed")
    }

    /// The extension is saved in sidebar.json with the group, so its icon is there after a relaunch, and only when set.
    @Test func theExtensionThatMadeAGroupIsSavedOnlyWhenSet() throws {
        var group = SidebarItem.folder("Claude", parent: UUID())
        #expect(!String(decoding: try JSONEncoder().encode(group), as: UTF8.self).contains("groupMaker"))
        group.groupMaker = "claude"
        #expect(try JSONDecoder().decode(SidebarItem.self, from: JSONEncoder().encode(group)).groupMaker == "claude")
    }
}
