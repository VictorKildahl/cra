import Testing
import Foundation
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
@testable import CraCore

/// Cra's own ask for Picture in Picture on a page whose player said no (`disablePictureInPicture`):
/// Netflix's does, so its video never opened (WebKit pages, GitHub #585).
@Suite struct PictureInPictureRequestTests {
    @Test func answersAsThePageGaveThem() {
        #expect(PictureInPictureRequest.Answer("ok") == .entered)
        #expect(PictureInPictureRequest.Answer("video") == .video)
        #expect(PictureInPictureRequest.Answer("none") == PictureInPictureRequest.Answer.none)
        #expect(PictureInPictureRequest.Answer(nil) == .lost)
        #expect(PictureInPictureRequest.Answer("NotAllowedError: denied") == .refused("NotAllowedError: denied"))
    }

    @Test func stepsAfterAnAnswer() {
        #expect(PictureInPictureRequest.step(after: .entered) == .done)
        // Only a page with a video is asked as a user gesture (#357).
        #expect(PictureInPictureRequest.step(after: .video) == .request)
        // A player in an iframe: the engine's request in every frame.
        #expect(PictureInPictureRequest.step(after: .none) == .frames)
        #expect(PictureInPictureRequest.step(after: .lost) == .frames)
        #expect(PictureInPictureRequest.step(after: .refused("NotAllowedError: denied")) == .report("NotAllowedError: denied"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/585"))
    func anAskThatOpensNothingSaysWhy() {
        // The user's ask on Netflix did nothing and the log had no line of it.
        #expect(PictureInPictureRequest.logLine(.none, automatic: false) == "has no video for Picture in Picture")
        #expect(PictureInPictureRequest.logLine(.lost, automatic: false) == "did not answer the Picture in Picture request")
        #expect(PictureInPictureRequest.logLine(.refused("InvalidStateError: no"), automatic: true) == "refuses Picture in Picture: InvalidStateError: no")
        // Leaving a tab without a video is every tab switch: nothing to say.
        #expect(PictureInPictureRequest.logLine(.none, automatic: true) == nil)
        #expect(PictureInPictureRequest.logLine(.lost, automatic: true) == nil)
        #expect(PictureInPictureRequest.logLine(.entered, automatic: false) == nil)
        #expect(PictureInPictureRequest.logLine(.video, automatic: false) == nil)
    }

    #if canImport(JavaScriptCore)
    /// A page with these videos (JavaScript object literals), and what `script` answers there.
    /// `asked` then holds what each video was asked: "std" (requestPictureInPicture) or "webkit"
    /// (webkitSetPresentationMode).
    private func run(_ script: String, videos: String, inPictureInPicture: Bool = false,
                     chromium: Bool = false, after: String = "") -> (answer: String, asked: String) {
        let context = JSContext()!
        context.evaluateScript("""
        var asked = [], answer = 'pending', chromium = \(chromium);
        const video = o => Object.assign({
          disablePictureInPicture: false, readyState: 4, paused: false, ended: false, muted: false, volume: 1, videoWidth: 1920,
          width: 1280, height: 720, refuses: null, webkit: true,
          getBoundingClientRect() { return { width: this.width, height: this.height }; },
          on: {},
          addEventListener(event, f) { this.on[event] = f; },
          removeEventListener(event, f) { if (this.on[event] === f) delete this.on[event]; },
          requestPictureInPicture() {
            asked.push('std:' + this.name);
            if (chromium && this.disablePictureInPicture) return Promise.reject({ name: 'InvalidStateError', message: 'opted out' });
            return this.refuses ? Promise.reject({ name: this.refuses, message: 'no' }) : Promise.resolve({});
          },
          webkitSupportsPresentationMode(mode) { return this.webkit && mode === 'picture-in-picture'; },
          webkitSetPresentationMode(mode) { asked.push('webkit:' + this.name + ':' + mode); },
        }, o);
        const videos = (\(videos)).map(video);
        var document = { pictureInPictureElement: \(inPictureInPicture ? "videos[0]" : "null"), querySelectorAll: () => videos };
        """)
        context.evaluateScript("Promise.resolve(\(script)).then(v => { answer = v; });")
        if !after.isEmpty { context.evaluateScript(after) }
        return (context.evaluateScript("answer").toString(), context.evaluateScript("asked.join()").toString())
    }

    /// Netflix's video: playing aloud, full size, made with `disablePictureInPicture`.
    private let netflix = "[{ name: 'film', disablePictureInPicture: true }]"

    @Test(.bug("https://github.com/crabrowser/cra/issues/585"))
    func optedOutVideoIsFoundAndAskedOnAWebKitPage() {
        let look = PictureInPictureRequest.script(engine: .webKit, automatic: false, request: false)
        #expect(run(look, videos: netflix) == ("video", ""))
        let ask = PictureInPictureRequest.script(engine: .webKit, automatic: false, request: true)
        #expect(run(ask, videos: netflix) == ("ok", "std:film"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/585"))
    func aWebKitThatRefusesAnOptedOutVideoIsAskedItsOwnWay() {
        // The standard request held to the attribute: WebKit's presentation mode, as Safari's menu.
        let ask = PictureInPictureRequest.script(engine: .webKit, automatic: false, request: true)
        #expect(run(ask, videos: "[{ name: 'film', disablePictureInPicture: true, refuses: 'InvalidStateError' }]")
                == ("ok", "std:film,webkit:film:picture-in-picture"))
        // A video the page didn't opt out keeps its refusal: that is another matter (no gesture, no track).
        #expect(run(ask, videos: "[{ name: 'film', refuses: 'NotAllowedError' }]") == ("NotAllowedError: no", "std:film"))
        // No presentation mode to fall back on: the refusal stands.
        #expect(run(ask, videos: "[{ name: 'film', disablePictureInPicture: true, refuses: 'InvalidStateError', webkit: false }]")
                == ("InvalidStateError: no", "std:film"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/585"))
    func leavingAWebKitTabTakesAnOptedOutVideo() {
        // Netflix's film, playing aloud as its tab is left: out it goes, as any other video.
        #expect(run(PictureInPictureRequest.script(engine: .webKit, automatic: true, request: false), videos: netflix) == ("video", ""))
        #expect(run(PictureInPictureRequest.script(engine: .webKit, automatic: true, request: true), videos: netflix) == ("ok", "std:film"))
        // Still only one that plays aloud: a muted preview stays in its page.
        #expect(run(PictureInPictureRequest.script(engine: .webKit, automatic: true, request: false),
                    videos: "[{ name: 'preview', disablePictureInPicture: true, muted: true }]") == ("none", ""))
    }

    /// #2320 item 31: Arc floats a playing video whose page opted out; Cra did only once the page cleared the flag.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func optedOutVideoIsTakenOnAChromiumPage() {
        for automatic in [false, true] {
            let look = PictureInPictureRequest.script(engine: .chromium, automatic: automatic, request: false)
            #expect(run(look, videos: netflix, chromium: true) == ("video", ""))
            let ask = PictureInPictureRequest.script(engine: .chromium, automatic: automatic, request: true)
            // The look leaves the page as it is; the ask takes the flag off, and the video home puts it back.
            let flag = "asked.push(videos[0].disablePictureInPicture);"
            #expect(run(look, videos: netflix, chromium: true, after: flag) == ("video", "true"))
            #expect(run(ask, videos: netflix, chromium: true, after: flag) == ("ok", "std:film,false"))
            #expect(run(ask, videos: netflix, chromium: true, after: "videos[0].on.leavepictureinpicture();" + flag) == ("ok", "std:film,true"))
        }
        // Only a video that plays aloud is taken as its tab is left.
        let leave = PictureInPictureRequest.script(engine: .chromium, automatic: true, request: true)
        #expect(run(leave, videos: "[{ name: 'film', disablePictureInPicture: true, paused: true }]", chromium: true) == ("none", ""))
        #expect(run(leave, videos: "[{ name: 'preview', disablePictureInPicture: true, muted: true }]", chromium: true) == ("none", ""))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aRefusedChromiumVideoKeepsItsPagesFlag() {
        let ask = PictureInPictureRequest.script(engine: .chromium, automatic: true, request: true)
        let state = "asked.push(videos[0].disablePictureInPicture, Object.keys(videos[0].on).length);"
        #expect(run(ask, videos: "[{ name: 'film', disablePictureInPicture: true, refuses: 'NotAllowedError' }]", chromium: true, after: state)
                == ("NotAllowedError: no", "std:film,true,0"))
        // A video its page didn't opt out is asked as before, and never gets the flag.
        #expect(run(ask, videos: "[{ name: 'film' }]", chromium: true, after: state) == ("ok", "std:film,false,0"))
    }

    @Test func picksThePlayingThenTheLargestVideo() {
        for engine in [PictureInPictureRequest.Engine.chromium, .webKit] {
            let ask = PictureInPictureRequest.script(engine: engine, automatic: false, request: true)
            let videos = "[{ name: 'paused', paused: true, width: 1920, height: 1080 }, { name: 'small', width: 320, height: 180 }, { name: 'large' }]"
            #expect(run(ask, videos: videos) == ("ok", "std:large"), "\(engine)")
            #expect(run(ask, videos: "[{ name: 'unloaded', readyState: 0 }]") == ("none", ""), "\(engine)")
            #expect(run(ask, videos: "[]") == ("none", ""), "\(engine)")
            // Already out: nothing is asked again.
            #expect(run(ask, videos: "[{ name: 'film' }]", inPictureInPicture: true) == ("ok", ""), "\(engine)")
        }
    }

    @Test func leavingATabTakesOnlyAVideoPlayingAloud() {
        for engine in [PictureInPictureRequest.Engine.chromium, .webKit] {
            let look = PictureInPictureRequest.script(engine: engine, automatic: true, request: false)
            #expect(run(look, videos: "[{ name: 'film' }]") == ("video", ""), "\(engine)")
            for quiet in ["muted: true", "volume: 0", "paused: true", "ended: true", "videoWidth: 0", "width: 160, height: 90"] {
                #expect(run(look, videos: "[{ name: 'preview', \(quiet) }]") == ("none", ""), "\(engine) \(quiet)")
            }
        }
    }
    #endif
}
