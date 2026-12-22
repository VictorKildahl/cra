import Foundation

/// An Easel's canvas goes on down and to the right (#580, Victor 20 Nov 2026), with zoom, so a board of ideas never
/// runs out of room; like Arc's page it starts at the title and the page's left edge (#2308).
extension Easel {
    /// How far from the home sheet an item still stretches the canvas: a million points, hundreds of
    /// screens in every direction.
    public static let canvasReach: Double = 1_000_000

    /// How far the canvas zooms out and in (View ▸ Zoom Out/In, a pinch).
    public static let zoomRange: ClosedRange<Double> = 0.1...4

    /// The magnification for View's zoom level, a page's steps (⌘+ and ⌘− add and take 0.5, each 1.2×),
    /// held to `zoomRange`. Level 0 is actual size.
    public static func magnification(zoomLevel level: Double) -> Double {
        min(max(pow(1.2, level), zoomRange.lowerBound), zoomRange.upperBound)
    }

    /// The zoom level a magnification stands for: the inverse of `magnification(zoomLevel:)`.
    public static func zoomLevel(magnification m: Double) -> Double { log(max(m, 0.0001)) / log(1.2) }

    /// The home sheet: where a new easel starts and where Cra's easels before #580 kept everything,
    /// the window's width and Arc's 2436 pt.
    public static func home(width: Double) -> Rect { Rect(x: 0, y: 0, width: width, height: canvasHeight) }

    /// The part of the canvas that exists right now. It starts at the home sheet's top left, as Arc's page did
    /// (#2308): nothing above the title or left of the page, so Home is always the title and nobody gets lost in
    /// the empty space up there. Only an item an older easel put further up or left (#580 let them) reaches past it.
    /// Down it goes on: a whole view's room past the items and what is in view, so scrolling down always finds more.
    /// To the right the same at actual size and closer, and half a page past the items zoomed out. A view wider than the
    /// home sheet has as much beside it on the left as on the right, so the sheet sits in its middle, as Arc's page did
    /// and as a pinch keeps it (`pinched`, #2307). While a scroll or drag goes on the canvas only grows
    /// (`keeping` the extent so far), so what is under the pointer never jumps; when it ends, it shrinks back round
    /// what is there. Whole points, so the view never lands between pixels.
    public static func extent(home: Rect, items: [Rect], visible: Rect, keeping current: Rect? = nil) -> Rect {
        var box = home
        // An item from a damaged file or another app's pasteboard can name any number: past the
        // canvas's reach (or not a number) it doesn't stretch the canvas.
        let reachable = items.filter { f in
            [f.x, f.y, f.width, f.height].allSatisfy(\.isFinite)
                && abs(f.x) + f.width <= canvasReach && abs(f.y) + f.height <= canvasReach
        }
        if let content = bounds(of: reachable) { box = union(box, content) }
        let beside = max(0, visible.width - home.width) / 2
        let left = min(box.x, home.x - beside)
        var right = max(box.x + box.width + home.width / 2, home.x + home.width + beside)
        if visible.width <= home.width { right = max(right, visible.x + visible.width + visible.width) }
        let bottom = max(box.y + box.height, visible.y + visible.height) + visible.height
        var out = Rect(x: left, y: box.y, width: right - left, height: bottom - box.y)
        if let current { out = union(out, current) }
        let minX = out.x.rounded(.down), minY = out.y.rounded(.down)
        return Rect(x: minX, y: minY, width: (out.x + out.width).rounded(.up) - minX, height: (out.y + out.height).rounded(.up) - minY)
    }

    /// Where the view goes on a step of a pinch (#2307). `view` is where AppKit put it, with the canvas
    /// point under the pointer still there; `before` is where it was. Across, Arc's centring scroll view:
    /// a home sheet narrower than the view is in its middle, and a wider one fills it. The canvas goes on
    /// past the sheet (#580), so a view that had strayed off it may stay as far off, and pinching in over
    /// something beside the sheet keeps to the pointer.
    public static func pinched(to view: Rect, from before: Rect, home: Rect, pointer: Double) -> Rect {
        let overSheet = pointer >= home.x && pointer <= home.x + home.width
        if view.width < before.width, !overSheet { return view }
        func off(_ v: Rect) -> Double { v.x + v.width / 2 - (home.x + home.width / 2) }
        func slack(_ v: Rect) -> Double { max(0, (home.width - v.width) / 2) }
        let left = max(0, -off(before) - slack(before)), right = max(0, off(before) - slack(before))
        let held = min(max(off(view), -slack(view) - left), slack(view) + right)
        var out = view
        out.x += held - off(view)
        return out
    }

    static func union(_ a: Rect, _ b: Rect) -> Rect {
        let minX = min(a.x, b.x), minY = min(a.y, b.y)
        return Rect(x: minX, y: minY, width: max(a.x + a.width, b.x + b.width) - minX, height: max(a.y + a.height, b.y + b.height) - minY)
    }
}
