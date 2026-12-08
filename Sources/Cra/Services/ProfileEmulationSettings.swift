import CraCEF
import CraCore
import Foundation

/// Applies a profile's persistent developer emulation through Chromium's DevTools emulation
/// domain. Commands are sequenced so a page's held first load resumes only after every override
/// has reached its renderer host; method names are logged, never user-agent or location values.
@MainActor
enum ProfileEmulationSettings {
    private static var appliedBrowsers: Set<ObjectIdentifier> = []
    private static var generations: [ObjectIdentifier: Int] = [:]
    private static var activeRuns: [ObjectIdentifier: Int] = [:]
    private static var activeCompletions: [ObjectIdentifier: @MainActor (Bool) -> Void] = [:]

    static func applyInitial(to browser: CraBrowser, emulation: ProfileEmulationConfiguration) {
        apply(emulation, to: browser) { _ in
            browser.resumeInitialLoad()
        }
    }

    static func apply(_ emulation: ProfileEmulationConfiguration, to browser: CraBrowser, completion: (@MainActor (Bool) -> Void)? = nil) {
        run(emulation.applicationCommands, in: browser, markApplied: true, completion: completion)
    }

    static func reset(browser: CraBrowser) {
        let id = ObjectIdentifier(browser)
        guard appliedBrowsers.contains(id) else { return }
        run(ProfileEmulationConfiguration.resetCommands, in: browser, markApplied: false, completion: nil)
    }

    static func apply(_ emulation: ProfileEmulationConfiguration?, to browser: CraBrowser) {
        if let emulation, emulation.hasOverrides {
            apply(emulation, to: browser)
        } else {
            reset(browser: browser)
        }
    }

    static func forget(_ browser: CraBrowser) {
        let id = ObjectIdentifier(browser)
        appliedBrowsers.remove(id)
        generations.removeValue(forKey: id)
        activeRuns.removeValue(forKey: id)
        activeCompletions.removeValue(forKey: id)
    }

    /// Only the latest mutation of a browser's emulation continues. DevTools commands execute in
    /// send order, so a cancelled first command cannot overwrite the newer sequence behind it;
    /// stopping it after that response avoids interleaving reset and override commands.
    private static func run(_ commands: [DevToolsCommand], in browser: CraBrowser, markApplied: Bool, completion: (@MainActor (Bool) -> Void)?) {
        let id = ObjectIdentifier(browser)
        let generation = (generations[id] ?? 0) + 1
        generations[id] = generation
        if let superseded = activeCompletions.removeValue(forKey: id) {
            superseded(false)
        }
        activeRuns[id] = generation
        if let completion { activeCompletions[id] = completion }

        func finish(_ succeeded: Bool) {
            guard activeRuns[id] == generation else { return }
            activeRuns.removeValue(forKey: id)
            let completion = activeCompletions.removeValue(forKey: id)
            completion?(succeeded)
        }

        var rendererAcceptedCommand = false

        func step(_ index: Int) {
            guard activeRuns[id] == generation else { return }
            guard index < commands.count else {
                if markApplied {
                    appliedBrowsers.insert(id)
                } else {
                    appliedBrowsers.remove(id)
                }
                finish(true)
                return
            }
            guard !browser.isClosed else {
                appliedBrowsers.remove(id)
                finish(false)
                return
            }
            let command = commands[index]
            browser.sendDevToolsMethod(command.method, params: command.paramsJSON) { _, error in
                MainActor.assumeIsolated {
                    guard activeRuns[id] == generation else { return }
                    if let error {
                        CraLog.note("profile emulation: \(command.method) failed: \(error)")
                        finish(false)
                    } else {
                        // Overrides always begin by clearing the emulation groups. Once Chromium has
                        // accepted any command, a later interruption can still leave state behind, so a
                        // subsequent removal must send the reset sequence instead of assuming nothing ran.
                        if markApplied && !rendererAcceptedCommand {
                            rendererAcceptedCommand = true
                            appliedBrowsers.insert(id)
                        }
                        step(index + 1)
                    }
                }
            }
        }
        step(0)

        // A crashed or wedged renderer must not hold the page's first load forever.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard activeRuns[id] == generation else { return }
            CraLog.note("profile emulation: timed out")
            finish(false)
        }
    }
}
