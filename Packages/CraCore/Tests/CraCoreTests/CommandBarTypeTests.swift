import CoreGraphics
import CraCore
import Testing

/// Arc's ⌘T bar next to Cra's (#1759): the rows' type, the trailing arrow, the field's selection.
struct CommandBarTypeTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1759"))
    func rowsAreThirteenPointMediumAsInArc() {
        // Cra's rows were 14 pt semibold, a twelfth wider than Arc's.
        #expect(CommandBarType.titleSize == 13)
        #expect(CommandBarType.titleWeight == .medium)
        #expect(CommandBarType.trailingSize == 13)
        #expect(CommandBarType.trailingWeight == .medium)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1759"))
    func theFieldKeepsArcsEighteenPointMedium() {
        // The placeholder measured the same in both captures.
        #expect(CommandBarType.fieldSize == 18)
        #expect(CommandBarType.fieldWeight == .medium)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1759"))
    func theArrowIsArcsSizeAndCentredOnItsTile() {
        let tile = CGRect(x: 0, y: 0, width: 24, height: 24)
        let centre = CGPoint(x: tile.midX, y: tile.midY)
        let ink = CommandBarType.Arrow.path(centre: centre)
            .copy(strokingWithWidth: CommandBarType.Arrow.line, lineCap: .round, lineJoin: .round, miterLimit: 10)
            .boundingBoxOfPath
        // Arc's arrow: 12.1 pt across, 12.4 pt tall (SF's arrow.right at 17 pt medium: 15.5 by 13.5).
        #expect(abs(ink.width - 12.1) < 0.15)
        #expect(abs(ink.height - 12.4) < 0.15)
        #expect(abs(ink.midX - tile.midX) < 0.1)
        #expect(abs(ink.midY - tile.midY) < 0.1)
        #expect(abs(CommandBarType.Arrow.inkSize.width - ink.width) < 0.01)
        #expect(abs(CommandBarType.Arrow.inkSize.height - ink.height) < 0.01)
        // The head as tall as the shaft is long, not shorter as SF's.
        #expect(ink.height > ink.width)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1759"))
    func theArrowPointsRightWithArmsAtFortyFiveDegrees() {
        let strokes = CommandBarType.Arrow.strokes(centre: .zero)
        #expect(strokes.count == 3)
        let tip = strokes[0].1
        #expect(tip.x > strokes[0].0.x && tip.y == 0)
        for (from, to) in strokes.dropFirst() {
            #expect(from == tip)
            #expect(abs(abs(to.y - from.y) - (from.x - to.x)) < 0.001)
        }
    }

    /// #1759 took the system's highlight out of the field; #2115 measured Arc's fill as the subtitle colour, not the row's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1759"), .bug("https://github.com/crabrowser/cra/issues/2115"))
    func theFieldsSelectionTakesTheSpacesSubtitleColour() {
        #expect(CommandBarType.fieldSelection == .subtitle)
    }

    /// The field's capitals share the magnifier's and the scope badge's middle, as Arc's do (#2388): they sat 1.5 pt high.
    @Test(arguments: [1.0, 2.0])
    func theFieldsCapitalsAreCentredOnTheMagnifierOnAWholePixel(scale: CGFloat) {
        // 18 pt medium in a 64 pt row: baseline 17 pt down the field, capitals 12.68 pt tall.
        let baseline: CGFloat = 17, capHeight: CGFloat = 12.6826171875
        let top = CommandBarType.fieldTop(mid: 32, baseline: baseline, capHeight: capHeight, scale: scale)
        let capitalsMid = top + baseline - capHeight / 2
        #expect(abs(capitalsMid - 32) <= 0.5 / scale)
        #expect(top * scale == (top * scale).rounded())
    }
}
