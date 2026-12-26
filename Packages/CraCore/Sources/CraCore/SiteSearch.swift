import Foundation

/// One of Chromium's search engines, as chrome://settings/searchEngines lists and edits them: a
/// row of the profile's `keywords` table (Web Data), or its default engine, which the profile's
/// `default_search_provider_data.template_url_data` pref holds once one is picked. Arc's command
/// bar is Chromium's omnibox, so the default searches what is typed and an active keyword takes
/// Tab; Cra kept an engine list of its own and ignored both (reported on X, 2 Nov 2026: custom
/// engines did nothing, nor did editing the built-in ones).
public struct ChromiumSearchEngine: Equatable, Sendable {
    public var id: Int64
    public var name: String
    public var keyword: String
    /// Chromium's template: `{searchTerms}` and its other placeholders.
    public var url: String
    public var suggestURL: String
    public var faviconURL: String
    /// Chromium's built-in engines have one (Google 1, Bing 3, DuckDuckGo 92…).
    public var prepopulateID: Int
    /// Chromium may replace it: built-in and auto-added rows, until the user edits them.
    public var safeForAutoreplace: Bool
    /// TemplateURLData::ActiveStatus: 0 unspecified, 1 active, 2 deactivated.
    public var isActive: Int
    /// @bookmarks, @history, @tabs, @gemini…: Chrome's own pages, which Cra has no use for.
    public var starterPackID: Int
    public var syncGUID: String

    public init(id: Int64 = 0, name: String, keyword: String, url: String, suggestURL: String = "", faviconURL: String = "",
                prepopulateID: Int = 0, safeForAutoreplace: Bool = false, isActive: Int = 1, starterPackID: Int = 0, syncGUID: String = "") {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.url = url
        self.suggestURL = suggestURL
        self.faviconURL = faviconURL
        self.prepopulateID = prepopulateID
        self.safeForAutoreplace = safeForAutoreplace
        self.isActive = isActive
        self.starterPackID = starterPackID
        self.syncGUID = syncGUID
    }

    public func searchURL(_ query: String) -> String { Self.expand(url, query: query) }

    /// The engine's suggest endpoint for `query`, nil when it has none.
    public func suggestURL(_ query: String) -> URL? {
        // Google's own template asks for an answer behind an XSSI guard (`xssi=t`) and a session
        // only the omnibox has; its plain endpoint is the one Cra always used.
        let template = suggestURL.hasPrefix("{google:baseSuggestURL}") ? Self.googleSuggest : suggestURL
        return template.isEmpty ? nil : SerializedURL.parse(Self.expand(template, query: query))
    }

    private static let googleSuggest = "https://www.google.com/complete/search?client=chrome&ie=utf-8&oe=utf-8&q={searchTerms}"

    /// The settings page's "Search engines" list, the ones the picker offers: Chromium's own and
    /// whichever is the default.
    public var isBuiltIn: Bool { prepopulateID > 0 }

    /// Tab on its keyword scopes the bar to it, as Chromium's keyword mode does, for a keyword Chromium uses
    /// (`isUsableKeyword`). One whose address takes no search terms is a shortcut to that address instead
    /// (`shortcut`) and takes no Tab, as in Chromium (KeywordProvider::GetSubstitutingTemplateURLForInput, #1785).
    public var takesTab: Bool { isUsableKeyword && supportsReplacement }

    /// Chromium uses it as a keyword: an engine the user added, edited or activated, or a built-in one; not the sites
    /// Chromium adds by itself as you browse (inactive until activated, Arc 1.170) or the starter pack.
    var isUsableKeyword: Bool {
        starterPackID == 0 && isActive != 2 && (isActive == 1 || !safeForAutoreplace || prepopulateID > 0)
    }

    /// Its address takes the typed words (TemplateURLRef::SupportsReplacement): it has `{searchTerms}`.
    public var supportsReplacement: Bool { url.contains("{searchTerms}") }

    /// The keyword `query` types out in full when its address takes no search terms ("ghcra" for
    /// https://github.com/VictorKildahl/cra): Chromium's omnibox puts it above the default search (relevance 1500) and
    /// Return opens the address (KeywordProvider::FillInUrlAndContents, "a shorthand for a URL"). Words after the keyword
    /// make it no shortcut, and the default engine searches them, as there. Case and a leading `www.` don't count
    /// (AutocompleteInput::CleanUserInputKeyword). #1785, from XQ-Gang on #1777.
    public static func shortcut(for query: String, among keywords: [ChromiumSearchEngine]) -> ChromiumSearchEngine? {
        var t = query.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("www.") { t.removeFirst(4) }
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        return keywords.first { $0.isUsableKeyword && !$0.supportsReplacement && $0.keyword.lowercased() == t }
    }

    // MARK: Templates

    /// Google's own placeholders resolve to its host; Chrome fills the rest in from the browser's
    /// state (RLZ, field trials, the page's URL), which a search from the bar has none of.
    private static let fixed: [String: String] = [
        "searchTerms": "", "inputEncoding": "UTF-8", "outputEncoding": "UTF-8",
        "google:baseURL": "https://www.google.com/", "google:baseSuggestURL": "https://www.google.com/complete/",
        "google:suggestPath": "search", "google:suggestClient": "chrome",
    ]

    /// Chromium's TemplateURLRef replacement for a typed query: `{searchTerms}` is the query
    /// percent-encoded (as a path where it lies in the path, #1777), `{language}` the first preferred language, the known Google ones their
    /// values, and every other placeholder, optional (`{startPage?}`) or not, nothing. A query
    /// parameter left without a value goes too.
    public static func expand(_ template: String, query: String, language: String = "en") -> String {
        var out = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}") else { out += rest[open...]; rest = ""; break }
            let name = String(rest[rest.index(after: open)..<close])
            switch name {
            case "searchTerms": out += inPath(out) ? encodePath(query) : encode(query)
            case "language": out += language
            default: out += fixed[name] ?? ""
            }
            rest = rest[rest.index(after: close)...]
        }
        out += rest
        return tidyQuery(out)
    }

    /// Whether a placeholder after `prefix` lies in the address's path: past the host, before any ? or #.
    private static func inPath(_ prefix: String) -> Bool {
        guard let scheme = prefix.range(of: "://"), !prefix.contains("?"), !prefix.contains("#") else { return false }
        return prefix[scheme.upperBound...].contains("/")
    }

    /// Words in the path, as Chromium's TemplateURLRef escapes them there (base::EscapePath, #1777): printable ASCII stays
    /// but for space and "#%:<>?[\]^`{|}, so a slash stays a slash ("github.com/%s" with "owner/repo").
    private static func encodePath(_ s: String) -> String {
        var allowed = CharacterSet(charactersIn: Unicode.Scalar(0x21)...Unicode.Scalar(0x7E))
        allowed.remove(charactersIn: "\"#%:<>?[\\]^`{|}")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Unreserved characters stay, everything else is %-encoded (a space as %20).
    private static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Drops what emptied placeholders leave in the query: "search?q=a&&gs_ri=&ie=UTF-8&" →
    /// "search?q=a&ie=UTF-8".
    private static func tidyQuery(_ url: String) -> String {
        guard let q = url.firstIndex(of: "?") else { return url }
        let hashAt = url[q...].firstIndex(of: "#") ?? url.endIndex
        let parts = url[url.index(after: q)..<hashAt].split(separator: "&", omittingEmptySubsequences: true).filter { !$0.hasSuffix("=") }
        let query = parts.joined(separator: "&")
        return String(url[..<q]) + (query.isEmpty ? "" : "?" + query) + url[hashAt...]
    }

    // MARK: The default engine pref

    /// `default_search_provider_data.template_url_data` (or its mirror) as Chromium writes it;
    /// nil when it holds no engine.
    public init?(templateURLData d: [String: Any]) {
        guard let name = d["short_name"] as? String, let keyword = d["keyword"] as? String, let url = d["url"] as? String,
              !name.isEmpty, !keyword.isEmpty, !url.isEmpty else { return nil }
        func int(_ key: String) -> Int { (d[key] as? Int) ?? (d[key] as? String).flatMap { Int($0) } ?? 0 }
        self.init(id: Int64(int("id")), name: name, keyword: keyword, url: url, suggestURL: d["suggestions_url"] as? String ?? "",
                  faviconURL: d["favicon_url"] as? String ?? "", prepopulateID: int("prepopulate_id"),
                  safeForAutoreplace: d["safe_for_autoreplace"] as? Bool ?? false, isActive: int("is_active"),
                  starterPackID: int("starter_pack_id"), syncGUID: d["synced_guid"] as? String ?? "")
    }

    /// What Cra writes to that pref to make this the default, in Chromium's own keys
    /// (TemplateURLDataToDictionary). Chromium finds the engine by its GUID and makes it the default.
    public var templateURLData: [String: Any] {
        var d: [String: Any] = [
            "short_name": name, "keyword": keyword, "url": url, "suggestions_url": suggestURL, "favicon_url": faviconURL,
            "prepopulate_id": prepopulateID, "safe_for_autoreplace": safeForAutoreplace, "is_active": isActive,
            "starter_pack_id": starterPackID, "input_encodings": ["UTF-8"], "alternate_urls": [String](),
            "date_created": "0", "last_modified": "0", "usage_count": 0,
        ]
        if id != 0 { d["id"] = String(id) }
        if !syncGUID.isEmpty { d["synced_guid"] = syncGUID }
        return d
    }

    // MARK: Cra's own list (settings.json `searchEngine`)

    /// What Cra's engine setting meant, as Chromium would hold it: the default until Chromium has
    /// one of its own, and the engine an older setting moves to Chromium (Kagi isn't built in).
    public init(_ legacy: SearchEngine) {
        switch legacy {
        case .google:
            self.init(name: "Google", keyword: "google.com", url: "{google:baseURL}search?q={searchTerms}&ie={inputEncoding}",
                      suggestURL: Self.googleSuggest,
                      faviconURL: "https://www.google.com/favicon.ico", prepopulateID: 1, safeForAutoreplace: true, isActive: 0)
        case .duckduckgo:
            self.init(name: "DuckDuckGo", keyword: "duckduckgo.com", url: "https://duckduckgo.com/?q={searchTerms}",
                      suggestURL: "https://duckduckgo.com/ac/?q={searchTerms}&type=list",
                      faviconURL: "https://duckduckgo.com/favicon.ico", prepopulateID: 92, safeForAutoreplace: true, isActive: 0)
        case .bing:
            self.init(name: "Microsoft Bing", keyword: "bing.com", url: "https://www.bing.com/search?q={searchTerms}",
                      suggestURL: "https://www.bing.com/osjson.aspx?query={searchTerms}",
                      faviconURL: "https://www.bing.com/favicon.ico", prepopulateID: 3, safeForAutoreplace: true, isActive: 0)
        // Brave and Ecosia with Chromium's own keywords, so the row of a country whose list has them is the one picked.
        case .brave:
            self.init(name: "Brave", keyword: "search.brave.com", url: "https://search.brave.com/search?q={searchTerms}",
                      suggestURL: "https://search.brave.com/api/suggest?q={searchTerms}", faviconURL: "https://cdn.search.brave.com/serp/favicon.ico")
        case .kagi:
            self.init(name: "Kagi", keyword: "kagi.com", url: "https://kagi.com/search?q={searchTerms}",
                      suggestURL: "https://kagi.com/api/autosuggest?q={searchTerms}", faviconURL: "https://kagi.com/favicon.ico")
        case .ecosia:
            self.init(name: "Ecosia", keyword: "ecosia.org", url: "https://www.ecosia.org/search?q={searchTerms}",
                      suggestURL: "https://ac.ecosia.org/autocomplete?q={searchTerms}&type=list", faviconURL: "https://www.ecosia.org/favicon.ico")
        case .startpage:
            self.init(name: "Startpage", keyword: "startpage.com", url: "https://www.startpage.com/sp/search?query={searchTerms}",
                      suggestURL: "https://www.startpage.com/osuggestions?q={searchTerms}", faviconURL: "https://www.startpage.com/favicon.ico")
        }
    }

    /// The built-in row an older Cra setting means (same prepopulate id or keyword), else that
    /// setting as an engine of its own.
    public static func migrating(_ legacy: SearchEngine, among engines: [ChromiumSearchEngine]) -> ChromiumSearchEngine {
        let wanted = ChromiumSearchEngine(legacy)
        return engines.first { $0.prepopulateID > 0 && $0.prepopulateID == wanted.prepopulateID }
            ?? engines.first { $0.keyword.lowercased() == wanted.keyword }
            ?? wanted
    }
}

// MARK: A space's own engine (GitHub #306)

extension ChromiumSearchEngine {
    /// What a space's Search Engine menu offers: the profile's built-in engines and those the user
    /// added on the settings page, not the sites Chromium picks up while browsing or the starter
    /// pack. Before the profile's Web Data can be read, Cra's own list stands in.
    public static func spaceChoices(among engines: [ChromiumSearchEngine]) -> [ChromiumSearchEngine] {
        let picked = engines.filter { $0.starterPackID == 0 && $0.isActive != 2 && ($0.isBuiltIn || !$0.safeForAutoreplace) }
        return picked.isEmpty ? SearchEngine.allCases.map { ChromiumSearchEngine($0) } : withCrasOwn(picked)
    }

    /// Settings ▸ Profiles' Search engine menu: the profile's built-in engines, then the ones Cra adds that Chromium's
    /// list lacks (SearchEngine.beyondChromium), then the ones added on Settings ▸ Profiles' card (`custom`), and the
    /// current engine first when it is none of those.
    public static func settingsChoices(builtIn: [ChromiumSearchEngine], custom: [CustomSearchEngine] = [],
                                       current: ChromiumSearchEngine) -> [ChromiumSearchEngine] {
        var list = withCrasOwn(builtIn)
        let keywords = Set(list.map { $0.keyword.lowercased() })
        list += custom.map(\.chromium).filter { !keywords.contains($0.keyword.lowercased()) }
        if !list.contains(where: { $0.keyword == current.keyword }) { list.insert(current, at: 0) }
        return list
    }

    /// `engines` and then Cra's own additions (SearchEngine.beyondChromium) that aren't among them already, by keyword,
    /// by Chromium's built-in id or by the site they search, so a Startpage the user added on the settings page isn't
    /// offered twice.
    static func withCrasOwn(_ engines: [ChromiumSearchEngine]) -> [ChromiumSearchEngine] {
        engines + crasOwn(lackedBy: engines)
    }

    /// What the command bar takes Tab on in a profile: `keywords`, its own with Settings ▸ Profiles' list joined
    /// (CustomSearchEngine.joined), then each of Cra's own additions that its usable keywords lack, by keyword, by
    /// Chromium's built-in id or by site, as the menus offer them, so Kagi's keyword takes Tab where Kagi is in the menu. Read each time, as the list
    /// is: nothing goes into the profile's Chromium list.
    public static func withCrasOwnKeywords(_ keywords: [ChromiumSearchEngine]) -> [ChromiumSearchEngine] {
        keywords + crasOwn(lackedBy: keywords.filter(\.isUsableKeyword))
    }

    /// Cra's own additions (SearchEngine.beyondChromium) that `engines` lack, by keyword, by the site they search, or by
    /// Chromium's built-in id (prepopulate_id), which a row keeps under a keyword the user changed on the settings page:
    /// Google's address is a template, {google:baseURL}, with no site to read.
    private static func crasOwn(lackedBy engines: [ChromiumSearchEngine]) -> [ChromiumSearchEngine] {
        let hosts = Set(engines.compactMap(\.searchHost))
        let keywords = Set(engines.map { $0.keyword.lowercased() })
        let builtIn = Set(engines.map(\.prepopulateID).filter { $0 > 0 })
        return SearchEngine.beyondChromium.map { ChromiumSearchEngine($0) }
            .filter { !keywords.contains($0.keyword) && !hosts.contains($0.searchHost ?? "") && !builtIn.contains($0.prepopulateID) }
    }

    /// The host the engine's results come from, without `www.`.
    var searchHost: String? {
        guard let host = URL(string: url.replacingOccurrences(of: "{searchTerms}", with: "q"))?.host?.lowercased() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The engine typed text searches in a space: the space's own (`keyword`) where its profile
    /// has that engine, else the one Cra's list knows by that keyword, else the profile's default,
    /// which a space without one, or with an engine since removed, falls back to.
    public static func forSpace(keyword: String?, default fallback: ChromiumSearchEngine,
                                among engines: [ChromiumSearchEngine]) -> ChromiumSearchEngine {
        guard let wanted = keyword?.lowercased(), !wanted.isEmpty else { return fallback }
        if fallback.keyword.lowercased() == wanted { return fallback }
        return engines.first { $0.keyword.lowercased() == wanted && $0.starterPackID == 0 }
            ?? SearchEngine.allCases.map({ ChromiumSearchEngine($0) }).first { $0.keyword == wanted }
            ?? fallback
    }
}

/// A space whose typed searches go somewhere else than its profile's search engine, by names: the line Settings ▸
/// Profiles shows under Search engine.
public struct SpaceSearchElsewhere: Identifiable, Equatable, Sendable {
    /// The space.
    public let id: UUID
    public let space: String
    public let engine: String

    /// Those of `spaces` (a profile's) with an engine of their own that isn't the profile's (`fallback`). A space's engine
    /// comes before the profile's, and Settings said nothing of it: a pick there, or removing the engine on Chromium's
    /// page, changed nothing in that space (GitHub #2481). A space whose engine is gone searches the profile's, and isn't
    /// listed; nor is one that has the profile's engine as its own, until the profile takes another.
    public static func list(_ spaces: [Space], default fallback: ChromiumSearchEngine,
                            among engines: [ChromiumSearchEngine]) -> [SpaceSearchElsewhere] {
        spaces.compactMap { space in
            let engine = ChromiumSearchEngine.forSpace(keyword: space.searchEngine, default: fallback, among: engines)
            guard engine.keyword.lowercased() != fallback.keyword.lowercased() else { return nil }
            return SpaceSearchElsewhere(id: space.id, space: space.title, engine: engine.name)
        }
    }
}

/// What Tab scopes the command bar to on a site (Arc's Site Search): one of Arc's sites, or one
/// of Chromium's keywords.
public struct SiteSearch: Equatable, Sendable {
    public let name: String
    /// What the typed text has to start (Chromium's keyword).
    public let host: String
    /// `%s` (Arc's list) or Chromium's template.
    public let url: String
    /// The pill's colour, "#RRGGBB"; nil takes the space's, as the tabs scope does.
    public let color: String?

    public init(name: String, host: String, url: String, color: String?) {
        self.name = name
        self.host = host
        self.url = url
        self.color = color
    }

    public init(_ engine: ChromiumSearchEngine) {
        // Arc keys the colour on the engine's URL, not its keyword (`autoActivatedEngineURLToPrimaryColor`,
        // Arc 1.173), so YouTube's red stays when its keyword becomes "yt". Match one of Arc's own addresses, as
        // seeded into the profile (#2563), then the search URL's host, including site subdomains such as
        // www.youtube.com and da.wikipedia.org: Google Maps searches on www.google.com, which its host would miss.
        let target = URL(string: engine.searchURL(""))?.host(percentEncoded: false)?.lowercased()
        let arc = Self.arcSite(searching: engine.url, keyword: engine.keyword)
            ?? target.flatMap { host in Self.all.first { host == $0.host || host.hasSuffix("." + $0.host) } }
        self.init(name: engine.name, host: engine.keyword, url: engine.url, color: arc?.color)
    }

    /// The address with Chromium's placeholder, as Arc's site is written into a profile's keywords (SiteSearchSeed).
    var template: String { url.replacingOccurrences(of: "%s", with: "{searchTerms}") }

    /// The one of Arc's sites that searches exactly `url`, `%s` or Chromium's `{searchTerms}`: the one under `keyword` where
    /// two do (x.com and twitter.com both search x.com).
    static func arcSite(searching url: String, keyword: String) -> SiteSearch? {
        let wanted = url.replacingOccurrences(of: "%s", with: "{searchTerms}")
        let sites = all.filter { $0.template == wanted }
        return sites.first { $0.host == keyword.lowercased() } ?? sites.first
    }

    /// The hint at the field's end while Tab offers it: "Search YouTube", or Arc's "Ask ChatGPT" (#828).
    public var hint: String { self == ChatGPTCommandBar.site ? ChatGPTCommandBar.ask : L10n.tr("Search \(name)") }
    /// The scoped field's placeholder: "Search…", or ChatGPT's "Send a Message…".
    public var placeholder: String { self == ChatGPTCommandBar.site ? ChatGPTCommandBar.placeholder : L10n.tr("Search…") }
    /// The scoped row's caption: "Search YouTube"; ChatGPT's row has none.
    public var rowCaption: String? { self == ChatGPTCommandBar.site ? nil : L10n.tr("Search \(name)") }

    /// Built-in sites can search on another host (Maps on www.google.com), also once seeded into the profile as rows
    /// (#2563). A Chromium keyword like "li" isn't necessarily a hostname, so take the origin of its expanded search URL.
    public var homeURL: String? {
        if Self.all.contains(self) { return "https://\(host)/" }
        if let site = Self.arcSite(searching: url, keyword: host) { return "https://\(site.host)/" }
        guard let page = URL(string: searchURL("")), let scheme = page.scheme?.lowercased(),
              scheme == "https" || scheme == "http", page.host?.isEmpty == false,
              page.user == nil, page.password == nil else { return nil }
        return URL(string: "/", relativeTo: page)?.absoluteString
    }

    /// Arc's own sites are Chromium keywords there, so the words are escaped as Chromium does it: a "+" stays a plus ("c++").
    public func searchURL(_ query: String) -> String {
        ChromiumSearchEngine.expand(template, query: query)
    }

    /// "twit" offers X (twitter.com) though it completes to twitch.tv; the completed host
    /// wins when it is a site search itself. Chromium's keywords come in around Arc's sites: one
    /// typed out in full wins ("goo" for a Google edited to that), one started only after Arc's
    /// sites have had their turn, and from two letters on. `sites` is Arc's list until the profile holds
    /// them as rows, then those rows (SiteSearchSeed.sites, #2563).
    public static func match(_ q: String, completion: String?, keywords: [ChromiumSearchEngine] = [], sites: [SiteSearch] = all) -> SiteSearch? {
        var t = q.lowercased()
        if t.hasPrefix("www.") { t.removeFirst(4) }
        guard !t.isEmpty, !t.contains(" "), !t.contains("/") else { return nil }
        let offered = keywords.filter(\.takesTab)
        if let exact = offered.first(where: { $0.keyword.lowercased() == t }) { return scope(exact, among: sites) }
        if let host = completion.flatMap(completionHost),
           let site = sites.first(where: { $0.host == host && $0.host.hasPrefix(t) }) { return site }
        if let site = sites.first(where: { $0.host.hasPrefix(t) }) { return site }
        guard t.count >= 2 else { return nil }
        return offered.first { $0.keyword.lowercased().hasPrefix(t) }.map { scope($0, among: sites) }
    }

    /// Lowercased bare host from an inline completion address (`CommandBarDedupe.completionAddress`, which may carry a
    /// port, path, query, fragment, or leading `www.`). Checks for `://` only before the first `/`, `?`, or `#` so a
    /// nested URL in the path, query, or fragment is not misread as a scheme.
    private static func completionHost(_ completion: String) -> String? {
        let trimmed = completion.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let delim = trimmed.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? trimmed.endIndex
        let hasScheme = trimmed.range(of: "://").map { $0.lowerBound < delim } ?? false
        return LinkRedirectRouting.normalizedHost(of: hasScheme ? trimmed : "https://" + trimmed)
    }

    /// What Tab scopes to on a keyword's row: the one of `sites` it stands for, which has the site's colour also on an
    /// address changed in Settings (SiteSearchSeed.sites), or else the row by itself.
    private static func scope(_ row: ChromiumSearchEngine, among sites: [SiteSearch]) -> SiteSearch {
        sites.first { $0.host == row.keyword && $0.name == row.name && $0.url == row.url } ?? SiteSearch(row)
    }

    /// Chromium's pref for "Activate keyword shortcuts with: Space or Tab" on chrome://settings/searchEngines; on until
    /// the user picks Tab alone.
    public static let spaceTriggersPref = "omnibox.keyword_space_triggering_enabled"

    /// Space typed at the end of a keyword typed out in full scopes the bar to its engine, as Chromium's omnibox
    /// does (OmniboxEditModel::ShouldAcceptKeywordAfterInsertingSpaceAtEnd): "yt" then Space searches YouTube with
    /// a `yt` shortcut, "duckduckgo.com" then Space DuckDuckGo (giladgd, #944: Cra took only Tab). Only Chromium's
    /// keywords that take Tab do, not a keyword only started, and not a pasted space. Backspace then gives back
    /// the keyword with its space, so the next Space types one (Chromium's ClearKeyword).
    public static func spaceMatch(before: String, after: String, typed: Bool, keywords: [ChromiumSearchEngine],
                                  sites: [SiteSearch] = [], spaceTriggers: Bool) -> SiteSearch? {
        guard spaceTriggers, typed, after == before + " " else { return nil }
        var t = before.lowercased()
        if t.hasPrefix("www.") { t.removeFirst(4) }
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        return keywords.first { $0.takesTab && $0.keyword.lowercased() == t }.map { scope($0, among: sites) }
    }

    /// Whether typing Space right after `rawQuery` scopes the bar to `site` (#2048). Shares `spaceMatch`'s exact
    /// rules so the trailing hint advertises Space only when pressing Space actually triggers the offered scope
    /// (never on a partial prefix, built-in-only site, or the keyword-plus-space left after Backspace).
    public static func acceptsSpace(for rawQuery: String, site: SiteSearch, keywords: [ChromiumSearchEngine],
                                    sites: [SiteSearch] = [], spaceTriggers: Bool) -> Bool {
        spaceMatch(before: rawQuery, after: rawQuery + " ", typed: true, keywords: keywords, sites: sites, spaceTriggers: spaceTriggers) == site
    }

    /// Arc ships its keyword shortcuts on Tab alone (#854); Chromium's default is Space or Tab. A loaded profile whose
    /// Preferences file holds no choice (`preferencesFile`, as Chromium last wrote it) is set to Arc's, so the settings
    /// page shows Tab and "Space or Tab" picked there is a choice Cra keeps (#944). False once the file has one, while
    /// the profile hasn't loaded (`livePrefJSON` nil), or when the file can't be read.
    public static func takesArcSpaceDefault(livePrefJSON: String?, preferencesFile: Data?) -> Bool {
        guard livePrefJSON != nil, let preferencesFile,
              let root = (try? JSONSerialization.jsonObject(with: preferencesFile)) as? [String: Any] else { return false }
        let omnibox = root["omnibox"] as? [String: Any]
        return omnibox?["keyword_space_triggering_enabled"] == nil && root["omnibox.keyword_space_triggering_enabled"] == nil
    }

    /// The pref as Chromium hands it over (JSON, nil until the profile has loaded): on unless it says false.
    public static func spaceTriggers(prefJSON: String?) -> Bool {
        prefJSON?.trimmingCharacters(in: .whitespacesAndNewlines) != "false"
    }

    /// `all` with the addresses changed in Settings ▸ Profiles ▸ Site shortcuts (`AppSettings.siteSearchAddresses`,
    /// Discussion #2190). A changed site keeps its name, colour and host, and its new host offers it too, once every
    /// site has had its turn. An address that doesn't parse leaves its site as it was.
    public static func sites(addresses: [String: String]) -> [SiteSearch] {
        guard !addresses.isEmpty else { return all }
        var byNewHost: [SiteSearch] = []
        let sites = all.map { site -> SiteSearch in
            guard let address = addresses[site.host],
                  case .success(let engine) = CustomSearchEngine.parse(address, existing: []) else { return site }
            let url = engine.chromium.url
            if engine.keyword != site.host {
                byNewHost.append(SiteSearch(name: site.name, host: engine.keyword, url: url, color: site.color))
            }
            return SiteSearch(name: site.name, host: site.host, url: url, color: site.color)
        }
        return sites + byNewHost
    }

    /// Arc 1.170's list, in its order; colours measured off its pills.
    public static let all: [SiteSearch] = [
        SiteSearch(name: "Google Drive", host: "drive.google.com", url: "https://drive.google.com/drive/search?q=%s", color: "#0F9D58"),
        SiteSearch(name: "Gmail", host: "mail.google.com", url: "https://mail.google.com/mail/u/0/#search/%s", color: "#D44638"),
        SiteSearch(name: "Google Maps", host: "maps.google.com", url: "https://www.google.com/maps/search/%s", color: "#FBBC05"),
        SiteSearch(name: "Google Calendar", host: "calendar.google.com", url: "https://calendar.google.com/calendar/u/0/r/search?q=%s", color: "#9C27B0"),
        SiteSearch(name: "Google Docs", host: "docs.google.com", url: "https://docs.google.com/document/u/0/?q=%s", color: "#4285F4"),
        SiteSearch(name: "Dropbox", host: "dropbox.com", url: "https://www.dropbox.com/search/personal?&query=%s", color: "#007EE5"),
        SiteSearch(name: "Amazon", host: "amazon.com", url: "https://www.amazon.com/s?k=%s", color: "#FF9900"),
        SiteSearch(name: "GitHub", host: "github.com", url: "https://github.com/search?q=%s", color: "#743FC7"),
        SiteSearch(name: "Figma", host: "figma.com", url: "https://www.figma.com/files/search?q=%s", color: "#F24E1E"),
        SiteSearch(name: "X", host: "x.com", url: "https://x.com/search?q=%s", color: "#000000"),
        SiteSearch(name: "X", host: "twitter.com", url: "https://x.com/search?q=%s", color: "#000000"),
        SiteSearch(name: "YouTube", host: "youtube.com", url: "https://www.youtube.com/results?search_query=%s", color: "#FF0000"),
        SiteSearch(name: "Wikipedia", host: "wikipedia.org", url: "https://wikipedia.org/w/index.php?search=%s", color: "#FFA500"),
        SiteSearch(name: "Reddit", host: "reddit.com", url: "https://www.reddit.com/search/?q=%s", color: "#FF4500"),
        SiteSearch(name: "SoundCloud", host: "soundcloud.com", url: "https://soundcloud.com/search?q=%s", color: "#F85216"),
        SiteSearch(name: "Asana", host: "asana.com", url: "https://app.asana.com/0/search?q=%s", color: "#F06A6A"),
        SiteSearch(name: "LinkedIn", host: "linkedin.com", url: "https://linkedin.com/search/results/all/?keywords=%s", color: "#0B66C2"),
        SiteSearch(name: "Apple Music", host: "music.apple.com", url: "https://music.apple.com/us/search?term=%s", color: "#FA2A44"),
        SiteSearch(name: "Spotify", host: "spotify.com", url: "https://open.spotify.com/search/%s", color: "#1DB954"),
    ]
}
