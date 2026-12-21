// Test double for the bridge only: which windows are a profile's page host. The test compiles the production
// PageHostWindows.swift unchanged, without Chromium.
import AppKit

@MainActor
public enum CraEngineRuntime {
    public static var pageWindows: [NSWindow] = []
    public static func isPageWindow(_ window: NSWindow) -> Bool { pageWindows.contains { $0 === window } }
}
