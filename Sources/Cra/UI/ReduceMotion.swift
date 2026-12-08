import AppKit

/// System Settings ▸ Accessibility ▸ Display ▸ Reduce motion, read where an animation decides whether to move.
/// cra://debug?reduceMotion=on|off stands in for the switch in a scenario (system goes back to macOS's): GitHub's
/// virtual Mac has it on, where the agent glow's step and the sidebar marks' pulse stood still and their scenarios
/// read nothing (8 Dec 2026).
enum ReduceMotion {
    /// Written on the main thread only, by the debug URL.
    /// What the scenario set, nil for macOS's. SwiftUI's accessibilityReduceMotion doesn't see it, so a view that
    /// reads that one takes this first (MemberCardView).
    nonisolated(unsafe) private(set) static var forced: Bool?

    static var isOn: Bool { forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @MainActor static func force(_ on: Bool?) { forced = on }
}
