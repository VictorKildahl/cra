import CoreGraphics
import Foundation

/// A tab pinned to one side of a window (not in Arc; Edge's sidebar and Vivaldi's web panels keep a site beside
/// every page the same way). Its page stays in a column on that side across every tab and space of the window, and
/// the rest of the content area works as before: ⌘T, a tab picked and a split all go beside it. Picking its row or
/// clicking its page puts the keys in it without changing the window's tab or space. Saved per window, in
/// windows.json (`WindowSession.sideTab`).
public struct SideTab: Codable, Equatable, Sendable {
    public var tabID: UUID
    public var side: SidebarSide
    /// The column's width in points, as last dragged; `SideTabLayout` keeps it within the window.
    public var width: Double

    public init(tabID: UUID, side: SidebarSide, width: Double = SideTabLayout.initialWidth) {
        self.tabID = tabID
        self.side = side
        self.width = width
    }

    /// Under the tab's title in the sidebar, so its row says where its page went.
    public var rowSubtitle: String { side == .left ? "Pinned to Left Side" : "Pinned to Right Side" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabID = try c.decode(UUID.self, forKey: .tabID)
        side = (try? c.decodeIfPresent(SidebarSide.self, forKey: .side)) ?? .left
        width = (try? c.decodeIfPresent(Double.self, forKey: .width)) ?? SideTabLayout.initialWidth
    }
}

/// Where the side tab's column and the panes beside it go in the content area.
public enum SideTabLayout {
    public static let initialWidth: Double = 420
    /// A split pane's minimum (SplitPaneLayout's `minimumPaneLength`): the column is a pane like the others.
    public static let minimumWidth: Double = 220

    /// `width` no narrower than the minimum, and narrow enough to leave `pages` beside it in `container` (gap
    /// included). A window too narrow for both keeps the column at its minimum and gives the panes what is left.
    public static func clamp(_ width: Double, container: Double, gap: Double, pages: Double) -> Double {
        max(minimumWidth, min(width, container - gap - pages))
    }

    /// The column's frame and the panes' frame in `bounds`: the column on `side`, the panes beside it past `gap`.
    public static func frames(in bounds: CGRect, side: SidebarSide, width: Double, gap: Double,
                              pages: Double) -> (column: CGRect, panes: CGRect) {
        let w = CGFloat(clamp(width, container: Double(bounds.width), gap: gap, pages: pages)).rounded()
        let column = side.place(CGRect(x: bounds.minX, y: bounds.minY, width: w, height: bounds.height), in: bounds)
        let rest = side.place(CGRect(x: bounds.minX + w + CGFloat(gap), y: bounds.minY,
                                     width: max(0, bounds.width - w - CGFloat(gap)), height: bounds.height), in: bounds)
        return (column, rest)
    }
}
