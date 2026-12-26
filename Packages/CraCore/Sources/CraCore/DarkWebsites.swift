import Foundation

/// Settings ▸ General ▸ Pages ▸ "Dark websites" (GitHub Discussion #751, asked for the iPhone and then the Mac; not in
/// Arc): while websites are shown dark, a page with no dark look of its own is drawn dark too, using Blink's
/// paint-time `DarkModeFilter` (Safari 27.3's Adaptive Dark Mode design: hue-preserving LAB color inversion,
/// image/icon histogram classification, SVG inversion, fingerprint-safe with no DOM/CSS mutation). Pages whose
/// `color-scheme` offers dark keep their own look, and `color-scheme: only light` opts out.
public enum DarkWebsites {
    /// Legacy per-profile pref used as a fallback on older prebuilt engines that lack the per-WebContents
    /// adaptive dark mode hook (`setAdaptiveDarkMode:everywhere:sites:lightSubdomainHosts:`).
    public static let pref = "webkit.webprefs.force_dark_mode_enabled"

    /// Whether Chromium darkens pages globally: the switch is on and websites are dark, from View ▸ Appearance's
    /// Dark or, on Automatic, the Mac's own Dark. Blink darkens even a page that sees `prefers-color-scheme: light`,
    /// so in light the pref has to be off, or every light page would turn dark.
    public static func darkens(enabled: Bool, appearance: WebsiteAppearance, macDark: Bool) -> Bool {
        enabled && appearance.pagesDark(macDark: macDark)
    }

    public static func json(_ on: Bool) -> String { on ? "true" : "false" }

    /// What Cra does to the profile's force-dark pref: sets it while it darkens, and otherwise puts it back to
    /// Chromium's default instead of writing false. That default is chrome://flags' "Auto Dark Mode for Web Contents"
    /// (#enable-force-dark); a false Cra saved over it overruled the flag, so pages stayed white (#1831).
    public enum PrefChange: Equatable, Sendable {
        case set(String)
        case reset
    }

    public static func prefChange(_ on: Bool) -> PrefChange { on ? .set(json(true)) : .reset }
}

/// Engine-level Adaptive Dark Mode policy (per-WebContents hook in `chrome_content_browser_client.cc`).
/// Mirrors `engine/chromium/cra/adaptive_dark_policy.h` so CraCore and Chromium make the exact same decision.
public enum AdaptiveDarkPolicy {
    public static let maxSites = 4096
    public static let maxHostBytes = 253

    public enum SiteChoice: Equatable, Sendable {
        case `default`
        case on
        case off
    }

    public enum ToggleSiteError: Error, Equatable, Sendable {
        case invalidSite
        case limitReached
    }

    public struct Plan: Equatable, Sendable {
        public var dark: Bool
        public var everywhere: Bool
        /// Exact lowercase host -> on/off override (capped at `maxSites`).
        public var sites: [String: Bool]
        /// Lowercase hosts whose subdomains (and the host itself) are kept light (from `lightWebsites`).
        public var lightSubdomainHosts: [String]

        public init(dark: Bool = false, everywhere: Bool = false, sites: [String: Bool] = [:], lightSubdomainHosts: [String] = []) {
            self.dark = dark
            self.everywhere = everywhere
            self.sites = sites
            self.lightSubdomainHosts = lightSubdomainHosts
        }

        /// Whether the engine should darken a page at `url` right now.
        public func adapts(url urlString: String) -> Bool {
            guard dark, let parsed = AdaptiveDarkPolicy.schemeAndHost(of: urlString),
                  AdaptiveDarkPolicy.coversScheme(parsed.scheme) else { return false }
            if !parsed.host.isEmpty {
                if let explicit = sites[parsed.host] { return explicit }
                if lightSubdomainHosts.contains(where: { parsed.host == $0 || parsed.host.hasSuffix("." + $0) }) {
                    return false
                }
            }
            return everywhere
        }
    }

    public static func coversScheme(_ scheme: String) -> Bool {
        let lower = scheme.lowercased()
        return lower == "http" || lower == "https" || lower == "file"
    }

    public static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= maxHostBytes else { return false }
        for scalar in host.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F { return false }
            switch scalar {
            case "/", "?", "#", "@", "\\": return false
            default: break
            }
        }
        return true
    }

    /// Exact lowercase host of an `http(s)` URL (IPv6 literals bracketed to match Chromium's `GURL::host()`),
    /// or `nil` for non-web schemes (`file://`, `chrome://`, `cra://`) or invalid hosts.
    public static func siteHost(of urlString: String) -> String? {
        guard let parsed = schemeAndHost(of: urlString),
              parsed.scheme == "http" || parsed.scheme == "https",
              isValidHost(parsed.host) else { return nil }
        return parsed.host
    }

    private static func schemeAndHost(of urlString: String) -> (scheme: String, host: String)? {
        // Use URL.host(percentEncoded: false) instead of URLComponents.host: on macOS Foundation,
        // URLComponents.host decodes Punycode to Unicode, diverging from Chromium's GURL::host().
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(), !scheme.isEmpty else { return nil }
        var host = (url.host(percentEncoded: false) ?? "").lowercased()
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        return (scheme, host)
    }

    private static func canonicalHost(_ rawHost: String) -> String? {
        let lower = rawHost.lowercased()
        guard isValidHost(lower) else { return nil }
        guard !lower.utf8.allSatisfy({ $0 < 0x80 }) else { return lower }
        guard !lower.contains(":"),
              let encoded = URL(string: "https://\(lower)")?.host(percentEncoded: false)?.lowercased(),
              isValidHost(encoded) else { return nil }
        return encoded
    }

    /// Normalizes a saved/synced host -> bool map: lowercases and Punycode-encodes keys, drops invalid hosts,
    /// and caps at `maxSites`. When mixed-case or Unicode variants share a host, the already-canonical key wins.
    public static func normalizedSites(_ raw: [String: Bool]) -> [String: Bool]? {
        var result: [String: Bool] = [:]
        // Sort so canonical lowercase ASCII keys are processed after mixed-case or Unicode variants
        // of the same host (overwriting them) with deterministic truncation if input exceeds `maxSites`.
        let entries = raw.compactMap { rawHost, enabled -> (key: String, canonical: String, enabled: Bool)? in
            guard let canonical = canonicalHost(rawHost) else { return nil }
            return (rawHost, canonical, enabled)
        }.sorted { lhs, rhs in
            if lhs.canonical != rhs.canonical { return lhs.canonical < rhs.canonical }
            let lhsIsCanonical = lhs.key == lhs.canonical
            let rhsIsCanonical = rhs.key == rhs.canonical
            if lhsIsCanonical != rhsIsCanonical { return !lhsIsCanonical }
            return lhs.key < rhs.key
        }
        for entry in entries {
            if result[entry.canonical] == nil && result.count >= maxSites { continue }
            result[entry.canonical] = entry.enabled
        }
        return result.isEmpty ? nil : result
    }
}

extension AppSettings {
    /// Sites kept light (#1452, asked on Discord, not in Arc): whether a page at `url` is on a site the list keeps light. Pages with no host never are.
    public func keepsLight(url: String) -> Bool {
        lightWebsites?.contains { $0.matches(url: url) } == true
    }

    /// What a page at `url` gets on older prebuilt engines without the per-WebContents hook: the stylesheet while
    /// Dark websites is on and its site is kept light, else nothing (an empty sheet, which takes back one put on before).
    public func keptLightCSS(url: String) -> String {
        darkenWebsites && keepsLight(url: url) ? KeptLightPage.css : ""
    }

    /// The per-site Adaptive Dark Mode choice for `url`, independent of the global switch.
    public func darkWebsiteSiteChoice(url: String) -> AdaptiveDarkPolicy.SiteChoice {
        guard let host = AdaptiveDarkPolicy.siteHost(of: url) else { return .default }
        if let explicit = adaptiveDarkSites.flatMap(AdaptiveDarkPolicy.normalizedSites)?[host] { return explicit ? .on : .off }
        if keepsLight(url: url) { return .off }
        return .default
    }

    /// Whether `url` is set to be darkened (when websites are in dark appearance).
    public func darkensSite(url: String) -> Bool {
        switch darkWebsiteSiteChoice(url: url) {
        case .on: true
        case .off: false
        case .default: darkenWebsites
        }
    }

    /// The complete Adaptive Dark Mode plan for the Chromium engine.
    public func adaptiveDarkPlan(macDark: Bool) -> AdaptiveDarkPolicy.Plan {
        let dark = websiteAppearance.pagesDark(macDark: macDark)
        var sites: [String: Bool] = [:]
        var lightSubdomains: [String] = []
        if let light = lightWebsites {
            for entry in light {
                guard let parsed = KeepActiveSite.parse(entry.host),
                      AdaptiveDarkPolicy.isValidHost(parsed.host) else { continue }
                let subdomains = parsed.includesSubdomains ?? entry.includesSubdomains
                if subdomains && !KeepActiveSite.isAddress(parsed.host) {
                    if !lightSubdomains.contains(parsed.host), lightSubdomains.count < AdaptiveDarkPolicy.maxSites {
                        lightSubdomains.append(parsed.host)
                    }
                } else if sites[parsed.host] != nil || sites.count < AdaptiveDarkPolicy.maxSites {
                    sites[parsed.host] = false
                }
            }
        }
        if let overrides = adaptiveDarkSites.flatMap(AdaptiveDarkPolicy.normalizedSites) {
            for (host, enabled) in overrides.sorted(by: { $0.key < $1.key }) {
                if sites[host] == nil && sites.count >= AdaptiveDarkPolicy.maxSites { continue }
                sites[host] = enabled
            }
        }
        lightSubdomains.sort()
        return AdaptiveDarkPolicy.Plan(dark: dark, everywhere: darkenWebsites, sites: sites, lightSubdomainHosts: lightSubdomains)
    }

    /// The Site Control Center's Dark Website row (#1452): on a site that is darkened, the site (without `www.`,
    /// with its subdomains) joins `lightWebsites`; on one kept light, every entry that keeps it so leaves. Pages
    /// with no web host change nothing. nil stays nil while the list is empty, so settings.json is as it was.
    public mutating func toggleDarkWebsite(url: String) {
        guard let host = AdaptiveDarkPolicy.siteHost(of: url) else { return }
        // The row flips what it shows: a site's own choice goes first, and the light list changes only if that wasn't
        // enough (a subdomain opted in under a site kept light goes light by losing its opt-in alone, #1529).
        // Read as while websites are dark, the only time the light list counts (#1452 toggles it with the switch off too).
        func darkWhileDark() -> Bool { darkWebsiteSiteChoice(url: url) != .off }
        let wasDark = darkWhileDark()
        if var overrides = adaptiveDarkSites.flatMap(AdaptiveDarkPolicy.normalizedSites),
           overrides.removeValue(forKey: host) != nil {
            adaptiveDarkSites = overrides.isEmpty ? nil : overrides
        }
        guard darkWhileDark() == wasDark else { return }
        var sites = lightWebsites ?? []
        if !wasDark {
            sites.removeAll { $0.matches(url: url) }
        } else {
            var site = host
            while site.hasSuffix(".") { site.removeLast() }
            guard !site.isEmpty else { return }
            if site.hasPrefix("www.") { site = String(site.dropFirst(4)) }
            sites.append(KeepActiveSite(host: site, includesSubdomains: true))
        }
        lightWebsites = sites.isEmpty ? nil : sites
    }

    /// Toggles Adaptive Dark Mode for `url`'s site across both global modes:
    /// - When global `darkenWebsites` is ON: delegates to `toggleDarkWebsite(url:)` (`lightWebsites`).
    /// - When global `darkenWebsites` is OFF: toggles an exact-host opt-in (`true`) in `adaptiveDarkSites`;
    ///   toggling back to default forgets the site (`nil` when empty).
    public mutating func toggleAdaptiveDarkWebsite(url: String) {
        if darkenWebsites {
            toggleDarkWebsite(url: url)
            return
        }
        guard let host = AdaptiveDarkPolicy.siteHost(of: url) else { return }
        var overrides = adaptiveDarkSites.flatMap(AdaptiveDarkPolicy.normalizedSites) ?? [:]
        if overrides[host] == true {
            overrides.removeValue(forKey: host)
        } else {
            guard overrides[host] != nil || overrides.count < AdaptiveDarkPolicy.maxSites else { return }
            overrides[host] = true
        }
        adaptiveDarkSites = overrides.isEmpty ? nil : overrides
    }
}
