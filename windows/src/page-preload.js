'use strict';
// Runs in every web page before its own scripts (registered on the browsing sessions in main.js).
//
// Passkeys: sites ask for "conditional" passkeys as their sign-in page loads, which Chrome
// answers quietly in the username field's autofill list. Electron has no such list and opens
// Windows Security's "Choose a passkey" dialog straight away, on every visit. So Cra says
// conditional passkeys aren't available, and a conditional request waits until the page
// cancels it. Passkeys a person asks for (a "Sign in with a passkey" button) work as before.

const { contextBridge, ipcRenderer, webFrame } = require('electron');

function quietConditionalPasskeys() {
  try {
    const PKC = window.PublicKeyCredential;
    if (PKC && typeof PKC.isConditionalMediationAvailable === 'function') {
      Object.defineProperty(PKC, 'isConditionalMediationAvailable', { value: () => Promise.resolve(false), configurable: true, writable: true });
    }
    if (PKC && typeof PKC.getClientCapabilities === 'function') {
      const caps = PKC.getClientCapabilities.bind(PKC);
      Object.defineProperty(PKC, 'getClientCapabilities', {
        value: () => caps().catch(() => ({})).then((c) => ({ ...c, conditionalGet: false, conditionalCreate: false, passkeyPlatformAuthenticator: c.passkeyPlatformAuthenticator })),
        configurable: true, writable: true,
      });
    }
    const proto = window.CredentialsContainer && window.CredentialsContainer.prototype;
    if (!proto) return;
    const get = proto.get;
    const create = proto.create;
    const aborted = (signal) => (signal && signal.reason) || new DOMException('The operation was aborted.', 'AbortError');
    Object.defineProperty(proto, 'get', {
      value: function (options) {
        if (options && options.mediation === 'conditional' && options.publicKey) {
          // Pending, as when nobody picks a passkey from the autofill list, until the page aborts.
          return new Promise((_resolve, reject) => {
            const s = options.signal;
            if (!s) return;
            if (s.aborted) reject(aborted(s));
            else s.addEventListener('abort', () => reject(aborted(s)), { once: true });
          });
        }
        return get.call(this, options);
      },
      configurable: true, writable: true,
    });
    Object.defineProperty(proto, 'create', {
      value: function (options) {
        // A passkey made in the background after a password sign-in: refused, as when not allowed.
        if (options && options.mediation === 'conditional' && options.publicKey) {
          return Promise.reject(new DOMException('Conditional passkey creation is not available.', 'NotAllowedError'));
        }
        return create.call(this, options);
      },
      configurable: true, writable: true,
    });
  } catch { /* a page without WebAuthn: nothing to do */ }
}

// Google's sign-in pages get Firefox's user agent (google-signin.js); their scripts also see
// Firefox: no Chromium client hints, no window.chrome, Firefox's vendor and platform strings.
// Iframes inside other sites (Sign in with Google buttons) included.
function lookLikeFirefox(major) {
  try {
    const ua = `Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:${major}.0) Gecko/20100101 Firefox/${major}.0`;
    const nav = Navigator.prototype;
    const def = (name, value) => Object.defineProperty(nav, name, { get: () => value, configurable: true });
    def('userAgent', ua);
    def('appVersion', '5.0 (Windows)');
    def('platform', 'Win32');
    def('vendor', '');
    def('oscpu', 'Windows NT 10.0; Win64; x64');
    def('userAgentData', undefined);
    try { delete window.chrome; } catch { /* not configurable */ }
  } catch { /* leave the page as it is */ }
}

// Ad blocking (adblock.js): scriptlets and styles for this page, asked for in one go because they
// only work before the page's own scripts. YouTube's ads, for one, are in the page's first script.
function hideAds() {
  if (!/^https?:$/.test(location.protocol)) return;
  const rules = ipcRenderer.sendSync('cra:adblock', location.href);
  if (!rules) return;
  if (rules.script) webFrame.executeJavaScript(rules.script).catch(() => {});
  if (rules.styles) webFrame.insertCSS(rules.styles, { cssOrigin: 'user' });
  if (rules.watch) watchNames((classes, ids) => {
    ipcRenderer.invoke('cra:adblock-dom', location.href, classes, ids).then((css) => { if (css) webFrame.insertCSS(css, { cssOrigin: 'user' }); }).catch(() => {});
  });
}

// Tells `found` each class and id the page has, once, as they turn up.
function watchNames(found) {
  const seen = new Set();
  let classes = []; let ids = []; let timer = null;
  const add = (name, list, mark) => { if (name && !seen.has(mark + name)) { seen.add(mark + name); list.push(name); } };
  const look = (el) => { if (typeof el.id === 'string') add(el.id, ids, '#'); for (const c of el.classList || []) add(c, classes, '.'); };
  const walk = (el) => { if (el.nodeType !== 1) return; look(el); el.querySelectorAll('[id],[class]').forEach(look); };
  const tell = () => { timer = null; if (!classes.length && !ids.length) return; const c = classes; const i = ids; classes = []; ids = []; found(c, i); };
  const later = () => { if (!timer) timer = setTimeout(tell, 100); };
  const start = () => {
    walk(document.documentElement); tell();
    new MutationObserver((changes) => {
      for (const m of changes) if (m.type === 'attributes') look(m.target); else m.addedNodes.forEach(walk);
      later();
    }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'id'] });
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start, { once: true }); else start();
}

try { hideAds(); } catch { /* not a page that takes preloads */ }

try {
  if ('executeInMainWorld' in contextBridge) {
    contextBridge.executeInMainWorld({ func: quietConditionalPasskeys });
    if (/^accounts\.(google|youtube)\.com$/.test(location.hostname)) {
      contextBridge.executeInMainWorld({ func: lookLikeFirefox, args: [String(process.versions.chrome || '140').split('.')[0]] });
    }
  }
} catch { /* not a page that takes preloads */ }

if (typeof module !== 'undefined') module.exports = { quietConditionalPasskeys, lookLikeFirefox };
