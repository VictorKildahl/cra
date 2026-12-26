import Foundation
import Testing
@testable import CraCore

@Suite("DesktopNetworkRules")
struct DesktopNetworkRulesTests {
    @Test func optionlessAndOptionedHostRulesAndFallbacks() {
        let cases: [(String, DesktopNetworkRules.Condition?, Int, Bool)] = [
            ("||ads.example^", .init(requestDomains: ["ads.example"], excludedResourceTypes: ["main_frame"]), 1, false),
            ("||ADS.Example.^", .init(requestDomains: ["ads.example"], excludedResourceTypes: ["main_frame"]), 1, false),
            ("||a_b.example..^", .init(requestDomains: ["a_b.example"], excludedResourceTypes: ["main_frame"]), 1, false),
            ("||123a.example^", .init(requestDomains: ["123a.example"], excludedResourceTypes: ["main_frame"]), 1, false),
            ("||1.2.3.4^", .init(urlFilter: "||1.2.3.4^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||1.2.3.4.^", .init(urlFilter: "||1.2.3.4.^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||localhost^", .init(urlFilter: "||localhost^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||localhost.localdomain^", .init(urlFilter: "||localhost.localdomain^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||LOCALHOST.LocalDomain^", .init(urlFilter: "||LOCALHOST.LocalDomain^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||-bad.example^", .init(urlFilter: "||-bad.example^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||.bad.example^", .init(urlFilter: "||.bad.example^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||a..b.example^", .init(urlFilter: "||a..b.example^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||^", .init(urlFilter: "||^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("||a.example/path^", .init(urlFilter: "||a.example/path^", excludedResourceTypes: ["main_frame"]), 1, false),
            ("/", .init(urlFilter: "/", excludedResourceTypes: ["main_frame"]), 1, false),
            ("*$script", .init(resourceTypes: ["script"]), 1, false),
            ("@@*$document", .init(resourceTypes: ["main_frame", "sub_frame"]), 2, true),
            ("@@||ok.example^$doc,important,match-case,third-party",
             .init(requestDomains: ["ok.example"], resourceTypes: ["main_frame", "sub_frame"], domainType: "thirdParty", isUrlFilterCaseSensitive: true),
             4, true),
            ("||x.example^$important", .init(requestDomains: ["x.example"], excludedResourceTypes: ["main_frame"]), 3, false),
            ("@@||x.example^", .init(requestDomains: ["x.example"], excludedResourceTypes: ["main_frame"]), 2, true),
            // Rejections
            ("", nil, 0, false),
            ("@@", nil, 0, false),
            ("*", nil, 0, false),
            ("@@*", nil, 0, false),
            ("||*ads.example^", nil, 0, false),
            ("@@||*ads.example^", nil, 0, false),
            ("/banner/", nil, 0, false),
            ("||ads.example/a#b", nil, 0, false),
            ("||ads.example/a b", nil, 0, false),
            ("||ads.example/a\tb", nil, 0, false),
            ("||ads.example/a\nb", nil, 0, false),
            ("||b\u{00FC}cher.example^", nil, 0, false),
            ("||ads.example^$document", nil, 0, false),
            ("||ads.example^$doc", nil, 0, false),
            ("@@||ads.example^$document,script", nil, 0, false),
            ("@@||ads.example^$document,~script", nil, 0, false),
            ("||ads.example^$", nil, 0, false),
            ("||ads.example^$script,", nil, 0, false),
            ("||ads.example^$unknown", nil, 0, false),
            ("||ads.example^$script,~script", nil, 0, false),
            (String(repeating: "a", count: 2001), nil, 0, false),
        ]

        for (line, expectedCondition, expectedPriority, expectedAllow) in cases {
            let parsed = DesktopNetworkRules.parse(line)
            if let expectedCondition {
                #expect(parsed?.condition == expectedCondition, "condition mismatch for \(line)")
                #expect(parsed?.priority == expectedPriority, "priority mismatch for \(line)")
                #expect(parsed?.allow == expectedAllow, "allow mismatch for \(line)")
            } else {
                #expect(parsed == nil, "expected nil for \(line)")
            }
        }

        // Exact 2000-byte boundary is still accepted; domain length boundary is 253 bytes.
        let atLimit = String(repeating: "a", count: 2000)
        #expect(DesktopNetworkRules.parse(atLimit)?.condition.urlFilter == atLimit)
        let maxDomain = String(repeating: "a", count: 249) + ".com"
        #expect(DesktopNetworkRules.parse("||\(maxDomain)^")?.condition.requestDomains == [maxDomain])
        let overDomain = String(repeating: "a", count: 250) + ".com"
        #expect(DesktopNetworkRules.parse("||\(overDomain)^")?.condition.urlFilter == "||\(overDomain)^")
    }

    @Test func resourceTypesPartyOptionsInitiatorDomainsAndUnicodeFallback() {
        let typeAliases: [(String, String)] = [
            ("font", "font"), ("image", "image"), ("media", "media"), ("object", "object"),
            ("other", "other"), ("ping", "ping"), ("beacon", "ping"), ("script", "script"),
            ("stylesheet", "stylesheet"), ("css", "stylesheet"), ("subdocument", "sub_frame"),
            ("frame", "sub_frame"), ("websocket", "websocket"), ("xmlhttprequest", "xmlhttprequest"),
            ("xhr", "xmlhttprequest"),
        ]
        for (option, canonical) in typeAliases {
            let inc = DesktopNetworkRules.parse("/ad.js$\(option.uppercased())")
            #expect(inc?.condition.resourceTypes == [canonical], "include \(option)")
            #expect(inc?.condition.excludedResourceTypes == nil)

            let exc = DesktopNetworkRules.parse("/ad.js$~\(option)")
            #expect(exc?.condition.resourceTypes == nil)
            #expect(exc?.condition.excludedResourceTypes == [canonical, "main_frame"].sorted(), "exclude \(option)")
        }

        let multi = DesktopNetworkRules.parse("/ad.js$xhr,font,script,~xhr,image")
        #expect(multi?.condition.resourceTypes == ["font", "image", "script"])

        let multiExcluded = DesktopNetworkRules.parse("/ad.js$~websocket,~font,~image")
        #expect(multiExcluded?.condition.excludedResourceTypes == ["font", "image", "main_frame", "websocket"])

        // Party options and last-wins semantics.
        for opt in ["third-party", "3p", "~first-party", "~1p", "first-party,3p"] {
            #expect(DesktopNetworkRules.parse("/ad.js$\(opt)")?.condition.domainType == "thirdParty", "\(opt)")
        }
        for opt in ["first-party", "1p", "~third-party", "~3p", "third-party,1p"] {
            #expect(DesktopNetworkRules.parse("/ad.js$\(opt)")?.condition.domainType == "firstParty", "\(opt)")
        }

        // Initiator domain lists (`domain=` and `from=`), sorting, duplicates, and rejections.
        let dom = DesktopNetworkRules.parse("/ad.js$DOMAIN=c.example|~b.example|a.example|a.example|~d.example")
        #expect(dom?.condition.initiatorDomains == ["a.example", "a.example", "c.example"])
        #expect(dom?.condition.excludedInitiatorDomains == ["b.example", "d.example"])

        let from = DesktopNetworkRules.parse("/ad.js$from=News.Example")
        #expect(from?.condition.initiatorDomains == ["news.example"])
        #expect(from?.condition.excludedInitiatorDomains == nil)

        for bad in [
            "/ad.js$domain=",
            "/ad.js$domain=a.example.",
            "/ad.js$domain=~a.example.",
            "/ad.js$domain=a.example|",
            "/ad.js$domain=|a.example",
            "/ad.js$domain=~",
            "/ad.js$domain=a.example,domain=b.example",
            "/ad.js$domain=a.example,from=b.example",
            "/ad.js$unknown\u{00E9}",
        ] {
            #expect(DesktopNetworkRules.parse(bad) == nil, "expected nil for \(bad)")
        }

        // Unicode lowercasing fallback (Kelvin sign U+212A lowercases to ASCII "k").
        let kelvin = DesktopNetworkRules.parse("/ad.js$websoc\u{212A}et")
        #expect(kelvin?.condition.resourceTypes == ["websocket"])

        // Non-contiguous bridged NSString input (>15 UTF-16 code units).
        let utf16Plain = Array("||bridged-noncontiguous.example^".utf16)
        let bridged = (NSString(characters: utf16Plain, length: utf16Plain.count) as String)
        #expect(DesktopNetworkRules.parse(bridged)?.condition.requestDomains == ["bridged-noncontiguous.example"])
        let utf16Bad = Array("||bridged-noncontiguous.example^$badfilter".utf16)
        let bridgedBad = (NSString(characters: utf16Bad, length: utf16Bad.count) as String)
        #expect(DesktopNetworkRules.disabledRule(bridgedBad) == "||bridged-noncontiguous.example^")
    }

    @Test func compileGroupingBadfilterChunkingAndOrder() {
        #expect(DesktopNetworkRules.disabledRule("a$b") == nil)
        #expect(DesktopNetworkRules.disabledRule("||a.example^") == nil)
        #expect(DesktopNetworkRules.disabledRule("||a.example^$script") == nil)
        #expect(DesktopNetworkRules.disabledRule("||a.example^$notbadfilter") == nil)
        #expect(DesktopNetworkRules.disabledRule("||a.example^$BADFILTER") == nil)
        #expect(DesktopNetworkRules.disabledRule("||a.example^$badfilter") == "||a.example^")
        #expect(DesktopNetworkRules.disabledRule("||a.example^$script,badfilter,third-party") == "||a.example^$script,third-party")
        #expect(DesktopNetworkRules.disabledRule("||a.example^$,badfilter,badfilter,") == "||a.example^")

        // Badfilter disables matching plain host, optioned host, and URL filter rules,
        // while leaving the `domains` argument intact and preserving group emission order.
        let lines = [
            "/banner.js",
            "/banner.js", // duplicate URL rule deduped
            "/removed.js",
            "/removed.js$badfilter",
            "||plain-removed.example^",
            "||plain-removed.example^$badfilter",
            "||plain-b.example^",
            "||plain-a.example^",
            "||tp-line.example^$third-party",
            "||tp-removed.example^$third-party",
            "||tp-removed.example^$3p,badfilter",
            "||from-domains.example^$third-party,badfilter",
            "||script-b.example^$script",
            "||script-a.example^$script",
            "||script-removed.example^$script",
            "||script-removed.example^$script,badfilter",
            "@@||allowed.example^$document",
        ]
        let rules = DesktopNetworkRules.compile(domains: ["from-domains.example", "a-base.example", "a-base.example"], lines: lines)

        // Expected order:
        // 1. non-host URL rule `/banner.js`
        // 2. third-party group (from `domains` + `tp-line.example`)
        // 3. plain host group (`plain-a.example`, `plain-b.example`)
        // 4. script host group (`script-a.example`, `script-b.example`)
        // 5. allowAllRequests document exception (`allowed.example`)
        #expect(rules.map(\.id) == [1, 2, 3, 4, 5])
        #expect(rules[0].condition.urlFilter == "/banner.js")
        #expect(rules[0].action.type == "block")
        #expect(rules[1].condition.requestDomains == ["a-base.example", "from-domains.example", "tp-line.example"])
        #expect(rules[1].condition.domainType == "thirdParty")
        #expect(rules[2].condition.requestDomains == ["plain-a.example", "plain-b.example"])
        #expect(rules[2].condition.domainType == nil)
        #expect(rules[3].condition.requestDomains == ["script-a.example", "script-b.example"])
        #expect(rules[3].condition.resourceTypes == ["script"])
        #expect(rules[4].condition.requestDomains == ["allowed.example"])
        #expect(rules[4].action.type == "allowAllRequests")
        #expect(rules[4].priority == 2)

        // Chunking at 1,000 hosts per rule.
        let manyPlain = (0..<1_005).map { String(format: "||h%04d.example^", $0) }
        let chunked = DesktopNetworkRules.compile(domains: [], lines: manyPlain)
        #expect(chunked.count == 2)
        #expect(chunked[0].condition.requestDomains?.count == 1_000)
        #expect(chunked[1].condition.requestDomains?.count == 5)
        #expect(chunked[0].condition.requestDomains?.first == "h0000.example")
        #expect(chunked[1].condition.requestDomains?.last == "h1004.example")
    }

    @Test func compileMatchesReferenceOracleAcrossMixedInputs() {
        // Verify compile output matches the original semantics on empty inputs,
        // all-disabled plain hosts, and third-party lines without base domains.
        #expect(DesktopNetworkRules.compile(domains: [], lines: []).isEmpty)
        #expect(DesktopNetworkRules.compile(domains: [], lines: ["||only.example^", "||only.example^$badfilter"]).isEmpty)

        let noBase = DesktopNetworkRules.compile(domains: [], lines: ["||b.example^$3p", "||a.example^$third-party"])
        #expect(noBase.count == 1)
        #expect(noBase[0].condition.requestDomains == ["a.example", "b.example"])
        #expect(noBase[0].condition.domainType == "thirdParty")
    }
}
