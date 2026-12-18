import CraCore
import Testing

struct ImportSourceListTests {
    static let all = ["arc", "dia", "chrome", "brave", "edge", "opera", "operagx", "vivaldi", "chromium", "helium",
                      "yab", "ardia", "phi", "crest", "firefox", "zen", "safari", "bookmarks-file"]

    /// Victor, 7 Dec 2026: Arc, Dia, Zen and Safari first, then the biggest browsers, and the bookmarks file always last.
    static let expected = ["arc", "dia", "zen", "safari", "chrome", "edge", "firefox", "brave", "opera", "operagx", "vivaldi",
                           "chromium", "helium", "yab", "ardia", "phi", "crest", "bookmarks-file"]

    /// One fixed order, whatever this Mac has: what can't be imported stays in its place, dimmed.
    @Test func arcDiaZenSafariThenTheBiggestBrowsers() {
        #expect(ImportSourceList.ordered(Self.all) == Self.expected)
        #expect(ImportSourceList.ordered(Self.all.reversed()) == Self.expected, "Cra's own list order doesn't matter")
    }

    /// The bookmarks file came right after Safari, ahead of Chrome, on a Mac with only Arc (Victor, 7 Dec 2026).
    @Test func theBookmarksFileIsAlwaysLast() {
        #expect(ImportSourceList.ordered(Self.all).last == "bookmarks-file")
        #expect(ImportSourceList.ordered(["bookmarks-file", "newbrowser", "arc"]) == ["arc", "newbrowser", "bookmarks-file"],
                "a browser the order doesn't know yet goes after the known ones, still before the file")
    }

    /// What this Mac can import from comes first, in the same order, then the rest dimmed, the file last (#1917):
    /// Chrome alone sat in the fourth row, under the fade, and the list didn't look as if it scrolled.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1917"))
    func whatThisMacCanImportComesFirst() {
        let listed = ImportSourceList.ordered(Self.all, importable: ["chrome", "safari", "brave", "bookmarks-file"])
        #expect(Array(listed.prefix(3)) == ["safari", "chrome", "brave"])
        #expect(Array(listed.dropFirst(3).prefix(4)) == ["arc", "dia", "zen", "edge"], "the rest keep the order after them")
        #expect(listed.last == "bookmarks-file")
        #expect(Set(listed) == Set(Self.all))
        #expect(ImportSourceList.ordered(Self.all, importable: []) == Self.expected, "nothing to import: the plain order")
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
