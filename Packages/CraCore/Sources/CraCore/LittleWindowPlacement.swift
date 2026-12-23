import CoreGraphics

/// Where a new Little Window opens: in the middle of the screen it opens on, as Little Arc does, and 24 pt down and right
/// for each other Little Window already on screen, so a second one doesn't hide the first. Arc keeps a Little Arc's size
/// (LittleBrowserWindow_size), not where it was. Peeks and windows out of sight don't count: a Peek waiting on its tab
/// pushed the only Little Window on screen off the middle (#1871).
public enum LittleWindowPlacement {
    /// What another Little Window is for the count.
    public struct Other: Equatable, Sendable {
        public var isPeek: Bool
        public var isShown: Bool

        public init(isPeek: Bool, isShown: Bool) {
            self.isPeek = isPeek
            self.isShown = isShown
        }
    }

    /// Whether a Little Window's size is the one the next opens at: any size the person gave it, also through a window
    /// manager, macOS' tiling or the green button, as Little Arc does (measured in Arc 1.178.2, #2430). Only a drag of
    /// its edge counted before. `placed` is the size Cra last gave it; a size macOS gave it because a display came or
    /// went isn't the person's either.
    public static func remembers(_ size: CGSize, placed: CGSize, displaysChanged: Bool) -> Bool {
        !displaysChanged && size != placed
    }

    public static let cascadeStep: CGFloat = 24

    /// How many steps down and right: the standalone Little Windows on screen.
    public static func cascade(_ others: [Other]) -> Int { others.filter { !$0.isPeek && $0.isShown }.count }

    /// The window's frame for `size` on a screen whose visible frame is `screen` (AppKit's, y up): 40 pt smaller than the
    /// screen at most, centred and cascaded, kept on the screen.
    public static func frame(size: CGSize, screen: CGRect, cascade: Int) -> CGRect {
        let w = min(size.width, screen.width - 40), h = min(size.height, screen.height - 40)
        let n = CGFloat(cascade) * cascadeStep
        var x = screen.midX - w / 2 + n, y = screen.midY - h / 2 - n
        x = min(max(screen.minX, x), screen.maxX - w)
        y = min(max(screen.minY, y), screen.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
