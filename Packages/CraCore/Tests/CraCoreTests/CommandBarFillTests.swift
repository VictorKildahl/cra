import CraCore
import Testing

struct CommandBarFillTests {
    /// A highlighted row fills the field with its address as Arc's does: https:// kept, so it copies as a working link;
    /// http:// dropped, as measured on Arc 1.175 (#1074).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1074"))
    func httpsStaysAndHttpGoes() {
        #expect(CommandBarFill.address("https://github.com/VictorKildahl/cra") == "https://github.com/VictorKildahl/cra")
        #expect(CommandBarFill.address("https://www.example.com/a/") == "https://www.example.com/a/", "a path keeps its slash")
        #expect(CommandBarFill.address("https://github.com/") == "https://github.com", "a bare host loses its slash")
        #expect(CommandBarFill.address("http://127.0.0.1:18960/3.html") == "127.0.0.1:18960/3.html")
        #expect(CommandBarFill.address("http://www.example.com/") == "example.com", "as Cra filled http:// before")
    }
}
