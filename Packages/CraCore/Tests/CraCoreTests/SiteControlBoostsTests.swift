import CraCore
import Testing

/// The Boosts the Site Control Center offers (#478, #2309).
struct SiteControlBoostsTests {
    /// Over a tab's website, the list and the editor (New Boost, the chevrons).
    @Test func aTabsWebsiteHasTheListAndTheEditor() {
        #expect(SiteControlBoosts.parts(boostsOn: true, website: true, inPeek: false) == .init(list: true, edit: true))
    }

    /// A Peek's popover lists the site's boosts with their switches, as Arc's does (giladgd, #2309); Cra left the
    /// whole section out. The editor, which works on the tab's page, stays out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2309"))
    func aPeekListsTheSitesBoostsWithoutTheEditor() {
        #expect(SiteControlBoosts.parts(boostsOn: true, website: true, inPeek: true) == .init(list: true, edit: false))
    }

    /// Boosts off in Settings, or a page that isn't a website: none of it.
    @Test func boostsOffOrNotAWebsiteHasNone() {
        for inPeek in [false, true] {
            #expect(SiteControlBoosts.parts(boostsOn: false, website: true, inPeek: inPeek) == .init(list: false, edit: false))
            #expect(SiteControlBoosts.parts(boostsOn: true, website: false, inPeek: inPeek) == .init(list: false, edit: false))
        }
    }
}
