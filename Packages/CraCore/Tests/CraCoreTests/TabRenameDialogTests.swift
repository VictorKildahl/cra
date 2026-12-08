import CraCore
import Testing

struct TabRenameDialogTests {
    /// GitHub #1372: Rename… on a favorite did nothing, as its tile has no name field. Arc asks in its Rename Tab… card.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1372"))
    func aFavoriteIsRenamedInArcsDialog() {
        #expect(TabRenameDialog.asks(isFavorite: true))
        #expect(!TabRenameDialog.asks(isFavorite: false), "a row renames in place")
        #expect(TabRenameDialog.title == "Rename Tab…")
        #expect(TabRenameDialog.actions.map(\.title) == ["Rename", "Cancel"])
    }

    /// What Rename saves: a new name, trimmed; nothing for the name it opened on; the page's title again for an empty field.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1372"))
    func renameSavesOnlyANewName() {
        #expect(TabRenameDialog.outcome("  Mail  ", shown: "Inbox (3) - Gmail", hasOwnName: false) == .rename("Mail"))
        #expect(TabRenameDialog.outcome("Inbox (3) - Gmail", shown: "Inbox (3) - Gmail", hasOwnName: false) == .keep)
        #expect(TabRenameDialog.outcome("Mail", shown: "Mail", hasOwnName: true) == .keep)
        #expect(TabRenameDialog.outcome("  ", shown: "Mail", hasOwnName: true) == .rename(nil))
        #expect(TabRenameDialog.outcome("", shown: "Inbox", hasOwnName: false) == .keep)
    }
}
