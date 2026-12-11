import CoreGraphics

/// Chrome's bubbles that hang from its toolbar: the device chooser of WebUSB, WebHID, Web Serial, MIDI and
/// Bluetooth ("<site> wants to connect"), "Save password?", "Update password?". Chrome anchors each to its
/// location bar or its key icon, in the Browser window that holds Cra's pages, which Cra never shows. So they
/// came up where Chrome's toolbar would be: the chooser off to the left over the page's own buttons, the
/// password bubble at the top right, neither pointing at anything (GitHub #1513). Arc shows the chooser
/// centred on the page with its top on the page's top edge (Arc 1.176, the report's capture: its middle on
/// the window's to the pixel), and Cra puts every such bubble there.
///
/// Everything else Chrome shows for a page keeps its place: an extension's popup (Cra frames it under its
/// own button), the autofill and password suggestions under a field, a tooltip, the Cast dialog (anchored
/// to Cra's own button). Those have no window title or no page's hidden window as their parent; Chrome
/// titles a toolbar bubble's window with its heading.
public enum ChromeToolbarBubble {
    /// Whether a window is such a bubble: Chrome's window class, borderless, titled with its heading, shown
    /// on the hidden window of a page, and not one Cra keeps transparent while it frames it (a popup).
    public static func isOne(className: String, styleMask: UInt, title: String, parentIsPageHost: Bool, alpha: Double) -> Bool {
        className == ChromiumDialog.windowClass && styleMask & 1 == 0 && !title.isEmpty && parentIsPageHost && alpha > 0
    }

    /// Where it goes, in screen coordinates (AppKit's, origin bottom left): centred on `page` with its top on
    /// the page's top, then moved onto `screen` (the visible frame of the page's screen).
    public static func frame(size: CGSize, page: CGRect, screen: CGRect) -> CGRect {
        var x = page.midX - size.width / 2
        var y = page.maxY - size.height
        x = max(screen.minX, min(x, screen.maxX - size.width))
        y = min(screen.maxY - size.height, max(y, screen.minY))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
