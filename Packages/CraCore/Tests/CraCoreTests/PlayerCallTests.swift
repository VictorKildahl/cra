import CraCore
import Testing

/// The sidebar player's call card (#1054), as Arc 1.176.1's (measured 4 Dec 2026).
struct PlayerCallTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func aTabThatCapturesNothingHasNoCall() {
        #expect(PlayerCall.read(capturing: false, actions: ["togglemicrophone", "togglecamera"], microphone: "on", camera: "on") == nil,
                "handlers alone (Arc with a page that declares a call but captures nothing) make no call card")
        #expect(PlayerCall.read(capturing: false, actions: ["play", "pause"], microphone: nil, camera: nil) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func aMeetCallHasBothButtonsOn() {
        let call = PlayerCall.read(capturing: true, actions: ["togglemicrophone", "togglecamera", "hangup"], microphone: "on", camera: "on")
        #expect(call == PlayerCall(microphoneOn: true, cameraOn: true, canToggleMicrophone: true, canToggleCamera: true))
        #expect(call?.symbol(.microphone) == "mic" && call?.symbol(.camera) == "video.fill")
        #expect(call?.help(.microphone) == "Toggle Microphone" && call?.help(.camera) == "Toggle Camera")
        #expect(PlayerCall.Button.allCases == [.microphone, .camera], "microphone, then camera; no hang up, as in Arc")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func mutedAndCameraOffShowTheirSlash() {
        let call = PlayerCall.read(capturing: true, actions: ["togglemicrophone", "togglecamera"], microphone: "off", camera: "off")
        #expect(call?.symbol(.microphone) == "mic.slash")
        #expect(call?.symbol(.camera) == "video.slash.fill")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func aStateThePageNeverSetReadsAsOn() {
        let call = PlayerCall.read(capturing: true, actions: ["togglemicrophone", "togglecamera"], microphone: nil, camera: nil)
        #expect(call?.microphoneOn == true && call?.cameraOn == true)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func aCaptureWithoutHandlersHasBothButtonsDimmed() {
        let call = PlayerCall.read(capturing: true, actions: [], microphone: nil, camera: nil)
        #expect(call != nil, "Arc shows a capturing tab's card even when the page handles no call action")
        #expect(call?.enabled(.microphone) == false && call?.enabled(.camera) == false)
        #expect(call?.help(.microphone) == "" && call?.help(.camera) == "", "dimmed buttons have no tooltip")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func eachButtonRunsItsMediaSessionAction() {
        #expect(PlayerCall.Button.microphone.rawValue == "togglemicrophone")
        #expect(PlayerCall.Button.camera.rawValue == "togglecamera")
        let call = PlayerCall.read(capturing: true, actions: ["togglemicrophone"], microphone: "off", camera: nil)
        #expect(call?.enabled(.microphone) == true && call?.enabled(.camera) == false)
    }
}

/// When a call's card comes and goes (#1054).
struct PlayerCallCardTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func aCaptureMakesTheCard() {
        #expect(PlayerCall.cardChange(capturing: true, hasCard: false, madeByCall: false) == .make)
        #expect(PlayerCall.cardChange(capturing: true, hasCard: true, madeByCall: false) == .none, "a music card becomes the call's")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1054")) func theCallsOwnCardLeavesWithIt() {
        #expect(PlayerCall.cardChange(capturing: false, hasCard: true, madeByCall: true) == .remove)
        #expect(PlayerCall.cardChange(capturing: false, hasCard: true, madeByCall: false) == .none, "a music card stays a music card")
        #expect(PlayerCall.cardChange(capturing: false, hasCard: false, madeByCall: false) == .none)
    }
}
