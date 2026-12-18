import CoreGraphics
import CraCore
import Testing

/// The Peek badge on a favorite tile comes out of the tile's middle and goes back into it, as Arc's (#1767).
struct FavoritePeekBadgeMotionTests {
    /// A 56 by 47 tile's badge, 20 pt, 16 pt in from its right edge and 4 pt above its top: it starts 22 pt left of
    /// its corner place and 17.5 pt down, at the tile's middle. Cra grew it where it sits (no offset).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1767"))
    func itStartsAndEndsAtTheTilesMiddle() {
        let tile = CGRect(x: 0, y: 0, width: 56, height: 47)
        let badge = CGRect(x: 40, y: -4, width: 20, height: 20)
        #expect(FavoritePeekBadgeMotion.offset(badge: badge, tile: tile) == CGVector(dx: -22, dy: 17.5))
        #expect(FavoritePeekBadgeMotion.smallScale == 0.1)
    }

    /// In: Arc's spring, which overshoots (damping ratio under 1). Out: a tenth of a second, measured 0.08 to 0.1 s.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1767"))
    func itSpringsInAndEasesOutQuickly() {
        #expect(FavoritePeekBadgeMotion.inResponse == 0.4)
        #expect(FavoritePeekBadgeMotion.inDampingRatio < 1)
        #expect(abs(FavoritePeekBadgeMotion.inStiffness - 246.74) < 0.01)
        #expect(abs(FavoritePeekBadgeMotion.inDamping - 18.85) < 0.01)
        #expect(FavoritePeekBadgeMotion.outDuration == 0.1)
    }

    /// Before the peeked page's icon comes, Arc's badge holds a grey 16 pt square, #222222 on the dark badge.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1767"))
    func withoutAnIconItHoldsAGreySquare() {
        #expect(FavoritePeekBadgeMotion.placeholderSide == 16)
        #expect(abs(FavoritePeekBadgeMotion.placeholderOpacity * 255 - 34) < 1)
    }

    /// The badge shows the page the Peek is on now: it follows the Peek to another site, and keeps its icon for a
    /// page that isn't on one. Cra kept the first page's icon.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1767"))
    func theIconFollowsThePeeksPage() {
        let first = FaviconKey.sectionKey(for: "https://github.com/VictorKildahl")
        #expect(PeekBadgeIcon.key(afterGoingTo: "https://news.ycombinator.com/item?id=1", current: first)
            == FaviconKey.sectionKey(for: "https://news.ycombinator.com/item?id=1"))
        #expect(PeekBadgeIcon.key(afterGoingTo: "https://news.ycombinator.com/item?id=1", current: first) != first)
        #expect(PeekBadgeIcon.key(afterGoingTo: "about:blank", current: first) == first)
        #expect(PeekBadgeIcon.key(afterGoingTo: "", current: first) == first)
    }

    /// The reporter's double-click: away from its pinned page it is the ✕ (back to the pinned page, its Peeks gone),
    /// as in Arc 1.176.1 (#264, #1460). Already so; this pins it for #1767.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1767"))
    func aDoubleClickIsItsCloseButton() {
        let a = FavoriteClick.action(clickCount: 2, navigatedAway: true)
        #expect(a == .backToPinnedPage)
        #expect(a.closesPeeks)
    }
}
