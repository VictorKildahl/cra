import Foundation

/// Arc's two-step reveal of the buttons the pointer brings out over the sidebar (#1748): the URL field's buttons over
/// its address, and Clear (with Tidy) over the line above Today. In, the cover goes on at once (the address masked for
/// the buttons, the line cut short for the words) and the buttons fade in over it. Out is the same in reverse: the
/// buttons fade out first, and only once they are gone does the cover come off, in one frame. Both places fade over
/// `fade`, so they come and go as one. Arc 1.177, the reporter's recordings: the URL field's buttons about 0.14 s
/// either way, the line's words about 0.11 s, each cover in one frame. Cra cut both covers away at once on the way
/// out: the URL field dropped its buttons and mask together, and the line grew back under the words still fading.
public struct SidebarHoverReveal: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Nothing out: no cover, no buttons.
        case hidden
        /// Out, or fading in: the cover on, the buttons heading for opaque.
        case shown
        /// Fading out: the buttons heading for transparent, the cover still on.
        case leaving
    }

    public private(set) var phase: Phase

    public init(shown: Bool = false) { phase = shown ? .shown : .hidden }

    /// The buttons and the cover's fade, the sidebar's hover fade (SidebarHoverTiming.control).
    public static var fade: Double { SidebarHoverTiming.control }

    /// Whether the cover is on: the address masked, the line cut short.
    public var covered: Bool { phase != .hidden }

    /// Where the buttons' opacity is heading.
    public var buttonsOpaque: Bool { phase == .shown }

    /// What brings the buttons out says show or hide. Hiding from `hidden` stays there; showing while they leave
    /// turns them round with the cover still on.
    public mutating func show(_ on: Bool) {
        if on { phase = .shown } else if phase == .shown { phase = .leaving }
    }

    /// The buttons' fade out ended: the cover comes off, unless they were brought back meanwhile.
    public mutating func fadedOut() {
        if phase == .leaving { phase = .hidden }
    }
}
