import Foundation
import Observation

/// Every Boost (Arc's per-site restyles): the user's own in boosts.json in the data folder, then the ones
/// built into Cra (BuiltInBoosts), whose switches are kept in disabled-built-in-boosts.json.
@MainActor
@Observable
final class BoostStore {
    static let shared = BoostStore()
    @ObservationIgnored private let file = JSONStore<[Boost]>("boosts.json")
    @ObservationIgnored private let offFile = JSONStore<[UUID]>("disabled-built-in-boosts.json")
    private(set) var boosts: [Boost]

    private init() { boosts = BuiltInBoosts.merged(file.load(or: { [] }), off: Set(offFile.load(or: { [] }))) }

    func boost(_ id: UUID) -> Boost? { boosts.first { $0.id == id } }
    /// The site's own Boost: a built-in is never the one New Boost opens, as only its switch is kept.
    func boost(forHost host: String) -> Boost? {
        boosts.first { $0.host == Boost.siteHost(host) && !BuiltInBoosts.isBuiltIn($0.id) }
    }

    /// Whether a page can have a boost: a website.
    static func canBoost(_ url: String) -> Bool { URL(string: url)?.host != nil && url.hasPrefix("http") }

    /// The site's boost, made when it has none (Arc's New Boost opens the one a site has).
    func boostForSite(of url: String) -> Boost? {
        guard Self.canBoost(url), let host = URL(string: url)?.host else { return nil }
        if let b = boost(forHost: host) { return b }
        let b = Boost(host: host)
        boosts.append(b)
        save(b.id)
        return b
    }

    func update(_ boost: Boost) {
        guard let i = boosts.firstIndex(where: { $0.id == boost.id }) else { return }
        boosts[i] = boost
        save(boost.id)
        BoostStore.changed?(boost.host)
    }

    /// A boost from a link or the gallery (BoostInstall): added, or put in place of the one with its id.
    func add(_ boost: Boost) {
        if let i = boosts.firstIndex(where: { $0.id == boost.id }) { boosts[i] = boost } else { boosts.append(boost) }
        save(boost.id)
        BoostStore.changed?(boost.host)
    }

    /// A built-in Boost isn't deleted: Library ▸ Boosts offers Turn Off for it.
    func delete(_ id: UUID) {
        let kept = BuiltInBoosts.deleting(id, from: boosts)
        guard kept.count != boosts.count else { return }
        let host = boost(id)?.host
        boosts = kept
        save(id)
        if let host { BoostStore.changed?(host) }
    }

    /// A built-in's change keeps its switch only; the user's own Boosts are kept whole.
    private func save(_ id: UUID) {
        if BuiltInBoosts.isBuiltIn(id) { offFile.save(BuiltInBoosts.off(in: boosts)) } else { file.save(BuiltInBoosts.saved(boosts)) }
    }

    /// The pages on a host get their boost again (set by the app: BrowserManager re-applies).
    @ObservationIgnored static var changed: ((String) -> Void)?
}
