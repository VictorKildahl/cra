import Foundation

/// App Settings ▸ Dark Websites (Discussion #751, not in Arc Search; the Mac's is `DarkWebsites`): while the iPhone
/// is dark, a page with only a light look is drawn dark. WebKit has no force-dark of its own, so a script decides
/// from what the page shows and turns a light-only page's colours round with a filter, pictures and videos kept as
/// they are. A page with a dark look of its own keeps it: one that is already dark, one whose `color-scheme` offers
/// dark, and one that asks for `only light`.
public enum MobileDarkWebsites {
    /// The `<style>` the script adds while a page is drawn dark.
    public static let styleID = "cra-dark-websites"

    /// The message the script sends each time the page turns dark (`true`) or back (`false`), so the app can give
    /// the area around the page the page's new colour.
    public static let messageName = "craDark"

    /// Runs at document start in the main frame of every page while the setting is on. Defines
    /// `window.__craDarkWebsites` with `decide(facts)` (the rule, below), `check()`, `on()` and `off()`; run again on a
    /// page that has it, it turns it back on. The page is checked when its document is parsed, when it has loaded, a
    /// second after that (a page that draws itself from script), when it comes back from the back-forward cache and
    /// when the iPhone's appearance changes.
    ///
    /// `decide` takes what the page shows: `prefersDark` (the iPhone is dark), `schemes` (the root's `color-scheme`,
    /// or the `color-scheme` meta tag's), and `backgrounds`, the background colours from the element in the middle of
    /// the screen out to the root. The first that is mostly opaque is the page's: light means light-only. With none,
    /// the page shows WebKit's canvas, white for a page that doesn't offer dark.
    public static let script = """
    (() => {
      if (window.__craDarkWebsites) { window.__craDarkWebsites.on(); return; }
      const parse = c => {
        const s = String(c || '').trim().toLowerCase();
        if (!s || s === 'transparent') return null;
        let m = /^rgba?\\(([^)]*)\\)$/.exec(s);
        if (m) {
          const p = m[1].split(/[\\s,\\/]+/).filter(Boolean).map(parseFloat);
          if (p.length < 3) return null;
          return { r: p[0] / 255, g: p[1] / 255, b: p[2] / 255, a: p.length > 3 ? p[3] : 1 };
        }
        m = /^color\\(srgb([^)]*)\\)$/.exec(s);
        if (m) {
          const p = m[1].split(/[\\s\\/]+/).filter(Boolean).map(parseFloat);
          if (p.length < 3) return null;
          return { r: p[0], g: p[1], b: p[2], a: p.length > 3 ? p[3] : 1 };
        }
        return null;
      };
      const decide = f => {
        if (!f || !f.prefersDark) return false;
        const schemes = String(f.schemes || '').toLowerCase().split(/\\s+/);
        // A dark look of its own, or a page that asks to stay light.
        if (schemes.includes('dark') || schemes.includes('only')) return false;
        for (const c of f.backgrounds || []) {
          const rgb = parse(c);
          if (rgb && rgb.a >= 0.5) return 0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b >= 0.5;
        }
        return true;
      };
      const api = { decide, parse, enabled: true, dark: false };
      window.__craDarkWebsites = api;
      if (typeof document === 'undefined' || typeof matchMedia !== 'function') return;
      const query = matchMedia('(prefers-color-scheme: dark)');
      const css = 'html{filter:invert(1) hue-rotate(180deg)!important}'
        + 'img,video,canvas,iframe,embed,object,[style*="background-image"]{filter:invert(1) hue-rotate(180deg)!important}'
        + '[style*="background-image"] img,[style*="background-image"] video,[style*="background-image"] canvas{filter:none!important}';
      const facts = () => {
        const root = document.documentElement;
        if (!root) return null;
        let schemes = getComputedStyle(root).colorScheme || '';
        if (!schemes || schemes === 'normal') {
          const meta = document.querySelector('meta[name="color-scheme" i]');
          schemes = meta ? meta.content : '';
        }
        const backgrounds = [];
        let node = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
        if (!node || !root.contains(node)) node = document.body || root;
        for (; node && node.nodeType === 1; node = node.parentElement) backgrounds.push(getComputedStyle(node).backgroundColor);
        if (document.body && !backgrounds.length) backgrounds.push(getComputedStyle(document.body).backgroundColor);
        return { prefersDark: query.matches, schemes, backgrounds };
      };
      const show = dark => {
        let style = document.getElementById('\(styleID)');
        if (dark && !style) {
          style = document.createElement('style');
          style.id = '\(styleID)';
          style.textContent = css;
          (document.head || document.documentElement).appendChild(style);
        } else if (!dark && style) {
          style.remove();
        }
        if (api.dark !== dark) {
          api.dark = dark;
          try { window.webkit.messageHandlers.\(messageName).postMessage(dark); } catch (e) {}
        }
      };
      api.check = () => {
        if (!api.enabled) return show(false);
        const f = facts();
        if (f) show(decide(f));
      };
      api.on = () => { api.enabled = true; api.check(); };
      api.off = () => { api.enabled = false; show(false); };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', api.check, { once: true });
      else api.check();
      addEventListener('load', () => { api.check(); setTimeout(api.check, 1000); }, { once: true });
      addEventListener('pageshow', e => { if (e.persisted) api.check(); });
      if (query.addEventListener) query.addEventListener('change', api.check);
    })();
    """

    /// What a darkened page draws for one of its colours, `#RRGGBB`: the filter's `invert(1)` then
    /// `hue-rotate(180deg)` (the Filter Effects matrix, in sRGB). The bar and the status band read the page's colours
    /// from its style, which the filter doesn't change, and take them through this. White gives black and greys stay
    /// grey; nil for anything that isn't `#RRGGBB`.
    public static func drawn(hex: String) -> String? {
        guard let c = HexColor.components(hex) else { return nil }
        let r = 1 - c.r, g = 1 - c.g, b = 1 - c.b
        func byte(_ v: Double) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X",
                      byte(-0.574 * r + 1.430 * g + 0.144 * b),
                      byte(0.426 * r + 0.430 * g + 0.144 * b),
                      byte(0.426 * r + 1.430 * g - 0.856 * b))
    }

    /// Turns it off on the page showing, when the setting is switched off.
    public static let offScript = "window.__craDarkWebsites && window.__craDarkWebsites.off();"
}
