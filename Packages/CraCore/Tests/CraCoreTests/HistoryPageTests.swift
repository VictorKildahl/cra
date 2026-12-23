import CraCore
import Testing

/// Archive ▸ View History (⌘Y) is Chromium's History page for the space's profile, as in Arc (#590).
/// Tests/Scenarios/view-history.scenario checks that the key binding opens it.
struct HistoryPageTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/590")) func isChromiumsHistoryNotTheArchive() {
        #expect(HistoryPage.url == "chrome://history")
        // The archive has its own row, View Archive…; typing "archive" finds that one.
        #expect(!HistoryPage.triggers.contains("archive"))
        #expect(!HistoryPage.triggers.contains("closed tabs"))
        #expect(HistoryPage.triggers.contains("history"))
    }

    /// An empty Little Window takes History itself, as in Arc; one with a page keeps it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320")) func anEmptyLittleWindowOpensHistoryItself() {
        for empty in [nil, "", "about:blank"] { #expect(HistoryPage.inLittleWindow(showing: empty) == .opens) }
        for history in ["chrome://history", "chrome://history/", "chrome://history/grouped"] {
            #expect(HistoryPage.inLittleWindow(showing: history) == .stays)
        }
        for page in ["https://example.com/", "https://example.com/?u=chrome://history", "chrome://history-clusters"] {
            #expect(HistoryPage.inLittleWindow(showing: page) == .browserWindow)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/590")) func keepsTheIDKeyBindingsSaved() {
        // keybindings.json stores overrides by id; renaming it would drop a shortcut someone set.
        #expect(HistoryPage.action == "viewArchive")
        // Arc's View History prefers websites (#2135).
        #expect(ShortcutPriority.defaultPriority(for: HistoryPage.action) == .preferWebsites)
    }
}
