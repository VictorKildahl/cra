import CraCore
import Testing

/// Which `cra://` links may start the microphone (`MobileLaunchLink`).
struct MobileLaunchLinkTests {
    /// iOS gives no source for a link from another team's app, Safari and Messages included: that
    /// is outside, and `cra://voice` from there only brings the search sheet up. Before, nil counted
    /// as Cra's own, and a link that launched Cra wasn't checked at all.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1242"))
    func aLinkFromAnotherAppDoesNotStartTheMicrophone() {
        #expect(!MobileLaunchLink.mayStartMicrophone(sourceApplication: nil))
        #expect(!MobileLaunchLink.mayStartMicrophone(sourceApplication: "com.apple.mobilesafari"))
        #expect(!MobileLaunchLink.mayStartMicrophone(sourceApplication: "dk.kildahl.cranberry"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1242"))
    func crasOwnAppAndWidgetMayStartIt() {
        #expect(MobileLaunchLink.mayStartMicrophone(sourceApplication: "dk.kildahl.cra"))
        #expect(MobileLaunchLink.mayStartMicrophone(sourceApplication: "dk.kildahl.cra.CraWidgets"))
    }
}
