import CraCore
import Testing

/// Which corner of a tip is nearly square, as Arc's (giladgd's screenshots in #944 and #1769).
struct TooltipCornerTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aButtonsTipPointsAtItsButton() {
        #expect(TooltipCorner.pointed(followsPointer: false, above: false, pushedSideways: false) == .topLeading)
        #expect(TooltipCorner.pointed(followsPointer: false, above: true, pushedSideways: false) == .bottomLeading)
        #expect(TooltipCorner.pointed(followsPointer: false, above: false, pushedSideways: true) == nil, "it no longer lies on the button")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/944"))
    func aTabsTipPointsAtThePointer() {
        for pushed in [false, true] {
            #expect(TooltipCorner.pointed(followsPointer: true, above: false, pushedSideways: pushed) == .topLeading)
            #expect(TooltipCorner.pointed(followsPointer: true, above: true, pushedSideways: pushed) == .bottomLeading)
        }
    }
}
