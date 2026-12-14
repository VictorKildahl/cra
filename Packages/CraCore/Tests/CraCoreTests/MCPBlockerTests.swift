import CraCore
import Foundation
import Testing

struct MCPBlockerTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1659"))
    func externalAppBlockerDictionaryRedactsDetailsAndID() {
        let blocker = MCPBlocker(kind: .externalApp, state: .blocked, scheme: "mailto:")
        let dict = blocker.dictionary
        #expect(dict["kind"] as? String == "external_app")
        #expect(dict["state"] as? String == "blocked")
        #expect(dict["scheme"] as? String == "mailto:")
        #expect(dict["id"] == nil)
        #expect(MCPBlocker.sanitizeScheme("MAILTO:secret@example.com?subject=pw") == "mailto:")
        #expect(MCPBlocker.sanitizeScheme("not a scheme") == nil)
    }
}
