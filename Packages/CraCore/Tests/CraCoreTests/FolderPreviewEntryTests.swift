import CoreGraphics
import CraCore
import Foundation
import Testing

/// A Split View is one row in a closed folder's preview (discussion #2488).
struct FolderPreviewEntryTests {
    func pane(_ title: String, _ at: TimeInterval, unread: Bool = false) -> FolderPreviewEntry.Pane {
        .init(id: UUID(), title: title, url: "https://\(title.lowercased()).example/page", lastVisit: Date(timeIntervalSince1970: at), unread: unread)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2488"))
    func aSplitIsOneRowWithItsPanesInOrder() {
        let mail = pane("Mail", 50), docs = pane("Docs", 10), chat = pane("Chat", 90, unread: true), news = pane("News", 70)
        let split = FolderPreviewEntry.Split(id: UUID(), name: nil, focus: chat.id)
        let rows = FolderPreviewEntry.rows([(mail, nil), (docs, split), (chat, split), (news, nil)])
        #expect(rows.map(\.id) == [split.id, news.id, mail.id])
        #expect(rows.map(\.isSplit) == [true, false, false])
        #expect(rows[0].panes == [docs, chat])
        #expect(rows[0].titles == ["Docs", "Chat"])
        #expect(rows[0].tip == "Docs\nChat")
        // Used when its newest pane was, unread when any pane is, and a click shows the pane used last.
        #expect(rows[0].lastVisit == chat.lastVisit)
        #expect(rows[0].unread)
        #expect(rows[0].opens == chat.id)
        #expect(rows[1].titles == ["News"])
        #expect(rows[1].tip == "News")
        #expect(rows[1].opens == news.id)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2488"))
    func aNamedSplitReadsItsNameAndThreePanesTheirCount() {
        let a = pane("A", 3), b = pane("B", 2), c = pane("C", 1)
        let named = FolderPreviewEntry.rows([(a, .init(id: UUID(), name: "Work", focus: nil)), (b, .init(id: UUID(), name: nil, focus: nil))])
        #expect(named.map(\.titles) == [["A"], ["B"]])
        let work = FolderPreviewEntry.Split(id: UUID(), name: "Work", focus: UUID())
        let row = FolderPreviewEntry.rows([(a, work), (b, work)])[0]
        #expect(row.titles == ["Work"])
        #expect(row.tip == "Work\nA\nB")
        // The pane used last is gone: the first one.
        #expect(row.opens == a.id)
        let three = FolderPreviewEntry.Split(id: UUID(), name: "", focus: nil)
        #expect(FolderPreviewEntry.rows([(a, three), (b, three), (c, three)])[0].titles == ["3 Tabs"])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2488"))
    func theSearchFindsASplitByEitherPaneAndItsName() {
        let split = FolderPreviewEntry.Split(id: UUID(), name: "Work", focus: nil)
        let row = FolderPreviewEntry.rows([(pane("Docs", 1), split), (pane("Chat", 2), split)])[0]
        for query in ["", "docs", "CHAT", "chat docs", "work", "chat.example"] { #expect(row.matches(query), "\(query)") }
        #expect(!row.matches("chat mail"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2488"))
    func twoTitlesShareTheRowsWidth() {
        #expect(FolderPreviewEntry.widths(of: [40, 50], room: 160, gap: 10) == [40, 50])
        #expect(FolderPreviewEntry.widths(of: [400, 300], room: 160, gap: 10) == [75, 75])
        #expect(FolderPreviewEntry.widths(of: [400, 30], room: 160, gap: 10) == [120, 30])
        #expect(FolderPreviewEntry.widths(of: [400], room: 160, gap: 10) == [160])
        #expect(FolderPreviewEntry.widths(of: [], room: 160, gap: 10) == [])
    }

    /// Archive in a row's menu is a verb. It shared its key with the menu bar's Archive, a noun, so French, Russian and
    /// Turkish named the item "Archives", "Архив" and "Arşiv".
    @Test(arguments: [("fr", "Archiver"), ("ru", "Переместить в архив"), ("tr", "Arşivle")])
    func archiveInTheMenuIsAVerb(language: String, title: String) throws {
        let folder = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../resources/l10n").standardized
        let catalog = L10nCatalog.load(language: language, from: folder)
        try #require(catalog.language == language)
        L10n.using(catalog) {
            #expect(FolderPreviewEntry.archiveTitle == title)
            #expect(L10n.tr("Archive") != title)
        }
        #expect(FolderPreviewEntry.archiveTitle == "Archive")
    }
}
