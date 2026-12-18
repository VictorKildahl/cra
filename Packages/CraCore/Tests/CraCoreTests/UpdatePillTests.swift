import CoreGraphics
import CraCore
import Testing

/// Arc's newer update banner (#2002), as the reporter's recordings of Arc show it: a pill that opens into a black
/// card under the pointer, its button where the pill was, in the space's own colours.
struct UpdatePillTests {
    /// The pill and the card share their bottom edge; the button sits 8 pt above it, 7 pt in, 26 pt tall: Arc's card
    /// (rows 7–96 of the recording, button 62–88, x 17–250 on a card at 10–257).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2002"))
    func theCardOpensUpwardFromThePill() {
        let w: CGFloat = 248
        let pill = UpdatePill.pill(width: w), card = UpdatePill.card(width: w), button = UpdatePill.button(width: w)
        #expect(pill.height == 24 && card.height == 90)
        #expect(pill.maxY == card.maxY, "same bottom edge")
        #expect(button == CGRect(x: 7, y: 56, width: 234, height: 26))
        // Arc puts the button where the pill was: their middles are within 10 pt (Arc's: 75 against 84.5).
        #expect(abs(button.midY - pill.midY) < 10)
        #expect(button.minY > UpdatePill.titleBand)
    }

    /// Closed, only the pill opens it (the list's rows above it keep their hover); open, the whole card keeps it
    /// open, and leaving it closes it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2002"))
    func thePointerOpensAndClosesIt() {
        let w: CGFloat = 248
        #expect(UpdatePill.open(pointer: CGPoint(x: 120, y: 78), width: w, isOpen: false), "on the pill")
        #expect(!UpdatePill.open(pointer: CGPoint(x: 120, y: 20), width: w, isOpen: false), "above a closed pill")
        #expect(UpdatePill.open(pointer: CGPoint(x: 120, y: 20), width: w, isOpen: true), "on the open card's title")
        #expect(!UpdatePill.open(pointer: CGPoint(x: 120, y: -2), width: w, isOpen: true), "above the card")
        #expect(!UpdatePill.open(pointer: CGPoint(x: 260, y: 78), width: w, isOpen: true), "beside it")
        #expect(!UpdatePill.open(pointer: nil, width: w, isOpen: true), "the pointer gone")
    }

    /// The button is the theme as it is: Arc's purple space came out blue and magenta at full strength, a grey and
    /// pink one charcoal and mauve. One colour gets a lighter partner so the button still drifts.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2002"))
    func theButtonTakesTheSpacesColours() {
        let blue = (0.0, 0.13, 0.99), magenta = (0.98, 0.0, 0.98)
        let two = UpdatePill.buttonColors(stops: [blue, magenta])
        #expect(two.count == 2 && two[0] == blue && two[1] == magenta)
        let one = UpdatePill.buttonColors(stops: [(0.2, 0.4, 0.6)])
        #expect(one.count == 2 && one[0] == (0.2, 0.4, 0.6))
        #expect(one[1].0 > 0.2 && one[1].1 > 0.4 && one[1].2 > 0.6, "a lighter partner")
        #expect(UpdatePill.buttonColors(stops: []).count == 2)
        #expect(UpdatePill.buttonColors(stops: [blue, magenta, blue, magenta]).count == 3)
        #expect(!UpdatePill.buttonTextIsDark(colors: two), "white on Arc's blue and magenta")
        #expect(UpdatePill.buttonTextIsDark(colors: [(0.98, 0.96, 0.9), (1, 1, 0.95)]), "dark on a near-white theme")
    }

    /// The words: the pill says the same for a found and a downloaded update, as Arc's; the card after it says
    /// "Update Complete!", 80 pt tall with Arc's two rows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2002"))
    func itSaysWhatArcsSays() {
        #expect(UpdatePill.title == "New Cra Version Available")
        #expect(UpdatePill.button == "Restart and Update")
        #expect(UpdatePill.checkbox == "Automatic Updates")
        #expect(UpdatedCardRow.cardTitle == "Update Complete!")
        #expect(UpdatedCardRow.cardHeight(rows: 2) == 80)
        #expect(UpdatedCardRow.whatsNew.title == "See What’s New")
    }
}
