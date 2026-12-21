import Testing
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
import CraCore

/// The page-side check that refuses input to a target nobody can see (MCPInput's target checks).
@Suite struct MCPTargetVisibilityTests {
    #if canImport(JavaScriptCore)
    /// `visible` on a chain of stand-in elements, innermost first, each with its computed visibility and opacity.
    func visible(_ chain: [(visibility: String, opacity: Double)]) -> Bool {
        let context = JSContext()!
        context.evaluateScript("""
        class ShadowRoot {}
        const getComputedStyle = n => n.style;
        \(MCPTargetVisibility.script)
        function check(chain) {
          let parent = null;
          for (let i = chain.length - 1; i >= 0; i--) {
            parent = {style: chain[i], parentElement: parent, getRootNode() { return {}; }};
          }
          return visible(parent);
        }
        """)
        let chain = chain.map { ["visibility": $0.visibility, "opacity": String($0.opacity)] }
        return context.objectForKeyedSubscript("check").call(withArguments: [chain]).toBool()
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1717"))
    func aFieldThatShowsInsideAHiddenBlockIsVisible() {
        // Gmail's compose window: a block at visibility: hidden, its fields at visibility: visible. Visibility is
        // inherited and a descendant can turn it back on, so the field shows and takes input.
        #expect(visible([("visible", 1), ("hidden", 1), ("visible", 1)]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1717"))
    func aHiddenFieldOrATransparentBlockStillHides() {
        #expect(!visible([("hidden", 1), ("visible", 1)]))
        #expect(!visible([("collapse", 1)]))
        // Opacity multiplies down the tree: a block at 0 hides everything in it.
        #expect(!visible([("visible", 1), ("visible", 0)]))
        #expect(!visible([("visible", 0)]))
        #expect(visible([("visible", 1), ("visible", 0.5)]))
    }

    @Test func labelProxyResolvesHiddenRadioAndCheckboxToVisibleLabel() {
        let context = JSContext()!
        context.evaluateScript("""
        class ShadowRoot {}
        const getComputedStyle = n => n.style;
        const disabled = n => !!n.isDisabled;
        \(MCPTargetVisibility.script)
        \(MCPTargetVisibility.labelProxyScript)
        function resolveProxy(type, tag, labelVisible, labelDisabled, viaClosest) {
          const label = {
            id: 'lbl',
            isConnected: true,
            isDisabled: labelDisabled,
            style: {visibility: labelVisible ? 'visible' : 'hidden', opacity: '1'},
            parentElement: null,
            getRootNode() { return {}; }
          };
          const input = {
            tagName: tag,
            type,
            labels: viaClosest ? [] : [label],
            closest(sel) { return viaClosest && sel === 'label' ? label : null; }
          };
          const res = labelProxy(input);
          return res ? res.id : null;
        }
        """)
        let fn = context.objectForKeyedSubscript("resolveProxy")!
        #expect(fn.call(withArguments: ["radio", "INPUT", true, false, false]).toString() == "lbl")
        #expect(fn.call(withArguments: ["checkbox", "INPUT", true, false, true]).toString() == "lbl")
        #expect(fn.call(withArguments: ["radio", "INPUT", false, false, false]).isNull)
        #expect(fn.call(withArguments: ["radio", "INPUT", true, true, false]).isNull)
        #expect(fn.call(withArguments: ["text", "INPUT", true, false, false]).isNull)
        #expect(fn.call(withArguments: ["radio", "BUTTON", true, false, false]).isNull)
    }
    #endif
}
