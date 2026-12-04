import CraCore
import Testing

struct WebAppsTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/470"), arguments: [
        ("Gmail", "https://mail.google.com/mail/u/0/", "Gmail"),
        ("(3) Inbox - me@example.com - Gmail", "https://mail.google.com/mail/u/0/", "Inbox - me@example.com - Gmail"),
        ("(99+) Feed", "https://www.linkedin.com/feed/", "Feed"),
        ("  Plain   Site\nWithout Manifest ", "http://127.0.0.1:8080/nomanifest-app.html", "Plain Site Without Manifest"),
        ("", "https://www.example.com/a", "example.com"),
        ("(4)", "https://news.example.org/", "news.example.org"),
        ("", "about:blank", "Web App"),
        ("2024 (draft) plan", "https://docs.example.com/", "2024 (draft) plan"),
    ])
    func sheetSuggestsAName(title: String, url: String, name: String) {
        #expect(WebAppName.suggested(title: title, url: url) == name)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/470"))
    func typedNameIsCleanedOrRefused() {
        #expect(WebAppName.cleaned("  My   Mail \n") == "My Mail")
        #expect(WebAppName.cleaned("   \n\t") == nil)
        #expect(WebAppName.cleaned("") == nil)
        let long = String(repeating: "a", count: 59) + " bcdef"
        #expect(WebAppName.cleaned(long) == String(repeating: "a", count: 59))
        #expect(WebAppName.cleaned(String(repeating: "x", count: 80))?.count == WebAppName.maxLength)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/470"), arguments: [
        ("https://mail.google.com/mail/u/0/#inbox", "https://mail.google.com/mail/", true),
        ("https://mail.google.com/mail/", "https://mail.google.com/mail/", true),
        ("https://MAIL.google.com/mail/u/1", "https://mail.google.com/mail/", true),
        ("https://mail.google.com/calendar/", "https://mail.google.com/mail/", false),
        ("https://google.com/mail/", "https://mail.google.com/mail/", false),
        ("http://mail.google.com/mail/", "https://mail.google.com/mail/", false),
        ("https://mail.google.com:8443/mail/", "https://mail.google.com/mail/", false),
        ("https://mail.google.com:443/mail/x", "https://mail.google.com/mail/", true),
        ("https://example.com", "https://example.com/", true),
        ("http://127.0.0.1:5000/webapp/second.html", "http://127.0.0.1:5000/webapp/", true),
        ("http://127.0.0.1:5001/webapp/second.html", "http://127.0.0.1:5000/webapp/", false),
        ("not a url", "https://example.com/", false),
    ])
    func scopeHoldsTheAppsOwnPages(url: String, scope: String, inside: Bool) {
        #expect(WebAppScope.contains(url, scope: scope) == inside)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/470"), arguments: [
        ("https://example.com/docs/page.html?x=1#y", "https://example.com/docs/"),
        ("https://example.com", "https://example.com/"),
        ("https://example.com/", "https://example.com/"),
        ("http://127.0.0.1:5000/nomanifest-app.html", "http://127.0.0.1:5000/"),
    ])
    func siteWithoutManifestIsScopedToItsFolder(url: String, scope: String) {
        #expect(WebAppScope.fallback(for: url) == scope)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/470"))
    func linksFollowTheSetting() {
        let scope = "https://mail.google.com/mail/"
        let own = "https://mail.google.com/mail/u/0/#inbox/123"
        let other = "https://www.youtube.com/watch?v=1"
        // The app's own pages stay in it with either setting.
        #expect(WebAppLinks.destination(for: own, scope: scope, policy: .openInCra, newTab: false) == .app)
        #expect(WebAppLinks.destination(for: own, scope: scope, policy: .stayInApp, newTab: false) == .app)
        // Another site goes to Cra, unless links stay in the app.
        #expect(WebAppLinks.destination(for: other, scope: scope, policy: .openInCra, newTab: false) == .cra)
        #expect(WebAppLinks.destination(for: other, scope: scope, policy: .stayInApp, newTab: false) == .app)
        // A new tab or window is Cra's: an app's window holds one page.
        #expect(WebAppLinks.destination(for: other, scope: scope, policy: .stayInApp, newTab: true) == .cra)
        #expect(WebAppLinks.destination(for: own, scope: scope, policy: .openInCra, newTab: true) == .cra)
        // mailto: and other schemes are the engine's to hand to macOS.
        #expect(WebAppLinks.destination(for: "mailto:a@b.c", scope: scope, policy: .openInCra, newTab: false) == .app)
        #expect(WebAppLinkPolicy.default == .openInCra)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/470"))
    func appsAreListedByName() {
        let apps = [
            InstalledWebApp(id: "c", name: "app 10", startURL: "https://c/", scope: "https://c/", profile: "Default"),
            InstalledWebApp(id: "b", name: "App 2", startURL: "https://b/", scope: "https://b/", profile: "Default"),
            InstalledWebApp(id: "a", name: "Gmail", startURL: "https://mail.google.com/b", scope: "https://mail.google.com/", profile: "Work"),
            InstalledWebApp(id: "d", name: "Gmail", startURL: "https://mail.google.com/a", scope: "https://mail.google.com/", profile: "Default"),
        ]
        #expect(InstalledWebApp.sorted(apps).map(\.id) == ["b", "c", "d", "a"])
    }
}
