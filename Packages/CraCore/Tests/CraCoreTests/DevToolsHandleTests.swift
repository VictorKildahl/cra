import CoreGraphics
import Testing
@testable import CraCore

struct DevToolsHandleTests {
    /// Docked right, as Chrome docks them: the page gives up 9 pt, the 10 pt strip runs from there over the frontend's
    /// 1 pt divider, the dot in its middle, and dragging it moves DevTools' edge with the pointer.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1762"))
    func dockedRightTheStripSitsBetweenPageAndDevTools() throws {
        let frontend = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let room = CGRect(x: 0, y: 0, width: 600, height: 700)
        let s = try #require(DevToolsHandle.split(room: room, frontend: frontend))
        #expect(s.side == .right)
        #expect(s.page == CGRect(x: 0, y: 0, width: 591, height: 700))
        #expect(s.handle == CGRect(x: 591, y: 0, width: 10, height: 700))
        #expect(s.room == room)
        #expect(DevToolsHandle.dot(in: s.handle) == CGRect(x: 593, y: 347, width: 6, height: 6))
        // DevTools are 400 pt wide; the strip dragged 120 pt towards the page widens them by as much, and back.
        #expect(DevToolsHandle.devToolsSize(s, frontend: frontend) == 400)
        #expect(DevToolsHandle.size(from: 400, side: .right, drag: CGVector(dx: -120, dy: 3)) == 520)
        #expect(DevToolsHandle.size(from: 400, side: .right, drag: CGVector(dx: 60, dy: 0)) == 340)
    }

    /// Docked at the bottom or on the left, the strip turns with them; undocked (the page fills the frontend) or a room too
    /// small to share, there is none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1762"))
    func theStripFollowsTheDockSide() throws {
        let frontend = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let bottom = try #require(DevToolsHandle.split(room: CGRect(x: 0, y: 300, width: 1000, height: 400), frontend: frontend))
        #expect(bottom.side == .bottom)
        #expect(bottom.page == CGRect(x: 0, y: 309, width: 1000, height: 391))
        #expect(bottom.handle == CGRect(x: 0, y: 299, width: 1000, height: 10))
        #expect(bottom.room == CGRect(x: 0, y: 300, width: 1000, height: 400))
        #expect(DevToolsHandle.devToolsSize(bottom, frontend: frontend) == 300)
        #expect(DevToolsHandle.size(from: 300, side: .bottom, drag: CGVector(dx: 9, dy: 50)) == 350)
        let left = try #require(DevToolsHandle.split(room: CGRect(x: 400, y: 0, width: 600, height: 700), frontend: frontend))
        #expect(left.side == .left)
        #expect(left.page == CGRect(x: 409, y: 0, width: 591, height: 700))
        #expect(left.handle == CGRect(x: 399, y: 0, width: 10, height: 700))
        #expect(left.room == CGRect(x: 400, y: 0, width: 600, height: 700))
        #expect(DevToolsHandle.devToolsSize(left, frontend: frontend) == 400)
        #expect(DevToolsHandle.size(from: 400, side: .left, drag: CGVector(dx: 30, dy: 0)) == 430)
        let top = try #require(DevToolsHandle.split(room: CGRect(x: 0, y: 0, width: 1000, height: 400), frontend: frontend))
        #expect(top.side == .top && top.room == CGRect(x: 0, y: 0, width: 1000, height: 400))
        #expect(DevToolsHandle.devToolsSize(top, frontend: frontend) == 300)
        #expect(DevToolsHandle.size(from: 300, side: .top, drag: CGVector(dx: 0, dy: -40)) == 340)
        #expect(DevToolsHandle.split(room: frontend, frontend: frontend) == nil)
        #expect(DevToolsHandle.split(room: CGRect(x: 0, y: 0, width: 15, height: 700), frontend: frontend) == nil)
    }

    /// Arc's greys: dark, a darker edge on each side of a fill that darkens towards DevTools, the dot a tint lighter;
    /// light, the fill near white with shaded edges and the dot a tint darker.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1762"))
    func theStripHasArcsGreys() {
        for dark in [true, false] {
            let s = DevToolsHandle.stops(dark: dark)
            #expect(s.first?.location == 0 && s.last?.location == 1)
            #expect(zip(s, s.dropFirst()).allSatisfy { $0.location <= $1.location })
            let fill = (dark ? [s[2], s[3]] : [s[4], s[5]]).map(\.white)
            let edges = [s.first!.white, s.last!.white]
            #expect(edges.allSatisfy { e in fill.allSatisfy { e < $0 } }, "edges darker than the fill")
            // The dot over the fill's middle, as Arc's reads: 0x37 dark, 0xE3 light.
            let d = DevToolsHandle.dot(dark: dark), under = (fill[0] + fill[1]) / 2
            let ink = (under * (1 - d.alpha) + d.white * d.alpha) * 255
            #expect(abs(ink - (dark ? 0x37 : 0xE3)) < 2, "\(ink)")
        }
        #expect(DevToolsHandle.stops(dark: true)[2].white > DevToolsHandle.stops(dark: true)[3].white)
        #expect(DevToolsHandle.stops(dark: false)[4].white < DevToolsHandle.stops(dark: false)[5].white)
    }
}
