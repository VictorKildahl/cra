import CraCore
import Testing

struct ToolbarColorTests {
    /// A tab's toolbar colour: its page's report, else the colour the tab saved, else white, so a page
    /// coming back never flashes a white bar it didn't have (#84).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/84"), arguments: [
        // The page's own report wins over what the tab remembers.
        ("#602040", "#205060", "#602040" as String?),
        // Not reported yet (no live page, or a page still loading): the remembered colour.
        ("", "#205060", "#205060"),
        (nil, "#205060", "#205060"),
        ("none", "#205060", "#205060"),
        // Nothing known: white (since #1024 a dark canvas stands in: aDarkCanvasStandsInWhileNothingIsKnown).
        ("", nil, nil),
        (nil, nil, nil),
        (nil, "", nil),
        ("rgb(1, 2, 3)", "#12345", nil),
    ] as [(String?, String?, String?)])
    func reportedThenRememberedThenWhite(reported: String?, remembered: String?, bar: String?) {
        #expect(ToolbarColor.hex(reported: reported, remembered: remembered) == bar)
    }

    /// A deviation from Arc, asked for in #1024: a page Cra has never shown gets the page canvas's colour while it
    /// loads when that canvas is dark (websites dark), so a new tab on a dark Mac doesn't flash a white bar over the
    /// black canvas; a light canvas keeps Arc's white. The page's report and the tab's saved colour still come first.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1024"))
    func aDarkCanvasStandsInWhileNothingIsKnown() {
        #expect(ToolbarColor.hex(reported: nil, remembered: nil, canvas: "#000000") == "#000000")
        #expect(ToolbarColor.hex(reported: nil, remembered: nil, canvas: "#FFFFFF") == nil, "a light canvas: Arc's white")
        #expect(ToolbarColor.hex(reported: "", remembered: "#205060", canvas: "#000000") == "#205060")
        #expect(ToolbarColor.hex(reported: "#602040", remembered: nil, canvas: "#000000") == "#602040")
        #expect(ToolbarColor.hex(reported: nil, remembered: nil, canvas: "") == nil)
    }
}

/// The page toolbar's rule under a light page (#2250, Victor 21 Dec): Arc draws a 1 pt line at 5 % black there,
/// measured at 2× by Risengan; a dark page's bar has none.
struct ToolbarCardRuleTests {
    @Test func aLightPagesBarHasArcsFivePercentRule() {
        #expect(ToolbarColor.cardRule(light: true) == ToolbarColor.Fill(white: 0, alpha: 0.05))
        #expect(ToolbarColor.cardRule(light: false) == nil)
    }
}
