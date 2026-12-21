import Testing
@testable import CraCore

struct DeveloperBarAddressTests {
    @Test func hidesOnlyTheWebRootSlash() {
        #expect(DeveloperBarAddress.displayURL("https://www.tesla.com/") == "https://www.tesla.com")
        #expect(DeveloperBarAddress.displayURL("http://localhost:8080/") == "http://localhost:8080")
        for url in ["https://example.com", "https://example.com/docs/", "https://example.com//",
                    "https://example.com/%2F/", "https://example.com/?q=/", "https://example.com/#/",
                    "file:///tmp/", "cra://settings/"] {
            #expect(DeveloperBarAddress.displayURL(url) == url)
        }
    }

    /// Arc's developer bar (@giladgd, #942): a lock over https, its red crossed-out lock over http off this Mac, and the
    /// "i" only for this Mac's own addresses.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1731"))
    func glyphByURL() {
        #expect(DeveloperBarAddress.glyph(url: "https://github.com/VictorKildahl/cra") == .lock)
        #expect(DeveloperBarAddress.glyph(url: "http://ee.eeee.ee/") == .insecure)
        #expect(DeveloperBarAddress.glyph(url: "http://watch.example:8080/page.html") == .insecure)
        for local in ["http://localhost:3000/", "http://127.0.0.1:8080/page.html", "http://127.4.5.6/", "http://[::1]:5173/",
                      "http://app.localhost/", "http://LOCALHOST./"] {
            #expect(DeveloperBarAddress.glyph(url: local) == .info, "\(local)")
        }
        #expect(DeveloperBarAddress.glyph(url: "file:///Users/me/index.html") == .info)
        #expect(DeveloperBarAddress.glyph(url: "http://127.0.0.1.example.com/") == .insecure, "not an address, a name")
        #expect(DeveloperBarAddress.glyph(url: "http://128.0.0.1/") == .insecure)
        #expect(DeveloperBarAddress.Glyph.insecure.symbol == "lock.slash.fill")
        #expect(DeveloperBarAddress.Glyph.lock.symbol == "lock.fill")
        #expect(DeveloperBarAddress.Glyph.info.symbol == "info")
    }

    /// Arc's sizes from the same pixel-aligned captures: a 14 pt lock in a 28 pt hover box, the URL in Inconsolata Medium at 13 pt, no tooltip.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1731"))
    func arcsSizes() {
        #expect(DeveloperBarAddress.glyphPointSize == 14)
        #expect(DeveloperBarAddress.glyphHoverBox == 28)
        #expect(DeveloperBarAddress.urlFontSize == 13)
        #expect(!DeveloperBarAddress.showsURLTooltip)
        let red = DeveloperBarAddress.insecureRed
        #expect([red.r, red.g, red.b].map { Int(($0 * 255).rounded()) } == [211, 97, 77])
    }
}
