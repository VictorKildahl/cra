import Foundation

/// Settings ▸ General ▸ Pages ▸ "Dark websites" (GitHub Discussion #751, asked for the iPhone and then the Mac; not in
/// Arc): while websites are shown dark, a page with no dark look of its own is drawn dark too, as Chrome's Auto Dark
/// Mode for Web Contents does. It is Chromium's per-profile `webkit.webprefs.force_dark_mode_enabled`, which Blink
/// paints with: a page whose `color-scheme` offers dark (the meta tag or the root's CSS) keeps its own look, and
/// `color-scheme: only light` opts out.
public enum DarkWebsites {
    public static let pref = "webkit.webprefs.force_dark_mode_enabled"

    /// Whether Chromium darkens pages: the switch is on and websites are dark, from View ▸ Appearance's Dark or, on
    /// Automatic, the Mac's own Dark. Blink darkens even a page that sees `prefers-color-scheme: light`, so in light the
    /// pref has to be off, or every light page would turn dark.
    public static func darkens(enabled: Bool, appearance: WebsiteAppearance, macDark: Bool) -> Bool {
        enabled && appearance.pagesDark(macDark: macDark)
    }

    public static func json(_ on: Bool) -> String { on ? "true" : "false" }
}

extension AppSettings {
    /// Sites kept light (#1452, asked on Discord, not in Arc): whether a page at `url` is on a site the list keeps light. Pages with no host never are.
    public func keepsLight(url: String) -> Bool {
        lightWebsites?.contains { $0.matches(url: url) } == true
    }

    /// What a page at `url` gets: the stylesheet while Dark websites is on and its site is kept light, else nothing
    /// (an empty sheet, which takes back one put on before).
    public func keptLightCSS(url: String) -> String {
        darkenWebsites && keepsLight(url: url) ? KeptLightPage.css : ""
    }

    /// The Site Control Center's Dark Website row (#1452): on a site that is darkened, the site (without `www.`,
    /// with its subdomains) joins the list; on one kept light, every entry that keeps it so leaves. Pages with no
    /// web host change nothing. nil stays nil while the list is empty, so settings.json is as it was.
    public mutating func toggleDarkWebsite(url: String) {
        guard let host = AppSettings.filterHost(url) else { return }
        var sites = lightWebsites ?? []
        if keepsLight(url: url) {
            sites.removeAll { $0.matches(url: url) }
        } else {
            let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            sites.append(KeepActiveSite(host: site, includesSubdomains: true))
        }
        lightWebsites = sites.isEmpty ? nil : sites
    }
}
