import CraCore
import Foundation
import Testing

struct EaselCanvasExtentTests {
    let home = Easel.home(width: 1000)
    let view = Easel.Rect(x: 0, y: 0, width: 1000, height: 700)

    /// GitHub #580: "It should be an endless canvas to put ideas on board, but it isn't." The canvas was
    /// the window's width and 2436 pt tall, so a board ran out at the bottom and the right. Now there is
    /// always a whole view's room past the home sheet, the items and what is in view, down and to the right.
    @Test(.bug("https://github.com/crabrowser/cra/issues/580"))
    func thereIsAlwaysRoomDownAndToTheRight() {
        let e = Easel.extent(home: home, items: [], visible: view)
        #expect(e == .init(x: 0, y: 0, width: 2000, height: 2436 + 700))
        // Scrolled to the bottom right corner of that: there is a view's room further on again.
        let corner = Easel.Rect(x: e.x + e.width - 1000, y: e.y + e.height - 700, width: 1000, height: 700)
        let further = Easel.extent(home: home, items: [], visible: corner, keeping: e)
        #expect(further.x + further.width == corner.x + corner.width + 1000)
        #expect(further.y + further.height == corner.y + corner.height + 700)
    }

    /// GitHub #2308: "The easel shouldn't scroll above its title or past the page's left edge." #580's room on every
    /// side left empty space up there: Home no longer went to the top of what was on the easel, and you could get
    /// lost. As Arc's page, the canvas starts at the title's top and the page's left edge, scrolled there or not;
    /// zoomed out it has as much beside the page on the left as on the right, so the page sits in the window's middle.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2308"))
    func nothingAboveTheTitleOrLeftOfThePage() {
        let topLeft = Easel.Rect(x: 0, y: 0, width: 1000, height: 700)
        let e = Easel.extent(home: home, items: [], visible: topLeft, keeping: Easel.extent(home: home, items: [], visible: topLeft))
        #expect(e.x == 0 && e.y == 0, "scrolled to the top left, the canvas doesn't grow up or left: \(e)")
        let zoomedOut = Easel.Rect(x: 0, y: 0, width: 5000, height: 3500)
        let wide = Easel.extent(home: home, items: [.init(x: 100, y: 100, width: 1200, height: 50)], visible: zoomedOut)
        #expect(wide == .init(x: -2000, y: 0, width: 5000, height: 3500 + 3500), "zoomed out: the page in the middle, a view's room below: \(wide)")
        // A little out (90 %), where half a page past the items is more than the view: the same margin on the left still.
        let little = Easel.extent(home: home, items: [], visible: .init(x: 0, y: 0, width: 1100, height: 770))
        #expect(little.x == -50 && little.x + little.width == 1500, "\(little)")
        // An item an older easel put above the title stays on the canvas.
        let above = Easel.extent(home: home, items: [.init(x: -300, y: -200, width: 100, height: 100)], visible: view)
        #expect(above.x == -300 && above.y == -200)
    }

    /// GitHub #2308: a dragged item stops at the page's top and left edges, so a drag can't make room up there
    /// either; one an older easel put further out goes no further out, and moves back in freely.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2308"))
    func aDragStopsAtTheTitleAndThePagesLeftEdge() {
        let item = Easel.Item(kind: .rectangle, frame: .init(x: 100, y: 50, width: 80, height: 80))
        let old = Easel.Item(kind: .ellipse, frame: .init(x: -300, y: -200, width: 80, height: 80))
        let easel = Easel(items: [item, old])
        let up = easel.moving([item.id], by: .init(-500, -400), snap: false, within: home).easel.items[0].frame
        #expect(up.x == 0 && up.y == 0, "held at the page's top left: \(up)")
        let down = easel.moving([item.id], by: .init(30, 40), snap: false, within: home).easel.items[0].frame
        #expect(down.x == 130 && down.y == 90)
        let further = easel.moving([old.id], by: .init(-50, -50), snap: false, within: home).easel.items[1].frame
        #expect(further.x == -300 && further.y == -200, "an older item goes no further out: \(further)")
        let back = easel.moving([old.id], by: .init(100, 100), snap: false, within: home).easel.items[1].frame
        #expect(back.x == -200 && back.y == -100)
        #expect(easel.moving([item.id], by: .init(-500, -400), snap: false).easel.items[0].frame.x == -400, "without a page, as before")
    }

    /// GitHub #580: items anywhere, far below Arc's 2436 pt or left of the home sheet, are on the canvas
    /// with room past them; zoomed out (a bigger view) the room grows with it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/580"))
    func itemsAnywhereAreOnTheCanvas() {
        let far = Easel.Rect(x: -5000, y: 9000, width: 200, height: 200)
        let e = Easel.extent(home: home, items: [far], visible: view)
        #expect(e.x == -5000 && e.y + e.height == 9200 + 700)
        let zoomedOut = Easel.Rect(x: 0, y: 0, width: 5000, height: 3500)
        let wide = Easel.extent(home: home, items: [], visible: zoomedOut)
        #expect(wide.x == -2000 && wide.y + wide.height == 3500 + 3500)
        // An item from a damaged file or another app's pasteboard, past the canvas's reach or not a
        // number, doesn't stretch it.
        let plain = Easel.extent(home: home, items: [], visible: view)
        let wild = [Easel.Rect(x: 1e300, y: 0, width: 10, height: 10), .init(x: .nan, y: 0, width: 10, height: 10),
                    .init(x: 0, y: -.infinity, width: 10, height: 10), .init(x: 0, y: 0, width: 2e6, height: 10)]
        #expect(Easel.extent(home: home, items: wild, visible: view) == plain)
    }

    /// GitHub #580: while a scroll or drag goes on the canvas only grows; once it ends it shrinks back
    /// round the home sheet, the items and the view, and lands on whole points.
    @Test(.bug("https://github.com/crabrowser/cra/issues/580"))
    func growsWhileScrollingAndShrinksAfter() {
        let big = Easel.Rect(x: -20000, y: -20000, width: 50000, height: 50000)
        #expect(Easel.extent(home: home, items: [], visible: view, keeping: big) == big)
        #expect(Easel.extent(home: home, items: [], visible: view) == .init(x: 0, y: 0, width: 2000, height: 3136))
        let odd = Easel.extent(home: home, items: [.init(x: 10.4, y: 3000.6, width: 5, height: 5)], visible: view)
        #expect(odd.x == odd.x.rounded() && odd.y + odd.height == (3005.6 + 700).rounded(.up))
    }

    /// GitHub #580: View ▸ Zoom In and Out step the canvas as they step a page (1.2× a step, ⌘0 back to
    /// actual size), between a tenth and four times.
    @Test(.bug("https://github.com/crabrowser/cra/issues/580"))
    func zoomStepsLikeAPage() {
        #expect(Easel.magnification(zoomLevel: 0) == 1)
        #expect(abs(Easel.magnification(zoomLevel: 1) - 1.2) < 1e-9)
        #expect(Easel.magnification(zoomLevel: -40) == 0.1)
        #expect(Easel.magnification(zoomLevel: 40) == 4)
        #expect(abs(Easel.zoomLevel(magnification: 1.2 * 1.2) - 2) < 1e-9)
    }
}

/// GitHub #2307: a pinch keeps the page centred like ⌘− does, and like Arc's centring scroll view.
struct EaselPinchTests {
    let home = Easel.home(width: 900)

    /// A pinch as AppKit does it: the canvas point under the pointer stays under it. Then Cra's rule.
    func pinch(_ view: Easel.Rect, to magnification: Double, at pointer: Double) -> Easel.Rect {
        let width = 900 / magnification, height = 700 / magnification
        let anchored = Easel.Rect(x: pointer - (pointer - view.x) * width / view.width, y: view.y, width: width, height: height)
        return Easel.pinched(to: anchored, from: view, home: home, pointer: pointer)
    }
    func off(_ v: Easel.Rect) -> Double { v.x + v.width / 2 - 450 }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2307"))
    func pinchingOutKeepsTheSheetCentred() {
        var v = Easel.Rect(x: 0, y: 0, width: 900, height: 700)
        for m in [0.9, 0.7, 0.5, 0.3, 0.1] {
            v = pinch(v, to: m, at: v.x + v.width * 0.1)
            #expect(abs(off(v)) < 0.001, "at \(m) the sheet's middle is the view's: \(v)")
        }
        // And back in, with the pointer over the sheet, until it's as wide as the view again.
        for m in [0.3, 0.7, 1.0] {
            v = pinch(v, to: m, at: 100)
            #expect(abs(off(v)) < 0.001)
        }
        #expect(abs(v.x) < 0.001)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2307"))
    func zoomedInItStaysUnderThePointerAndOnTheSheet() {
        // In at the pointer: AppKit's own anchor, where that stays on the sheet.
        let start = Easel.Rect(x: 0, y: 0, width: 900, height: 700)
        let zoomed = pinch(start, to: 2, at: 800)
        #expect(zoomed.x == 400 && zoomed.width == 450)
        // Out again at the other side: held to the sheet's edge on the way, centred once it all fits.
        let back = pinch(zoomed, to: 1.5, at: 420)
        #expect(back.x + back.width <= 900 && back.x >= 0)
        #expect(abs(off(pinch(back, to: 0.6, at: 420))) < 0.001)
    }

    /// The canvas has no edge (#580): a view scrolled off the sheet isn't pulled back to it, and an item
    /// beside the sheet can be zoomed in on.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2307"))
    func aViewAwayFromTheSheetStaysWhereItIs() {
        let away = Easel.Rect(x: -4000, y: 0, width: 900, height: 700)
        let out = pinch(away, to: 0.8, at: -3900)
        #expect(out.x <= -4000 && out.x >= -4100, "no jump to the sheet: \(out)")
        // Zoomed out and centred, the pointer over an item left of the sheet: in at the pointer.
        let wide = pinch(.init(x: 0, y: 0, width: 900, height: 700), to: 0.25, at: 450)
        let item = -800.0
        let near = pinch(wide, to: 1, at: item)
        #expect((item - near.x) / near.width == (item - wide.x) / wide.width, "the item stays under the pointer: \(near)")
        // A view a little to the side never ends up further off on screen by pinching out.
        let nudged = Easel.Rect(x: 30, y: 0, width: 900, height: 700)
        let after = pinch(nudged, to: 0.5, at: 880)
        #expect(abs(off(after)) <= 30.001 && off(after) * 0.5 <= 30)
    }
}
