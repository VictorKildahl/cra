import CoreGraphics
import Foundation

/// The ring that leaves a key chip in Settings ▸ Shortcuts while it records (#2156, giladgd's recordings of Arc 1.178
/// measured frame by frame, Dec 2026): 1 pt of the accent colour from the chip's edge outward, slower the further it is,
/// fading as it goes. The first comes half a second after the click, then one every 1.2 s until the recording ends.
public enum ShortcutChipRipple {
    public static let wait: TimeInterval = 0.5
    public static let period: TimeInterval = 1.2
    /// How long a ring is on its way, how far it gets and how strong it is as it leaves.
    public static let duration: TimeInterval = 0.7
    public static let reach: CGFloat = 4
    public static let strength: Double = 0.7
    public static let line: CGFloat = 1

    public struct Ring: Equatable, Sendable {
        /// Points outside the chip's edge.
        public let distance: CGFloat
        public let opacity: Double
    }

    /// The ring `time` seconds into the recording, nil between two.
    public static func ring(at time: TimeInterval) -> Ring? {
        guard time >= wait else { return nil }
        let t = (time - wait).truncatingRemainder(dividingBy: period) / duration
        guard t < 1 else { return nil }
        let left = (1 - t) * (1 - t)
        return Ring(distance: reach * (1 - left), opacity: strength * left)
    }

    /// How many rings have left the chip by then.
    public static func count(at time: TimeInterval) -> Int {
        time < wait ? 0 : Int((time - wait) / period) + 1
    }
}
