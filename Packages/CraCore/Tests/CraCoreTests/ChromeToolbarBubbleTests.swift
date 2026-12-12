import CoreGraphics
import CraCore
import Testing

struct ChromeToolbarBubbleTests {

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"), arguments: ["permission.site wants to connect", "Save password?"])
    func theChooserAndThePasswordBubbleAreOnes(title: String) {
        #expect(ChromeToolbarBubble.isOne(className: "NativeWidgetMacNSWindow", styleMask: 0, title: title, parentIsPageHost: true, alpha: 1))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"), arguments: [
        // An extension's popup or the autofill suggestions under a field: no title.
        ("NativeWidgetMacNSWindow", UInt(0), "", true, 1.0),
        // An extension's popup Cra keeps transparent while it frames it under its button.
        ("NativeWidgetMacNSWindow", UInt(0), "Bitwarden", true, 0.0),
        // The Cast dialog: on Cra's own window, under Cra's button.
        ("NativeWidgetMacNSWindow", UInt(0), "Cast example.com", false, 1.0),
        // A window-modal dialog (the extension install prompt): ChromiumDialog places it.
        ("NativeWidgetMacNSWindow", UInt(1 << 0 | 1 << 15), "Add “Google Translate”?", true, 1.0),
        // Cra's own windows are never Chrome's.
        ("Cra.DialogPanel", UInt(0), "Save password?", true, 1.0),
    ])
    func othersAreNot(className: String, styleMask: UInt, title: String, parentIsPageHost: Bool, alpha: Double) {
        #expect(!ChromeToolbarBubble.isOne(className: className, styleMask: styleMask, title: title, parentIsPageHost: parentIsPageHost,
                                           alpha: alpha))
    }

    /// The report's MacBook (1512 × 982 pt) with a full-screen-wide window and the sidebar hidden: the page from
    /// x 8 to 1504, its top 31 pt under the screen's.
    static let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)
    static let page = CGRect(x: 8, y: 8, width: 1496, height: 910)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func centredOnThePageAtItsTop() {
        // Chrome put the 447 × 196 pt chooser 121 pt in from the left, over the page's buttons; Arc centres it.
        let f = ChromeToolbarBubble.frame(size: CGSize(width: 447, height: 196), page: Self.page, screen: Self.screen)
        #expect(f.midX == Self.page.midX)
        #expect(f.maxY == Self.page.maxY)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func centredOnThePageNotTheWindow() {
        // With the sidebar out, the page starts 300 pt in: the bubble is centred on the page, as Arc's.
        let page = CGRect(x: 300, y: 8, width: 1204, height: 910)
        #expect(ChromeToolbarBubble.frame(size: CGSize(width: 447, height: 196), page: page, screen: Self.screen).midX == page.midX)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func staysOnTheScreen() {
        // A page half off the screen's left edge, and one whose top is above the screen's.
        let left = CGRect(x: -1300, y: 8, width: 1496, height: 910)
        #expect(ChromeToolbarBubble.frame(size: CGSize(width: 447, height: 196), page: left, screen: Self.screen).minX == 0)
        let high = CGRect(x: 8, y: 400, width: 1496, height: 910)
        #expect(ChromeToolbarBubble.frame(size: CGSize(width: 447, height: 196), page: high, screen: Self.screen).maxY == 949)
    }
}
