import Foundation

/// A link that only downloads a file, opened in a Peek (#1756): the Peek comes up blank, the download starts, and
/// Arc then closes the Peek by itself. Cra left the blank card for the user to close. A Peek whose page has loaded
/// nothing yet closes as its download starts, and the download carries on; one showing a page stays, a download
/// from it is the page's.
public enum PeekDownload {
    /// `pageCommitted`: the Peek's page has committed a load (it shows something). `closing`: it is on its way out.
    public static func closesPeek(isPeek: Bool, closing: Bool, pageCommitted: Bool) -> Bool {
        isPeek && !closing && !pageCommitted
    }
}
