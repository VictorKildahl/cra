import AppKit
import CraEngine

/// The agent's cursor over its tab (AgentCursor): told where the pointer goes and when it presses.
/// While the user is on the tab (isWatched), the pointer glides slowly enough to follow and rests
/// on its target before pressing (MCPAgentPresence); unwatched, input runs at its own pace.
@MainActor
protocol MCPPointerWatcher: AnyObject {
    var isWatched: Bool { get }
    func moved(to point: CGPoint, duration: Double)
    func pressed()
    /// The page scrolls under the pointer at `point` (page CSS pixels), toward `direction`: the
    /// cursor shows where it is and looks along the scroll.
    func scrolls(at point: CGPoint, toward direction: CGVector)
}

/// Performs input through Chromium. JavaScript in an isolated world only locates targets
/// and observes delivered events; it never clicks, focuses, selects or edits the page.
@MainActor
final class MCPInput {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    private let browser: CraBrowser
    private let canContinue: () -> Bool
    private let reference: (node: Int, document: String)?
    private let targetReference: (node: Int, document: String)?
    private let discardUploads: (([String]) -> Void)?
    private let stageUploads: (([String], @escaping () -> Bool) async throws -> [String])?
    private let group = "cra-input-" + UUID().uuidString
    private var object: String?
    private var node: String?
    private var loader = ""
    private var preparedInspection: [String: Any]?
    private var expired = false
    private var dispatched = false
    private var observed: MCPInputOutcome?
    private typealias TargetFailure = MCPInputOutcome.TargetFailure
    private var targetFailure: TargetFailure?
    private var errorCode: MCPError.Code?
    private var dragIntercepted = false
    private var choosersIntercepted = false
    private var mouseDownButton: String?
    private var heldKey: [String: Any]?
    private(set) var touched: (node: Int, document: String, value: String)?
    private(set) var position: CGPoint
    /// The cursor the user may be watching; `watching` is read once a call.
    var pointer: MCPPointerWatcher?
    private var watching = false
    private static var contextMenuSuppression = MCPInputPlan.ContextMenuSuppressionTracker<ObjectIdentifier>()
    private var contextMenuToken: UInt64?
    /// Schedules the delayed context-menu suppression reset; tests substitute a manual queue.
    var scheduleContextMenuReset: (@MainActor @escaping () -> Void) -> Void = { action in
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(MCPInputPlan.contextMenuSuppressMs)); action() }
    }

    /// Mouse button, click count and modifiers of a page_click.
    private var button = "left"
    private var clickCount = 1
    private var mouseModifiers = 0
    private var pressHandled = false
    /// Image pixels per CSS pixel of the tab's last screenshot (x/y arguments use them).
    private let screenshotScale: Double

    init(browser: CraBrowser, position: CGPoint, reference: (node: Int, document: String)? = nil, targetReference: (node: Int, document: String)? = nil, screenshotScale: Double = 1,
         stageUploads: (([String], @escaping () -> Bool) async throws -> [String])? = nil, discardUploads: (([String]) -> Void)? = nil, canContinue: @escaping () -> Bool) {
        self.browser = browser
        self.reference = reference
        self.targetReference = targetReference
        self.screenshotScale = screenshotScale
        self.stageUploads = stageUploads
        self.discardUploads = discardUploads
        self.position = position
        self.canContinue = canContinue
    }

    /// A ref outside the main document (a same-site iframe): it is acted on by its box.
    private struct OutsideDocument: Error {}

    func run(name: String, arguments: [String: Any]) async -> [String: Any] {
        let deadline = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(name == "page_upload" ? MCPInputPlan.uploadBudget : MCPInputPlan.durationBudget(text: arguments["text"] as? String ?? ""))); expired = true } catch {}
        }
        defer { deadline.cancel() }
        humanize = arguments["humanize"] as? Bool == true
        watching = pointer?.isWatched == true
        button = arguments["button"] as? String ?? "left"
        clickCount = arguments["clickCount"] as? Int ?? 1
        if name == "page_click" { mouseModifiers = (arguments["modifiers"] as? String).flatMap(MCPProtocol.modifierFlags) ?? 0 }
        let result: [String: Any]
        do {
            if name == "page_drag", let points = MCPProtocol.dragPath(arguments["path"]) {
                result = try await stroke(points.map { CGPoint(x: $0.x / screenshotScale, y: $0.y / screenshotScale) })
            } else if let x = (arguments["x"] as? NSNumber)?.doubleValue, let y = (arguments["y"] as? NSNumber)?.doubleValue {
                result = try await atPoint(name, CGPoint(x: x / screenshotScale, y: y / screenshotScale), arguments: arguments)
            } else if name == "page_scroll", arguments["ref"] == nil, arguments["selector"] == nil {
                let metrics = try await call("Page.getLayoutMetrics")
                let viewport = metrics["cssVisualViewport"] as? [String: Any] ?? [:]
                let middle = CGPoint(x: (viewport["clientWidth"] as? Double ?? 800) / 2, y: (viewport["clientHeight"] as? Double ?? 600) / 2)
                result = try await atPoint(name, middle, arguments: arguments)
            } else {
                do {
                    let editing = name == "page_fill" || name == "page_type"
                    try await prepare(selector: arguments["selector"] as? String, scroll: name != "page_upload", editing: editing)
                    result = try await onTarget(name, arguments: arguments)
                } catch is OutsideDocument {
                    await cleanup()
                    if name == "page_upload" {
                        // A file input has no point to click: find the ref's same-site frame instead.
                        try await prepareInChildFrame()
                        result = try await upload(arguments["paths"] as! [String], inFrame: true)
                    } else if name == "page_drag" {
                        throw Failure(message: "page_drag needs a ref or selector of the main document.")
                    } else {
                        result = try await atPoint(name, try await referencePoint(), arguments: arguments)
                    }
                }
            }
        } catch {
            if dispatched, let dialog = (error as? MCPCDP.Failure)?.dialog {
                // The input went in and the page answered with alert(), confirm() or prompt().
                result = content(["status": "dialog_opened", "dialog": dialog,
                                  "next": "The page opened a JavaScript dialog and waits for it. Answer it with page_dialog."])
            } else {
                targetFailure = error as? TargetFailure
                errorCode = (error as? MCPCDP.Failure)?.code
                let suffix = dispatched ? " Input may be partial; inspect the page before retrying." : " No input was sent."
                result = MCPProtocol.content(error.localizedDescription + suffix, failed: true)
            }
        }
        await cleanup()
        return result
    }

    /// Input on an element of the main document (or the focused one), checked before and after.
    private func onTarget(_ name: String, arguments: [String: Any]) async throws -> [String: Any] {
        if name == "page_upload" { return try await upload(arguments["paths"] as! [String]) }
        if name == "page_drag" { return try await drag(to: arguments["targetSelector"] as? String) }
        let editing = name == "page_fill" || name == "page_type"
        let initial: [String: Any]
        if let pre = preparedInspection {
            preparedInspection = nil
            initial = pre
        } else {
            initial = try await inspect(editing: editing)
        }
        if initial["kind"] as? String == "frame", let src = initial["src"] as? String, !src.isEmpty, !Self.isWeb(src) { throw Self.notWeb }
        if ["page_click", "page_type"].contains(name),
           arguments["ref"] != nil || arguments["selector"] != nil,
           MCPFieldReadback.qualifies(kind: initial["kind"] as? String ?? "", inputType: initial["inputType"] as? String ?? ""),
           !MCPFieldReadback.browserFillable(autocomplete: initial["autocomplete"] as? String ?? "", autofilled: initial["autofilled"] as? Bool == true) {
            let identity: Int?
            if let reference { identity = reference.node }
            else {
                let nodeID = try await ensureNode()
                let described = try? await call("DOM.describeNode", ["objectId": nodeID])
                identity = (described?["node"] as? [String: Any])?["backendNodeId"] as? Int
            }
            if let identity { touched = (identity, loader, initial["value"] as? String ?? "") }
        }
        if name == "page_hover" || name == "page_scroll" {
            // A hovered element may grow or move (a menu opens): that's the point of hovering.
            let initialHit = MCPInputPlan.canReusePreparedHitPoint(
                hasHitPoint: initial["hasHitPoint"] as? Bool == true,
                covered: initial["covered"] as? Bool == true
            ) ? initial : nil
            try await move(editing: false, settle: false, initial: initialHit)
            if name == "page_scroll" {
                try await wheel(dx: arguments["dx"] as? Int ?? 0, dy: arguments["dy"] as? Int ?? 0)
                let observed = try await function("function(){return this.counts.wheel || 0}")
                guard ((observed["result"] as? [String: Any])?["value"] as? Int ?? 0) > 0 else { throw Failure(message: "The page did not confirm trusted wheel events.") }
            }
            return try await finish(.none, mouse: false)
        }
        if name == "page_select" { return try await select(value: arguments["value"] as? String, label: arguments["label"] as? String) }
        if editing, initial["kind"] as? String == "typed" {
            return try await setTypedValue(arguments["text"] as! String, type: initial["inputType"] as? String ?? "")
        }
        let untargeted = arguments["ref"] == nil && arguments["selector"] == nil
        let clicked = name == "page_click" || name == "page_fill" || !untargeted && initial["focused"] as? Bool != true
        if name == "page_press", clicked, initial["editable"] as? Bool != true {
            throw Failure(message: "An unfocused non-editable target would be activated by clicking. Use page_press without a target for current focus, or focus it explicitly first.")
        }
        if clicked {
            // Clicking can make Chromium fill a saved value before any agent keystrokes.
            let pending = touched
            touched = nil
            let initialHit = MCPInputPlan.canReusePreparedHitPoint(
                hasHitPoint: initial["hasHitPoint"] as? Bool == true,
                covered: initial["covered"] as? Bool == true
            ) ? initial : nil
            try await click(editing: editing, initial: initialHit)
            // A field the page replaced on focus can't be inspected again: no touch, and
            // followReplacement below takes the input to its replacement.
            if let pending, let after = try? await inspect(editing: editing) {
                if after["value"] as? String == initial["value"] as? String,
                   !MCPFieldReadback.browserFillable(autocomplete: after["autocomplete"] as? String ?? "", autofilled: after["autofilled"] as? Bool == true) {
                    touched = pending
                }
            }
        }
        if editing, clicked, try await followReplacement() {
            retargeted = true
            touched = nil
        }
        if name == "page_click" { return try await finish(.none) }
        if name == "page_press" {
            if !untargeted { _ = try await inspect(focused: true) }
            let modifiers = (arguments["modifiers"] as? String).flatMap(MCPProtocol.modifierFlags) ?? 0
            try await press(arguments["key"] as! String, modifiers: modifiers)
            return try await finish(.none, keyboard: initial["kind"] as? String != "frame", mouse: clicked)
        }
        // page_type and page_fill.
        let kind = initial["kind"] as? String ?? "none"
        var state = try await inspect(editing: true, focused: true)
        if name == "page_type", clicked || touched != nil, kind != "frame" {
            try await key(key: "End", code: "End", virtual: 35, modifiers: 4, commands: ["moveToEndOfDocument"])
            state = try await inspect(editing: true, focused: true)
        }
        let text = arguments["text"] as! String
        // In a one-line field a newline is the Enter key: "query\n" searches, as typing it would.
        let submits = text.contains("\n") && kind == "field" && state["multiline"] as? Bool != true
        if name == "page_fill" {
            let existingValue = state["value"] as? String ?? ""
            if MCPInputPlan.needsClearBeforeFill(existingValue: existingValue) {
                try await key(key: "a", code: "KeyA", virtual: 65, modifiers: 4, commands: ["selectAll"])
                state = try await inspect(editing: true, focused: true)
                if kind == "field" {
                    let count = (state["value"] as? String ?? "").utf16.count
                    if let selectionStart = state["start"] as? Int, selectionStart != 0 || state["end"] as? Int != count {
                        throw Failure(message: "Chromium did not select the entire field. Nothing will be erased.")
                    }
                }
                try await press("Backspace")
                state = try await inspect(editing: true, focused: true)
                guard (state["value"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure(message: "The field did not clear.") }
            }
        }
        if name == "page_type", kind == "field", !(state["start"] is Int), state["value"] as? String != "" {
            throw Failure(message: "This field does not expose its caret. Use page_fill to replace its content.")
        }
        let verify: Verify
        switch kind {
        case "field" where submits: verify = .none
        case "field":
            let old = state["value"] as? String ?? ""
            let start = state["start"] as? Int ?? old.utf16.count
            let end = state["end"] as? Int ?? start
            let original = old as NSString
            verify = .exact(original.substring(to: start) + text + original.substring(from: end))
        case "rich": verify = .contains(text)
        default: verify = .none
        }
        let keys: Bool
        do { keys = try await typeText(text) }
        catch let error where text.contains("\n") && dispatched {
            // Enter submitted the page while text went in: the old document's world is gone.
            if let navigated = await navigated() { return navigated }
            throw error
        }
        return try await finish(verify, keyboard: keys && kind != "frame" && !text.isEmpty, inserted: !keys && kind != "frame", mouse: clicked && !retargeted)
    }

    /// The focused field took the replaced one's place (state.retarget): input goes there now.
    private var retargeted = false
    private func followReplacement() async throws -> Bool {
        let response = try await function("function(){return this.retarget()}")
        guard (response["result"] as? [String: Any])?["value"] as? Bool == true else { return false }
        let element = try await function("function(){return this.node}", value: false)
        node = (element["result"] as? [String: Any])?["objectId"] as? String
        return true
    }

    /// Date, time, month, week, colour and range inputs can't be typed into (a segmented date
    /// field stores the wrong date): the value's format is checked, the field focused natively,
    /// the value set and read back, then input and change fire, as Playwright's fill does.
    private func setTypedValue(_ text: String, type: String) async throws -> [String: Any] {
        guard let value = MCPFieldValue.normalized(type: type, value: text) else {
            let formats = ["date": "2026-11-09", "time": "14:30 or 2:30 PM", "datetime-local": "2026-11-09T14:30",
                           "month": "2026-11", "week": "2026-W45", "color": "#3b82f6", "range": "a number"]
            throw Failure(message: "A \(type) input takes \(formats[type] ?? "its own format"), not \"\(text.prefix(60))\". Nothing was changed.")
        }
        let nodeID = try await ensureNode()
        dispatched = true
        _ = try await call("DOM.focus", ["objectId": nodeID])
        let response = try await function("""
        function(value) {
          const n = this.node, old = n.value;
          n.value = value;
          if (value !== '' && n.value !== value && n.type !== 'range' && n.type !== 'color') { n.value = old; return {ok: false, value: n.value}; }
          n.dispatchEvent(new Event('input', {bubbles: true, composed: true}));
          n.dispatchEvent(new Event('change', {bubbles: true}));
          return {ok: true, value: n.value};
        }
        """, arguments: [value])
        let state = (response["result"] as? [String: Any])?["value"] as? [String: Any] ?? [:]
        guard state["ok"] as? Bool == true else { throw Failure(message: "The \(type) input refused \"\(value)\" (min, max or step?). It was put back.") }
        var result: [String: Any] = ["status": "completed", "input": "value", "value": state["value"] ?? value]
        if let held = state["value"] as? String, held != value { result["note"] = "The input holds \(held) (it rounds or snaps values)." }
        return content(result)
    }

    /// A point of the viewport in CSS pixels: anything at all, iframes and canvas included. The
    /// main document's trusted events are counted; a cross-site frame's aren't visible to Cra.
    private func atPoint(_ name: String, _ point: CGPoint, arguments: [String: Any]) async throws -> [String: Any] {
        guard ["page_click", "page_hover", "page_scroll", "page_type", "page_fill", "page_press", "page_upload"].contains(name) else {
            throw Failure(message: "\(name) needs a ref or selector of the main document.")
        }
        let metrics = try await call("Page.getLayoutMetrics")
        let viewport = metrics["cssVisualViewport"] as? [String: Any] ?? [:]
        let width = viewport["clientWidth"] as? Double ?? 0, height = viewport["clientHeight"] as? Double ?? 0
        guard point.x >= 0, point.y >= 0, point.x < width, point.y < height else {
            throw Failure(message: "x/y is outside the viewport (\(Int(width * screenshotScale))×\(Int(height * screenshotScale)) screenshot pixels). Scroll first or take a new screenshot.")
        }
        try await prepare(selector: "html", scroll: false)
        let hit = await describe(point)
        if let frame = hit["frame"] as? String, !Self.isWeb(frame) { throw Self.notWeb }
        if name == "page_upload" {
            // No pointer input: the element at the point (through open shadow roots) is the target.
            if hit["frame"] != nil { throw Failure(message: "That point is in a frame. Pass the ref of its uploader from page_snapshot.") }
            _ = try await function("""
            function(x, y) {
              let el = document.elementFromPoint(x, y);
              while (el && el.shadowRoot) { const inner = el.shadowRoot.elementFromPoint(x, y); if (!inner || inner === el) break; el = inner; }
              if (!el) throw Error('Nothing is at that point.');
              this.node = el;
              this.watch(el);
              return true;
            }
            """, arguments: [point.x, point.y])
            let element = try await function("function(){return this.node}", value: false)
            node = (element["result"] as? [String: Any])?["objectId"] as? String
            return try await upload(arguments["paths"] as! [String])
        }
        if hit["tag"] as? String == "SELECT", name == "page_click" {
            throw Failure(message: "That is a <select>. Use page_select with its ref (page_snapshot) so no native menu opens.")
        }
        for step in path(to: point) {
            try await self.step(step)
            dispatched = true
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": step.point.x, "y": step.point.y, "buttons": 0])
            position = step.point
        }
        switch name {
        case "page_hover": break
        case "page_scroll": try await wheel(dx: arguments["dx"] as? Int ?? 0, dy: arguments["dy"] as? Int ?? 0)
        default:
            try await pressMouse(at: point)
            if name == "page_type" || name == "page_fill" {
                try await pause(0.05)
                if name == "page_fill" {
                    try await key(key: "a", code: "KeyA", virtual: 65, modifiers: 4, commands: ["selectAll"])
                    try await press("Backspace")
                }
                _ = try await typeText(arguments["text"] as! String)
            } else if name == "page_press" {
                try await press(arguments["key"] as! String, modifiers: (arguments["modifiers"] as? String).flatMap(MCPProtocol.modifierFlags) ?? 0)
            }
        }
        let response = try await function("function(){return this.counts}")
        let counts = (response["result"] as? [String: Any])?["value"] as? [String: Int] ?? [:]
        var result: [String: Any] = ["status": "completed", "input": "chromium", "at": ["x": point.x * screenshotScale, "y": point.y * screenshotScale],
                                     "target": hit, "trustedEvents": counts]
        if name != "page_hover", name != "page_scroll", (counts["mousedown"] ?? 0) == 0 {
            result["note"] = "The point is inside a frame, whose events Cra doesn't count. Check the result with page_screenshot or page_snapshot."
        }
        return content(result)
    }

    /// The middle of a ref's box (a node in a same-site iframe), scrolled into view first.
    private func referencePoint() async throws -> CGPoint {
        guard let reference else { throw Failure(message: "Target is unavailable.") }
        _ = try? await call("DOM.scrollIntoViewIfNeeded", ["backendNodeId": reference.node])
        let quads = try await call("DOM.getContentQuads", ["backendNodeId": reference.node])
        guard let quad = (quads["quads"] as? [[Double]])?.first, quad.count == 8 else {
            throw Failure(message: "Stale ref or the element has no box. Take a new snapshot.")
        }
        return CGPoint(x: (quad[0] + quad[2] + quad[4] + quad[6]) / 4, y: (quad[1] + quad[3] + quad[5] + quad[7]) / 4)
    }

    /// What is at a point, for the result: a short description, never a field's value.
    private func describe(_ point: CGPoint) async -> [String: Any] {
        let response = try? await function("""
        function(x, y) {
          let el = document.elementFromPoint(x, y);
          while (el && el.shadowRoot) { const inner = el.shadowRoot.elementFromPoint(x, y); if (!inner || inner === el) break; el = inner; }
          if (!el) return {};
          const out = {tag: el.tagName};
          for (const name of ['id', 'role', 'aria-label', 'name', 'type', 'title']) { const v = el.getAttribute(name); if (v) out[name] = v.slice(0, 200); }
          if (el instanceof HTMLIFrameElement) { try { out.frame = new URL(el.src, location.href).origin; } catch (e) {} }
          else if (!(el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement || el.isContentEditable)) {
            const text = (el.innerText || '').trim().replace(/\\s+/g, ' ');
            if (text) out.text = text.slice(0, 80);
          }
          return out;
        }
        """, arguments: [point.x, point.y])
        return (response?["result"] as? [String: Any])?["value"] as? [String: Any] ?? [:]
    }

    private func cdp() -> MCPCDP { MCPCDP(browser, canContinue: canContinue) }

    /// Lazily resolves `this.node`'s remote `objectId` only when a CDP DOM method needs it.
    private func ensureNode() async throws -> String {
        if let node { return node }
        let element = try await function("function(){return this.node}", value: false)
        guard let resolved = (element["result"] as? [String: Any])?["objectId"] as? String else {
            throw Failure(message: "No target node.")
        }
        node = resolved
        return resolved
    }

    /// Frames agents may act in: web pages, and the blank frames pages write into themselves.
    private static func isWeb(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("about:") || lower.hasPrefix("data:") || lower.hasPrefix("blob:http")
    }
    private static let notWeb = Failure(message: "That is an extension's or the browser's own frame (a password manager's menu, say). Agents can't use those; the user can.")

    /// Types at the focus: key by key up to MCPInputPlan.keyTypingLimit pieces, else committed
    /// text per line with Enter between. Returns whether keys were used.
    private func typeText(_ text: String) async throws -> Bool {
        if MCPInputPlan.typesKeys(text) {
            for piece in MCPInputPlan.textPieces(text) {
                try await inspectFocusStays()
                if piece == "\n" {
                    try await press("Enter")
                } else {
                    let identity = piece.unicodeScalars.count == 1 ? piece.first.flatMap(MCPInputPlan.textKey) : nil
                    try await key(key: piece, code: identity?.code, virtual: identity?.virtual,
                                  text: piece, modifiers: identity?.modifiers ?? 0, unmodified: identity?.unmodified)
                }
                try await pace(MCPInputPlan.keyGap(Double.random(in: 0...1)))
            }
            return true
        }
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index > 0 { try await press("Enter") }
            guard !line.isEmpty else { continue }
            try await inspectFocusStays()
            dispatched = true
            _ = try await call("Input.insertText", ["text": line])
        }
        return false
    }

    /// Typing stops when focus leaves the element it started in (a page moved it, or a dialog).
    private var focusAtStart: String?
    private func inspectFocusStays() async throws {
        let response: [String: Any]
        if object != nil {
            response = try await function("function(){return this.focusToken()}")
        } else {
            let world = try await context()
            response = try await call("Runtime.evaluate", ["expression": Self.focusProbe, "returnByValue": true, "contextId": world])
        }
        let now = (response["result"] as? [String: Any])?["value"] as? String ?? ""
        if let focusAtStart, focusAtStart != now { throw Failure(message: "Focus moved while typing; stopped so nothing lands in another field.") }
        focusAtStart = now
    }
    /// The focused element, through open shadow roots, as a token that changes when focus moves.
    private static let focusProbe = """
    (() => { let a = document.activeElement; while (a && a.shadowRoot && a.shadowRoot.activeElement) a = a.shadowRoot.activeElement;
      if (!a) return ''; if (!a.__craFocusToken) Object.defineProperty(a, '__craFocusToken', {value: Math.random().toString(36).slice(2)});
      return a.__craFocusToken; })()
    """
    private var isolatedContext: Int?
    private func context() async throws -> Int {
        if let isolatedContext { return isolatedContext }
        let value = try await cdp().context()
        isolatedContext = value
        return value
    }

    private func wheel(dx: Int, dy: Int) async throws {
        // Whole notches of about 40 px (MCPAgentPresence.wheel); a watched page scrolls at a pace
        // the eye can follow, under the cursor.
        let (steps, gap) = MCPAgentPresence.wheel(dx: dx, dy: dy, watched: watching)
        if watching { pointer?.scrolls(at: position, toward: CGVector(dx: dx, dy: dy)) }
        for _ in 0..<steps {
            dispatched = true
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseWheel", "x": position.x, "y": position.y,
                                                           "deltaX": Double(dx) / Double(steps), "deltaY": Double(dy) / Double(steps)])
            if watching { try await pause(gap) } else { try await pace(0.012 + Double.random(in: 0...0.012)) }
        }
        // Chromium scrolls a wheel step over a few frames; let it land before the result reads it.
        try await pause(0.2)
    }

    private func check() throws {
        guard !Task.isCancelled, !expired, canContinue() else {
            throw Failure(message: "Input cancelled: connection, tab or server is no longer available, or the action timed out.")
        }
    }

    /// Paced, human-like input (humanize=true); otherwise input goes in at once, like Playwright's.
    private var humanize = false

    /// A pause that only paced input takes.
    private func pace(_ seconds: Double) async throws {
        if humanize { try await pause(seconds) } else { try check() }
    }

    /// The pointer's way to `end`: a glide the user can follow while they watch the tab, a curved,
    /// eased path when humanized, else one move.
    private func path(to end: CGPoint) -> [MCPInputPlan.Move] {
        watching && !humanize ? MCPAgentPresence.watchedGlide(from: position, to: end, variation: Double.random(in: 0...1))
            : humanize ? MCPInputPlan.movement(from: position, to: end, variation: Double.random(in: 0...1))
            : Array(MCPInputPlan.movement(from: position, to: end, variation: 0.5).suffix(1))
    }

    /// A pointer step's pause: paced input takes it, and so does a pointer the user watches, whose
    /// cursor is told first so it arrives as the event does.
    private func step(_ move: MCPInputPlan.Move) async throws {
        pointer?.moved(to: move.point, duration: move.delay)
        if humanize || watching { try await pause(move.delay) } else { try check() }
    }

    private func pause(_ seconds: Double) async throws {
        try check()
        try await Task.sleep(for: .seconds(seconds))
        try check()
    }

    private func call(_ method: String, _ parameters: [String: Any] = [:]) async throws -> [String: Any] {
        try check()
        let value = try await rawCall(method, parameters)
        try check()
        return value
    }

    private func rawCall(_ method: String, _ parameters: [String: Any] = [:]) async throws -> [String: Any] {
        // A busy renderer can take a moment to acknowledge input; other calls answer within 2 s.
        try await MCPCDP(browser, canContinue: canContinue).call(method, parameters, timeout: method.hasPrefix("Input.") ? 5 : 2, cleanup: true)
    }

    /// Locates the target in the main document, or with `frame` the ref's node in that child frame.
    private func prepare(selector: String?, scroll: Bool = true, frame child: String? = nil, editing: Bool = false) async throws {
        let tree = try await call("Page.getFrameTree")
        guard let frameTree = tree["frameTree"] as? [String: Any], let frame = frameTree["frame"] as? [String: Any],
              let frameID = frame["id"] as? String, let loaderID = frame["loaderId"] as? String else {
            throw Failure(message: "The main document is unavailable.")
        }
        loader = loaderID
        if let reference, reference.document != loaderID { throw Failure(message: "Stale ref: document changed. Take a new snapshot.") }
        // A child frame gets a world of its own name: the main frame's attempt already wrapped the
        // node in "cra-mcp-input", and that wrapper (another realm's) fails every instanceof there.
        let world = try await call("Page.createIsolatedWorld", ["frameId": child ?? frameID, "worldName": child.map { "cra-mcp-input-" + $0 } ?? "cra-mcp-input"])
        guard let context = world["executionContextId"] as? Int else { throw Failure(message: "No isolated inspection world.") }
        isolatedContext = context
        let literal = String(decoding: try JSONSerialization.data(withJSONObject: [selector ?? ""]), as: UTF8.self)
        var retained: String?
        if let reference, selector != "html" {
            do {
                let resolved = try await call("DOM.resolveNode", ["backendNodeId": reference.node, "executionContextId": context, "objectGroup": group])
                retained = (resolved["object"] as? [String: Any])?["objectId"] as? String
            } catch let failure as MCPCDP.Failure where failure.dialog == nil {
                // Nodes of another frame can't be resolved in the main document's world.
                if (try? await call("DOM.describeNode", ["backendNodeId": reference.node])) != nil { throw OutsideDocument() }
                throw Failure(message: "Stale ref: node unavailable. Take a new snapshot.")
            }
            guard retained != nil else { throw Failure(message: "Stale ref: node unavailable. Take a new snapshot.") }
        }
        let script = """
        (function(target) {
          const selector = \(literal)[0];
          \(MCPTargetVisibility.shadowTreeScript)
          const active = deepActive();
          const matches = target ? [target] : selector ? document.querySelectorAll(selector) : [active || document.body];
          if (matches.length !== 1) {
            // Return a primitive by value. Only a successful lookup needs a remote object.
            const allowed = \(TargetFailure.tags), tags = [];
            for (let i = 0; i < Math.min(matches.length, \(TargetFailure.candidateLimit)); ++i) {
              const tag = matches[i].localName;
              tags.push(allowed.includes(tag) ? tag : 'other');
            }
            return JSON.stringify({count: matches.length, tags});
          }
          const node = matches[0];
          if (!(node instanceof Element) || node.ownerDocument !== document || !node.isConnected) {
            if (node && node.ownerDocument && node.ownerDocument !== document) throw Error('OUTSIDE_DOCUMENT');
            throw Error('Stale or unsupported target; take a new snapshot.');
          }
          const state = {node, proxy: null, initialExpanded: node.getAttribute('aria-expanded'), counts:{}, downKeys:new Set()};
          const types = ['mousemove','mousedown','mouseup','click','dblclick','auxclick','contextmenu','keydown','keyup','beforeinput','input','wheel','change','dragstart','dragover','drop','pointerdown','pointermove','pointerup'];
          // An event that isn't composed (change) stops at the shadow root it started in, so the
          // target's root is watched too; an event both see counts once.
          const seen = new WeakSet(), roots = new Set(), knownRoots = new Map();
          const observe = event => {
            if (!event.isTrusted || seen.has(event)) return;
            const path = event.composedPath();
            const target = path.includes(state.node) || (state.proxy && path.includes(state.proxy));
            if (event.type === 'keyup' && state.downKeys.has(event.key)) {
              seen.add(event);
              state.counts.keyup = (state.counts.keyup || 0) + 1; state.downKeys.delete(event.key); return;
            }
            if (!target) return;
            // Mark seen only once matched: window capture runs before a closed shadow root's listener
            // and redacts composedPath(), so marking earlier would drop the root's own callback.
            seen.add(event);
            if (event.type === 'keydown') state.downKeys.add(event.key);
            state.counts[event.type] = (state.counts[event.type] || 0) + 1;
            if (event.type === 'change' && state.node instanceof HTMLInputElement && state.node.type === 'file') {
              state.changeFiles = Array.from(state.node.files, f=>({name:f.name,size:f.size}));
            }
          };
          for (const type of types) window.addEventListener(type, observe, true);
          state.watch = el => {
            for (const [host, sr] of shadowRoots(el)) knownRoots.set(host, sr);
            const root = el.getRootNode();
            if (!(root instanceof ShadowRoot) || roots.has(root)) return;
            roots.add(root);
            for (const type of types) root.addEventListener(type, observe, true);
          };
          state.watch(node);
          state.focusToken = () => {
            const map = new Map(knownRoots);
            for (const [host, sr] of shadowRoots(state.node)) map.set(host, sr);
            const a = deepActive(map);
            if (!a) return '';
            if (!a.__craFocusToken) Object.defineProperty(a, '__craFocusToken', {value: Math.random().toString(36).slice(2)});
            return a.__craFocusToken;
          };
          state.stop = () => { for (const type of types) { window.removeEventListener(type, observe, true); for (const root of roots) root.removeEventListener(type, observe, true); } };
          // A page that swaps a field for a new one on focus (Wikipedia's search box): follow focus
          // only to an editable field of the same kind that shares an id, name, placeholder,
          // label or title with the old one. Anything else stays an error; nothing is typed.
          state.retarget = () => {
            const old = state.node;
            if (old.isConnected) return false;
            const a = deepActive(knownRoots);
            const editable = a && (a instanceof HTMLInputElement || a instanceof HTMLTextAreaElement || a.isContentEditable);
            const same = editable && a.tagName === old.tagName && (a.type || '') === (old.type || '')
              && ['id', 'name', 'placeholder', 'aria-label', 'title'].some(k => old.getAttribute(k) && old.getAttribute(k) === a.getAttribute(k));
            if (!same) throw Error('The page replaced the field when it was clicked, and focus is not on a matching one. Take a new snapshot; nothing was typed.');
            state.node = a;
            state.watch(a);
            return true;
          };
          return state;
        })
        """
        let made: [String: Any]
        do {
            if let retained {
                made = try await call("Runtime.callFunctionOn", ["objectId": retained, "functionDeclaration": "function(){return (" + script + ")(this)}", "objectGroup": group])
            } else {
                made = try await call("Runtime.evaluate", ["expression": script + "()", "contextId": context, "objectGroup": group])
            }
        } catch let failure as MCPCDP.Failure where failure.message.contains("OUTSIDE_DOCUMENT") {
            throw OutsideDocument()
        }
        let result = made["result"] as? [String: Any]
        if let text = result?["value"] as? String,
           let matches = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
           let count = matches["count"] as? Int, let tags = matches["tags"] as? [String] {
            throw TargetFailure.selector(count: count, tags: tags)
        }
        object = result?["objectId"] as? String
        guard object != nil else { throw Failure(message: "Could not retain target identity.") }
        node = nil
        preparedInspection = nil
        if scroll {
            let pre = try await inspect(editing: editing)
            let inViewport = pre["inViewport"] as? Bool == true
            let hasHit = pre["hasHitPoint"] as? Bool == true
            if !MCPInputPlan.needsScrollIntoView(scrollRequested: scroll, inViewport: inViewport, hasHitPoint: hasHit) {
                // Element is already fully within the viewport with a valid hit point: no scroll and no 2-rAF wait.
                preparedInspection = pre
            } else {
                let nodeID = try await ensureNode()
                if watching { try? await reveal() }  // best effort: scrollIntoViewIfNeeded follows
                do { _ = try await call("DOM.scrollIntoViewIfNeeded", ["objectId": nodeID]) }
                catch let failure as MCPCDP.Failure where failure.message.contains("layout object") {
                    throw Failure(message: "That element isn't shown on the page (it has no box): something may reveal it, like a menu or a search icon. Take a screenshot or snapshot.")
                }
                // The compositor applies a scroll a frame later; input sent sooner hits what was there.
                _ = try? await call("Runtime.evaluate", ["expression": "new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => r(1))))",
                                                        "awaitPromise": true, "contextId": context, "timeout": 500])
            }
        }
    }

    /// A target out of view, while the user watches: the page scrolls to it smoothly, the cursor
    /// showing where it is and looking that way, instead of jumping (MCPAgentPresence.revealDirection).
    /// DOM.scrollIntoViewIfNeeded then finishes whatever the smooth scroll didn't.
    private func reveal() async throws {
        let measured = try await function("""
        function() {
          const r = this.node.getBoundingClientRect(), d = document.documentElement;
          return [r.left, r.top, r.width, r.height, d.clientWidth || innerWidth, d.clientHeight || innerHeight];
        }
        """)
        guard let box = (measured["result"] as? [String: Any])?["value"] as? [Double], box.count == 6,
              let direction = MCPAgentPresence.revealDirection(element: CGRect(x: box[0], y: box[1], width: box[2], height: box[3]),
                                                               viewport: CGSize(width: box[4], height: box[5])) else { return }
        CraLog.note("mcp cursor: the page scrolls to the target")
        pointer?.scrolls(at: position, toward: direction)
        guard let object else { return }
        // Settled once the box has stopped for three frames after moving, or 0.25 s without
        // starting (no smooth scrolling here); a timer ends it when frames don't come.
        _ = try await call("Runtime.callFunctionOn", ["objectId": object, "returnByValue": true, "awaitPromise": true, "objectGroup": group,
                                                      "arguments": [["value": MCPAgentPresence.revealLimit * 1000]], "functionDeclaration": """
        function(limit) {
          const n = this.node, start = performance.now();
          n.scrollIntoView({behavior: 'smooth', block: 'center', inline: 'nearest'});
          return new Promise(done => {
            let last = '', still = 0, moved = false, finished = false, timer;
            const finish = (ok, stop) => {
              if (finished) return;
              finished = true;
              clearTimeout(timer);
              if (stop) n.scrollIntoView({behavior: 'instant', block: 'center', inline: 'nearest'});
              done(ok);
            };
            timer = setTimeout(() => finish(false, true), limit);
            const tick = () => {
              if (finished) return;
              const r = n.getBoundingClientRect(), now = r.left + ',' + r.top, waited = performance.now() - start;
              if (last && now !== last) moved = true;
              still = now === last ? still + 1 : 0;
              last = now;
              if (moved && still >= 3) return finish(true, false);
              if (!moved && waited > 250) return finish(false, false);
              if (waited > limit) return finish(moved, true);
              requestAnimationFrame(tick);
            };
            requestAnimationFrame(tick);
          });
        }
        """])
    }

    /// For a ref in a same-site iframe (page_snapshot lists their elements): the child frame
    /// whose isolated world resolves the node to an element of its own document.
    private func prepareInChildFrame() async throws {
        let tree = try await call("Page.getFrameTree")
        var frames: [String] = []
        var pending = [tree["frameTree"] as? [String: Any] ?? [:]]
        while let next = pending.popLast(), frames.count < 20 {
            for child in next["childFrames"] as? [[String: Any]] ?? [] {
                if let id = (child["frame"] as? [String: Any])?["id"] as? String { frames.append(id) }
                pending.append(child)
            }
        }
        for frame in frames {
            do { try await prepare(selector: nil, scroll: false, frame: frame); return }
            catch is OutsideDocument { continue }
            catch let failure as MCPCDP.Failure where failure.dialog == nil { continue }  // another site's frame
        }
        throw Failure(message: "That ref is in another site's frame, which page_upload can't reach.")
    }

    private func function(_ declaration: String, arguments: [Any] = [], value: Bool = true) async throws -> [String: Any] {
        guard let object else { throw Failure(message: "Target is unavailable.") }
        return try await call("Runtime.callFunctionOn", ["objectId": object, "functionDeclaration": declaration,
                            "arguments": arguments.map { ["value": $0] }, "returnByValue": value, "objectGroup": group])
    }

    // Both paths must classify and normalize the same field identically.
    static let fieldInspection = """
          const plain = n.isContentEditable && Array.from(n.children).every(c => c.tagName === 'BR');
          const field = plain || n instanceof HTMLTextAreaElement || n instanceof HTMLInputElement && ['text','search','email','url','tel','password','number'].includes(n.type);
          const typed = n instanceof HTMLInputElement && ['date','time','datetime-local','month','week','color','range'].includes(n.type);
          const kind = field ? 'field' : typed ? 'typed' : n.isContentEditable ? 'rich' : (n instanceof HTMLIFrameElement || n instanceof HTMLFrameElement) ? 'frame' : 'none';
          const inputType = n instanceof HTMLInputElement ? n.type : '';
          const autocomplete = n.getAttribute('autocomplete') || '';
          let autofilled;
          try { autofilled = n.matches(':autofill'); } catch { autofilled = n.matches(':-webkit-autofill'); }
          const value = plain ? n.textContent.replace(/\\u00a0/g,' ') : field ? n.value || '' : kind === 'rich' ? n.innerText : '';
    """

    /// The read-only wait and input must test the same point. Keep field values out of this probe.
    static let pointerChecks = """
          const disabled = n => {
            return n.matches(':disabled') || n.closest('[inert],button:disabled,[aria-disabled="true"]');
          };
          \(MCPTargetVisibility.script)
          \(MCPTargetVisibility.labelProxyScript)
          \(MCPTargetVisibility.shadowTreeScript)
          \(MCPTargetVisibility.hitPointScript)
    """

    private func inspect(editing: Bool = false, focused: Bool = false, hit: Bool = false) async throws -> [String: Any] {
        let response = try await function("""
        function(editing, focused, hit) {
          const refuse = (reason, message) => ({reason, message: 'Error: ' + message});
          const n = this.node;
          if (!n.isConnected || n.ownerDocument !== document) return refuse('detached', 'Target was detached or replaced. Resolve it again.');
          \(Self.pointerChecks)
          const active = deepActive(shadowRoots(n));
          if (disabled(n)) return refuse('disabled', 'Target is disabled or inert.');
          let boxNode = n;
          let point = visible(n) ? hitPoint(n, !editing) : null;
          if (!editing && (!point || point.covered)) {
            const proxy = labelProxy(n);
            if (proxy) {
              const proxyPoint = hitPoint(proxy);
              if (proxyPoint && !proxyPoint.covered) {
                this.proxy = proxy;
                this.watch(proxy);
                boxNode = proxy;
                point = proxyPoint;
              }
            }
          }
          if (boxNode === n && !visible(n)) return refuse('not_visible', 'Target is not visible.');
          \(Self.fieldInspection)
          if (editing && kind === 'none') return refuse('not_editable', 'Nothing editable here. Click a field or editor first, or pass its ref or selector.');
          if (editing && n.readOnly) return refuse('read_only', 'Target is read-only.');
          if (focused && active !== n) return refuse('focus_changed', 'Focus changed; refusing to type into another element.');
          if (hit && !point) return refuse('no_hit_area', 'Target has no visible hit area.');
          if (hit && point.covered) return refuse('covered', 'Target is covered by another element.');
          const {x, y} = point || {x: 0, y: 0};
          const br = boxNode.getBoundingClientRect(), vw = document.documentElement.clientWidth || innerWidth, vh = document.documentElement.clientHeight || innerHeight;
          const inX = (br.left >= -0.5 && br.right <= vw + 0.5) || (br.width > vw && br.left <= 0 && br.right >= vw);
          const inY = (br.top >= -0.5 && br.bottom <= vh + 0.5) || (br.height > vh && br.top <= 0 && br.bottom >= vh);
          const inViewport = (br.width > 0 || br.height > 0) && inX && inY;
          let start = n.selectionStart, end = n.selectionEnd;
          if (plain) {
            const root = n.getRootNode();
            const selection = root instanceof ShadowRoot && typeof root.getSelection === 'function' ? root.getSelection() : getSelection();
            if (selection && selection.rangeCount && n.contains(selection.anchorNode) && n.contains(selection.focusNode)) {
              const a = document.createRange(), b = document.createRange();
              a.selectNodeContents(n); a.setEnd(selection.anchorNode, selection.anchorOffset);
              b.selectNodeContents(n); b.setEnd(selection.focusNode, selection.focusOffset);
              start = Math.min(a.toString().length, b.toString().length); end = Math.max(a.toString().length, b.toString().length);
            } else if (!n.textContent) { start = 0; end = 0; }
          }
          return {x,y,hasHitPoint:!!point,covered:point ? point.covered : true,inViewport,counts:this.counts,kind,editable:kind !== 'none',value,start,end,multiline:n instanceof HTMLTextAreaElement || kind === 'rich',focused:active === n,src:kind === 'frame' ? n.src : '',inputType,autocomplete,autofilled};
        }
        """, arguments: [editing, focused, hit])
        guard let value = (response["result"] as? [String: Any])?["value"] as? [String: Any] else {
            throw Failure(message: "Target inspection returned no value.")
        }
        if let raw = value["reason"] as? String, let reason = TargetFailure.Reason(rawValue: raw),
           let message = value["message"] as? String {
            throw TargetFailure.inspection(reason, message)
        }
        return value
    }

    private func move(editing: Bool, settle: Bool = true, retryIfMoved: Bool = false, initial: [String: Any]? = nil) async throws {
        let target: [String: Any]
        if let initial { target = initial } else { target = try await inspect(editing: editing, hit: true) }
        let end = CGPoint(x: target["x"] as? Double ?? 0, y: target["y"] as? Double ?? 0)
        for move in path(to: end) {
            try await step(move)
            dispatched = true
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": move.point.x, "y": move.point.y, "buttons": 0])
            position = move.point
        }
        guard settle else { return }
        let clock = ContinuousClock()
        let startedAt = clock.now
        var previous = end
        while true {
            let current = try await inspect(editing: editing, hit: true)
            let observed = CGPoint(x: current["x"] as? Double ?? .nan, y: current["y"] as? Double ?? .nan)
            let elapsed = startedAt.duration(to: clock.now)
            let elapsedMs = elapsed >= .milliseconds(MCPInputPlan.moveSettleBudgetMs)
                ? MCPInputPlan.moveSettleBudgetMs
                : max(0, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
            switch MCPInputPlan.moveSettleStep(aimedAt: end, previous: previous, observed: observed,
                                               elapsedMs: elapsedMs, allowRetry: retryIfMoved) {
            case let .settled(point, realign):
                if realign {
                    pointer?.moved(to: point, duration: 0)
                    dispatched = true
                    _ = try await call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": point.x, "y": point.y, "buttons": 0])
                    position = point
                }
                return
            case let .retry(delayMs):
                previous = observed
                try await pause(Double(delayMs) / 1000)
            case .fail:
                throw TargetFailure.inspection(.moved, "Target moved during pointer movement. No click was sent.")
            }
        }
    }

    private func click(editing: Bool, initial: [String: Any]? = nil) async throws {
        pressHandled = false
        try await move(editing: editing, retryIfMoved: true, initial: initial)
        try await pressMouse(at: position) { [self] in
            // The press can run page code. Never release over a newly substituted target. A field
            // the page replaced on focus, or a pointerdown trigger that unmounted or opened an overlay
            // over itself (e.g. Radix menus), is released where it was without sending Escape.
            if let state = (try? await function("function(){return {gone:!this.node.isConnected,pressed:(this.counts.pointerdown||0)>0||(this.counts.mousedown||0)>0}}"))?["result"] as? [String: Any],
               let val = state["value"] as? [String: Any],
               val["gone"] as? Bool == true {
                if !editing && val["pressed"] as? Bool == true { pressHandled = true }
                return
            }
            let released: [String: Any]
            do {
                released = try await inspect(editing: editing, hit: true)
            } catch let failure as TargetFailure {
                if !editing, case .inspection(let reason, _) = failure, reason == .covered || reason == .notVisible,
                   let counts = ((try? await function("function(){return this.counts}"))?["result"] as? [String: Any])?["value"] as? [String: Int],
                   (counts["pointerdown"] ?? 0) > 0 || (counts["mousedown"] ?? 0) > 0 {
                    pressHandled = true
                    return
                }
                throw failure
            }
            guard abs((released["x"] as? Double ?? -100) - position.x) < 2,
                  abs((released["y"] as? Double ?? -100) - position.y) < 2 else {
                throw TargetFailure.inspection(.moved, "Target moved while the mouse button was held.")
            }
        }
    }

    /// Press and release `button` clickCount times at a point; `between` runs while it is held.
    private func pressMouse(at point: CGPoint, between: (() async throws -> Void)? = nil) async throws {
        let buttons = ["left": 1, "right": 2, "middle": 4][button] ?? 1
        // The user sees what is about to be pressed before the page answers it.
        if watching { try await pause(MCPAgentPresence.dwell) }
        pointer?.pressed()
        if button == "right" {
            contextMenuToken = Self.contextMenuSuppression.arm(for: ObjectIdentifier(browser))
            browser.suppressesContextMenu = true
        }
        for count in 1...clickCount {
            mouseDownButton = button
            dispatched = true
            _ = try await call("Input.dispatchMouseEvent", ["type": "mousePressed", "x": point.x, "y": point.y, "modifiers": mouseModifiers,
                                                           "button": button, "buttons": buttons, "clickCount": count])
            try await pace(count < clickCount ? 0.03 : MCPInputPlan.clickHold(Double.random(in: 0...1)))
            if count == clickCount { try await between?() }
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseReleased", "x": point.x, "y": point.y, "modifiers": mouseModifiers,
                                                           "button": button, "buttons": 0, "clickCount": count])
            mouseDownButton = nil
            if count < clickCount { try await pause(0.04) }
        }
    }

    private func select(value: String?, label: String?) async throws -> [String: Any] {
        let isNative = try await function("function(){return this.node instanceof HTMLSelectElement}")
        if (isNative["result"] as? [String: Any])?["value"] as? Bool != true {
            return try await customSelect(value ?? label ?? "")
        }
        // Type-ahead with the shortest prefix of the option's label that no other enabled option
        // starts with; a label that is the start of another needs all of it.
        let response = try await function("""
        function(value, label) {
          const n = this.node;
          if (!(n instanceof HTMLSelectElement) || n.multiple) throw Error('Only single HTML select controls are supported. For a custom dropdown, click it open and click the option.');
          const norm = s => s.trim().replace(/\\s+/g, ' ').toLocaleLowerCase();
          const options = Array.from(n.options).filter(o => !o.disabled && !(o.parentElement instanceof HTMLOptGroupElement && o.parentElement.disabled));
          const matches = options.filter(o => value !== null ? o.value === value : norm(o.label) === norm(label));
          if (matches.length !== 1) throw Error((value !== null ? 'value' : 'label') + ' must match one enabled option; options: ' + options.slice(0, 30).map(o => JSON.stringify(o.label.trim()) + '=' + JSON.stringify(o.value)).join(', '));
          const option = matches[0], text = option.label.trim().replace(/\\s+/g, ' ');
          if (n.value === option.value) return {done:true, value:option.value};
          let prefix = null;
          for (let i = 1; i <= text.length && !prefix; i++) {
            const p = norm(text.slice(0, i));
            if (options.filter(o => norm(o.label).startsWith(p)).length === 1) prefix = text.slice(0, i);
          }
          if (!prefix) {
            const first = options.find(o => norm(o.label).startsWith(norm(text)));
            if (first !== option) throw Error('Another option starts with the same label; it cannot be reached by typing. Use the keyboard (page_press ArrowDown) instead.');
            prefix = text;
          }
          return {done:false, prefix, value:option.value};
        }
        """, arguments: [value ?? NSNull(), label ?? NSNull()])
        guard let state = (response["result"] as? [String: Any])?["value"] as? [String: Any], let target = state["value"] as? String else {
            throw Failure(message: "Select options unavailable.")
        }
        if state["done"] as? Bool == true { return content(["status": "completed", "input": "chromium", "note": "Already selected."]) }
        guard let prefix = state["prefix"] as? String else { throw Failure(message: "Select label unavailable.") }
        let nodeID = try await ensureNode()
        // macOS' native popup consumes arrow keys differently. Native focus plus the select's
        // built-in type-ahead avoids the popup and still emits trusted input/change events.
        dispatched = true
        _ = try await call("DOM.focus", ["objectId": nodeID])
        _ = try await inspect(focused: true)
        try await press("Escape")
        // Blink keeps select type-ahead for one second, including between tool calls.
        try await pause(1.1)
        for piece in MCPInputPlan.textPieces(prefix) {
            _ = try await inspect(focused: true)
            let identity = piece.unicodeScalars.count == 1 ? piece.first.flatMap(MCPInputPlan.textKey) : nil
            try await key(key: piece, code: identity?.code, virtual: identity?.virtual, text: piece,
                          modifiers: identity?.modifiers ?? 0, unmodified: identity?.unmodified)
            try await pace(MCPInputPlan.keyGap(Double.random(in: 0...1)))
        }
        let final = try await function("function(){return this.node.value}")
        guard (final["result"] as? [String: Any])?["value"] as? String == target else { throw Failure(message: "Select did not reach the requested option.") }
        let observed = try await function("function(){return this.counts}")
        let counts = (observed["result"] as? [String: Any])?["value"] as? [String: Int] ?? [:]
        if (counts["input"] ?? 0) == 0 || (counts["change"] ?? 0) == 0 {
            throw Failure(message: "Select did not confirm trusted input/change events.")
        }
        var result = try await finish(.none, keyboard: true, mouse: false)
        if (counts["change"] ?? 0) > 1 {
            // Typing "Deu" passes "Denmark" first: the page saw a change event for each.
            result = content(["status": "completed", "input": "chromium", "trustedEvents": counts,
                              "note": "Type-ahead passed through \((counts["change"] ?? 1) - 1) other option(s) on the way, each with a change event."])
        }
        return result
    }

    /// A dropdown that isn't a <select>: a typeahead is typed into, anything else clicked open;
    /// then the option the control owns (aria-controls, aria-owns, aria-activedescendant, or the
    /// one listbox inside its component, else the one listbox on screen) whose text, label or
    /// value matches is clicked. Several or no matches are refused with what's showing.
    private func customSelect(_ wanted: String) async throws -> [String: Any] {
        let kind = try await function("""
        function() {
          const n = this.node;
          const typeable = n instanceof HTMLInputElement && ['text','search','email','url','tel',''].includes(n.type) || n.isContentEditable;
          return typeable ? 'type' : 'click';
        }
        """)
        let typeable = (kind["result"] as? [String: Any])?["value"] as? String == "type"
        try await click(editing: typeable)
        if typeable {
            try await key(key: "a", code: "KeyA", virtual: 65, modifiers: 4, commands: ["selectAll"])
            _ = try await typeText(wanted)
        }
        let finder = """
        function(wanted) {
          const n = this.node, norm = s => (s || '').trim().replace(/\\s+/g, ' ').toLocaleLowerCase();
          const shown = el => { const r = el.getBoundingClientRect(); const s = getComputedStyle(el); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
          const ids = [n.getAttribute('aria-controls'), n.getAttribute('aria-owns')].join(' ').split(/\\s+/).filter(Boolean);
          let popups = ids.map(id => document.getElementById(id)).filter(Boolean);
          const active = n.getAttribute('aria-activedescendant') && document.getElementById(n.getAttribute('aria-activedescendant'));
          if (active) popups.push(active.closest('[role=listbox],[role=menu],[role=tree],[role=grid]') || active.parentElement);
          if (!popups.length) {
            for (let a = n.parentElement, i = 0; a && i < 4 && !popups.length; a = a.parentElement, i++) {
              const lists = Array.from(a.querySelectorAll('[role=listbox],[role=menu]')).filter(shown);
              if (lists.length === 1) popups = lists;
            }
          }
          if (!popups.length) { const lists = Array.from(document.querySelectorAll('[role=listbox],[role=menu]')).filter(shown); if (lists.length === 1) popups = lists; }
          const options = popups.flatMap(p => Array.from(p.querySelectorAll('[role=option],[role=menuitem],[role=menuitemradio],[role=treeitem],li'))).filter(shown);
          if (!options.length) return {found: 0, showing: []};
          const label = o => [o.innerText, o.getAttribute('aria-label'), o.getAttribute('data-value'), o.getAttribute('value')];
          const w = norm(wanted);
          let hits = options.filter(o => label(o).some(t => norm(t) === w));
          if (!hits.length) hits = options.filter(o => norm(o.innerText).includes(w));
          const showing = options.slice(0, 20).map(o => (o.innerText || o.getAttribute('aria-label') || '').trim().slice(0, 60));
          if (hits.length !== 1) return {found: hits.length, showing};
          hits[0].scrollIntoView({block: 'nearest'});
          const r = hits[0].getBoundingClientRect();
          return {found: 1, x: r.left + r.width / 2, y: r.top + r.height / 2, text: (hits[0].innerText || '').trim().slice(0, 80)};
        }
        """
        var state: [String: Any] = [:]
        for _ in 0..<27 {
            try await pause(0.15)
            let response = try await function(finder, arguments: [wanted])
            state = (response["result"] as? [String: Any])?["value"] as? [String: Any] ?? [:]
            if state["found"] as? Int == 1 { break }
        }
        guard state["found"] as? Int == 1, let x = state["x"] as? Double, let y = state["y"] as? Double else {
            let showing = (state["showing"] as? [String] ?? []).joined(separator: " | ")
            throw Failure(message: (state["found"] as? Int ?? 0) > 1
                ? "Several options match \"\(wanted)\": \(showing). Use a fuller label, or page_click the option."
                : showing.isEmpty ? "No options appeared for this control. Open it with page_click and click the option." : "No option matches \"\(wanted)\". Showing: \(showing).")
        }
        let point = CGPoint(x: x, y: y)
        for step in path(to: point) {
            try await self.step(step)
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": step.point.x, "y": step.point.y, "buttons": 0])
            position = step.point
        }
        button = "left"; clickCount = 1
        try await pressMouse(at: point)
        return content(["status": "completed", "input": "chromium", "picked": state["text"] ?? wanted])
    }

    private func press(_ name: String, modifiers: Int = 0) async throws {
        if let definition = MCPInputPlan.keys[name] {
            let commands = MCPInputPlan.editingCommands(key: name, modifiers: modifiers)
            let text: String? = name == "Enter" && modifiers & 7 == 0 ? "\r" : name == "Space" && modifiers & 7 == 0 ? " " : nil
            try await key(key: name == "Space" ? " " : name, code: definition.code, virtual: definition.virtual, text: text, modifiers: modifiers, commands: commands)
            return
        }
        guard let character = name.first, name.count == 1, let identity = MCPInputPlan.textKey(character) else { throw Failure(message: "Unsupported key.") }
        // With Meta or Control a character is a shortcut (⌘K), so no text goes in with it.
        let shortcut = modifiers & 6 != 0
        let all = modifiers | identity.modifiers
        try await key(key: shortcut ? identity.unmodified : name, code: identity.code, virtual: identity.virtual,
                      text: shortcut ? nil : name, modifiers: all,
                      commands: MCPInputPlan.editingCommands(key: identity.unmodified, modifiers: all), unmodified: identity.unmodified)
    }

    private func key(key: String, code: String? = nil, virtual: Int? = nil, text: String? = nil,
                     modifiers: Int = 0, commands: [String] = [], unmodified: String? = nil) async throws {
        var down: [String: Any] = ["type": text == nil ? "rawKeyDown" : "keyDown", "key": key, "modifiers": modifiers]
        if let code { down["code"] = code }
        if let virtual { down["windowsVirtualKeyCode"] = virtual }
        if let text { down["text"] = text; down["unmodifiedText"] = unmodified ?? text }
        if !commands.isEmpty { down["commands"] = commands }
        var up = down
        up["type"] = "keyUp"; up["modifiers"] = 0
        up.removeValue(forKey: "text"); up.removeValue(forKey: "unmodifiedText"); up.removeValue(forKey: "commands")
        try check()
        heldKey = up
        dispatched = true
        _ = try await call("Input.dispatchKeyEvent", down)
        try await pace(MCPInputPlan.keyHold(Double.random(in: 0...1)))
        _ = try await call("Input.dispatchKeyEvent", up)
        heldKey = nil
    }

    private enum Verify { case none, exact(String), contains(String) }

    private func finish(_ verify: Verify, keyboard: Bool = false, inserted: Bool = false, mouse: Bool = true) async throws -> [String: Any] {
        do {
            var preCounts: [String: Int]?
            switch verify {
            case .none: break
            case .exact(let expected):
                let state = try await inspect(editing: true, focused: true)
                guard state["value"] as? String == expected else {
                    throw Failure(message: "The field value differs from the requested edit (the page may have transformed or rejected input).")
                }
                preCounts = state["counts"] as? [String: Int]
            case .contains(let text):
                let state = try await inspect(editing: true)
                let squash = { (s: String) in s.replacingOccurrences(of: "\u{a0}", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                guard squash(state["value"] as? String ?? "").contains(squash(text)) else {
                    throw Failure(message: "The editor doesn't show the typed text (the page may have transformed or rejected input).")
                }
                preCounts = state["counts"] as? [String: Int]
            }
            // Instant input can be read back before the page has handled all of it: wait up to
            // half a second for the events to arrive (a dialog opening meanwhile ends the wait).
            var counts: [String: Int] = [:]
            var confirmed = false
            var reacted = pressHandled
            for attempt in 0..<11 {
                if attempt == 0, let initial = preCounts {
                    counts = initial
                } else {
                    if attempt > 0 { try await pause(0.05) }
                    let response = try await function("function(){return {counts:this.counts,detached:!this.node.isConnected,expandedChanged:this.node.getAttribute('aria-expanded')!==this.initialExpanded}}")
                    let info = (response["result"] as? [String: Any])?["value"] as? [String: Any] ?? [:]
                    counts = info["counts"] as? [String: Int] ?? [:]
                    if info["detached"] as? Bool == true || info["expandedChanged"] as? Bool == true { reacted = true }
                }
                confirmed = (!mouse || MCPInputPlan.mouseConfirmed(counts: counts, button: button, clickCount: clickCount, pressHandled: reacted))
                    && (!keyboard || (counts["keydown"] ?? 0) > 0 && counts["keydown"] == counts["keyup"])
                    && (!inserted || (counts["input"] ?? 0) > 0)
                if confirmed { break }
            }
            guard confirmed else { throw Failure(message: "The page did not confirm the expected trusted input events.") }
            var result: [String: Any] = ["status": "completed", "input": "chromium", "trustedEvents": counts]
            if retargeted { result["retargeted"] = "The page replaced the field when it was clicked; the text went into its replacement." }
            return content(result)
        } catch {
            // A committed navigation destroys the observer. Report that explicitly, never replay.
            if dispatched, mouseDownButton == nil, heldKey == nil, let navigated = await navigated() { return navigated }
            throw error
        }
    }

    /// The navigation_observed result when the main document changed since prepare(), else nil.
    private func navigated() async -> [String: Any]? {
        guard let tree = try? await rawCall("Page.getFrameTree"), let frameTree = tree["frameTree"] as? [String: Any],
              let frame = frameTree["frame"] as? [String: Any], let current = frame["loaderId"] as? String, current != loader else { return nil }
        return content(["status": "navigation_observed", "input": "chromium",
                        "eventVerification": "The document navigated (Enter or a click submitted it); the old event observer is gone. Read the new page to check."])
    }

    /// The file input for the target an agent passed: itself, its label's, the one inside it, or
    /// the one in its shadow-root component (MCPUploadTarget decides). Becomes this.node.
    private func uploadTarget() async throws -> MCPUploadTarget.Choice {
        let response = try await function("""
        function() {
          const n = this.node;
          const isFile = el => el instanceof HTMLInputElement && el.type === 'file';
          const isField = el => el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement || el instanceof HTMLSelectElement || el.isContentEditable;
          // File inputs under an element or shadow root, through open shadow roots.
          const inputs = scope => {
            const found = [];
            const walk = root => { for (const el of root.querySelectorAll('*')) { if (isFile(el)) found.push(el); if (el.shadowRoot) walk(el.shadowRoot); } };
            walk(scope);
            if (scope instanceof Element && scope.shadowRoot) walk(scope.shadowRoot);
            return found;
          };
          const label = n.closest('label'), control = label ? label.control : null;
          // The shadow components around n, nearest first: the root it is in (then its host's),
          // or a host it is slotted into. The document itself is not one.
          const scopes = [];
          let submitsForm = false, formAction = false;
          // A component can submit its outer form even when its inner button has no form owner.
          for (let a = n; a;) {
            if (a instanceof HTMLButtonElement && a.form && a.type !== 'button') submitsForm = true;
            if (a instanceof Element && a.shadowRoot && /^(submit|reset)$/i.test(a.getAttribute('type') || '')) formAction = true;
            if (a instanceof HTMLFormElement && formAction) submitsForm = true;
            const up = a.parentNode;
            if (!up || up.nodeType === Node.DOCUMENT_NODE) break;
            if (up instanceof ShadowRoot) { if (scopes.length < 12) scopes.push(up); a = up.host; continue; }
            if (up.shadowRoot && scopes.length < 12) scopes.push(up);
            a = up;
          }
          const button = n.closest('button,[role="button"]');
          this.uploadCandidates = {label: control, inside: inputs(n), components: scopes.map(inputs)};
          return {isFileInput: isFile(n), labelsFileInput: isFile(control), isOtherField: isField(n) && !isFile(n) || !!control && !isFile(control),
                  inside: this.uploadCandidates.inside.length, components: this.uploadCandidates.components.map(c => c.length),
                  isButton: !!button, submitsForm};
        }
        """)
        let seen = (response["result"] as? [String: Any])?["value"] as? [String: Any] ?? [:]
        let choice = MCPUploadTarget.choose(.init(
            isFileInput: seen["isFileInput"] as? Bool == true, labelsFileInput: seen["labelsFileInput"] as? Bool == true,
            isOtherField: seen["isOtherField"] as? Bool == true, inside: seen["inside"] as? Int ?? 0, components: seen["components"] as? [Int] ?? [],
            isButton: seen["isButton"] as? Bool == true, submitsForm: seen["submitsForm"] as? Bool == true))
        let level: Int
        switch choice {
        case .refused(let message): throw Failure(message: message)
        case .itself, .chooser: return choice
        case .component(let index): level = index
        case .label, .inside: level = 0
        }
        _ = try await function("""
        function(via, level) {
          const c = this.uploadCandidates;
          this.node = via === 'label' ? c.label : via === 'inside' ? c.inside[0] : c.components[level][0];
          this.watch(this.node);
          delete this.uploadCandidates;
          return true;
        }
        """, arguments: [choice.via ?? "", level])
        let element = try await function("function(){return this.node}", value: false)
        node = (element["result"] as? [String: Any])?["objectId"] as? String
        return choice
    }

    private func upload(_ paths: [String], inFrame: Bool = false) async throws -> [String: Any] {
        let choice = try await uploadTarget()
        if choice == .chooser {
            guard !inFrame else { throw Failure(message: "That ref is in a frame. Pass the file input of its uploader.") }
            return try await uploadThroughChooser(paths)
        }
        let nodeID = try await ensureNode()
        _ = try await function("""
        function(count) {
          const n=this.node;
          if (!n.isConnected || n.ownerDocument !== document || !(n instanceof HTMLInputElement) || n.type !== 'file' || n.disabled || n.closest('[inert]')) throw Error('Upload requires a live, enabled file input.');
          if (count > 1 && !n.multiple) throw Error('This file input does not accept multiple files.');
          return true;
        }
        """, arguments: [paths.count])
        try check()
        guard let stageUploads else { throw Failure(message: "Upload staging is unavailable.") }
        let files = try await stageUploads(paths) { [weak self] in self.map { (try? $0.check()) != nil } ?? false }
        do {
            try check()
            _ = try await function("function(){if(!this.node.isConnected || this.node.ownerDocument!==document || this.node.disabled || this.node.type!=='file')throw Error('Upload target changed while staging');return true}")
            try check()
        } catch { discardUploads?(files); throw error }
        dispatched = true
        // From this point a timeout/cancellation can hide a successful selection. Preserve
        // its files conservatively; deleting them could break a File already held by the page.
        _ = try await rawCall("DOM.setFileInputFiles", ["objectId": nodeID, "files": files])
        try check()
        let observed = try await function("""
        function() { if (!this.node.isConnected) throw Error('Upload target was replaced. Inspect the page before retrying.');
          return {files:this.changeFiles || [],counts:this.counts}; }
        """)
        guard let value = (observed["result"] as? [String: Any])?["value"] as? [String: Any],
              let files = value["files"] as? [[String: Any]],
              let counts = value["counts"] as? [String: Int],
              MCPUploadTarget.selectionConfirmed(requested: paths.count, changeEvents: counts["change"] ?? 0, filesAtChange: files.count) else {
            throw Failure(message: "Chromium did not confirm the file selection and trusted change event.")
        }
        var result: [String: Any] = ["status": "completed", "input": "chromium", "files": files, "trustedEvents": counts]
        if let via = choice.via {
            result["fileInput"] = ["label": "The file input this label is for.", "inside": "The file input inside this element.",
                                   "component": "The file input of this element's shadow-root component."][via]
        }
        return content(result)
    }

    /// A button that makes its file input only when clicked (GitHub's comment uploader): click it
    /// with file choosers intercepted, and give the chooser the page opens the files, as a person
    /// picking them in the open panel would. No chooser within two seconds is refused.
    private func uploadThroughChooser(_ paths: [String]) async throws -> [String: Any] {
        guard let stageUploads else { throw Failure(message: "Upload staging is unavailable.") }
        try check()
        let files = try await stageUploads(paths) { [weak self] in self.map { (try? $0.check()) != nil } ?? false }
        var stagedFilesToDiscard: [String]? = files
        defer { if let stagedFilesToDiscard { discardUploads?(stagedFilesToDiscard) } }
        try check()
        let id = ObjectIdentifier(browser)
        MCPPage.fileChoosers[id] = nil
        choosersIntercepted = true
        _ = try await call("Page.setInterceptFileChooserDialog", ["enabled": true])
        // page_upload didn't scroll (an input has no point to click), but this button is clicked.
        if let nodeID = try? await ensureNode() { _ = try await call("DOM.scrollIntoViewIfNeeded", ["objectId": nodeID]) }
        if let isolatedContext {
            _ = try? await call("Runtime.evaluate", ["expression": "new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => r(1))))",
                                                    "awaitPromise": true, "contextId": isolatedContext, "timeout": 500])
        }
        _ = try await inspect(editing: false)
        try await click(editing: false)
        var chooser: (node: Int, multiple: Bool)?
        for _ in 0..<40 {
            if let opened = MCPPage.fileChoosers.removeValue(forKey: id) { chooser = opened; break }
            try await pause(0.05)
        }
        guard let chooser else { throw Failure(message: "Clicking it opened no file chooser. Pass the file input, or the button, label or drop zone of its uploader.") }
        if paths.count > 1 && !chooser.multiple { throw Failure(message: "This file chooser does not accept multiple files.") }
        guard let isolatedContext else { throw Failure(message: "No isolated inspection world.") }
        let resolved = try await call("DOM.resolveNode", ["backendNodeId": chooser.node, "executionContextId": isolatedContext, "objectGroup": group])
        guard let input = (resolved["object"] as? [String: Any])?["objectId"] as? String else {
            throw Failure(message: "Upload target is unavailable.")
        }
        // Detached inputs never reach the window observer; capture before the page clears its files.
        _ = try await call("Runtime.callFunctionOn", ["objectId": input, "functionDeclaration": """
        function() {
          // A page may reuse its detached input: one listener, whatever the number of calls.
          if (this.craUploadListener) this.removeEventListener('change', this.craUploadListener, true);
          this.craUpload = {files: [], counts: {change: 0}};
          this.craUploadListener = event => {
            if (!event.isTrusted) return;
            this.craUpload.counts.change++;
            this.craUpload.files = Array.from(this.files, f => ({name: f.name, size: f.size}));
          };
          this.addEventListener('change', this.craUploadListener, true);
        }
        """])
        try check()
        stagedFilesToDiscard = nil
        // From here a cancellation can hide a successful selection; keep the staged files, as upload() does.
        _ = try await rawCall("DOM.setFileInputFiles", ["backendNodeId": chooser.node, "files": files])
        try check()
        let observed = try await call("Runtime.callFunctionOn", ["objectId": input, "returnByValue": true,
                                                               "functionDeclaration": "function(){return this.craUpload}"])
        guard let value = (observed["result"] as? [String: Any])?["value"] as? [String: Any],
              let files = value["files"] as? [[String: Any]],
              let counts = value["counts"] as? [String: Int],
              MCPUploadTarget.selectionConfirmed(requested: paths.count, changeEvents: counts["change"] ?? 0, filesAtChange: files.count) else {
            throw Failure(message: "Chromium did not confirm the file selection and trusted change event.")
        }
        let result: [String: Any] = ["status": "completed", "input": "chromium", "files": files, "trustedEvents": counts,
                                   "fileInput": "The file chooser this button opened."]
        return content(result)
    }

    private func drag(to targetSelector: String?) async throws -> [String: Any] {
        guard targetReference != nil || targetSelector != nil else {
            throw Failure(message: "page_drag needs targetRef or targetSelector, or a path.")
        }
        let target = MCPInput(browser: browser, position: position, reference: targetReference, canContinue: canContinue)
        do {
            do {
                try await target.prepare(selector: targetSelector, scroll: false)
            } catch is OutsideDocument {
                throw Failure(message: "page_drag needs targetRef or targetSelector of the main document.")
            }
            guard target.loader == loader else { throw Failure(message: "Stale ref: document changed. Take a new snapshot.") }
            // Validate both source and drop target before moving the pointer so invalid or occluded targets send zero pointer events.
            let initialSource = try await inspect(editing: false, hit: true)
            if initialSource["kind"] as? String == "frame", let src = initialSource["src"] as? String, !src.isEmpty, !Self.isWeb(src) { throw Self.notWeb }
            let initialDestination = try await target.inspect(hit: true)
            if initialDestination["kind"] as? String == "frame", let src = initialDestination["src"] as? String, !src.isEmpty, !Self.isWeb(src) { throw Self.notWeb }
            let start = CGPoint(x: initialSource["x"] as? Double ?? 0, y: initialSource["y"] as? Double ?? 0)
            let initialEnd = CGPoint(x: initialDestination["x"] as? Double ?? 0, y: initialDestination["y"] as? Double ?? 0)
            guard hypot(start.x - initialEnd.x, start.y - initialEnd.y) > 8 else { throw Failure(message: "Drag targets must have distinct hit areas.") }
            try await move(editing: false, initial: initialSource)
            let destination = try await target.inspect(hit: true)
            let end = CGPoint(x: destination["x"] as? Double ?? 0, y: destination["y"] as? Double ?? 0)
            guard hypot(position.x - end.x, position.y - end.y) > 8 else { throw Failure(message: "Drag targets must have distinct hit areas.") }
            browser.interceptedDragData = nil
            dragIntercepted = true
            _ = try await call("Input.setInterceptDrags", ["enabled": true])
            if watching { try await pause(MCPAgentPresence.dwell) }
            pointer?.pressed()
            mouseDownButton = "left"; dispatched = true
            _ = try await call("Input.dispatchMouseEvent", ["type": "mousePressed", "x": position.x, "y": position.y, "button": "left", "buttons": 1, "clickCount": 1])
            try await pace(MCPInputPlan.clickHold(Double.random(in: 0...1)))
            var dragData: [String: Any]?
            let way = watching ? MCPAgentPresence.watchedGlide(from: position, to: end, variation: Double.random(in: 0...1))
                : MCPInputPlan.movement(from: position, to: end, variation: Double.random(in: 0...1))
            for step in way {
                try await self.step(step)
                let current = try await target.inspect(hit: true)
                guard abs((current["x"] as? Double ?? -100) - end.x) < 2, abs((current["y"] as? Double ?? -100) - end.y) < 2 else {
                    throw TargetFailure.inspection(.moved, "Drop target moved. Drag aborted; cleanup sends Escape and releases the button.")
                }
                if dragData == nil, let text = browser.interceptedDragData, let bytes = text.data(using: .utf8) {
                    dragData = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
                    guard let dragData, dragData["oversized"] as? Bool != true else { throw Failure(message: "Native drag payload exceeds 64 KiB. Drag cancelled.") }
                    guard (dragData["files"] as? [String] ?? []).isEmpty else { throw Failure(message: "Dragging local files is unsupported; use page_upload.") }
                    _ = try await call("Input.dispatchDragEvent", ["type": "dragEnter", "x": step.point.x, "y": step.point.y, "data": dragData])
                }
                if let dragData {
                    _ = try await call("Input.dispatchDragEvent", ["type": "dragOver", "x": step.point.x, "y": step.point.y, "data": dragData])
                } else {
                    _ = try await call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": step.point.x, "y": step.point.y, "button": "left", "buttons": 1])
                }
                position = step.point
            }
            // A short drag can cross the threshold on its final move; allow the event to arrive.
            try await pause(0.08)
            if dragData == nil, let text = browser.interceptedDragData, let bytes = text.data(using: .utf8) {
                dragData = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
                guard let dragData, dragData["oversized"] as? Bool != true else { throw Failure(message: "Native drag payload exceeds 64 KiB. Drag cancelled.") }
                    guard (dragData["files"] as? [String] ?? []).isEmpty else { throw Failure(message: "Dragging local files is unsupported; use page_upload.") }
                _ = try await call("Input.dispatchDragEvent", ["type": "dragEnter", "x": end.x, "y": end.y, "data": dragData])
                _ = try await call("Input.dispatchDragEvent", ["type": "dragOver", "x": end.x, "y": end.y, "data": dragData])
            }
            _ = try await target.inspect(hit: true)
            if let dragData { _ = try await call("Input.dispatchDragEvent", ["type": "drop", "x": end.x, "y": end.y, "data": dragData]) }
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseReleased", "x": end.x, "y": end.y, "button": "left", "buttons": 0, "clickCount": 1])
            mouseDownButton = nil
            let response = try await target.function("function(){return this.counts}")
            let counts = (response["result"] as? [String: Any])?["value"] as? [String: Int] ?? [:]
            let source = try await function("function(){return this.counts}")
            let sourceCounts = (source["result"] as? [String: Any])?["value"] as? [String: Int] ?? [:]
            guard dragData != nil ? (counts["drop"] ?? 0) > 0 : (counts["mouseup"] ?? 0) + (sourceCounts["mouseup"] ?? 0) > 0 else {
                throw Failure(message: "The page did not confirm the native drop/release. Inspect its result before retrying.")
            }
            await target.cleanup()
            return content(["status": "completed", "input": "chromium", "humanized": true, "kind": dragData == nil ? "pointer" : "html", "trustedEvents": counts])
        } catch { await target.cleanup(); throw error }
    }

    /// A page_drag along points (page CSS pixels): the pointer goes to the first, presses, moves
    /// through each in small steady steps (a stroke, not a glide per point) and releases at the last.
    /// A native HTML drag isn't a stroke: if one starts, the drag stops and cleanup cancels it.
    private func stroke(_ points: [CGPoint]) async throws -> [String: Any] {
        let metrics = try await call("Page.getLayoutMetrics")
        let viewport = metrics["cssVisualViewport"] as? [String: Any] ?? [:]
        let width = viewport["clientWidth"] as? Double ?? 0, height = viewport["clientHeight"] as? Double ?? 0
        guard points.allSatisfy({ $0.x < width && $0.y < height }) else {
            throw Failure(message: "A path point is outside the viewport (\(Int(width * screenshotScale))×\(Int(height * screenshotScale)) screenshot pixels). Scroll first or take a new screenshot.")
        }
        try await prepare(selector: "html", scroll: false)
        let hit = await describe(points[0])
        if let frame = hit["frame"] as? String, !Self.isWeb(frame) { throw Self.notWeb }
        for step in path(to: points[0]) {
            try await self.step(step)
            dispatched = true
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": step.point.x, "y": step.point.y, "buttons": 0])
            position = step.point
        }
        browser.interceptedDragData = nil
        dragIntercepted = true
        _ = try await call("Input.setInterceptDrags", ["enabled": true])
        if watching { try await pause(MCPAgentPresence.dwell) }
        pointer?.pressed()
        mouseDownButton = "left"; dispatched = true
        _ = try await call("Input.dispatchMouseEvent", ["type": "mousePressed", "x": position.x, "y": position.y, "button": "left", "buttons": 1, "clickCount": 1])
        func refuseHTMLDrag() async throws {
            guard let text = browser.interceptedDragData else { return }
            // End the page's HTML drag where it is, as Chromium would on Escape, so the page isn't left mid-drag.
            if let data = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] {
                _ = try? await rawCall("Input.dispatchDragEvent", ["type": "dragCancel", "x": position.x, "y": position.y, "data": data])
            }
            _ = try? await rawCall("Input.cancelDragging")
            _ = try? await rawCall("Input.dispatchMouseEvent", ["type": "mouseReleased", "x": position.x, "y": position.y, "button": "left", "buttons": 0, "clickCount": 1])
            mouseDownButton = nil
            throw Failure(message: "The page started an HTML drag, not a stroke, so it was cancelled. Use page_drag with ref/selector and targetRef/targetSelector.")
        }
        for point in points.dropFirst() {
            pointer?.moved(to: point, duration: Self.strokeStep)
            if humanize || watching { try await pause(Self.strokeStep) } else { try check() }
            _ = try await call("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": point.x, "y": point.y, "button": "left", "buttons": 1])
            position = point
            try await refuseHTMLDrag()
        }
        // As in drag(): the last move can start an HTML drag whose notification arrives just after it.
        try await pause(0.08)
        try await refuseHTMLDrag()
        _ = try await call("Input.dispatchMouseEvent", ["type": "mouseReleased", "x": position.x, "y": position.y, "button": "left", "buttons": 0, "clickCount": 1])
        mouseDownButton = nil
        let response = try await function("function(){return this.counts}")
        let counts = (response["result"] as? [String: Any])?["value"] as? [String: Int] ?? [:]
        var result: [String: Any] = ["status": "completed", "input": "chromium", "kind": "path", "points": points.count,
                                     "from": ["x": points[0].x * screenshotScale, "y": points[0].y * screenshotScale],
                                     "to": ["x": position.x * screenshotScale, "y": position.y * screenshotScale], "target": hit, "trustedEvents": counts]
        if (counts["mousedown"] ?? 0) == 0 {
            result["note"] = "The path starts inside a frame, whose events Cra doesn't count. Check the result with page_screenshot."
        }
        return content(result)
    }

    /// A stroke's pause between points when paced or watched: about one frame.
    private static let strokeStep = 0.016

    private func cleanup() async {
        if let token = contextMenuToken {
            contextMenuToken = nil
            let id = ObjectIdentifier(browser)
            if browser.isClosed {
                if Self.contextMenuSuppression.shouldClear(token: token, for: id) {
                    browser.suppressesContextMenu = false
                }
            } else {
                // Chromium asks for the menu just after the press; keep refusing it a little longer.
                scheduleContextMenuReset { [weak browser] in
                    if Self.contextMenuSuppression.shouldClear(token: token, for: id) {
                        browser?.suppressesContextMenu = false
                    }
                }
            }
        }
        if choosersIntercepted {
            _ = try? await rawCall("Page.setInterceptFileChooserDialog", ["enabled": false])
            MCPPage.fileChoosers.removeValue(forKey: ObjectIdentifier(browser))
        }
        if dragIntercepted {
            _ = try? await rawCall("Input.cancelDragging")
            _ = try? await rawCall("Input.setInterceptDrags", ["enabled": false])
            browser.interceptedDragData = nil
        }
        if let release = MCPInputPlan.cleanupMouseRelease(button: mouseDownButton) {
            mouseDownButton = nil
            // Tell drag libraries to cancel before releasing. Pointer capture may still deliver
            // release/click to its owner; cleanup is not a rollback of already delivered input.
            _ = try? await rawCall("Input.dispatchKeyEvent", ["type": "rawKeyDown", "key": "Escape", "code": "Escape", "windowsVirtualKeyCode": 27])
            _ = try? await rawCall("Input.dispatchKeyEvent", ["type": "keyUp", "key": "Escape", "code": "Escape", "windowsVirtualKeyCode": 27])
            _ = try? await rawCall("Input.dispatchMouseEvent", release)
        }
        if let heldKey { _ = try? await rawCall("Input.dispatchKeyEvent", heldKey) }
        // CDP executes commands FIFO on the page's DevTools channel, so sending listener removal
        // and object-group release without awaiting their ACKs guarantees they complete before any
        // subsequent tool call while avoiding two extra round-trip waits per input.
        if !browser.isClosed {
            if let object,
               let stopParams = try? JSONSerialization.data(withJSONObject: ["objectId": object, "functionDeclaration": "function(){this.stop()}"]) {
                browser.sendDevToolsMethod("Runtime.callFunctionOn", params: String(decoding: stopParams, as: UTF8.self)) { _, _ in }
            }
            if let releaseParams = try? JSONSerialization.data(withJSONObject: ["objectGroup": group]) {
                browser.sendDevToolsMethod("Runtime.releaseObjectGroup", params: String(decoding: releaseParams, as: UTF8.self)) { _, _ in }
            }
        }
    }

    /// Add the outcome after the server has appended changes or a fresh ref.
    func reportingOutcome(in result: [String: Any]) -> [String: Any] {
        let reported = MCPInputOutcome.adding(to: result, dispatched: dispatched, observed: observed, target: targetFailure)
        if let errorCode, (errorCode == .timedOut || errorCode == .tabBusy), reported["isError"] as? Bool == true {
            return MCPError.adding(to: reported, code: errorCode, overwrite: true)
        }
        return reported
    }

    private func content(_ value: [String: Any]) -> [String: Any] {
        observed = (value["status"] as? String).flatMap(MCPInputOutcome.init(rawValue:))
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])
        return MCPProtocol.content(String(decoding: data, as: UTF8.self))
    }
}
