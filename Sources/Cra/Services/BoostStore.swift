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

    /// New Boost: a Boost of its own for the site, the one on (#1857, Victor 17 Dec 2026: several per site, one on
    /// at a time; Arc and #1041 opened the one a site had). The site's Boosts it turns off are kept for `editorClosed`.
    func newBoost(for url: String) -> Boost? {
        guard Self.canBoost(url), let host = URL(string: url)?.host else { return nil }
        let b = Boost(host: host, name: Boost.newName(forHost: host, in: boosts))
        let wasOn = boosts.filter { $0.host == b.host && $0.enabled && !BuiltInBoosts.isBuiltIn($0.id) }.map(\.id)
        boosts = Boost.turningOn(b.id, in: boosts + [b], keeping: Self.builtInIDs)
        fresh = (b.id, wasOn)
        save(b.id)
        BoostStore.changed?(b.host, true)
        return b
    }

    /// A switch (the Site Control Center's row, Library ▸ Boosts): on turns the site's other Boosts off (#1857).
    func setEnabled(_ id: UUID, _ on: Bool) {
        guard var b = boost(id) else { return }
        // A switch pressed beside an open editor decides what the page shows, until the next edit.
        if let p = previewing.flatMap(boost), p.host == b.host { previewing = nil }
        if on {
            boosts = Boost.turningOn(id, in: boosts, keeping: Self.builtInIDs)
            save(id)
            BoostStore.changed?(b.host, true)
        } else {
            b.enabled = false
            update(b)
        }
    }

    /// The Boost open in the editor: while it is off, its site's pages show its look, but don't run its JavaScript
    /// (Boost.showing, #2320).
    @ObservationIgnored private(set) var previewing: UUID?

    func editorOpened(_ id: UUID) { preview(id) }

    private func preview(_ id: UUID?) {
        let was = previewing
        guard was != id else { return }
        previewing = id
        // Only a Boost that is off looks different with the editor open on it.
        for host in Set([was, id].compactMap { $0.flatMap(boost) }.filter { !$0.enabled }.map(\.host)) { BoostStore.changed?(host, false) }
    }

    /// An edit in the editor. The switch stays as it is now: it may have been pressed since the editor opened, and
    /// Reset all Edits makes the Boost anew.
    func edit(_ boost: Boost) {
        var b = boost
        if let now = self.boost(b.id) { b.enabled = now.enabled }
        previewing = b.id
        update(b)
    }

    /// The editor closed on `id`: its pages stop showing it if it is off. The Boost New Boost made goes again if
    /// nothing was set in it, and the site's Boosts it turned off come back on.
    func editorClosed(_ id: UUID) {
        preview(nil)
        guard let f = fresh, f.id == id else { return }
        fresh = nil
        let host = boost(id)?.host
        let kept = Boost.droppingUntouched(id, restoring: f.turnedOff, in: boosts)
        guard kept != boosts else { return }
        boosts = kept
        save(id)
        if let host { BoostStore.changed?(host, true) }
    }

    /// Cra's own Boosts, which keep their switch when another on their site goes on (#1857).
    private static let builtInIDs = Set(BuiltInBoosts.all.map(\.id))

    /// The Boost New Boost made and the site's Boosts it turned off, until its editor closes.
    @ObservationIgnored private var fresh: (id: UUID, turnedOff: [UUID])?

    /// The Boost New Boost made, which the editor's closing drops if it is left untouched (#1857).
    func isFresh(_ id: UUID) -> Bool { fresh?.id == id }

    func update(_ boost: Boost) {
        guard let i = boosts.firstIndex(where: { $0.id == boost.id }) else { return }
        boosts[i] = boost
        save(boost.id)
        BoostStore.changed?(boost.host, boost.enabled)
    }

    /// A boost from a link or the gallery (BoostInstall): added, or put in place of the one with its id; on, it is
    /// the site's one on (#1857).
    func add(_ boost: Boost) {
        if let i = boosts.firstIndex(where: { $0.id == boost.id }) { boosts[i] = boost } else { boosts.append(boost) }
        if boost.enabled && !BuiltInBoosts.isBuiltIn(boost.id) { boosts = Boost.turningOn(boost.id, in: boosts, keeping: Self.builtInIDs) }
        save(boost.id)
        BoostStore.changed?(boost.host, true)
    }

    /// Boosts from an import (#1858), as ArcBoostsImport.adding puts them in: importing again adds nothing.
    func adopt(_ imported: [Boost]) {
        let all = ArcBoostsImport.adding(imported, to: boosts), new = all.dropFirst(boosts.count)
        guard !new.isEmpty else { return }
        boosts = all
        file.save(BuiltInBoosts.saved(boosts))
        for host in Set(new.map(\.host)) { BoostStore.changed?(host, true) }
        CraLog.note("import: \(new.count) boosts, \(new.filter(\.enabled).count) on")
    }

    /// A built-in Boost isn't deleted: Library ▸ Boosts offers Turn Off for it.
    func delete(_ id: UUID) {
        let kept = BuiltInBoosts.deleting(id, from: boosts)
        guard kept.count != boosts.count else { return }
        let host = boost(id)?.host
        boosts = kept
        save(id)
        if let host { BoostStore.changed?(host, true) }
    }

    /// A built-in's change keeps its switch only; the user's own Boosts are kept whole.
    private func save(_ id: UUID) {
        if BuiltInBoosts.isBuiltIn(id) { offFile.save(BuiltInBoosts.off(in: boosts)) } else { file.save(BuiltInBoosts.saved(boosts)) }
    }

    /// The pages on a host get their boost again (set by the app: BrowserManager re-applies). `scripts`: whether the
    /// JavaScript of the Boosts that are on runs again too, false when only a Boost that is off changed.
    @ObservationIgnored static var changed: ((_ host: String, _ scripts: Bool) -> Void)?
}
