import CraCEF
import CraCore
import Foundation

/// Applies a profile's persistent developer emulation through Chromium's DevTools emulation
/// domain. Commands are sequenced so a page's held first load resumes only after every override
/// has reached its renderer host; method names are logged, never user-agent or location values.
@MainActor
enum ProfileEmulationSettings {
    private static var appliedBrowsers: Set<ObjectIdentifier> = []

    static func applyInitial(to browser: CraBrowser, emulation: ProfileEmulationConfiguration) {
        apply(emulation, to: browser) { _ in
            browser.resumeInitialLoad()
        }
    }

    static func apply(_ emulation: ProfileEmulationConfiguration, to browser: CraBrowser, completion: (@MainActor (Bool) -> Void)? = nil) {
        run(emulation.overrideCommands, in: browser, markApplied: true, completion: completion)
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
        appliedBrowsers.remove(ObjectIdentifier(browser))
    }

    private static func run(_ commands: [DevToolsCommand], in browser: CraBrowser, markApplied: Bool, completion: (@MainActor (Bool) -> Void)?) {
        let id = ObjectIdentifier(browser)
        func step(_ index: Int, _ succeeded: Bool) {
            guard index < commands.count else {
                if markApplied {
                    appliedBrowsers.insert(id)
                } else {
                    appliedBrowsers.remove(id)
                }
                completion?(succeeded)
                return
            }
            guard !browser.isClosed else {
                appliedBrowsers.remove(id)
                completion?(false)
                return
            }
            let command = commands[index]
            browser.sendDevToolsMethod(command.method, params: command.paramsJSON) { _, error in
                MainActor.assumeIsolated {
                    if let error {
                        CraLog.note("profile emulation: \(command.method) failed: \(error)")
                        step(commands.count, false)
                    } else {
                        step(index + 1, succeeded)
                    }
                }
            }
        }
        step(0, true)
    }
}
