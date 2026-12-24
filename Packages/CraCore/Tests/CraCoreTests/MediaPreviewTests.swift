import CoreGraphics
import CraCore
import Foundation
import Testing

/// Arc's preview for a pick in Library ▸ Media, measured on Victor's Arc (8 Nov 2026).
struct MediaPreviewTests {
    @Test func thePanelSitsWhereArcsDid() {
        let p = MediaPreview.panel(in: CGRect(x: 0, y: 0, width: 1728, height: 1084))
        #expect(p == CGRect(x: 199, y: 133, width: 1330, height: 818))
    }

    @Test func thePictureFitsUnderTheHeader() {
        let panel = CGRect(x: 199, y: 133, width: 1330, height: 818)
        // Arc's square picture: 739 pt tall under the 46 pt header, centred across.
        let r = MediaPreview.media(CGSize(width: 1024, height: 1024), in: panel)
        #expect(r.height == 742.0)
        #expect(r.width == r.height)
        #expect(abs(r.midX - panel.midX) <= 0.5)
        #expect(r.minY == 148.0)
        // A wide one fills the width instead.
        let wide = MediaPreview.media(CGSize(width: 4000, height: 1000), in: panel)
        #expect(wide.width == 1300.0)
    }

    @Test func arrowsStopAtTheEnds() {
        #expect(MediaPreview.step(0, by: -1, count: 3) == nil)
        #expect(MediaPreview.step(0, by: 1, count: 3) == 1)
        #expect(MediaPreview.step(2, by: 1, count: 3) == nil)
    }

    @Test(arguments: [CGPoint(x: 199, y: 133), CGPoint(x: 864, y: 542)])
    func thePictureLandsOnTheThumbnailWithEitherLayerAnchor(_ anchor: CGPoint) throws {
        let media = CGRect(x: 260, y: 202, width: 1200, height: 675)
        let thumbnail = CGRect(x: 135, y: 841, width: 112, height: 62.5)
        let transform = try #require(MediaPreview.thumbnailTransform(from: media, to: thumbnail, around: anchor))
        let drawn = media.offsetBy(dx: -anchor.x, dy: -anchor.y).applying(transform)
            .offsetBy(dx: anchor.x, dy: anchor.y)
        #expect(abs(drawn.minX - thumbnail.minX) < 0.01)
        #expect(abs(drawn.minY - thumbnail.minY) < 0.01)
        #expect(abs(drawn.width - thumbnail.width) < 0.01)
        #expect(abs(drawn.height - thumbnail.height) < 0.01)
    }

    @Test func theHeadersAge() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(MediaPreview.age(now.addingTimeInterval(-86_400), now: now) == "1 day ago")
        #expect(MediaPreview.age(now.addingTimeInterval(-10), now: now) == "Just now")
    }

    /// A picture picked in Library ▸ Downloads opens in the preview, anything else in its app.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aDownloadedPictureIsPreviewed() {
        for picture in ["/d/Lagoon.png", "/d/a.JPG", "/d/b.heic"] { #expect(DownloadPreview.previews(picture)) }
        for other in ["/d/notes.txt", "/d/clip.mp4", "/d/report.pdf", "/d/tree.3mf", "/d/noextension"] { #expect(!DownloadPreview.previews(other)) }
    }

    /// ‹ and › step through the listed pictures alone, in the list's order.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func thePreviewStepsThroughTheListedPictures() {
        let day = Date(timeIntervalSince1970: 1_000)
        let rows = ["/d/b.png", "/d/notes.txt", "/d/a.jpg"].map { DownloadList.Listed.finished(.init(id: UUID(), path: $0, date: day)) }
        #expect(rows.map(\.path) == ["/d/b.png", "/d/notes.txt", "/d/a.jpg"])
        #expect(DownloadPreview.pictures(in: rows) == [.init(path: "/d/b.png", date: day), .init(path: "/d/a.jpg", date: day)])
    }

    /// The age is never cut for the name, and its field is wider than its text.
    @Test(arguments: [
        (100, 85.2, 600, 108, 94),
        (900, 85.2, 600, 498, 94),
        (900, 85.2, 90, 0, 82),
        (900, 85.2, -20, 0, 0),
    ] as [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)])
    func headerKeepsTheWholeAge(name: CGFloat, age: CGFloat, room: CGFloat, nameWidth: CGFloat, ageWidth: CGFloat) {
        let widths = MediaPreview.titleWidths(name: name, age: age, room: room)
        #expect(widths.name == nameWidth)
        #expect(widths.age == ageWidth)
    }
}
