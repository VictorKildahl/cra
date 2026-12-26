import CoreGraphics
import Foundation

/// The menu a long press on a link opens. Arc Search's help centre ("How Do I Open Links in New
/// Tabs Using Arc Search?") names two of its rows: "Open in New Tab", and on iOS only "Open in
/// Background Tab", which leaves the page on screen and puts the link's tab in the tab row for
/// later (#572). The rest is from a screenshot of Arc Search's menu (#2269): a glass panel headed
/// by the link's address, then Open Link, Open in New Tab, Open in Background Tab, Copy Link and
/// Share Link, each with its symbol on the left, and the page left sharp behind it. "Open in
/// Incognito" is Victor's addition, in the word the search field uses for the mode, after the
/// background tab. "Download Linked File" is another, in Safari's words and place (discussion
/// #2670): a PDF opens as a page, so nothing else on the phone downloaded one.
public enum MobileLinkMenu {
    public enum Item: String, CaseIterable {
        case open, openInNewTab, openInBackgroundTab, openInIncognito, download, copyLink, share

        public var title: String {
            switch self {
            case .open: return L10n.tr("Open Link")
            case .openInNewTab: return L10n.tr("Open in New Tab")
            case .openInBackgroundTab: return L10n.tr("Open in Background Tab")
            case .openInIncognito: return L10n.tr("Open in Incognito")
            case .download: return L10n.tr("Download Linked File")
            case .copyLink: return L10n.tr("Copy Link")
            case .share: return L10n.tr("Share Link")
            }
        }

        /// The SF Symbol left of the title: Arc Search's compass, tab plus, tab with a plus
        /// badge, chain and paper plane (#2269); Cra's eyes for incognito, as the search field's, and
        /// Safari's arrow in a circle for the download, as the "Downloaded" note's.
        public var symbol: String {
            switch self {
            case .open: return "safari"
            case .openInNewTab: return "plus.square.on.square"
            case .openInBackgroundTab: return "square.badge.plus"
            case .openInIncognito: return "eyes"
            case .download: return "arrow.down.circle"
            case .copyLink: return "link"
            case .share: return "paperplane"
            }
        }
    }

    /// The rows for a link on a page. On an incognito page every tab a link opens is incognito
    /// already, so "Open in Incognito" is left out; its background tab waits in the private
    /// session (`MobileTabsDocument.addInBackground`). A link that isn't to a web address
    /// (`downloads`) has no file to fetch, so no download row.
    public static func items(incognito: Bool, downloads: Bool = true) -> [Item] {
        Item.allCases.filter { ($0 != .openInIncognito || !incognito) && ($0 != .download || downloads) }
    }

    /// Whether what `link` points to can be downloaded: a web address.
    public static func downloads(_ link: URL) -> Bool {
        ["http", "https"].contains(link.scheme?.lowercased() ?? "") && link.host?.isEmpty == false
    }

    /// The menu's header: the link's address as Arc Search writes it, without its scheme, a
    /// leading "www." or a lone trailing slash (`iana.org/help/example-domains`). An address
    /// that isn't a web one (data:, mailto:) is shown whole.
    public static func header(for address: String) -> String {
        guard let components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = components.host, !host.isEmpty else { return address }
        if host.lowercased().hasPrefix("www.") { host.removeFirst(4) }
        if let port = components.port { host += ":\(port)" }
        var path = components.percentEncodedPath
        if path == "/" { path = "" }
        let query = components.percentEncodedQuery.map { "?" + $0 } ?? ""
        let fragment = components.percentEncodedFragment.map { "#" + $0 } ?? ""
        return host + path + query + fragment
    }

    // MARK: Layout, measured on the screenshot (924 px across a 402 pt phone, 2.3 px a point)

    /// The panel's width and the radius of its corners.
    public static let width: CGFloat = 256
    public static let cornerRadius: CGFloat = 34
    /// The header's inset from the panel's left and top edges, and the gap under it.
    public static let headerInset = CGPoint(x: 28, y: 20)
    public static let headerGap: CGFloat = 12
    /// A row: at least 44 pt tall, the symbol centred 40 pt in, the title starting at 66 pt.
    public static let rowHeight: CGFloat = 44
    public static let symbolCenterX: CGFloat = 40
    public static let titleX: CGFloat = 66
    /// Below the last row.
    public static let bottomInset: CGFloat = 8
    /// The space kept between the panel and the screen's safe edges, and between it and the link.
    public static let screenMargin: CGFloat = 12
    public static let linkGap: CGFloat = 8

    /// Where the panel of `size` goes for a link at `link` (the press point when the link's own
    /// box wasn't found) inside `safe`, the window's safe area: under the link when it fits there,
    /// else over it, else as low as fits on screen, so it covers the page rather than leaving it;
    /// across, centred on the link and kept on screen.
    public static func frame(size: CGSize, link: CGRect, safe: CGRect) -> CGRect {
        let bounds = safe.insetBy(dx: screenMargin, dy: screenMargin)
        let below = link.maxY + linkGap
        let above = link.minY - linkGap - size.height
        let y: CGFloat
        if below + size.height <= bounds.maxY {
            y = below
        } else if above >= bounds.minY {
            y = above
        } else {
            y = max(bounds.minY, bounds.maxY - size.height)
        }
        let x = min(max(link.midX - size.width / 2, bounds.minX), max(bounds.minX, bounds.maxX - size.width))
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

/// Editing the page's address (#572): a tap on the address in the page menu opens the search
/// sheet with it, and what is typed then loads in the same tab. + still opens a new one.
public enum MobileAddressEdit {
    public enum Target: Equatable { case newTab, currentTab }

    /// What the field holds: the page's address, or the tab's while it hasn't loaded, or a
    /// Browse for Me page's question (it has no address of its own).
    public static func text(tabAddress: String, pageAddress: String?) -> String {
        if let request = MobileBrowseForMe.request(fromTabAddress: tabAddress) { return request.searchQuery }
        if let pageAddress, !pageAddress.isEmpty, pageAddress != "about:blank" { return pageAddress }
        return tabAddress == "about:blank" ? "" : tabAddress
    }

    /// Where a search from the sheet goes. A sheet switched to the other side of incognito than
    /// the tab it edits can't load there (a tab's private data store is fixed): a new tab.
    public static func target(editing: Bool, tabIsIncognito: Bool, sheetIsIncognito: Bool) -> Target {
        editing && tabIsIncognito == sheetIsIncognito ? .currentTab : .newTab
    }
}
