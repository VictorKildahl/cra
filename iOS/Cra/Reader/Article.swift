import CraCore
import UIKit
import WebKit

/// A page's article: what Reader shows and what Summarize reads. CraCore's `ReaderArticle`, whose script
/// and page the Mac's Reader shares (#1202).
typealias Article = ReaderArticle

extension ReaderArticle {
    /// Reads the article out of a live page (`ReaderArticle.script`); nil when it has no text.
    static func extract(from webView: WKWebView, done: @escaping (Article?) -> Void) {
        webView.evaluateJavaScript(script) { value, _ in
            done((value as? [String: Any]).flatMap(Article.init(fields:)))
        }
    }
}

/// Reader: the article alone, over its page. Scripts are off in here; a tapped link leaves
/// Reader and goes to the link in the tab.
final class ReaderView: UIView, WKNavigationDelegate {
    private let webView: WKWebView
    var onLink: ((URL) -> Void)?

    init(article: Article) {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        backgroundColor = Palette.dynamic(light: Palette.rgb(0xfbfaf8), dark: Palette.rgb(0x1c1c1e))
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.navigationDelegate = self
        webView.accessibilityIdentifier = "reader"
        addSubview(webView)
        webView.loadHTMLString(article.page(), baseURL: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        webView.frame = bounds
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            onLink?(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
    }
}
