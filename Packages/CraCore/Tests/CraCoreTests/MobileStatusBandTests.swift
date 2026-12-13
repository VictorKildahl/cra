import CraCore
import Testing

/// The band behind the status bar over a page (#657).
struct MobileStatusBandTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1617"))
    func theSummaryKeepsTheAppsOwnStatusBarText() {
        for fill in ["#FFFFFF", "#000000", nil] {
            #expect(MobileStatusBand.lightText(drawerFromBar: false, pageBehind: true, fill: fill,
                                               summaryShown: true) == nil)
        }
        #expect(MobileStatusBand.lightText(drawerFromBar: true, pageBehind: true, fill: "#FFFFFF",
                                           summaryShown: true) == nil)
    }

    /// An incognito tab's band is the incognito bar's dark whatever the page, so its white status bar text and its
    /// "Incognito" read on it.
    @Test func anIncognitoTabsBandIsTheIncognitoBarsDark() {
        let fill = MobileStatusBand.fill(themeColor: "#FFFFFF", underPage: "#FFFFFF", incognito: true)
        #expect(fill == MobileStatusBand.incognitoFill)
        #expect(MobileStatusBand.fill(themeColor: nil, underPage: nil, incognito: true) == MobileStatusBand.incognitoFill)
        #expect(fill.map(MobileStatusBand.lightContent(fill:)) == true)
        #expect(MobileStatusBand.height(safeTop: 62, incognito: false) == 62)
        #expect(MobileStatusBand.height(safeTop: 62, incognito: true) == 84, "room for its word under the safe area")
        #expect(MobileStatusBand.incognitoLabelRise == 13, "the word in the strip under the safe area, a little high")
    }

    /// The page's theme-color, else its own background; the status bar's text reads on it; it is there
    /// only over a page shown full size.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/657"))
    func theBandTakesThePagesColour() {
        #expect(MobileStatusBand.fill(themeColor: "#7F6BAB", underPage: "#FFFFFF") == "#7F6BAB")
        #expect(MobileStatusBand.fill(themeColor: nil, underPage: "#1C1C1E") == "#1C1C1E")
        #expect(MobileStatusBand.fill(themeColor: nil, underPage: nil) == nil)
        #expect(MobileStatusBand.lightContent(fill: "#1C1C1E"))
        #expect(MobileStatusBand.lightContent(fill: "#5B3E96"))
        #expect(!MobileStatusBand.lightContent(fill: "#FFFFFF"))
        #expect(!MobileStatusBand.lightContent(fill: "#F8D558"))
        #expect(MobileStatusBand.shown(hasPage: true, switching: false))
        #expect(!MobileStatusBand.shown(hasPage: false, switching: false))
        #expect(!MobileStatusBand.shown(hasPage: true, switching: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1619"))
    func theBandTakesTheBrowseLoadersColour() {
        let light = MobileStatusBand.fill(themeColor: "#000000", underPage: "#000000", over: "#FFFFFF")
        let dark = MobileStatusBand.fill(themeColor: "#FFFFFF", underPage: "#FFFFFF", over: "#16151C")
        #expect(light == "#FFFFFF")
        #expect(dark == "#16151C")
        #expect(light.map(MobileStatusBand.lightContent(fill:)) == false)
        #expect(dark.map(MobileStatusBand.lightContent(fill:)) == true)
        #expect(MobileStatusBand.fill(themeColor: "#000000", underPage: "#000000", incognito: true, over: "#FFFFFF")
                == MobileStatusBand.incognitoFill)
        #expect(MobileStatusBand.fill(themeColor: "#000000", underPage: "#FFFFFF", over: nil) == "#000000")
        #expect(MobileStatusBand.fill(themeColor: nil, underPage: "#FFFFFF", over: nil) == "#FFFFFF")
    }

    /// A tab's band in the row or a swipe: its page's colour once it has loaded, its picture's
    /// top before then, and whichever there is when the other is missing.
    @Test func aTabsBandComesFromItsPageOnceLoaded() {
        #expect(MobileStatusBand.tabFill(pageFill: "#7F6BAB", pictureTop: "#FFFFFF", loaded: true) == "#7F6BAB")
        #expect(MobileStatusBand.tabFill(pageFill: "#000000", pictureTop: "#7F6BAB", loaded: false) == "#7F6BAB")
        #expect(MobileStatusBand.tabFill(pageFill: nil, pictureTop: "#7F6BAB", loaded: true) == "#7F6BAB")
        #expect(MobileStatusBand.tabFill(pageFill: "#7F6BAB", pictureTop: nil, loaded: false) == "#7F6BAB")
        #expect(MobileStatusBand.tabFill(pageFill: nil, pictureTop: nil, loaded: false) == nil)
    }

    /// No band over a new page from the search sheet while it draws under its cover: it took WebKit's
    /// white before the page had a colour, a white strip under the Dynamic Island as the screen went black.
    @Test func noBandOverAPageStillDrawingUnderItsCover() {
        #expect(!MobileStatusBand.shown(hasPage: true, switching: false, covered: true))
        #expect(MobileStatusBand.shown(hasPage: true, switching: false, covered: false))
    }

    /// The new tab drawer grown out of the bar pushes the page back onto black: white text over it, even over a
    /// light page. On the home screen there is no page behind the drawer, only the light (or dark) home: the text
    /// is the app's own, not white on the light first-run home.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1189"))
    func theDrawerOverTheHomeScreenKeepsTheAppsOwnStatusBarText() {
        #expect(MobileStatusBand.lightText(drawerFromBar: true, pageBehind: true, fill: "#FFFFFF") == true)
        #expect(MobileStatusBand.lightText(drawerFromBar: true, pageBehind: true, fill: nil) == true)
        #expect(MobileStatusBand.lightText(drawerFromBar: true, pageBehind: false, fill: nil) == nil,
                "the first-run home: no page pushed back, the app's own text")
        #expect(MobileStatusBand.lightText(drawerFromBar: false, pageBehind: false, fill: nil) == nil)
        #expect(MobileStatusBand.lightText(drawerFromBar: false, pageBehind: true, fill: "#FFFFFF") == false)
        #expect(MobileStatusBand.lightText(drawerFromBar: false, pageBehind: true, fill: "#1C1C1E") == true)
    }
}
