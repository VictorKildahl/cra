@testable import CraCore
import Foundation
import Testing

struct DesktopFilterListsTests {
    @Test func catalogGroupsOrderAndCountOnlyKnownSubscriptions() throws {
        let groups = DesktopFilterList.groups(selected: Set(DesktopFilterList.strictAddresses + ["https://custom.example/list"]))
        #expect(groups.map(\.category) == [.ads, .tracking, .security, .mixed, .cookies, .social, .annoyances, .compatibility, .regional])
        #expect(groups.map(\.selectedCount) == [1, 1, 0, 0, 0, 0, 0, 0, 0])
        #expect(groups[0].entries.first?.name == "EasyList")
        #expect(groups[1].entries.first?.name == "EasyPrivacy")
        let entries = groups.flatMap(\.entries)
        #expect(entries.count == DesktopFilterList.catalog.count)
        // One row per subscription: two rows with one address would switch together.
        #expect(Set(entries.map(\.address)).count == entries.count)
        #expect(entries.allSatisfy { !$0.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        let regional = try #require(groups.last).entries
        for (lhs, rhs) in zip(regional, regional.dropFirst()) {
            let order = lhs.name.localizedStandardCompare(rhs.name)
            #expect(order == .orderedAscending || (order == .orderedSame && lhs.detail.localizedStandardCompare(rhs.detail) != .orderedDescending))
        }
    }

    @Test func catalogUsesUniqueHTTPSAddresses() {
        let addresses = DesktopFilterList.catalog.map(\.address)
        #expect(addresses.count == Set(addresses).count)
        #expect(addresses.allSatisfy { CustomBlocklist.listURL(from: $0)?.scheme == "https" })
    }

    @Test func strictIsEasyListAndEasyPrivacyOnTopOfStandard() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.blocksAdsAndTrackers && settings.adBlockingLevel == .standard)
        #expect(settings.adAwayEnabled && settings.anudeepEnabled && settings.customBlocklists.isEmpty)
        for address in DesktopFilterList.strictAddresses {
            #expect(DesktopFilterList.catalog.contains { $0.address == address })
        }
        settings.adBlockingLevel = .strict
        // Strict also turns on the lists with YouTube's, X's and Instagram's page rules (#845).
        #expect(settings.customBlocklists == DesktopFilterList.strictAddresses + DesktopFilterList.strictPageAddresses)
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(settings.adBlockingLevel == .strict)
        settings.adBlockingLevel = .standard
        #expect(settings.customBlocklists.isEmpty)
        #expect(settings.adAwayEnabled && settings.anudeepEnabled)
    }

    @Test func oneOfStrictsListsAloneIsStillStandard() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        settings.setFilterList(DesktopFilterList.strictAddresses[0], enabled: true)
        #expect(settings.adBlockingLevel == .standard)
        settings.adBlockingLevel = .strict
        #expect(Set(settings.customBlocklists) == Set(DesktopFilterList.strictAddresses + DesktopFilterList.strictPageAddresses))
    }

    @Test func theMainSwitchTurnsEveryListOffAndComesBackStandard() throws {
        let added = "https://lists.example/rules.txt"
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        settings.adBlockingLevel = .strict
        settings.setFilterList(added, enabled: true)
        settings.blocksAdsAndTrackers = false
        #expect(!settings.adAwayEnabled && !settings.anudeepEnabled)
        #expect(settings.customBlocklists == [added])
        #expect(!settings.blocksAdsAndTrackers)
        settings.blocksAdsAndTrackers = true
        #expect(settings.adAwayEnabled && settings.anudeepEnabled)
        #expect(settings.adBlockingLevel == .standard && settings.customBlocklists == [added])
    }

    @Test func strictListsAloneKeepTheMainSwitchOn() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        settings.adBlockingLevel = .strict
        settings.adAwayEnabled = false
        settings.anudeepEnabled = false
        #expect(settings.blocksAdsAndTrackers)
    }

    @Test func togglesRememberCustomURLsAndNeverRemovePresets() throws {
        let preset = try #require(DesktopFilterList.catalog.first?.address)
        let custom = "https://lists.example/rules.txt"
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        for address in [preset, custom] {
            settings.setFilterList(address, enabled: true)
            settings.setFilterList(address, enabled: false)
        }
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(settings.customBlocklists.isEmpty)
        #expect(settings.customFilterAddresses == [custom])
        for address in [preset, custom, custom] { settings.setFilterList(address, enabled: true) }
        #expect(settings.customBlocklists == [preset, custom])
        #expect(settings.disabledCustomBlocklists.isEmpty)
        settings.forgetFilterList(custom)
        #expect(settings.customFilterAddresses.isEmpty)
        settings.setFilterList(custom, enabled: true)
        #expect(settings.customFilterAddresses == [custom])
    }

    @Test func warningRecoveryFollowsItsSubscription() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        let address = DesktopFilterList.warningListAddress
        #expect(!settings.removesAdblockWarnings)
        settings.setFilterList(address, enabled: true)
        #expect(settings.removesAdblockWarnings)
        settings.disabledCustomBlocklists.append(address)
        #expect(!settings.removesAdblockWarnings)
        settings.setFilterList(address, enabled: false)
        #expect(!settings.removesAdblockWarnings)
    }

    @Test func subscriptionSwitchesAreIndependent() throws {
        func address(_ name: String) throws -> String {
            try #require(DesktopFilterList.catalog.first { $0.name == name }?.address)
        }
        let popup = try address("AdGuard Popups"), widget = try address("AdGuard Widgets")
        let pro = try address("HaGeZi Multi PRO"), mini = try address("HaGeZi Multi PRO Mini")
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.customBlocklists.isEmpty)
        for item in [popup, widget, pro, mini] { settings.setFilterList(item, enabled: true) }
        #expect(settings.customBlocklists == [popup, widget, pro, mini])
        settings.setFilterList(popup, enabled: false)
        settings.setFilterList(pro, enabled: true)
        #expect(settings.customBlocklists == [widget, pro, mini])
        for saved in [[pro, widget, mini], [mini, popup, pro]] {
            let data = try JSONEncoder().encode(["customBlocklists": saved])
            let restored = try JSONDecoder().decode(AppSettings.self, from: data)
            #expect(restored.customBlocklists == saved)
        }
        #expect(settings.customFilterAddresses.isEmpty)
    }

    @Test func legacyOffAndIndependentChoicesSurviveReload() throws {
        let old = Data(#"{"blockAdsAndTrackers":false,"customBlocklists":["https://example.org/list"],"personalBlockFilters":"ads.example"}"#.utf8)
        var settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(!settings.hasActiveBlockFilters)
        #expect(settings.customFilterAddresses == ["https://example.org/list"])
        #expect(settings.activePersonalFilters == nil)
        settings.setFilterList("https://example.org/list", enabled: true)
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(settings.hasActiveBlockFilters && !settings.blockAdsAndTrackers)
        settings.setFilterList("https://example.org/list", enabled: false)
        settings.personalFiltersEnabled = true
        #expect(settings.hasActiveBlockFilters && settings.activePersonalFilters == "ads.example")
        settings.adAwayEnabled = true
        #expect(!settings.anudeepEnabled)
    }

    @Test func sitePauseIsExactPersistentAndReversible() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        let host = try #require(AppSettings.filterHost("https://News.Example:8443/article"))
        #expect(host == "news.example")
        #expect(AppSettings.filterHost("file:///tmp/test") == nil)
        settings.toggleFilters(on: host)
        let saved = try JSONEncoder().encode(settings)
        settings = try JSONDecoder().decode(AppSettings.self, from: saved)
        #expect(settings.pausedFilterHosts == [host])
        let rules = DesktopNetworkRules.siteExceptions(for: [host], after: 100)
        #expect(rules.map(\.id) == [101, 102])
        #expect(rules.allSatisfy { $0.priority > 4 && $0.action.type == "allowAllRequests" && $0.condition.resourceTypes == ["main_frame"] })
        settings.toggleFilters(on: host)
        #expect(settings.pausedFilterHosts == nil)
        #expect(settings.blockAdsAndTrackers)
    }

    @Test func hostProjectionDoesNotWidenScopedFilters() {
        let list = DesktopHidingRules.read("""
        ||tracker.example^$third-party
        ||cdn.example^$script
        ||excepted.example^
        @@||media.excepted.example/allowed.png
        !#if ext_ublock
        ||conditional.example^
        ##.conditional
        !#endif
        """, address: "fixture", fetched: .distantPast)
        #expect(list.domains == ["tracker.example"])
        #expect(list.hidingRules.isEmpty)
    }

    @Test func chromiumNetworkConditionsAndCacheMigration() throws {
        let text = """
        0.0.0.0 ads.example
        ||cdn.example/ad/*$script,third-party,domain=reader.example|~pay.reader.example
        @@||cdn.example/ad/consent.js$script,domain=reader.example
        @@||trusted.example^$document
        ||cdn.example^$redirect=noop.js
        """
        let list = DesktopHidingRules.read(text, address: "fixture", fetched: Date(timeIntervalSince1970: 10))
        #expect(CachedBlocklist(text: list.text) == list)
        #expect(list.plainDomains == ["ads.example"])
        let compiled = DesktopNetworkRules.compile(domains: list.plainDomains, lines: list.networkRules)
        #expect(compiled.count == 4)
        let rule = try #require(compiled.first { $0.condition.urlFilter == "||cdn.example/ad/*" })
        #expect(rule.condition.resourceTypes == ["script"])
        #expect(rule.condition.domainType == "thirdParty")
        #expect(rule.condition.initiatorDomains == ["reader.example"])
        #expect(rule.condition.excludedInitiatorDomains == ["pay.reader.example"])
        let exception = try #require(compiled.first { $0.action.type == "allow" })
        #expect(exception.priority > rule.priority)
        #expect(exception.condition.urlFilter == "||cdn.example/ad/consent.js")
        #expect(compiled.contains { $0.action.type == "allowAllRequests" })
        let old = try #require(CachedBlocklist(text: "# url: abc\n# fetched: 2026-01-01T00:00:00Z\nold.example\n"))
        #expect(!old.hasNetworkSource && old.domains == ["old.example"])
        #expect(DesktopNetworkRules.compile(domains: [], lines: ["||bad.example^", "||bad.example^$badfilter"]).isEmpty)
    }

    @Test func unsupportedDomainAnchorDoesNotInvalidateTheRestOfASubscription() {
        let lines = ["||*cdn.example/ads/*.gif$image", "@@||*cdn.example/ads/*.gif$image", "||cdn.example/ads/*$image"]
        let list = DesktopHidingRules.read(lines.joined(separator: "\n"), address: "https://example.com/list", fetched: .now)
        #expect(list.networkRules == [lines[2]])
        // An existing cache can still contain the unsupported filters after an upgrade.
        let compiled = DesktopNetworkRules.compile(domains: [], lines: lines)
        #expect(compiled.map(\.condition.urlFilter) == ["||cdn.example/ads/*"])
    }

    @Test func subscriptionCanHideAnAdContainerByItsContents() {
        let selector = #"section aside[class^="sc-"]:has(> div[class^="sc-"]:not([id]) > div[class^="sc-"]:not([id]) > div[data-ad-unit-id])"#
        let rule = "20min.ch##" + selector
        let list = DesktopHidingRules.read([rule, "reader.20min.ch#@#" + selector,
            rule + "{color:red}", rule + ":style(color:red)", rule + "("].joined(separator: "\n"), address: "", fetched: .now)
        // The `:style()` rule is kept for the procedural runner since #845; from a list Cra doesn't trust it doesn't run.
        #expect(list.hidingRules.count == 3)
        let hiding = DesktopHidingRules(lines: list.hidingRules)
        #expect(hiding.css(host: "www.20min.ch") == selector + "{display:none!important}")
        #expect(hiding.css(host: "reader.20min.ch").isEmpty)
        #expect(hiding.css(host: "other.ch").isEmpty)
        // Copies written by older Cra say an older format (1 up to 0.1.58, 3 until scriptlets came, #845, 4 until
        // `$popup` rules were kept): they read as having no network source, so the next launch fetches them again and
        // newly kept rules arrive.
        #expect(list.text.contains("# network-format: 5"))
        let previous = list.text.replacingOccurrences(of: "# network-format: 5", with: "# network-format: 4")
        #expect(CachedBlocklist(text: previous)?.hasNetworkSource == false)
    }

    @Test func attributeExclusionsReplaceGenericSlotRuleAndRespectHostExceptions() {
        let slot = #"[id^="div-gpt-ad"]"#
        let refined = slot + #":not([style^="width: 1px; height: 1px; position: absolute; left: -10000px; top: -"]):not([style="pointer-events: none; height: 1px; width: 0px; opacity: 0; visibility: hidden; position: fixed; bottom: 0px;"])"#
        let lines = ["##" + slot, "#@#" + slot, "~except.example##" + refined,
                     "other.example#@#" + refined, "##" + refined + "{color:red}",
                     "##" + refined + ":style(height:0)", "##" + refined + ","]
        let list = DesktopHidingRules.read(lines.joined(separator: "\n"), address: "", fetched: .now)
        #expect(list.hidingRules == Array(lines.prefix(4)))
        let rules = DesktopHidingRules(lines: list.hidingRules)
        #expect(rules.css(host: "news.example") == refined + "{display:none!important}")
        #expect(rules.css(host: "sub.except.example").isEmpty)
        #expect(rules.css(host: "other.example").isEmpty)
    }

    @Test func compoundClassExceptionsAndEmptySlotsPreserveTheWholeSelector() {
        let refined = ".ad-slot:not(.adsbox):not(.adsbygoogle)"
        let empty = "[data-ad][data-ad-unit]:empty"
        let lines = ["##.ad-slot", "#@#.ad-slot", "##" + refined, "##" + empty,
                     "except.example#@#" + refined, "##.ad-slot:not(.a,.b)", "##:empty"]
        let list = DesktopHidingRules.read(lines.joined(separator: "\n"), address: "", fetched: .now)
        #expect(list.hidingRules == Array(lines.prefix(5)))
        let rules = DesktopHidingRules(lines: list.hidingRules)
        #expect(rules.css(host: "example.org").contains(refined + "{display:none!important}"))
        #expect(rules.css(host: "except.example") == empty + "{display:none!important}")
    }

    @Test func collapsingReservedSpaceRespectsCosmeticExceptions() {
        let rules = DesktopHidingRules(lines: ["##.dfp-slot", "reader.example#@#.dfp-slot", "##.sponsor"])
        #expect(rules.css(host: "news.example").contains(".dfp-slot{min-block-size:0!important"))
        #expect(rules.css(host: "reader.example") == ".sponsor{display:none!important}")
    }

    @Test func hidingAndExceptionsUseDomainBoundaries() {
        let list = DesktopHidingRules.read("""
        ||tracker.example^
        ##.sponsor
        host.example#@#.sponsor
        host.example,~private.host.example###notice
        ##div[id^="ad_"]
        ##+js(script)
        ##.unsafe{color:red}
        """, address: "https://lists.example/list", fetched: Date(timeIntervalSince1970: 10))
        #expect(list.domains == ["tracker.example"])
        // `##+js(script)` is a scriptlet line, kept since #845; Cra implements no "script", so it counts as unused.
        #expect(list.hidingRules.count == 5)
        #expect(list.skippedRules == 1)
        #expect(BlockListCount(list, networkRules: false) == BlockListCount(applied: 5, skipped: 2))
        #expect(CachedBlocklist(text: list.text) == list)
        let hides = DesktopHidingRules(lines: list.hidingRules)
        #expect(hides.css(host: "badhost.example").contains(".sponsor{"))
        #expect(!hides.css(host: "sub.host.example").contains(".sponsor{"))
        #expect(hides.css(host: "sub.host.example").contains("#notice{"))
        #expect(!hides.css(host: "private.host.example").contains("#notice{"))
        #expect(hides.css(host: "host.example").contains("div[id^=\"ad_\"]{"))
        #expect(!hides.css(host: "host.example").contains("color:red"))
    }

    @Test func precomputedGlobalCSSMatchesReferenceAcrossEdgeCases() {
        struct SpecRule {
            var hosts: [String]
            var excluded: Set<String>
            var selector: String
            var exception: Bool

            var line: String {
                let scope = (hosts + excluded.sorted().map { "~\($0)" }).joined(separator: ",")
                return scope + (exception ? "#@#" : "##") + selector
            }
        }

        let spec: [SpecRule] = [
            // Unconditional global rules, duplicates, and global slot rules
            .init(hosts: [], excluded: [], selector: ".ad-container", exception: false),
            .init(hosts: [], excluded: [], selector: ".dfp-slot", exception: false),
            .init(hosts: [], excluded: [], selector: ".mid", exception: false),
            .init(hosts: [], excluded: [], selector: ".mid", exception: false),
            .init(hosts: [], excluded: [], selector: ".removed-global", exception: false),
            .init(hosts: [], excluded: [], selector: ".cond-exc", exception: false),
            // Unconditional global exception overrides both global and host-specific hiding
            .init(hosts: [], excluded: [], selector: ".removed-global", exception: true),
            .init(hosts: ["override.example"], excluded: [], selector: ".removed-global", exception: false),
            // Conditional global exception applies everywhere except keep.example and its subdomains
            .init(hosts: [], excluded: ["keep.example"], selector: ".cond-exc", exception: true),
            // Conditional global rules: single and multiple exclusion sets on the same selector
            .init(hosts: [], excluded: ["a.example"], selector: ".cond-single", exception: false),
            .init(hosts: [], excluded: ["a.example", "b.example"], selector: ".cond-multi-domain", exception: false),
            .init(hosts: [], excluded: ["sub.a.example"], selector: ".cond-two-rules", exception: false),
            .init(hosts: [], excluded: ["a.example"], selector: ".cond-two-rules", exception: false),
            .init(hosts: [], excluded: ["a.example"], selector: ".cond-either", exception: false),
            .init(hosts: [], excluded: ["b.example"], selector: ".cond-either", exception: false),
            // Mixed conditional and unconditional global rules in both orders
            .init(hosts: [], excluded: ["a.example"], selector: ".mixed-cond-first", exception: false),
            .init(hosts: [], excluded: [], selector: ".mixed-cond-first", exception: false),
            .init(hosts: [], excluded: [], selector: ".mixed-uncond-first", exception: false),
            .init(hosts: [], excluded: ["a.example"], selector: ".mixed-uncond-first", exception: false),
            // Conditional global rule re-added on a subdomain, and another re-added then excepted
            .init(hosts: [], excluded: ["a.example"], selector: ".readded", exception: false),
            .init(hosts: ["sub.a.example"], excluded: [], selector: ".readded", exception: false),
            .init(hosts: [], excluded: ["a.example"], selector: ".reexc", exception: false),
            .init(hosts: ["sub.a.example"], excluded: [], selector: ".reexc", exception: false),
            .init(hosts: ["sub.a.example"], excluded: [], selector: ".reexc", exception: true),
            // Host-specific rules inserting before first, around removed indices, and after last global
            .init(hosts: ["splice.example"], excluded: [], selector: "#aaa-first", exception: false),
            .init(hosts: ["splice.example"], excluded: [], selector: ".mid-1", exception: false),
            .init(hosts: ["splice.example"], excluded: [], selector: ".mid-2", exception: false),
            .init(hosts: ["splice.example"], excluded: [], selector: "div.zzzz-last", exception: false),
            .init(hosts: ["splice.example"], excluded: [], selector: ".mid", exception: true),
            .init(hosts: ["splice.example"], excluded: [], selector: ".dfp-slot", exception: true),
            // Host-specific rule duplicating an active global selector
            .init(hosts: ["dup.example"], excluded: [], selector: ".mid", exception: false),
            // Host-only slot selector and subdomain exclusion
            .init(hosts: ["slot.example"], excluded: ["noslot.slot.example"], selector: #"[id^="div-gpt-ad"]"#, exception: false),
            .init(hosts: ["slot.example"], excluded: ["noslot.slot.example"], selector: ".slot-extra", exception: false),
        ]

        func referenceCSS(host: String) -> String {
            guard !host.isEmpty else { return "" }
            var suffix = host.lowercased()[...]
            var keys = [""]
            while !suffix.isEmpty {
                keys.append(String(suffix))
                guard let dot = suffix.firstIndex(of: ".") else { break }
                suffix = suffix[suffix.index(after: dot)...]
            }
            let scopes = Set(keys)
            var hidden = Set<String>()
            var exceptions = Set<String>()
            for rule in spec where scopes.isDisjoint(with: rule.excluded) {
                let targets = rule.hosts.isEmpty ? [""] : rule.hosts
                if targets.contains(where: scopes.contains) {
                    if rule.exception { exceptions.insert(rule.selector) } else { hidden.insert(rule.selector) }
                }
            }
            hidden.subtract(exceptions)
            var css = hidden.sorted().map { $0 + "{display:none!important}" }.joined(separator: "\n")
            let slots = [".ad-container", ".dfp-slot", #"[id^="div-gpt-ad"]"#].filter(hidden.contains)
            if !slots.isEmpty {
                css += "\n" + slots.joined(separator: ",") + "{min-block-size:0!important;max-block-size:0!important;overflow:clip!important}"
            }
            return css
        }

        let rules = DesktopHidingRules(lines: spec.map(\.line))
        #expect(rules.hasRules)
        let hosts = [
            "",
            "localhost",
            "plain.example",
            "a.example",
            "other.a.example",
            "sub.a.example",
            "SUB.A.EXAMPLE",
            "b.example",
            "keep.example",
            "sub.keep.example",
            "override.example",
            "splice.example",
            "sub.splice.example",
            "dup.example",
            "slot.example",
            "noslot.slot.example",
        ]
        for host in hosts {
            #expect(rules.css(host: host) == referenceCSS(host: host), "mismatch for host \(host)")
        }
    }

    @Test func emptyExceptionOnlyHostOnlyAndFullyExceptedHidingRules() {
        let empty = DesktopHidingRules(lines: [])
        #expect(!empty.hasRules)
        #expect(empty.css(host: "plain.example").isEmpty)

        let exceptionOnly = DesktopHidingRules(lines: ["#@#.ad"])
        #expect(exceptionOnly.hasRules)
        #expect(exceptionOnly.css(host: "plain.example").isEmpty)

        let cancelledGlobal = DesktopHidingRules(lines: ["##.ad", "#@#.ad"])
        #expect(cancelledGlobal.hasRules)
        #expect(cancelledGlobal.css(host: "plain.example").isEmpty)

        let hostExceptedAll = DesktopHidingRules(lines: ["##.ad", "a.example#@#.ad"])
        #expect(hostExceptedAll.css(host: "a.example").isEmpty)
        #expect(hostExceptedAll.css(host: "b.example") == ".ad{display:none!important}")

        let hostOnly = DesktopHidingRules(lines: ["slot.example##.dfp-slot", "slot.example##.banner"])
        #expect(hostOnly.hasRules)
        #expect(hostOnly.css(host: "plain.example").isEmpty)
        #expect(hostOnly.css(host: "slot.example")
                == ".banner{display:none!important}\n.dfp-slot{display:none!important}\n.dfp-slot{min-block-size:0!important;max-block-size:0!important;overflow:clip!important}")

        let conditionalSlot = DesktopHidingRules(lines: ["~exempt.example##.ad-container", "##.sponsor"])
        #expect(conditionalSlot.css(host: "news.example").contains(".ad-container{min-block-size:0!important"))
        #expect(conditionalSlot.css(host: "exempt.example") == ".sponsor{display:none!important}")
    }

    /// Onboarding asks Standard, Strict or none, and Settings ▸ Privacy then shows the same.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2694")) func onboardingPicksOneBlockingLevelOrNone() {
        var settings = AppSettings()
        #expect(settings.adBlockingChoice == .standard)

        settings.adBlockingChoice = .strict
        #expect(settings.adBlockingLevel == .strict && settings.blocksAdsAndTrackers)
        #expect((DesktopFilterList.strictAddresses + DesktopFilterList.strictPageAddresses).allSatisfy(settings.customBlocklists.contains))

        settings.adBlockingChoice = nil
        #expect(!settings.blocksAdsAndTrackers && settings.customBlocklists.isEmpty)
        #expect(settings.adBlockingChoice == nil)

        settings.adBlockingChoice = .strict
        #expect(settings.adAwayEnabled && settings.anudeepEnabled && settings.adBlockingLevel == .strict)

        settings.adBlockingChoice = .standard
        #expect(settings.adAwayEnabled && settings.anudeepEnabled && settings.customBlocklists.isEmpty)
    }

    @Test func byteSelectorValidatorMatchesRegexOracleAcrossEdgeCases() throws {
        let selectorRegex = try NSRegularExpression(pattern:
            #"^(?:[a-zA-Z][a-zA-Z0-9-]*)?(?:(?:[.#][a-zA-Z_][a-zA-Z0-9_-]*)|(?:\[[a-zA-Z][a-zA-Z0-9_-]*(?:[~|^$*]?=(?:"[a-zA-Z0-9_ .:/?=&%-]*"|'[a-zA-Z0-9_ .:/?=&%-]*'|[a-zA-Z0-9_-]+))?\]))+$"#)
        let scopedTokenRegex = try NSRegularExpression(pattern:
            #"(?::(?:has|not|is|where)\(|\)|[ >+~,]|[.#]?[a-zA-Z_][a-zA-Z0-9_-]*|\*|\[[a-zA-Z][a-zA-Z0-9_-]*(?:[~|^$*]?=(?:"[a-zA-Z0-9_ .:/?=&%-]*"|'[a-zA-Z0-9_ .:/?=&%-]*'|[a-zA-Z0-9_-]+))?\])"#)
        let simpleExclusionRegex = try NSRegularExpression(pattern:
            #":not\((?:\.[a-zA-Z_][a-zA-Z0-9_-]*|\[[a-zA-Z][a-zA-Z0-9_-]*(?:[~|^$*]?=(?:"[a-zA-Z0-9_ .:/?=&%;-]*"|'[a-zA-Z0-9_ .:/?=&%;-]*'|[a-zA-Z0-9_-]+))?\])\)"#)

        func oracleSupports(_ value: String, scoped: Bool) -> Bool {
            var range = NSRange(value.startIndex..., in: value)
            if selectorRegex.firstMatch(in: value, range: range) != nil { return true }
            if value.hasSuffix(":empty") {
                let base = String(value.dropLast(6))
                return selectorRegex.firstMatch(in: base, range: NSRange(base.startIndex..., in: base)) != nil
            }
            if let exclusion = value.range(of: ":not("),
               selectorRegex.firstMatch(in: value, range: NSRange(value.startIndex..<exclusion.lowerBound, in: value)) != nil {
                var rest = NSRange(exclusion.lowerBound..<value.endIndex, in: value)
                while let token = simpleExclusionRegex.firstMatch(in: value, options: .anchored, range: rest) {
                    rest.location += token.range.length
                    rest.length -= token.range.length
                    if rest.length == 0 { return true }
                }
            }
            guard scoped, value.contains(":has(") else { return false }
            let source = value as NSString
            var depth = 0
            while range.length > 0 {
                guard let token = scopedTokenRegex.firstMatch(in: value, options: .anchored, range: range) else { return false }
                switch source.character(at: token.range.location) {
                case 58: depth += 1
                case 41: depth -= 1
                default: break
                }
                guard depth >= 0, depth <= 16 else { return false }
                range.location += token.range.length
                range.length -= token.range.length
            }
            return depth == 0
        }

        let depth16 = String(repeating: ":has(", count: 16) + ".ad" + String(repeating: ")", count: 16)
        let depth17 = String(repeating: ":has(", count: 17) + ".ad" + String(repeating: ")", count: 17)
        let cases = [
            "", "div", ".ad", "#ad", "._ad", "#_ad", ".1ad", "#1ad", "1div.ad", "div-1.ad_2#id-3", "div_a.ad",
            "[data-ad]", "[a1-_]", "[_bad]", "[a=val_1-2]", "[a=\"x y .:/?=&%-\"]", "[a='single']", "[a=\"\"]",
            "[a~=x]", "[a|=x]", "[a^=x]", "[a$=x]", "[a*=x]", "[a!=x]", "[a=]", "[a=\"unclosed", "[a=\"x;y\"]",
            "[a=\"x\"y]", "[a", "[a=1", "div[a=1].b",
            ".ad:empty", "[data-ad][data-unit]:empty", "div:empty", ":empty", "div:has(.ad):empty",
            ".ad:not(.keep)", ".ad:not([style=\"a: 1; b: 2\"])", ".ad:not([style='a;b']):not(.c)",
            ".ad:not(#id)", ".ad:not(.a,.b)", "div:not(.keep)", ".ad:not([a=\"unclosed])", ".ad:not()", ".ad:not(.a)extra",
            "div:has(.ad)", "div:not(.a):has(.b)",
            #"section > div + span ~ p, a * :has(:not(.x):is(#y):where([data-z="1"]))"#,
            "_custom:has(.a)", "div:has(.ad))", "div:has(.ad", "div:has(.ad):hover", "div:has(.1bad)",
            "div:has([_bad])", "div:has(.ad){color:red}", "div:has(.äd)", depth16, depth17,
            NSString(string: "div.bridged[data-id=\"1\"]") as String,
        ]
        for selector in cases {
            for scoped in [false, true] {
                #expect(DesktopHidingRules.supports(selector, scoped: scoped) == oracleSupports(selector, scoped: scoped),
                        "mismatch for \(selector.debugDescription) scoped=\(scoped)")
            }
        }
        // Strict end-of-string match rejects trailing control characters.
        #expect(!DesktopHidingRules.supports(".ad\n", scoped: false))
        #expect(!DesktopHidingRules.supports(".ad\r", scoped: false))

        // accepts(line:parts:) matches DesktopHidingRules(lines: [line]).hasRules across edge cases.
        let acceptCases = [
            "##.ad",
            "##div:has(.ad)",
            "example.com##div:has(.ad)",
            "~example.com##div:has(.ad)",
            "~example.com##.ad",
            "example.com#@#.ad",
            ",,,##.ad",
            "example.*##.ad",
            "example.com#?#.ad",
            "example.com##" + String(repeating: "a", count: 2100),
        ]
        for line in acceptCases {
            let expected = DesktopHidingRules(lines: [line]).hasRules
            let actual = FilterList.cosmeticSlice(line).map { DesktopHidingRules.accepts(line: line, parts: $0) } ?? false
            #expect(actual == expected, "accepts mismatch for \(line)")
        }
    }

    @Test func cosmeticSliceAndDomainValidationMatchReferenceAcrossUnicodeAndEdgeCases() {
        func referenceCosmetic(_ line: String) -> (domains: String, marker: String, selector: String)? {
            let markers = ["#@?#", "#@$#", "#@%#", "#?#", "#$#", "#%#", "#@#", "##"]
            var index = line.startIndex
            while let hash = line[index...].firstIndex(of: "#") {
                let rest = line[hash...]
                if let marker = markers.first(where: { rest.hasPrefix($0) }) {
                    let selector = String(rest.dropFirst(marker.count))
                    let domains = line[..<hash]
                    if domains.contains(where: { " \t/#".contains($0) }) { return nil }
                    guard let first = selector.first, first != " ", first != "\t" else { return nil }
                    if first == "#" {
                        guard let second = selector.dropFirst().first, second.isLetter || second == "_" || second == "-" else { return nil }
                    }
                    return (String(domains), marker, selector)
                }
                index = line.index(after: hash)
            }
            return nil
        }

        let cosmeticCases = [
            "", "#", "##", "###", "####", "a##", "a#@#", "## .ad", "a##\t.ad", "a##.ad", "a#@#.ad",
            "a#?#.ad", "a#@?#.ad", "a#$#x", "a#@$#x", "a#%#x", "a#@%#x", "a#@x", "a#@?x", "a#?x",
            "a###id", "a###_id", "a###-id", "a###1bad", "a b##.ad", "a/b##.ad", "a#foo##.ad", "a\t##.ad", "a\t##ü", "a#foo##ü",
            "example.com##span:has-text(Spónsored)",
            "exämple.com##.ad",
            "a##ü",
            "a###ümlaut",
            "a###a\u{0301}",
            "a##\u{0301}.ad",
            "a## \u{0301}x",
            "a#\u{0301}#b",
            NSString(string: "bridged.example##.ad") as String,
        ]
        for line in cosmeticCases {
            let ref = referenceCosmetic(line)
            let got = FilterList.cosmetic(line)
            #expect(got?.domains == ref.map { Substring($0.domains) }, "domains mismatch for \(line.debugDescription)")
            #expect(got?.marker == ref?.marker, "marker mismatch for \(line.debugDescription)")
            #expect(got?.selector == ref?.selector, "selector mismatch for \(line.debugDescription)")
        }

        let domainCases: [String] = [
            "", ",", ",,", "example.com", "Example.COM.", "a.example, b.example , ~c.example",
            "~only.excluded.example", "\t a_b.example \t", "\u{00A0}example.com",
            "127.0.0.1", "localhost.localdomain", "LOCALHOST.LOCALDOMAIN",
            "a..b.example", ".leading.example", "-leading.example", "a.*.example",
            String(repeating: "a.", count: 130) + "com", "bad/host.example",
            "a.example,~sub.a.example,",
        ]
        for text in domainCases {
            let expected = FilterList.domains(text[...], separator: ",").map { !$0.only.isEmpty }
            let actual = FilterList.validateDomains(text[...], separator: 0x2C)
            #expect(actual == expected, "validateDomains mismatch for \(text.debugDescription)")
        }
    }
}
