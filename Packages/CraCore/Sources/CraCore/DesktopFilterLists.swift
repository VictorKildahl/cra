import Foundation

/// Subscription addresses are also their identities in the existing settings and disk cache.
public struct DesktopFilterList: Identifiable {
    public var id: String { address }
    public let name: String
    public let detail: String
    public let address: String
    public enum Category: String, CaseIterable {
        case ads, tracking, security, mixed, cookies, social, annoyances, compatibility, regional

        public var title: String {
            switch self {
            case .ads: return L10n.tr("Ad blocking")
            case .tracking: return L10n.tr("Privacy and tracking")
            case .security: return L10n.tr("Malware protection and security")
            case .mixed: return L10n.tr("Multipurpose")
            case .cookies: return L10n.tr("Cookie notices")
            case .social: return L10n.tr("Social widgets")
            case .annoyances: return L10n.tr("Annoyances")
            case .compatibility: return L10n.tr("Compatibility and fixes")
            case .regional: return L10n.tr("Regional lists")
            }
        }
    }

    public let category: Category
    public var regional: Bool { category == .regional }

    private init(_ name: String, _ detail: String, _ address: String, category: Category) {
        self.name = name
        self.detail = detail
        self.address = address
        self.category = category
    }

    public struct Group: Identifiable {
        public let category: Category
        public let entries: [DesktopFilterList]
        public let selectedCount: Int
        public var id: Category { category }
    }

    public static func groups(selected: Set<String>) -> [Group] {
        Category.allCases.map { category in
            var entries = catalog.filter { $0.category == category }
            if category == .regional {
                entries.sort { lhs, rhs in
                    let order = lhs.name.localizedStandardCompare(rhs.name)
                    if order == .orderedSame { return lhs.detail.localizedStandardCompare(rhs.detail) == .orderedAscending }
                    return order == .orderedAscending
                }
            }
            return Group(category: category, entries: entries, selectedCount: entries.filter { selected.contains($0.address) }.count)
        }
    }

    /// Strict's page lists (#845), the catalog's own entries: uBlock filters – Ads, – Quick fixes, and AdGuard – Ads
    /// (AdGuard's Base filter in uBlock Origin's syntax, without the EasyList it otherwise includes).
    public static let ublockFiltersAddress = "https://ublockorigin.github.io/uAssetsCDN/filters/filters.min.txt"
    public static let ublockQuickFixesAddress = "https://ublockorigin.github.io/uAssets/filters/quick-fixes.txt"
    public static let adguardBaseAddress = "https://filters.adtidy.org/extension/ublock/filters/2_without_easylist.txt"

    static let proAddress = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/pro-onlydomains.txt"
    static let proMiniAddress = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/pro.mini-onlydomains.txt"

    public static let warningListAddress = "https://easylist-downloads.adblockplus.org/antiadblockfilters.txt"

    public static let catalog = [
        Self("EasyList", L10n.tr("Ads on international sites"), "https://easylist.to/easylist/easylist.txt", category: .ads),
        Self("EasyPrivacy", L10n.tr("Tracking and analytics"), "https://easylist.to/easylist/easyprivacy.txt", category: .tracking),
        Self("EasyList Cookie List", L10n.tr("Cookie notices"), "https://secure.fanboy.co.nz/fanboy-cookiemonster.txt", category: .cookies),
        Self("Fanboy’s Annoyance List", L10n.tr("Overlays, social widgets and cookie notices"), "https://easylist-downloads.adblockplus.org/fanboy-annoyance.txt", category: .annoyances),
        Self("Fanboy’s Social Blocking List", L10n.tr("Social sharing buttons and widgets"), "https://easylist-downloads.adblockplus.org/fanboy-social.txt", category: .social),
        Self("AdGuard Popups", L10n.tr("Promotional popups and overlays"), "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_19_Annoyances_Popups/filter.txt", category: .annoyances),
        Self("AdGuard Widgets", L10n.tr("Third-party widgets, including support chats"), "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_22_Annoyances_Widgets/filter.txt", category: .annoyances),
        Self("Adblock Warning Removal List", L10n.tr("Anti-adblock notices"), warningListAddress, category: .ads),
        Self("StevenBlack Unified Hosts", L10n.tr("Advertising and tracking domains"), "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts", category: .mixed),
        Self("HaGeZi Multi NORMAL", L10n.tr("For everyday browsing. Blocks ad, tracker, phishing and malware domains while allowing crash reports."), "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/multi-onlydomains.txt", category: .mixed),
        Self("HaGeZi Multi PRO Mini", L10n.tr("A smaller download for everyday sites, including common crash trackers. Its domains are included in full PRO."), proMiniAddress, category: .mixed),
        Self("HaGeZi Multi PRO", L10n.tr("Covers less common trackers as well. Choose it for maximum coverage if you can make site exceptions."), proAddress, category: .mixed),
        Self(L10n.tr("Arabic"), "Liste AR", "https://easylist-downloads.adblockplus.org/Liste_AR.txt", category: .regional),
        Self(L10n.tr("Bulgarian"), "Bulgarian List", "https://stanev.org/abp/adblock_bg.txt", category: .regional),
        Self(L10n.tr("Chinese"), "EasyList China", "https://easylist-downloads.adblockplus.org/easylistchina.txt", category: .regional),
        Self(L10n.tr("Chinese"), "AdGuard Chinese", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_224_Chinese/filter.txt", category: .regional),
        Self(L10n.tr("Czech and Slovak"), "EasyList Czech and Slovak", "https://raw.githubusercontent.com/tomasko126/easylistczechandslovak/master/filters.txt", category: .regional),
        Self(L10n.tr("Dutch"), "EasyList Dutch", "https://easylist-downloads.adblockplus.org/easylistdutch.txt", category: .regional),
        Self(L10n.tr("Dutch"), "AdGuard Dutch", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_8_Dutch/filter.txt", category: .regional),
        Self(L10n.tr("French"), "Liste FR", "https://easylist-downloads.adblockplus.org/liste_fr.txt", category: .regional),
        Self(L10n.tr("French"), "AdGuard French", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_16_French/filter.txt", category: .regional),
        Self(L10n.tr("German"), "EasyList Germany", "https://easylist.to/easylistgermany/easylistgermany.txt", category: .regional),
        Self(L10n.tr("German"), "AdGuard German", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_6_German/filter.txt", category: .regional),
        Self(L10n.tr("Greek"), "void.gr", "https://www.void.gr/kargig/void-gr-filters.txt", category: .regional),
        Self(L10n.tr("Hungarian"), "hufilter", "https://cdn.jsdelivr.net/gh/hufilter/hufilter@gh-pages/hufilter.txt", category: .regional),
        Self(L10n.tr("Indian languages"), "IndianList", "https://easylist-downloads.adblockplus.org/indianlist.txt", category: .regional),
        Self(L10n.tr("Indonesian and Malay"), "ABPindo", "https://raw.githubusercontent.com/ABPindo/indonesianadblockrules/master/subscriptions/abpindo.txt", category: .regional),
        Self(L10n.tr("Italian"), "EasyList Italy", "https://easylist-downloads.adblockplus.org/easylistitaly.txt", category: .regional),
        Self(L10n.tr("Italian"), "AdGuard Italian", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_26_Italian/filter.txt", category: .regional),
        Self(L10n.tr("Japanese"), "Japanese Filters", "https://easylist-downloads.adblockplus.org/japanese-filters.txt", category: .regional),
        Self(L10n.tr("Japanese"), "AdGuard Japanese", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_7_Japanese/filter.txt", category: .regional),
        Self(L10n.tr("Korean"), "YousList", "https://raw.githubusercontent.com/yous/YousList/master/youslist.txt", category: .regional),
        Self(L10n.tr("Lithuanian"), "EasyList Lithuania", "https://raw.githubusercontent.com/EasyList-Lithuania/easylist_lithuania/master/easylistlithuania.txt", category: .regional),
        Self(L10n.tr("Nordic countries"), "Dandelion Sprout’s Nordic Filters", "https://raw.githubusercontent.com/DandelionSprout/adfilt/master/NorwegianExperimentalList%20alternate%20versions/NordicFiltersABP-Inclusion.txt", category: .regional),
        Self(L10n.tr("Persian"), "AdBlockFarsi", "https://raw.githubusercontent.com/SlashArash/adblockfa/master/adblockfa.txt", category: .regional),
        Self(L10n.tr("Polish"), "EasyList Polish", "https://easylist-downloads.adblockplus.org/easylistpolish.txt", category: .regional),
        Self(L10n.tr("Polish"), "AdGuard Polish", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_27_Polish/filter.txt", category: .regional),
        Self(L10n.tr("Portuguese"), "EasyList Portuguese", "https://easylist-downloads.adblockplus.org/easylistportuguese.txt", category: .regional),
        Self(L10n.tr("Russian"), "AdGuard Russian", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_1_Russian/filter.txt", category: .regional),
        Self(L10n.tr("Spanish"), "EasyList Spanish", "https://easylist-downloads.adblockplus.org/easylistspanish.txt", category: .regional),
        Self(L10n.tr("Spanish and Portuguese"), "AdGuard Spanish/Portuguese", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_9_Spanish/filter.txt", category: .regional),
        Self(L10n.tr("Turkish"), "Turkish Filters", "https://easylist-downloads.adblockplus.org/turkish-filters.txt", category: .regional),
        Self(L10n.tr("Turkish"), "AdGuard Turkish", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_13_Turkish/filter.txt", category: .regional),
        Self(L10n.tr("Ukrainian"), "AdGuard Ukrainian", "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_23_Ukrainian/filter.txt", category: .regional),
        Self(L10n.tr("Vietnamese"), "ABPVN", "https://raw.githubusercontent.com/abpvn/abpvn/master/filter/abpvn.txt", category: .regional),
        Self("uBlock filters – Ads", L10n.tr("Ad requests and page elements, alongside EasyList"), "https://ublockorigin.github.io/uAssetsCDN/filters/filters.min.txt", category: .ads),
        Self("uBlock filters – Badware risks", L10n.tr("Requests to known harmful resources"), "https://ublockorigin.github.io/uAssets/filters/badware.txt", category: .security),
        Self("uBlock filters – Privacy", L10n.tr("Tracking requests and page elements"), "https://ublockorigin.github.io/uAssetsCDN/filters/privacy.min.txt", category: .tracking),
        Self("uBlock filters – Unbreak", L10n.tr("Exceptions that restore site functionality"), "https://ublockorigin.github.io/uAssets/filters/unbreak.txt", category: .compatibility),
        Self("uBlock filters – Quick fixes", L10n.tr("Time-sensitive fixes for broken pages"), "https://ublockorigin.github.io/uAssets/filters/quick-fixes.txt", category: .compatibility),
        Self("uBlock filters – Experimental", L10n.tr("Experimental rules that may affect site behaviour"), "https://ublockorigin.github.io/uAssets/filters/experimental.txt", category: .compatibility),
        Self("AdGuard – Ads", L10n.tr("Advertising requests and page elements"), "https://filters.adtidy.org/extension/ublock/filters/2_without_easylist.txt", category: .ads),
        Self("AdGuard – Mobile Ads", L10n.tr("Advertising on mobile sites"), "https://filters.adtidy.org/extension/ublock/filters/11.txt", category: .ads),
        Self("AdGuard – Cookie Notices", L10n.tr("Cookie banners and consent overlays"), "https://filters.adtidy.org/extension/ublock/filters/18.txt", category: .cookies),
        Self("uBlock filters – Cookie Notices", L10n.tr("Companion rules for EasyList and AdGuard cookie lists"), "https://ublockorigin.github.io/uAssets/filters/annoyances-cookies.txt", category: .cookies),
        Self("AdGuard – Social Widgets", L10n.tr("Social sharing buttons and embedded widgets"), "https://filters.adtidy.org/extension/ublock/filters/4.txt", category: .social),
        Self("Fanboy – Anti-Facebook", L10n.tr("Third-party Facebook widgets and connections"), "https://secure.fanboy.co.nz/fanboy-antifacebook.txt", category: .social),
        Self("AdGuard – Mobile App Banners", L10n.tr("Prompts to install mobile apps"), "https://filters.adtidy.org/extension/ublock/filters/20.txt", category: .annoyances),
        Self("AdGuard – Other Annoyances", L10n.tr("Promotional notices and other distractions"), "https://filters.adtidy.org/extension/ublock/filters/21.txt", category: .annoyances),
        Self("EasyList – Other Annoyances", L10n.tr("Page overlays and other distractions"), "https://ublockorigin.github.io/uAssets/thirdparties/easylist-annoyances.txt", category: .annoyances),
        Self("EasyList – Chat Widgets", L10n.tr("Embedded chat and support widgets"), "https://ublockorigin.github.io/uAssets/thirdparties/easylist-chat.txt", category: .annoyances),
        Self("EasyList – AI Widgets", L10n.tr("AI assistant widgets on websites"), "https://ublockorigin.github.io/uAssets/thirdparties/easylist-ai.txt", category: .annoyances),
        Self("EasyList – Newsletter Notices", L10n.tr("Newsletter signup prompts"), "https://ublockorigin.github.io/uAssets/thirdparties/easylist-newsletters.txt", category: .annoyances),
        Self("EasyList – Notifications", L10n.tr("Prompts to enable browser notifications"), "https://ublockorigin.github.io/uAssets/thirdparties/easylist-notifications.txt", category: .annoyances),
        Self("uBlock filters – Annoyances", L10n.tr("Additional rules for overlays and intrusive widgets"), "https://ublockorigin.github.io/uAssetsCDN/filters/annoyances.min.txt", category: .annoyances),
        Self(L10n.tr("Albanian"), "Adblock List for Albania", "https://raw.githubusercontent.com/AnXh3L0/blocklist/master/albanian-easylist-addition/Albania.txt", category: .regional),
        Self(L10n.tr("Estonian"), "Eesti saitidele kohandatud filter", "https://ubo-et.lepik.io/list.txt", category: .regional),
        Self(L10n.tr("Finnish"), "Adblock List for Finland", "https://raw.githubusercontent.com/finnish-easylist-addition/finnish-easylist-addition/gh-pages/Finland_adb.txt", category: .regional),
        Self(L10n.tr("Persian"), "PersianBlocker · Hosts edition", "https://raw.githubusercontent.com/MasterKia/PersianBlocker/main/PersianBlockerHosts.txt", category: .regional),
        Self(L10n.tr("Hebrew"), "EasyList Hebrew", "https://raw.githubusercontent.com/easylist/EasyListHebrew/master/EasyListHebrew.txt", category: .regional),
        Self(L10n.tr("Korean"), "List-KR · Domain rules", "https://cdn.jsdelivr.net/npm/@list-kr/filterslists@latest/dist/filterslist-DNS.txt", category: .regional),
        Self(L10n.tr("Latvian"), "Latvian List", "https://raw.githubusercontent.com/Latvian-List/adblock-latvian/master/lists/latvian-list.txt", category: .regional),
        Self(L10n.tr("Macedonian"), "Macedonian adBlock Filters", "https://raw.githubusercontent.com/DeepSpaceHarbor/Macedonian-adBlock-Filters/master/Filters", category: .regional),
        Self(L10n.tr("Romanian"), "Romanian Ad (ROad) Block List Light", "https://raw.githubusercontent.com/tcptomato/ROad-Block/master/road-block-filters-light.txt", category: .regional),
        Self(L10n.tr("Russian"), "RU AdList: Counters", "https://raw.githubusercontent.com/easylist/ruadlist/master/cntblock.txt", category: .regional),
        Self(L10n.tr("Slovenian"), "Slovenian List", "https://raw.githubusercontent.com/betterwebleon/slovenian-list/master/filters.txt", category: .regional),
        Self(L10n.tr("Swedish"), "Frellwit's Swedish Filter", "https://raw.githubusercontent.com/lassekongo83/Frellwits-filter-lists/master/Frellwits-Swedish-Filter.txt", category: .regional),
        Self(L10n.tr("Thai"), "EasyList Thailand", "https://raw.githubusercontent.com/easylist-thailand/easylist-thailand/master/subscription/easylist-thailand.txt", category: .regional),
    ]
}

/// Settings ▸ Privacy's one choice under "Block ads and trackers" (Victor, 26 Nov: nobody should need to
/// know filter lists for blocking to work). Standard is Cra's built-in lists; Strict adds EasyList and
/// EasyPrivacy. Not a stored key: Strict is those two lists being on, so Settings ▸ Privacy ▸ Advanced
/// shows the same lists switched on, and older Cra reads the file unchanged.
public enum AdBlockingLevel: Hashable, Sendable {
    case standard, strict
}

public extension DesktopFilterList {
    /// What makes Settings say Strict: EasyList and EasyPrivacy on.
    static let strictAddresses = ["https://easylist.to/easylist/easylist.txt", "https://easylist.to/easylist/easyprivacy.txt"]
    /// What Strict also turns on (#845): the lists whose scriptlets and procedural rules take YouTube's in-stream ads
    /// and X's and Instagram's promoted posts out. Each keeps its own switch under Advanced….
    static let strictPageAddresses = [ublockFiltersAddress, ublockQuickFixesAddress, adguardBaseAddress]
}

public extension AppSettings {
    var adBlockingLevel: AdBlockingLevel {
        get { DesktopFilterList.strictAddresses.allSatisfy(customBlocklists.contains) ? .strict : .standard }
        set {
            for address in DesktopFilterList.strictAddresses + DesktopFilterList.strictPageAddresses {
                setFilterList(address, enabled: newValue == .strict)
            }
        }
    }

    /// Settings from before #845 that say Strict get Strict's page lists once (`strictListsVersion` 0 → 1).
    mutating func upgradeStrictLists() {
        guard strictListsVersion < 1 else { return }
        strictListsVersion = 1
        guard adBlockingLevel == .strict else { return }
        for address in DesktopFilterList.strictPageAddresses where !customBlocklists.contains(address) {
            customBlocklists.append(address)
        }
    }

    /// Onboarding's one choice (#2694): Standard, Strict, or nil for no blocking, instead of the built-in lists' names.
    /// Settings ▸ Privacy shows the same as its switch and its Blocking picker.
    var adBlockingChoice: AdBlockingLevel? {
        get { blocksAdsAndTrackers ? adBlockingLevel : nil }
        set {
            guard newValue != adBlockingChoice else { return }
            guard let newValue else { blocksAdsAndTrackers = false; return }
            if !blocksAdsAndTrackers { blocksAdsAndTrackers = true }
            adBlockingLevel = newValue
        }
    }

    /// The pane's main switch. On while any of Cra's lists or Strict's are on; off turns all of them off,
    /// back on gives Standard. Lists added by hand and the user's own filters keep their own switches.
    var blocksAdsAndTrackers: Bool {
        get { blockAdsAndTrackers || adBlockingLevel == .strict }
        set {
            blockAdsAndTrackers = newValue
            if !newValue { adBlockingLevel = .standard }
        }
    }
}

public extension AppSettings {
    var removesAdblockWarnings: Bool {
        customBlocklists.contains(DesktopFilterList.warningListAddress)
            && !disabledCustomBlocklists.contains(DesktopFilterList.warningListAddress)
    }

    var customFilterAddresses: [String] {
        let presets = Set(DesktopFilterList.catalog.map(\.address))
        return Set(customBlocklists + disabledCustomBlocklists).subtracting(presets).sorted()
    }

    mutating func setFilterList(_ address: String, enabled: Bool) {
        disabledCustomBlocklists.removeAll { $0 == address }
        if enabled {
            if !customBlocklists.contains(address) {
                customBlocklists.append(address)
            }
        } else {
            customBlocklists.removeAll { $0 == address }
            if !DesktopFilterList.catalog.contains(where: { $0.address == address }) {
                disabledCustomBlocklists.append(address)
            }
        }
    }

    mutating func forgetFilterList(_ address: String) {
        customBlocklists.removeAll { $0 == address }
        disabledCustomBlocklists.removeAll { $0 == address }
    }
}

/// The Mac can apply declarative element hiding to the top document alongside its domain blocker.
/// Only supported selector tokens are interpolated into stylesheets. Lists cannot supply CSS declarations.
public struct DesktopHidingRules {
    private struct Rule {
        var selector: String
        var excluded: Set<String>
        var exception: Bool
    }

    // Byte-level validation for the selector grammar below:
    // - simple selector: (?:[a-zA-Z][a-zA-Z0-9-]*)?(?:[.#][a-zA-Z_][a-zA-Z0-9_-]*|\[attr\])+
    // - optional :empty suffix on a simple selector
    // - simple selector followed by one or more :not(.class|[attr]) exclusions (allowing ';' inside quoted values)
    // - site-scoped selector containing :has( composed of native selector tokens up to paren depth 16
    private static let emptySuffixBytes: [UInt8] = Array(":empty".utf8)
    private static let notPrefixBytes: [UInt8] = Array(":not(".utf8)
    private static let hasPrefixBytes: [UInt8] = Array(":has(".utf8)
    private static let isPrefixBytes: [UInt8] = Array(":is(".utf8)
    private static let wherePrefixBytes: [UInt8] = Array(":where(".utf8)

    @inline(__always)
    private static func isAlpha(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }

    @inline(__always)
    private static func isDigit(_ b: UInt8) -> Bool {
        b >= 0x30 && b <= 0x39
    }

    @inline(__always)
    private static func isTagCont(_ b: UInt8) -> Bool {
        isAlpha(b) || isDigit(b) || b == 0x2D
    }

    @inline(__always)
    private static func isIdentStart(_ b: UInt8) -> Bool {
        isAlpha(b) || b == 0x5F
    }

    @inline(__always)
    private static func isIdentCont(_ b: UInt8) -> Bool {
        isAlpha(b) || isDigit(b) || b == 0x5F || b == 0x2D
    }

    @inline(__always)
    private static func isAttrOp(_ b: UInt8) -> Bool {
        b == 0x7E || b == 0x7C || b == 0x5E || b == 0x24 || b == 0x2A
    }

    @inline(__always)
    private static func isQuotedAttrValue(_ b: UInt8, allowSemicolon: Bool) -> Bool {
        if isIdentCont(b) { return true }
        switch b {
        case 0x20, 0x25, 0x26, 0x2E, 0x2F, 0x3A, 0x3D, 0x3F: return true // ' ', '%', '&', '.', '/', ':', '=', '?'
        case 0x3B: return allowSemicolon // ';'
        default: return false
        }
    }

    private static func consumeAttribute(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, end: Int, allowSemicolon: Bool) -> Int? {
        var i = start
        guard i < end, bytes[i] == 0x5B else { return nil } // '['
        i += 1
        guard i < end, isAlpha(bytes[i]) else { return nil }
        i += 1
        while i < end, isIdentCont(bytes[i]) { i += 1 }
        guard i < end else { return nil }
        if bytes[i] == 0x5D { return i + 1 } // ']'
        if isAttrOp(bytes[i]) { i += 1 }
        guard i < end, bytes[i] == 0x3D else { return nil } // '='
        i += 1
        guard i < end else { return nil }
        let b = bytes[i]
        if b == 0x22 || b == 0x27 { // '"' or '\''
            let quote = b
            i += 1
            while i < end, isQuotedAttrValue(bytes[i], allowSemicolon: allowSemicolon) { i += 1 }
            guard i < end, bytes[i] == quote else { return nil }
            i += 1
        } else {
            let valStart = i
            while i < end, isIdentCont(bytes[i]) { i += 1 }
            guard i > valStart else { return nil }
        }
        guard i < end, bytes[i] == 0x5D else { return nil } // ']'
        return i + 1
    }

    private static func matchesSelector(_ bytes: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Bool {
        var i = start
        guard i < end else { return false }
        if isAlpha(bytes[i]) {
            i += 1
            while i < end, isTagCont(bytes[i]) { i += 1 }
        }
        var parts = 0
        while i < end {
            let b = bytes[i]
            if b == 0x2E || b == 0x23 { // '.' or '#'
                i += 1
                guard i < end, isIdentStart(bytes[i]) else { return false }
                i += 1
                while i < end, isIdentCont(bytes[i]) { i += 1 }
                parts += 1
            } else if b == 0x5B { // '['
                guard let next = consumeAttribute(bytes, from: i, end: end, allowSemicolon: false) else { return false }
                i = next
                parts += 1
            } else {
                return false
            }
        }
        return parts > 0
    }

    @inline(__always)
    private static func matchesBytes(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int, _ pattern: [UInt8]) -> Bool {
        let len = pattern.count
        guard start + len <= bytes.count else { return false }
        for k in 0..<len where bytes[start + k] != pattern[k] { return false }
        return true
    }

    private static func findBytes(_ bytes: UnsafeBufferPointer<UInt8>, _ pattern: [UInt8]) -> Int? {
        let len = pattern.count
        guard len > 0, bytes.count >= len else { return nil }
        let limit = bytes.count - len
        let first = pattern[0]
        var i = 0
        while i <= limit {
            if bytes[i] == first, matchesBytes(bytes, at: i, pattern) { return i }
            i += 1
        }
        return nil
    }

    private static func consumeSimpleExclusion(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, end: Int) -> Int? {
        guard matchesBytes(bytes, at: start, notPrefixBytes) else { return nil }
        var i = start + notPrefixBytes.count
        guard i < end else { return nil }
        if bytes[i] == 0x2E { // '.'
            i += 1
            guard i < end, isIdentStart(bytes[i]) else { return nil }
            i += 1
            while i < end, isIdentCont(bytes[i]) { i += 1 }
        } else if bytes[i] == 0x5B { // '['
            guard let next = consumeAttribute(bytes, from: i, end: end, allowSemicolon: true) else { return nil }
            i = next
        } else {
            return nil
        }
        guard i < end, bytes[i] == 0x29 else { return nil } // ')'
        return i + 1
    }

    private static func supportsBytes(_ bytes: UnsafeBufferPointer<UInt8>, scoped: Bool) -> Bool {
        let count = bytes.count
        if matchesSelector(bytes, start: 0, end: count) { return true }
        if count >= emptySuffixBytes.count, matchesBytes(bytes, at: count - emptySuffixBytes.count, emptySuffixBytes) {
            return matchesSelector(bytes, start: 0, end: count - emptySuffixBytes.count)
        }
        if let excStart = findBytes(bytes, notPrefixBytes), matchesSelector(bytes, start: 0, end: excStart) {
            var pos = excStart
            while let next = consumeSimpleExclusion(bytes, from: pos, end: count) {
                pos = next
                if pos == count { return true }
            }
        }
        guard scoped, findBytes(bytes, hasPrefixBytes) != nil else { return false }
        var i = 0
        var depth = 0
        while i < count {
            let b = bytes[i]
            if b == 0x3A { // ':'
                if matchesBytes(bytes, at: i, hasPrefixBytes) { i += hasPrefixBytes.count }
                else if matchesBytes(bytes, at: i, notPrefixBytes) { i += notPrefixBytes.count }
                else if matchesBytes(bytes, at: i, isPrefixBytes) { i += isPrefixBytes.count }
                else if matchesBytes(bytes, at: i, wherePrefixBytes) { i += wherePrefixBytes.count }
                else { return false }
                depth += 1
            } else if b == 0x29 { // ')'
                depth -= 1
                i += 1
            } else if b == 0x20 || b == 0x3E || b == 0x2B || b == 0x7E || b == 0x2C || b == 0x2A {
                // ' ', '>', '+', '~', ',', '*'
                i += 1
            } else if b == 0x2E || b == 0x23 { // '.' or '#'
                i += 1
                guard i < count, isIdentStart(bytes[i]) else { return false }
                i += 1
                while i < count, isIdentCont(bytes[i]) { i += 1 }
            } else if isIdentStart(b) {
                i += 1
                while i < count, isIdentCont(bytes[i]) { i += 1 }
            } else if b == 0x5B { // '['
                guard let next = consumeAttribute(bytes, from: i, end: count, allowSemicolon: false) else { return false }
                i = next
            } else {
                return false
            }
            guard depth >= 0, depth <= 16 else { return false }
        }
        return depth == 0
    }

    static func supports(_ value: String, scoped: Bool) -> Bool {
        supports(value[...], scoped: scoped)
    }

    static func supports(_ value: Substring, scoped: Bool) -> Bool {
        value.utf8.withContiguousStorageIfAvailable { supportsBytes($0, scoped: scoped) }
            ?? Array(value.utf8).withUnsafeBufferPointer { supportsBytes($0, scoped: scoped) }
    }

    private static let hideSuffixBytes = Array("{display:none!important}".utf8)
    private static let collapsedSlots = [".ad-container", ".dfp-slot", #"[id^="div-gpt-ad"]"#]
    private static let slotCollapseSuffixBytes = Array("{min-block-size:0!important;max-block-size:0!important;overflow:clip!important}".utf8)

    private var byHost: [String: [Rule]] = [:]
    /// Whether any line was a rule this reads.
    public private(set) var hasRules = false
    /// Unconditional global exceptions (`#@#selector`), which also override host-specific rules.
    private var globalExceptions: Set<String> = []
    /// Global exceptions with excluded domains (`~host#@#selector`).
    private var conditionalGlobalExceptions: [Rule] = []
    /// Sorted, deduplicated global hiding selectors (minus `globalExceptions`).
    private var globalSelectors: [String] = []
    /// For conditional global selectors (`~domain##selector` with no unconditional rule for the same
    /// selector): maps `globalSelectors` index to all exclusion sets. Excluded on a host only when
    /// every exclusion set intersects the host's suffixes.
    private var globalExclusions: [Int: [Set<String>]] = [:]
    /// Inverted index from each domain in a conditional selector's smallest exclusion set to its
    /// `globalSelectors` indices, so hosts not named in any exclusion skip checking all global rules.
    private var globalExcludedByHost: [String: [Int]] = [:]
    /// Pre-rendered CSS for `globalSelectors` plus any matching slot-collapse line, returned directly
    /// when a host has no overrides, additions, or exclusions.
    private var globalBaseCSS = ""
    /// UTF-8 byte length of the rules portion of `globalBaseCSS` before any trailing slot-collapse line.
    private var globalRulesByteCount = 0
    /// Start UTF-8 byte offset of each rule in `globalBaseCSS`.
    private var globalRuleStarts: [Int] = []
    /// Precomputed index in `globalSelectors` for each entry in `collapsedSlots`.
    private var slotGlobalIndices: [Int?] = []

    static func accepts(line: String, parts: (domains: Substring, marker: String, selector: Substring)) -> Bool {
        guard line.utf8.count <= 2048,
              parts.marker == "##" || parts.marker == "#@#",
              supports(parts.selector, scoped: true)
        else { return false }
        if parts.domains.isEmpty {
            return supports(parts.selector, scoped: false)
        }
        guard !parts.domains.utf8.allSatisfy({ $0 == 0x2C }),
              let hasOnly = FilterList.validateDomains(parts.domains, separator: 0x2C)
        else { return false }
        return hasOnly || supports(parts.selector, scoped: false)
    }

    private static func parse(_ line: String) -> (hosts: [String], rule: Rule)? {
        guard line.utf8.count <= 2048, let parts = FilterList.cosmeticSlice(line),
              parts.marker == "##" || parts.marker == "#@#"
        else { return nil }
        if parts.domains.isEmpty {
            guard supports(parts.selector, scoped: false) else { return nil }
            return ([""], Rule(selector: String(parts.selector), excluded: [], exception: parts.marker == "#@#"))
        }
        guard !parts.domains.utf8.allSatisfy({ $0 == 0x2C }),
              supports(parts.selector, scoped: true),
              let scopes = FilterList.domains(parts.domains, separator: ","),
              !scopes.only.isEmpty || supports(parts.selector, scoped: false)
        else { return nil }
        return (scopes.only.isEmpty ? [""] : scopes.only,
                Rule(selector: String(parts.selector), excluded: scopes.unless.isEmpty ? [] : Set(scopes.unless), exception: parts.marker == "#@#"))
    }

    public init(lines: [String]) {
        // nil value means unconditional global rule; non-nil holds exclusion sets of conditional global rules.
        var globalRaw: [String: [Set<String>]?] = [:]
        for line in lines {
            guard let entry = Self.parse(line) else { continue }
            hasRules = true
            if entry.hosts.count == 1 && entry.hosts[0].isEmpty {
                let rule = entry.rule
                if rule.exception {
                    if rule.excluded.isEmpty {
                        globalExceptions.insert(rule.selector)
                    } else {
                        conditionalGlobalExceptions.append(rule)
                    }
                } else if rule.excluded.isEmpty {
                    globalRaw[rule.selector] = .some(nil)
                } else if let existing = globalRaw[rule.selector] {
                    if var sets = existing {
                        sets.append(rule.excluded)
                        globalRaw[rule.selector] = .some(sets)
                    }
                } else {
                    globalRaw[rule.selector] = .some([rule.excluded])
                }
            } else {
                for host in entry.hosts { byHost[host, default: []].append(entry.rule) }
            }
        }
        guard !globalRaw.isEmpty else { return }
        for exc in globalExceptions { globalRaw.removeValue(forKey: exc) }
        guard !globalRaw.isEmpty else { return }

        let sorted = globalRaw.keys.sorted()
        globalSelectors = sorted
        var starts: [Int] = []
        starts.reserveCapacity(sorted.count)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(sorted.count * 48)
        for (i, sel) in sorted.enumerated() {
            if i > 0 { bytes.append(0x0A) }
            starts.append(bytes.count)
            bytes.append(contentsOf: sel.utf8)
            bytes.append(contentsOf: Self.hideSuffixBytes)
            if case .some(let sets)? = globalRaw[sel] {
                globalExclusions[i] = sets
                let pivot = sets.min(by: { $0.count < $1.count }) ?? sets[0]
                for domain in pivot {
                    globalExcludedByHost[domain, default: []].append(i)
                }
            }
        }
        globalRulesByteCount = bytes.count
        globalRuleStarts = starts

        var slotIndices: [Int?] = []
        slotIndices.reserveCapacity(Self.collapsedSlots.count)
        var presentSlots: [String] = []
        for slot in Self.collapsedSlots {
            let idx = Self.indexOf(slot, in: sorted)
            slotIndices.append(idx)
            if idx != nil { presentSlots.append(slot) }
        }
        slotGlobalIndices = slotIndices
        if !presentSlots.isEmpty {
            bytes.append(0x0A)
            for (j, slot) in presentSlots.enumerated() {
                if j > 0 { bytes.append(0x2C) }
                bytes.append(contentsOf: slot.utf8)
            }
            bytes.append(contentsOf: Self.slotCollapseSuffixBytes)
        }
        globalBaseCSS = String(decoding: bytes, as: UTF8.self)
    }

    private static func lowerBound(_ target: String, in sorted: [String]) -> Int {
        var lo = 0, hi = sorted.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if sorted[mid] < target { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private static func indexOf(_ target: String, in sorted: [String]) -> Int? {
        let idx = lowerBound(target, in: sorted)
        return idx < sorted.count && sorted[idx] == target ? idx : nil
    }

    private static func suffixes(of host: String) -> [String] {
        var suffix = host[...]
        var keys: [String] = []
        while !suffix.isEmpty {
            keys.append(String(suffix))
            guard let dot = suffix.firstIndex(of: ".") else { break }
            suffix = suffix[suffix.index(after: dot)...]
        }
        return keys
    }

    public func css(host: String) -> String {
        guard hasRules, !host.isEmpty else { return "" }
        let suffixes = Self.suffixes(of: host.lowercased())

        var hasHostWork = !conditionalGlobalExceptions.isEmpty
        if !hasHostWork {
            for suffix in suffixes where byHost[suffix] != nil || globalExcludedByHost[suffix] != nil {
                hasHostWork = true
                break
            }
        }
        if !hasHostWork { return globalBaseCSS }

        let scopes = Set(suffixes)
        var hostHidden = Set<String>()
        var hostExceptions = Set<String>()
        for rule in conditionalGlobalExceptions where scopes.isDisjoint(with: rule.excluded) {
            hostExceptions.insert(rule.selector)
        }
        for suffix in suffixes {
            for rule in byHost[suffix] ?? [] where scopes.isDisjoint(with: rule.excluded) {
                if rule.exception { hostExceptions.insert(rule.selector) } else { hostHidden.insert(rule.selector) }
            }
        }
        if !hostExceptions.isEmpty { hostHidden.subtract(hostExceptions) }
        if !globalExceptions.isEmpty { hostHidden.subtract(globalExceptions) }

        var removedGlobal = Set<Int>()
        for suffix in suffixes {
            for idx in globalExcludedByHost[suffix] ?? [] where !removedGlobal.contains(idx) {
                guard let sets = globalExclusions[idx],
                      sets.allSatisfy({ !scopes.isDisjoint(with: $0) }),
                      !hostHidden.contains(globalSelectors[idx])
                else { continue }
                removedGlobal.insert(idx)
            }
        }
        for exc in hostExceptions {
            if let idx = Self.indexOf(exc, in: globalSelectors) {
                removedGlobal.insert(idx)
            }
        }

        var added: [(insertAt: Int, selector: String)] = []
        for sel in hostHidden {
            let idx = Self.lowerBound(sel, in: globalSelectors)
            if idx == globalSelectors.count || globalSelectors[idx] != sel {
                added.append((idx, sel))
            }
        }

        if removedGlobal.isEmpty && added.isEmpty { return globalBaseCSS }

        let removed = removedGlobal.sorted()
        added.sort { $0.insertAt < $1.insertAt || ($0.insertAt == $1.insertAt && $0.selector < $1.selector) }
        // Some utility styles force an ad slot back to display:block and reserve a fixed height.
        // Collapse only slots whose hide rule survived the user's cosmetic exceptions.
        var slots: [String] = []
        for (i, slot) in Self.collapsedSlots.enumerated() {
            let present: Bool
            if i < slotGlobalIndices.count, let idx = slotGlobalIndices[i] {
                present = !removedGlobal.contains(idx)
            } else {
                present = hostHidden.contains(slot)
            }
            if present { slots.append(slot) }
        }
        return spliceGlobalCSS(removed: removed, added: added, slots: slots)
    }

    private func spliceGlobalCSS(removed: [Int], added: [(insertAt: Int, selector: String)], slots: [String]) -> String {
        let build = { (base: UnsafeBufferPointer<UInt8>) -> String in
            var out: [UInt8] = []
            out.reserveCapacity(globalRulesByteCount + added.count * 64 + (slots.isEmpty ? 0 : 128))
            func appendRange(_ lo: Int, _ hi: Int) {
                guard lo < hi else { return }
                if !out.isEmpty { out.append(0x0A) }
                let start = globalRuleStarts[lo]
                let end = hi < globalSelectors.count ? globalRuleStarts[hi] - 1 : globalRulesByteCount
                out.append(contentsOf: base[start..<end])
            }
            func appendSelector(_ selector: String) {
                if !out.isEmpty { out.append(0x0A) }
                out.append(contentsOf: selector.utf8)
                out.append(contentsOf: Self.hideSuffixBytes)
            }
            var cursor = 0
            var rIdx = 0
            var aIdx = 0
            while rIdx < removed.count || aIdx < added.count {
                let nextRemove = rIdx < removed.count ? removed[rIdx] : Int.max
                let nextAdd = aIdx < added.count ? added[aIdx].insertAt : Int.max
                if nextAdd <= nextRemove {
                    appendRange(cursor, nextAdd)
                    cursor = nextAdd
                    appendSelector(added[aIdx].selector)
                    aIdx += 1
                } else {
                    appendRange(cursor, nextRemove)
                    cursor = nextRemove + 1
                    rIdx += 1
                }
            }
            appendRange(cursor, globalSelectors.count)
            if !slots.isEmpty {
                out.append(0x0A)
                for (j, slot) in slots.enumerated() {
                    if j > 0 { out.append(0x2C) }
                    out.append(contentsOf: slot.utf8)
                }
                out.append(contentsOf: Self.slotCollapseSuffixBytes)
            }
            return String(decoding: out, as: UTF8.self)
        }
        return globalBaseCSS.utf8.withContiguousStorageIfAvailable(build) ?? Array(globalBaseCSS.utf8).withUnsafeBufferPointer(build)
    }

    public static func read(_ text: String, address: String, fetched: Date) -> CachedBlocklist {
        var networkLines: [Substring] = []
        var requestRules: [String] = []
        var plainDomains = Set<String>()
        var lines: [String] = []
        var allowed = Set<String>()
        var ancestorsOfAllowed = Set<String>()
        // `!#if` blocks for a Chromium browser are read; the rest (uBlock Origin's own, AdGuard's, Safari's) not.
        let (active, conditionalSkips) = FilterConditions.active(text.split(whereSeparator: \.isNewline))
        var skipped = conditionalSkips
        for raw in active {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let hasHash = line.utf8.contains(0x23)
            if hasHash, parse(line) != nil {
                lines.append(line)
                continue
            }
            // Scriptlets and procedural hiding (#845) are kept with the hiding rules; which of them run is decided
            // when the lists are put together (ScriptletTable, ProceduralTable), by the list they came from.
            if hasHash, Scriptlets.parse(line) != nil || ProceduralHiding.parse(line, trusted: true) != nil {
                lines.append(line)
                continue
            }
            switch ParsedBlocklist.classify(line) {
            case .ignored, .comment:
                networkLines.append(raw)
            case .domains(let names, adblock: false):
                plainDomains.formUnion(names)
                networkLines.append(raw)
            default:
                if DesktopNetworkRules.parse(line) != nil || DesktopNetworkRules.disabledRule(line) != nil || PopupFilters.parse(line) != nil {
                    requestRules.append(line)
                } else {
                    skipped += 1
                }
                // Keep a conservative domain-only fallback for older engines and cold starts.
                if line.hasPrefix("@@||") {
                    let host = line.dropFirst(4).prefix { !"^/$|?*".contains($0) }
                    if let domain = ParsedBlocklist.domain(host) {
                        allowed.insert(domain)
                        ancestorsOfAllowed.formUnion(Self.suffixes(of: domain))
                    }
                } else if case .domains(_, adblock: true) = ParsedBlocklist.classify(line) {
                    let options = line.split(separator: "$", maxSplits: 1).dropFirst().first
                    if options == nil || options == "third-party" || options == "3p" { networkLines.append(raw) }
                }
            }
        }
        var parsed = ParsedBlocklist(text: networkLines.joined(separator: "\n"))
        if !allowed.isEmpty {
            parsed.domains.removeAll { host in
                ancestorsOfAllowed.contains(host) || !allowed.isDisjoint(with: Self.suffixes(of: host))
            }
        }
        parsed.skippedRules = skipped
        var cache = CachedBlocklist(url: address, list: parsed, fetched: fetched)
        if plainDomains != Set(parsed.domains) { cache.sourceHosts = plainDomains.sorted() }
        cache.hasNetworkSource = true
        cache.networkRules = requestRules
        cache.hidingRules = lines
        return cache
    }

    public static func readStandard(_ text: String, address: String, fetched: Date,
                                    youTube: Bool, popups: Bool) -> CachedBlocklist {
        var title: String?
        var hidingLines: [String] = []
        var popupLines: [String] = []
        let (active, _) = FilterConditions.active(text.split(whereSeparator: \.isNewline))
        for raw in active {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if title == nil, line.hasPrefix("!") || line.hasPrefix("#") {
                let body = line.drop(while: { $0 == "!" || $0 == "#" || $0 == " " })
                if body.lowercased().hasPrefix("title:") {
                    let name = body.dropFirst("title:".count).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { title = String(name.prefix(80)) }
                }
            }
            if line.hasPrefix("!") || line.hasPrefix("[") { continue }
            let hasHash = line.utf8.contains(UInt8(ascii: "#"))
            if youTube && hasHash && StandardYouTubeRules.isYouTubeOnly(line) {
                if parse(line) != nil || Scriptlets.parse(line) != nil || ProceduralHiding.parse(line, trusted: true) != nil {
                    hidingLines.append(line)
                    continue
                }
            }
            guard popups, line.utf8.contains(UInt8(ascii: "$")) else { continue }
            guard PopupFilters.parse(line) != nil || DesktopNetworkRules.disabledRule(line).flatMap(PopupFilters.parse) != nil else {
                continue
            }
            if hasHash, parse(line) != nil || Scriptlets.parse(line) != nil || ProceduralHiding.parse(line, trusted: true) != nil {
                continue
            }
            switch ParsedBlocklist.classify(line) {
            case .ignored, .comment, .domains(_, adblock: false):
                continue
            default:
                popupLines.append(line)
            }
        }
        return CachedBlocklist(
            url: address,
            title: title,
            fetched: fetched,
            domains: [],
            hidingRules: hidingLines,
            networkRules: popupLines,
            hasNetworkSource: true,
            isStandardSubset: true,
            sourceHosts: nil,
            skippedRules: 0
        )
    }
}
