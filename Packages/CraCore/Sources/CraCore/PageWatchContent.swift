import Foundation

/// What a Notify Me check reads from the page it loaded unseen: Ask on Page's readable text (`AskOnPageContent`),
/// with the address the page ended at after redirects and the HTTP status it came with, so the app can tell a sign-in
/// or error page from the page being watched (`PageWatchPolicy.loadRefusal`), and the price and availability the page
/// states for machines (`PageWatchStructured`).
public enum PageWatchContent {
    /// A string, so a page runner that only answers strings can carry it: Ask on Page's object as JSON with `status`
    /// added (the navigation's `responseStatus`, 0 where the browser gives none), or "null" for a page that isn't HTML.
    /// `ld` is the text of the page's JSON-LD scripts and `meta` its product tags and microdata as [name, value], both
    /// bounded here and read by `PageWatchStructured`.
    public static let script = """
    JSON.stringify((() => {
      const page = \(AskOnPageContent.script);
      if (page) {
        const navigation = performance.getEntriesByType('navigation')[0];
        page.status = (navigation && navigation.responseStatus) || 0;
        page.ld = [];
        let size = 0;
        for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
          const text = script.textContent || '';
          if (page.ld.length >= \(maximumJSONLDScripts)) break;
          if (!text.trim() || size + text.length > \(maximumJSONLDUnits)) continue;
          page.ld.push(text);
          size += text.length;
        }
        page.meta = [];
        const add = (name, value) => {
          if (page.meta.length < \(maximumMeta) && typeof value === 'string' && value.trim()) page.meta.push([name, value.trim().slice(0, 200)]);
        };
        const names = new Set(\(metaNamesJSON));
        for (const tag of document.querySelectorAll('meta[property], meta[name]')) {
          const name = (tag.getAttribute('property') || tag.getAttribute('name') || '').toLowerCase();
          if (names.has(name)) add(name, tag.getAttribute('content'));
        }
        for (const node of document.querySelectorAll('[itemprop="price"], [itemprop="priceCurrency"], [itemprop="availability"]')) {
          add('itemprop:' + node.getAttribute('itemprop').toLowerCase(),
              node.getAttribute('content') || node.getAttribute('href') || node.textContent);
        }
      }
      return page;
    })())
    """

    static let maximumJSONLDScripts = 20
    /// UTF-16 units of JSON-LD in all: with the text's 16,384 and JSON's escaping, the answer stays under `maximumAnswerBytes`.
    static let maximumJSONLDUnits = 40_000
    static let maximumMeta = 40
    static let maximumAnswerBytes = 400_000
    static var metaNamesJSON: String {
        String(data: (try? JSONSerialization.data(withJSONObject: PageWatchStructured.metaNames)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
    }

    public struct Page: Equatable, Sendable {
        /// The document's address after redirects.
        public let url: String
        public let title: String
        public let text: String
        /// 0 when unknown.
        public let status: Int
        /// `PageWatchStructured`'s lines for the page: its stated price and availability, or none.
        public let structured: [String]

        public init(url: String, title: String, text: String, status: Int = 0, structured: [String] = []) {
            self.url = url
            self.title = title
            self.text = text
            self.status = status
            self.structured = structured
        }

        /// What the watch keeps and compares (`PageWatchDiff.lines(from:)`): the stated price and availability, then
        /// the text. They come first so a long page's cap never cuts them off.
        public var lines: [String] {
            PageWatchDiff.lines(from: (structured + [text]).joined(separator: "\n"))
        }
    }

    /// `script`'s answer read with Ask on Page's checks (HTML only, bounded, enough text), or nil.
    public static func page(_ answer: String?) -> Page? {
        guard let answer, answer.utf8.count <= maximumAnswerBytes,
              var value = (try? JSONSerialization.jsonObject(with: Data(answer.utf8))) as? [String: Any],
              let url = value["url"] as? String else { return nil }
        let jsonLD = ((value.removeValue(forKey: "ld") as? [Any]) ?? []).compactMap { $0 as? String }.prefix(maximumJSONLDScripts)
        let meta = ((value.removeValue(forKey: "meta") as? [Any]) ?? []).prefix(maximumMeta).compactMap { pair -> (name: String, value: String)? in
            guard let pair = pair as? [Any], pair.count == 2, let name = pair[0] as? String, let value = pair[1] as? String else { return nil }
            return (name, value)
        }
        // Ask on Page reads the evaluation as DevTools answers it; this hands it the same shape, without what it
        // doesn't know.
        guard let envelope = try? JSONSerialization.data(withJSONObject: ["result": ["value": value]]),
              let read = AskOnPageContent.page(evaluation: String(data: envelope, encoding: .utf8), expectedURL: url) else { return nil }
        let status = (value["status"] as? NSNumber)?.intValue ?? 0
        return Page(url: url, title: read.title, text: read.text, status: max(0, status),
                    structured: PageWatchStructured.lines(jsonLD: Array(jsonLD), meta: meta))
    }
}
