import Foundation

/// Why a page couldn't be added to Notify Me.
public enum PageWatchAddRefusal: Error, Equatable, Sendable {
    /// `PageWatches.maximumWatches` pages are watched already.
    case limitReached
    /// The page is watched already in that profile (`PageWatches.watch(url:profileID:)` finds it to edit instead).
    case alreadyWatched
    case notAllowed(PageWatchPolicy.Refusal)

    public var message: String {
        switch self {
        case .limitReached: L10n.tr("You can watch up to \(PageWatches.maximumWatches) pages. Remove one to watch this page.")
        case .alreadyWatched: L10n.tr("Cra is already watching this page.")
        case .notAllowed(let refusal): refusal.message
        }
    }
}

/// page-watches.json in the data folder: the pages Notify Me watches, in the order they were added. Every change is
/// a function returning a new value, so the app's service only loads, saves and acts on what these decide.
public struct PageWatches: Codable, Equatable, Sendable {
    /// Ten pages, each loaded unseen at most hourly and one at a time, keeps the background work to a page load
    /// every few minutes at worst.
    public static let maximumWatches = 10

    public var watches: [PageWatch]

    public init(watches: [PageWatch] = []) {
        self.watches = watches
    }

    private enum CodingKeys: String, CodingKey { case watches }

    /// A file without `watches` is empty, and a watch that can't be read is left out rather than failing the file.
    /// More than `maximumWatches` (a newer Cra's cap) load as they are, so saving doesn't delete any.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let list = (try? c.decodeIfPresent([Lossy<PageWatch>].self, forKey: .watches)) ?? []
        watches = list.compactMap(\.value)
    }

    public var canAdd: Bool { watches.count < Self.maximumWatches }

    public func watch(id: UUID) -> PageWatch? { watches.first { $0.id == id } }

    /// The watch on this page in this profile, if any. Addresses match without their #fragment and with the scheme
    /// and host in any case.
    public func watch(url: String, profileID: UUID?) -> PageWatch? {
        let address = Self.address(url)
        return watches.first { $0.profileID == profileID && Self.address($0.url) == address }
    }

    /// `watch` added at the end, or why not: a page `PageWatchPolicy` refuses, one watched already, or the cap.
    public func adding(_ watch: PageWatch, incognito: Bool) -> Result<PageWatches, PageWatchAddRefusal> {
        if let refusal = PageWatchPolicy.refusal(url: watch.url, incognito: incognito) { return .failure(.notAllowed(refusal)) }
        if self.watch(url: watch.url, profileID: watch.profileID) != nil || self.watch(id: watch.id) != nil {
            return .failure(.alreadyWatched)
        }
        guard canAdd else { return .failure(.limitReached) }
        var next = self
        next.watches.append(watch)
        return .success(next)
    }

    public func removing(id: UUID) -> PageWatches {
        var next = self
        next.watches.removeAll { $0.id == id }
        return next
    }

    /// What to look for and how often. The snapshot and history stay: the page is the same page, and the next check
    /// still falls one (new) interval after the last. A new sentence drops the condition read from the old one and the
    /// changes dismissed for it.
    public func editing(id: UUID, lookFor: String, interval: PageWatchInterval) -> PageWatches {
        update(id) {
            let sentence = PageWatch.cleanLookFor(lookFor)
            if sentence != $0.lookFor {
                $0.condition = nil
                $0.dismissed = []
                $0.reading = nil
            }
            $0.lookFor = sentence
            $0.interval = interval
        }
    }

    /// `condition`, read from `sentence`, kept on watch `id` while that is still its sentence: a reading that finished
    /// after the person edited the sentence is about the old one.
    public func keeping(_ condition: PageWatchCondition, for id: UUID, sentence: String) -> PageWatches {
        update(id) {
            guard !$0.lookFor.isEmpty, $0.lookFor == PageWatch.cleanLookFor(sentence) else { return }
            $0.condition = condition
        }
    }

    /// `line`, where a check read the number watch `id` asks about, kept while `sentence` is still its sentence and it
    /// has a condition about a number (set `keeping` first when the same check read both).
    public func keepingReading(_ line: String, for id: UUID, sentence: String) -> PageWatches {
        update(id) {
            guard $0.condition?.isNumeric == true, $0.lookFor == PageWatch.cleanLookFor(sentence) else { return }
            $0.reading = PageWatch.cleanReading(line)
        }
    }

    /// The result of the check of watch `id` that ended at `now` (`PageWatch.recording`). A watch removed while its
    /// page loaded is not brought back.
    public func recording(_ check: PageWatchCheck, for id: UUID, at now: Date) -> PageWatches {
        update(id) { $0 = $0.recording(check, at: now) }
    }

    /// The watch to check now: of those due, the one whose check has been owed longest, the earlier added on a tie.
    /// One at a time; the app asks again once that check is recorded.
    public func next(now: Date) -> PageWatch? {
        var best: (watch: PageWatch, due: Date)?
        for w in watches where w.isDue(now: now) {
            // A watch due because the clock went back (`isDue`) counts as due now, not as the far future.
            let due = min(w.dueDate(), now)
            if best == nil || due < best!.due { best = (w, due) }
        }
        return best?.watch
    }

    private func update(_ id: UUID, _ change: (inout PageWatch) -> Void) -> PageWatches {
        var next = self
        if let i = next.watches.firstIndex(where: { $0.id == id }) { change(&next.watches[i]) }
        return next
    }

    static func address(_ url: String) -> String {
        guard let page = SerializedURL.parse(url),
              var c = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return url }
        c.fragment = nil
        c.scheme = c.scheme?.lowercased()
        c.percentEncodedHost = c.percentEncodedHost?.lowercased()
        return c.string ?? url
    }
}
