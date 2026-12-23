import Foundation

/// Scripts that run in every page before its own (CraEngineRuntime.setDocumentStartScript), so Cra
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
/// - `outside()` / `seekOutside(i, by, to)`: in a WebKit page, the clocks of the media the page played from
///   elements it never added to the document (Spotify's track), from the same wrapper, so the sidebar player
///   reads and moves the track, not the muted clip Spotify loops in the page. Empty in Chromium.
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
    ///
    /// It also keeps the last media elements the page told to play, weakly: Spotify plays its track from an element
    /// it never adds to the page, beside a muted clip that loops in it, so the player could only read the clip. Asked
    /// `media?`, it answers the clocks of those that are outside the document, newest first (`NowPlayingMedia`), and
    /// `seek:<index>:<by>:<to>` moves one of them, as the player's bar and skips move an element in the page.
    static let mediaSessionWrapper = """
    (() => {
      const proto = window.MediaSession?.prototype, set = proto?.setActionHandler;
      const handlers = {};
      if (set) Object.defineProperty(proto, 'setActionHandler', { configurable: true, writable: true,
        value: { setActionHandler(action, handler) {
          if (handler) handlers[action] = handler; else delete handlers[action];
          return set.call(this, action, handler);
        } }.setActionHandler });
      const media = window.HTMLMediaElement?.prototype, play = media?.play, played = [];
      if (play && window.WeakRef) Object.defineProperty(media, 'play', { configurable: true, writable: true,
        value: { play() {
          const kept = played.filter(r => { const m = r.deref(); return m && m !== this; });
          kept.push(new WeakRef(this));
          played.splice(0, played.length, ...kept.slice(-16));
          return play.apply(this, arguments);
        } }.play });
      const outside = () => played.map(r => r.deref()).filter(m => m && !m.isConnected).reverse();
      const clock = m => ({ paused: m.paused, ended: m.ended, muted: m.muted, volume: m.volume, currentTime: m.currentTime,
        duration: isFinite(m.duration) ? m.duration : m.duration === Infinity ? -1 : null, playbackRate: m.playbackRate });
      addEventListener('\(channel)', e => {
        const d = e.detail;
        if (d === '?') return dispatchEvent(new CustomEvent('\(channel)r', { detail: Object.keys(handlers).join(',') }));
        if (d === 'media?') return dispatchEvent(new CustomEvent('\(channel)m', { detail: JSON.stringify(outside().map(clock)) }));
        if (typeof d === 'string' && d.startsWith('seek:')) {
          const [, i, by, to] = d.split(':'), m = outside()[Number(i)];
          if (m) m.currentTime = Math.max(0, Math.min(isFinite(m.duration) ? m.duration : Infinity, to === 'null' ? m.currentTime + Number(by) : Number(to)));
          return;
        }
        try { handlers[d]?.({ action: d }); } catch {}
      });
    })();
    """

    /// Attaching a shadow root to an existing host does not mutate its document. Watch open
    /// shadow roots with lightweight 'playing' and 'timeupdate' capture listeners and notify the
    /// isolated world only when a video actually plays inside one, on the page: 'timeupdate' sees
    /// one that started playing while its host was off the page.
    static let videoShadowRoots = """
    (() => {
      const proto = Element.prototype, descriptor = Object.getOwnPropertyDescriptor(proto, 'attachShadow');
      const original = descriptor?.value, signal = '\(channel)s';
      const NativeEvent = Event, dispatch = EventTarget.prototype.dispatchEvent, apply = Reflect.apply;
      const addListener = EventTarget.prototype.addEventListener, removeListener = EventTarget.prototype.removeEventListener;
      const HTMLVideo = window.HTMLVideoElement;
      // CDP can install this hook in a document that already has it.
      if (typeof original !== 'function' || !apply(dispatch, window, [new NativeEvent(signal, {cancelable: true})])) return;
      const onPlay = e => {
        const root = e.currentTarget, host = root?.host;
        if (!e.isTrusted || !(e.target instanceof HTMLVideo)) return;
        if (host?.isConnected) {
          apply(removeListener, root, ['playing', onPlay, true]);
          apply(removeListener, root, ['timeupdate', onPlay, true]);
          apply(dispatch, host, [new NativeEvent(signal, {bubbles: true, composed: true})]);
        }
      };
      const replacement = { attachShadow(options) {
        const root = apply(original, this, arguments);
        if (root?.mode === 'open') {
          apply(addListener, root, ['playing', onPlay, true]);
          apply(addListener, root, ['timeupdate', onPlay, true]);
        }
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
      const channel = '\(channel)video', topWindow = top, topFrame = window === topWindow, players = new Set(), frames = new Set();
      let playing = false, below = false, notify, removalObserver;
      const changed = () => { if (notify) notify(); };
      // Top holds playing sources. A document between top and a playing frame holds its child frame on that way, so
      // the frame's removal, which top can't see, reaches top.
      const pruneFrames = () => {
        const before = frames.size;
        for (const frame of frames) if (frame.closed) frames.delete(frame);
        return frames.size !== before;
      };
      // Capture survives a stop; only roots with playing video need an insertion watch.
      const captured = new WeakSet();
      let roots = new WeakSet();
      // Open shadow roots holding a frame, or a shadow host on the way down to one, looked for as the frames change:
      // a frame or host removed from one changes only it. Don't hold detached roots alive until the next frame plays.
      let framed = [];
      const framedRoots = (root, out) => {
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
        for (let element = walker.nextNode(); element; element = walker.nextNode()) {
          const shadow = element.shadowRoot;
          if (!shadow) continue;
          const before = out.length;
          framedRoots(shadow, out);
          if (out.length > before || shadow.querySelector('iframe, frame')) out.push(new WeakRef(shadow));
        }
        return out;
      };
      const findFramed = () => { framed = frames.size ? framedRoots(document, []) : []; };
      const syncRemovalObserver = () => {
        if (document.hidden) {
          if (removalObserver) { removalObserver.disconnect(); removalObserver = undefined; }
          return;
        }
        const targets = [];
        if (players.size > 0 || frames.size > 0) {
          if (!roots.has(document)) targets.push(document);
          for (const ref of framed) {
            const root = ref.deref();
            if (root?.isConnected && !roots.has(root)) targets.push(root);
          }
          for (const p of players) {
            for (let node = p.getRootNode(); node instanceof ShadowRoot; ) {
              const parent = node.host?.getRootNode();
              if (parent instanceof ShadowRoot && !roots.has(parent)) targets.push(parent);
              node = parent;
            }
          }
        }
        if (!targets.length) {
          if (removalObserver) { removalObserver.disconnect(); removalObserver = undefined; }
          return;
        }
        if (!removalObserver) {
          removalObserver = new MutationObserver(records => {
            for (const r of records) {
              if (!r.removedNodes.length) continue;
              for (const p of players) if (!onPage(p)) players.delete(p);
              report();
              framesRemoved();
              break;
            }
          });
        }
        for (const t of targets) removalObserver.observe(t, {childList: true, subtree: true});
      };
      // The parent learns of a player at or below this document unless it is top, which sees its own children go.
      const tellParent = () => {
        const now = players.size > 0 || frames.size > 0;
        if (topFrame || parent === topWindow || now === below) return;
        below = now;
        parent.postMessage({channel, below}, '*');
      };
      const framesRemoved = () => {
        if (!pruneFrames()) return;
        findFramed();
        syncRemovalObserver();
        if (!topFrame) { topWindow.postMessage({channel, prune: true}, '*'); tellParent(); }
        else if (!frames.size && !playing) changed();
      };
      const report = () => {
        const now = players.size > 0;
        if (!now && playing) {
          mutations.disconnect();
          roots = new WeakSet();
        }
        syncRemovalObserver();
        if (now === playing) return;
        playing = now;
        if (topFrame) changed();
        else { topWindow.postMessage({channel, playing}, '*'); tellParent(); }
      };
      const onPage = v => v.isConnected && v.ownerDocument === document;
      const observeRoot = root => {
        if (removalObserver) { removalObserver.disconnect(); removalObserver = undefined; }
        mutations.observe(root, {childList: true, subtree: true});
      };
      const read = v => {
        if (onPage(v) && v.videoWidth && !v.paused && !v.ended && v.readyState >= 2) {
          players.add(v);
          const root = v.getRootNode();
          if (document.hidden || roots.has(root)) return;
          roots.add(root);
          observeRoot(root);
        } else players.delete(v);
      };
      const update = e => {
        const v = e.target;
        if (!e.isTrusted || !(v instanceof HTMLVideoElement)) return;
        // 'timeupdate' catches a video started off the page, not one we already track.
        if (e.type === 'timeupdate' && (!v.videoWidth || (players.has(v) && roots.has(e.currentTarget)))) return;
        read(v);
        report();
      };
      const capture = root => {
        if (captured.has(root)) return;
        captured.add(root);
        for (const name of ['playing', 'timeupdate', 'pause', 'ended', 'emptied', 'resize']) root.addEventListener(name, update, true);
      };
      const visit = element => {
        if (element instanceof HTMLVideoElement) read(element);
        const shadow = element.shadowRoot;
        if (shadow && !roots.has(shadow)) inspectRoot(shadow);
      };
      const scan = node => {
        if (node instanceof Element) visit(node);
        if (!node.childElementCount) return;
        const walker = document.createTreeWalker(node, NodeFilter.SHOW_ELEMENT);
        for (let element = walker.nextNode(); element; element = walker.nextNode()) visit(element);
      };
      const inspectRoot = root => {
        capture(root);
        scan(root);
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
        if (shadow && !roots.has(shadow)) { inspectRoot(shadow); report(); }
      }, true);
      if (document.readyState !== 'loading' || document.documentElement?.childElementCount) {
        inspectRoot(document);
        report();
      } else {
        capture(document);
      }
      // Declarative shadow roots (<template shadowrootmode>) the parser has yet to reach never pass through attachShadow.
      if (document.readyState === 'loading') addEventListener('DOMContentLoaded', () => { inspectRoot(document); report(); }, {once: true});
      let watched = false;
      document.addEventListener('visibilitychange', () => {
        if (document.hidden) {
          watched = playing;
          roots = new WeakSet();
          mutations.disconnect();
          if (removalObserver) { removalObserver.disconnect(); removalObserver = undefined; }
          return;
        }
        for (const p of players) if (!onPage(p)) players.delete(p);
        // What was added while hidden went unseen. A page where no video played isn't worth the walk.
        if (watched || playing) inspectRoot(document);
        report();
      });
      addEventListener('pagehide', () => { players.clear(); report(); });
      addEventListener('pageshow', e => { if (e.persisted) { inspectRoot(document); report(); } });
      if (!topFrame) {
        addEventListener('message', e => {
          if (!e.isTrusted || !e.source || e.data?.channel !== channel || typeof e.data.below !== 'boolean') return;
          if (e.source.parent !== window) return;
          e.stopImmediatePropagation();
          if (e.data.below) frames.add(e.source); else frames.delete(e.source);
          findFramed();
          syncRemovalObserver();
          tellParent();
        }, true);
        return;
      }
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
        findFramed();
        syncRemovalObserver();
        changed();
      }, true);
      // cra://debug?isolatedJS=__craVideo.debug(): whether the document's changes are watched, and what top reports.
      video.debug = () => (roots.has(document) ? 'watching ' : 'waiting ') + (playing || frames.size ? 'playing' : 'idle');
      video.after = previous => new Promise(resolve => {
        video.cancel?.();
        video.cancel = () => resolve('');
        notify = () => {
          pruneFrames();
          syncRemovalObserver();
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
      const typedByEl = new WeakMap();
      const cra = window.__cra = { typed: new Set(), volume: 1, handlers: [] };
      addEventListener('play', e => { if (cra.volume < 1 && e.target instanceof HTMLMediaElement) e.target.volume = cra.volume; }, true);
      const onInput = e => {
        const t = e.isTrusted && e.composedPath()[0];
        if (!(t instanceof Element)) return;
        const existing = typedByEl.get(t);
        if (existing) {
          existing.href = location.href;
          cra.typed.add(existing);
          return;
        }
        const entry = { ref: new WeakRef(t), href: location.href };
        typedByEl.set(t, entry);
        cra.typed.add(entry);
        if (cra.typed.size > 16) {
          for (const item of cra.typed) if (!item.ref.deref()) cra.typed.delete(item);
        }
      };
      // Arm 'input' only after real user input so synthetic checkbox clicks don't cross into the isolated world.
      let inputArmed = false;
      const armEvents = ['keydown', 'pointerdown', 'beforeinput'];
      const armInput = e => {
        if (inputArmed || !e.isTrusted) return;
        inputArmed = true;
        for (const name of armEvents) removeEventListener(name, armInput, true);
        addEventListener('input', onInput, true);
      };
      for (const name of armEvents) addEventListener(name, armInput, true);
      addEventListener('\(channel)r', e => { cra.handlers = String(e.detail || '').split(',').filter(Boolean); });
      \(WidevineSignal.isolatedWorld(channel: channel))
      cra.send = action => dispatchEvent(new CustomEvent('\(channel)', { detail: action }));
      cra.query = () => (cra.send('?'), cra.handlers);
      // What plays outside the document, from the page world's wrapper (Safari's engine only; none in Chromium):
      // clocks, -1 a live length and null an unknown one, as NowPlayingMedia reads an element.
      addEventListener('\(channel)m', e => {
        try { cra.outsideMedia = JSON.parse(e.detail).map(c => ({ ...c, duration: c.duration === -1 ? Infinity : c.duration ?? NaN })); }
        catch { cra.outsideMedia = []; }
      });
      cra.outside = () => (cra.outsideMedia = [], cra.send('media?'), cra.outsideMedia);
      cra.seekOutside = (i, by, to) => cra.send('seek:' + i + ':' + by + ':' + to);
      if (window.top === window) try {
        const lt = cra.lt = { n: 0, t: 0, d: [] };
        const ltObs = new PerformanceObserver(list => {
          for (const e of list.getEntries()) { lt.n++; lt.t += e.duration; if (lt.d.length < 100) lt.d.push(Math.round(e.duration)); }
        });
        const lf = cra.lf = { n: 0, max: 0 };
        const lfObs = new PerformanceObserver(list => {
          for (const e of list.getEntries()) { lf.n++; if (e.duration > lf.max) lf.max = Math.round(e.duration); }
        });
        const syncPerf = () => {
          if (document.hidden) { ltObs.disconnect(); lfObs.disconnect(); return; }
          try { ltObs.observe({ type: 'longtask' }); } catch {}
          try { lfObs.observe({ type: 'long-animation-frame' }); } catch {}
        };
        syncPerf();
        document.addEventListener('visibilitychange', syncPerf);
      } catch {}
    })();
    """ + "\n" + PictureInPictureCaptionScript.source(channel: channel)
}
