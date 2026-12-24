import Foundation

/// Reader (#1202): a page's article alone, as clean text in a readable column. The iPhone has had it
/// since Arc Search's Reader Mode; the Mac's goes beyond Arc, which never had one (Victor's call), and
/// works the way the iPhone's does: the page's script reads the article out, and a view of its own,
/// with scripts off, shows it over the page.
///
/// The page's side runs in the page (`script`, `probeScript`); this type keeps what they answer and
/// makes the reader's own page from it (`page(settings:)`). Both apps use the same scripts and page.
public struct ReaderArticle: Equatable, Sendable {
    public var title: String
    public var byline: String
    public var site: String
    /// The article's markup, reduced to text structure, links and pictures.
    public var html: String
    public var text: String

    public init(title: String, byline: String = "", site: String = "", html: String, text: String) {
        self.title = title
        self.byline = byline
        self.site = site
        self.html = html
        self.text = text
    }

    /// What `script` answers, as WebKit hands it over (an object of strings). Nothing without the
    /// article's text: there is nothing to read.
    public init?(fields: [String: Any]) {
        guard let text = fields["text"] as? String, let html = fields["html"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.init(title: fields["title"] as? String ?? "", byline: fields["byline"] as? String ?? "",
                  site: fields["site"] as? String ?? "", html: html, text: text)
    }

    /// The same answer as JSON text (`JSON.stringify` of it, as Chromium's evaluate returns it on the Mac).
    public init?(json: String) {
        guard let data = json.data(using: .utf8),
              let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.init(fields: fields)
    }

    /// How much paragraph text (`probeScript`'s answer, in characters) makes a page an article: the URL
    /// field offers Reader from there. A page with one or two blurbs (a home page, a search) doesn't.
    public static let articleScore = 600

    /// Whether a page whose probe answered `score` offers Reader (the URL field's button).
    public static func offersReader(score: Double?) -> Bool {
        guard let score, score.isFinite else { return false }
        return score >= Double(articleScore)
    }

    /// Finds the element holding the most paragraph text: the article, main or post body when there is
    /// one, else the div or section with the most paragraphs of its own. Leaves `best` and `bestScore`.
    /// Reads `textContent` after `checkVisibility` so probing avoids a full layout pass while skipping hidden blocks (including `display:none`, which `innerText` still counts).
    private static let findArticle = """
      const textLen = p => (p.checkVisibility && !p.checkVisibility({ visibilityProperty: true })) ? 0 : (p.querySelector('script, style, noscript') ? p.innerText.length : (p.textContent || '').trim().length);
      const paragraphs = el => [...el.querySelectorAll('p')].reduce((n, p) => n + Math.min(textLen(p), 600), 0);
      let best = null, bestScore = 0;
      if (document.getElementsByTagName('p').length) {
        for (const el of document.querySelectorAll('article, main, [role=main], [itemprop=articleBody], .post-content, .article-body, .entry-content, #content')) {
          const score = paragraphs(el);
          if (score > bestScore) { best = el; bestScore = score; }
        }
        if (!best || bestScore < 400) {
          for (const el of document.querySelectorAll('div, section')) {
            const own = [...el.children].filter(c => c.tagName === 'P').reduce((n, p) => n + textLen(p), 0);
            if (own > bestScore) { best = el; bestScore = own; }
          }
        }
      }
    """

    /// The article's paragraph text in characters, without copying anything: run after each page load
    /// to decide whether the URL field offers Reader (`offersReader(score:)`).
    public static let probeScript = """
    (() => {
    \(findArticle)
      return bestScore;
    })()
    """

    /// Reads the article out of the live page: the element holding the most paragraph text, without
    /// navigation, forms, scripts and the like. Answers title, byline, site, html and text.
    public static let script = """
    (() => {
    \(findArticle)
      best = best || document.body;
      const junk = 'script, style, noscript, iframe, form, nav, aside, footer, button, input, select, textarea, svg, video, audio, [aria-hidden=true], [role=navigation], [role=complementary], .ad, .ads, .advert, .advertisement, .share, .social, .related, .newsletter, .comments, .sidebar';
      const text = (() => { const copy = best.cloneNode(true); copy.querySelectorAll(junk).forEach(n => n.remove()); const holder = document.createElement('div'); holder.style.cssText = 'position:absolute;left:-99999px;width:600px'; holder.appendChild(copy); document.body.appendChild(holder); const t = copy.innerText; holder.remove(); return t; })();
      const root = best.cloneNode(true);
      root.querySelectorAll(junk).forEach(n => n.remove());
      const allowed = new Set(['P','H1','H2','H3','H4','H5','H6','UL','OL','LI','BLOCKQUOTE','PRE','CODE','EM','STRONG','B','I','U','A','IMG','FIGURE','FIGCAPTION','BR','HR','TABLE','THEAD','TBODY','TR','TD','TH','SUP','SUB']);
      const clean = node => {
        for (const child of [...node.children]) {
          clean(child);
          if (!allowed.has(child.tagName)) { child.replaceWith(...child.childNodes); continue; }
          const href = child.tagName === 'A' ? child.href : null;
          const src = child.tagName === 'IMG' ? (child.currentSrc || child.src) : null;
          const alt = child.tagName === 'IMG' ? child.alt : null;
          for (const a of [...child.attributes]) child.removeAttribute(a.name);
          if (href && /^https?:/.test(href)) child.setAttribute('href', href);
          if (src && /^https?:/.test(src)) { child.setAttribute('src', src); if (alt) child.setAttribute('alt', alt); }
          else if (child.tagName === 'IMG') child.remove();
        }
      };
      clean(root);
      const meta = name => (document.querySelector(`meta[property="${name}"], meta[name="${name}"]`) || {}).content || '';
      const heading = document.querySelector('h1');
      const title = meta('og:title') || (heading && heading.innerText) || document.title || '';
      // The reader page shows the title itself: the article's own heading with it would show it twice.
      const words = t => t.replace(/\\s+/g, ' ').trim().toLowerCase();
      for (const h of root.querySelectorAll('h1, h2')) { if (words(h.textContent) === words(title)) { h.remove(); break; } }
      return {
        title,
        byline: meta('author') || meta('article:author') || '',
        site: location.hostname.replace(/^www\\./, ''),
        html: root.innerHTML,
        text: text || ''
      };
    })()
    """

    /// `script`'s answer as JSON text, for a page world that hands back strings (Chromium's evaluate).
    public static let jsonScript = "JSON.stringify(\(script))"

    /// The id of the reader page's settings stylesheet, which `restyleScript` replaces in place.
    public static let settingsStyleID = "reader-settings"

    /// The article as a page of its own: no scripts (its content security policy lets nothing run or
    /// load but pictures), in `settings`' font, size, width and colours. `top` is the room above the
    /// title (the Mac keeps its Aa and close buttons there).
    public func page(settings: ReaderSettings = ReaderSettings(), top: Int = 28) -> String {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let meta = [byline, site].filter { !$0.isEmpty }.map(escape).joined(separator: " · ")
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data:; style-src 'unsafe-inline'">
        <title>\(escape(title))</title>
        <style>
        :root { color-scheme: light dark; }
        body { margin: 0; padding: \(top)px 22px 120px; font-size: var(--size); line-height: 1.62; font-family: var(--font); color: var(--ink); background: var(--ground); -webkit-text-size-adjust: 100%; }
        main { max-width: var(--width); margin: 0 auto; overflow-wrap: break-word; }
        h1.title { font-size: clamp(1.45em, 5vw, 1.9em); text-wrap: balance; letter-spacing: -0.025em; font-weight: 700; line-height: 1.2; margin: 0 0 10px; }
        .meta { font: 0.78em/1.45 -apple-system, system-ui, sans-serif; color: color-mix(in srgb, var(--dim), var(--ink) 35%); margin: 0 0 26px; }
        h1, h2, h3, h4 { line-height: 1.25; margin: 1.5em 0 0.5em; }
        h2 { font-size: 1.21em; } h3 { font-size: 1.05em; }
        p { margin: 0 0 1.05em; }
        a { color: var(--link); text-underline-offset: 0.16em; text-decoration-thickness: 0.06em; }
        a:hover { text-decoration-thickness: 0.12em; }
        ul, ol { padding-inline-start: 1.5em; }
        li + li { margin-top: 0.35em; }
        h1, h2, h3, h4 { text-wrap: balance; }
        img { max-width: 100%; height: auto; border-radius: 10px; margin: 0.4em 0; }
        figure { margin: 1.2em 0; } figcaption { font: 0.78em/1.45 -apple-system, system-ui, sans-serif; color: color-mix(in srgb, var(--dim), var(--ink) 35%); }
        blockquote { margin: 1.2em 0; padding-left: 16px; border-left: 3px solid var(--rule); color: var(--quote); }
        pre { overflow-x: auto; font: 0.74em ui-monospace, Menlo, monospace; background: var(--code); padding: 12px; border-radius: 10px; }
        table { border-collapse: collapse; display: block; overflow-x: auto; } td, th { border: 1px solid var(--cell); padding: 6px 9px; font-size: 0.84em; }
        </style>
        <style id="\(Self.settingsStyleID)">\(settings.css)</style>
        </head><body><main>
        <h1 class="title">\(escape(title))</h1>
        \(meta.isEmpty ? "" : "<p class=\"meta\">\(meta)</p>")
        \(html)
        </main></body></html>
        """
    }

    /// Puts `settings` into a reader page already showing, keeping where it is scrolled to: the app runs
    /// it in the reader's view (page scripts stay off; the app's own still run).
    public static func restyleScript(_ settings: ReaderSettings) -> String {
        let literal = (try? JSONSerialization.data(withJSONObject: [settings.css])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return """
        (() => {
          const style = document.getElementById('\(settingsStyleID)');
          if (!style) return false;
          // Anchor a character near the first visible line, even inside a long paragraph.
          const range = scrollY > 0 ? document.caretRangeFromPoint(innerWidth / 2, 32) : null;
          const top = range?.getBoundingClientRect().top;
          style.textContent = \(literal)[0];
          if (range) scrollBy(0, range.getBoundingClientRect().top - top);
          return true;
        })()
        """
    }
}

/// Reader's look (#1202), one set for the whole app (Victor's call; Compass keeps one per profile): the
/// font, its size, how wide the column is and the colours. Changed from the reader's Aa button, saved
/// in settings.json as four values of their own (AppSettings.reader).
public struct ReaderSettings: Equatable, Sendable {
    public enum Font: String, Codable, Sendable, CaseIterable {
        /// The system's serif (New York): the iPhone's Reader.
        case serif
        /// The system's sans serif (SF Pro).
        case sans

        public var title: String { self == .serif ? L10n.tr("Serif") : L10n.tr("Sans Serif") }
        var css: String { self == .serif ? "ui-serif, \"New York\", Georgia, serif" : "-apple-system, system-ui, \"Helvetica Neue\", sans-serif" }
    }

    public enum Width: String, Codable, Sendable, CaseIterable {
        case narrow, medium, wide

        public var title: String {
            switch self {
            case .narrow: L10n.tr("Narrow")
            case .medium: L10n.tr("Medium")
            case .wide: L10n.tr("Wide")
            }
        }
        /// The column's widest, in CSS pixels; the iPhone's Reader is `medium`'s 680.
        public var points: Int {
            switch self {
            case .narrow: 560
            case .medium: 680
            case .wide: 840
            }
        }
    }

    public enum Theme: String, Codable, Sendable, CaseIterable {
        /// Light or dark with the appearance the reader's view has (the app's).
        case automatic
        case light, sepia, dark

        public var title: String {
            switch self {
            case .automatic: L10n.tr("Automatic")
            case .light: L10n.tr("Light")
            case .sepia: L10n.tr("Sepia")
            case .dark: L10n.tr("Dark")
            }
        }
    }

    /// The colours of one theme, as CSS colours.
    public struct Colors: Equatable, Sendable {
        public var ground: String
        public var ink: String
        public var dim: String
        public var link: String
        public var rule: String
        public var quote: String
        public var code: String
        public var cell: String
    }

    /// The text sizes the Aa menu's smaller and larger buttons step through, in CSS pixels; the
    /// iPhone's Reader is 19.
    public static let sizes: [Double] = [14, 15, 17, 19, 21, 23, 26, 29, 32]
    public static let defaultSize: Double = 19

    public var font: Font
    public var size: Double
    public var width: Width
    public var theme: Theme

    public init(font: Font = .serif, size: Double = ReaderSettings.defaultSize, width: Width = .medium, theme: Theme = .automatic) {
        self.font = font
        self.size = size
        self.width = width
        self.theme = theme
    }

    /// The size the page uses: the nearest one the steps offer, so a hand-edited or synced value never
    /// makes the text unreadable.
    public var shownSize: Double {
        guard size.isFinite else { return Self.defaultSize }
        return Self.sizes.min { abs($0 - size) < abs($1 - size) } ?? Self.defaultSize
    }

    public var canShrink: Bool { shownSize > Self.sizes[0] }
    public var canGrow: Bool { shownSize < Self.sizes[Self.sizes.count - 1] }

    /// One step smaller, or as it is at the smallest.
    public func smaller() -> ReaderSettings {
        var s = self
        s.size = Self.sizes.last { $0 < shownSize } ?? shownSize
        return s
    }

    /// One step larger, or as it is at the largest.
    public func larger() -> ReaderSettings {
        var s = self
        s.size = Self.sizes.first { $0 > shownSize } ?? shownSize
        return s
    }

    public static let lightColors = Colors(ground: "#fbfaf8", ink: "#1c1c1e", dim: "#8a8a8e", link: "#3f6df5", rule: "#c9c6cf",
                                           quote: "#55545a", code: "rgba(0,0,0,0.05)", cell: "#d0d0d4")
    public static let sepiaColors = Colors(ground: "#f5ecd9", ink: "#433422", dim: "#8c7a62", link: "#9a5410", rule: "#d6c5a3",
                                           quote: "#6b5a44", code: "rgba(90,60,20,0.08)", cell: "#d6c5a3")
    public static let darkColors = Colors(ground: "#1c1c1e", ink: "#ececee", dim: "#98989e", link: "#7f9dff", rule: "#48484c",
                                          quote: "#b0b0b6", code: "rgba(255,255,255,0.08)", cell: "#48484c")

    /// The colours the page shows with the view's appearance dark or not: Automatic follows it, the
    /// others don't.
    public func colors(dark: Bool) -> Colors {
        switch theme {
        case .automatic: dark ? Self.darkColors : Self.lightColors
        case .light: Self.lightColors
        case .sepia: Self.sepiaColors
        case .dark: Self.darkColors
        }
    }

    /// The reader page's settings stylesheet: CSS variables the page's own rules read. Automatic
    /// switches with the view's appearance (prefers-color-scheme); a fixed theme also fixes the
    /// page's color-scheme, so its scroll bars match.
    public var css: String {
        func vars(_ c: Colors) -> String {
            "--ground: \(c.ground); --ink: \(c.ink); --dim: \(c.dim); --link: \(c.link); --rule: \(c.rule); "
                + "--quote: \(c.quote); --code: \(c.code); --cell: \(c.cell);"
        }
        let size = shownSize == shownSize.rounded() ? String(Int(shownSize)) : String(shownSize)
        let common = ":root { --font: \(font.css); --size: \(size)px; --width: \(width.points)px; "
        switch theme {
        case .automatic:
            return common + vars(Self.lightColors) + " }\n@media (prefers-color-scheme: dark) { :root { "
                + vars(Self.darkColors) + " } }"
        case .light, .sepia:
            return common + vars(colors(dark: false)) + " color-scheme: light; }"
        case .dark:
            return common + vars(Self.darkColors) + " color-scheme: dark; }"
        }
    }
}
