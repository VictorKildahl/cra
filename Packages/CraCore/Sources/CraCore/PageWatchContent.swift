import Foundation

/// What a Notify Me check reads from the page it loaded unseen: Ask on Page's readable text (`AskOnPageContent`),
/// with the address the page ended at after redirects and the HTTP status it came with, so the app can tell a sign-in
/// or error page from the page being watched (`PageWatchPolicy.loadRefusal`).
public enum PageWatchContent {
    /// A string, so a page runner that only answers strings can carry it: Ask on Page's object as JSON with `status`
    /// added (the navigation's `responseStatus`, 0 where the browser gives none), or "null" for a page that isn't HTML.
    public static let script = """
    JSON.stringify((() => {
      const page = \(AskOnPageContent.script);
      if (page) {
        const navigation = performance.getEntriesByType('navigation')[0];
        page.status = (navigation && navigation.responseStatus) || 0;
      }
      return page;
    })())
    """

    public struct Page: Equatable, Sendable {
        /// The document's address after redirects.
        public let url: String
        public let title: String
        public let text: String
        /// 0 when unknown.
        public let status: Int

        public init(url: String, title: String, text: String, status: Int = 0) {
            self.url = url
            self.title = title
            self.text = text
            self.status = status
        }
    }

    /// `script`'s answer read with Ask on Page's checks (HTML only, bounded, enough text), or nil.
    public static func page(_ answer: String?) -> Page? {
        guard let answer, answer.utf8.count <= 300_000,
              let value = (try? JSONSerialization.jsonObject(with: Data(answer.utf8))) as? [String: Any],
              let url = value["url"] as? String,
              // Ask on Page reads the evaluation as DevTools answers it; this hands it the same shape.
              let envelope = try? JSONSerialization.data(withJSONObject: ["result": ["value": value]]),
              let read = AskOnPageContent.page(evaluation: String(data: envelope, encoding: .utf8), expectedURL: url) else { return nil }
        let status = (value["status"] as? NSNumber)?.intValue ?? 0
        return Page(url: url, title: read.title, text: read.text, status: max(0, status))
    }
}
