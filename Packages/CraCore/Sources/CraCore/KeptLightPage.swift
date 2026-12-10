import Foundation

/// Sites kept light (#1452, asked on Discord, not in Arc): while Dark websites is on, a page on a listed site is left
/// as the site draws it. Chromium's force dark is one pref per profile, so the page opts out itself: a stylesheet
/// Cra's world adopts gives its root `color-scheme: only light`, which Blink's auto dark mode leaves alone. In
/// `:where()`, so a site that sets its own `color-scheme` (a dark mode Blink never darkens anyway) keeps it.
/// AppSettings.keptLightCSS says which pages get it.
public enum KeptLightPage {
    public static let css = ":where(:root) { color-scheme: only light; }"

    /// The script that puts `css` on the page from Cra's world, under `window.__craKeptLight` there, so a second run
    /// on the same document replaces it and an empty `css` takes it off. A page whose `<meta name="color-scheme">`
    /// offers dark has a dark look of its own, which the stylesheet would turn light: it is dropped once the meta is
    /// read.
    public static func script(_ css: String) -> String {
        let literal = String(data: (try? JSONSerialization.data(withJSONObject: [css])) ?? Data("[\"\"]".utf8), encoding: .utf8) ?? "[\"\"]"
        return "(()=>{let s=window.__craKeptLight;if(!s){s=window.__craKeptLight=new CSSStyleSheet();"
            + "document.adoptedStyleSheets=[...document.adoptedStyleSheets,s];}const css=\(literal)[0];"
            + "const own=()=>/\\bdark\\b/i.test(document.querySelector('meta[name=\"color-scheme\" i]')?.content||'');"
            + "const set=()=>s.replaceSync(css&&!own()?css:'');set();"
            + "if(css&&document.readyState==='loading')document.addEventListener('DOMContentLoaded',set,{once:true});})()"
    }
}
