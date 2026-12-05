import Foundation

/// Where a click on a Notify Me notification opens the watched page when no tab shows it. The watch loaded the page
/// with one profile's cookies, so the tab opens in a space of that profile: never in an incognito space, and never in
/// another profile's, where the person would see the page as somebody else (or signed out).
public enum PageWatchOpening {
    public struct Space: Equatable, Sendable {
        public let id: UUID
        /// As `Space.profileID`: nil is the Default profile.
        public let profileID: UUID?
        public let incognito: Bool

        public init(id: UUID, profileID: UUID?, incognito: Bool = false) {
            self.id = id
            self.profileID = profileID
            self.incognito = incognito
        }
    }

    /// The space to open in: `front` when it uses `profileID` and isn't incognito, else the first of `spaces` that
    /// does, in their order. Nil when none does (the last space of that profile was given another one, while the
    /// watch kept checking with it): the app then makes a space for the profile.
    public static func space(profileID: UUID?, front: UUID, spaces: [Space]) -> UUID? {
        let fitting = spaces.filter { $0.profileID == profileID && !$0.incognito }
        return fitting.first { $0.id == front }?.id ?? fitting.first?.id
    }
}
