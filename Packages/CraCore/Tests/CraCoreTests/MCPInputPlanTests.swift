import CraCore
import Foundation
import Testing

struct MCPInputPlanTests {
    @Test func movementIsBoundedAndEndsAtTarget() throws {
        for variation in [-1.0, 0, 0.2, 0.8, 1, 2] {
            for end in [CGPoint.zero, CGPoint(x: 20, y: 40), CGPoint(x: 2000, y: 1200)] {
                let steps = MCPInputPlan.movement(from: .zero, to: end, variation: variation)
                #expect(steps.count >= 4 && steps.count <= 15)
                #expect(try #require(steps.last).point == end)
                #expect(steps.allSatisfy { $0.point.x.isFinite && $0.point.y.isFinite && $0.delay > 0 })
                let total = steps.reduce(0) { $0 + $1.delay }
                // Quick enough that a click isn't a wait, long enough to cross hover targets.
                #expect(total >= 0.059 && total <= 0.241)
            }
        }
        let straight = MCPInputPlan.movement(from: .zero, to: CGPoint(x: 200, y: 0), variation: 0.5)
        #expect(straight.allSatisfy { $0.point.y == 0 })
        #expect(zip(straight, straight.dropFirst()).allSatisfy { $0.point.x < $1.point.x })
        #expect(MCPInputPlan.movement(from: .zero, to: CGPoint(x: 200, y: 0), variation: 0).contains { $0.point.y != 0 })
    }

    @Test func pacingAndTextBounds() {
        #expect(MCPInputPlan.keyHold(-1) == 0.008)
        #expect(abs(MCPInputPlan.keyHold(2) - 0.025) < 0.000001)
        #expect(MCPInputPlan.keyGap(0) == 0.006)
        #expect(abs(MCPInputPlan.keyGap(1) - 0.030) < 0.000001)
        #expect(MCPInputPlan.clickHold(0) == 0.030)
        #expect(abs(MCPInputPlan.clickHold(1) - 0.070) < 0.000001)
        for text in ["", "Mäx 🦊", "line\nline", String(repeating: "a", count: 20_000)] { #expect(MCPInputPlan.validText(text)) }
        for text in ["\t", "\r", "\0", "\u{7f}", String(repeating: "a", count: 20_001), String(repeating: "é", count: 50_001)] { #expect(!MCPInputPlan.validText(text)) }
    }

    @Test func shortTextIsTypedLongTextInserted() {
        #expect(MCPInputPlan.typesKeys(String(repeating: "a", count: 100)))
        #expect(!MCPInputPlan.typesKeys(String(repeating: "a", count: 101)))
        // A family emoji is several pieces; the limit counts pieces, not characters.
        #expect(!MCPInputPlan.typesKeys(String(repeating: "👨‍👩‍👧‍👦", count: 30)))
        #expect(MCPInputPlan.durationBudget(text: String(repeating: "a", count: 100)) <= 100)
        #expect(MCPInputPlan.durationBudget(text: String(repeating: "a", count: 20_000)) == 60)
    }

    @Test func anyKeyAndMacEditingCommands() {
        for key in ["Enter", "Space", "F5", "F12", "k", "K", "7", "/", "?"] { #expect(MCPInputPlan.pressable(key)) }
        for key in ["", "kk", "Hyper", "🦊", "\t", "F13"] { #expect(!MCPInputPlan.pressable(key)) }
        #expect(MCPInputPlan.editingCommands(key: "a", modifiers: 4) == ["selectAll"])
        #expect(MCPInputPlan.editingCommands(key: "z", modifiers: 4) == ["undo"])
        #expect(MCPInputPlan.editingCommands(key: "z", modifiers: 12) == ["redo"])
        #expect(MCPInputPlan.editingCommands(key: "ArrowLeft", modifiers: 4) == ["moveToBeginningOfLine"])
        #expect(MCPInputPlan.editingCommands(key: "ArrowRight", modifiers: 12) == ["moveToEndOfLineAndModifySelection"])
        #expect(MCPInputPlan.editingCommands(key: "Backspace", modifiers: 1) == ["deleteWordBackward"])
        // ⌘K is a page shortcut, not an editing command; Control+A stays the page's too.
        #expect(MCPInputPlan.editingCommands(key: "k", modifiers: 4).isEmpty)
        #expect(MCPInputPlan.editingCommands(key: "a", modifiers: 2).isEmpty)
    }

    @Test func keyIdentity() {
        #expect(MCPInputPlan.textKey("a")?.code == "KeyA")
        #expect(MCPInputPlan.textKey("A")?.virtual == 65)
        #expect(MCPInputPlan.textKey("A")?.modifiers == 8)
        #expect(MCPInputPlan.textKey("A")?.unmodified == "a")
        #expect(MCPInputPlan.textKey("7")?.code == "Digit7")
        #expect(MCPInputPlan.textKey("!")?.code == "Digit1")
        #expect(MCPInputPlan.textKey("!")?.modifiers == 8)
        #expect(MCPInputPlan.textKey("/")?.code == "Slash")
        #expect(MCPInputPlan.textKey("?")?.modifiers == 8)
        #expect(MCPInputPlan.textKey(" ")?.modifiers == 0)
        #expect(MCPInputPlan.textKey("🦊") == nil)
        #expect(MCPInputPlan.textKey("ä") == nil)
        #expect(MCPInputPlan.textKey("\t") == nil)
        #expect(MCPInputPlan.keys["Enter"]?.virtual == 13)
        #expect(MCPInputPlan.keys["F999"] == nil)
    }

    @Test func inputSchemaAndDeadline() throws {
        for name in MCPProtocol.inputTools {
            var args: [String: Any] = ["tabId": "id", "selector": "#target"]
            if name == "page_fill" || name == "page_type" { args["text"] = "Mäx 🦊" }
            if name == "page_press" { args["key"] = "Enter" }
            if name == "page_scroll" { args["dy"] = 500 }
            if name == "page_select" { args["value"] = "two" }
            if name == "page_drag" { args["targetSelector"] = "#drop" }
            if name == "page_upload" { args["paths"] = ["/tmp/sample.txt"] }
            #expect(MCPProtocol.validate(name: name, arguments: args))
            args["selector"] = ""
            #expect(!MCPProtocol.validate(name: name, arguments: args))
            args["selector"] = "#target"; args["ref"] = "e-1"
            #expect(MCPProtocol.problem(name: name, arguments: args) == "Give one target: ref, selector or x/y.")
            args.removeValue(forKey: "ref")
            args["selector"] = String(repeating: "x", count: 2049)
            #expect(!MCPProtocol.validate(name: name, arguments: args))
            let request = try JSONSerialization.data(withJSONObject: ["method": "tools/call", "params": ["name": name]])
            #expect(MCPProtocol.responseTimeout(request) == 120)
        }
        #expect(!MCPProtocol.validate(name: "page_fill", arguments: ["tabId": "id", "selector": "input", "text": "\t"]))
        #expect(!MCPProtocol.validate(name: "page_press", arguments: ["tabId": "id", "selector": "input", "key": "F999"]))
        #expect(MCPProtocol.validate(name: "page_press", arguments: ["tabId": "id", "key": "k", "modifiers": "Meta"]))
        #expect(MCPProtocol.responseTimeout(Data()) == 20)
        #expect(MCPProtocol.responseTimeout(Data(#"{"method":"ping"}"#.utf8)) == 20)

        func screenshotTimeout(_ arguments: [String: Any]) throws -> Double {
            let data = try JSONSerialization.data(withJSONObject: ["method": "tools/call", "params": ["name": "page_screenshot", "arguments": arguments]])
            return MCPProtocol.responseTimeout(data)
        }
        #expect(try screenshotTimeout(["tabId": "id"]) == 20)
        #expect(try screenshotTimeout(["tabId": "id", "fullPage": false, "format": "jpeg"]) == 20)
        #expect(try screenshotTimeout(["tabId": "id", "fullPage": 1]) == 20)
        #expect(try screenshotTimeout(["tabId": "id", "format": "png"]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "ref": "e-1"]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "selector": "#hero"]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "selector": "#hero", "format": "png"]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "fullPage": true]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "nativeResolution": true]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "nativeResolution": true, "format": "jpeg"]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "nativeResolution": false]) == 20)
        #expect(try screenshotTimeout(["tabId": "id", "saveToFile": true]) == 120)
        #expect(try screenshotTimeout(["tabId": "id", "saveToFile": false]) == 20)
    }

    @Test func inputFastPathDecisions() {
        #expect(!MCPInputPlan.needsScrollIntoView(scrollRequested: true, inViewport: true, hasHitPoint: true))
        #expect(MCPInputPlan.needsScrollIntoView(scrollRequested: true, inViewport: false, hasHitPoint: true))
        #expect(MCPInputPlan.needsScrollIntoView(scrollRequested: true, inViewport: true, hasHitPoint: false))
        #expect(MCPInputPlan.needsScrollIntoView(scrollRequested: true, inViewport: false, hasHitPoint: false))
        #expect(!MCPInputPlan.needsScrollIntoView(scrollRequested: false, inViewport: false, hasHitPoint: false))

        #expect(MCPInputPlan.canReusePreparedHitPoint(hasHitPoint: true, covered: false))
        #expect(!MCPInputPlan.canReusePreparedHitPoint(hasHitPoint: true, covered: true))
        #expect(!MCPInputPlan.canReusePreparedHitPoint(hasHitPoint: false, covered: false))

        #expect(!MCPInputPlan.needsClearBeforeFill(existingValue: ""))
        #expect(MCPInputPlan.needsClearBeforeFill(existingValue: " "))
        #expect(MCPInputPlan.needsClearBeforeFill(existingValue: "hello"))
    }

    @Test func moveSettleStepDecisions() {
        let end = CGPoint(x: 100, y: 200)
        // Constants match bounded settle contract.
        #expect(MCPInputPlan.moveTolerance == 2)
        #expect(MCPInputPlan.moveSettleBudgetMs == 300)
        #expect(MCPInputPlan.moveSettlePollMs == 45)

        // Exact tolerance boundary: |dx| or |dy| strictly < 2 passes, == 2 fails.
        #expect(MCPInputPlan.withinMoveTolerance(end, CGPoint(x: 101.99, y: 198.01)))
        #expect(!MCPInputPlan.withinMoveTolerance(end, CGPoint(x: 102, y: 200)))
        #expect(!MCPInputPlan.withinMoveTolerance(end, CGPoint(x: 100, y: 198)))
        #expect(!MCPInputPlan.withinMoveTolerance(end, CGPoint(x: CGFloat.nan, y: 200)))
        #expect(!MCPInputPlan.withinMoveTolerance(end, CGPoint(x: CGFloat.infinity, y: 200)))
        #expect(!MCPInputPlan.withinMoveTolerance(CGPoint(x: -CGFloat.infinity, y: 200), end))

        let cases: [(String, CGPoint, CGPoint, CGPoint, Int, Bool, MCPInputPlan.MoveSettleAction)] = [
            // Stationary fast path: 0 delay, no realign.
            ("stationary exact", end, end, end, 0, true, .settled(point: end, realign: false)),
            ("stationary within tolerance", end, end, CGPoint(x: 101.5, y: 198.5), 0, true, .settled(point: CGPoint(x: 101.5, y: 198.5), realign: false)),
            ("stationary without retry", end, end, CGPoint(x: 101.9, y: 200), 0, false, .settled(point: CGPoint(x: 101.9, y: 200), realign: false)),
            // Moved on first sample.
            ("moved boundary retry", end, end, CGPoint(x: 102, y: 200), 0, true, .retry(delayMs: 45)),
            ("moved without retry (drag)", end, end, CGPoint(x: 102, y: 200), 0, false, .fail),
            ("moved with negative elapsed clamped", end, end, CGPoint(x: 130, y: 200), -10, true, .retry(delayMs: 45)),
            // Moved then settled elsewhere -> realign.
            ("settled elsewhere realigns", end, CGPoint(x: 140, y: 200), CGPoint(x: 141, y: 200.5), 90, true, .settled(point: CGPoint(x: 141, y: 200.5), realign: true)),
            // Jitter back to origin: first return waits for confirmation, second settles without realign.
            ("return to origin confirms stability", end, CGPoint(x: 140, y: 200), CGPoint(x: 100.5, y: 200), 45, true, .retry(delayMs: 45)),
            ("settled back at origin skips realign", end, CGPoint(x: 100.5, y: 200), CGPoint(x: 100.2, y: 200.1), 90, true, .settled(point: CGPoint(x: 100.2, y: 200.1), realign: false)),
            // Budget clamping and exhaustion.
            ("final partial poll clamped to remaining", end, CGPoint(x: 140, y: 200), CGPoint(x: 160, y: 200), 280, true, .retry(delayMs: 20)),
            ("budget exhausted at 300ms", end, CGPoint(x: 140, y: 200), CGPoint(x: 160, y: 200), 300, true, .fail),
            ("budget exceeded past 300ms", end, CGPoint(x: 140, y: 200), CGPoint(x: 160, y: 200), 345, true, .fail),
            // Non-finite coordinates always fail.
            ("observed NaN fails", end, end, CGPoint(x: CGFloat.nan, y: 200), 0, true, .fail),
            ("observed infinity fails", end, end, CGPoint(x: 100, y: CGFloat.infinity), 0, true, .fail),
            ("previous NaN fails", end, CGPoint(x: CGFloat.nan, y: 200), end, 45, true, .fail),
            ("end infinity fails", CGPoint(x: -CGFloat.infinity, y: 200), end, end, 0, true, .fail),
        ]

        for (label, aimedAt, previous, observed, elapsedMs, allowRetry, expected) in cases {
            let actual = MCPInputPlan.moveSettleStep(aimedAt: aimedAt, previous: previous, observed: observed,
                                                     elapsedMs: elapsedMs, allowRetry: allowRetry)
            #expect(actual == expected, "\(label): expected \(expected), got \(actual)")
        }
    }

    @Test func mouseConfirmedAcceptsPointerdownTriggersWithoutFalsePositives() {
        #expect(MCPInputPlan.mouseConfirmed(counts: ["mousedown": 1, "mouseup": 1, "click": 1], button: "left", clickCount: 1))
        #expect(MCPInputPlan.mouseConfirmed(counts: ["pointerdown": 1, "pointerup": 1], button: "left", clickCount: 1))
        #expect(MCPInputPlan.mouseConfirmed(counts: ["pointerdown": 1, "mousedown": 1], button: "left", clickCount: 1, pressHandled: true))
        #expect(!MCPInputPlan.mouseConfirmed(counts: ["pointerdown": 1], button: "left", clickCount: 1, pressHandled: false))
        #expect(!MCPInputPlan.mouseConfirmed(counts: [:], button: "left", clickCount: 1, pressHandled: true))
        #expect(!MCPInputPlan.mouseConfirmed(counts: ["pointerdown": 1, "pointerup": 1], button: "right", clickCount: 1))
        #expect(!MCPInputPlan.mouseConfirmed(counts: ["mousedown": 1, "mouseup": 1, "click": 1], button: "left", clickCount: 2))
        #expect(MCPInputPlan.mouseConfirmed(counts: ["mousedown": 1, "mouseup": 1, "click": 1, "dblclick": 1], button: "left", clickCount: 2))
    }

    @Test func cleanupMouseReleaseMatchesHeldButton() {
        #expect(MCPInputPlan.cleanupMouseRelease(button: nil) == nil)
        let cases: [(String, String)] = [
            ("left", "left"),
            ("right", "right"),
            ("middle", "middle"),
            ("", "left"),
            ("back", "left"),
        ]
        for (input, expectedButton) in cases {
            let params = MCPInputPlan.cleanupMouseRelease(button: input)
            #expect(params?["type"] as? String == "mouseReleased", "input \(input)")
            #expect(params?["x"] as? Int == -1, "input \(input)")
            #expect(params?["y"] as? Int == -1, "input \(input)")
            #expect(params?["button"] as? String == expectedButton, "input \(input)")
            #expect(params?["buttons"] as? Int == 0, "input \(input)")
            #expect(params?["clickCount"] as? Int == 1, "input \(input)")
        }
    }

    @Test func contextMenuSuppressionTrackerGuardsGenerationAndCleansUp() {
        #expect(MCPInputPlan.contextMenuSuppressMs == 600)
        var tracker = MCPInputPlan.ContextMenuSuppressionTracker<String>()
        #expect(tracker.activeCount == 0)
        let clearZero = tracker.shouldClear(token: 0, for: "a")
        let clearOne = tracker.shouldClear(token: 1, for: "a")
        #expect(!clearZero)
        #expect(!clearOne)

        // Single arm and matching clear leaves zero retained entries.
        let t1 = tracker.arm(for: "a")
        #expect(t1 != 0)
        #expect(tracker.activeCount == 1)
        let clearedT1 = tracker.shouldClear(token: t1, for: "a")
        #expect(clearedT1)
        #expect(tracker.activeCount == 0)
        let clearedT1Again = tracker.shouldClear(token: t1, for: "a")
        #expect(!clearedT1Again)

        // Overlapping arms on the same ID: stale token cannot clear the newer arm.
        let t2 = tracker.arm(for: "a")
        let t3 = tracker.arm(for: "a")
        #expect(t3 != t2)
        #expect(tracker.activeCount == 1)
        let clearedT2 = tracker.shouldClear(token: t2, for: "a")
        #expect(!clearedT2)
        #expect(tracker.activeCount == 1)
        let clearedT3 = tracker.shouldClear(token: t3, for: "a")
        #expect(clearedT3)
        #expect(tracker.activeCount == 0)

        // Cross-ID isolation: tokens only match their own ID.
        let ta = tracker.arm(for: "a")
        let tb = tracker.arm(for: "b")
        #expect(tracker.activeCount == 2)
        let clearedAonB = tracker.shouldClear(token: ta, for: "b")
        let clearedBonA = tracker.shouldClear(token: tb, for: "a")
        #expect(!clearedAonB)
        #expect(!clearedBonA)
        #expect(tracker.activeCount == 2)
        let clearedA = tracker.shouldClear(token: ta, for: "a")
        #expect(clearedA)
        #expect(tracker.activeCount == 1)
        let clearedB = tracker.shouldClear(token: tb, for: "b")
        #expect(clearedB)
        #expect(tracker.activeCount == 0)

        // ABA safety: after clear and re-arm on the same ID, the old token stays stale.
        let tOld = tracker.arm(for: "a")
        let clearedOld = tracker.shouldClear(token: tOld, for: "a")
        #expect(clearedOld)
        let tNew = tracker.arm(for: "a")
        #expect(tNew != tOld)
        let clearedOldAfterRearm = tracker.shouldClear(token: tOld, for: "a")
        #expect(!clearedOldAfterRearm)
        #expect(tracker.activeCount == 1)
        let clearedNew = tracker.shouldClear(token: tNew, for: "a")
        #expect(clearedNew)
        #expect(tracker.activeCount == 0)
    }
}
