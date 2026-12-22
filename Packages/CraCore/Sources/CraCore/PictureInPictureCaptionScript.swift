/// The page side of PictureInPictureCaptions. A file of its own, so a harness that compiles PageScript needs nothing else.
public enum PictureInPictureCaptionScript {
    /// Runs in every frame's isolated world. The frame whose video is in Picture in Picture reads its subtitles as they
    /// change and tells the top frame; `__craCaptions.next(last)` there answers once they differ from `last`, so
    /// nothing polls. `channel` is PageScript's per-launch name.
    public static func source(channel: String) -> String {
        """
        (() => {
          if (window.__craCaptions) return;
          const api = window.__craCaptions = {};
          const channel = '\(channel)captions', topWindow = top, isTop = window === topWindow;
          let current = '', waiting = [];
          const publish = text => {
            if (text === current) return;
            current = text;
            for (const answer of waiting.splice(0)) answer(JSON.stringify(current));
          };
          if (isTop) {
            addEventListener('message', e => { if (e.data?.channel === channel && typeof e.data.text === 'string') publish(e.data.text.slice(0, 1000)); });
            api.next = last => new Promise(answer => { if (current !== last) answer(JSON.stringify(current)); else waiting.push(answer); });
          }
          // Players that lay their own text over the video, one element per line or block, none inside another.
          const players = [
            '.ytp-caption-window-container .caption-visual-line', '.player-timedtext-text-container', '.atvwebplayersdk-captions-text',
            '.dss-subtitle-renderer-cue', '.jw-text-track-cue', '.vjs-text-track-cue', '.shaka-text-container', '.plyr__caption',
            '.bmpui-ui-subtitle-label', '.vp-captions', '[data-a-target="player-captions"]',
          ].join(',');
          let video, container, observer, sent = '';
          const send = text => {
            if (text === sent) return;
            sent = text;
            if (isTop) publish(text); else topWindow.postMessage({channel, text}, '*');
          };
          const fromTracks = () => [...video.textTracks]
            .filter(t => (t.kind === 'subtitles' || t.kind === 'captions') && t.mode === 'showing')
            .flatMap(t => [...(t.activeCues || [])])
            .map(c => c.getCueAsHTML ? c.getCueAsHTML().textContent : c.text || '').join('\\n');
          // The nearest ancestor of the video that holds a known player's text, looking out of shadow roots.
          const fromPage = () => {
            for (let node = video.parentNode, depth = 0; node && depth < 12; node = node.parentNode || node.host, depth++) {
              const found = node.querySelectorAll?.(players);
              if (!found?.length) continue;
              watch(node);
              return [...found].filter(e => e.getClientRects().length).map(e => e.innerText).join('\\n');
            }
            return '';
          };
          const read = () => { if (video) send((fromTracks() || fromPage()).slice(0, 1000)); };
          const watch = node => {
            if (node === container) return;
            observer?.disconnect();
            container = node;
            observer = new MutationObserver(read);
            observer.observe(node, {childList: true, subtree: true, characterData: true});
          };
          const listen = on => {
            const change = on ? 'addEventListener' : 'removeEventListener';
            for (const name of ['timeupdate', 'seeked']) video[change](name, read);
            for (const t of video.textTracks) t[change]('cuechange', read);
            video.textTracks[change]('change', read);
          };
          const stop = () => {
            if (!video) return;
            listen(false);
            observer?.disconnect();
            video = container = observer = undefined;
            send('');
          };
          const enter = e => {
            const target = e.composedPath()[0];
            if (!(target instanceof HTMLVideoElement)) return;
            stop();
            video = target;
            listen(true);
            read();
          };
          const leave = e => { if (e.composedPath()[0] === video) stop(); };
          const hear = root => {
            root.addEventListener('enterpictureinpicture', enter, true);
            root.addEventListener('leavepictureinpicture', leave, true);
          };
          // The window, not the document: a same-origin frame keeps its window from the blank page it started as.
          hear(window);
          // These events stay inside a shadow root; PageScript says when one has a video playing.
          addEventListener('\(channel)s', e => { const root = e.composedPath()[0]?.shadowRoot; if (root) hear(root); }, true);
        })();
        """
    }
}
