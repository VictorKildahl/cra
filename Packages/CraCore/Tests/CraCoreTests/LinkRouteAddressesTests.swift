import CraCore
import Foundation
import Testing

struct LinkRouteAddressesTests {
    private static func routes() throws -> [LinkRoute] {
        try ModelFixtureTests.decoder.decode([LinkRoute].self, from: ModelFixtureTests.data("input", "link-route-addresses.json"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"), arguments: [
        (0, "https://github.com/my-oss-org/parser/pull/123", true),
        (0, "https://github.com/my-hobby-org/tool/issues/456", true),
        (0, "https://example.test/a,b", true),
        (0, "https://example.test/a", false),
        (0, "https://github.com/example-company/backend", false),
        (1, "https://www.FIRST.test/a/?x=1#fragment", true),
        (1, "http://second.test/doc?x=1#fragment", true),
        (1, "https://second.test/doc/more", false),
        (2, "https://first.test/a", true),
        (2, "http://second.test:9000/another/path?q=1", true),
        (2, "https://notsecond.test/path", false),
        (2, "https://sub.second.test/path", false),
        (2, "https://elsewhere.test/?to=second.test", false),
    ])
    func matchesAnyAddress(rule: Int, url: String, expected: Bool) throws {
        let routes = try Self.routes()
        #expect(routes[rule].matches(url) == expected)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"))
    func firstMatchingRuleStillWinsForSecondaryAddresses() throws {
        let grouped = try Self.routes()[0]
        let work = UUID(), personal = grouped.destination
        let exception = LinkRoute(text: "github.com/my-hobby-org/client-project", destination: .space(work))
        var settings = AppSettings()
        settings.linkRoutes = [exception, grouped]
        #expect(settings.destination(forExternalURL: "https://github.com/my-hobby-org/client-project/pull/1") == .space(work))
        #expect(settings.destination(forExternalURL: "https://github.com/my-hobby-org/tool/pull/1") == personal)
        settings.linkRoutes.reverse()
        #expect(settings.destination(forExternalURL: "https://github.com/my-hobby-org/client-project/pull/1") == personal)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"))
    func savesSecondaryAddressesWithoutChangingTheLegacyField() throws {
        let routes = try Self.routes()
        let encoded = try ModelFixtureTests.encoder.encode(routes)
        let objects = try #require(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
        #expect(objects[0]["text"] as? String == "github.com/my-oss-org/")
        #expect(objects[0]["additionalTexts"] as? [String] == ["github.com/my-hobby-org/", "example.test/a,b", "", "  "])
        #expect(objects[2]["match"] as? String == "contains")
        #expect(objects[2]["host"] as? Bool == true)

        let (_, recorded) = try ModelFixtureTests.load("link-route-addresses.json", as: [LinkRoute].self)
        #expect(try ModelFixtureTests.decoder.decode([LinkRoute].self, from: encoded) == recorded)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"))
    func anOlderReaderKeepsAllRulesAndTheirFirstAddress() throws {
        struct OlderRoute: Codable {
            let id: UUID
            let match: String
            let text: String
            let destination: LinkDestination
            let host: Bool?
        }
        let routes = try Self.routes()
        let encoded = try ModelFixtureTests.encoder.encode(routes)
        let older = try ModelFixtureTests.decoder.decode([OlderRoute].self, from: encoded)
        #expect(older.count == routes.count)
        #expect(older.map(\.text) == routes.map(\.text))
        #expect(older.map(\.destination) == routes.map(\.destination))
        let roundTrip = try ModelFixtureTests.decoder.decode([LinkRoute].self, from: ModelFixtureTests.encoder.encode(older))
        #expect(roundTrip[0].matches("https://github.com/my-oss-org/parser"))
        #expect(!roundTrip[0].matches("https://github.com/my-hobby-org/tool"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"), arguments: LinkMatchStyle.allCases)
    func emptyAddressesMatchNothing(style: LinkMatchStyle) {
        var route = LinkRoute(match: style, text: "", additionalTexts: ["  ", "\n"])
        #expect(!route.matches("https://work.test"))
        route.additionalTexts.append("work.test")
        #expect(route.matches("https://www.work.test/"))
        #expect(!route.matches("https://elsewhere.test/"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"))
    func editingPromotesTheFirstRemainingAddressWithoutChangingTheRule() {
        var route = LinkRoute(match: .host, text: "first.test", destination: .littleWindowInUse,
                              additionalTexts: ["second.test", "third.test"])
        let id = route.id
        route.texts.remove(at: 0)
        #expect(route.text == "second.test" && route.additionalTexts == ["third.test"])
        route.texts.remove(at: 1)
        #expect(route.text == "second.test" && route.additionalTexts.isEmpty)
        route.texts = []
        #expect(route.texts == [""] && route.additionalTexts.isEmpty)
        #expect(route.id == id && route.match == .host && route.destination == .littleWindowInUse)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"))
    func singleAddressFilesStayUnchangedAndLargeGroupsStillMatch() throws {
        let single = LinkRoute.googleMeet
        let object = try #require(JSONSerialization.jsonObject(with: ModelFixtureTests.encoder.encode(single)) as? [String: Any])
        #expect(object["additionalTexts"] == nil)
        #expect(try ModelFixtureTests.decoder.decode(LinkRoute.self, from: ModelFixtureTests.encoder.encode(single)).texts == [single.text])
        let large = LinkRoute(text: "first.test", additionalTexts: (0..<128).map { "example.test/project/\($0)/" })
        #expect(large.matches("https://example.test/project/127/issues"))
        #expect(!large.matches("https://example.test/project/128/issues"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2648"))
    func existingRoutingCallersUseEveryAddress() {
        let work = UUID(), home = UUID(), url = "https://second.test/path"
        var settings = AppSettings()
        settings.linkRoutes = [LinkRoute(text: "first.test", destination: .space(work), additionalTexts: ["second.test"])]
        #expect(settings.destination(forExternalURL: url) == .space(work))
        #expect(settings.space(forTypedURL: url) == work)
        #expect(settings.destination(forRestoredURL: url) == .space(work))
        #expect(settings.space(forLinkURL: url, currentSpaceID: home, isStandalone: false, spaceAvailable: { $0 == work }) == work)
        settings.linkRoutes[0].destination = .littleWindow(space: work)
        #expect(settings.littleWindow(forTypedURL: url) == .littleWindow(space: work))
    }
}
