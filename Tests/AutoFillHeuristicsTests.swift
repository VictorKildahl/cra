import AppKit

/// No AutoFill panel flashes over Cra's text fields. On macOS 26 a plain NSTextField that becomes first responder is
/// offered one-time codes: AppKit asks SafariPlatformSupport to show its panel at the caret, which orders in an empty
/// rounded window and takes it away a frame later (a box over the command bar in the 1.0 launch video's takes).
/// `AutoFillHeuristics.turnOff` at launch keeps AppKit from asking. AppKit reads the switch once, so each case runs
/// in a process of its own: a real field in a window that is never shown, focused three times, and the panel's
/// requests counted where AppKit makes them, SPSafariPlatformSupport's displayOTPAutoFill.
@main
enum AutoFillHeuristicsTests {
    private static var checks = 0
    nonisolated(unsafe) private static var panelRequests = 0

    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--focus") { return focusAndCount(asCra: arguments.dropFirst(i + 1).first == "cra") }
        noPanelOverAFieldOnceTurnedOff()
        print("No AutoFill panel over fields: \(checks) checks passed")
    }

    @MainActor
    private static func noPanelOverAFieldOnceTurnedOff() {
        // As macOS ships: each focus asks for the panel. Where this macOS doesn't, there is nothing to keep away.
        guard let shipped = run(["--focus", "macos"]) else {
            return print("This macOS offers plain fields no one-time codes: nothing to check")
        }
        check(shipped == 3, "as macOS ships, each focus asks for the panel (\(shipped) of 3)")
        // Cra, with the heuristics off from launch: no focus does.
        let cra = run(["--focus", "cra"]) ?? 0
        check(cra == 0, "with Cra's AutoFill heuristics off, no focus asks for the panel (\(cra))")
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
    private static func focusAndCount(asCra: Bool) {
        if asCra { AutoFillHeuristics.turnOff() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 60), styleMask: [.titled], backing: .buffered, defer: true)
        let field = NSTextField(string: "")
        field.frame = NSRect(x: 10, y: 18, width: 380, height: 24)
        window.contentView?.addSubview(field)
        func focus() {
            window.makeFirstResponder(field)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            window.makeFirstResponder(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        // AppKit loads SafariPlatformSupport on the first focus that asks about codes.
        focus()
        let counting = countPanelRequests()
        guard counting || asCra else { return print("none") }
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
