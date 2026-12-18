import AppKit
import JavaScriptCore

@main
enum AutoFillHeuristicsTests {
    private static var checks = 0
    nonisolated(unsafe) private static var panelRequests = 0

    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--focus") { return focusAndCount(kind: arguments[i + 1]) }
        onlyCodeFieldsAskForSuggestions()
        onlyTheOriginalFieldCanBeFilled()
        print("Verification code AutoFill: \(checks) checks passed")
    }

    @MainActor
    private static func onlyCodeFieldsAskForSuggestions() {
        // As macOS ships: each focus asks for the panel. Where this macOS doesn't, there is nothing to keep away.
        guard let shipped = run(["--focus", "macos"]) else {
            return print("This macOS offers plain fields no one-time codes: nothing to check")
        }
        check(shipped == 3, "as macOS ships, each focus asks for the panel (\(shipped) of 3)")
        check(run(["--focus", "code"]) == 3, "an explicit verification field still requests suggestions")
        for kind in ["command", "settings", "rename", "alert", "panel", "sheet"] {
            check(run(["--focus", kind]) == 0, "no panel for \(kind)")
        }
    }

    private static func onlyTheOriginalFieldCanBeFilled() {
        let js = JSContext()!
        js.exceptionHandler = { _, error in fatalError(error?.toString() ?? "script failed") }
        js.evaluateScript("""
        const window = this, top = window, location = {protocol: 'https:', href: 'https://example.org/'};
        let events = [], listener, offered;
        function addEventListener(_, callback) { listener = callback; }
        function removeEventListener() { listener = null; }
        class Event { constructor(type) { this.type = type; } }
        class HTMLInputElement {
          constructor() { this.type = 'text'; this.value = ''; this.autocomplete = 'one-time-code'; }
          getClientRects() { return [{}]; }
          checkVisibility() { return !this.hidden; }
          matches() { return this.disabled; }
          dispatchEvent(e) { events.push(e.type); }
        }
        const input = new HTMLInputElement(), document = {activeElement: input, hasFocus: () => true};
        """)
        let token = UUID()
        func prepare() -> Bool { js.evaluateScript(VerificationField.prepare(token)).toString() == "https://example.org/" }
        func fill() -> Bool { js.evaluateScript(VerificationField.fill(token, code: "012345")).toString() == "filled" }
        js.evaluateScript("input.autocomplete = 'username'")
        js.evaluateScript(VerificationField.observe(initial: true) + ".then(v => offered = v)")
        check(!prepare(), "ordinary fields stay out")
        js.evaluateScript("input.autocomplete = 'one-time-code'; listener()")
        check(js.evaluateScript("offered === location.href && !listener").toBool(), "focus offers AutoFill once")
        for condition in ["document.hidden = true", "input.readOnly = true", "input.disabled = true",
                          "input.hidden = true", "input.value = '1'", "location.protocol = 'http:'", "input.type = 'password'"] {
            js.evaluateScript(condition)
            check(!prepare(), "ineligible field: \(condition)")
            js.evaluateScript("document.hidden = input.hidden = input.readOnly = input.disabled = false; input.value = ''; input.type = 'text'; location.protocol = 'https:'")
        }
        check(prepare(), "eligible empty input")
        js.evaluateScript("document.activeElement = new HTMLInputElement()")
        check(!fill(), "a replacement field cannot take a code")
        js.evaluateScript("document.activeElement = input")
        check(prepare(), "the original field can ask again")
        js.evaluateScript("location.href += 'another'")
        check(!fill(), "a new address cannot take a code")
        js.evaluateScript("location.href = 'https://example.org/'")
        check(prepare() && fill(), "the confirmed input receives the code")
        check(js.evaluateScript("input.value === '012345' && events.join() === 'input,change'").toBool(), "leading zero and form events")
        js.evaluateScript("input.value = ''")
        check(!fill(), "a request can be used only once")
    }

    /// This test in a process of its own; the panel requests it counted, nil when it couldn't count them.
    private static func run(_ arguments: [String]) -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        do { try process.run() } catch { check(false, "ran \(arguments): \(error)"); return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        check(process.terminationStatus == 0, "\(arguments) exited \(process.terminationStatus)")
        return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Prints how many of three focuses asked for the panel, or "none" when there was nothing to count.
    @MainActor
    private static func focusAndCount(kind: String) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        if kind != "macos" { AutoFillHeuristics.install() }
        let rect = NSRect(x: 0, y: 0, width: 400, height: 60)
        let alert = NSAlert()
        let window: NSWindow
        if kind == "alert" { window = alert.window }
        else if kind == "panel" || kind == "sheet" {
            window = NSPanel(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: true)
        } else {
            window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: true)
        }
        let field: NSTextField
        if kind == "code" { field = AutoFillHeuristics.codeField() }
        else if kind == "settings" { field = NSSearchField(frame: .zero) }
        else { field = NSTextField(string: kind == "rename" ? "Tab name" : "") }
        field.frame = NSRect(x: 10, y: 18, width: 380, height: 24)
        if kind == "alert" { alert.accessoryView = field; alert.layout() }
        else { window.contentView?.addSubview(field) }
        let parent = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: true)
        if kind == "sheet" { parent.beginSheet(window) }
        defer { if kind == "sheet" { parent.endSheet(window) } }
        func focus() {
            check(window.makeFirstResponder(field) && field.currentEditor() != nil, "focused \(kind)")
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            window.makeFirstResponder(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        // AppKit loads SafariPlatformSupport on the first focus that asks about codes.
        let warmup = AutoFillHeuristics.codeField()
        window.contentView?.addSubview(warmup)
        window.makeFirstResponder(warmup)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        window.makeFirstResponder(nil)
        warmup.removeFromSuperview()
        focus()
        let counting = countPanelRequests()
        guard counting else { return print("none") }
        panelRequests = 0
        for _ in 0..<3 { focus() }
        print(panelRequests)
    }

    /// Counts SPSafariPlatformSupport's displayOTPAutoFill calls; false when the class or method isn't there.
    private static func countPanelRequests() -> Bool {
        let name = "displayOTPAutoFillRelativeToRect:ofView:oneTimeCodeMode:completionHandler:"
        let selector = NSSelectorFromString(name)
        guard let cls = NSClassFromString("SPSafariPlatformSupport"), let method = class_getInstanceMethod(cls, selector),
              String(cString: method_getTypeEncoding(method)!).hasPrefix("v") else { return false }
        typealias Display = @convention(c) (AnyObject, Selector, CGRect, AnyObject?, Int, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Display.self)
        let counting: @convention(block) (AnyObject, CGRect, AnyObject?, Int, AnyObject?) -> Void = { me, rect, view, mode, done in
            panelRequests += 1
            original(me, selector, rect, view, mode, done)
        }
        method_setImplementation(method, imp_implementationWithBlock(counting))
        return true
    }

    private static func check(_ ok: Bool, _ what: String) {
        guard ok else {
            FileHandle.standardError.write(Data("FAIL: \(what)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
