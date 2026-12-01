import CraCore
import Foundation
import Testing

struct AutoPictureInPictureMomentTests {
    /// Arc opens the automatic Picture in Picture on a tab switch, not on a space switch (#703).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/703"))
    func aTabSwitchOpensItAndASpaceSwitchDoesNot() {
        let home = UUID(), work = UUID()
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: home, to: home), "another tab in the same space")
        #expect(!AutoPictureInPictureMoment.opensOnLeaving(from: home, to: work), "another space")
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: nil, to: home), "the window's first pages")
    }

    /// Settings' "Also when you switch to another space" (#1044, not in Arc): a space switch opens it too; off, as Arc
    /// (#703) and as files from before the switch load.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1044"))
    func aSpaceSwitchOpensItWhenAskedTo() {
        let home = UUID(), work = UUID()
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: home, to: work, alsoOnSpaceSwitch: true))
        #expect(!AutoPictureInPictureMoment.opensOnLeaving(from: home, to: work, alsoOnSpaceSwitch: false), "off: Arc's way")
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: home, to: home, alsoOnSpaceSwitch: false), "a tab switch, either way")
        #expect(!AppSettings().autoPictureInPictureOnSpaceSwitch, "off by default")
        let old = try! JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.autoPictureInPictureOnSpaceSwitch, "an older settings file keeps Arc's way")
    }
}
