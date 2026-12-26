import Foundation

// Live folders: folders that fill themselves from a service and empty as items close.
// Shape follows Arc's AutomaticLiveFolderData (StorableSidebar.json `list.automaticLiveFolderData`:
// dataSource github, filter.github {attributes, hiddenRepositories}, hiddenItems, lastFetch) and the
// cached LiveItem.github.pullRequest in StorableLiveData.json. Dia 1.54 keeps the same GitHub client
// (ARCClients/GitHubClient). Findings and what was verified: docs/live-folders.md.

/// What a live folder is filled from. Arc and Dia also have Bitbucket, Notion, Drive and calendar sources;
/// Arc has no GitLab source, so Cra's GitLab folder is Arc's GitHub folder read from GitLab's API.
public enum LiveFolderSource: String, Codable {
    case github
    case gitlab
    case plugin

    public var title: String { self == .github ? "GitHub" : self == .gitlab ? "GitLab" : L10n.tr("Live Folder") }
}

/// Which pull requests a GitHub live folder shows. Arc saves `attributes` as a bit mask (7 = all three).
public struct GitHubLiveFilter: Codable, Equatable {
    public struct Attributes: OptionSet, Codable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// author:@me
        public static let authored = Attributes(rawValue: 1)
        /// user-review-requested:@me (asked of you by name)
        public static let reviewRequests = Attributes(rawValue: 2)
        /// review-requested:@me, which also covers teams you are on (Arc: "Team Review Requests")
        public static let teamReviewRequests = Attributes(rawValue: 4)
        /// GitLab only: merge requests assigned to you (Cra's bit; Arc's mask stops at 4).
        public static let assigned = Attributes(rawValue: 8)
        public static let all: Attributes = [.authored, .reviewRequests, .teamReviewRequests]
    }

    public var attributes: Attributes = .all
    /// "owner/name" of repositories switched off in the folder's menu.
    public var hiddenRepositories: [String] = []

    public init(attributes: Attributes = .all, hiddenRepositories: [String] = []) {
        self.attributes = attributes
        self.hiddenRepositories = hiddenRepositories
    }

    public func isRepositoryHidden(_ repository: String) -> Bool {
        hiddenRepositories.contains { $0.lowercased() == repository.lowercased() }
    }

    public mutating func setRepository(_ repository: String, hidden: Bool) {
        hiddenRepositories.removeAll { $0.lowercased() == repository.lowercased() }
        if hidden { hiddenRepositories.append(repository) }
    }
}

public enum LiveFolderError: String, Codable, Equatable, Error {
    case notSignedIn, rateLimited, unexpectedPage, network
}

/// The GitLab folder's filters, one API query each (the GitHub folder's My Pull Requests and Review Requests,
/// plus Assigned to Me, which GitLab has where GitHub has team review requests).
public enum GitLabLiveCategory: String, Codable, CaseIterable {
    case authored, review, assigned

    public var title: String {
        switch self {
        case .authored: return L10n.tr("My Merge Requests")
        case .review: return L10n.tr("Review Requests")
        case .assigned: return L10n.tr("Assigned to Me")
        }
    }

    public var attribute: GitHubLiveFilter.Attributes {
        switch self {
        case .authored: return .authored
        case .review: return .reviewRequests
        case .assigned: return .assigned
        }
    }
}

public struct LiveFolderData: Codable, Equatable {
    public var plugin: LiveFolderPluginConfiguration?
    public var source: LiveFolderSource = .github
    /// GitLab: the instance's base URL (GitLabLiveClient.serverURL), gitlab.com or self-managed.
    public var serverURL: String?
    public var filter = GitHubLiveFilter()
    /// Items closed out of the folder; they don't come back (Arc: hiddenItems).
    public var hiddenItems: [String] = []
    public var lastFetch: Date?
    /// Per-folder refresh interval override in seconds; nil uses the app/plugin default.
    public var refreshInterval: TimeInterval?
    /// Why the last refresh failed; nil once one succeeds.
    public var lastError: LiveFolderError?
    /// Organizations that want a SAML sign-in before their pull requests show up (Arc: needsSSO).
    public var ssoOrganizations: [String] = []
    /// The enterprise whose single sign-on GitHub sent a tab to (Enterprise Managed Users sign in
    /// there, not at github.com/login): the folder's sign-in button goes there too.
    public var enterprise: String?

    /// Where to sign in again.
    public var signInURL: String {
        if let url = plugin?.signIn?.url { return url }
        if source == .gitlab { return "\(serverURL ?? "https://gitlab.com")/users/sign_in" }
        if let enterprise { return "https://github.com/enterprises/\(enterprise)/sso" }
        return "https://github.com/login?return_to=%2Fpulls"
    }

    public init() {}

    public var gitLabCategories: [GitLabLiveCategory] {
        GitLabLiveCategory.allCases.filter { filter.attributes.contains($0.attribute) }
    }

    public func repository(for url: String) -> String? {
        if source == .gitlab {
            guard let normalizedServer = serverURL.flatMap(GitLabLiveClient.serverURL),
                  let server = URLComponents(string: normalizedServer),
                  let serverScheme = server.scheme,
                  let serverHost = server.host,
                  let candidate = URLComponents(string: url),
                  let scheme = candidate.scheme?.lowercased(), scheme == serverScheme,
                  candidate.host?.lowercased() == serverHost,
                  candidate.user == nil, candidate.password == nil,
                  normalizedPort(candidate, scheme: scheme) == normalizedPort(server, scheme: serverScheme) else { return nil }
            let prefix = server.percentEncodedPath + "/"
            guard candidate.percentEncodedPath.hasPrefix(prefix) else { return nil }
            let rest = candidate.percentEncodedPath.dropFirst(prefix.count)
            guard let boundary = rest.range(of: "/-/merge_requests/", options: .backwards) else { return nil }
            let project = String(rest[..<boundary.lowerBound])
            let parts = project.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count >= 2, !project.contains("/-/"),
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
            let mrSegment = rest[boundary.upperBound...].split(separator: "/", omittingEmptySubsequences: false).first ?? ""
            guard !mrSegment.isEmpty, mrSegment.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(mrSegment), number > 0 else { return nil }
            return project
        }
        guard let components = URLComponents(string: url), components.host?.lowercased() == "github.com",
              ["http", "https"].contains(components.scheme?.lowercased() ?? "") else { return nil }
        let parts = components.path.split(separator: "/")
        guard parts.count >= 4, parts[2] == "pull", let number = Int(parts[3]), number > 0 else { return nil }
        return "\(parts[0])/\(parts[1])"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plugin = try? c.decodeIfPresent(LiveFolderPluginConfiguration.self, forKey: .plugin)
        // A source this Cra doesn't know (a newer one's) reads as a plugin folder rather than
        // failing the whole sidebar.json, which is what 0.1.37 and older do with "plugin".
        if let raw = try c.decodeIfPresent(String.self, forKey: .source) {
            source = LiveFolderSource(rawValue: raw) ?? .plugin
        }
        serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL)
        filter = try c.decodeIfPresent(GitHubLiveFilter.self, forKey: .filter) ?? GitHubLiveFilter()
        hiddenItems = try c.decodeIfPresent([String].self, forKey: .hiddenItems) ?? []
        lastFetch = try c.decodeIfPresent(Date.self, forKey: .lastFetch)
        refreshInterval = try c.decodeIfPresent(TimeInterval.self, forKey: .refreshInterval)
        lastError = try? c.decodeIfPresent(LiveFolderError.self, forKey: .lastError)
        ssoOrganizations = try c.decodeIfPresent([String].self, forKey: .ssoOrganizations) ?? []
        enterprise = try c.decodeIfPresent(String.self, forKey: .enterprise)
    }
}

/// What a live folder's row button warns about. Arc 1.172's ListHeaderCellView draws the SF Symbol
/// "key" while organisations want single sign-on (needsSSO) and "exclamationmark.triangle" when
/// GitHub can't be read; the tips are its "Login with SSO to unlock this folder" and "Sign back in
/// to GitHub." (#521).
public enum LiveFolderAlert: Equatable {
    /// Signed out: the plugin's tip, and where a click signs in.
    case signIn(help: String, url: String?)
    /// The last refresh failed. The app words it from the plugin's status messages; a click tries again.
    case failed(LiveFolderError)
    /// The folder reads, but some of it waits for a sign-in elsewhere (a snapshot's `warning`: GitHub
    /// organisations behind SAML single sign-on).
    case singleSignOn(help: String, url: String?)

    public var symbol: String {
        if case .singleSignOn = self { return "key" }
        return "exclamationmark.triangle"
    }

    public var help: String? {
        switch self {
        case .signIn(let help, _), .singleSignOn(let help, _): return help
        case .failed: return nil
        }
    }

    public var url: String? {
        switch self {
        case .signIn(_, let url), .singleSignOn(_, let url): return url
        case .failed: return nil
        }
    }
}

extension LiveFolderData {
    /// The row's warning, if any, in Cra's language: a failed refresh beats a partial sign-in.
    public var alert: LiveFolderAlert? {
        let plugin = plugin?.localized
        if lastError == .notSignedIn, let plugin, let warning = plugin.signInWarning {
            return .signIn(help: warning, url: plugin.signIn?.url)
        }
        if let lastError { return .failed(lastError) }
        if let plugin, let warning = plugin.heldBackWarning {
            return .singleSignOn(help: warning, url: plugin.heldBackActions.first?.url)
        }
        return nil
    }

    /// The service asked for a sign-in, or the plugin's last answer holds some items back until one
    /// (GitHub: SSO for an organization, unless its switch is off).
    public var waitsForSignIn: Bool {
        lastError == .notSignedIn || plugin?.heldBackWarning != nil
    }

    public func effectiveRefreshInterval(default defaultInterval: TimeInterval) -> TimeInterval {
        guard let refreshInterval, refreshInterval.isFinite, refreshInterval > 0 else { return defaultInterval }
        return refreshInterval
    }

    public func isRefreshDue(now: Date, defaultInterval: TimeInterval, retryInterval: TimeInterval) -> Bool {
        let last = lastFetch ?? .distantPast
        let interval = effectiveRefreshInterval(default: defaultInterval)
        let failing = lastError != nil || waitsForSignIn
        return now.timeIntervalSince(last) >= (failing ? min(interval, retryInterval) : interval)
    }
}

public enum LiveFolderRefreshInterval {
    public static func title(for seconds: TimeInterval) -> String {
        let totalMinutes = max(1, Int((seconds / 60).rounded()))
        if totalMinutes < 60 {
            return totalMinutes == 1 ? L10n.tr("1 minute") : L10n.tr("\(totalMinutes) minutes")
        }
        let hours = totalMinutes / 60
        return hours == 1 ? L10n.tr("1 hour") : L10n.tr("\(hours) hours")
    }
}

/// One pull request as the GitHub client reads it (Arc: LiveItem.Data.github.pullRequest).
public struct LivePullRequest: Codable, Equatable, Identifiable {
    public enum State: String, Codable { case open, draft, merged, closed }

    public var owner: String
    public var repo: String
    public var number: Int
    public var title: String
    public var author: String?
    public var state: State = .open
    public var createdByMe = false
    public var isAwaitingMyReview = false
    public var createdAt: Date?
    public var updatedAt: Date?
    /// GitLab's own address for the merge request (its URL can't be built from owner/repo/number).
    public var webURL: String?

    public init(owner: String, repo: String, number: Int, title: String, author: String? = nil, state: State = .open,
                createdByMe: Bool = false, isAwaitingMyReview: Bool = false, createdAt: Date? = nil, updatedAt: Date? = nil) {
        self.owner = owner
        self.repo = repo
        self.number = number
        self.title = title
        self.author = author
        self.state = state
        self.createdByMe = createdByMe
        self.isAwaitingMyReview = isAwaitingMyReview
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var id: String { url }
    public var url: String { webURL ?? "https://github.com/\(owner)/\(repo)/pull/\(number)" }
    public var repository: String { "\(owner)/\(repo)" }
}

private func normalizedPort(_ components: URLComponents, scheme: String) -> Int? {
    if let port = components.port { return port }
    switch scheme {
    case "http": return 80
    case "https": return 443
    default: return nil
    }
}

/// Whether a live tab's page is still its item (a pull request, merge request or issue) or has gone
/// somewhere else. A page under the item's address counts: its Files changed or Commits page, a comment
/// link, a query, and owner and repository in another case (GitHub's own links don't always keep it).
/// Another item whose number starts the same (pull/90 for pull/9) does not. A tab on its item leaves the
/// folder when the item closes or merges; one on another page stays, as in Arc (#697).
public enum LiveItemPage {
    public static func shows(_ pageURL: String, item itemURL: String) -> Bool {
        guard let page = URLComponents(string: pageURL), let item = URLComponents(string: itemURL),
              let scheme = page.scheme?.lowercased(), scheme == item.scheme?.lowercased(),
              page.host?.lowercased() == item.host?.lowercased(),
              normalizedPort(page, scheme: scheme) == normalizedPort(item, scheme: scheme) else { return false }
        if item.host?.lowercased() == "app.notion.com", let id = notionPage(item.path) { return notionPage(page.path) == id }
        let path = trimmed(page.percentEncodedPath.lowercased()), base = trimmed(item.percentEncodedPath.lowercased())
        return !base.isEmpty && (path == base || path.hasPrefix(base + "/"))
    }

    /// Notion puts a page's title before its id once the page is open, and changes it when the page is renamed:
    /// /p/<id> becomes /p/Trip-plan-<id> (#1918).
    private static func notionPage(_ path: String) -> String? {
        let id = trimmed(path.lowercased()).suffix(32)
        return id.count == 32 && id.allSatisfy(\.isHexDigit) ? String(id) : nil
    }

    private static func trimmed(_ path: String) -> String {
        path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
