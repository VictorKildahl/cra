import CraCore
import Foundation
import Testing

struct ExtensionTabWindowTests {
    /// A tab an extension opens off the record stays in incognito: the window it came from, else the incognito window in
    /// use last, else a new one; a tab on a normal profile goes to the normal window, as before (#1066).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1066"))
    func anOffTheRecordTabStaysInIncognito() {
        let a = UUID(), b = UUID(), normal = UUID()
        #expect(ExtensionTabWindow.place(offTheRecord: true, openerWindow: (b, true), incognitoWindows: [a, b]) == .incognito(b))
        #expect(ExtensionTabWindow.place(offTheRecord: true, openerWindow: (normal, false), incognitoWindows: [a, b]) == .incognito(a))
        #expect(ExtensionTabWindow.place(offTheRecord: true, openerWindow: nil, incognitoWindows: []) == .newIncognito)
        #expect(ExtensionTabWindow.place(offTheRecord: false, openerWindow: (b, true), incognitoWindows: [a, b]) == .normal,
                "a tab Chrome made on a normal profile goes to the normal window")
    }
}
