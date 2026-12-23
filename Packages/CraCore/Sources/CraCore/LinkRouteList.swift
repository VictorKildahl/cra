import CoreGraphics
import Foundation

// What the Air Traffic Control sheet decides: warnings, search, where a dragged row lands and what an edit saves.
// Matching itself is in LinkRoute.

/// What is wrong with a route as it stands in its list.
public enum LinkRouteIssue: Equatable, Sendable {
    /// Blank, "https://", "www.", or a host route whose text has no host.
    case matchesNothing
    /// An earlier route takes every link this one matches.
    case neverReached(by: UUID)
    /// It opens in a space that is gone.
    case spaceDeleted
}

public enum LinkRouteList {
    /// One issue per route at most, in the order of `LinkRouteIssue`'s cases.
    public static func issues(in routes: [LinkRoute], spaceExists: (UUID) -> Bool) -> [UUID: LinkRouteIssue] {
        var issues: [UUID: LinkRouteIssue] = [:]
        var earlier: [(id: UUID, reach: Reach)] = []
        for route in routes {
            // Not added to `earlier`: every text contains "", but a blank route takes no link.
            guard let reach = Reach(route) else {
                issues[route.id] = .matchesNothing
                continue
            }
            if let first = earlier.first(where: { $0.reach.covers(reach) }) {
                issues[route.id] = .neverReached(by: first.id)
            } else if let space = route.destination.namedSpace, !spaceExists(space) {
                issues[route.id] = .spaceDeleted
            }
            earlier.append((route.id, reach))
        }
        return issues
    }

    /// Routes that a search shows, in list order: the text or the destination's name contains the query, without case
    /// and diacritics, or the query is a link the route matches. A blank query shows all.
    public static func search(_ query: String, in routes: [LinkRoute], destinationName: (LinkDestination) -> String) -> [LinkRoute] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return routes }
        let link = link(from: query)
        func names(_ s: String) -> Bool { s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return routes.filter { route in
            names(route.text) || names(destinationName(route.destination)) || link.map(route.matches) == true
        }
    }

    /// The query as a link to check, `https://` added when it has no scheme. nil when it doesn't read as an http(s)
    /// address, by the command bar's own rule for telling an address from a search.
    public static func link(from query: String) -> String? {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.contains(where: \.isWhitespace), TypedURL.looksLikeURL(typed, filePaths: false) else { return nil }
        // At the start only: "example.com/?next=https://x.com" has no scheme of its own.
        let hasScheme = typed.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil
        let link = hasScheme ? typed : "https://" + typed
        return LinkRedirectRouting.normalizedHost(of: link) == nil ? nil : link
    }

    /// First match wins; nil when none matches.
    public static func winner(for link: String, in routes: [LinkRoute]) -> LinkRoute? {
        routes.first { $0.matches(link) }
    }

    /// The list with the route at `index`, counted in the list as it is afterwards and clamped to it. An unknown id
    /// leaves the list alone.
    public static func moved(_ routes: [LinkRoute], id: UUID, to index: Int) -> [LinkRoute] {
        guard let from = routes.firstIndex(where: { $0.id == id }) else { return routes }
        var routes = routes
        let route = routes.remove(at: from)
        routes.insert(route, at: min(max(index, 0), routes.count))
        return routes
    }

    /// Where a dragged row lands: rows have different heights and no spacing, the drag moved it by `translation` points,
    /// and it passes a neighbour once its centre passes the centre that neighbour has at rest.
    public static func dropIndex(from index: Int, translation: CGFloat, heights: [CGFloat]) -> Int {
        guard heights.indices.contains(index) else { return index }
        var centres: [CGFloat] = []
        var top: CGFloat = 0
        for height in heights {
            centres.append(top + height / 2)
            top += height
        }
        let dragged = centres[index] + translation
        let passedBelow = centres[(index + 1)...].prefix { dragged > $0 }.count
        let passedAbove = centres[..<index].reversed().prefix { dragged < $0 }.count
        return index + passedBelow - passedAbove
    }
}

private extension LinkDestination {
    var namedSpace: UUID? {
        switch self {
        case .mostRecentSpace: return nil
        case .space(let id): return id
        case .littleWindow(let space): return space
        }
    }
}

/// The links a route takes, read from its text once so a long list can be compared pair by pair. nil for a route that
/// takes none.
private struct Reach {
    let match: LinkMatchStyle
    /// "Contains": what the link must contain. "Is equal to": the host and path it must have.
    let text: String
    /// The one host every link it takes is on, when its text settles that.
    let host: String?

    init?(_ route: LinkRoute) {
        let typed = route.text.trimmingCharacters(in: .whitespacesAndNewlines)
        match = route.match
        switch route.match {
        case .contains:
            text = LinkRoute.normalized(typed)
            host = nil
            if text.isEmpty { return nil }
        case .equals:
            text = String(LinkRoute.page(LinkRoute.normalized(typed)))
            host = Self.host(ofPage: text)
            if text.isEmpty { return nil }
        case .host:
            text = ""
            host = LinkRedirectRouting.normalizedHost(of: typed.contains("://") ? typed : "https://" + typed)
            if host == nil { return nil }
        }
    }

    /// Whether this route takes every http(s) link `other` takes. False when unsure: a wrong
    /// "never used" could get a working route deleted.
    func covers(_ other: Reach) -> Bool {
        switch (match, other.match) {
        case (.contains, .contains), (.contains, .equals):
            // For "Is equal to" the slashes and query it ignores are gone from its text: "example.com/a/" isn't in
            // every link that equals it, as https://example.com/a does too.
            return other.text.contains(text)
        case (.contains, .host):
            // "Contains" searches the link as written and the host is compared as decoded, so an international
            // name can be in one spelling and not in the other.
            guard let host = other.host, text.allSatisfy(\.isASCII), host.allSatisfy(\.isASCII), !host.contains("xn--") else { return false }
            return host.contains(text)
        case (.equals, .equals):
            return text == other.text
        case (.host, .host), (.host, .equals):
            return host != nil && host == other.host
        case (.equals, .contains), (.equals, .host), (.host, .contains):
            return false
        }
    }

    /// The host of every http(s) link that equals `page`. nil when the text before the path is more than a host and a
    /// port ("someone@x.com", "mailto:someone@x.com"), where it takes a guess.
    private static func host(ofPage page: String) -> String? {
        let site = page.prefix { $0 != "/" }
        guard site.range(of: #"^[a-z0-9._\-]+(:[0-9]*)?$"#, options: .regularExpression) != nil else { return nil }
        // `page` has already lost one "www.", and reading the host drops one: without it back, "www.www.x.com" would
        // read as x.com.
        return LinkRedirectRouting.normalizedHost(of: "https://www." + page)
    }
}

/// The one route being edited in the sheet. Nothing reaches the saved list until `commit`: the routes are live and
/// sync, so a half-typed "x" would already take example.com.
public struct LinkRouteEditor: Equatable {
    /// nil when no row is open.
    public var draft: LinkRoute?
    public private(set) var isNew = false
    /// The route as it was opened, to tell what was edited.
    private var original: LinkRoute?

    public init() {}

    public mutating func edit(_ route: LinkRoute) {
        draft = route
        original = route
        isNew = false
    }

    /// Opens a fresh route.
    public mutating func add() {
        draft = LinkRoute()
        original = nil
        isNew = true
    }

    public mutating func cancel() {
        draft = nil
        original = nil
        isNew = false
    }

    /// Closes the editor and returns the list with the draft saved, its text trimmed. A blank draft never replaces a
    /// saved text: an existing route keeps its own and takes the other changes, a new one is dropped. Only what was
    /// changed here is written, or a row left open would undo what another Mac synced meanwhile. For the same reason a
    /// route that vanished meanwhile is added back, at the end, only if it was edited and isn't blank.
    public mutating func commit(to routes: [LinkRoute]) -> [LinkRoute] {
        guard let draft else { return routes }
        let original = original
        cancel()
        guard draft != original else { return routes }
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var routes = routes
        if let i = routes.firstIndex(where: { $0.id == draft.id }) {
            if draft.text != original?.text, !text.isEmpty { routes[i].text = text }
            if draft.match != original?.match { routes[i].match = draft.match }
            if draft.destination != original?.destination { routes[i].destination = draft.destination }
        } else if !text.isEmpty {
            routes.append(LinkRoute(id: draft.id, match: draft.match, text: text, destination: draft.destination))
        }
        return routes
    }

    /// The list as the sheet shows it while editing: the draft in its row, or at the end when it has none, as `commit`
    /// would save it.
    public func shown(_ routes: [LinkRoute]) -> [LinkRoute] {
        guard let draft else { return routes }
        guard let i = routes.firstIndex(where: { $0.id == draft.id }) else { return routes + [draft] }
        var routes = routes
        routes[i] = draft
        return routes
    }
}
