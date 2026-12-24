import Foundation

/// One page of a mixed site that moved to WebKit for the video it plays (`MixedMediaSite`). The
/// choice is the page's, not the site's: the tab's next video, or anything that isn't a video,
/// is Chromium's again (`ProtectedMediaSites.holds`).
public struct SwitchedPage: Equatable, Sendable {
    public enum How: String, Equatable, Sendable {
        /// The prompt's Once.
        case once
        /// The site's protected videos switch without asking (the prompt's Always).
        case always
    }

    /// `MixedMediaSite.host`.
    public var site: String
    /// `ProtectedMediaSites.pageKey`.
    public var key: String
    public var how: How
    /// Where the video was in Chromium, in seconds, for a site with no time in its address: the
    /// WebKit page seeks there once (`ProtectedVideoHandoff.seekScript`).
    public var resumeAt: Double?

    public init(site: String, key: String, how: How, resumeAt: Double? = nil) {
        self.site = site
        self.key = key
        self.how = how
        self.resumeAt = resumeAt
    }
}

/// What the prompt says and offers when a Chromium page of a mixed site asks for Widevine.
public struct ProtectedVideoPrompt: Equatable, Sendable {
    public enum Choice: String, Equatable, Sendable {
        case once = "Once"
        case always = "Always"

        /// The button's words, in Cra's language.
        public var title: String { self == .once ? L10n.tr("Once") : L10n.tr("Always") }
    }

    /// It names the cost with the gain: the page's extensions stop.
    public static var text: String { L10n.tr("Protected video: better quality with Safari's engine, no extensions") }

    public var site: MixedMediaSite
    /// An incognito page offers Once only: Always would write the site to disk.
    public var choices: [Choice]

    public init(site: MixedMediaSite, incognito: Bool) {
        self.site = site
        choices = incognito ? [.once] : [.once, .always]
    }
}

/// The Site Control Center's Safari's Engine row: what is in force for the page, and with it what
/// a click does.
public enum SafariEngineRow: Equatable, Sendable {
    /// The whole site plays in WebKit. A click takes the site back to Chromium.
    case on
    /// A Chromium page that asked for Widevine, on a site that isn't mixed. A click moves the site.
    case off
    /// A mixed site whose protected videos switch without asking. A click stops that, and takes a
    /// switched page back to Chromium.
    case protectedVideos
    /// This page was switched Once. A click takes it back to Chromium.
    case thisVideo
    /// A Chromium page of a mixed site that asked for Widevine and stayed. A click switches the
    /// site's protected videos from now on, this one included.
    case videosOff

    public var state: String {
        switch self {
        case .on: L10n.tr("On")
        case .off, .videosOff: L10n.tr("Off")
        case .protectedVideos: L10n.tr("Protected Videos")
        case .thisVideo: L10n.tr("This Video")
        }
    }

    public var isOn: Bool { self != .off && self != .videosOff }

    /// The row's help (its tooltip): what its click changes, and what doesn't carry over to Safari's
    /// engine (#1203). `site` is the page's ("github.com").
    public func help(site: String) -> String {
        switch self {
        case .off:
            L10n.tr("\(site) opens in Safari’s engine from now on. Chrome extensions don’t run there, and a Boost’s colours tint pictures too. \(site)’s own cookies come along, so you stay signed in; sites it signs in through, like Google or Apple, ask once more there.")
        case .on:
            L10n.tr("\(site) opens in Chromium again, with your extensions. What you signed into in Safari’s engine stays there: Chromium has the sign-ins it had before.")
        case .videosOff:
            L10n.tr("This site’s protected videos open in Safari’s engine from now on, for better quality. Extensions don’t run on those pages; the rest of the site stays in Chromium.")
        case .protectedVideos:
            L10n.tr("This site’s protected videos open in Chromium again, and a video open in Safari’s engine moves back.")
        case .thisVideo:
            L10n.tr("This video opens in Chromium again, with your extensions.")
        }
    }
}

/// Which pages of mixed sites asked for Widevine, were switched to WebKit or were left in
/// Chromium, by tab. Kept for the session only: a switched page that is restored after a
/// relaunch opens in Chromium and asks again (or switches, with Always).
public struct ProtectedVideoPages: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Not a mixed site's page, or one the user left in Chromium.
        case nothing
        /// Show the prompt.
        case asks
        /// Always was chosen for the site: the page moves now.
        case switches
    }

    public private(set) var switched: [UUID: SwitchedPage] = [:]
    /// The page each tab's Chromium last saw ask for Widevine (its key).
    private var asked: [UUID: String] = [:]
    /// The asked page that still waits for an answer.
    private var waiting: [UUID: String] = [:]
    /// Pages the prompt's ✕ (or the row) left in Chromium: they aren't asked about again.
    private var declined: [UUID: Set<String>] = [:]

    public init() {}

    /// A Chromium page of `tab` at `url` asked for Widevine. Nothing happens on a page where its
    /// site plays no video (`MixedMediaSite.videoPaths`), with Always too.
    public mutating func widevineRequested(tab: UUID, url: String, sites: ProtectedMediaSites, choices: ProtectedMediaChoices) -> Step {
        guard let site = sites.mixedSite(for: url), sites.playsVideo(at: url), let key = sites.pageKey(for: url) else { return .nothing }
        asked[tab] = key
        if choices.switchesProtectedVideos(on: site) {
            waiting[tab] = nil
            return .switches
        }
        if declined[tab]?.contains(key) == true { return .nothing }
        waiting[tab] = key
        return .asks
    }

    /// The prompt `tab` should show while its Chromium page is at `url`, nil when none is due.
    public func prompt(tab: UUID, url: String, incognito: Bool, sites: ProtectedMediaSites) -> ProtectedVideoPrompt? {
        guard let key = waiting[tab], key == sites.pageKey(for: url), let site = sites.mixedSite(for: url) else { return nil }
        return ProtectedVideoPrompt(site: site, incognito: incognito)
    }

    /// Whether `tab`'s Chromium page at `url` asked for Widevine.
    public func asked(tab: UUID, url: String, sites: ProtectedMediaSites) -> Bool {
        asked[tab] != nil && asked[tab] == sites.pageKey(for: url)
    }

    /// `tab`'s Chromium page moved on to `url`: what it asked at another page no longer counts.
    public mutating func navigated(tab: UUID, to url: String, sites: ProtectedMediaSites) {
        let key = sites.pageKey(for: url)
        if asked[tab] != key { asked[tab] = nil }
        if waiting[tab] != key { waiting[tab] = nil }
    }

    /// Once or Always (or the row): the page at `url` is WebKit's from here. nil off a mixed site.
    @discardableResult
    public mutating func switching(tab: UUID, url: String, how: SwitchedPage.How, resumeAt: Double? = nil, sites: ProtectedMediaSites) -> SwitchedPage? {
        guard let site = sites.mixedSite(for: url), let key = sites.pageKey(for: url) else { return nil }
        let page = SwitchedPage(site: site.host, key: key, how: how, resumeAt: resumeAt)
        switched[tab] = page
        waiting[tab] = nil
        declined[tab]?.remove(key)
        return page
    }

    /// The WebKit page was made and told where to seek: a page made later (the tab waking from
    /// sleep) doesn't seek there again.
    public mutating func resumed(tab: UUID) { switched[tab]?.resumeAt = nil }

    /// The prompt's ✕: the page at `url` stays in Chromium and isn't asked about again.
    public mutating func declining(tab: UUID, url: String, sites: ProtectedMediaSites) {
        guard let key = sites.pageKey(for: url) else { return }
        declined[tab, default: []].insert(key)
        waiting[tab] = nil
    }

    /// A switched page's address changed to `url` (YouTube changes videos without a navigation).
    /// True when it is no longer the page that was switched: the tab goes back to Chromium.
    public mutating func leaves(tab: UUID, to url: String, sites: ProtectedMediaSites) -> Bool {
        guard let page = switched[tab], !sites.holds(page, at: url) else { return false }
        switched[tab] = nil
        return true
    }

    /// The Site Control Center took the switched page back to Chromium: it isn't asked about again.
    public mutating func returning(tab: UUID) {
        guard let page = switched.removeValue(forKey: tab) else { return }
        declined[tab, default: []].insert(page.key)
        waiting[tab] = nil
    }

    /// What the row's click on Off does to the page: Always, as the prompt's; an incognito page
    /// moves Once, so its site isn't written to disk.
    public static func rowSwitch(incognito: Bool) -> SwitchedPage.How { incognito ? .once : .always }

    /// A tab may already have unloaded its page when it is archived. Keep choices for tabs that
    /// still exist, including sleeping tabs that need their engine choice when they wake.
    public mutating func forgetMissingTabs(exists: (UUID) -> Bool) {
        let tracked = Set(switched.keys).union(asked.keys).union(waiting.keys).union(declined.keys)
        for tab in tracked where !exists(tab) { forget(tab: tab) }
    }

    /// The tab closed.
    public mutating func forget(tab: UUID) {
        switched[tab] = nil
        asked[tab] = nil
        waiting[tab] = nil
        declined[tab] = nil
    }

    /// The Safari's Engine row for `tab`'s page, nil for no row. Every web page has it, whether or
    /// not it asked for Widevine (#1203: either engine for any site), a mixed site's too: YouTube's
    /// pages had none until one asked, which its ordinary videos never do, so YouTube couldn't be
    /// put in Safari's engine at all. A mixed site's Chromium page that asked gets the videos' row
    /// instead, and so does every page of a site whose protected videos switch with Always.
    public func row(tab: UUID, url: String, engine: PageEngine, sites: ProtectedMediaSites,
                    choices: ProtectedMediaChoices) -> SafariEngineRow? {
        switch engine {
        case .webKit:
            guard let page = switched[tab] else { return .on }
            return choices.protectedVideos.contains(page.site) ? .protectedVideos : .thisVideo
        case .chromium:
            guard sites.isEnabled, ProtectedMediaSites.webHost(of: url) != nil else { return nil }
            guard let site = sites.mixedSite(for: url) else { return .off }
            if choices.switchesProtectedVideos(on: site) { return .protectedVideos }
            return asked(tab: tab, url: url, sites: sites) ? .videosOff : .off
        }
    }
}

/// How a page's request for Widevine reaches Cra (the scripts PageScript runs in every frame).
///
/// A wrapper in the page's world sees `navigator.requestMediaKeySystemAccess('com.widevine…')`
/// and tells Cra's isolated world of the same frame, through an event whose name (`channel`) is
/// random per launch. A request counts for the page, whichever frame made it: a player is often
/// a frame of its own (Fandango at Home's `player_frame.html`), so a frame's isolated world tells
/// the top frame's, which keeps the page's answer. A frame of the page's own origin raises the
/// same event on the top window; one of another origin can't touch that window, so it posts a
/// message instead, which the top frame stops at its own listener (a page that listened before
/// Cra's script was in, on a new tab's first page, can still see that one string).
///
/// A frame from another site runs in another process in Chromium, where Cra's scripts aren't
/// installed (they go in through the page's own protocol session): its request isn't seen.
/// WebKit runs them in every frame.
///
/// - `__cra.drm`: the page asked (the Site Control Center's Safari's Engine switch reads it).
/// - `__cra.drmNext()`: a promise that settles the next time the page asks, with the page's
///   address then, or with "" when a later call takes its place. Cra leaves one waiting in a
///   mixed site's page (`nextRequest`), so the page tells Cra and nothing polls.
///
/// Once a page has asked, each `encrypted` media event counts as asking again: a player that
/// changes videos without a navigation may keep the key system it got and not ask twice.
///
/// **Widevine that fails** (`__cra.drmFailed`, `__cra.drmFailNext()`): the services that want
/// Verified Media Path refuse Cra's Chromium at the licence (Spotify's 403, Disney+'s error 83).
/// A key session counts as failed when its keys went to a `<video>` or `<audio>` element
/// (`setMediaKeys`) and then the licence was refused (`update` rejected), every key came back
/// `output-restricted` or `internal-error`, a licence request went unanswered for
/// `answerWithin` while the session stayed open, or the page closed the session before its licence
/// came while no licence had worked in that frame yet (SoundCloud, #1447: its licence server's 403
/// never reaches the session; the player takes the keys off, closes it and tries the next track).
/// Once a licence has worked, a session closed unanswered is a track skipped, not a refusal.
/// Only playback fails: a page that only asks for
/// Widevine (a fingerprinting script) or plays in Chromium tells nothing. Told once per session,
/// to the top frame the same way as a request.
public enum WidevineSignal {
    /// The key systems whose failures move a site: Widevine's. A test run adds
    /// Clear Key (`CRA_WIDEVINE_KEY_SYSTEMS`), which every Chromium has, to fail on purpose.
    public static let failingKeySystems = ["com.widevine"]

    /// How long a licence request may go unanswered before it counts as refused, in ms.
    public static let answerWithin = 10_000

    /// The page's world, in every frame: the wrapper, and the watch on Widevine that fails.
    public static func pageWorld(channel: String, keySystems: [String] = failingKeySystems, answerWithin: Int = answerWithin) -> String {
        let systems = (try? JSONEncoder().encode(keySystems)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return """
        (() => {
          const proto = window.Navigator?.prototype, request = proto?.requestMediaKeySystemAccess;
          if (!request) return;
          const watched = \(systems), watches = k => watched.some(p => String(k).startsWith(p));
          const keysWatched = new WeakSet(), attached = new WeakSet();
          const keysOf = new WeakMap(), asked = new WeakMap(), failed = new WeakSet();
          let licensed = false;
          const wrap = (o, name, f) => {
            const old = o?.[name];
            if (typeof old !== 'function') return;
            const value = { [name](...a) { return f.call(this, old, a); } }[name];
            Object.defineProperty(value, 'length', { value: old.length });
            Object.defineProperty(o, name, { configurable: true, writable: true, value });
          };
          const then = (r, f) => { if (r && typeof r.then === 'function') r.then(f, () => {}); };
          wrap(proto, 'requestMediaKeySystemAccess', function (old, [keySystem, configs]) {
            if (String(keySystem).startsWith('com.widevine')) dispatchEvent(new CustomEvent('\(channel)d'));
            return old.call(this, keySystem, configs);
          });
          const fail = session => {
            const keys = keysOf.get(session);
            if (!keys || !attached.has(keys) || failed.has(session)) return;
            failed.add(session);
            dispatchEvent(new CustomEvent('\(channel)x'));
          };
          // Known by its own keySystem: Shaka Player 4 gets the access from
          // navigator.mediaCapabilities.decodingInfo, never from requestMediaKeySystemAccess.
          wrap(window.MediaKeySystemAccess?.prototype, 'createMediaKeys', function (old, a) {
            const r = old.apply(this, a);
            let keySystem = '';
            try { keySystem = this.keySystem; } catch {}
            if (watches(keySystem)) then(r, k => { if (k && typeof k === 'object') keysWatched.add(k); });
            return r;
          });
          wrap(window.HTMLMediaElement?.prototype, 'setMediaKeys', function (old, a) {
            if (a[0] && keysWatched.has(a[0])) attached.add(a[0]);
            return old.apply(this, a);
          });
          wrap(window.MediaKeys?.prototype, 'createSession', function (old, a) {
            const s = old.apply(this, a);
            if (!keysWatched.has(this) || !s || typeof s.addEventListener !== 'function') return s;
            keysOf.set(s, this);
            const n = { asked: 0, answered: 0, closed: false };
            asked.set(s, n);
            then(s.closed, () => {
              n.closed = true;
              if (!licensed && n.answered < n.asked) fail(s);
            });
            s.addEventListener('message', e => {
              if (e.messageType && e.messageType !== 'license-request') return;
              const mine = ++n.asked;
              setTimeout(() => { if (!n.closed && n.answered < mine) fail(s); }, \(answerWithin));
            });
            s.addEventListener('keystatuseschange', () => {
              const all = [];
              try { s.keyStatuses.forEach(status => all.push(status)); } catch {}
              if (all.length && all.every(x => x === 'output-restricted' || x === 'internal-error')) fail(s);
            });
            return s;
          });
          wrap(window.MediaKeySession?.prototype, 'update', function (old, a) {
            const n = asked.get(this);
            if (n) n.answered = n.asked;
            const r = old.apply(this, a);
            if (n && r && typeof r.then === 'function') r.then(() => { licensed = true; }, () => fail(this));
            return r;
          });
        })();
        """
    }

    /// Cra's isolated world, in every frame: statements for the script that made `cra`
    /// (`window.__cra`).
    public static func isolatedWorld(channel: String) -> String {
        """
        cra.drmN = 0;
        cra.drmSeen = 0;
        const drmTop = window.top === window;
        const drmAsked = () => { cra.drm = true; cra.drmN++; cra.drmTell?.(); };
        const drmTold = () => {
          drmAsked();
          if (drmTop) return;
          try { window.top.dispatchEvent(new CustomEvent('\(channel)d')); } catch {
            try { window.top.postMessage('\(channel)f', '*'); } catch {}
          }
        };
        addEventListener('\(channel)d', drmTold);
        addEventListener('encrypted', () => { if (cra.drm) drmTold(); }, true);
        if (drmTop) addEventListener('message', e => {
          if (e.data !== '\(channel)f') return;
          e.stopImmediatePropagation();
          drmAsked();
        }, true);
        cra.drmFailedN = 0;
        cra.drmFailedSeen = 0;
        const drmFailed = () => { cra.drmFailed = true; cra.drmFailedN++; cra.drmFailTell?.(); };
        addEventListener('\(channel)x', () => {
          drmFailed();
          if (drmTop) return;
          try { window.top.dispatchEvent(new CustomEvent('\(channel)x')); } catch {
            try { window.top.postMessage('\(channel)y', '*'); } catch {}
          }
        });
        if (drmTop) addEventListener('message', e => {
          if (e.data !== '\(channel)y') return;
          e.stopImmediatePropagation();
          drmFailed();
        }, true);
        cra.drmFailNext = () => new Promise(done => {
          cra.drmFailStop?.();
          cra.drmFailStop = () => done('');
          cra.drmFailTell = () => {
            if (cra.drmFailedN <= cra.drmFailedSeen) return;
            cra.drmFailedSeen = cra.drmFailedN;
            cra.drmFailTell = cra.drmFailStop = null;
            done(location.href);
          };
          cra.drmFailTell();
        });
        cra.drmNext = () => new Promise(done => {
          cra.drmStop?.();
          cra.drmStop = () => done('');
          cra.drmTell = () => {
            if (cra.drmN <= cra.drmSeen) return;
            cra.drmSeen = cra.drmN;
            cra.drmTell = cra.drmStop = null;
            done(location.href);
          };
          cra.drmTell();
        });
        """
    }

    /// Asked in Cra's isolated world of the top frame, and left waiting (`drmNext`). A page that
    /// navigates away ends it with an error.
    public static let nextRequest = "window.__cra?.drmNext?.() ?? ''"

    /// Asked in Cra's isolated world of the top frame of any Chromium page that may move
    /// (`ProtectedMediaSites.movesWhenWidevineFails`), and left waiting (`drmFailNext`): it settles
    /// with the page's address when Widevine fails in any of its frames.
    public static let nextFailure = "window.__cra?.drmFailNext?.() ?? ''"
}

/// What goes with a page when it moves to WebKit for a protected video: the place in the video
/// and the sign-in.
public enum ProtectedVideoHandoff {
    /// Below this the video starts over: nothing to keep.
    public static let leastTime: Double = 5

    /// Asked of the page that moves: the seconds its video is at, -1 without one. The video that
    /// plays, else the one furthest in; a live stream has no place to keep.
    public static let playbackTimeScript = """
    (() => {
      const all = [...document.querySelectorAll('video')].filter(v => v.currentTime > 0 && isFinite(v.duration));
      const v = all.find(v => !v.paused && !v.ended) || all.sort((a, b) => b.currentTime - a.currentTime)[0];
      return v ? v.currentTime : -1;
    })()
    """

    /// The address the page opens at in the other engine, and the time its video still has to be
    /// taken to there. A site with a time in its address (YouTube's `t`) gets it in the address;
    /// any other keeps its address and seeks (`seekScript`).
    public static func address(for url: String, at seconds: Double?, sites: ProtectedMediaSites) -> (url: String, seek: Double?) {
        guard let seconds, seconds.isFinite, seconds >= leastTime, let site = sites.mixedSite(for: url) else { return (url, nil) }
        guard let parameter = site.timeParameter else { return (url, seconds) }
        guard var c = URLComponents(string: url.trimmingCharacters(in: .whitespaces)) else { return (url, nil) }
        var items = (c.queryItems ?? []).filter { $0.name != parameter }
        items.append(URLQueryItem(name: parameter, value: "\(Int(seconds))s"))
        c.queryItems = items
        return (c.string ?? url, nil)
    }

    /// Runs at the start of the WebKit page's documents: the first video of the page at `url`
    /// that knows its length goes to `seconds`. Once, and only until `until` (ms since 1970), so
    /// a reload long after starts where the site puts it.
    public static func seekScript(url: String, seconds: Double, until: Double) -> String {
        let address = (try? JSONEncoder().encode(url)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return """
        (() => {
          if (window.top !== window || location.href !== \(address) || Date.now() > \(until)) return;
          let done = false;
          const seek = e => {
            const v = e.target;
            if (done || !(v instanceof HTMLVideoElement) || !(v.duration > \(seconds))) return;
            done = true;
            try { v.currentTime = \(seconds); } catch {}
          };
          addEventListener('loadedmetadata', seek, true);
          addEventListener('durationchange', seek, true);
        })();
        """
    }

    /// The cookie domains that go with a page of `site`: its own (YouTube's accounts. and consent.
    /// included) and any other that holds its session (`cookieHosts`). Not where it signs in
    /// (`signInHosts`, google.com): Victor, 20 Nov 2026, so one film doesn't put a whole Google
    /// account's sign-in in WebKit's store.
    public static func cookieDomains(for site: MixedMediaSite) -> [String] {
        var seen = Set<String>()
        return ([site.host] + site.cookieHosts).filter { seen.insert($0).inserted }
    }

    /// The cookies to copy from Chromium's answer to Network.getAllCookies (`json`): those of
    /// `cookieDomains`, subdomains included, that are still good at `now`. A
    /// partitioned cookie belongs to an embed on another site and stays. Nothing else in the
    /// profile is touched, and an answer that can't be read copies nothing.
    public static func cookies(fromProtocolAnswer json: String, for site: MixedMediaSite, now: Date = Date()) -> [HTTPCookie] {
        let domains = cookieDomains(for: site)
        return cookies(fromProtocolAnswer: json, now: now) { host in
            domains.contains(where: { host == $0 || host.hasSuffix("." + $0) })
                && !site.excludedHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) })
        }
    }

    /// The cookies that go with a whole site moving to WebKit, from the page at `url`
    /// (the Safari's Engine switch, or Widevine that failed): those the page sends (its host's and
    /// its parent domains') and its subdomains', so it arrives signed in. Nothing of another site.
    public static func cookies(fromProtocolAnswer json: String, forPageAt url: String, now: Date = Date()) -> [HTTPCookie] {
        guard let page = ProtectedMediaSites.webHost(of: url) else { return [] }
        return cookies(fromProtocolAnswer: json, now: now) { host in
            page == host || page.hasSuffix("." + host) || host.hasSuffix("." + page)
        }
    }

    /// Chromium's answer to Network.getAllCookies as cookies, those of a domain `keeps` takes
    /// (without its leading dot), still good at `now` and not partitioned.
    private static func cookies(fromProtocolAnswer json: String, now: Date, keeps: (String) -> Bool) -> [HTTPCookie] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let list = root["cookies"] as? [[String: Any]] else { return [] }
        return list.compactMap { c in
            guard let name = c["name"] as? String, !name.isEmpty, let value = c["value"] as? String,
                  let domain = (c["domain"] as? String)?.lowercased(), c["partitionKey"] == nil else { return nil }
            let host = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            guard !host.isEmpty, keeps(host) else { return nil }
            var p: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: c["path"] as? String ?? "/"]
            if c["session"] as? Bool != true, let expires = c["expires"] as? Double, expires > 0 {
                let date = Date(timeIntervalSince1970: expires)
                guard date > now else { return nil }
                p[.expires] = date
            } else {
                p[.discard] = "TRUE"
            }
            if c["secure"] as? Bool == true { p[.secure] = "TRUE" }
            if c["httpOnly"] as? Bool == true { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            switch (c["sameSite"] as? String)?.lowercased() {
            case "strict": p[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
            case "lax": p[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
            default: break
            }
            return HTTPCookie(properties: p)
        }
    }
}
