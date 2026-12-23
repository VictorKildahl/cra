import CoreGraphics
import CraCore
import Foundation
import Testing

/// The Air Traffic Control sheet's decisions: the warnings on a route, the search field, dragging and editing.
struct LinkRouteListTests {
    private func issues(_ routes: [LinkRoute], gone: Set<UUID> = []) -> [LinkRouteIssue?] {
        let found = LinkRouteList.issues(in: routes) { !gone.contains($0) }
        return routes.map { found[$0.id] }
    }

    // MARK: Issues

    @Test(arguments: [
        (LinkMatchStyle.contains, "", true),
        (.contains, " \n ", true),
        (.contains, "https://", true),
        (.contains, "https://www.", true),
        (.contains, "WWW.", true),
        (.contains, "x", false),
        (.contains, "/", false),
        (.equals, "", true),
        (.equals, "https://", true),
        (.equals, "www./", true),
        (.equals, "?a=b", true),
        (.equals, "x.com", false),
        (.host, "", true),
        (.host, "https://", true),
        (.host, "www.", true),
        (.host, "/path", true),
        (.host, "ftp://x.com", true),
        (.host, "x.com", false),
        (.host, " https://www.x.com/a ", false),
    ])
    func matchesNothing(style: LinkMatchStyle, text: String, nothing: Bool) {
        let route = LinkRoute(match: style, text: text)
        #expect(issues([route]) == [nothing ? .matchesNothing : nil])
        if nothing { #expect(Self.urls.allSatisfy { !route.matches($0) }) }
    }

    @Test(arguments: [
        // Contains, then contains: the later text has the earlier one in it.
        (LinkMatchStyle.contains, "example.com", LinkMatchStyle.contains, "example.com/call", true),
        (.contains, " https://www.Example.com ", .contains, "http://example.com", true),
        (.contains, "x.com", .contains, "500px.com", true),
        (.contains, "example.com/call", .contains, "example.com", false),
        // Contains, then equals: what "Is equal to" ignores isn't in every link it takes.
        (.contains, "example.com", .equals, "https://example.com/a", true),
        (.contains, "example.com/a", .equals, "example.com/a/", true),
        (.contains, "example.com/a/", .equals, "example.com/a/", false),
        (.contains, "q=1", .equals, "example.com/a?q=1", false),
        (.contains, "top", .equals, "example.com/a#top", false),
        // Contains, then host.
        (.contains, "x.com", .host, "x.com", true),
        (.contains, "x.com", .host, "https://mobile.x.com/home", true),
        (.contains, "x.com/", .host, "x.com", false),
        (.contains, "x.com:8080", .host, "x.com:8080", false),
        (.contains, "home", .host, "x.com/home", false),
        (.contains, "xn--bcher-kva.example", .host, "bücher.example", false),
        (.contains, "xn--bcher-kva.example", .host, "xn--bcher-kva.example", false),
        (.contains, "bücher.example", .host, "bücher.example", false),
        // Equals, then equals: the same page.
        (.equals, "example.com/a", .equals, "https://www.example.com/a/?x#y", true),
        (.equals, "example.com/a", .equals, "example.com/a/b", false),
        (.equals, "example.com", .equals, "example.com:8080", false),
        // Host, then host.
        (.host, "x.com", .host, "http://www.X.com:8080/a", true),
        (.host, "bücher.example", .host, "xn--bcher-kva.example", true),
        (.host, "x.com", .host, "mobile.x.com", false),
        // Host, then equals: the page is on that host.
        (.host, "x.com", .equals, "x.com", true),
        (.host, "x.com", .equals, "https://www.x.com/home/?a", true),
        (.host, "x.com", .equals, "x.com:8080/home", true),
        (.host, "x.com", .equals, "mobile.x.com", false),
        (.host, "x.com", .equals, "www.www.x.com", false),
        (.host, "www.www.x.com", .equals, "www.www.x.com", true),
        (.host, "x.com", .equals, "someone@x.com", false),
        (.host, "x.com", .equals, "mailto:someone@x.com", false),
        (.host, "x.com", .equals, "/x.com", false),
        // Nothing else is certain.
        (.host, "x.com", .contains, "x.com", false),
        (.host, "x.com", .contains, "https://x.com/home", false),
        (.equals, "x.com", .contains, "x.com", false),
        (.equals, "x.com", .host, "x.com", false),
    ])
    func neverReached(first: LinkMatchStyle, _ firstText: String, second: LinkMatchStyle, _ secondText: String, covered: Bool) {
        let a = LinkRoute(match: first, text: firstText), b = LinkRoute(match: second, text: secondText)
        #expect(issues([a, b]) == [nil, covered ? .neverReached(by: a.id) : nil])
    }

    private static let texts = [
        "", "https://", "www.", "/", "x", "com", "x.com", "x.com/", "https://www.x.com", "www.www.x.com", "mobile.x.com", "500px.com",
        "x.com:8080", "x.com:8080/a", "x.com/a", "x.com/a/", "x.com/a/b", "x.com/a?q=1", "x.com/A#top", "?q=1", "q=1", "#top", "x.com.",
        "someone@x.com", "someone@x.com/a", "mailto:someone@x.com", "ftp://x.com/a", "x.com/?next=https://y.com/a", "y.com", "y.com/a",
        "bücher.example", "xn--bcher-kva.example", "example", "xn--", "localhost:3000", "localhost", "127.0.0.1", "127.0.0.1:80/a", "[::1]", "::1", "x.com/a b",
    ]

    private static let urls: [String] = {
        let sites = ["x.com", "www.x.com", "www.www.x.com", "X.COM", "mobile.x.com", "500px.com", "x.com:8080", "www.x.com:8080", "x.com.", "y.com",
                     "someone@x.com", "www.someone@x.com", "someone@www.x.com", "x.com@y.com", "mailto:someone@x.com", "bücher.example", "xn--bcher-kva.example",
                     "www.xn--bcher-kva.example", "localhost", "localhost:3000", "127.0.0.1", "127.0.0.1:80", "[::1]", "[::1]:80"]
        let rests = ["", "/", "/a", "/a/", "/a//", "/a/b", "/A?q=1", "/a#top", "?q=1", "#top", "/a?next=https://y.com/a", "/?next=https://y.com/a", "/a%20b", "/500px.com", "/x.com"]
        return ["http://", "https://"].flatMap { scheme in sites.flatMap { site in rests.map { scheme + site + $0 } } }
    }()

    /// The promise behind the warning, over every pair of routes: no link reaches a route called unreachable.
    @Test func neverReachedHoldsForEveryLink() {
        let routes = LinkMatchStyle.allCases.flatMap { style in Self.texts.map { LinkRoute(match: style, text: $0) } }
        let taken = routes.map { route in Set(Self.urls.indices.filter { route.matches(Self.urls[$0]) }) }
        var covered = 0, coveredWithLinks = 0
        for (i, a) in routes.enumerated() {
            for (j, b) in routes.enumerated() where i != j {
                guard issues([a, b])[1] == .neverReached(by: a.id) else { continue }
                covered += 1
                if !taken[j].isEmpty { coveredWithLinks += 1 }
                let missed = taken[j].subtracting(taken[i]).map { Self.urls[$0] }
                #expect(missed.isEmpty, "\(a.match) \(a.text) doesn't take all of \(b.match) \(b.text)")
            }
        }
        #expect(covered > 200 && coveredWithLinks > 200, "the table has pairs that say something")
    }

    @Test func namesTheFirstRouteThatCovers() {
        let other = LinkRoute(text: "other.test"), wide = LinkRoute(text: "example"), narrow = LinkRoute(text: "example.com")
        let last = LinkRoute(text: "example.com/a")
        #expect(issues([other, wide, narrow, last]) == [nil, nil, .neverReached(by: wide.id), .neverReached(by: wide.id)])
        #expect(issues([last, narrow, wide, other]) == [nil, nil, nil, nil], "from narrow to wide each has links of its own")
    }

    @Test func aRouteThatMatchesNothingBlocksNoOther() {
        for style in LinkMatchStyle.allCases {
            for text in ["", "https://", "www."] {
                #expect(issues([LinkRoute(match: style, text: text), LinkRoute(text: "x.com"), LinkRoute(match: .host, text: "y.com")])
                    == [.matchesNothing, nil, nil])
            }
        }
    }

    @Test func deletedSpaces() {
        let work = UUID(), gone = UUID()
        func found(_ destination: LinkDestination) -> LinkRouteIssue? {
            issues([LinkRoute(text: "x.com", destination: destination)], gone: [gone])[0]
        }
        #expect(found(.space(gone)) == .spaceDeleted)
        #expect(found(.littleWindow(space: gone)) == .spaceDeleted)
        #expect(found(.space(work)) == nil)
        #expect(found(.littleWindow(space: work)) == nil)
        #expect(found(.littleWindowInUse) == nil)
        #expect(found(.mostRecentSpace) == nil)
    }

    /// Matching never asks whether the space is still there, so the links stop at such a route.
    @Test func aRouteToADeletedSpaceStillBlocks() {
        let gone = UUID()
        let first = LinkRoute(text: "x.com", destination: .space(gone)), second = LinkRoute(text: "x.com/a")
        #expect(issues([first, second], gone: [gone]) == [.spaceDeleted, .neverReached(by: first.id)])
    }

    @Test func oneIssueInOrder() {
        let gone = UUID()
        let first = LinkRoute(text: "x.com")
        #expect(issues([first, LinkRoute(text: " ", destination: .space(gone)), LinkRoute(text: "x.com/a", destination: .space(gone))], gone: [gone])
            == [nil, .matchesNothing, .neverReached(by: first.id)])
        #expect(LinkRouteList.issues(in: []) { _ in true }.isEmpty)
    }

    // MARK: Search

    @Test(arguments: [
        ("", ["github.com", "x.com", "Bücher.example", "docs"]),
        ("  \n", ["github.com", "x.com", "Bücher.example", "docs"]),
        ("GITHUB", ["github.com"]),
        (" bucher ", ["Bücher.example"]),
        ("example", ["Bücher.example"]),
        // The destination's name.
        ("Büro", ["x.com", "docs"]),
        ("buro", ["x.com", "docs"]),
        // A link finds what takes it, and not only the first.
        ("https://www.github.com/crabrowser/docs?tab=1", ["github.com", "docs"]),
        ("x.com/home", ["x.com"]),
        ("https://500px.com/photo", []),
        // Words are no link.
        ("my docs", []),
        ("nothing", []),
    ])
    func search(query: String, found: [String]) {
        let work = UUID()
        let routes = [
            LinkRoute(text: "github.com"),
            LinkRoute(match: .host, text: "x.com", destination: .space(work)),
            LinkRoute(text: "Bücher.example", destination: .littleWindowInUse),
            LinkRoute(text: "docs", destination: .space(work)),
        ]
        let shown = LinkRouteList.search(query, in: routes) { $0 == .space(work) ? "Büro" : $0.isLittleWindow ? "Little Window" : "Most Recent" }
        #expect(shown.map(\.text) == found)
    }

    @Test(arguments: [
        ("github.com", "https://github.com"),
        (" github.com/a?b#c\n", "https://github.com/a?b#c"),
        ("localhost:3000/x", "https://localhost:3000/x"),
        ("localhost", "https://localhost"),
        ("127.0.0.1:8080", "https://127.0.0.1:8080"),
        ("https://intranet/x", "https://intranet/x"),
        ("http://x.com", "http://x.com"),
        ("HTTPS://X.com", "HTTPS://X.com"),
        ("bücher.example", "https://bücher.example"),
        ("example.com/?next=https://x.com", "https://example.com/?next=https://x.com"),
        ("", nil),
        ("github", nil),
        ("work", nil),
        ("and/or", nil),
        ("my work", nil),
        ("github.com issues", nil),
        ("https://x.com/a b", nil),
        ("github.", nil),
        (".com", nil),
        ("3.14", nil),
        ("https://", nil),
        ("someone@x.com", nil),
        ("mailto:someone@x.com", nil),
        ("about:blank", nil),
        ("file:///tmp/a.html", nil),
        ("ftp://x.com", nil),
        ("chrome://settings", nil),
        ("/etc/hosts", nil),
        ("~", nil),
    ] as [(String, String?)])
    func link(query: String, link: String?) {
        #expect(LinkRouteList.link(from: query) == link)
    }

    @Test func firstMatchWins() {
        let first = LinkRoute(text: "x.com/a"), second = LinkRoute(text: "x.com"), third = LinkRoute(match: .host, text: "x.com")
        let routes = [LinkRoute(), first, second, third]
        #expect(LinkRouteList.winner(for: "https://x.com/a", in: routes) == first)
        #expect(LinkRouteList.winner(for: "https://x.com/b", in: routes) == second)
        #expect(LinkRouteList.winner(for: "https://y.com/", in: routes) == nil)
        #expect(LinkRouteList.winner(for: "https://x.com/", in: []) == nil)
    }

    // MARK: Order

    @Test(arguments: [
        (0, 2, "bcad"), (0, 3, "bcda"), (3, 0, "dabc"), (2, 1, "acbd"), (1, 1, "abcd"),
        (1, 99, "acdb"), (2, -5, "cabd"),
    ])
    func moves(from: Int, to: Int, order: String) {
        let routes = "abcd".map { LinkRoute(text: String($0)) }
        #expect(LinkRouteList.moved(routes, id: routes[from].id, to: to).map(\.text).joined() == order)
    }

    @Test func movingAnUnknownRouteChangesNothing() {
        let routes = [LinkRoute(text: "a"), LinkRoute(text: "b")]
        #expect(LinkRouteList.moved(routes, id: UUID(), to: 0) == routes)
        #expect(LinkRouteList.moved([], id: UUID(), to: 0).isEmpty)
    }

    /// Rows of 40, 100, 40 and 60 points: their centres are at 20, 90, 160 and 210.
    @Test(arguments: [
        (0, 0, 0),
        (0, 70, 0), (0, 71, 1), (0, 140, 1), (0, 141, 2), (0, 191, 3), (0, 5000, 3),
        (0, -500, 0),
        (1, 70, 1), (1, 71, 2), (1, -70, 1), (1, -71, 0),
        (2, -70, 2), (2, -71, 1), (2, -141, 0), (2, 51, 3),
        (3, -50, 3), (3, -51, 2), (3, -5000, 0), (3, 500, 3),
    ] as [(Int, CGFloat, Int)])
    func drops(from: Int, translation: CGFloat, at index: Int) {
        #expect(LinkRouteList.dropIndex(from: from, translation: translation, heights: [40, 100, 40, 60]) == index)
    }

    @Test func dropsWithoutThatRow() {
        #expect(LinkRouteList.dropIndex(from: 0, translation: 50, heights: []) == 0)
        #expect(LinkRouteList.dropIndex(from: 3, translation: -50, heights: [40]) == 3)
        #expect(LinkRouteList.dropIndex(from: 0, translation: 50, heights: [40]) == 0)
    }

    // MARK: Editing

    @Test func nothingIsSavedBeforeCommit() {
        let routes = [LinkRoute(text: "a"), LinkRoute(text: "b")]
        var editor = LinkRouteEditor()
        #expect(editor.draft == nil && !editor.isNew)
        #expect(editor.shown(routes) == routes)
        #expect(editor.commit(to: routes) == routes)

        editor.edit(routes[0])
        editor.draft?.text = " x.com "
        editor.draft?.match = .host
        #expect(editor.shown(routes).map(\.text) == [" x.com ", "b"], "the row shows what is typed")
        #expect(!editor.isNew)
        let saved = editor.commit(to: routes)
        #expect(saved == [LinkRoute(id: routes[0].id, match: .host, text: "x.com"), routes[1]])
        #expect(editor == LinkRouteEditor(), "closed")
    }

    @Test func cancelDropsTheDraft() {
        let routes = [LinkRoute(text: "a")]
        var editor = LinkRouteEditor()
        editor.edit(routes[0])
        editor.draft?.text = "b"
        editor.cancel()
        #expect(editor == LinkRouteEditor())
        #expect(editor.commit(to: routes) == routes)
        editor.add()
        editor.cancel()
        #expect(editor == LinkRouteEditor())
    }

    @Test func aNewRouteGoesToTheEnd() throws {
        let routes = [LinkRoute(text: "a")]
        var editor = LinkRouteEditor()
        editor.add()
        let draft = try #require(editor.draft)
        #expect(editor.isNew)
        #expect(draft == LinkRoute(id: draft.id), "a fresh route")
        #expect(editor.shown(routes) == routes + [draft], "its row is there while it is blank")
        editor.draft?.text = "x.com\n"
        #expect(editor.commit(to: routes) == routes + [LinkRoute(id: draft.id, text: "x.com")])
        #expect(!editor.isNew && editor.draft == nil)

        editor.add()
        editor.edit(routes[0])
        #expect(!editor.isNew)
    }

    @Test func aBlankNewRouteIsDropped() {
        let routes = [LinkRoute(text: "a")]
        var editor = LinkRouteEditor()
        editor.add()
        editor.draft?.text = "  "
        editor.draft?.destination = .littleWindowInUse
        #expect(editor.commit(to: routes) == routes)
        #expect(editor == LinkRouteEditor())
    }

    @Test func aBlankedRouteKeepsItsText() {
        let route = LinkRoute(text: "a")
        var editor = LinkRouteEditor()
        editor.edit(route)
        editor.draft?.text = " "
        editor.draft?.destination = .littleWindowInUse
        #expect(editor.commit(to: [route]) == [LinkRoute(id: route.id, text: "a", destination: .littleWindowInUse)])
    }

    /// Sync or an import can take the route away, or change the others, while its row is open.
    @Test func theListChangedMeanwhile() {
        let edited = LinkRoute(text: "a"), other = LinkRoute(text: "b")
        var editor = LinkRouteEditor()
        editor.edit(edited)
        editor.draft?.text = "x.com"
        #expect(editor.shown([other]).map(\.text) == ["b", "x.com"])
        #expect(editor.commit(to: [other]) == [other, LinkRoute(id: edited.id, text: "x.com")])

        editor.edit(edited)
        editor.draft?.text = ""
        #expect(editor.commit(to: [other]) == [other])
    }

    /// Another Mac's change to a route whose row is open here stays, except for what was edited here too.
    @Test func anOpenRowDoesNotUndoASync() {
        let route = LinkRoute(text: "a"), other = LinkRoute(text: "b")
        let synced = LinkRoute(id: route.id, match: .host, text: "a.test", destination: .littleWindowInUse)
        var editor = LinkRouteEditor()
        editor.edit(route)
        #expect(editor.commit(to: [synced, other]) == [synced, other], "only looked at")
        editor.edit(route)
        #expect(editor.commit(to: [other]) == [other], "removed on the other Mac, only looked at here")

        editor.edit(route)
        editor.draft?.text = "x.com"
        #expect(editor.commit(to: [synced]) == [LinkRoute(id: route.id, match: .host, text: "x.com", destination: .littleWindowInUse)])
    }
}
