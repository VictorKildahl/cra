import CraCore
import Testing

struct ImportSourceListTests {
    static let all = ["arc", "dia", "chrome", "brave", "edge", "opera", "operagx", "vivaldi", "chromium", "helium",
                      "yab", "ardia", "phi", "crest", "firefox", "zen", "safari", "bookmarks-file"]

    /// The browser step lists every browser Cra imports from, not only the ones on this Mac:
    /// those with data first, the rest after (Victor, 12 Nov 2026).
    @Test func listsEveryBrowserWithTheAvailableOnesFirst() {
        let list = ImportSourceList.ordered(Self.all, available: ["arc", "chrome", "firefox", "safari", "dia", "bookmarks-file"])
        #expect(list.count == Self.all.count)
        #expect(list == ["arc", "dia", "zen", "safari", "chrome", "firefox", "bookmarks-file",
                         "brave", "edge", "opera", "operagx", "vivaldi", "chromium", "helium", "yab", "ardia",
                         "phi", "crest"])
    }

    /// Arc, Dia, Zen and Safari lead the list, in that order, ahead of Helium, Ardia and Firefox that sat
    /// above Zen and Safari before (Victor, 7 Dec 2026). The bookmarks file stays last of what can be picked.
    @Test func arcDiaZenAndSafariLead() {
        let mac = ImportSourceList.ordered(Self.all, available: ["arc", "dia", "helium", "ardia", "firefox", "zen", "safari", "bookmarks-file"])
        #expect(mac == ["arc", "dia", "zen", "safari", "helium", "ardia", "firefox", "bookmarks-file",
                        "chrome", "brave", "edge", "opera", "operagx", "vivaldi", "chromium", "yab", "phi", "crest"])
        #expect(ImportSourceList.ordered(Self.all, available: []).prefix(4) == ["arc", "dia", "zen", "safari"])
    }

    /// The four lead even when Dia or Zen has nothing to bring over: they stay on top, dimmed. A new Mac with only Arc
    /// listed Arc, Safari, Chromium, Bookmarks and only then Dia and Zen (Victor, 7 Dec 2026, in the Arc import video).
    @Test func arcDiaZenAndSafariLeadEvenWhenDimmed() {
        let arcOnly = ImportSourceList.ordered(Self.all, available: ["arc", "chromium", "safari", "bookmarks-file"])
        #expect(arcOnly == ["arc", "dia", "zen", "safari", "chromium", "bookmarks-file",
                            "chrome", "brave", "edge", "opera", "operagx", "vivaldi", "helium", "yab", "ardia",
                            "phi", "crest", "firefox"])
    }

    static let arc = "company.thebrowser.Browser", dia = "company.thebrowser.dia", chrome = "com.google.Chrome", safari = "com.apple.Safari"
    static let fallbacks = [arc, dia, chrome, safari]
    static func neighbours(_ defaultBrowser: String?, _ installed: Set<String>) -> (left: String?, right: String?) {
        ImportSourceList.dockNeighbours(defaultBrowser: defaultBrowser, installed: installed,
                                        isCra: { $0.hasPrefix("dk.kildahl.cra") }, fallbacks: fallbacks)
    }

    /// With Cra already the default browser the Dock art showed Cra's tile twice, once as the
    /// default on the left (Victor, 12 Nov 2026). Another browser stands in for it.
    @Test func craIsNeverItsOwnNeighbour() {
        let n = Self.neighbours("dk.kildahl.cra", [Self.arc, Self.dia, Self.safari, "dk.kildahl.cra"])
        #expect(n.left == Self.dia)
        #expect(n.right == Self.arc)
        let take = Self.neighbours("dk.kildahl.cra", [Self.arc, Self.dia, "dk.kildahl.cra.take"])
        #expect(take.left == Self.dia && take.right == Self.arc)
    }

    /// The default browser lands on the left as before; Arc on the right, or Dia when Arc is the default.
    @Test func theDefaultBrowserStaysOnTheLeft() {
        let safari = Self.neighbours(Self.safari, [Self.arc, Self.dia, Self.safari])
        #expect(safari.left == Self.safari && safari.right == Self.arc)
        let arc = Self.neighbours(Self.arc, [Self.arc, Self.dia, Self.safari])
        #expect(arc.left == Self.arc && arc.right == Self.dia)
        let none = Self.neighbours(nil, [Self.safari])
        #expect(none.left == nil && none.right == Self.safari)
    }
}
