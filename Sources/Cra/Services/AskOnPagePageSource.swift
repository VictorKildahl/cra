import Foundation

/// The page Ask on Page reads and finds quotes on, for one window's service: a browser window's tabs
/// (BrowserManager) or a Peek's one page (LittlePageAsk, #1097).
@MainActor
protocol AskOnPagePageSource: AnyObject {
    /// The page in front, when it can be asked about now.
    func askOnPageContext() -> AskOnPageContext?
    func isCurrentAskOnPage(_ context: AskOnPageContext) -> Bool
    /// The page's text for the model; nil once the page is no longer that context's.
    func askOnPageSnapshot(_ context: AskOnPageContext, completion: @escaping (AskOnPagePrompt.Page?) -> Void)
    /// Ends a quote's Find on Page, leaving an ordinary search alone.
    func clearAskOnPageQuote()
    @discardableResult
    func prepareFind(_ query: String, matchCase: Bool, purpose: AskOnPage.FindPurpose) -> AskOnPage.FindRequest?
    func findAskOnPageQuote(_ text: String, in context: AskOnPageContext, request: AskOnPage.FindRequest,
                            isCurrent: @escaping () -> Bool, completion: @escaping (Bool?) -> Void)
}
