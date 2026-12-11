import Foundation

/// Block Cookie Banners on the iPhone (Arc Search's, on by default). WebKit's content rules hide the consent managers'
/// containers (`MobileBlocklist.cookieBannerRulesJSON`) but can't change a page's own style, so a manager that locks
/// scrolling while it shows left the page stuck on its first screen with its banner gone: Sourcepoint sets
/// `html.sp-message-open` and keeps the page from scrolling, as on The Guardian (#1466). So pages also get the Mac's
/// stylesheet (`CookieBanners.css`, the banners hidden and scrolling given back), added by a script as the document
/// starts, while the site blocks cookie banners.
public enum MobileCookieBanners {
    /// Whether a page with these options (nil: shown without blockers) gets `script`.
    public static func addsStylesheet(_ options: MobileSiteOptions?) -> Bool {
        options?.blockCookieBanners == true
    }

    /// A user script, run at document start in every frame: puts `CookieBanners.css` in the document once.
    public static let script: String = {
        let css = (try? JSONSerialization.data(withJSONObject: CookieBanners.css, options: .fragmentsAllowed))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return """
        (() => {
          if (document.getElementById('cra-cookie-banners')) return;
          const style = document.createElement('style');
          style.id = 'cra-cookie-banners';
          style.textContent = \(css);
          (document.head || document.documentElement).appendChild(style);
        })();
        """
    }()
}
