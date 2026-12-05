import CraCore
import Foundation
import Testing

/// What a Notify Me check reads from its unseen page: Ask on Page's readable text, the address after redirects and
/// the status.
struct PageWatchContentTests {
    let text = "Kettle\nPrice: $120\nIn stock, ships tomorrow from our warehouse."

    func answer(_ fields: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: fields), encoding: .utf8)!
    }

    func page(url: String = "https://shop.example.com/kettle", status: Any? = 200, contentType: String = "text/html",
              text: String? = nil) -> [String: Any] {
        var p: [String: Any] = ["url": url, "title": "Kettle", "text": text ?? self.text, "contentType": contentType, "truncated": false]
        if let status { p["status"] = status }
        return p
    }

    @Test func theScriptIsAskOnPagesReadingAsAString() {
        #expect(PageWatchContent.script.hasPrefix("JSON.stringify("))
        #expect(PageWatchContent.script.contains(AskOnPageContent.script))
        #expect(PageWatchContent.script.contains("responseStatus"))
    }

    @Test func aPageReadsWithItsAddressAndStatus() throws {
        let read = try #require(PageWatchContent.page(answer(page(url: "https://shop.example.com/kettle?ref=1", status: 203))))
        #expect(read == PageWatchContent.Page(url: "https://shop.example.com/kettle?ref=1", title: "Kettle", text: text, status: 203))
        #expect(PageWatchContent.page(answer(page(status: nil)))?.status == 0, "a browser without responseStatus")
    }

    /// Ask on Page's checks hold: HTML with enough text, by value, nothing else.
    @Test func whatAskOnPageWouldNotReadIsNoPage() {
        #expect(PageWatchContent.page(nil) == nil)
        #expect(PageWatchContent.page("null") == nil)
        #expect(PageWatchContent.page("not json") == nil)
        #expect(PageWatchContent.page(answer(page(contentType: "application/pdf"))) == nil)
        #expect(PageWatchContent.page(answer(page(text: "Too short"))) == nil)
        #expect(PageWatchContent.page(answer(page(url: "chrome-error://chromewebdata/"))) == nil)
        #expect(PageWatchContent.page(String(repeating: " ", count: 300_001)) == nil)
    }
}
