import CraCore
import Testing

/// The sidebar's space header as Arc 1.176.0 draws it (Toni's captures, 1 Dec 2026): a toggle for the pinned part of
/// a space with something pinned, and the name of a space with nothing pinned.
struct SpaceHeaderLookTests {
    /// With nothing pinned, one click on the name renames the space at once, with or without an icon. Cra 0.1.60
    /// folded the empty pinned part on that click and renamed only on a double-click.
    @Test func withNothingPinnedOneClickRenames() {
        for hasIcon in [true, false] {
            let look = SpaceHeaderLook(hasIcon: hasIcon, hasPinned: false, collapsed: false, lit: true)
            #expect(look.click(clickCount: 1, onName: true, firstClickToggled: false) == .rename(undoToggle: false),
                    "icon \(hasIcon)")
        }
    }

    /// With something pinned, a click folds or unfolds it, on the name too, and never renames: the first click of a
    /// double-click folds, as Arc 1.176.0's does.
    @Test func withPinnedItemsAClickFolds() {
        for hasIcon in [true, false] {
            for collapsed in [true, false] {
                let look = SpaceHeaderLook(hasIcon: hasIcon, hasPinned: true, collapsed: collapsed, lit: true)
                #expect(look.click(clickCount: 1, onName: true, firstClickToggled: false) == .toggle,
                        "icon \(hasIcon), folded \(collapsed)")
            }
        }
    }

    /// With something pinned, a double-click on the name still renames, and its second click puts back what the
    /// first folded (asked on X, 27 Nov 2026; kept by Victor over Arc 1.176.0's two folds, 4 Dec). On the icon's box
    /// it is the chevron's: two folds.
    @Test func withPinnedItemsADoubleClickOnTheNameRenames() {
        let look = SpaceHeaderLook(hasIcon: true, hasPinned: true, collapsed: false, lit: true)
        #expect(look.click(clickCount: 2, onName: true, firstClickToggled: true) == .rename(undoToggle: true))
        #expect(look.click(clickCount: 2, onName: false, firstClickToggled: true) == .toggle)
    }

    /// Under the pointer, a space with something pinned fills the row and puts the chevron in the icon's place; a
    /// space with nothing pinned shows only the •••. Cra 0.1.60 filled the row and showed the chevron on both.
    @Test func hoverShowsTheChevronOnlyWhereSomethingFolds() {
        for hasIcon in [true, false] {
            let pinned = SpaceHeaderLook(hasIcon: hasIcon, hasPinned: true, collapsed: false, lit: true)
            #expect(pinned.showsFill && pinned.showsChevron && pinned.showsIconBox, "pinned, icon \(hasIcon)")
            let empty = SpaceHeaderLook(hasIcon: hasIcon, hasPinned: false, collapsed: false, lit: true)
            #expect(!empty.showsFill && !empty.showsChevron, "nothing pinned, icon \(hasIcon)")
        }
    }

    /// A space without an icon has its name at the row's edge, unless the chevron takes the icon's place: the pointer
    /// on a space with something pinned brings the box and moves the name after it. Cra 0.1.60 kept the empty box and
    /// the name 36 pt in.
    @Test func withoutAnIconTheNameStartsAtTheEdge() {
        #expect(!SpaceHeaderLook(hasIcon: false, hasPinned: true, collapsed: false, lit: false).showsIconBox, "at rest")
        #expect(!SpaceHeaderLook(hasIcon: false, hasPinned: false, collapsed: false, lit: true).showsIconBox,
                "nothing pinned, under the pointer")
        #expect(SpaceHeaderLook(hasIcon: false, hasPinned: true, collapsed: false, lit: true).showsIconBox,
                "the chevron's box under the pointer")
        #expect(SpaceHeaderLook(hasIcon: true, hasPinned: false, collapsed: false, lit: false).showsIconBox,
                "an icon brings its box")
    }

    /// Folded, a space without an icon keeps the chevron at rest (Arc 1.171), and one with an icon shows the icon at
    /// rest and the chevron under the pointer (a folded space keeps its icon, X DM, 4 Nov).
    @Test func foldedKeepsItsChevron() {
        let blank = SpaceHeaderLook(hasIcon: false, hasPinned: true, collapsed: true, lit: false)
        #expect(blank.showsIconBox && blank.showsChevron)
        #expect(!SpaceHeaderLook(hasIcon: true, hasPinned: true, collapsed: true, lit: false).showsChevron, "the icon at rest")
        #expect(SpaceHeaderLook(hasIcon: true, hasPinned: true, collapsed: true, lit: true).showsChevron,
                "the chevron under the pointer")
    }
}
