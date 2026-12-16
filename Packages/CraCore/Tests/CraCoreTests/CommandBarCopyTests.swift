import CraCore
import Testing

/// ⇧⌘C with the command bar open copies the bar's address, as Arc does (#1758).
struct CommandBarCopyTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1758"))
    func typedTextCopiesTheAddressReturnOpens() {
        // Arc: "you" completed to youtube.com copies https://youtube.com/.
        #expect(CommandBarCopy.address(query: "you", page: "https://youtube.com") == "https://youtube.com/")
        #expect(CommandBarCopy.address(query: "github.com/victorkildahl", page: "https://github.com/victorkildahl")
            == "https://github.com/victorkildahl")
        #expect(CommandBarCopy.address(query: "cats", page: "https://www.google.com/search?q=cats")
            == "https://www.google.com/search?q=cats")
        #expect(CommandBarCopy.address(query: "news", page: "https://example.com/a?utm_source=x&id=2")
            == "https://example.com/a?id=2")
        #expect(CommandBarCopy.address(query: "localhost:3000", page: "http://localhost:3000") == "http://localhost:3000/")
        #expect(CommandBarCopy.address(query: "notes", page: "file:///Users/me/notes.txt") == "file:///Users/me/notes.txt")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1758"))
    func nothingTypedOrNoPageLeavesItToThePage() {
        #expect(CommandBarCopy.address(query: "", page: "https://example.com/") == nil)
        #expect(CommandBarCopy.address(query: "  ", page: "https://example.com/") == nil)
        #expect(CommandBarCopy.address(query: "split", page: nil) == nil)
        #expect(CommandBarCopy.address(query: "split", page: "") == nil)
    }
}
