@testable import CraCore
import Foundation
import Testing

/// Internationalized domain names read in Unicode where they are safe to, as in Chrome and Arc (GitHub #1148).
struct IDNDisplayTests {
    /// The report: мысдобройодежды.рф showed as xn--90afbaegsvtbbvj3lm.xn--p1ai in the address bar and the field
    /// it is edited in.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1148"))
    func aCyrillicDomainReadsInCyrillic() {
        #expect(IDNDisplay.host("xn--90afbaegsvtbbvj3lm.xn--p1ai") == "мысдобройодежды.рф")
        #expect(IDNDisplay.host("xn--d1acpjx3f.xn--p1ai") == "яндекс.рф")
        #expect(IDNDisplay.host("xn--e1afmkfd.com") == "пример.com")
        #expect(IDNDisplay.url("https://xn--90afbaegsvtbbvj3lm.xn--p1ai/catalog?x=1#top")
                == "https://мысдобройодежды.рф/catalog?x=1#top")
    }

    /// Where Cra writes an address (the toolbar, the command bar's rows, the ⌘L field) it reads in Cyrillic too.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1148"))
    func shownAddressesReadInUnicode() {
        #expect(ChromePageAddress.display("https://xn--90afbaegsvtbbvj3lm.xn--p1ai/") == "https://мысдобройодежды.рф/")
        #expect(LittleAddress.host(of: "https://www.xn--90afbaegsvtbbvj3lm.xn--p1ai/a") == "мысдобройодежды.рф")
        // Chromium's own pages still read cra://.
        #expect(ChromePageAddress.display("chrome://settings") == "cra://settings")
    }

    /// The address edited as it reads (in Cyrillic) is still an address, goes to the same host, and on a pinned tab
    /// doesn't count as another site (a new tab).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1148"))
    func anAddressEditedInCyrillicGoesToTheSameHost() {
        let current = "https://xn--90afbaegsvtbbvj3lm.xn--p1ai/catalog"
        let shown = IDNDisplay.url(current)
        #expect(shown == "https://мысдобройодежды.рф/catalog")
        let commit = SidebarAddressEdit.commit(typed: shown, currentURL: current, pinned: true, searchURL: { "search:" + $0 })
        guard case .load(let url) = commit else { Issue.record("\(commit)"); return }
        #expect(URL(string: url)?.host == "xn--90afbaegsvtbbvj3lm.xn--p1ai")
        #expect(TypedURL.looksLikeURL("мысдобройодежды.рф"))
    }

    /// Other scripts and accented Latin read in Unicode as well.
    @Test func otherScriptsReadInUnicode() {
        #expect(IDNDisplay.host("xn--mnchen-3ya.de") == "münchen.de")
        #expect(IDNDisplay.host("xn--espaa-rta.com") == "españa.com")
        #expect(IDNDisplay.host("xn--r8jz45g.xn--zckzah") == "例え.テスト")
        #expect(IDNDisplay.host("xn--3e0b707e.kr") == "한국.kr")
        #expect(IDNDisplay.host("xn--hxajbheg2az3al.gr") == "παράδειγμα.gr")
    }

    /// What could pass for another address stays in Punycode, as Chrome's spoof checks keep it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1148"))
    func spoofsStayInPunycode() {
        // pаypal with a Cyrillic а: two scripts in one label.
        #expect(IDNDisplay.host("xn--pypal-4ve.com") == "xn--pypal-4ve.com")
        // аррӏе, all Cyrillic letters that look Latin, outside a Cyrillic domain.
        #expect(IDNDisplay.host("xn--80ak6aa92e.com") == "xn--80ak6aa92e.com")
        // Greek ορτ, the same.
        #expect(IDNDisplay.host("xn--0xaej.com") == "xn--0xaej.com")
        // páypal: accents on a name people know.
        #expect(IDNDisplay.host("xn--pypal-xqa.com") == "xn--pypal-xqa.com")
        // Dotless ı.
        #expect(IDNDisplay.host("xn--stanbul-qfb.com") == "xn--stanbul-qfb.com")
        // Symbols and emoji.
        #expect(IDNDisplay.host("xn--n3h.com") == "xn--n3h.com")
        #expect(IDNDisplay.host("xn--ls8h.la") == "xn--ls8h.la")
        // One label that fails keeps the whole host in Punycode.
        #expect(IDNDisplay.host("xn--e1afmkfd.xn--pypal-4ve.com") == "xn--e1afmkfd.xn--pypal-4ve.com")
        #expect(IDNDisplay.url("https://xn--pypal-4ve.com/login") == "https://xn--pypal-4ve.com/login")
    }

    /// Lookalike Cyrillic names are fine in Cyrillic domains and the TLDs Chrome allows them in.
    @Test func lookalikeCyrillicIsFineInCyrillicDomains() {
        #expect(IDNDisplay.host("xn--80ak6aa92e.ru") == "аррӏе.ru")
        #expect(IDNDisplay.host("xn--80ak6aa92e.xn--p1ai") == "аррӏе.рф")
    }

    /// Broken Punycode, ASCII hosts, IP addresses, ports and user info are left alone.
    @Test func everythingElseIsAsItWas() {
        #expect(IDNDisplay.host("example.com") == "example.com")
        #expect(IDNDisplay.host("xn--.com") == "xn--.com")
        #expect(IDNDisplay.host("xn--abc-.com") == "xn--abc-.com")
        #expect(IDNDisplay.host("xn--zzzzzzzzzzzzzzzzzzzzzzz.com") == "xn--zzzzzzzzzzzzzzzzzzzzzzz.com")
        #expect(IDNDisplay.url("http://[::1]:8080/") == "http://[::1]:8080/")
        #expect(IDNDisplay.url("http://user:pw@xn--e1afmkfd.com:8080/x") == "http://user:pw@пример.com:8080/x")
        #expect(IDNDisplay.url("about:blank") == "about:blank")
        #expect(IDNDisplay.url("https://example.com/xn--e1afmkfd") == "https://example.com/xn--e1afmkfd")
        #expect(IDNDisplay.url("https://XN--e1afmkfd.com/path") == "https://пример.com/path")
        #expect(IDNDisplay.host("Xn--e1afmkfd.com") == "пример.com")
        #expect(IDNDisplay.url("") == "")
        #expect(IDNDisplay.host("xn-") == "xn-")
    }

    /// Overflowing and out-of-range Punycode deltas return nil and keep the ASCII address instead of trapping.
    @Test func overflowingAndOutOfRangePunycodeStaysASCII() {
        let crashing = "xn--hz767205604493046e.com"
        let crashingURL = "https://\(crashing)/path"
        #expect(Punycode.decode("hz767205604493046e") == nil)
        #expect(IDNDisplay.host(crashing) == crashing)
        #expect(IDNDisplay.url(crashingURL) == crashingURL)
        #expect(ChromePageAddress.display(crashingURL) == crashingURL)

        // Exact Int64 overflow boundary for `n += i / (output.count + 1)` with initial n = 0x80 and output.count = 0.
        #expect(Punycode.decode("tv767205604493046e") == nil) // n + i == Int64.max (rejected by <= 0x10FFFF)
        #expect(Punycode.decode("uv767205604493046e") == nil) // n + i == Int64.max + 1 (smallest Int64 overflow)
        #expect(IDNDisplay.host("xn--uv767205604493046e.com") == "xn--uv767205604493046e.com")

        // Basic prefix (output.count > 0) with maximum non-overflowing i = Int64.max.
        #expect(Punycode.decode("a-hz767205604493046e") == nil)
        #expect(IDNDisplay.host("xn--a-hz767205604493046e.com") == "xn--a-hz767205604493046e.com")

        // Multi-iteration: first delta advances n to U+10FFFE, second pushes i to Int64.max or n to U+110000.
        #expect(Punycode.decode("cn32gg4824956427701256h") == nil)
        #expect(IDNDisplay.host("xn--cn32gg4824956427701256h.com") == "xn--cn32gg4824956427701256h.com")
        #expect(Punycode.decode("cn32gda") == nil)

        // Unicode maximum (0x10FFFF) and surrogate range (0xD800...0xDFFF) boundaries.
        #expect(Punycode.decode("dn32g") == "\u{10FFFF}")
        #expect(IDNDisplay.host("xn--dn32g.com") == "xn--dn32g.com")
        #expect(Punycode.decode("en32g") == nil) // 0x110000
        #expect(Punycode.decode("hb9b") == "\u{D7FF}")
        #expect(IDNDisplay.host("xn--hb9b.com") == "xn--hb9b.com")
        #expect(Punycode.decode("ib9b") == nil) // 0xD800
        #expect(Punycode.decode("zy0c") == nil) // 0xDFFF
        #expect(Punycode.decode("0y0c") == "\u{E000}")
        #expect(IDNDisplay.host("xn--0y0c.com") == "xn--0y0c.com")
    }
}
