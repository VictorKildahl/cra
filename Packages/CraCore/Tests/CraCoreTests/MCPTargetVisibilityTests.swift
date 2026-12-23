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

    @Test(.bug("https://github.com/crabrowser/cra/issues/1717"))
    func aFieldThatShowsInsideAHiddenBlockIsVisible() {
        // Gmail's compose window: a block at visibility: hidden, its fields at visibility: visible. Visibility is
        // inherited and a descendant can turn it back on, so the field shows and takes input.
        #expect(visible([("visible", 1), ("hidden", 1), ("visible", 1)]))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1717"))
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

    @Test func hitPointPiercesClosedAndNestedShadowRootsWhilePreservingOcclusion() {
        let context = JSContext()!
        context.evaluateScript("""
        class ShadowRoot {
          constructor(host, hit, active, stack) {
            this.host = host;
            this._hit = hit;
            this._stack = stack || null;
            this.activeElement = active || null;
          }
          elementFromPoint() { return this._hit; }
          elementsFromPoint() { return this._stack || (this._hit ? [this._hit] : []); }
        }
        const innerWidth = 800, innerHeight = 600;
        let document = {elementFromPoint() { return null; }, activeElement: null};
        \(MCPTargetVisibility.shadowTreeScript)
        \(MCPTargetVisibility.hitPointScript)
        const box = {left: 10, top: 10, right: 110, bottom: 50};
        function makeEl(id, opts = {}) {
          return {
            id,
            tagName: opts.tagName || 'DIV',
            parentNode: opts.parent || null,
            shadowRoot: opts.openShadow || null,
            labels: opts.labels || [],
            _root: opts.root || document,
            _slots: opts.slots || [],
            getRootNode() { return this._root; },
            getClientRects() { return opts.rects || [box]; },
            querySelectorAll(sel) { return sel === 'slot' ? this._slots : []; }
          };
        }
        function runCases() {
          const out = {};
          // 1. Single closed shadow root: uncovered vs outer doc overlay vs internal shadow overlay.
          const h1 = makeEl('h1');
          const sr1 = new ShadowRoot(h1, null);
          const btn1 = makeEl('btn1', {tagName: 'BUTTON', parent: sr1, root: sr1});
          const cover1 = makeEl('cover1', {parent: sr1, root: sr1});
          const modal = makeEl('modal');
          sr1._hit = btn1;
          document = {elementFromPoint: () => h1, activeElement: null};
          out.singleUncovered = hitPoint(btn1).covered === false;
          document = {elementFromPoint: () => modal, activeElement: null};
          out.singleOuterModalCovered = hitPoint(btn1).covered === true;
          sr1._hit = cover1;
          document = {elementFromPoint: () => h1, activeElement: null};
          out.singleInnerOverlayCovered = hitPoint(btn1).covered === true;

          // 2. Nested closed -> open -> closed shadow roots: uncovered, mid overlay, outer overlay.
          const outerHost = makeEl('outer');
          const outerSR = new ShadowRoot(outerHost, null);
          const midHost = makeEl('mid', {parent: outerSR, root: outerSR});
          const midSR = new ShadowRoot(midHost, null);
          midHost.shadowRoot = midSR;
          const innerHost = makeEl('inner', {parent: midSR, root: midSR});
          const innerSR = new ShadowRoot(innerHost, null);
          const deepBtn = makeEl('deepBtn', {tagName: 'BUTTON', parent: innerSR, root: innerSR});
          const midOverlay = makeEl('midOverlay', {parent: midSR, root: midSR});
          outerSR._hit = midHost;
          midSR._hit = innerHost;
          innerSR._hit = deepBtn;
          document = {elementFromPoint: () => outerHost, activeElement: null};
          out.nestedUncovered = hitPoint(deepBtn).covered === false;
          midSR._hit = midOverlay;
          out.nestedMidOverlayCovered = hitPoint(deepBtn).covered === true;
          midSR._hit = innerHost;
          document = {elementFromPoint: () => modal, activeElement: null};
          out.nestedOuterModalCovered = hitPoint(deepBtn).covered === true;

          // 3. Slotted light-DOM content inside a closed shadow root button, plus unrelated named-slot overlay.
          const slotHost = makeEl('slotHost');
          const slotSR = new ShadowRoot(slotHost, null);
          const lightLabel = makeEl('lightLabel', {parent: slotHost, root: document});
          const lightSpan = makeEl('lightSpan', {parent: lightLabel, root: document});
          const namedOverlay = makeEl('namedOverlay', {parent: slotHost, root: document});
          const btnSlot = {tagName: 'SLOT', assignedElements: () => [lightLabel]};
          const slotBtn = makeEl('slotBtn', {tagName: 'BUTTON', parent: slotSR, root: slotSR, slots: [btnSlot]});
          slotSR._hit = slotBtn;
          document = {elementFromPoint: () => lightSpan, activeElement: null};
          out.slottedContentUncovered = hitPoint(slotBtn).covered === false;
          document = {elementFromPoint: () => namedOverlay, activeElement: null};
          out.unrelatedNamedSlotOverlayCovered = hitPoint(slotBtn).covered === true;
          document = {elementFromPoint: () => modal, activeElement: null};
          out.slottedOuterModalCovered = hitPoint(slotBtn).covered === true;

          // 4. Label inside closed shadow root (allowLabels).
          const lblSR = new ShadowRoot(h1, null);
          const input = makeEl('inp', {tagName: 'INPUT', parent: lblSR, root: lblSR});
          const lbl = makeEl('lbl', {tagName: 'LABEL', parent: lblSR, root: lblSR});
          input.labels = [lbl];
          lblSR._hit = lbl;
          document = {elementFromPoint: () => h1, activeElement: null};
          out.closedLabelAllowed = hitPoint(input, true).covered === false;
          out.closedLabelDisallowed = hitPoint(input, false).covered === true;

          // 5. Bare text node slotted into a closed shadow button: Blink returns host from both
          // document.elementFromPoint and sr.elementFromPoint, while sr.elementsFromPoint[0] is the button.
          const textHost = makeEl('textHost');
          const textSR = new ShadowRoot(textHost, textHost);
          const textBtn = makeEl('textBtn', {tagName: 'BUTTON', parent: textSR, root: textSR});
          const textOverlay = makeEl('textOverlay', {parent: textSR, root: textSR});
          textSR._stack = [textBtn, textHost];
          document = {elementFromPoint: () => textHost, activeElement: null};
          out.bareTextSlottedUncovered = hitPoint(textBtn).covered === false;
          textSR._stack = [textOverlay, textBtn, textHost];
          out.bareTextSlottedOverlayCovered = hitPoint(textBtn).covered === true;

          // 6. Bare text slotted through 2+ nested closed shadow roots: innerSR.elementFromPoint retargets
          // the light-DOM text node to outerHost (!== innerHost), so elementsFromPoint must still run.
          const deepTextOuterHost = makeEl('deepTextOuterHost');
          const deepTextOuterSR = new ShadowRoot(deepTextOuterHost, deepTextOuterHost);
          const deepTextInnerHost = makeEl('deepTextInnerHost', {parent: deepTextOuterSR, root: deepTextOuterSR});
          const deepTextInnerSR = new ShadowRoot(deepTextInnerHost, deepTextOuterHost);
          const deepTextBtn = makeEl('deepTextBtn', {tagName: 'BUTTON', parent: deepTextInnerSR, root: deepTextInnerSR});
          deepTextOuterSR._stack = [deepTextInnerHost, deepTextOuterHost];
          deepTextInnerSR._stack = [deepTextBtn, deepTextOuterHost];
          document = {elementFromPoint: () => deepTextOuterHost, activeElement: null};
          out.nestedBareTextSlottedUncovered = hitPoint(deepTextBtn).covered === false;

          // 7. Unrelated closed host on top of target must still report covered.
          const alienHost = makeEl('alienHost');
          document = {elementFromPoint: () => alienHost, activeElement: null};
          out.alienClosedHostCovered = hitPoint(btn1).covered === true;

          return out;
        }
        """)
        let res = context.objectForKeyedSubscript("runCases").call(withArguments: []).toDictionary() as! [String: Bool]
        #expect(res["singleUncovered"] == true)
        #expect(res["singleOuterModalCovered"] == true)
        #expect(res["singleInnerOverlayCovered"] == true)
        #expect(res["nestedUncovered"] == true)
        #expect(res["nestedMidOverlayCovered"] == true)
        #expect(res["nestedOuterModalCovered"] == true)
        #expect(res["slottedContentUncovered"] == true)
        #expect(res["unrelatedNamedSlotOverlayCovered"] == true)
        #expect(res["slottedOuterModalCovered"] == true)
        #expect(res["closedLabelAllowed"] == true)
        #expect(res["closedLabelDisallowed"] == true)
        #expect(res["bareTextSlottedUncovered"] == true)
        #expect(res["bareTextSlottedOverlayCovered"] == true)
        #expect(res["nestedBareTextSlottedUncovered"] == true)
        #expect(res["alienClosedHostCovered"] == true)
    }

    @Test func deepActivePiercesClosedAndNestedShadowRootsAndDetectsSiblingFocus() {
        let context = JSContext()!
        context.evaluateScript("""
        class ShadowRoot {
          constructor(host, active) {
            this.host = host;
            this.activeElement = active || null;
          }
        }
        let document = {activeElement: null};
        \(MCPTargetVisibility.shadowTreeScript)
        function makeEl(id, root, openShadow) {
          return {id, shadowRoot: openShadow || null, getRootNode() { return root || document; }};
        }
        function runFocusCases() {
          const out = {};
          const h1 = makeEl('h1');
          const sr1 = new ShadowRoot(h1);
          const h2 = makeEl('h2', sr1);
          const sr2 = new ShadowRoot(h2);
          h2.shadowRoot = sr2;
          const h3 = makeEl('h3', sr2);
          const sr3 = new ShadowRoot(h3);
          const fieldA = makeEl('fieldA', sr3);
          const fieldB = makeEl('fieldB', sr3);
          const otherHost = makeEl('otherHost');

          const roots = shadowRoots(fieldA);
          document = {activeElement: h1};
          sr1.activeElement = h2;
          sr2.activeElement = h3;
          sr3.activeElement = fieldA;
          out.nestedClosedMatches = deepActive(roots) === fieldA;

          sr3.activeElement = fieldB;
          out.siblingInsideSameClosedDetectsMove = deepActive(roots) === fieldB;

          document = {activeElement: otherHost};
          out.focusMovedOutside = deepActive(roots) === otherHost;

          // Focus inside a descendant open shadow root of fieldA still drills into the descendant.
          const childSR = new ShadowRoot(fieldA);
          const childInput = makeEl('childInput', childSR);
          fieldA.shadowRoot = childSR;
          childSR.activeElement = childInput;
          document = {activeElement: h1};
          sr3.activeElement = fieldA;
          out.descendantOpenDrillsIn = deepActive(roots) === childInput;

          return out;
        }
        """)
        let res = context.objectForKeyedSubscript("runFocusCases").call(withArguments: []).toDictionary() as! [String: Bool]
        #expect(res["nestedClosedMatches"] == true)
        #expect(res["siblingInsideSameClosedDetectsMove"] == true)
        #expect(res["focusMovedOutside"] == true)
        #expect(res["descendantOpenDrillsIn"] == true)
    }
    #endif
}
