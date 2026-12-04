import CraCore
import Testing

/// A Library ▸ Spaces card's icon and name edit in place, as Arc 1.176's do (Toni, 30 Nov 2026). Cra 0.1.60's did
/// nothing on a click.
struct SpaceCardClickTests {
    /// One click on the name selects it for a rename in place.
    @Test func aClickOnTheNameRenames() {
        #expect(SpaceCardClick.action(inIconBox: false, onName: true) == .rename)
    }

    /// A click on the icon's box opens Change Space Icon… there, with or without an icon in it.
    @Test func aClickOnTheIconEditsIt() {
        #expect(SpaceCardClick.action(inIconBox: true, onName: false) == .editIcon)
    }

    /// Elsewhere on the card the click is the card's (its lists, the brush, the move handle, the •••).
    @Test func elsewhereNothing() {
        #expect(SpaceCardClick.action(inIconBox: false, onName: false) == nil)
    }
}
