import Foundation

/// The space a Little Window's "Open in <space>" (⌘O) names.
///
/// Until a space is picked it normally follows the browser window used last (Arc 1.171, #92).
/// A site's saved profile can supply that automatic space.
/// If the automatic destination is playing video, an idle window on the page’s profile can take it (#1007).
/// A space picked in the Little Window (its command bar's "Switch
/// to <space>") stays, whatever the browser window switches to (#316). The pick is that window's
/// only: the next Little Window follows the window used last again, so a link from another app
/// doesn't open in a space, and with that space's sign-ins, picked earlier. Air Traffic Control
/// sets a Little Window's space for good. A Little Window that names its space when it opens
/// (cra://open, an Air Traffic Control route, #168 #258) keeps that one.
public struct LittleWindowTarget: Equatable, Sendable {
    /// The space explicitly requested when this window opened or picked in it; nil for an automatic target.
    public private(set) var picked: UUID?

    private var remembered: UUID?

    public init(requested: UUID? = nil, remembered: UUID? = nil) {
        picked = requested
        self.remembered = requested == nil ? remembered : nil
    }

    /// A space picked in this Little Window: it stays here.
    public mutating func pick(_ id: UUID) {
        picked = id
        remembered = nil
    }

    /// A deleted destination gives way to the window used last.
    public mutating func forget(exists: (UUID) -> Bool) {
        if let p = picked, !exists(p) { picked = nil }
        if let remembered, !exists(remembered) { self.remembered = nil }
    }

    public func space(lastUsed: UUID) -> UUID { picked ?? remembered ?? lastUsed }

    /// The first idle window on the page's profile when the proposed physical destination is playing video.
    /// Pass normal windows in front-to-back order. A nil result keeps the proposed destination.
    public static func alternativeWindow(lastUsed destination: UUID, profile: UUID?,
                                         windows: [(id: UUID, profile: UUID?, hasPlayingVideo: Bool)]) -> UUID? {
        guard windows.contains(where: { $0.id == destination && $0.hasPlayingVideo }) else { return nil }
        return windows.first { $0.profile == profile && !$0.hasPlayingVideo }?.id
    }
}
