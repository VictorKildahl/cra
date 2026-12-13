import Foundation

/// `Cra --mcp <socket>`, the stdio bridge an agent runs, started inside that agent's own sandbox
/// (scripts/check-mcp-bridge-launch.sh, which scripts/build.sh runs on every Cra it builds).
@main
enum MCPBridgeLaunchTests {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1])

    static func main() {
        let results = [bundledFrameworksLinkWeakly(), cefBridgeLinksWeakly(), checkCatchesAStrongLink(),
                       stampSkipsOnlyABinaryThatPassed(), failedCheckAnswersAtOnceAndTidiesItsReport(),
                       checkTellsTheBridgeNotToOpenCra()]
        guard results.allSatisfy({ $0 }) else { exit(1) }
        print("MCP bridge launch: \(results.count) checks passed")
    }

    // promise: crash-mcp-bridge-sandboxed-launch
    /// An agent that runs Cra's bridge inside its sandbox lets the child map code only from the system. Cra linked
    /// Sparkle and Chrome's framework strongly, so dyld was refused them and aborted the bridge before main (0.1.63,
    /// four in a row on one Mac, "blocked by sandbox"). The bridge needs neither: both are linked weakly.
    static func bundledFrameworksLinkWeakly() -> Bool {
        guard let package = try? String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8) else {
            print("FAIL: Package.swift can't be read"); return false
        }
        let weak = [#""-weak_framework", "-Xlinker", "Sparkle""#, #""-weak_framework", "-Xlinker", "Cra Framework""#]
        let strong = [#""-framework", "Sparkle""#, #""-needed_framework", "-Xlinker", "Cra Framework""#]
        for flag in weak where !package.contains(flag) {
            print("FAIL: Cra links \(flag.split(separator: "\"").last!) weakly (\(flag) in Package.swift)"); return false
        }
        for flag in strong where package.contains(flag) {
            print("FAIL: Package.swift still links strongly: \(flag)"); return false
        }
        return true
    }

    // promise: crash-mcp-bridge-sandboxed-launch
    /// The CEF build runs the same stdio bridge. Only its helper needs CEF at launch.
    static func cefBridgeLinksWeakly() -> Bool {
        // Ask SwiftPM for the CEF targets. A flag in a comment or in the other engine cannot satisfy the test.
        let packageDump = run("/usr/bin/env", ["CRA_ENGINE=cef", "/usr/bin/xcrun", "swift", "package",
                                               "--package-path", root.path, "dump-package"], mergeStderr: false)
        guard packageDump.status == 0 else {
            print("FAIL: swift package dump-package for CEF exited with \(packageDump.status)"); return false
        }
        struct Manifest: Decodable {
            struct Target: Decodable {
                let name: String
                let settings: [Setting]
            }
            struct Setting: Decodable {
                struct Kind: Decodable { let unsafeFlags: [String: [String]]? }
                let tool: String
                let kind: Kind
            }
            let targets: [Target]

            func linkerFlags(for name: String) -> [String] {
                let settings = targets.first { $0.name == name }?.settings ?? []
                return settings.filter { $0.tool == "linker" }.flatMap { $0.kind.unsafeFlags?.values.first ?? [] }
            }
        }
        let manifest: Manifest
        do { manifest = try JSONDecoder().decode(Manifest.self, from: Data(packageDump.output.utf8)) }
        catch { print("FAIL: cannot read the CEF targets from SwiftPM: \(error)"); return false }

        let bridge = manifest.linkerFlags(for: "CraCEF")
        let framework = "Chromium Embedded Framework"
        guard bridge.contains(["-Xlinker", "-weak_framework", "-Xlinker", framework]),
              !bridge.contains(["-needed_framework", "-Xlinker", framework]) else {
            print("FAIL: the CEF build must link Chromium Embedded Framework weakly for Cra --mcp"); return false
        }
        // SwiftPM keeps /private/tmp where Foundation can return /tmp. Resolve both directories
        // the same way and keep the stub's name and the linker arguments exact.
        func physicalPath(_ file: URL) -> String {
            let folder = DataFolderPath.resolved(file.deletingLastPathComponent())
            return folder.appendingPathComponent(file.lastPathComponent).path
        }
        let stub = root.appendingPathComponent("Sources/CraHelper/ChromiumEmbeddedFramework.tbd")
        let helper = manifest.linkerFlags(for: "CraHelper").map { flag in
            guard flag.hasPrefix("/"), flag.hasSuffix(".tbd") else { return flag }
            return physicalPath(URL(fileURLWithPath: flag))
        }
        guard helper.contains(["-Xlinker", "-needed_library", "-Xlinker", physicalPath(stub)]) else {
            print("FAIL: CraHelper must still load Chromium Embedded Framework at launch"); return false
        }
        return true
    }

    // promise: crash-mcp-bridge-sandboxed-launch
    /// The build's check reproduces the crash: a binary that links a framework from its bundle strongly dies in dyld
    /// under the agent's sandbox and fails the check; the same binary linked weakly reaches main and passes.
    static func checkCatchesAStrongLink() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-mcp-launch-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let frameworks = dir.appendingPathComponent("App/Contents/Frameworks/Probe.framework")
        let macOS = dir.appendingPathComponent("App/Contents/MacOS")
        try? FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let lib = dir.appendingPathComponent("probe.c"), main = dir.appendingPathComponent("main.c")
        try? "int probe_value(void) { return 0; }\n".write(to: lib, atomically: true, encoding: .utf8)
        try? """
        #include <stdio.h>
        #include <string.h>
        int probe_value(void);
        int main(int argc, char **argv) {
            if (argc == 3 && strcmp(argv[1], "--mcp") == 0) { fputs("Cra MCP is unavailable.\\n", stderr); return 1; }
            return probe_value();
        }
        """.write(to: main, atomically: true, encoding: .utf8)
        guard run("/usr/bin/xcrun", ["clang", "-dynamiclib", lib.path, "-install_name", "@rpath/Probe.framework/Probe",
                                     "-o", frameworks.appendingPathComponent("Probe").path]).status == 0 else {
            print("FAIL: the probe framework didn't build"); return false
        }
        for (link, passes) in [("-framework", false), ("-weak_framework", true)] {
            let exe = macOS.appendingPathComponent("CraMCPLaunchProbe\(link)").path
            guard run("/usr/bin/xcrun", ["clang", main.path, "-F", frameworks.deletingLastPathComponent().path, link, "Probe",
                                         "-Wl,-rpath,@executable_path/../Frameworks", "-o", exe]).status == 0 else {
                print("FAIL: the probe linked with \(link) didn't build"); return false
            }
            guard run(exe, []).status == 0 else { print("FAIL: the probe linked with \(link) doesn't run outside a sandbox"); return false }
            let check = run(root.appendingPathComponent("scripts/check-mcp-bridge-launch.sh").path, [exe])
            guard (check.status == 0) == passes else {
                print("FAIL: a probe linked with \(link) \(passes ? "failed" : "passed") the check: \(check.output)"); return false
            }
            if !passes, !check.output.contains("dyld") {
                print("FAIL: the check didn't show dyld's refusal for \(link): \(check.output)"); return false
            }
        }
        return true
    }

    /// Both the stamp and no-open checks exercise the same bridge. The stamp probe also
    /// links a framework for the browser path so the check can distinguish the two binaries.
    static func writeBridgeProbe(to main: URL) throws {
        try """
        #include <stdio.h>
        #include <stdlib.h>
        #include <string.h>
        #ifdef PROBE_FRAMEWORK
        int probe_value(void);
        #else
        static int probe_value(void) { return 0; }
        #endif
        int main(int argc, char **argv) {
            const char *told = getenv("CRA_MCP_NO_OPEN");
            if (argc != 3 || strcmp(argv[1], "--mcp") != 0) return probe_value();
            if (!told || strcmp(told, "1") != 0) { fputs("would open Cra\\n", stderr); return 4; }
            fputs("Cra MCP is unavailable.\\n", stderr);
            return 1;
        }
        """.write(to: main, atomically: true, encoding: .utf8)
    }

    /// scripts/build.sh passes --stamp so that a build with nothing changed doesn't launch the same Cra again (that
    /// launch was about 2 s of its 9, macOS scanning the new copy first). The stamp holds what already passed, keyed on
    /// the binary's bytes: the same binary is skipped, a different one is launched, and one that fails isn't recorded.
    static func stampSkipsOnlyABinaryThatPassed() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-mcp-stamp-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let frameworks = dir.appendingPathComponent("App/Contents/Frameworks/Probe.framework")
        let exe = dir.appendingPathComponent("App/Contents/MacOS/CraMCPStampProbe").path
        let stamp = dir.appendingPathComponent("stamp").path
        try? FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: (exe as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let lib = dir.appendingPathComponent("probe.c"), main = dir.appendingPathComponent("main.c")
        try? "int probe_value(void) { return 0; }\n".write(to: lib, atomically: true, encoding: .utf8)
        do { try writeBridgeProbe(to: main) } catch { print("FAIL: cannot write bridge probe: \(error)"); return false }
        guard run("/usr/bin/xcrun", ["clang", "-dynamiclib", lib.path, "-install_name", "@rpath/Probe.framework/Probe",
                                     "-o", frameworks.appendingPathComponent("Probe").path]).status == 0 else {
            print("FAIL: the stamp probe framework didn't build"); return false
        }
        func link(_ flag: String) -> Bool {
            run("/usr/bin/xcrun", ["clang", "-DPROBE_FRAMEWORK", main.path, "-F", frameworks.deletingLastPathComponent().path, flag, "Probe",
                                   "-Wl,-rpath,@executable_path/../Frameworks", "-o", exe]).status == 0
        }
        let check = root.appendingPathComponent("scripts/check-mcp-bridge-launch.sh").path
        // (link flag, should pass, should be skipped, what the step proves)
        let steps: [(String, Bool, Bool, String)] = [
            ("-weak_framework", true, false, "a new binary is launched"),
            ("-weak_framework", true, true, "the same binary again is skipped"),
            ("-framework", false, false, "a changed binary is launched, even after a pass"),
            ("-framework", false, false, "a binary that failed isn't recorded"),
            ("-weak_framework", true, true, "what passed stays recorded after a failure"),
        ]
        for (flag, passes, skipped, what) in steps {
            guard link(flag) else { print("FAIL: the stamp probe linked with \(flag) didn't build"); return false }
            let result = run(check, ["--stamp", stamp, exe])
            let wasSkipped = result.output.contains("unchanged since it passed")
            guard (result.status == 0) == passes, wasSkipped == skipped else {
                print("FAIL: --stamp: \(what), but it \(result.status == 0 ? "passed" : "failed")\(wasSkipped ? " without a launch" : ""): \(result.output)")
                return false
            }
        }
        return true
    }

    /// A failed check answers once the bridge has failed: the crash report it then removes comes later, or never (no
    /// probe's ever came), and waiting for it was 10 s of every failure, 30 s of this suite. It is still removed.
    static func failedCheckAnswersAtOnceAndTidiesItsReport() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-mcp-report-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let reports = dir.appendingPathComponent("home/Library/Logs/DiagnosticReports")
        try? FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        let main = dir.appendingPathComponent("main.c"), exe = dir.appendingPathComponent("CraMCPReportProbe").path
        // Fails as the bridge would; with PROBE_REPORT set, after leaving a report as macOS names one: after the binary,
        // with its pid inside.
        try? """
        #include <stdio.h>
        #include <stdlib.h>
        #include <unistd.h>
        int main(void) {
            if (!getenv("PROBE_REPORT")) return 2;
            char path[4096];
            snprintf(path, sizeof path, "%s/Library/Logs/DiagnosticReports/CraMCPReportProbe-2026-12-06-000000.ips", getenv("HOME"));
            FILE *f = fopen(path, "w");
            if (!f) return 3;
            fprintf(f, "{\\"pid\\" : %d, \\"procName\\" : \\"CraMCPReportProbe\\"}\\n", getpid());
            fclose(f);
            return 2;
        }
        """.write(to: main, atomically: true, encoding: .utf8)
        guard run("/usr/bin/xcrun", ["clang", main.path, "-o", exe]).status == 0 else {
            print("FAIL: the report probe didn't build"); return false
        }
        let check = root.appendingPathComponent("scripts/check-mcp-bridge-launch.sh").path
        // No report, as from every probe here: the check answers at once all the same. Its look for a report sleeps
        // between tries; here each sleep takes 30 s (until `stop` exists), so a check that waited for the look would take
        // ten minutes, not the 25 s a loaded Mac may need to answer at all.
        let bin = dir.appendingPathComponent("bin"), stop = dir.appendingPathComponent("stop").path
        try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let slowSleep = bin.appendingPathComponent("sleep")
        try? "#!/bin/sh\n[ -e '\(stop)' ] && exit 0\nexec /bin/sleep 30\n".write(to: slowSleep, atomically: true, encoding: .utf8)
        chmod(slowSleep.path, 0o755)
        defer { FileManager.default.createFile(atPath: stop, contents: nil) }
        let path = bin.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
        let started = Date()
        let result = run("/usr/bin/env", ["HOME=\(dir.path)/home", "PATH=\(path)", check, exe])
        let took = Date().timeIntervalSince(started)
        guard result.status != 0 else { print("FAIL: a bridge that exits 2 passed the check: \(result.output)"); return false }
        guard took < 25 else { print("FAIL: a failed check took \(Int(took)) s to answer, waiting for a crash report"); return false }
        FileManager.default.createFile(atPath: stop, contents: nil)
        // A report: removed.
        guard run("/usr/bin/env", ["HOME=\(dir.path)/home", "PROBE_REPORT=1", check, exe]).status != 0 else {
            print("FAIL: a bridge that exits 2 passed the check"); return false
        }
        let report = reports.appendingPathComponent("CraMCPReportProbe-2026-12-06-000000.ips").path
        let deadline = Date().addingTimeInterval(15)
        while FileManager.default.fileExists(atPath: report) && Date() < deadline { usleep(100_000) }
        guard !FileManager.default.fileExists(atPath: report) else {
            print("FAIL: the failed bridge's crash report wasn't removed: an installed Cra would offer to send it"); return false
        }
        return true
    }

    /// The check's bridge finds no Cra on its socket, and a bridge that finds none opens Cra (#1299). Inside the check's
    /// sandbox `open --env` drops CRA_DATA_DIR, so that Cra came up on the user's own data folder beside their Cra and
    /// showed "Cra could not start Chromium" after every build. The check tells the bridge not to open Cra
    /// (MCPAgentLaunch.noOpenKey); this probe answers as the bridge does only when told.
    static func checkTellsTheBridgeNotToOpenCra() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-mcp-no-open-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let main = dir.appendingPathComponent("main.c"), exe = dir.appendingPathComponent("CraMCPNoOpenProbe").path
        do { try writeBridgeProbe(to: main) } catch { print("FAIL: cannot write bridge probe: \(error)"); return false }
        guard run("/usr/bin/xcrun", ["clang", main.path, "-o", exe]).status == 0 else {
            print("FAIL: the no-open probe didn't build"); return false
        }
        let result = run(root.appendingPathComponent("scripts/check-mcp-bridge-launch.sh").path, [exe])
        guard result.status == 0 else {
            print("FAIL: the check let its bridge open Cra (no CRA_MCP_NO_OPEN=1): \(result.output)"); return false
        }
        return true
    }

    static func run(_ path: String, _ arguments: [String], mergeStderr: Bool = true) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        if mergeStderr { process.standardError = pipe }
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
