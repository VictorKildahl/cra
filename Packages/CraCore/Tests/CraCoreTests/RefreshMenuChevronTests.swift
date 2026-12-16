import CraCore
import Foundation
import Testing

/// Arc's ⌄ after ↻ in Developer Mode opens its menu where the pointer pressed (giladgd's recording on #942, #1733); Cra's
/// opened it under the ⌄.
struct RefreshMenuChevronTests {
    @Test("The menu opens at the click, under the ⌄ only without one",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func menuOpensAtTheClick() {
        let at = RefreshMenuChevron.menuOrigin(click: (9, 17), height: 32)
        #expect(at.x == 9 && at.y == 17)
        let fallback = RefreshMenuChevron.menuOrigin(click: nil, height: 32)
        #expect(fallback.x == 0 && fallback.y == 36)
    }
}
