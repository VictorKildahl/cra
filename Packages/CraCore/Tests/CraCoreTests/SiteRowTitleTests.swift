import CoreGraphics
import CraCore
import Testing

/// A boost's name in the Site Control Center makes room for the chevron, against giladgd's recording of Arc (#1815).
struct SiteRowTitleTests {
    /// Ten points a letter, the "…" too.
    private func title(_ name: String) -> SiteRowTitle { SiteRowTitle(name) { CGFloat($0.count) * 10 } }

    /// Arc cut "Increase width of comments…" and "Show pending required…" at these letters, whose widths in the row's font
    /// (14 pt semibold) say how wide the name may be: at least what it showed, less than with one letter more.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func theNameHasArcsWidths() {
        #expect((173.52..<177.19).contains(SiteRowTitle.restWidth), "\"Increase width of comm…\", not \"commi…\"")
        #expect((168.12..<179.63).contains(SiteRowTitle.restWidth), "\"Show pending required…\", no letter of the next word")
        #expect((139.98..<148.18).contains(SiteRowTitle.hoverWidth), "\"Increase width of c…\", not \"co…\"")
        #expect((145.76..<150.33).contains(SiteRowTitle.hoverWidth), "\"Show pending requi…\", not \"requir…\"")
        // The row is 216 pt and its name starts at 40: the chevron's 27 pt fit beside the narrow one.
        #expect(40 + SiteRowTitle.restWidth <= 216 && 40 + SiteRowTitle.hoverWidth <= 216 - 27)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aLongNameLosesLettersUnderThePointer() {
        let long = title("abcdefghijklmnopqrstuvwxyz")
        #expect(long.rest.shown == "abcdefghijklmnop…")
        #expect(long.hovered.shown == "abcdefghijklm…")
        #expect(long.slides)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aNameThatFitsAtRestIsCutOnlyUnderThePointer() {
        let middling = title("abcdefghijklmnop")
        #expect(middling.rest.shown == "abcdefghijklmnop" && !middling.rest.isCut)
        #expect(middling.hovered.shown == "abcdefghijklm…")
        #expect(middling.slides)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aShortNameStaysAsItIs() {
        for name in ["", "Boost", "abcdefghijklmn"] {
            let short = title(name)
            #expect(short.rest.shown == name && short.hovered.shown == name)
            #expect(!short.slides)
        }
    }

    /// Its "…" is at the left, where the letters aren't: it is cut at once, without the slide.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aNameReadFromTheRightIsCutAtOnce() {
        for name in [String(repeating: "\u{05D0}", count: 30), String(repeating: "\u{0645}", count: 30)] {
            #expect(title(name).hovered.isCut && !title(name).slides)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aLetterOfSeveralScalarsIsNeverSplit() {
        let family = title(String(repeating: "👨‍👩‍👧", count: 30))
        #expect(family.hovered.text.count == 13 && family.hovered.text.allSatisfy { $0 == "👨‍👩‍👧" })
    }
}
