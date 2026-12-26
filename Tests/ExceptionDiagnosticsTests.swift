import AppKit

/// A view that threw in -layout stopped Cra on macOS 27 with nothing in the report: AppKit catches the exception in
/// _NSViewLayout and calls +[NSApplication _crashOnException:] after the stack that threw is gone, so the report had
/// no name, no reason and no backtrace (crash-window-layout-exception, 0.1.63 and 0.1.70). Cra now ends the app there
/// itself, with all three as the termination reason. These checks run that path for real in a child process (a view in
/// a real window throws in layout under Chrome's NSApplicationCrashOnExceptions) and read the report macOS writes.
@main
enum ExceptionDiagnosticsTests {
    private static var checks = 0
    private static let childFlag = "--layout-throws"

    @MainActor
    static func main() {
        if CommandLine.arguments.contains(childFlag) { layoutThrowsChild() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        installTakesOverAppKitsCrashOnException()
        recordedTextNamesTheException()
        longReasonsAreCut()
        aViewThatThrowsInLayoutIsNamedInTheReport()

        print("Exception diagnostics: \(checks) checks passed")
    }

    private static func installTakesOverAppKitsCrashOnException() {
        let method = class_getClassMethod(NSApplication.self, NSSelectorFromString("_crashOnException:"))
        expect(method != nil, "AppKit still has +[NSApplication _crashOnException:]")
        let before = method.map(method_getImplementation)
        expect(craInstallExceptionDiagnostics(), "Cra's version goes in")
        expect(method.map(method_getImplementation) != before, "AppKit's method now runs Cra's")
        let installed = method.map(method_getImplementation)
        expect(craInstallExceptionDiagnostics(), "a second install is harmless")
        expect(method.map(method_getImplementation) == installed, "and doesn't wrap twice")
    }

    private static func recordedTextNamesTheException() {
        expect(craRecordedFatalException() == nil, "nothing is kept before an exception")
        let exception = NSException(name: .internalInconsistencyException, reason: "the view needed layout again", userInfo: nil)
        craRecordFatalException(exception)
        let text = craRecordedFatalException().map { String(cString: $0) }
        expect(text == "Cra stopped on NSInternalInconsistencyException: the view needed layout again",
               "the name and reason are kept (no frames for an exception never raised): \(text ?? "nil")")
    }

    private static func longReasonsAreCut() {
        let text = craFatalExceptionDescription(NSException(name: .genericException, reason: String(repeating: "x", count: 10_000), userInfo: nil))
        expect(text == "Cra stopped on NSGenericException: " + String(repeating: "x", count: 400) + "…",
               "a long reason is cut to 400 characters (\(text.count))")
    }

    // promise: crash-window-layout-exception
    /// The real path: a view throws in -layout inside AppKit's layout pass, AppKit hands it to _crashOnException:, and
    /// the report macOS writes names the exception and the frames it was thrown from.
    private static func aViewThatThrowsInLayoutIsNamedInTheReport() {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = [childFlag]
        let errors = Pipe()
        child.standardError = errors
        child.standardOutput = FileHandle.nullDevice
        do { try child.run() } catch { expect(false, "the child starts: \(error)") }
        let stderr = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        child.waitUntilExit()
        let image = (CommandLine.arguments[0] as NSString).lastPathComponent

        expect(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGABRT,
               "Cra ends the app itself (SIGABRT), not AppKit (\(child.terminationReason.rawValue), \(child.terminationStatus)):\n\(stderr)")
        let recorded = stderr.components(separatedBy: "\n").drop { !$0.hasPrefix("Cra stopped on ") }.joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
        expect(recorded.hasPrefix("Cra stopped on CraLayoutTest: a view threw in layout\nthrown at:\n"),
               "the exception's name, reason and frames are recorded:\n\(stderr)")
        expect(recorded.contains("\n  \(image)+0x"), "among the frames the view's own code, as image+offset:\n\(recorded)")
        expect(!recorded.contains("objc_exception_throw") && !recorded.contains("/"), "no symbols or paths:\n\(recorded)")
        expect(recorded.utf8.count <= 1023, "within what the kernel keeps (\(recorded.utf8.count) bytes)")

        // The report itself. macOS writes it a few seconds after the crash; it is this harness's, never sent anywhere.
        guard let (url, report) = crashReport(of: child.processIdentifier, image: image) else {
            if ProcessInfo.processInfo.environment["CI"] != nil {
                print("Exception diagnostics: no crash report on this machine, the report checks are skipped")
                return
            }
            // macOS keeps at most 25 crash reports a day for the whole Mac; past that it formulates the report and
            // drops it. A crash loop elsewhere (a Homebrew watchman missing its libfmt, 12 Dec 2026) spends them all.
            if let refusal = reportRefusedForTheDailyLimit(of: child.processIdentifier, image: image) {
                print("Exception diagnostics: macOS kept no report for the child (\(refusal)), the report checks are skipped")
                return
            }
            return expect(false, "macOS wrote a crash report for the child (pid \(child.processIdentifier))")
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let termination = report["termination"] as? [String: Any]
        let reasons = termination?["reasons"] as? [String] ?? []
        // macOS lists the reason line by line, trimmed.
        let lines = recorded.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        expect(reasons == lines, "the report's termination reason is the recorded text:\n\(reasons)\n\(lines)")
        let threads = report["threads"] as? [[String: Any]] ?? []
        let faulting = (report["faultingThread"] as? Int).flatMap { threads.indices.contains($0) ? threads[$0] : nil }
        expect(faulting?["queue"] as? String == "Cra stopped on CraLayoutTest: a view threw in layout",
               "and the crashed thread's queue names it too: \(faulting?["queue"] ?? "none")")
    }

    /// Why macOS dropped `pid`'s report, when its own log says the day's crash reports are used up: ReportCrash
    /// formulated it and osanalyticshelper refused to save it.
    private static func reportRefusedForTheDailyLimit(of pid: Int32, image: String) -> String? {
        let log = Process()
        log.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        log.arguments = ["show", "--last", "3m", "--style", "compact", "--predicate",
                         "process == \"ReportCrash\" OR process == \"osanalyticshelper\""]
        let out = Pipe()
        log.standardOutput = out
        log.standardError = FileHandle.nullDevice
        guard (try? log.run()) != nil else { return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        log.waitUntilExit()
        let lines = text.components(separatedBy: "\n")
        guard let formulated = lines.firstIndex(where: { $0.contains("report for corpse[\(pid)] \(image)") }),
              let refused = lines[formulated...].first(where: { $0.contains("not saved because the limit of") }),
              let reason = refused.range(of: "the limit of [0-9]+ logs has been reached", options: .regularExpression)
        else { return nil }
        return String(refused[reason])
    }

    /// The .ips macOS writes for `pid`: a header line, then the report. Usually there in seconds, but at a load of 400 it
    /// came 199 s after the crash (25 Dec 2026). So after 90 s only a machine that won't write one stops the wait: CI, or
    /// a Mac whose reports for the day are used up.
    private static func crashReport(of pid: Int32, image: String) -> (URL, [String: Any])? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let start = Date()
        var mayStillCome = false
        while Date().timeIntervalSince(start) < 360 {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasPrefix("\(image)-") && name.hasSuffix(".ips") {
                let url = folder.appendingPathComponent(name)
                guard let text = try? String(contentsOf: url, encoding: .utf8),
                      let body = text.split(separator: "\n", maxSplits: 1).last,
                      let report = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
                      report["pid"] as? Int == Int(pid) else { continue }
                return (url, report)
            }
            if !mayStillCome, Date().timeIntervalSince(start) > 90 {
                if ProcessInfo.processInfo.environment["CI"] != nil { return nil }
                if reportRefusedForTheDailyLimit(of: pid, image: image) != nil { return nil }
                mayStillCome = true
            }
            usleep(500_000)
        }
        return nil
    }

    /// The child: Chrome's setting, a real window, a view that throws in layout, and AppKit's run loop.
    @MainActor
    private static func layoutThrowsChild() -> Never {
        UserDefaults.standard.register(defaults: ["NSApplicationCrashOnExceptions": true])
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        _ = craInstallExceptionDiagnostics()
        // Borderless and far off screen: nothing shows.
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 200, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = ThrowingView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        window.orderFrontRegardless()
        DispatchQueue.main.async { window.contentView?.needsLayout = true }
        NSApp.run()
        exit(0)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
    }
}

private final class ThrowingView: NSView {
    override func layout() {
        super.layout()
        NSException(name: NSExceptionName("CraLayoutTest"), reason: "a view threw in layout", userInfo: nil).raise()
    }
}
