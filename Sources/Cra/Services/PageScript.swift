import Foundation

/// Scripts that run in every page before its own (CraCEFRuntime.setDocumentStartScript), so Cra
/// can read what the page itself doesn't expose. Almost all of it runs in an isolated world the
/// page can't see (Chrome extensions' content scripts work the same way); `window.__cra` exists
/// only there:
///
/// - `typed`: fields the user typed into (trusted input events only, so values a framework sets
///   don't count), with the URL they were typed on. Tab sleeping keeps such a page awake.
/// - `volume`: the sidebar player's volume drawer; media that starts playing later gets it too.
/// - `send(action)` / `handlers`: a WebKit page's media session handlers (YouTube, Spotify…), so
///   the player can skip tracks. `setActionHandler` can't be called from outside and its handlers
///   live in the page's world, so a small wrapper there (`mediaSessionWrapper`) keeps them in a
///   closure and answers an event whose name is random per launch: nothing in the page's world
///   names Cra. Chromium pages don't get it: Chromium routes their handlers itself
///   (`Cra.mediaSession`, like Arc), which also finds a handler the page registered before a
///   wrapper could be in place (the first page of a new tab).
/// - `drm`, `drmNext()`: the page asked for Widevine (navigator.requestMediaKeySystemAccess), in
///   any of its frames: the Site Control Center then offers to play the site in Safari's engine,
///   and a mixed site's page (YouTube) is asked about its protected video
///   (docs/protected-media.md). The scripts and how a frame's request reaches the top frame are
///   CraCore's `WidevineSignal`, on the same per-launch event name.
/// - `drmFailed`, `drmFailNext()`: Widevine failed to play in any of the page's frames (a licence
///   refused, keys that can't play, a licence request no one answered): the site moves to
///   Safari's engine (`WidevineSignal`, docs/protected-media.md).
/// - `lt`: the top frame's long tasks (50 ms or more) for the performance recorder (GitHub #91):
///   a count, the total and the last 100 durations, which Cra reads and resets for the visible
///   tab every few seconds. No attribution, no addresses; the observer only runs when a long
///   task happens, so it never polls or wakes a background tab.
enum PageScript {
    static let world = "cra"
    private static let channel = "c" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    /// The page's world in WebKit: the media session wrapper.
    static let mediaSessionWrapper = """
    (() => {
      const proto = window.MediaSession?.prototype, set = proto?.setActionHandler;
      if (!set) return;
      const handlers = {};
      Object.defineProperty(proto, 'setActionHandler', { configurable: true, writable: true,
        value: { setActionHandler(action, handler) {
          if (handler) handlers[action] = handler; else delete handlers[action];
          return set.call(this, action, handler);
        } }.setActionHandler });
      addEventListener('\(channel)', e => {
        if (e.detail === '?') return dispatchEvent(new CustomEvent('\(channel)r', { detail: Object.keys(handlers).join(',') }));
        try { handlers[e.detail]?.({ action: e.detail }); } catch {}
      });
    })();
    """

    /// Attaching a shadow root to an existing host does not mutate its document. Tell the
    /// isolated world to inspect the host; it reads only roots the page exposes as open.
    static let videoShadowRoots = """
    (() => {
      const proto = Element.prototype, descriptor = Object.getOwnPropertyDescriptor(proto, 'attachShadow');
      const original = descriptor?.value, signal = '\(channel)s';
      const NativeEvent = Event, dispatch = EventTarget.prototype.dispatchEvent, apply = Reflect.apply;
      // CDP can install this hook in a document that already has it.
      if (typeof original !== 'function' || !apply(dispatch, window, [new NativeEvent(signal, {cancelable: true})])) return;
      const replacement = { attachShadow(options) {
        const root = apply(original, this, arguments);
        if (root.mode === 'open') apply(dispatch, this, [new NativeEvent(signal, {bubbles: true, composed: true})]);
        return root;
      } }.attachShadow;
      if (Reflect.defineProperty(proto, 'attachShadow', {...descriptor, value: replacement}))
        addEventListener(signal, e => { if (e.target === window && e.cancelable) e.preventDefault(); });
    })();
    """

    /// Both engines notify the isolated world of open shadow roots, Widevine requests and
    /// Widevine failures. CRA_WIDEVINE_KEY_SYSTEMS=<prefix,prefix> watches more key systems
    /// (a scenario's Clear Key) and CRA_WIDEVINE_ANSWER_MS shortens the wait for a licence.
    static let mainWorld: String = {
        let env = ProcessInfo.processInfo.environment
        let extra = (env["CRA_WIDEVINE_KEY_SYSTEMS"] ?? "").split(separator: ",").map(String.init)
        let wait = env["CRA_WIDEVINE_ANSWER_MS"].flatMap(Int.init) ?? WidevineSignal.answerWithin
        return videoShadowRoots + "\n" + WidevineSignal.pageWorld(channel: channel, keySystems: WidevineSignal.failingKeySystems + extra, answerWithin: wait)
    }()

    /// Asked in Cra's isolated world of a mixed site's Chromium page, and left waiting: it answers
    /// with the page's address the next time the page asks for Widevine, in any frame.
    static let protectedVideoRequest = WidevineSignal.nextRequest

    /// Asked in Cra's isolated world of a Chromium page whose site may move, and left waiting: it
    /// answers with the page's address when Widevine fails there, in any frame.
    static let widevineFailure = WidevineSignal.nextFailure

    /// In each frame the video elements that actually started playing report to this page's top
    /// frame. The isolated world's per-launch channel carries only a boolean, including for muted video.
    static let videoPlayback = """
    (() => {
      if (window.__craVideo) return;
      const video = window.__craVideo = {};
      const channel = '\(channel)video', topFrame = window === top, players = new Set(), frames = new Set();
      let playing = false, notify;
      const changed = () => { if (notify) notify(); };
      // Top holds playing sources. Other documents track their own frame windows so removal can reach top.
      const pruneFrames = () => {
        const before = frames.size;
        for (const frame of frames) if (frame.closed) frames.delete(frame);
        return frames.size !== before;
      };
      const framesRemoved = () => {
        if (!pruneFrames()) return;
        if (!topFrame) top.postMessage({channel, prune: true}, '*');
        else if (!frames.size && !playing) changed();
      };
      const report = () => {
        const now = players.size > 0;
        if (now === playing) return;
        playing = now;
        if (topFrame) changed();
        else top.postMessage({channel, playing}, '*');
      };
      const roots = new WeakSet();
      const onPage = v => v.isConnected && v.ownerDocument === document;
      const read = v => {
        if (onPage(v) && v.videoWidth && !v.paused && !v.ended && v.readyState >= 2) players.add(v);
        else players.delete(v);
      };
      const update = e => {
        if (e.isTrusted && e.target instanceof HTMLVideoElement) { read(e.target); report(); }
      };
      const observe = root => {
        if (roots.has(root)) return;
        roots.add(root);
        for (const name of ['playing', 'pause', 'ended', 'emptied', 'resize']) root.addEventListener(name, update, true);
        mutations.observe(root, {childList: true, subtree: true});
      };
      const visit = element => {
        if (element instanceof HTMLVideoElement) read(element);
        if (!topFrame && (element instanceof HTMLIFrameElement || element instanceof HTMLFrameElement) && element.contentWindow)
          frames.add(element.contentWindow);
        const shadow = element.shadowRoot;
        if (shadow) { observe(shadow); scan(shadow); }
      };
      const scan = node => {
        if (node instanceof Element) visit(node);
        if (node.childElementCount) for (const element of node.querySelectorAll('*')) visit(element);
      };
      const mutations = new MutationObserver(records => {
        const added = new Set();
        let removed = false;
        for (const record of records) {
          if (record.removedNodes.length) removed = true;
          for (const node of record.addedNodes) if (node instanceof Element && node.isConnected) added.add(node);
        }
        // Each inserted branch only needs one walk, even when the page built it in place.
        for (const node of added) {
          let ancestor = node.parentNode;
          while (ancestor && !added.has(ancestor)) ancestor = ancestor.parentNode || ancestor.host;
          if (!ancestor) scan(node);
        }
        if (removed) for (const player of players) if (!onPage(player)) players.delete(player);
        report();
        if (removed) framesRemoved();
      });
      addEventListener('\(channel)s', e => {
        const shadow = e.composedPath()[0]?.shadowRoot;
        if (shadow && !roots.has(shadow)) { observe(shadow); scan(shadow); report(); }
      }, true);
      observe(document);
      scan(document);
      report();
      addEventListener('pagehide', () => { players.clear(); report(); });
      addEventListener('pageshow', e => { if (e.persisted) { scan(document); report(); } });
      if (!topFrame) return;
      addEventListener('message', e => {
        if (!e.isTrusted || !e.source || e.source === window || e.data?.channel !== channel) return;
        if (e.data.prune === true && e.source.top === window) {
          e.stopImmediatePropagation();
          framesRemoved();
          return;
        }
        if (typeof e.data.playing !== 'boolean') return;
        if (e.data.playing ? e.source.top !== window : !frames.has(e.source)) return;
        e.stopImmediatePropagation();
        if (e.data.playing) frames.add(e.source); else frames.delete(e.source);
        changed();
      }, true);
      video.after = previous => new Promise(resolve => {
        video.cancel?.();
        video.cancel = () => resolve('');
        notify = () => {
          pruneFrames();
          const state = playing || frames.size ? 'playing' : 'idle';
          if (state === previous) return;
          notify = video.cancel = undefined;
          resolve(state);
        };
        notify();
      });
    })();
    """

    /// Cra's isolated world.
    static let isolatedWorld = videoPlayback + "\n" + """
    (() => {
      if (window.__cra) return;
      const cra = window.__cra = { typed: new Map(), volume: 1, handlers: [] };
      addEventListener('play', e => { if (cra.volume < 1 && e.target instanceof HTMLMediaElement) e.target.volume = cra.volume; }, true);
      addEventListener('input', e => {
        const t = e.isTrusted && e.composedPath()[0];
        if (t instanceof Element) cra.typed.set(t, location.href);
      }, true);
      addEventListener('\(channel)r', e => { cra.handlers = String(e.detail || '').split(',').filter(Boolean); });
      \(WidevineSignal.isolatedWorld(channel: channel))
      cra.send = action => dispatchEvent(new CustomEvent('\(channel)', { detail: action }));
      cra.query = () => (cra.send('?'), cra.handlers);
      if (window.top === window) try {
        const lt = cra.lt = { n: 0, t: 0, d: [] };
        new PerformanceObserver(list => {
          for (const e of list.getEntries()) { lt.n++; lt.t += e.duration; if (lt.d.length < 100) lt.d.push(Math.round(e.duration)); }
        }).observe({ type: 'longtask' });
        const lf = cra.lf = { n: 0, max: 0 };
        new PerformanceObserver(list => {
          for (const e of list.getEntries()) { lf.n++; if (e.duration > lf.max) lf.max = Math.round(e.duration); }
        }).observe({ type: 'long-animation-frame' });
      } catch {}
    })();
    """
}
