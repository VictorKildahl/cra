import CraCore
import Testing

/// Which pages Notify Me may load unseen on a schedule.
struct PageWatchPolicyTests {
    @Test(arguments: ["https://shop.example.com/kettle", "http://news.ycombinator.com/", "HTTPS://Example.com/a?b=c#d",
                      "https://93.184.215.14/"])
    func webPagesMayBeWatched(url: String) {
        #expect(PageWatchPolicy.refusal(url: url, incognito: false) == nil)
        #expect(PageWatchPolicy.canWatch(url: url, incognito: false))
    }

    @Test(arguments: ["file:///Users/someone/page.html", "cra://settings", "chrome://history", "about:blank", "", "data:text/html,hi",
                      "javascript:alert(1)", "ftp://files.example.com/"])
    func onlyWebPages(url: String) {
        #expect(PageWatchPolicy.refusal(url: url, incognito: false) == .notAWebPage)
    }

    @Test func notFromAnIncognitoWindow() {
        #expect(PageWatchPolicy.refusal(url: "https://shop.example.com/kettle", incognito: true) == .incognito)
        #expect(!PageWatchPolicy.canWatch(url: "https://shop.example.com/kettle", incognito: true))
    }

    @Test(arguments: ["http://localhost:3000/", "http://127.0.0.1/", "http://192.168.1.1/", "http://10.0.0.2/admin", "http://172.20.0.1/",
                      "http://169.254.1.1/", "http://printer.local/", "http://router/", "http://[::1]/", "http://0x7f.1/",
                      "http://0177.0.0.1/", "http://nas.home.arpa/", "https://someone:secret@shop.example.com/"])
    func notOnThisMacOrTheLocalNetwork(url: String) {
        #expect(PageWatchPolicy.refusal(url: url, incognito: false) == .localNetwork)
    }

    @Test func eachRefusalSaysWhy() {
        let messages = [PageWatchPolicy.Refusal.notAWebPage, .incognito, .localNetwork].map(\.message)
        #expect(Set(messages).count == 3 && messages.allSatisfy { !$0.isEmpty })
    }

    // MARK: What a check loaded

    @Test(arguments: [("https://shop.example.com/kettle", 200), ("https://shop.example.com/kettle?ref=1", 0),
                      ("https://www.example.com/moved-here", 301), ("https://shop.example.com/login-help", 200)])
    func aLoadedPageBecomesTheSnapshot(final: String, status: Int) {
        #expect(PageWatchPolicy.loadRefusal(watchedURL: "https://shop.example.com/kettle", finalURL: final, status: status) == nil)
    }

    @Test func aRedirectOffTheWebOrIntoTheLocalNetworkIsRefused() {
        let watched = "https://shop.example.com/kettle"
        #expect(PageWatchPolicy.loadRefusal(watchedURL: watched, finalURL: "http://192.168.1.1/", status: 200) == .notAllowed(.localNetwork))
        #expect(PageWatchPolicy.loadRefusal(watchedURL: watched, finalURL: "chrome-error://chromewebdata/", status: 0) == .notAllowed(.notAWebPage))
    }

    @Test(arguments: [404, 429, 500, 503])
    func anErrorStatusIsRefused(status: Int) {
        let url = "https://shop.example.com/kettle"
        #expect(PageWatchPolicy.loadRefusal(watchedURL: url, finalURL: url, status: status) == .errorStatus(status))
    }

    @Test(arguments: ["https://accounts.google.com/v3/signin/identifier?continue=x", "https://login.microsoftonline.com/common/oauth2/authorize",
                      "https://github.com/login?return_to=%2Fsettings", "https://www.amazon.com/ap/signin", "https://shop.example.com/sign-in",
                      "https://example.com/oauth/authorize?client_id=1"])
    func aRedirectToASignInPageIsRefused(final: String) {
        #expect(PageWatchPolicy.loadRefusal(watchedURL: "https://shop.example.com/account/orders", finalURL: final, status: 200) == .signIn)
    }

    /// A watch on a sign-in page, or one that only went from http to https on it, keeps working.
    @Test func aSignInPageWatchedOnPurposeIsNotRefused() {
        let login = "https://status.example.com/login"
        #expect(PageWatchPolicy.loadRefusal(watchedURL: login, finalURL: login, status: 200) == nil)
        #expect(PageWatchPolicy.loadRefusal(watchedURL: login, finalURL: "https://status.example.com/login#form", status: 200) == nil)
        #expect(PageWatchPolicy.loadRefusal(watchedURL: login, finalURL: "https://accounts.example.com/sso", status: 200) == nil)
    }

    /// Each document request of a check's page is asked about before it goes out, so a redirect can't reach the Mac
    /// or the local network.
    @Test func aPausedRequestToTheLocalNetworkIsNotAllowed() {
        func paused(_ url: String) -> PageWatchPolicy.PausedRequest? {
            PageWatchPolicy.pausedRequest(#"{"requestId":"interception-1","frameId":"F1","resourceType":"Document","request":{"url":"\#(url)","method":"GET"}}"#)
        }
        let shop = paused("https://shop.example.com/kettle")
        #expect(shop?.isAllowed == true && shop?.id == "interception-1" && shop?.frameID == "F1" && shop?.url == "https://shop.example.com/kettle")
        for local in ["http://192.168.1.1/admin", "http://localhost:8080/", "http://nas.local/status", "http://127.0.0.1/", "http://0x7f.1/",
                      "https://user:secret@shop.example.com/"] {
            #expect(paused(local)?.isAllowed == false, "\(local)")
        }
        for frame in ["about:blank", "data:text/html,hello", "blob:https://shop.example.com/1"] {
            #expect(paused(frame)?.isAllowed == true, "\(frame)")
        }
        #expect(PageWatchPolicy.pausedRequest(#"{"requestId":"7"}"#)?.isAllowed == false, "no address: failed, not let through")
        #expect(PageWatchPolicy.pausedRequest("{}") == nil && PageWatchPolicy.pausedRequest("not json") == nil)
    }

    /// The page's own request was stopped: the check reports where it was sent, and that is refused as an address.
    @Test func aStoppedCheckIsRefusedByItsAddress() {
        let page = PageWatchContent.Page(url: "http://192.168.1.1/admin", title: "", text: "")
        #expect(PageWatchPolicy.loadRefusal(watchedURL: "https://shop.example.com/", finalURL: page.url, status: page.status)
                == .notAllowed(.localNetwork))
    }
}
