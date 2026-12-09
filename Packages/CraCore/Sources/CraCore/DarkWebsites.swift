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
