import AppKit
import CraCore
import CraEngine
import Foundation

@main
enum MCPInputTests {
    private static var checks = 0
    private static var failures: [String] = []

    @MainActor
    static func main() async {
        await checkClickInterruptedReleasesExactButton(button: "right")
        await checkClickInterruptedReleasesExactButton(button: "middle")
        await checkClickInterruptedReleasesExactButton(button: "left")
        await checkClickNormalCompletionDoesNotCleanupRelease(button: "right")
        await checkClickInterruptedBeforePressDoesNotCleanupRelease()
        await checkStrokeInterruptedReleasesLeftEvenWithButtonArg()
        await checkStrokeHTMLDragRefusalClearsHeldButton()
        await checkStrokeNormalCompletionDoesNotCleanupRelease()
        await checkDragInterruptedReleasesLeftEvenWithButtonArg()
        await checkDragNormalCompletionDoesNotCleanupRelease()
        await checkFinishNavigationAfterReleaseReportsNavigation()
        if !failures.isEmpty {
            for message in failures { fputs("FAIL: \(message)\n", stderr) }
            fputs("MCP input: \(failures.count) failed, \(checks) checks\n", stderr)
            exit(1)
        }
        print("MCP input: \(checks) checks passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() { failures.append(message) }
    }

    private static func json(_ value: Any) -> String {
        let data = try! JSONSerialization.data(withJSONObject: value)
        return String(decoding: data, as: UTF8.self)
    }

    private static func cleanupReleases(in calls: [CraBrowser.Call]) -> [CraBrowser.Call] {
        calls.filter {
            $0.method == "Input.dispatchMouseEvent"
                && $0.params["type"] as? String == "mouseReleased"
                && ($0.params["x"] as? NSNumber)?.doubleValue == -1
                && ($0.params["y"] as? NSNumber)?.doubleValue == -1
        }
    }

    private static func escapeDowns(in calls: [CraBrowser.Call]) -> [CraBrowser.Call] {
        calls.filter {
            $0.method == "Input.dispatchKeyEvent"
                && $0.params["type"] as? String == "rawKeyDown"
                && $0.params["key"] as? String == "Escape"
        }
    }

    @MainActor
    private static func makeBaseHandler(browser: CraBrowser,
                                        counts: [String: Int] = [:],
                                        loaderID: @escaping () -> String = { "loader-1" },
                                        dragDataOnMove: String? = nil,
                                        onEvent: ((String, [String: Any]) -> Void)? = nil) {
        browser.handler = { method, params in
            onEvent?(method, params)
            switch method {
            case "Page.getLayoutMetrics":
                return (json(["cssVisualViewport": ["clientWidth": 800, "clientHeight": 600]]), nil)
            case "Page.getFrameTree":
                return (json(["frameTree": ["frame": ["id": "frame-1", "loaderId": loaderID()]]]), nil)
            case "Page.createIsolatedWorld":
                return (json(["executionContextId": 7]), nil)
            case "Runtime.evaluate":
                let expr = params["expression"] as? String ?? ""
                if expr.contains("requestAnimationFrame") { return (json(["result": ["value": 1]]), nil) }
                return (json(["result": ["objectId": "obj-\(UUID().uuidString)"]]), nil)
            case "Runtime.callFunctionOn":
                let fn = params["functionDeclaration"] as? String ?? ""
                if fn.contains("elementFromPoint") && fn.contains("innerText") {
                    return (json(["result": ["value": ["tag": "DIV"]]]), nil)
                }
                if fn == "function(){return this.counts}" {
                    return (json(["result": ["value": counts]]), nil)
                }
                if fn.contains("this.stop") {
                    return (json(["result": ["value": true]]), nil)
                }
                // Selector/drag inspection: return distinct coordinates for source vs target.
                if let args = params["arguments"] as? [[String: Any]], args.count == 3 {
                    let isTarget = (params["objectId"] as? String)?.hasPrefix("obj-target") == true
                    let x = isTarget ? 300.0 : 100.0
                    let y = isTarget ? 200.0 : 100.0
                    return (json(["result": ["value": [
                        "x": x, "y": y, "hasHitPoint": true, "covered": false, "inViewport": true,
                        "counts": counts, "kind": "none", "editable": false, "value": "",
                        "multiline": false, "focused": false, "src": "", "inputType": "",
                        "autocomplete": "", "autofilled": false
                    ]]]), nil)
                }
                return (json(["result": ["value": ["x": 100.0, "y": 100.0, "hasHitPoint": true, "covered": false, "inViewport": true]]]), nil)
            case "Input.dispatchMouseEvent":
                if params["type"] as? String == "mouseMoved", let dragDataOnMove {
                    browser.interceptedDragData = dragDataOnMove
                }
                return ("{}", nil)
            default:
                return ("{}", nil)
            }
        }
    }

    @MainActor
    private static func checkClickInterruptedReleasesExactButton(button: String) async {
        let browser = CraBrowser()
        var alive = true
        makeBaseHandler(browser: browser, onEvent: { method, params in
            if method == "Input.dispatchMouseEvent", params["type"] as? String == "mousePressed" {
                alive = false
            }
        })
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { alive })
        let result = await input.run(name: "page_click", arguments: ["x": 120, "y": 140, "button": button])
        expect(result["isError"] as? Bool == true, "\(button) click interrupted after press must fail")
        let escapes = escapeDowns(in: browser.calls)
        let releases = cleanupReleases(in: browser.calls)
        expect(escapes.count == 1, "\(button) click cleanup must send Escape once, got \(escapes.count)")
        expect(releases.count == 1, "\(button) click cleanup must send one (-1,-1) mouseReleased, got \(releases.count)")
        let releasedButton = releases.first?.params["button"] as? String
        expect(releasedButton == button, "\(button) click cleanup must release \"\(button)\", got \"\(releasedButton ?? "nil")\"")
        expect((releases.first?.params["buttons"] as? NSNumber)?.intValue == 0, "\(button) click cleanup must send buttons=0")
        expect((releases.first?.params["clickCount"] as? NSNumber)?.intValue == 1, "\(button) click cleanup must send clickCount=1")
    }

    @MainActor
    private static func checkClickNormalCompletionDoesNotCleanupRelease(button: String) async {
        let browser = CraBrowser()
        makeBaseHandler(browser: browser, counts: ["mousedown": 1, "mouseup": 1, "contextmenu": 1])
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { true })
        let result = await input.run(name: "page_click", arguments: ["x": 120, "y": 140, "button": button])
        expect(result["isError"] as? Bool != true, "normal \(button) click should succeed")
        let normalReleases = browser.calls.filter {
            $0.method == "Input.dispatchMouseEvent"
                && $0.params["type"] as? String == "mouseReleased"
                && ($0.params["x"] as? NSNumber)?.doubleValue == 120
        }
        expect(normalReleases.count == 1 && normalReleases.first?.params["button"] as? String == button,
               "normal \(button) click must release \"\(button)\" at target")
        expect(cleanupReleases(in: browser.calls).isEmpty, "normal \(button) click must not trigger cleanup mouseReleased")
        expect(escapeDowns(in: browser.calls).isEmpty, "normal \(button) click must not trigger cleanup Escape")
    }

    @MainActor
    private static func checkClickInterruptedBeforePressDoesNotCleanupRelease() async {
        let browser = CraBrowser()
        var alive = true
        makeBaseHandler(browser: browser, onEvent: { method, params in
            if method == "Input.dispatchMouseEvent", params["type"] as? String == "mouseMoved" {
                alive = false
            }
        })
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { alive })
        let result = await input.run(name: "page_click", arguments: ["x": 120, "y": 140, "button": "right"])
        expect(result["isError"] as? Bool == true, "click interrupted before press must fail")
        expect(cleanupReleases(in: browser.calls).isEmpty, "non-held cleanup must not dispatch mouseReleased")
        expect(escapeDowns(in: browser.calls).isEmpty, "non-held cleanup must not dispatch Escape")
    }

    @MainActor
    private static func checkStrokeInterruptedReleasesLeftEvenWithButtonArg() async {
        let browser = CraBrowser()
        var alive = true
        makeBaseHandler(browser: browser, onEvent: { method, params in
            if method == "Input.dispatchMouseEvent", params["type"] as? String == "mousePressed" {
                alive = false
            }
        })
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { alive })
        let path = [["x": 50.0, "y": 50.0], ["x": 150.0, "y": 50.0]]
        let result = await input.run(name: "page_drag", arguments: ["path": path, "button": "right"])
        expect(result["isError"] as? Bool == true, "stroke interrupted after press must fail")
        let releases = cleanupReleases(in: browser.calls)
        expect(releases.count == 1, "stroke cleanup must release once, got \(releases.count)")
        expect(releases.first?.params["button"] as? String == "left",
               "stroke cleanup must release \"left\" even with button=\"right\" arg, got \"\(releases.first?.params["button"] as? String ?? "nil")\"")
    }

    @MainActor
    private static func checkStrokeHTMLDragRefusalClearsHeldButton() async {
        let browser = CraBrowser()
        makeBaseHandler(browser: browser, dragDataOnMove: #"{"items":[]}"#)
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { true })
        let path = [["x": 50.0, "y": 50.0], ["x": 150.0, "y": 50.0]]
        let result = await input.run(name: "page_drag", arguments: ["path": path, "button": "middle"])
        expect(result["isError"] as? Bool == true, "HTML drag during stroke must be refused")
        let cancelReleases = browser.calls.filter {
            $0.method == "Input.dispatchMouseEvent"
                && $0.params["type"] as? String == "mouseReleased"
                && ($0.params["x"] as? NSNumber)?.doubleValue == 150
        }
        expect(cancelReleases.count == 1 && cancelReleases.first?.params["button"] as? String == "left",
               "HTML drag refusal must release left at stroke position")
        expect(cleanupReleases(in: browser.calls).isEmpty, "HTML drag refusal must clear held button so cleanup does not double-release")
    }

    @MainActor
    private static func checkStrokeNormalCompletionDoesNotCleanupRelease() async {
        let browser = CraBrowser()
        makeBaseHandler(browser: browser, counts: ["mousedown": 1, "mouseup": 1])
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { true })
        let path = [["x": 50.0, "y": 50.0], ["x": 150.0, "y": 50.0]]
        let result = await input.run(name: "page_drag", arguments: ["path": path])
        expect(result["isError"] as? Bool != true, "normal stroke should succeed")
        expect(cleanupReleases(in: browser.calls).isEmpty, "normal stroke must not trigger cleanup release")
    }

    @MainActor
    private static func installDragHandler(browser: CraBrowser, interruptOnPress: @escaping () -> Void) {
        var evaluateCount = 0
        browser.handler = { method, params in
            switch method {
            case "Page.getFrameTree":
                return (json(["frameTree": ["frame": ["id": "frame-1", "loaderId": "loader-1"]]]), nil)
            case "Page.createIsolatedWorld":
                return (json(["executionContextId": 7]), nil)
            case "Runtime.evaluate":
                let expr = params["expression"] as? String ?? ""
                if expr.contains("requestAnimationFrame") { return (json(["result": ["value": 1]]), nil) }
                evaluateCount += 1
                let id = evaluateCount == 1 ? "obj-source" : "obj-target"
                return (json(["result": ["objectId": id]]), nil)
            case "Runtime.callFunctionOn":
                let fn = params["functionDeclaration"] as? String ?? ""
                if fn == "function(){return this.counts}" {
                    return (json(["result": ["value": ["mouseup": 1]]]), nil)
                }
                if fn.contains("this.stop") {
                    return (json(["result": ["value": true]]), nil)
                }
                let isTarget = (params["objectId"] as? String) == "obj-target"
                return (json(["result": ["value": [
                    "x": isTarget ? 300.0 : 100.0, "y": isTarget ? 200.0 : 100.0,
                    "hasHitPoint": true, "covered": false, "inViewport": true,
                    "counts": [:], "kind": "none", "editable": false, "value": "",
                    "multiline": false, "focused": false, "src": "", "inputType": "",
                    "autocomplete": "", "autofilled": false
                ]]]), nil)
            case "Input.dispatchMouseEvent":
                if params["type"] as? String == "mousePressed" { interruptOnPress() }
                return ("{}", nil)
            default:
                return ("{}", nil)
            }
        }
    }

    @MainActor
    private static func checkDragInterruptedReleasesLeftEvenWithButtonArg() async {
        let browser = CraBrowser()
        var alive = true
        installDragHandler(browser: browser) { alive = false }
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { alive })
        let result = await input.run(name: "page_drag", arguments: ["selector": "#src", "targetSelector": "#dst", "button": "right"])
        expect(result["isError"] as? Bool == true, "drag interrupted after press must fail")
        let escapes = escapeDowns(in: browser.calls)
        expect(escapes.count == 1, "drag cleanup must send Escape once, got \(escapes.count)")
        let releases = cleanupReleases(in: browser.calls)
        expect(releases.count == 1, "drag cleanup must release once, got \(releases.count)")
        expect(releases.first?.params["button"] as? String == "left",
               "drag cleanup must release \"left\" even with button=\"right\" arg, got \"\(releases.first?.params["button"] as? String ?? "nil")\"")
    }

    @MainActor
    private static func checkDragNormalCompletionDoesNotCleanupRelease() async {
        let browser = CraBrowser()
        installDragHandler(browser: browser) {}
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { true })
        let result = await input.run(name: "page_drag", arguments: ["selector": "#src", "targetSelector": "#dst"])
        expect(result["isError"] as? Bool != true, "normal drag should succeed")
        expect(cleanupReleases(in: browser.calls).isEmpty, "normal drag must not trigger cleanup release")
    }

    @MainActor
    private static func checkFinishNavigationAfterReleaseReportsNavigation() async {
        let browser = CraBrowser()
        var loader = "loader-1"
        browser.handler = { method, params in
            switch method {
            case "Page.getFrameTree":
                return (json(["frameTree": ["frame": ["id": "frame-1", "loaderId": loader]]]), nil)
            case "Page.createIsolatedWorld":
                return (json(["executionContextId": 7]), nil)
            case "Runtime.evaluate":
                let expr = params["expression"] as? String ?? ""
                if expr.contains("requestAnimationFrame") { return (json(["result": ["value": 1]]), nil) }
                return (json(["result": ["objectId": "obj-source"]]), nil)
            case "Runtime.callFunctionOn":
                let fn = params["functionDeclaration"] as? String ?? ""
                if fn.contains("expandedChanged") {
                    loader = "loader-2"
                    return (nil, "Execution context was destroyed.")
                }
                if fn.contains("this.stop") { return (json(["result": ["value": true]]), nil) }
                return (json(["result": ["value": [
                    "x": 100.0, "y": 100.0, "hasHitPoint": true, "covered": false, "inViewport": true,
                    "counts": [:], "kind": "none", "editable": false, "value": "",
                    "multiline": false, "focused": false, "src": "", "inputType": "",
                    "autocomplete": "", "autofilled": false
                ]]]), nil)
            default:
                return ("{}", nil)
            }
        }
        let input = MCPInput(browser: browser, position: CGPoint(x: 10, y: 10), canContinue: { true })
        let result = await input.run(name: "page_click", arguments: ["selector": "#submit"])
        let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        expect(text.contains("navigation_observed"), "released click followed by navigation should report navigation_observed, got: \(text)")
    }
}
