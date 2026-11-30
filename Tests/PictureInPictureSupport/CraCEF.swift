import AppKit

// What PictureInPictureChrome.swift takes from CraCEF, for scripts/test-pip-overlay.sh.

@MainActor
public enum CraCEFRuntime {
    /// Over another app's full-screen Space too (#206): nothing to do without Chromium.
    public static func floatOverFullScreenSpaces(_ window: NSWindow) {}
}

/// CraCEF.h's attach with AppKit's exceptions caught (crash-pip-attach-exception); Swift can't catch them, and nothing
/// here throws.
@MainActor
public func craAttachChildWindow(_ parent: NSWindow, _ child: NSWindow, ordered place: NSWindow.OrderingMode) -> String? {
    parent.addChildWindow(child, ordered: place)
    child.orderFront(nil)
    return nil
}
