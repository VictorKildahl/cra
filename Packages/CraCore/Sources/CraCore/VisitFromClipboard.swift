import Foundation

/// Visit from clipboard (Zen's, not in Arc): an empty ⌘T lists the link you copied as its first row, and Return opens
/// it. ⌥⌘V, its command row and ⌘ over New Tab (PasteAndGo) stay as they are.
///
/// Only a full address takes the row: one line that starts with http:// or https://, so a copied word, a file name
/// or a half address never pushes the recent tabs down. The row shows once per copy: opening it, or closing two bars
/// that listed it, spends that copy, and the bar lists as before until something new is copied. A copy is the
/// pasteboard's change count, which every copy raises and which reads without macOS's paste alert.
///
/// Since macOS 15.4 a read of the clipboard that the user didn't ask for raises macOS's paste alert, unless the user
/// allowed Cra always. Under that guard the bar never reads it on ⌘T: it asks macOS whether the copy is likely a web
/// address, which raises no alert, lists "Visit from clipboard" without the address, and reads it on Return, which the
/// user asked for. What Return reads may be no full address, as macOS calls `example.com` a web address: it opens as
/// Paste and Go opens it. With Cra allowed always the bar reads it as it opens, and the row shows the address, but
/// none for the page in front: a link copied from it (⇧⌘C) would open the page you are on. Under the guard that link
/// still lists, since its address is unknown before Return.
public struct VisitFromClipboard: Equatable, Sendable {
    /// What macOS lets Cra do with the clipboard (NSPasteboard.AccessBehavior).
    public enum Access: Equatable, Sendable {
        /// A read raises no alert: macOS before 15.4, the user allowed Cra always, or a test copy's own board.
        case allowed
        /// A read the user didn't ask for raises macOS's paste alert.
        case guarded
        /// The user denied Cra the clipboard: a read gets nothing.
        case denied
    }

    /// The row the bar lists.
    public enum Row: Equatable, Sendable {
        /// The link itself, read without an alert.
        case link(String)
        /// A copy macOS calls a web address, not read yet: Return reads it.
        case unread
    }

    /// What a pick on the row opens.
    public enum Opens: Equatable, Sendable {
        /// A full address: the link's page, as a typed address opens.
        case link(String)
        /// Text that is not a full address, read on Return under the guard (macOS calls `example.com` a web address):
        /// it opens as Paste and Go (⌥⌘V) opens the same text, an address or a search (PasteAndGo).
        case pasteAndGo(String)
    }

    /// What an empty ⌘T does about the copy on the clipboard now.
    public enum Listing: Equatable, Sendable {
        case none
        case row(Row)
        /// Under the guard, macOS not yet asked about this copy: ask it, then list again.
        case ask
    }

    /// The row's id among the bar's rows.
    public static let rowID = "visitFromClipboard"
    public static let title = "Visit from clipboard"
    /// Bars closed with the row listed, without it opened, before the copy is spent.
    public static let closesBeforeItGoes = 2
    /// More than this is not an address a person copied (PasteAndGo.line takes as much).
    public static let maxLength = 2048

    /// The copy this is about: the pasteboard's change count when the bar last looked.
    public private(set) var copy: Int?
    /// Bars that listed the row for this copy and closed without opening it.
    public private(set) var closes = 0
    /// Opened, or closed `closesBeforeItGoes` times: this copy lists no row again.
    public private(set) var spent = false
    /// macOS's answer for this copy under the guard, nil before it was asked.
    private var probable: Bool?

    public init() {}

    /// The clipboard's text as a full address, nil for anything else: one line, no space in it, http:// or https://
    /// and a host after it. Surrounding space and line ends go, as a copy from a page often brings them.
    public static func link(_ text: String?) -> String? {
        guard let text, text.utf16.count <= maxLength else { return nil }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !line.contains(where: \.isWhitespace) else { return nil }
        let lower = line.lowercased()
        guard let scheme = ["https://", "http://"].first(where: { lower.hasPrefix($0) }) else { return nil }
        let authority = line.dropFirst(scheme.count).prefix { !"/?#".contains($0) }
        let host = authority.split(separator: "@", omittingEmptySubsequences: false).last ?? ""
        guard let first = host.first, first != ":" else { return nil }
        return line
    }

    /// Whether the link is the address of the page in front, as after ⇧⌘C (Copy URL): no row for it, since it would open
    /// the page you are on. Compared as the bar compares rows (CommandBarDedupe.comparableURL: no `www.`, no trailing
    /// slash, the host in lower case) and without trackers, as Copy URL copies it (CleanURL.withoutTrackers).
    public static func isPage(_ link: String, _ pageInFront: String?) -> Bool {
        guard let pageInFront, !pageInFront.isEmpty else { return false }
        func page(_ url: String) -> String { CommandBarDedupe.comparableURL(CleanURL.withoutTrackers(url)) }
        return page(link) == page(pageInFront)
    }

    /// Whether listing the row reads the clipboard's text: only where that raises no alert.
    public static func readsWhenListing(_ access: Access) -> Bool { access == .allowed }

    /// What the row shows: the link with "Visit from clipboard" after it, as Arc's "Switch to Tab" sits after a tab;
    /// under the guard, "Visit from clipboard" alone, since the address isn't read before Return.
    public static func texts(_ row: Row) -> (title: String, trailing: String?) {
        switch row {
        case .link(let link): return (link, title)
        case .unread: return (title, nil)
        }
    }

    /// What an empty ⌘T lists for the copy on the clipboard (`copy`, its change count). `read` gets the clipboard's
    /// text and is called only where `access` lets Cra read without an alert. `pageInFront` is the address of the tab
    /// in front of the window, nil for none.
    public mutating func listing(copy: Int, hasText: Bool, access: Access, pageInFront: String? = nil,
                                 read: () -> String?) -> Listing {
        moveTo(copy)
        guard hasText, !spent else { return .none }
        switch access {
        case .denied:
            return .none
        case .allowed:
            guard let link = Self.link(read()), !Self.isPage(link, pageInFront) else { return .none }
            return .row(.link(link))
        case .guarded:
            switch probable {
            case nil: return .ask
            case true?: return .row(.unread)
            case false?: return .none
            }
        }
    }

    /// macOS answered whether `copy` is likely a web address. An answer for an older copy changes nothing.
    public mutating func answered(probableLink: Bool, copy: Int) {
        guard copy == self.copy else { return }
        probable = probableLink
    }

    /// A bar that listed the row for `copy` closed without opening it.
    public mutating func closed(copy: Int) {
        guard copy == self.copy, !spent else { return }
        closes += 1
        if closes >= Self.closesBeforeItGoes { spent = true }
    }

    /// Return, ⌘Return, ⌥Return or a click on the row listed for `copy`: what opens, nil when the clipboard held no
    /// text. The link listed is the one that opens; under the guard `read` gets the clipboard's text now, which macOS
    /// may ask the user about, since they asked for it. Either way the copy is spent: what it held never shows again.
    public mutating func opened(_ row: Row, copy: Int, read: () -> String?) -> Opens? {
        let opens: Opens?
        switch row {
        case .link(let listed): opens = .link(listed)
        case .unread: opens = Self.opens(read())
        }
        if copy == self.copy { spent = true }
        return opens
    }

    /// The text read on Return under the guard: a full address opens as the link; any other text opens as Paste and Go
    /// opens it (PasteAndGo.outcome), so `example.com` that macOS called a web address still goes somewhere; nil when the
    /// user didn't allow the paste, or the clipboard holds only space.
    public static func opens(_ text: String?) -> Opens? {
        if let link = link(text) { return .link(link) }
        guard case .open(let line) = PasteAndGo.outcome(typing: false, clipboard: text) else { return nil }
        return .pasteAndGo(line)
    }

    /// macOS answered after the bar listed its rows, and the row comes in on top: the selected row then. On the top row
    /// the new top row takes it, so Return opens the link; a lower row the pointer picked stays picked, one place down.
    /// Once the arrows moved the selection the rows hold (CommandBarRelist), and the row waits for the next ⌘T: nil.
    public static func selectionWhenRowComesIn(selected: Int, arrowed: Bool) -> Int? {
        if arrowed { return nil }
        return selected == 0 ? 0 : selected + 1
    }

    /// A new copy starts over: nothing counted, macOS not asked.
    private mutating func moveTo(_ copy: Int) {
        guard copy != self.copy else { return }
        self = VisitFromClipboard()
        self.copy = copy
    }
}
