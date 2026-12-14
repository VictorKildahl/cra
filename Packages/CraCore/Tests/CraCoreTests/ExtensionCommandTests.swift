import CraCore
import Testing

struct ExtensionCommandTests {
    /// ⌘T lists the page profile's extensions as Arc's "Extension: <name>", and Return runs that extension (#1580).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1580")) func rowsForTurnedOnExtensions() {
        let items = [ExtensionCommand.Item(extensionID: "eimadpbcbfnmbkopoojfekhnkhdbieeh", name: "Dark Reader", enabled: true),
                     .init(extensionID: "off", name: "Turned Off", enabled: false),
                     .init(extensionID: "eimadpbcbfnmbkopoojfekhnkhdbieeh", name: "Dark Reader", enabled: true),
                     .init(extensionID: "nameless", name: "  ", enabled: true)]
        #expect(ExtensionCommand.offered(items).map(\.extensionID) == ["eimadpbcbfnmbkopoojfekhnkhdbieeh"])
        #expect(ExtensionCommand.title(name: "Dark Reader") == "Extension: Dark Reader")
        #expect(ExtensionCommand.triggers(name: "Dark Reader") == ["dark reader"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1580")) func commandIDRoundTrips() {
        let id = ExtensionCommand.commandID("abc")
        #expect(ExtensionCommand.extensionID(commandID: id) == "abc")
        #expect(ExtensionCommand.extensionID(commandID: "newTab") == nil)
        #expect(ExtensionCommand.extensionID(commandID: "extension:") == nil)
    }

    /// "dark" names Dark Reader as "Dark Websites" names its command: the start of its name, 80, not 68 for a later word
    /// of "Extension: Dark Reader", which left it under the commands named Dark… and the search suggestions, out of the
    /// rows the bar shows; only "dark r" brought it up (#1580, mareszhar).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1580")) func theStartOfItsNameNamesTheRowAsACommandsDoes() {
        #expect(ExtensionCommand.score(query: "dark", name: "Dark Reader") == 80)
        #expect(ExtensionCommand.score(query: "dark r", name: "Dark Reader") == 80)
        #expect(ExtensionCommand.score(query: "ext", name: "Dark Reader") == 80, "the start of the title, as before")
        #expect(ExtensionCommand.score(query: "reader", name: "Dark Reader") == 68, "a later word")
        #expect(ExtensionCommand.score(query: "ark", name: "Dark Reader") == 50)
        #expect(ExtensionCommand.score(query: "zzz", name: "Dark Reader") == 0)
        // "cra" starts the fixture's name and is a later word of "Share Cra", "Quit Cra"…: the extension comes first.
        #expect(ExtensionCommand.score(query: "cra", name: "Cra Popup Context Fixture") > 68)
    }
}
