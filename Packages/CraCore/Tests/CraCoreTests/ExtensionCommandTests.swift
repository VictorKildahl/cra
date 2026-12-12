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
}
