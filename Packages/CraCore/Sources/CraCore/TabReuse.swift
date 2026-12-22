import Foundation

/// Reusing a tab must keep its sign-in context and its full address, including query and fragment.
public enum TabReuse {
    public struct Candidate {
        public let id: UUID
        public let url: String
        public let profile: String?

        public init(id: UUID, url: String, profile: String?) {
            self.id = id
            self.url = url
            self.profile = profile
        }
    }

    /// Candidates belong to the destination space, in sidebar order. Internal pages and empty pop-ups are not links.
    public static func match(_ url: String, profile: String?, excluding source: UUID? = nil,
                             candidates: [Candidate]) -> UUID? {
        guard let address = URL(string: url), let scheme = address.scheme?.lowercased(),
              ["http", "https"].contains(scheme), address.host != nil else { return nil }
        return candidates.first { $0.id != source && $0.url == url && $0.profile == profile }?.id
    }
}
