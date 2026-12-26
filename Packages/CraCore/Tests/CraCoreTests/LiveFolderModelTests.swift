import CraCore
import Foundation
import Testing

struct LiveFolderModelTests {
    @Test func signInGoesToTheEnterpriseWhenThereIsOne() {
        var folder = LiveFolderData()
        #expect(folder.signInURL == "https://github.com/login?return_to=%2Fpulls")
        folder.enterprise = "example-ent"
        #expect(folder.signInURL == "https://github.com/enterprises/example-ent/sso")
    }

    /// Arc's folder row (ListHeaderCellView) shows a key while organisations want single sign-on
    /// and a triangle when GitHub can't be read; Cra showed the triangle for both.
    /// Arc's Pull Requests ▸ Single Sign-On ▸ Required (requireSSO, toggleSSO): switched off, the
    /// organisations that want SSO no longer hold the folder back, so the key, its sign-in rows and
    /// the 30-second retries go, and the folder shows the pull requests it can read.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1279"))
    func singleSignOnSwitchedOffStopsHoldingTheFolderBack() throws {
        var plugin = LiveFolderPluginConfiguration(id: "github", settings: ["other": "kept"], filters: [], sessionOrigins: [])
        var snapshot = LiveFolderPluginSnapshot(items: [], actions: [.init(title: "Sign In to acme with SSO…",
                                                                           url: "https://github.com/orgs/acme/sso")])
        snapshot.warning = "Login with SSO to unlock this folder"
        plugin.snapshot = snapshot
        var folder = LiveFolderData()
        folder.plugin = plugin
        let fetched = Date(timeIntervalSince1970: 1_000_000)
        folder.lastFetch = fetched
        let later = fetched.addingTimeInterval(60)
        #expect(plugin.signInRequired, "required unless switched off, as in Arc")
        #expect(folder.alert?.symbol == "key" && folder.waitsForSignIn)
        #expect(folder.isRefreshDue(now: later, defaultInterval: 120, retryInterval: 30))

        folder.plugin?.signInRequired = false
        #expect(folder.plugin?.settings == ["other": "kept", "signInRequired": "false"])
        #expect(folder.alert == nil && !folder.waitsForSignIn)
        #expect(folder.plugin?.heldBackActions.isEmpty == true && folder.plugin?.heldBackWarning == nil)
        #expect(!folder.isRefreshDue(now: later, defaultInterval: 120, retryInterval: 30), "no SSO retries")

        folder.lastError = .notSignedIn
        #expect(folder.waitsForSignIn, "signed out of GitHub itself still waits")

        folder.lastError = nil
        folder.plugin?.signInRequired = true
        #expect(folder.plugin?.settings == ["other": "kept"])
        #expect(folder.alert?.symbol == "key" && folder.plugin?.heldBackActions.count == 1)

        let presentation = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: Data(#"""
            {"folderTitle": "Pull Requests", "menuTitle": "Pull Requests", "icon": "icon.svg", "filters": [], "statusMessages": {},
             "signInSwitch": {"title": "Single Sign-On", "item": "Required", "note": "SSO ensures all of your organizations’ PRs appear"}}
            """#.utf8))
        #expect(presentation.signInSwitch == .init(title: "Single Sign-On", item: "Required", note: "SSO ensures all of your organizations’ PRs appear"))
        try presentation.validate()
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/521"))
    func singleSignOnShowsAKeyAndSignedOutAWarning() {
        var folder = LiveFolderData()
        #expect(folder.alert == nil)
        var plugin = LiveFolderPluginConfiguration(id: "github", settings: [:], filters: [], sessionOrigins: [])
        plugin.signIn = .init(title: "Sign In to GitHub…", url: "https://github.com/login")
        plugin.signInWarning = "Sign back in to GitHub."
        var snapshot = LiveFolderPluginSnapshot(items: [], actions: [.init(title: "Sign In to acme with SSO…",
                                                                           url: "https://github.com/orgs/acme/sso")])
        snapshot.warning = "Login with SSO to unlock this folder"
        plugin.snapshot = snapshot
        folder.plugin = plugin

        let sso = folder.alert
        #expect(sso?.symbol == "key")
        #expect(sso?.help == "Login with SSO to unlock this folder" && sso?.url == "https://github.com/orgs/acme/sso")

        folder.lastError = .notSignedIn
        let signIn = folder.alert
        #expect(signIn?.symbol == "exclamationmark.triangle", "signed out beats SSO, as in Arc")
        #expect(signIn?.help == "Sign back in to GitHub." && signIn?.url == "https://github.com/login")

        folder.lastError = .network
        #expect(folder.alert == .failed(.network) && folder.alert?.symbol == "exclamationmark.triangle" && folder.alert?.url == nil)
    }

    @Test func defaultsShowEveryPullRequest() {
        let folder = LiveFolderData()
        #expect(folder.source == .github && folder.filter == GitHubLiveFilter() && folder.filter.attributes == .all)
        #expect(GitHubLiveFilter.Attributes.all.rawValue == 7, "Arc's bit mask for all three")
        #expect(GitHubLiveFilter(attributes: [.authored, .teamReviewRequests]).attributes.rawValue == 5)
    }

    @Test func pullRequestIsKnownByItsURL() {
        let pr = LivePullRequest(owner: "example", repo: "app", number: 9, title: "Fix", author: "someone", state: .draft)
        #expect(pr.url == "https://github.com/example/app/pull/9" && pr.id == pr.url && pr.repository == "example/app")
        #expect(!pr.createdByMe && !pr.isAwaitingMyReview && pr.createdAt == nil && pr.updatedAt == nil)
    }

    @Test func repositoryExclusionsIgnoreCaseAndCanBeReenabled() {
        var filter = GitHubLiveFilter(hiddenRepositories: ["Company/App", "company/app", "company/other"])
        #expect(filter.isRepositoryHidden("COMPANY/APP"))
        filter.setRepository("COMPANY/APP", hidden: false)
        #expect(!filter.isRepositoryHidden("company/app"))
        #expect(filter.hiddenRepositories == ["company/other"])
        filter.setRepository("Company/App", hidden: true)
        filter.setRepository("company/app", hidden: true)
        #expect(filter.hiddenRepositories == ["company/other", "company/app"])
        #expect(filter.isRepositoryHidden("Company/App"))
    }

    @Test func repositoriesCanBeRecoveredFromGitHubLiveTabURLs() {
        let folder = LiveFolderData()
        #expect(folder.repository(for: "https://github.com/company/app/pull/12") == "company/app")
        #expect(folder.repository(for: "https://github.com/company/app/pull/12/files?diff=split") == "company/app")
        for url in ["https://other.test/company/app/pull/12", "https://github.com/company/app/issues/12",
                    "https://github.com/company/app/pull/invalid", "https://github.com/company/app/pull/0",
                    "file://github.com/company/app/pull/12", "not a URL"] {
            #expect(folder.repository(for: url) == nil)
        }
    }

    @Test func gitLabRepositoriesKeepNestedGroupsButNotTheServerSubpath() {
        var folder = LiveFolderData()
        folder.source = .gitlab
        folder.serverURL = "https://git.example.test:8443/gitlab/"
        #expect(folder.repository(for: "https://git.example.test:8443/gitlab/company/team/app/-/merge_requests/12") == "company/team/app")
        #expect(folder.repository(for: "https://git.example.test:8443/gitlab/company/other/app/-/merge_requests/12") == "company/other/app")
        for url in ["https://other.test:8443/gitlab/company/team/app/-/merge_requests/12",
                    "https://git.example.test/gitlab/company/team/app/-/merge_requests/12",
                    "https://git.example.test:8443/gitlab-other/company/team/app/-/merge_requests/12",
                    "https://git.example.test:8443/gitlab/app/-/merge_requests/12",
                    "https://git.example.test:8443/gitlab/company/team/app"] {
            #expect(folder.repository(for: url) == nil)
        }
        folder.serverURL = nil
        #expect(folder.repository(for: "https://git.example.test/company/app/-/merge_requests/12") == nil)
    }

    /// A live tab still shows its pull request on any of the request's own pages, so it can leave the
    /// folder once the request closes; another page or another request is somewhere else (#697).
    @Test(.bug("https://github.com/crabrowser/cra/issues/697"))
    func aTabOnAPullRequestsOwnPagesStillShowsIt() {
        let pr = "https://github.com/team/app/pull/9"
        for page in [pr, pr + "/", pr + "/files", pr + "/commits/abc123", pr + "#issuecomment-42", pr + "?w=1",
                     "https://github.com/Team/App/pull/9", "HTTPS://GitHub.com/team/app/pull/9/checks"] {
            #expect(LiveItemPage.shows(page, item: pr), "\(page)")
        }
        for page in ["https://github.com/team/app/pull/90", "https://github.com/team/app/pull/9x", "https://github.com/team/app",
                     "https://github.com/team/other/pull/9", "http://github.com/team/app/pull/9", "https://gist.github.com/team/app/pull/9",
                     "https://example.test/reading", "about:blank", ""] {
            #expect(!LiveItemPage.shows(page, item: pr), "\(page)")
        }
        let mr = "https://git.example.test:8443/gitlab/team/app/-/merge_requests/72"
        #expect(LiveItemPage.shows(mr + "/diffs", item: mr))
        #expect(!LiveItemPage.shows("https://git.example.test/gitlab/team/app/-/merge_requests/72", item: mr), "another port")
        #expect(LiveItemPage.shows("https://jira.example.test/browse/CRA-1?focusedCommentId=3", item: "https://jira.example.test/browse/CRA-1"))
        #expect(!LiveItemPage.shows("https://jira.example.test/browse/CRA-12", item: "https://jira.example.test/browse/CRA-1"))
    }

    /// Notion adds a page's title to its address once it's open, and changes it with the title: the row's tab is still on
    /// its page, so it leaves the folder with it as any other does.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1918"))
    func aNotionTabIsOnItsPageWhateverTitleTheAddressHas() {
        let id = "0a1b2c3d000040008000000000000001", item = "https://app.notion.com/p/" + id
        for page in [item, "https://app.notion.com/p/Trip-plan-" + id, "https://app.notion.com/p/Trip-plan-" + id + "?pvs=4#abc",
                     "https://app.notion.com/team/" + id.uppercased() + "/"] {
            #expect(LiveItemPage.shows(page, item: item), "\(page)")
        }
        for page in ["https://app.notion.com/p/Trip-plan-0a1b2c3d000040008000000000000002", "https://app.notion.com/p/Trip-plan",
                     "https://app.notion.com/", "https://www.notion.com/p/" + id, "http://app.notion.com/p/" + id] {
            #expect(!LiveItemPage.shows(page, item: item), "\(page)")
        }
    }

    @Test func perFolderRefreshIntervalSchedulesDueRefreshesAndFormatsLabels() throws {
        #expect(LiveFolderRefreshInterval.title(for: 300) == "5 minutes")
        #expect(LiveFolderRefreshInterval.title(for: 900) == "15 minutes")
        #expect(LiveFolderRefreshInterval.title(for: 3600) == "1 hour")
        #expect(LiveFolderRefreshInterval.title(for: 14400) == "4 hours")

        var folder = LiveFolderData()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        folder.lastFetch = t0
        folder.refreshInterval = 900
        #expect(folder.effectiveRefreshInterval(default: 120) == 900)
        #expect(!folder.isRefreshDue(now: t0.addingTimeInterval(600), defaultInterval: 120, retryInterval: 30))
        #expect(folder.isRefreshDue(now: t0.addingTimeInterval(900), defaultInterval: 120, retryInterval: 30))

        folder.lastError = .network
        #expect(folder.isRefreshDue(now: t0.addingTimeInterval(30), defaultInterval: 120, retryInterval: 30))

        let decoded = try JSONDecoder().decode(LiveFolderData.self, from: JSONEncoder().encode(folder))
        #expect(decoded.refreshInterval == 900)
    }

    @Test func gitLabRepositoriesMatchPathOnlyAndNormalizeOrigin() {
        var folder = LiveFolderData()
        folder.source = .gitlab
        folder.serverURL = "https://git.example.test:8443/gitlab/"
        let base = "https://git.example.test:8443/gitlab"

        // Query and fragment must not corrupt valid MR URLs or trigger false matches on non-MR URLs.
        #expect(folder.repository(for: base + "/company/team/app/-/merge_requests/12?return_to=/other/repo/-/merge_requests/99") == "company/team/app")
        #expect(folder.repository(for: base + "/company/team/app/-/merge_requests/12#/-/merge_requests/99") == "company/team/app")
        #expect(folder.repository(for: base + "/company/team/app/-/merge_requests/12/diffs?next=/other/repo/-/merge_requests/99") == "company/team/app")
        #expect(folder.repository(for: base + "/company/team/app/-/merge_requests/12/") == "company/team/app")
        for nonMR in [
            base + "/company/team/app/-/issues/5?return_to=/-/merge_requests/12",
            base + "/company/team/app/-/issues/5#/-/merge_requests/12",
            base + "/company/team/app?next=/other/repo/-/merge_requests/99",
            base + "/company/team/app#/-/merge_requests/99",
            base + "/company/team/app%2F-%2Fmerge_requests%2F12",
            base + "/company/team/app/-/merge_requests/",
            base + "/company/team/app/-/merge_requests/0",
            base + "/company/team/app/-/merge_requests/-1",
            base + "/company/team/app/-/merge_requests/new",
            base + "/company/team/app/-/merge_requests/+12",
            base + "/company/team/app/-/merge_requests/12/diffs/-/merge_requests/99",
            base + "//company/team/app/-/merge_requests/12",
            base + "/company//app/-/merge_requests/12",
            base + "/company/../app/-/merge_requests/12",
            base + "/company/./app/-/merge_requests/12",
            base + "/company/team/app//-/merge_requests/12",
            "https://user:token@git.example.test:8443/gitlab/company/team/app/-/merge_requests/12",
            "https://user@git.example.test:8443/gitlab/company/team/app/-/merge_requests/12",
            "https://git.example.test:8443/gitlab-other/company/team/app/-/merge_requests/12",
            "https://git.example.test:80/gitlab/company/team/app/-/merge_requests/12",
            "http://git.example.test:8443/gitlab/company/team/app/-/merge_requests/12",
            "file://git.example.test:8443/gitlab/company/team/app/-/merge_requests/12",
            "not a URL",
        ] {
            #expect(folder.repository(for: nonMR) == nil, "\(nonMR)")
        }

        // Case-insensitive scheme/host and default port normalization for https (:443) and http (:80).
        folder.serverURL = "https://gitlab.com"
        #expect(folder.repository(for: "HTTPS://GITLAB.COM:443/company/team/app/-/merge_requests/12") == "company/team/app")
        #expect(folder.repository(for: "https://gitlab.com:80/company/team/app/-/merge_requests/12") == nil)
        #expect(folder.repository(for: "https://gitlab.com:8443/company/team/app/-/merge_requests/12") == nil)

        folder.serverURL = "https://gitlab.com:443/"
        #expect(folder.repository(for: "https://gitlab.com/company/app/-/merge_requests/7") == "company/app")

        folder.serverURL = "http://git.example.test/gitlab/"
        #expect(folder.repository(for: "HTTP://GIT.EXAMPLE.TEST:80/gitlab/company/app/-/merge_requests/7") == "company/app")
        #expect(folder.repository(for: "http://git.example.test:443/gitlab/company/app/-/merge_requests/7") == nil)

        folder.serverURL = "http://git.example.test:80/gitlab/"
        #expect(folder.repository(for: "http://git.example.test/gitlab/company/app/-/merge_requests/7") == "company/app")

        folder.serverURL = "https://git.example.test/my%20gitlab/"
        #expect(folder.repository(for: "https://git.example.test/my%20gitlab/company/app/-/merge_requests/7") == "company/app")
        #expect(folder.repository(for: "https://git.example.test/my%20gitlab-other/company/app/-/merge_requests/7") == nil)

        folder.serverURL = "https://[::1]:8443/gitlab"
        #expect(folder.repository(for: "https://[::1]:8443/gitlab/company/app/-/merge_requests/7") == "company/app")
        #expect(folder.repository(for: "https://[::1]/gitlab/company/app/-/merge_requests/7") == nil)
    }

    @Test func liveItemPageTreatsDefaultPortsAsEquivalent() {
        let pr = "https://github.com/team/app/pull/9"
        let pr443 = "https://github.com:443/team/app/pull/9"
        #expect(LiveItemPage.shows(pr443 + "/files", item: pr))
        #expect(LiveItemPage.shows(pr + "/files", item: pr443))
        #expect(!LiveItemPage.shows("https://github.com:80/team/app/pull/9", item: pr))
        #expect(!LiveItemPage.shows("https://github.com:8443/team/app/pull/9", item: pr))
        #expect(!LiveItemPage.shows("https://github.com:443/team/app/pull/90", item: pr))

        let httpMR = "http://git.example.test/gitlab/team/app/-/merge_requests/72"
        let httpMR80 = "http://git.example.test:80/gitlab/team/app/-/merge_requests/72"
        #expect(LiveItemPage.shows(httpMR80 + "/diffs", item: httpMR))
        #expect(LiveItemPage.shows(httpMR + "/diffs", item: httpMR80))
        #expect(!LiveItemPage.shows("http://git.example.test:443/gitlab/team/app/-/merge_requests/72", item: httpMR))
        #expect(!LiveItemPage.shows("http://git.example.test:8080/gitlab/team/app/-/merge_requests/72", item: httpMR))

        let httpsMR = "https://git.example.test:8443/gitlab/team/app/-/merge_requests/72"
        #expect(!LiveItemPage.shows("https://git.example.test:443/gitlab/team/app/-/merge_requests/72", item: httpsMR))
        #expect(!LiveItemPage.shows("https://git.example.test/gitlab/team/app/-/merge_requests/72", item: httpsMR))

        let notionID = "0a1b2c3d000040008000000000000001"
        let notionItem = "https://app.notion.com/p/" + notionID
        let notionItem443 = "https://app.notion.com:443/p/" + notionID
        #expect(LiveItemPage.shows("https://app.notion.com:443/p/Trip-plan-" + notionID, item: notionItem))
        #expect(LiveItemPage.shows("https://app.notion.com/p/Trip-plan-" + notionID, item: notionItem443))
        #expect(!LiveItemPage.shows("https://app.notion.com:8443/p/Trip-plan-" + notionID, item: notionItem))

        #expect(LiveItemPage.shows("ftp://example.test/file", item: "ftp://example.test/file"))
        #expect(!LiveItemPage.shows("ftp://example.test:21/file", item: "ftp://example.test/file"))
    }
}
