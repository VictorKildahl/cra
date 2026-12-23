import Foundation

/// The Library's pages Cra has, in the order of Arc's rail (which also lists Easels and Boosts).
public enum LibraryPage: String, CaseIterable, Sendable {
    case media, downloads, easels, spaces, boosts, archive

    /// The page the Library comes back on after it was left on this one: Arc 1.177 swipes back into Media after
    /// Boosts (14 Dec 2026, Victor's Arc), and into any other page it was left on.
    public var remembered: LibraryPage { self == .boosts ? .media : self }

    public var title: String {
        switch self {
        case .media: L10n.tr("Media")
        case .downloads: L10n.tr("Downloads")
        case .easels: L10n.tr("Easels")
        case .spaces: L10n.tr("Spaces")
        case .boosts: L10n.tr("Boosts")
        case .archive: L10n.tr("Archived Tabs")
        }
    }
    public var symbol: String {
        switch self {
        case .media: "photo.on.rectangle"
        case .downloads: "arrow.down.circle"
        case .easels: "pencil.and.scribble"
        case .spaces: "square.on.square"
        case .boosts: "paintbrush.pointed"
        case .archive: "archivebox"
        }
    }
    /// Its icon on the rail (Cra's own drawing, moving as Arc's does).
    public var railIcon: LibraryRailIcon {
        switch self {
        case .media: .media
        case .downloads: .downloads
        case .easels: .easels
        case .spaces: .spaces
        case .boosts: .boosts
        case .archive: .archive
        }
    }
    public var searchPrompt: String {
        switch self {
        case .media: L10n.tr("Search Media…")
        case .downloads: L10n.tr("Search Downloads…")
        case .easels: L10n.tr("Search Easels…")
        case .boosts: L10n.tr("Search Boosts…")
        default: L10n.tr("Search Archive…")
        }
    }

    /// The pages a window's Library offers, in rail order. An incognito window's has only Media, Downloads and
    /// Easels, as Arc's does (#942): its spaces, Boosts and archive belong to the normal windows.
    public static func offered(incognito: Bool) -> [LibraryPage] {
        incognito ? [.media, .downloads, .easels] : allCases
    }

    /// The page a window shows when `page` is asked for: that one, or Downloads (the page a window starts on) when
    /// the window's Library doesn't offer it.
    public static func shown(_ page: LibraryPage, incognito: Bool) -> LibraryPage {
        offered(incognito: incognito).contains(page) ? page : .downloads
    }
}
