#if canImport(JavaScriptCore)
import Foundation
import JavaScriptCore
import Testing
@testable import CraCore

/// The page side of Picture in Picture's subtitles (Discussion #2485), run in JavaScriptCore on stand-ins for a page's
/// window, video and player text. The real page is the scenario pip-subtitles.
@Suite struct PictureInPictureCaptionScriptTests {
    /// A page with a video that runs the script. `answers` holds what `ask(last)` got, once the subtitles differed.
    private final class Page {
        let context = JSContext()!

        /// `frame`: the page is an iframe, whose top window only takes messages (`posted`).
        init(frame: Bool = false) {
            context.evaluateScript("""
            var window = globalThis, posted = [], answers = [], observers = [];
            var top = \(frame) ? { postMessage: message => posted.push(message) } : globalThis;
            const target = o => Object.assign(o, {
              heard: {},
              addEventListener(name, f) { (this.heard[name] ??= []).push(f); },
              removeEventListener(name, f) { this.heard[name] = (this.heard[name] ?? []).filter(g => g !== f); },
              fire(name, event) { for (const f of [...(this.heard[name] ?? [])]) f(event); },
            });
            target(globalThis);
            class HTMLVideoElement {}
            class MutationObserver {
              constructor(changed) { this.changed = changed; observers.push(this); }
              observe(node) { this.node = node; }
              disconnect() { this.node = null; }
            }
            const changed = () => { for (const o of [...observers]) if (o.node) o.changed(); };
            const cue = text => ({ text });
            const track = (kind, mode, ...texts) => target({ kind, mode, activeCues: texts.map(cue) });
            const newVideo = (...tracks) => Object.assign(target(new HTMLVideoElement()), { textTracks: target(tracks) });
            // A player's element with text over the video; one that is hidden has no box.
            const line = (innerText, hidden) => ({ innerText, getClientRects: () => hidden ? [] : [1] });
            const enter = v => fire('enterpictureinpicture', { composedPath: () => [v] });
            const leave = v => fire('leavepictureinpicture', { composedPath: () => [v] });
            const ask = last => { __craCaptions.next(last).then(said => answers.push(JSON.parse(said))); };
            """)
            context.evaluateScript(PictureInPictureCaptionScript.source(channel: "c"))
            #expect(context.exception == nil)
        }

        @discardableResult func run(_ script: String) -> JSValue {
            let value = context.evaluateScript(script)!
            #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
            return value
        }

        var answers: [String] { run("answers").toArray() as? [String] ?? [] }
        /// The lines Cra draws for the last answer.
        var line: String { PictureInPictureCaptions.line(from: answers.last ?? "") }
    }

    @Test func aShowingTracksLinesAreAnsweredAsTheyChange() {
        let page = Page()
        page.run("ask('')")
        #expect(page.answers.isEmpty, "no video is out: the question waits")
        page.run("""
        var said = track('subtitles', 'showing', 'Where are you?', 'I am here.');
        var film = newVideo(track('subtitles', 'hidden', 'Hidden'), track('metadata', 'showing', 'Data'), said);
        enter(film);
        """)
        #expect(page.line == "Where are you?\nI am here.", "only subtitles and captions that show")
        page.run("ask(answers.at(-1))")
        page.run("film.fire('timeupdate')")
        #expect(page.answers.count == 1, "the same lines are no answer")
        page.run("said.activeCues = [cue('Next line')]; said.fire('cuechange')")
        #expect(page.line == "Next line")
        // Subtitles switched off in the player.
        page.run("ask(answers.at(-1)); said.mode = 'disabled'; film.textTracks.fire('change')")
        #expect(page.answers.count == 3)
        #expect(page.line == "")
    }

    @Test func theVideoThatLeavesTakesItsLinesWithIt() {
        let page = Page()
        page.run("""
        var said = track('captions', 'showing', 'Hello');
        var film = newVideo(said), other = newVideo();
        enter(film); ask('');
        """)
        #expect(page.line == "Hello")
        page.run("ask(answers.at(-1)); leave(other)")
        #expect(page.answers.count == 1, "another video's leaving changes nothing")
        page.run("leave(film)")
        #expect(page.answers == [#"["Hello",""]"#, ""])
        page.run("ask(''); said.activeCues = [cue('Later')]; said.fire('cuechange'); film.fire('timeupdate')")
        #expect(page.answers.count == 2, "a video back in its page isn't read")
    }

    @Test func aPlayersOwnTextIsReadWhereItShows() {
        let page = Page()
        page.run("""
        var lines = [line('First'), line('Second'), line('Off screen', true)], asked = [];
        var player = { querySelectorAll: selector => { asked.push(selector); return lines; } };
        var film = newVideo();
        film.parentNode = { querySelectorAll: () => [], parentNode: null, host: player };
        enter(film); ask('');
        """)
        #expect(page.line == "First\nSecond", "found past a shadow root, without the hidden line")
        for selector in PictureInPictureCaptionScript.players {
            #expect(page.run("asked[0]").toString().contains(selector))
        }
        page.run("ask(answers.at(-1)); lines = [line('Third')]; changed()")
        #expect(page.line == "Third", "read as the player changes it")
        page.run("ask(answers.at(-1)); leave(film)")
        #expect(page.run("observers.every(o => !o.node)").toBool(), "nothing is watched once the video is back")
    }

    @Test func aVideoInsideAShadowRootIsHeard() {
        let page = Page()
        page.run("""
        var root = target({}), film = newVideo(track('subtitles', 'showing', 'Inside'));
        fire('cs', { composedPath: () => [{ shadowRoot: root }] });
        root.fire('enterpictureinpicture', { composedPath: () => [film] });
        ask('');
        """)
        #expect(page.line == "Inside")
    }

    @Test func aFramesVideoTellsTheTopWindow() {
        let frame = Page(frame: true)
        frame.run("enter(newVideo(track('subtitles', 'showing', 'From the frame')))")
        #expect(frame.run("__craCaptions.next === undefined").toBool(), "only the top window is asked")
        let message = frame.run("JSON.stringify(posted)").toString()!
        let top = Page()
        top.run("ask(''); fire('message', { data: { channel: 'other', text: 'Not ours' } }); fire('message', { data: null })")
        #expect(top.answers.isEmpty, "a page's own messages aren't subtitles")
        top.run("for (const data of \(message)) fire('message', { data })")
        #expect(top.line == "From the frame")
    }

    @Test func theScriptRunsOncePerPage() {
        let page = Page()
        page.run("var first = __craCaptions")
        page.run(PictureInPictureCaptionScript.source(channel: "c"))
        #expect(page.run("first === __craCaptions && heard.enterpictureinpicture.length === 1").toBool())
    }
}
#endif
