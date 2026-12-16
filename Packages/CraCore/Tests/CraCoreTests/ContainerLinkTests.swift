import CraCore
import Foundation
import Testing

/// `ext+container:` links (#1716): other apps open a page in a named tab container, in the Firefox extension's format.
struct ContainerLinkTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1716"))
    func theFirefoxExtensionsLinkReadsAsAContainerAndAPage() {
        let link = ContainerLink.parse("ext+container:name=work-admin&url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1%26c%3D2&color=blue&icon=fingerprint")
        #expect(link == ContainerLink(name: "work-admin", url: "https://example.com/a?b=1&c=2", color: .blue))
        // The README's own form, with the page unescaped and the colour in capitals, and + for a space as in a web form.
        #expect(ContainerLink.parse("EXT+CONTAINER:name=My+Container&color=Orange&url=http://mozilla.org&pinned=true")
                == ContainerLink(name: "My Container", url: "http://mozilla.org", color: .orange))
        // A colour Firefox doesn't have, or none, asks for nothing.
        #expect(ContainerLink.parse("ext+container:name=a&url=https://a.com&color=toolbar")?.color == nil)
        #expect(ContainerLink.parse("ext+container:url=https://a.com&name=a")?.color == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1716"))
    func onlyHttpAndHttpsPagesOpenAndANameIsNeeded() {
        for page in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi", "cra://debug?x=1", "ftp://a.com",
                     "https://", "example.com", ""] {
            let escaped = page.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? page
            #expect(ContainerLink.parse("ext+container:name=a&url=\(escaped)") == nil, "\(page)")
        }
        #expect(ContainerLink.parse("ext+container:url=https://a.com") == nil)
        #expect(ContainerLink.parse("ext+container:name=%20%20&url=https://a.com") == nil)
        #expect(ContainerLink.parse("ext+container:name=a%0Ab&url=https://a.com") == nil)
        #expect(ContainerLink.parse("ext+container:name=\(String(repeating: "x", count: 101))&url=https://a.com") == nil)
        #expect(ContainerLink.parse("ext+container:name=\(String(repeating: "x", count: 100))&url=https://a.com") != nil)
        // Not a container link at all.
        #expect(ContainerLink.parse("https://example.com/?name=a&url=https://a.com") == nil)
        #expect(!ContainerLink.isLink("https://example.com"))
        #expect(ContainerLink.isLink(" ext+container:name=a"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1716"))
    func theNamedContainerIsFoundElseMadeInTheColourAsked() {
        let work = TabContainer(name: "Work", color: .orange), bank = TabContainer(name: "Banking", color: .green)
        let exact = TabContainer(name: "work", color: .red)
        // Written the same way first, then in any case, so name=work finds the starters' Work.
        #expect(ContainerLink(name: "work", url: "https://a.com").existing(in: [work, exact]) == exact)
        #expect(ContainerLink(name: "work", url: "https://a.com").existing(in: [work, bank]) == work)
        #expect(ContainerLink(name: "work-admin", url: "https://a.com").existing(in: [work, bank]) == nil)
        // A container it makes: the colour asked for, else the first one no container has, as New Container picks.
        #expect(ContainerLink(name: "x", url: "https://a.com", color: .purple).colorForNew(among: [work, bank]) == .purple)
        #expect(ContainerLink(name: "x", url: "https://a.com").colorForNew(among: [TabContainer(name: "B", color: .blue), bank]) == .turquoise)
        #expect(ContainerLink(name: "x", url: "https://a.com").colorForNew(among: TabContainer.Color.allCases.map { TabContainer(name: $0.rawValue, color: $0) }) == .blue)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1716"))
    func aCommandLineCarriesTheLinkAsFirefoxsDoes() {
        #expect(ContainerLink.inArguments(["ext+container:name=a&url=https%3A%2F%2Fa.com"]) == "ext+container:name=a&url=https%3A%2F%2Fa.com")
        #expect(ContainerLink.inArguments(["--foo", "ext+container:name=a&url=https://a.com"]) == "ext+container:name=a&url=https://a.com")
        #expect(ContainerLink.inArguments(["--mcp", "/tmp/x"]) == nil)
        #expect(ContainerLink.inArguments([]) == nil)
    }
}
