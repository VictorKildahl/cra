import Foundation
import Testing
@testable import CraCore

/// Settings ▸ Links ▸ Websites That Open Links: the sites a profile let open a kind of link (Gmail for email links,
/// GitHub #1103), read from the engine's rows.
struct LinkHandlerSitesTests {
    typealias S = LinkHandlerSites

    @Test(.bug("https://github.com/crabrowser/cra/issues/1103"))
    func rowsFromTheEngineReadAsSites() {
        let gmail = S.Site(row: ["scheme": "MAILTO", "url": "https://mail.google.com/mail/?extsrc=mailto&url=%s",
                                 "host": "mail.google.com", "isDefault": true, "blocked": false])
        #expect(gmail == S.Site(scheme: "mailto", url: "https://mail.google.com/mail/?extsrc=mailto&url=%s",
                                host: "mail.google.com", isDefault: true, blocked: false))
        #expect(gmail?.detail == "Opens email links")
        // No host from an older engine: the address's.
        #expect(S.Site(row: ["scheme": "webcal", "url": "https://calendar.example.com/add?u=%s"])?.host == "calendar.example.com")
        #expect(S.Site(row: ["url": "https://x.example/%s"]) == nil, "no scheme")
        #expect(S.Site(row: ["scheme": "mailto", "url": ""]) == nil, "no address")
        #expect(S.Site(scheme: "mailto", url: "u", host: "h", isDefault: false, blocked: false).detail == "Can open email links")
        #expect(S.Site(scheme: "mailto", url: "u", host: "h", isDefault: false, blocked: true).detail
                == "Asked to open email links, turned down")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1103"))
    func eachKindOfLinkHasItsWords() {
        #expect(S.kind(of: "mailto") == "email links")
        #expect(S.kind(of: "webcal") == "calendar links")
        #expect(S.kind(of: "tel") == "phone links")
        #expect(S.kind(of: "sms") == "text message links")
        #expect(S.kind(of: "geo") == "map links")
        #expect(S.kind(of: "matrix") == "chat links")
        #expect(S.kind(of: "nntp") == "newsgroup links")
        #expect(S.kind(of: "bitcoin") == "bitcoin links")
        #expect(S.kind(of: "magnet") == "magnet links")
        #expect(S.kind(of: "web+coffee") == "coffee links")
        #expect(S.kind(of: "web+") == "web+: links")
        #expect(S.kind(of: "openpgp4fpr") == "openpgp4fpr: links")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1103"))
    func allowedSitesComeFirstEmailFirstTheDefaultFirst() {
        func site(_ scheme: String, _ host: String, isDefault: Bool = false, blocked: Bool = false) -> S.Site {
            S.Site(scheme: scheme, url: "https://\(host)/?%s", host: host, isDefault: isDefault, blocked: blocked)
        }
        let list = S.ordered([
            site("mailto", "spam.example", blocked: true),
            site("webcal", "calendar.example", isDefault: true),
            site("mailto", "outlook.example"),
            site("mailto", "mail.google.com", isDefault: true),
            site("irc", "chat.example", isDefault: true),
        ])
        #expect(list.map(\.host) == ["mail.google.com", "outlook.example", "chat.example", "calendar.example", "spam.example"])
    }
}
