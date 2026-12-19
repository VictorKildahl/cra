import Testing
@testable import CraCore

struct NowPlayingArtworkRouteTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2045"))
    func aWebKitPagesCoverIsFetchedDirectly() {
        let cover = "https://i.scdn.co/image/ab67616d00001e02"
        #expect(NowPlayingArtworkRoute.route(for: cover, pageHasDevTools: false) == .direct)
        #expect(NowPlayingArtworkRoute.route(for: "http://localhost:8080/icon-orange.png", pageHasDevTools: false) == .direct)
        #expect(NowPlayingArtworkRoute.route(for: cover, pageHasDevTools: true) == .pageNetwork)
        #expect(NowPlayingArtworkRoute.route(for: "HTTPS://example.com/a.png", pageHasDevTools: false) == .direct)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2045"))
    func onlyWebAddressesAreFetched() {
        #expect(NowPlayingArtworkRoute.route(for: "data:image/png;base64,AAAA", pageHasDevTools: false) == .decode)
        #expect(NowPlayingArtworkRoute.route(for: "data:image/png;base64,AAAA", pageHasDevTools: true) == .decode)
        for url in ["file:///etc/hosts", "blob:https://open.spotify.com/1", "javascript:alert(1)", "ftp://example.com/a.png", "", "icon.png"] {
            #expect(NowPlayingArtworkRoute.route(for: url, pageHasDevTools: false) == .none, "\(url)")
            #expect(NowPlayingArtworkRoute.route(for: url, pageHasDevTools: true) == .none, "\(url)")
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2045"))
    func aDirectDownloadKeepsOnlyA2xxPictureUnder4MB() {
        let max = NowPlayingArtworkRoute.maxBytes
        #expect(max == 4 << 20)
        #expect(NowPlayingArtworkRoute.accepts(status: 200, received: 51_200))
        #expect(NowPlayingArtworkRoute.accepts(status: 203, expected: 51_200, received: 51_200))
        #expect(NowPlayingArtworkRoute.accepts(status: 200, expected: Int64(max), received: max))
        #expect(!NowPlayingArtworkRoute.accepts(status: 200, received: max + 1))
        #expect(!NowPlayingArtworkRoute.accepts(status: 200, expected: Int64(max) + 1, received: 0))
        #expect(!NowPlayingArtworkRoute.accepts(status: 200, received: 0))
        for status in [0, 199, 301, 304, 403, 404, 500] {
            #expect(!NowPlayingArtworkRoute.accepts(status: status, received: 51_200), "\(status)")
        }
    }
}
