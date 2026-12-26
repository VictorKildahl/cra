import Foundation
import CraCore
import Testing

/// Arc's Copy URL (⇧⌘C) copies "the current tab's URL without trackers" (Help ▸ Essential
/// Keyboard Shortcuts, Arc 1.172); Copy URL as Quote (⌃⇧⌘C) copies the selection with a link to it.
struct CleanURLTests {
    @Test func markdownCleansOnlyTheDestination() {
        let url = "https://example.com/read?utm_source=chatgpt.com&id=a%2Fb&fbclid=x#notes"
        #expect(CleanURL.markdown(title: "About utm_source", url: url)
            == "[About utm_source](https://example.com/read?id=a%2Fb#notes)")
    }

    @Test func dropsTrackingParameters() {
        #expect(CleanURL.withoutTrackers("https://example.com/a?utm_source=x&utm_medium=y&id=4&fbclid=abc")
            == "https://example.com/a?id=4")
        #expect(CleanURL.withoutTrackers("https://shop.example/p?gclid=1&msclkid=2&mc_eid=3&_hsenc=4&igshid=5")
            == "https://shop.example/p")
    }

    /// A link from a newsletter, shared on: every utm_ key and the click id go, what the page needs stays (#1517).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1517"))
    func aSharedLinkLosesItsCampaignKeys() {
        #expect(CleanURL.withoutTrackers(
            "https://news.example/story?id=7&utm_source=newsletter&utm_medium=email&utm_campaign=dec&utm_term=b&utm_content=top&fbclid=abc")
            == "https://news.example/story?id=7")
        #expect(CleanURL.links(["https://news.example/story?utm_source=x&utm_id=1"]) == "https://news.example/story")
    }

    /// A Google Ads click lands with `gad_source` and `gad_campaignid`, a Google Shopping one with `srsltid`:
    /// Arc's Copy URL leaves them out, and Cra kept them (#1517, 12 Dec).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1517"))
    func aGoogleAdsLinkLosesItsAdKeys() {
        #expect(CleanURL.withoutTrackers(
            "https://www.br.dk/produkter/lavalampe-i-metal-blaa-og-groen/200141406/?gad_source=1&gad_campaignid=18305242518")
            == "https://www.br.dk/produkter/lavalampe-i-metal-blaa-og-groen/200141406/")
        #expect(CleanURL.withoutTrackers("https://shop.example/p/4?size=m&srsltid=AfmBOo&gad_source=5")
            == "https://shop.example/p/4?size=m")
    }

    /// The rest of Arc's list of analytics keys, read from Arc 1.177's binary: the exact keys, and the
    /// prefixes that start a family (`hsa_`, `matomo_`, `mtm_`, `piwik_`, `pk_`).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1517"))
    func arcsAnalyticsKeysGoToo() {
        let keys = ["_bta_c", "_bta_tid", "_ke", "_openstat", "ef_id", "epik", "gdffi", "gdfms", "gdftrk", "igsh", "mkwid",
                    "pcrid", "s_kwcid", "sb_referer_host", "soc_src", "soc_trk", "cm_mmc",
                    "hsa_acc", "matomo_campaign", "mtm_source", "piwik_kwd", "pk_campaign"]
        for key in keys {
            #expect(CleanURL.withoutTrackers("https://example.com/a?id=4&\(key)=x") == "https://example.com/a?id=4", "\(key)")
        }
    }

    /// Reddit's Share button adds `share_id`, which says who shared the link, beside its utm_ keys: it goes on Reddit's own
    /// addresses. On another site `share_id` can be the page itself (a shared file), so it stays there (#1517, 22 Dec).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1517"))
    func aRedditShareLinkLosesItsShareID() {
        let post = "https://www.reddit.com/r/swift/comments/abc/a_post/"
        #expect(CleanURL.withoutTrackers(
            post + "?share_id=Xy12&utm_content=1&utm_medium=ios_app&utm_name=ioscss&utm_source=share&utm_term=1") == post)
        #expect(CleanURL.withoutTrackers("https://reddit.com/r/swift/?sort=new&share_id=Xy12#top") == "https://reddit.com/r/swift/?sort=new#top")
        #expect(CleanURL.withoutTrackers("https://OLD.Reddit.com:443/r/swift/?Share_ID=Xy12") == "https://OLD.Reddit.com:443/r/swift/")
        for url in ["https://files.example/open?share_id=Xy12", "https://notreddit.com/a?share_id=1", "https://reddit.com.evil.example/a?share_id=1",
                    "https://example.com/?to=www.reddit.com&share_id=1"] {
            #expect(CleanURL.withoutTrackers(url) == url)
        }
    }

    @Test func keepsTheFragmentAndOrder() {
        #expect(CleanURL.withoutTrackers("https://example.com/?b=2&utm_campaign=z&a=1#top")
            == "https://example.com/?b=2&a=1#top")
    }

    @Test func leavesQuestionMarksInsideTheFragmentAlone() {
        #expect(CleanURL.withoutTrackers("https://example.com/?utm_source=1#section")
            == "https://example.com/#section")
        #expect(CleanURL.withoutTrackers("https://example.com/#/route?utm_source=1")
            == "https://example.com/#/route?utm_source=1")
        #expect(CleanURL.withoutTrackers("https://example.com/?utm_source=1&keep=2#/route?utm_medium=3")
            == "https://example.com/?keep=2#/route?utm_medium=3")
        #expect(CleanURL.withoutTrackers("https://example.com/#?utm_source=1")
            == "https://example.com/#?utm_source=1")
        #expect(CleanURL.withoutTrackers("https://example.com/?keep=1#/route?utm_source=2")
            == "https://example.com/?keep=1#/route?utm_source=2")
        #expect(CleanURL.withoutTrackers("https://example.com/?#?utm_source=1")
            == "https://example.com/?#?utm_source=1")
        #expect(CleanURL.withoutTrackers("http://#?utm_source=1")
            == "http://#?utm_source=1")
        #expect(CleanURL.withoutTrackers("https://www.reddit.com/#/r/swift?share_id=Xy12")
            == "https://www.reddit.com/#/r/swift?share_id=Xy12")
        #expect(CleanURL.withoutTrackers("https://www.reddit.com/r/swift/?share_id=Xy12#/tab?share_id=keep&utm_source=keep")
            == "https://www.reddit.com/r/swift/#/tab?share_id=keep&utm_source=keep")
        #expect(CleanURL.withoutTrackers("https://example.com/?utm_source=1#a#b?utm_medium=2")
            == "https://example.com/#a#b?utm_medium=2")
        #expect(CleanURL.withoutTrackers("https://example.com/#a?utm_source=1#b?utm_medium=2")
            == "https://example.com/#a?utm_source=1#b?utm_medium=2")
        #expect(CleanURL.markdown(title: "SPA", url: "https://example.com/#/route?utm_source=1")
            == "[SPA](https://example.com/#/route?utm_source=1)")
        #expect(CleanURL.links([
            "https://example.com/#/route?utm_source=1",
            "https://example.com/?utm_source=1#/route?utm_medium=2",
        ]) == "https://example.com/#/route?utm_source=1\nhttps://example.com/#/route?utm_medium=2")
    }

    @Test(arguments: ["https://example.com/", "https://example.com/?q=utm_source", "https://www.google.com/search?q=cra+browser",
                      "file:///Users/me/a.html", "chrome://settings", "not a url", "https://example.com/?utm=1"])
    func leavesEverythingElseAlone(url: String) {
        #expect(CleanURL.withoutTrackers(url) == url)
    }

    @Test func quotesTheSelectionWithALinkToIt() {
        #expect(CleanURL.quote("Hello, world", url: "https://example.com/post?utm_source=x")
            == "“Hello, world”\nhttps://example.com/post#:~:text=Hello%2C%20world")
    }

    @Test func longQuotesLinkByTheirEnds() {
        let text = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen"
        #expect(CleanURL.quote(text, url: "https://example.com/#old")
            == "“\(text)”\nhttps://example.com/#:~:text=one%20two%20three%20four%20five,eleven%20twelve%20thirteen%20fourteen%20fifteen")
    }

    @Test func squeezesWhitespaceAndEscapesFragmentSyntax() {
        #expect(CleanURL.quote("  a-b &\n c  ", url: "https://example.com/")
            == "“a-b & c”\nhttps://example.com/#:~:text=a%2Db%20%26%20c")
    }

    @Test func nothingSelectedIsNoQuote() {
        #expect(CleanURL.quote(" \n ", url: "https://example.com/") == nil)
    }
}

/// Arc's ⇧⌘C with several tabs picked in the sidebar copies every picked tab's link, one per line
/// ("Copied item links": "the links for the multi-selection have been copied", Arc 1.172).
struct CopiedLinksTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    @Test(.bug("https://github.com/crabrowser/cra/issues/322"))
    func severalPicksCopyEveryPickInSidebarOrder() {
        #expect(CleanURL.tabsToCopy(picked: [c, a], listed: [a, b, c, d], open: b) == [a, c])
        #expect(CleanURL.links(["https://a.example/?utm_source=x", "https://c.example/"])
            == "https://a.example/\nhttps://c.example/")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/322"))
    func noPicksCopyTheOpenTab() {
        #expect(CleanURL.tabsToCopy(picked: [], listed: [a, b], open: b) == [b])
        #expect(CleanURL.tabsToCopy(picked: [], listed: [a, b], open: nil) == [])
        #expect(CleanURL.links(["https://b.example/?fbclid=1"]) == "https://b.example/")
    }

    /// A pick hidden since (its folder closed) still counts, as ⌘W still closes it; it goes after
    /// the listed picks.
    @Test(.bug("https://github.com/crabrowser/cra/issues/322"))
    func picksNoLongerListedFollowTheListedOnes() {
        #expect(CleanURL.tabsToCopy(picked: [d, b], listed: [a, b, c], open: a) == [b, d])
    }
}
