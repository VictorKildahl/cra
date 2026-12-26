import CoreGraphics
import Foundation

/// A window in the window server's list (CGWindowListCopyWindowInfo, front to back).
public struct StackedWindow: Equatable {
    public var number: Int
    public var pid: Int32
    public var layer: Int
    /// From the top left of the main display, as the window server gives it.
    public var bounds: CGRect

    public init(number: Int, pid: Int32, layer: Int = 0, bounds: CGRect) {
        self.number = number
        self.pid = pid
        self.layer = layer
        self.bounds = bounds
    }

    #if os(macOS)
    /// The window server's description of each window, front to back; entries it can't read are left out.
    public static func stack(from info: [[String: Any]]) -> [StackedWindow] {
        info.compactMap { w in
            guard let number = (w[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return nil }
            return StackedWindow(number: number, pid: pid, layer: layer, bounds: bounds)
        }
    }
    #endif
}

/// A Little Window opened from another app leaves Cra's browser window where it was (#607). macOS raises an app's main
/// window as it comes forward for a link, so Cra's browser window rose over the app the link came from, on its own
/// display, as the Little Window came up on another one. Arc 1.173.1 does the same (docs/arc-parity.md); Cra doesn't, on
/// purpose (Victor, 20 Nov 2026). Cra notes the window that was just in front of the browser window and puts it back
/// behind it, as the link arrives and again as the Little Window comes up.
public enum LittleWindowRaise {
    /// Whether macOS brings Cra forward with something for it to open, a link clicked in another app, from the flags of
    /// AppKit's activation event. The link itself comes 1 to 15 ms later, after AppKit has raised the browser window: put
    /// back only then, it showed in front for 50 to 80 ms. The flag isn't documented (measured on macOS 27, 22 Dec 2026:
    /// 0x440 for a link, 0x40 for another app's activate or a reopen); without it the windows go back as the link arrives.
    public static func comesForwardForLink(activationFlags: Int) -> Bool { activationFlags & 0x400 != 0 }

    /// Whether the windows go back behind the other app as Cra comes forward. A window picked in Mission Control brings
    /// Cra forward with the link's flag too (0x440, measured on macOS 26.7, 24 Dec 2026), Mission Control still on screen:
    /// the user picked that window, and it stays in front (#2596). A link can't be clicked there.
    public static func staysBehindForLink(activationFlags: Int, missionControl: Bool) -> Bool {
        comesForwardForLink(activationFlags: activationFlags) && !missionControl
    }

    /// Whether the user clicked one of Cra's windows in Stage Manager's strip, which brings Cra forward with the link's flag
    /// too (#2596). The window server lists a window in the strip at its thumbnail's size, `realSizes` has its own, and the
    /// pointer is on it or on the app icon WindowManager draws at its corner. A link's click has the pointer in the other
    /// app's window. `pointer` and `stack` count from the top left of the main display, as Cra begins to come forward.
    public static func pickedInStageManager(pointer: CGPoint, stack: [StackedWindow], realSizes: [Int: CGSize], pid: Int32) -> Bool {
        stack.contains { thumbnail in
            guard thumbnail.pid == pid, let real = realSizes[thumbnail.number],
                  thumbnail.bounds.width < real.width / 2, thumbnail.bounds.height < real.height / 2 else { return false }
            // The strip's own windows are no larger than about a thumbnail; anything larger over it is another app's window.
            func ofTheStrip(_ w: StackedWindow) -> Bool {
                w.bounds.width <= thumbnail.bounds.width * 1.5 && w.bounds.height <= thumbnail.bounds.height * 1.5
                    && w.bounds.intersects(thumbnail.bounds)
            }
            guard let top = stack.first(where: { $0.layer == 0 && $0.bounds.contains(pointer) }) else { return false }
            return top.number == thumbnail.number || ofTheStrip(top)
        }
    }

    /// How long the windows wait behind the other app for the link: it came 1 to 54 ms after Cra was in front.
    public static let linkWait: TimeInterval = 0.25

    /// Whether the window with the keyboard comes back in front once `linkWait` is over and no link came: it was put
    /// behind for one, and Cra is still the app in front. Cra was brought forward for itself then (a window switcher's
    /// pick, say), and would be in front with its window behind the other app (#2596).
    public static func comesBackWithoutLink(craActive: Bool, window: Int?, putBehind: [Int]) -> Bool {
        guard craActive, let window else { return false }
        return putBehind.contains(window)
    }

    /// Other apps' normal windows in front of window `number` that overlap it.
    public static func othersOver(_ number: Int, in stack: [StackedWindow], pid: Int32) -> Int {
        guard let i = stack.firstIndex(where: { $0.number == number }) else { return 0 }
        let mine = stack[i]
        return stack[..<i].filter { $0.pid != pid && $0.layer == 0 && $0.bounds.intersects(mine.bounds) }.count
    }

    #if os(macOS)
    // The window server's list exists only on the Mac (the iPhone app builds CraCore too).
    public static func othersOver(_ number: Int, in info: [[String: Any]], pid: Int32 = getpid()) -> Int {
        othersOver(number, in: StackedWindow.stack(from: info), pid: pid)
    }
    #endif

    /// Whether the floating sidebar's panels go to the front as they come out, which takes their browser window with them
    /// (a child window ordered to the front takes its window). Only for the window in use with no other app's window over
    /// it. Else they go just above their window, which stays where it is: behind the window in use (#1081), and behind the
    /// other app's window a press on Picture in Picture left over it, with Cra in front only for that window (#1882):
    /// there the browser window was key and came out over the other app's window (#1909).
    public static func sidebarPanelsToFront(windowInUse: Bool, othersOver: Int) -> Bool { windowInUse && othersOver == 0 }

    /// The other app's normal window just in front of window `number`, over it: the one it goes back
    /// behind once the Little Window is up. Nil when nothing of another app's covers it (it was in
    /// front, so rising takes nothing from anyone).
    public static func anchor(for number: Int, in stack: [StackedWindow], pid: Int32) -> Int? {
        guard let i = stack.firstIndex(where: { $0.number == number }) else { return nil }
        let mine = stack[i]
        return stack[..<i].last { $0.pid != pid && $0.layer == 0 && $0.bounds.intersects(mine.bounds) }?.number
    }

    /// Whether window `number` goes back behind `anchor`: while both are on screen. Not by whether it rose: the window
    /// server's list catches up with AppKit's raise only later, so a check of the order missed it and the browser
    /// window stayed in front until the Little Window had grown in. Ordered behind the window just in front of it, it stays where
    /// it was. Not when either is gone from the screen (closed, minimized, another Space).
    /// `isKey` with `clickedIfKey` (the Little Window has had the keys): the browser window was clicked meanwhile, is in
    /// use and stays in front. Before the Little Window has had them, a key browser window is key only because Cra came
    /// forward (AppKit hands the keys back to the window that had them) and goes back all the same; skipping it left
    /// it in front until the Little Window had grown in.
    public static func goesBack(_ number: Int, behind anchor: Int, in stack: [StackedWindow],
                                isKey: Bool = false, clickedIfKey: Bool = false) -> Bool {
        if isKey && clickedIfKey { return false }
        return stack.contains { $0.number == number } && stack.contains { $0.number == anchor }
    }
}
