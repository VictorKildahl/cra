import CraCore
import Foundation
import Testing

/// The iPhone widgets carry Cra's mark (GitHub #1949): the Lock Screen ones showed a magnifying glass.
struct MobileWidgetLookTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1949"))
    func everyWidgetShowsCrasMark() {
        for family in MobileWidgetLook.Family.allCases {
            guard case .mark = MobileWidgetLook.glyph(family) else { Issue.record("\(family) has no mark"); continue }
        }
    }

    /// The Lock Screen draws in one colour: the mark's outline there, its colours on the Home Screen.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1949"))
    func theLockScreenShowsTheMarksOutline() {
        #expect(MobileWidgetLook.glyph(.lockCircular) == .mark(outline: true))
        #expect(MobileWidgetLook.glyph(.lockRectangular) == .mark(outline: true))
        #expect(MobileWidgetLook.glyph(.small) == .mark(outline: false))
        #expect(MobileWidgetLook.label(.lockRectangular) == "Search")
        #expect(MobileWidgetLook.label(.lockCircular) == nil)
    }

    /// The round Lock Screen widget, the one beside the clock, is Cra's mark alone (#2063): no magnifying glass, no
    /// words. Its gallery entry and the widget on the Lock Screen are the same view, so the gallery shows the mark too.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2063"))
    func theRoundLockScreenWidgetIsCrasMarkAlone() {
        #expect(MobileWidgetLook.glyph(.lockCircular) == .mark(outline: true))
        #expect(MobileWidgetLook.label(.lockCircular) == nil)
    }

    /// WidgetKit refuses to draw a widget whose picture has more pixels than 2.2 × 2 times the widget's own ("Widget
    /// archival failed due to image being too large", iOS 27.2). It counts the file's pixels, not the size it is drawn
    /// at. Cra's mark was 512 pixels, over the round Lock Screen widget's limit; that failure ended the reload the
    /// other sizes shared, and they stayed grey placeholders with it (#2063). The round one is the smallest widget.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2063"))
    func theWidgetsPicturesFitTheRoundWidget() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("iOS/CraWidgets/Assets.xcassets")
        let pictures = try #require(FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "png" }
        #expect(!pictures.isEmpty)
        for picture in pictures {
            // A PNG's width and height are the two big-endian words at byte 16.
            let header = try Data(contentsOf: picture).prefix(24)
            let sides = [16, 20].map { at in header[at ..< at + 4].reduce(0) { $0 << 8 | Int($1) } }
            let name = picture.deletingPathExtension().lastPathComponent
            let scale = name.hasSuffix("@3x") ? 3.0 : name.hasSuffix("@2x") ? 2.0 : 1.0
            let round = 72 * scale
            #expect(Double(sides[0] * sides[1]) <= round * 2.2 * round * 2, "\(name) is \(sides[0]) × \(sides[1])")
        }
    }
}
