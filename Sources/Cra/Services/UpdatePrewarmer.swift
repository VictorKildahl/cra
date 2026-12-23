import Foundation

/// Runs a downloaded update once, hidden, while it waits to be installed, so the first launch
/// after the update doesn't wait for macOS to check the new bundle (CraCore `UpdatePrewarm`).
@MainActor
final class UpdatePrewarmer {
    private let clock: Scheduler
    private var build: String?
    private var lastRun: Date?
    private var repeating: ScheduledWork?
    private var running: Process?

    init(clock: Scheduler) { self.clock = clock }

    /// Sparkle extracted `build` and keeps it until Cra quits or restarts into it.
    func staged(build: String) {
        guard build != self.build else { return }
        self.build = build
        lastRun = nil
        runIfDue()
        repeating?.cancel()
        repeating = clock.every(60) { [weak self] in self?.runIfDue() }
    }

    func stop() {
        repeating?.cancel()
        repeating = nil
        build = nil
    }

    private func runIfDue() {
        guard let build, running == nil, UpdatePrewarm.isDue(lastRun: lastRun, now: clock.now),
              let id = Bundle.main.bundleIdentifier else { return }
        lastRun = clock.now
        Task.detached(priority: .utility) {
            let picked = UpdatePrewarm.pick(Self.stagedCopies(bundleID: id), version: build, bundleID: id)
            await MainActor.run { self.run(picked) }
        }
    }

    private func run(_ copy: UpdatePrewarm.Candidate?) {
        guard let copy else {
            CraLog.note("update prewarm: no staged copy of \(build ?? "?") found")
            return
        }
        prewarm(copy.path) { _, _ in }
    }

    /// Runs the copy at `path`: the main program, then each helper. A run that doesn't end warm stops
    /// there, and the copy's files are swapped for fresh ones (CraCore `UpdatePrewarm.renewsFiles`);
    /// `done` gets how the last run ended and whether the files were renewed.
    func prewarm(_ path: String, done: @escaping (UpdatePrewarm.Outcome, Bool) -> Void) {
        guard let exe = Bundle(path: path)?.executableURL else {
            CraLog.note("update prewarm: \(path) has no program")
            return
        }
        let app = URL(fileURLWithPath: path)
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: app.appendingPathComponent(UpdatePrewarm.helpersFolder).path)) ?? []
        let helpers = UpdatePrewarm.helperExecutables(helpersEntries: entries).map { Program(url: app.appendingPathComponent($0), arguments: UpdatePrewarm.helperArguments) }
        let programs = [Program(url: exe, arguments: [])] + helpers
        runNext(programs[...], path: path, count: programs.count, started: Date(), done: done)
    }

    private struct Program {
        var url: URL
        var arguments: [String]
    }

    /// The main program, then each helper, one at a time.
    private func runNext(_ programs: ArraySlice<Program>, path: String, count: Int, started: Date,
                         done: @escaping (UpdatePrewarm.Outcome, Bool) -> Void) {
        guard let program = programs.first else {
            CraLog.note("update prewarm: \(path) ran \(count) programs in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
            running = nil
            done(.warm, false)
            return
        }
        let exe = program.url
        let p = Process()
        let errors = Pipe()
        p.executableURL = exe
        p.arguments = program.arguments
        p.environment = [UpdatePrewarm.environmentKey: "1"]
        p.qualityOfService = .utility
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errors
        p.terminationHandler = { [weak self] p in
            let outcome = UpdatePrewarm.outcome(exited: p.terminationReason == .exit, status: p.terminationStatus)
            let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor in
                guard let self else { return }
                guard UpdatePrewarm.renewsFiles(after: outcome) else {
                    self.runNext(programs.dropFirst(), path: path, count: count, started: started, done: done)
                    return
                }
                CraLog.note("update prewarm: \(exe.lastPathComponent) \(outcome.rawValue) (status \(p.terminationStatus))\(said.isEmpty ? "" : ": \(said)"); its files are swapped for fresh ones")
                self.renew(path, outcome: outcome, done: done)
            }
        }
        do {
            try p.run()
            running = p
            clock.after(UpdatePrewarm.timeout) { [weak self] in
                guard let self, let r = self.running, r === p, r.isRunning else { return }
                CraLog.note("update prewarm: \(exe.lastPathComponent) still running after \(Int(UpdatePrewarm.timeout)) s; stopped")
                r.terminate()
            }
        } catch {
            CraLog.note("update prewarm: \(exe.lastPathComponent): \(error.localizedDescription)")
            runNext(programs.dropFirst(), path: path, count: count, started: started, done: done)
        }
    }

    /// What macOS decided about a copy that didn't run warm would be installed with its files: the
    /// copy becomes a clone of itself before Sparkle can install it, and runs again when next due.
    private func renew(_ path: String, outcome: UpdatePrewarm.Outcome, done: @escaping (UpdatePrewarm.Outcome, Bool) -> Void) {
        Task.detached(priority: .utility) {
            let renewed = StagedUpdateFiles.renew(path)
            await MainActor.run {
                if renewed { CraLog.note("update prewarm: \(path) renewed") }
                self.running = nil
                done(outcome, renewed)
            }
        }
    }

    /// Every app bundle in Sparkle's installation folder for this app (a few levels down: Sparkle
    /// keeps each update in its own folder, and its layout differs between versions).
    nonisolated static func stagedCopies(bundleID: String) -> [UpdatePrewarm.Candidate] {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else { return [] }
        let root = caches.appendingPathComponent(bundleID).appendingPathComponent("org.sparkle-project.Sparkle/Installation")
        guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [UpdatePrewarm.Candidate] = []
        for case let url as URL in walk {
            if walk.level > 4 { walk.skipDescendants(); continue }
            guard url.pathExtension == "app" else { continue }
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            found.append(.init(path: url.path, version: info?["CFBundleVersion"] as? String,
                               bundleID: info?["CFBundleIdentifier"] as? String, modified: modified))
        }
        return found
    }
}
