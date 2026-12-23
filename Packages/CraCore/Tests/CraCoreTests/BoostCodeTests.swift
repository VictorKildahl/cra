import Foundation
import Testing
@testable import CraCore

struct BoostCodeTests {
    @Test func cssColors() {
        #expect(BoostCode.CSSColor("#abc")?.literal == "#aabbcc")
        #expect(BoostCode.CSSColor("#FA5B")?.literal == "#ffaa55bb")
        #expect(BoostCode.CSSColor("#8700ed")?.literal == "#8700ed")
        #expect(BoostCode.CSSColor("#5162bd00")?.literal == "#5162bd00")
        #expect(BoostCode.CSSColor("#fafaf") == nil)
        #expect(BoostCode.CSSColor("#xxxx") == nil)
        let spans = BoostCode.css.spans("#abc { color: #abc; background: #abcd; /* #abc */ }")
        #expect(spans.filter { $0.kind == .hex }.count == 2)
    }

    @Test func important() {
        let css = BoostCode.css
        for start in ["!", "!i", "!IMP", "imp"] {
            let line = "article { display: none " + start
            #expect(css.suggestions(line) == ["!important"])
            #expect(css.prefix(line) == start)
        }
        #expect(css.suggestions("a { color: red!imp") == ["!important"])
        #expect(css.suggestions("a { color: red !important").isEmpty)
        #expect(css.suggestions("a { color: red !important !").isEmpty)
        #expect(css.suggestions("a { !im").isEmpty)
        #expect(css.suggestions("a { color: !").isEmpty)
        #expect(css.suggestions("a { /* color: red !im").isEmpty)
        #expect(css.suggestions("a { content: 'text !").isEmpty)
        #expect(css.suggestions("a { background: url(x!").isEmpty)
        #expect(css.suggestions("a { opacity: .8; color: var(--ink) !").first == "!important")
        #expect(!BoostCode.js.suggestions("if (!im").contains("!important"))
        #expect(css.spans("a { color: red !important; }").last?.kind == .keyword)
    }

    @Test func cssCompletion() {
        let css = BoostCode.css
        #expect(css.suggestions("article { bac").first == "background-color")
        #expect(css.suggestions("article { display: ").contains("flex"))
        #expect(css.suggestions("body { /* dis").isEmpty)
        #expect(css.suggestions("a { content: \"col").isEmpty)
        #expect(css.suggestions("a { color: red; dis").first == "display")
        #expect(css.suggestions("a { color: red; }").isEmpty)
    }

    @Test func javascriptCompletion() {
        #expect(BoostCode.js.suggestions("document.").contains("querySelector"))
        #expect(BoostCode.js.suggestions("console.lo") == ["log"])
        #expect(BoostCode.js.suggestions("const node = 1; no").contains("node"))
        #expect(BoostCode.js.suggestions("// document.").isEmpty)
    }

    @Test func syntax() {
        let css = "/* 🌴 */ article { color: #fed; }"
        let spans = BoostCode.css.spans(css)
        #expect(spans.map(\.kind) == [.comment, .selector, .property, .hex])
        #expect((css as NSString).substring(with: spans.last!.range) == "#fed")
        #expect(BoostCode.js.spans("const el = document.querySelector('a'); // test").map(\.kind) == [.keyword, .string, .comment])
    }
}
