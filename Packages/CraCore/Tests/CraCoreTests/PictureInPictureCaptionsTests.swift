import CoreGraphics
import Testing
@testable import CraCore

@Suite struct PictureInPictureCaptionsTests {
    @Test func whatThePageSaysIsTrimmedToAFewLines() {
        #expect(PictureInPictureCaptions.text("  Where  are\tyou? \n\n I'm here. ") == "Where are you?\nI'm here.")
        #expect(PictureInPictureCaptions.text("1\n2\n3\n4\n5\n6") == "3\n4\n5\n6")
        #expect(PictureInPictureCaptions.text(String(repeating: "a", count: 900)).count == PictureInPictureCaptions.maxLength)
        #expect(PictureInPictureCaptions.text(" \n ") == "")
    }

    @Test func aShowingTrackWinsOverThePlayersOwnText() {
        #expect(PictureInPictureCaptions.line(from: #"["From the track","From the player"]"#) == "From the track")
        #expect(PictureInPictureCaptions.line(from: #"[" \n ","From the player"]"#) == "From the player")
        #expect(PictureInPictureCaptions.line(from: #"["",""]"#) == "")
        #expect(PictureInPictureCaptions.line(from: "") == "")
    }

    @Test func theLinesGrowWithTheWindowAndClearTheScrubber() {
        #expect(PictureInPictureCaptions.fontSize(width: 200) == 11)
        #expect(PictureInPictureCaptions.fontSize(width: 500) == 21)
        #expect(PictureInPictureCaptions.fontSize(width: 2000) == 32)
        let size = CGSize(width: 480, height: 270)
        let shown = PictureInPictureCaptions.bottom(in: size, controlsShown: true)
        #expect(shown > PictureInPictureScrubber.track(in: size).maxY)
        #expect(PictureInPictureCaptions.bottom(in: size, controlsShown: false) <= shown)
        // In a tall window the lines rest higher than that already: the controls never bring them down.
        for height in stride(from: 100.0, through: 1400, by: 50) {
            let size = CGSize(width: height * 16 / 9, height: height)
            #expect(PictureInPictureCaptions.bottom(in: size, controlsShown: true) >= PictureInPictureCaptions.bottom(in: size, controlsShown: false))
        }
    }
}
