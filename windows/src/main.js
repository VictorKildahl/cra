'use strict';
// Cra for Windows: the window, its tabs (one WebContentsView each), the command bar overlay,
// Little Windows and private windows. Decisions about the sidebar live in store.js.

const { app, BrowserWindow, WebContentsView, Menu, ipcMain, session, shell, dialog, clipboard, protocol, net } = require('electron');
const { pathToFileURL } = require('url');
const fs = require('fs');
const path = require('path');
const S = require('./store');
const { arcSidebarCandidates, planFromSidebar, mergePlan } = require('./arc-import');
const { chordOf, SHORTCUTS } = require('./shortcuts');
const google = require('./google-signin');
const B = require('./boosts');
const X = require('./extensions');
const updater = require('./updater');
const P = require('./permissions');
const datafile = require('./datafile');
const adblock = require('./adblock');
const { togglePause, isPaused, hostOf: siteOf } = require('./filter-lists');
const { isInternal, destination, staysInTab, addressIn } = require('./links');

const UI = (f) => path.join(__dirname, '..', 'ui', f);
const PRELOAD = path.join(__dirname, 'preload.js');
const ICON = path.join(__dirname, '..', 'assets', 'icon.png');
const TOP = 40; // the strip above the page: window buttons, the page's address, the find bar
const GAP = 8;

app.setName('Cra');
if (process.platform === 'win32') app.setAppUserModelId('app.crabrowser.cra.windows');
// Sites see Chrome, not Electron: Google sign-in and others refuse "embedded" browsers.
app.userAgentFallback = app.userAgentFallback.replace(/ Electron\/\S+/, '').replace(/ (Cra|cra-windows)\/\S+/i, '');

if (!app.requestSingleInstanceLock()) { app.quit(); process.exit(0); }

// cra:// serves Cra's own pages that live in tabs (Easels) and the pictures pinned on them.
protocol.registerSchemesAsPrivileged([{ scheme: 'cra', privileges: { standard: true, secure: true, supportFetchAPI: true } }]);
const easelDir = () => path.join(app.getPath('userData'), 'easels');
function handleCraScheme(ses) {
  ses.protocol.handle('cra', (req) => {
    const u = new URL(req.url);
    const name = decodeURIComponent(path.basename(u.pathname));
    let file = null;
    if (u.host === 'easel') file = UI('easel.html');
    else if (u.host === 'ui' && /^[\w.-]+\.(js|css|png)$/.test(name)) file = name === 'icon.png' ? ICON : UI(name);
    else if (u.host === 'easel-image' && /^[\w-]+\.png$/.test(name)) file = path.join(easelDir(), name);
    if (!file || !fs.existsSync(file)) return new Response('Not found', { status: 404 });
    return net.fetch(pathToFileURL(file).toString());
  });
}
const boostKeys = new Map(); // webContents id -> inserted CSS keys
// Closes a view's page, unless it closed itself: the view then has none.
function closePage(v) {
  const wc = v.webContents;
  if (!wc || wc.isDestroyed()) return;
  owners.delete(wc.id); boostKeys.delete(wc.id);
  wc.close();
}

// ---------- data folder ----------
let dataFile;
let state;
let saveTimer = null;
let dataProblem = null; // what happened to a sidebar.json that couldn't be read, told once the window is up
function load() {
  dataFile = path.join(app.getPath('userData'), 'sidebar.json');
  const { raw, problem } = datafile.read(dataFile);
  dataProblem = problem;
  state = S.normalize(raw);
}
function tellDataProblem(win) {
  if (!dataProblem) return;
  const { restored, kept } = dataProblem;
  dataProblem = null;
  dialog.showMessageBox(win, {
    type: 'warning', message: restored ? 'Cra brought back your last good sidebar' : "Cra couldn't read your sidebar",
    detail: `${restored ? 'sidebar.json was damaged, so Cra opened the copy from the last launch.' : 'sidebar.json was damaged and there was no earlier copy, so Cra starts empty.'}${kept ? `\n\nThe damaged file is kept at ${kept}` : ''}`,
  });
}
function save() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(saveNow, 400);
}
function saveNow() {
  clearTimeout(saveTimer);
  try {
    fs.mkdirSync(path.dirname(dataFile), { recursive: true });
    datafile.write(dataFile, state);
  } catch (e) { console.error('save failed', e); }
}

// ---------- windows ----------
const windows = new Set();
const owners = new Map(); // webContents id -> { w, tabId }
let mainWindow = null;
let privateCount = 0;

function hostOf(u) { try { return new URL(u).host; } catch { return u; } }
// Written into Chromium's own (blank) error page, which keeps the address: loading a page of ours
// instead put its data: URL in the sidebar, and the tab's address was lost for good.
function showLoadError(wc, code, desc, url) {
  const html = `<body style="font:15px system-ui;background:#f6f6f7;color:#333;display:grid;place-items:center;height:100vh;margin:0">
    <div style="max-width:460px"><h2 style="margin:0 0 8px">Can't open this page</h2><p>${escapeHtml(hostOf(url))}: ${escapeHtml(desc)} (${code})</p><p>Ctrl+R tries again.</p></div></body>`;
  wc.executeJavaScript(`document.documentElement.innerHTML = ${JSON.stringify(html)}; document.title = ${JSON.stringify(hostOf(url))};`).catch(() => {});
}
const onLoadError = (wc) => wc.on('did-fail-load', (_e, code, desc, url, isMainFrame) => { if (isMainFrame && code !== -3) showLoadError(wc, code, desc, url); });
const escapeHtml = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

class CraWindow {
  constructor({ isPrivate = false } = {}) {
    this.isPrivate = isPrivate;
    if (isPrivate) {
      privateCount++;
      this.state = S.emptyState();
      const sp = this.state.spaces[0];
      sp.title = 'Private'; sp.theme = { name: 'Private', colors: ['#141318', '#2B2638'], appearance: 'dark' };
      this.state.settings = state.settings; // same search engine and look
      this.session = session.fromPartition('cra-private-' + privateCount);
    } else {
      this.state = state;
      this.session = session.fromPartition('persist:cra');
    }
    setupSession(this.session, this);
    this.views = new Map();
    this.live = new Map(); // tabId -> { loading, audible, muted }
    this.split = null; // { a, b }
    this.fullscreenTab = null;
    this.commandBarOpen = false;
    this.findOpen = false;
    this.lastTabId = null;
    this.peek = null; // { view, chrome }
    this.boostEditor = null;
    this.boostTarget = null;

    const b = (!isPrivate && state.settings.bounds) || { width: 1400, height: 900 };
    const theme = this.space().theme;
    this.win = new BrowserWindow({
      ...b, minWidth: 640, minHeight: 420, show: false, title: isPrivate ? 'Cra (Private)' : 'Cra',
      icon: ICON, backgroundColor: theme.colors[0], autoHideMenuBar: true,
      titleBarStyle: 'hidden',
      titleBarOverlay: { color: '#00000000', symbolColor: theme.appearance === 'light' ? '#222' : '#eee', height: TOP },
      // Not sandboxed: the sidebar's preload loads the extension buttons (<browser-action-list>).
      // It only ever shows Cra's own files.
      webPreferences: { preload: PRELOAD, contextIsolation: true, sandbox: false },
    });
    if (!isPrivate && state.settings.maximized) this.win.maximize();
    owners.set(this.win.webContents.id, { w: this });
    this.win.loadFile(UI('index.html'));
    this.win.once('ready-to-show', () => this.win.show());
    this.win.webContents.on('before-input-event', (e, input) => this.onKey(e, input, null));
    this.win.webContents.on('will-navigate', (e) => e.preventDefault());
    this.win.on('resize', () => this.layout());
    this.win.on('maximize', () => this.layout());
    this.win.on('unmaximize', () => this.layout());
    this.win.on('enter-full-screen', () => this.layout());
    this.win.on('leave-full-screen', () => { if (this.fullscreenTab) this.exitHtmlFullscreen(); this.layout(); });
    this.win.on('close', () => {
      if (!isPrivate) { state.settings.maximized = this.win.isMaximized(); if (!this.win.isMaximized() && !this.win.isFullScreen()) state.settings.bounds = this.win.getBounds(); saveNow(); }
    });
    this.win.on('closed', () => {
      for (const v of this.views.values()) closePage(v);
      if (this.overlay) owners.delete(this.overlay.webContents.id);
      this.closePeek();
      if (this.boostEditor && !this.boostEditor.isDestroyed()) this.boostEditor.close();
      windows.delete(this);
      if (mainWindow === this) mainWindow = null;
      if (isPrivate) this.session.clearStorageData().catch(() => {});
    });

    // The command bar: a see-through view over everything, added only while it is open.
    this.overlay = new WebContentsView({ webPreferences: { preload: PRELOAD, contextIsolation: true, sandbox: true } });
    this.overlay.setBackgroundColor('#00000000');
    this.overlay.webContents.loadFile(UI('commandbar.html'));
    this.overlay.webContents.on('before-input-event', (e, input) => this.onKey(e, input, 'overlay'));
    owners.set(this.overlay.webContents.id, { w: this, overlay: true });

    windows.add(this);
    this.win.webContents.once('did-finish-load', () => {
      const sp = this.space();
      if (sp.activeTabId && S.locate(this.state, sp.activeTabId)) this.showTab(sp.activeTabId, { focus: true });
      else this.sendState();
    });
  }

  space() { return S.activeSpace(this.state); }
  activeTabId() { return this.space().activeTabId; }
  save() { if (!this.isPrivate) save(); }

  // ----- layout -----
  pageRect() {
    const [w, h] = this.win.getContentSize();
    if (this.fullscreenTab) return { x: 0, y: 0, width: w, height: h };
    const sw = this.state.settings.sidebarHidden ? 0 : this.state.settings.sidebarWidth;
    const x = sw ? sw : GAP;
    return { x, y: TOP, width: Math.max(100, w - x - GAP), height: Math.max(100, h - TOP - GAP) };
  }

  layout() {
    if (this.win.isDestroyed()) return;
    const r = this.pageRect();
    const shown = this.visibleTabIds();
    const radius = this.fullscreenTab ? 0 : 10;
    if (shown.length === 2) {
      const half = Math.floor((r.width - GAP) / 2);
      this.boundsFor(shown[0], { x: r.x, y: r.y, width: half, height: r.height }, radius);
      this.boundsFor(shown[1], { x: r.x + half + GAP, y: r.y, width: r.width - half - GAP, height: r.height }, radius);
    } else if (shown.length === 1) this.boundsFor(shown[0], r, radius);
    if (this.peek) {
      // Same box as ui/peek.html draws: 7% in from each side, 44px down for its bar, 16px up.
      const mx = Math.round(r.width * 0.07);
      this.peek.chrome.setBounds(r);
      this.peek.view.setBounds({ x: r.x + mx, y: r.y + 44, width: r.width - 2 * mx, height: r.height - 60 });
      if (this.peek.view.setBorderRadius) this.peek.view.setBorderRadius(10);
    }
    if (this.commandBarOpen) { const [w, h] = this.win.getContentSize(); this.overlay.setBounds({ x: 0, y: 0, width: w, height: h }); }
  }

  boundsFor(id, rect, radius) {
    const v = this.views.get(id);
    if (!v) return;
    v.setBounds(rect);
    if (typeof v.setBorderRadius === 'function') v.setBorderRadius(radius);
  }

  visibleTabIds() {
    if (this.fullscreenTab) return [this.fullscreenTab];
    const a = this.activeTabId();
    if (!a) return [];
    if (this.split && (this.split.a === a || this.split.b === a) && S.locate(this.state, this.split.a) && S.locate(this.state, this.split.b)) return [this.split.a, this.split.b];
    return [a];
  }

  // Puts exactly the shown tabs (and the command bar, when open) in the window.
  attach() {
    const want = new Set(this.visibleTabIds());
    const cv = this.win.contentView;
    for (const [id, v] of this.views) if (!want.has(id)) { try { cv.removeChildView(v); } catch { /* not attached */ } }
    for (const id of want) { const v = this.ensureView(id); if (v) cv.addChildView(v); }
    if (this.peek) { cv.addChildView(this.peek.chrome); cv.addChildView(this.peek.view); }
    if (this.commandBarOpen) cv.addChildView(this.overlay);
    // With no page shown, the sidebar takes the keys, or Ctrl+T and the rest would go nowhere.
    if (!want.size && !this.commandBarOpen) this.win.webContents.focus();
    this.layout();
  }

  // ----- tabs -----
  ensureView(id) {
    if (this.views.has(id)) return this.views.get(id);
    const at = S.locate(this.state, id);
    if (!at || at.item.type !== 'tab') return null;
    const tab = at.item;
    const internal = isInternal(tab.url);
    // Cra's own pages (Easels) get the bridge; web pages never do.
    const v = new WebContentsView({ webPreferences: { session: this.session, sandbox: true, contextIsolation: true, spellcheck: true, ...(internal ? { preload: PRELOAD } : {}) } });
    v.setBackgroundColor(internal ? '#F4F2EE' : '#FFFFFF');
    this.views.set(id, v);
    this.live.set(id, { loading: true, audible: false, muted: false });
    owners.set(v.webContents.id, { w: this, tabId: id });
    this.wire(v.webContents, id);
    if (!this.isPrivate && !internal) X.addTab(v.webContents, this.win);
    v.webContents.loadURL(tab.url).catch(() => {});
    return v;
  }

  wire(wc, id) {
    const tab = () => { const at = S.locate(this.state, id); return at && at.item; };
    const live = () => this.live.get(id) || {};
    wc.on('before-input-event', (e, input) => this.onKey(e, input, id));
    wc.on('page-title-updated', (_e, title) => {
      const t = tab(); if (!t) return;
      t.title = title;
      if (!this.isPrivate && this.state.history[0] && this.state.history[0].url === wc.getURL()) this.state.history[0].title = title;
      this.changed();
    });
    wc.on('page-favicon-updated', (_e, favicons) => { const t = tab(); if (t && favicons && favicons[0]) { t.favicon = favicons[0]; this.changed(); } });
    const navigated = (url) => {
      const t = tab(); if (!t) return;
      t.url = url;
      if (!this.isPrivate) S.recordVisit(this.state, url, wc.getTitle());
      this.changed();
    };
    wc.on('did-navigate', (_e, url) => navigated(url));
    wc.on('did-navigate-in-page', (_e, url, isMainFrame) => { if (isMainFrame) navigated(url); });
    wc.on('did-start-loading', () => { live().loading = true; this.sendState(); });
    wc.on('did-stop-loading', () => { live().loading = false; this.sendState(); });
    wc.on('media-started-playing', () => { live().audible = true; this.sendState(); });
    wc.on('media-paused', () => { live().audible = false; this.sendState(); });
    wc.on('did-fail-load', (_e, code, desc, url, isMainFrame) => {
      if (!isMainFrame || code === -3) return; // -3: aborted, as when a download starts
      const t = tab();
      if (t) { t.url = url; this.changed(); }
      showLoadError(wc, code, desc, url);
    });
    wc.setWindowOpenHandler(({ url, disposition, features }) => {
      if (!this.mayOpen(wc, url)) return { action: 'deny' };
      // Popups a page sizes (sign-in windows) open as real windows.
      if (disposition === 'new-window' && features) return { action: 'allow', overrideBrowserWindowOptions: { autoHideMenuBar: true, icon: ICON, webPreferences: { session: this.session } } };
      // Shift-click, and links from a pinned tab or a favorite to another site, open in Peek.
      const at = S.locate(this.state, id);
      const fromPinned = at && at.section !== 'today' && disposition === 'foreground-tab' && B.hostOf(url) !== B.hostOf(wc.getURL());
      if (disposition === 'new-window' || fromPinned) { this.openPeek(url); return { action: 'deny' }; }
      this.openUrl(url, { background: disposition === 'background-tab' });
      return { action: 'deny' };
    });
    wc.on('dom-ready', () => { this.applyBoosts(wc); runBoostScripts(wc); });
    wc.on('will-navigate', (e, url) => {
      // An Easel never turns into a web page: links on it open as tabs. A web page never opens Cra's own.
      if (isInternal(wc.getURL()) === isInternal(url)) return;
      e.preventDefault();
      if (isInternal(wc.getURL())) this.openUrl(url);
    });
    wc.on('enter-html-full-screen', () => { this.fullscreenTab = id; this.win.setFullScreen(true); this.attach(); this.sendState(); });
    wc.on('leave-html-full-screen', () => this.exitHtmlFullscreen());
    wc.on('found-in-page', (_e, r) => { if (id === this.activeTabId()) this.send('find', { open: true, matches: r.matches, active: r.activeMatchOrdinal }); });
    wc.on('context-menu', (_e, p) => this.pageMenu(wc, p));
    wc.on('focus', () => { if (this.split && (this.split.a === id || this.split.b === id) && this.activeTabId() !== id) { this.space().activeTabId = id; this.sendState(); } });
    // A page that closes itself takes its tab along. One that Cra closes has no owner by then.
    const wcId = wc.id;
    wc.on('destroyed', () => { boostKeys.delete(wcId); if (owners.delete(wcId) && !this.win.isDestroyed()) this.closeTab(id); });
    wc.on('render-process-gone', () => { live().crashed = true; this.sendState(); });
  }

  // Whether a page's new window may become a tab. Another program's link (mailto:) asks first.
  mayOpen(wc, url) {
    const to = destination(wc.getURL(), url);
    if (to === 'app') askToOpenApp(this, wc.getURL(), url);
    return to === 'tab' && !adblock.blocksPopup(wc.getURL(), url);
  }

  exitHtmlFullscreen() {
    if (!this.fullscreenTab) return;
    this.fullscreenTab = null;
    if (this.win.isFullScreen()) this.win.setFullScreen(false);
    this.attach(); this.sendState();
  }

  showTab(id, { focus = true } = {}) {
    const at = S.locate(this.state, id);
    if (!at || at.item.type !== 'tab') return;
    const sp = at.space || this.space();
    if (sp.id !== this.state.activeSpaceId) this.state.activeSpaceId = sp.id;
    const prev = sp.activeTabId;
    if (prev && prev !== id) this.lastTabId = prev;
    sp.activeTabId = id;
    at.item.lastActive = Date.now();
    if (this.split && this.split.a !== id && this.split.b !== id) this.split = null;
    if (this.peek) this.closePeek({ refocus: false });
    this.attach();
    if (this.findOpen) this.closeFind();
    if (!this.isPrivate && this.views.get(id)) X.selectTab(this.views.get(id).webContents);
    if (focus) { const v = this.views.get(id); if (v) v.webContents.focus(); }
    this.applyTheme();
    this.changed();
  }

  openUrl(url, { background = false, spaceId = null, split = false } = {}) {
    const sp = (spaceId && this.state.spaces.find((x) => x.id === spaceId)) || this.space();
    const t = S.newTab(url, hostOf(url));
    sp.today.unshift(t);
    if (split && this.activeTabId()) { this.split = { a: this.activeTabId(), b: t.id }; }
    if (background) { this.ensureView(t.id); this.changed(); return t; }
    this.showTab(t.id);
    return t;
  }

  // Closing a Today tab archives it; closing a pinned tab or a favorite unloads it and takes it
  // back to the address it was pinned at, as in Arc.
  closeTab(id) {
    const at = S.locate(this.state, id);
    if (!at || at.item.type !== 'tab') return;
    const sp = at.space || this.space();
    const wasActive = sp.activeTabId === id || this.activeTabId() === id;
    const order = sp.today.map((t) => t.id);
    this.dropView(id);
    if (at.section === 'today') {
      if (!this.isPrivate) S.archiveTab(this.state, at.item, sp.title);
      S.detach(this.state, id);
    } else if (at.item.pinnedUrl) { at.item.url = at.item.pinnedUrl; if (at.item.pinnedTitle) at.item.title = at.item.pinnedTitle; }
    if (this.split && (this.split.a === id || this.split.b === id)) {
      const other = this.split.a === id ? this.split.b : this.split.a;
      this.split = null;
      if (wasActive) { this.showTab(other); return; }
    }
    if (wasActive) {
      sp.activeTabId = null;
      const i = order.indexOf(id);
      const next = at.section === 'today' ? (sp.today[i] || sp.today[i - 1]) : null;
      const back = this.lastTabId && S.locate(this.state, this.lastTabId) && this.lastTabId !== id ? this.lastTabId : null;
      const pick = (next && next.id) || back || (sp.today[0] && sp.today[0].id);
      if (pick) { this.showTab(pick); return; }
      this.attach();
    }
    this.changed();
  }

  dropView(id) {
    const v = this.views.get(id);
    if (!v) return;
    try { this.win.contentView.removeChildView(v); } catch { /* not attached */ }
    this.views.delete(id); this.live.delete(id);
    closePage(v);
  }

  activeWc() { const v = this.views.get(this.activeTabId()); return v && v.webContents; }

  // ----- spaces & look -----
  selectSpace(id) {
    if (!this.state.spaces.some((s) => s.id === id)) return;
    this.state.activeSpaceId = id;
    this.split = null;
    const sp = this.space();
    if (sp.activeTabId && S.locate(this.state, sp.activeTabId)) this.showTab(sp.activeTabId);
    else { this.attach(); this.applyTheme(); this.changed(); }
  }

  applyTheme() {
    const t = this.space().theme;
    this.win.setBackgroundColor(t.colors[0]);
    try { this.win.setTitleBarOverlay({ color: '#00000000', symbolColor: t.appearance === 'light' ? '#222222' : '#EEEEEE', height: TOP }); } catch { /* not supported */ }
  }

  // ----- state to the sidebar -----
  changed() { this.save(); this.sendState(); for (const w of windows) if (w !== this && !w.isPrivate && !this.isPrivate) w.sendState(); }
  sendState() {
    if (this.stateTimer) return;
    this.stateTimer = setTimeout(() => {
      this.stateTimer = null;
      if (this.win.isDestroyed()) return;
      const wc = this.activeWc();
      const nav = wc ? (wc.navigationHistory || wc) : null;
      const live = {};
      for (const [id, l] of this.live) live[id] = { ...l, open: true };
      this.send('state', {
        spaces: this.state.spaces, favorites: this.isPrivate ? [] : this.state.favorites, activeSpaceId: this.state.activeSpaceId,
        settings: this.state.settings, live, split: this.split, isPrivate: this.isPrivate, fullscreen: !!this.fullscreenTab,
        archive: this.isPrivate ? [] : this.state.archive.slice(0, 300),
        canGoBack: !!(nav && nav.canGoBack()), canGoForward: !!(nav && nav.canGoForward()),
        version: app.getVersion(),
        boosts: state.boosts.map((b) => ({ id: b.id, host: b.host, name: b.name, enabled: b.enabled })),
        activeBoost: wc ? (state.boosts.find((b) => B.matches(b, wc.getURL())) || {}).id || null : null,
        easels: this.isPrivate ? [] : state.easels.map((e) => ({ id: e.id, title: e.title, count: e.items.length, createdAt: e.createdAt })),
        extensions: this.isPrivate ? [] : safeList(this.session),
        update: updater.status(),
        adblock: { ...adblock.status(), paused: !!wc && isPaused(state.settings.adBlockPaused, wc.getURL()) },
      });
    }, 16);
  }
  send(channel, payload) { if (!this.win.isDestroyed()) this.win.webContents.send('cra:' + channel, payload); }

  // ----- command bar -----
  openCommandBar(mode = 'new') {
    const wc = this.activeWc();
    const at = this.activeTabId() && S.locate(this.state, this.activeTabId());
    const text = mode === 'edit' && wc ? wc.getURL() : '';
    this.commandBarOpen = true;
    this.attach();
    this.overlay.webContents.focus();
    this.overlay.webContents.send('cra:commandbar', { mode, text, title: at ? at.item.title : '', theme: this.space().theme, isPrivate: this.isPrivate });
  }
  closeCommandBar() {
    if (!this.commandBarOpen) return;
    this.commandBarOpen = false;
    try { this.win.contentView.removeChildView(this.overlay); } catch { /* gone */ }
    const wc = this.activeWc(); if (wc) wc.focus(); else this.win.webContents.focus();
  }

  // ----- find -----
  openFind() { if (!this.activeWc()) return; this.findOpen = true; this.send('find', { open: true, focus: true }); this.win.webContents.focus(); }
  closeFind() { this.findOpen = false; const wc = this.activeWc(); if (wc) wc.stopFindInPage('clearSelection'); this.send('find', { open: false }); }

  // ----- menus -----
  pageMenu(wc, p) {
    const t = [];
    if (p.misspelledWord) {
      for (const s of p.dictionarySuggestions.slice(0, 5)) t.push({ label: s, click: () => wc.replaceMisspelling(s) });
      t.push({ label: 'Add to dictionary', click: () => wc.session.addWordToSpellCheckerDictionary(p.misspelledWord) }, { type: 'separator' });
    }
    if (p.linkURL) {
      t.push({ label: 'Open Link in New Tab', click: () => this.openUrl(p.linkURL, { background: true }) },
        { label: 'Open Link in Peek', click: () => this.openPeek(p.linkURL) },
        { label: 'Open Link in Split View', click: () => this.openUrl(p.linkURL, { split: true }) },
        { label: 'Open Link in Little Window', click: () => openLittle(p.linkURL) },
        { label: 'Copy Link', click: () => clipboard.writeText(p.linkURL) }, { type: 'separator' });
    }
    if (p.mediaType === 'image' && p.srcURL) {
      t.push({ label: 'Open Image in New Tab', click: () => this.openUrl(p.srcURL) },
        { label: 'Save Image As…', click: () => wc.downloadURL(p.srcURL) },
        { label: 'Copy Image', click: () => wc.copyImageAt(p.x, p.y) },
        { label: 'Copy Image Address', click: () => clipboard.writeText(p.srcURL) }, { type: 'separator' });
    }
    if (p.isEditable) t.push({ role: 'undo' }, { role: 'redo' }, { type: 'separator' }, { role: 'cut' }, { role: 'copy' }, { role: 'paste' }, { role: 'selectAll' }, { type: 'separator' });
    else if (p.selectionText) {
      const q = p.selectionText.trim().slice(0, 80);
      t.push({ role: 'copy' }, { label: `Search for “${q.length > 30 ? q.slice(0, 30) + '…' : q}”`, click: () => this.openUrl(S.resolveInput(q, this.state.settings.searchEngine)) }, { type: 'separator' });
    }
    const extItems = this.isPrivate ? [] : X.menuItems(wc, p);
    if (extItems.length) t.push(...extItems, { type: 'separator' });
    const nav = wc.navigationHistory || wc;
    t.push({ label: 'Back', enabled: nav.canGoBack(), click: () => nav.goBack() },
      { label: 'Forward', enabled: nav.canGoForward(), click: () => nav.goForward() },
      { label: 'Reload', click: () => wc.reload() }, { type: 'separator' },
      { label: 'Copy Page Address', click: () => clipboard.writeText(wc.getURL()) },
      { label: 'Print…', click: () => wc.print() },
      ...(this.isPrivate || isInternal(wc.getURL()) ? [] : [{ label: 'Capture to Easel', accelerator: 'Ctrl+Shift+2', click: () => this.captureToEasel(null, wc) },
        { label: 'Boost This Site…', click: () => this.openBoostEditor(wc) }]),
      ...(adblock.status().level !== 'off' && /^https?:/.test(wc.getURL()) ? [{ label: `Block Ads on ${siteOf(wc.getURL())}`, type: 'checkbox', checked: !isPaused(state.settings.adBlockPaused, wc.getURL()), click: () => this.toggleAdPause(wc) }] : []),
      { label: 'Inspect', click: () => { wc.inspectElement(p.x, p.y); if (!wc.isDevToolsOpened()) wc.openDevTools({ mode: 'detach' }); } });
    Menu.buildFromTemplate(t).popup({ window: this.win });
  }

  itemMenu(id) {
    const at = S.locate(this.state, id);
    if (!at) return;
    const it = at.item;
    const t = [];
    if (it.type === 'tab') {
      const open = this.views.has(id);
      if (at.section === 'today') t.push({ label: 'Pin Tab', accelerator: 'Ctrl+D', click: () => this.cmd('togglePin', id) });
      if (at.section === 'pinned') t.push({ label: 'Unpin Tab', accelerator: 'Ctrl+D', click: () => this.cmd('togglePin', id) });
      if (at.section !== 'favorites') t.push({ label: 'Add to Favorites', click: () => this.cmd('move', id, { section: 'favorites' }) });
      else t.push({ label: 'Remove from Favorites', click: () => this.cmd('move', id, { section: 'pinned', spaceId: this.state.activeSpaceId }) });
      if (it.pinnedUrl && it.url !== it.pinnedUrl) t.push({ label: 'Go Back to Pinned Address', click: () => this.cmd('goHome', id) });
      t.push({ type: 'separator' },
        { label: 'Open in Split View', enabled: this.activeTabId() !== id && !!this.activeTabId(), click: () => this.cmd('splitWith', id) },
        { label: 'Open in Little Window', click: () => openLittle(it.url) },
        { label: 'Copy Address', click: () => clipboard.writeText(it.url) },
        { label: 'Rename…', click: () => this.send('rename', { id }) });
      if (!this.isPrivate && this.state.spaces.length > 1) {
        t.push({ label: 'Move to Space', submenu: this.state.spaces.filter((s) => s.id !== (at.space && at.space.id)).map((s) => ({
          label: (s.emoji ? s.emoji + '  ' : '') + s.title, click: () => this.cmd('move', id, { spaceId: s.id, section: at.section === 'pinned' ? 'pinned' : 'today' }) })) });
      }
      const l = this.live.get(id);
      if (l && l.audible) t.push({ label: l.muted ? 'Unmute Tab' : 'Mute Tab', click: () => this.cmd('toggleMute', id) });
      t.push({ type: 'separator' });
      if (open && at.section !== 'today') t.push({ label: 'Unload Tab', click: () => this.cmd('closeTab', id) });
      if (at.section === 'today') t.push({ label: 'Close Tab', accelerator: 'Ctrl+W', click: () => this.cmd('closeTab', id) });
      else t.push({ label: at.section === 'favorites' ? 'Delete Favorite' : 'Delete Pinned Tab', click: () => this.cmd('deleteItem', id) });
    } else {
      t.push({ label: 'Rename…', click: () => this.send('rename', { id }) },
        { label: 'New Folder Inside', click: () => this.cmd('newFolder', { folderId: id }) },
        { type: 'separator' },
        { label: 'Delete Folder and Its Tabs', click: () => this.cmd('deleteItem', id) },
        { label: 'Ungroup Folder', click: () => this.cmd('ungroup', id) });
    }
    Menu.buildFromTemplate(t).popup({ window: this.win });
  }

  spaceMenu(id) {
    const sp = this.state.spaces.find((s) => s.id === id);
    if (!sp) return;
    const t = [
      { label: 'Rename Space…', click: () => this.send('rename', { spaceId: id }) },
      { label: 'Theme', submenu: S.THEMES.map((th, i) => ({ label: th.name, type: 'radio', checked: sp.theme.name === th.name, click: () => this.cmd('setTheme', id, i) })) },
      { label: 'New Folder', click: () => this.cmd('newFolder', { spaceId: id }) },
      { label: 'Clear Today Tabs', click: () => this.cmd('clearToday', id) },
      { type: 'separator' },
      { label: 'New Space', click: () => this.cmd('newSpace') },
      { label: 'Delete Space', enabled: this.state.spaces.length > 1, click: () => this.cmd('deleteSpace', id) },
    ];
    Menu.buildFromTemplate(t).popup({ window: this.win });
  }

  // ----- keyboard -----
  onKey(e, input, tabId) {
    if (input.type !== 'keyDown') return;
    const chord = chordOf(input);
    if (!chord) return;
    if (this.peek && (chord === 'Escape' || chord === 'Ctrl+W')) { e.preventDefault(); this.closePeek(); return; }
    if (this.peek && chord === 'Ctrl+O') { e.preventDefault(); this.expandPeek(); return; }
    if (chord === 'Escape') {
      if (tabId === 'overlay') return; // the command bar closes itself
      if (this.fullscreenTab) return;
      if (this.findOpen) { e.preventDefault(); this.closeFind(); return; }
      return;
    }
    const action = SHORTCUTS[chord];
    if (!action) return;
    if (tabId === 'overlay' && !['newTab', 'commandBar', 'editUrl'].includes(action)) return;
    e.preventDefault();
    if (action.startsWith('space:')) return this.cmd('spaceByIndex', Number(action.slice(6)));
    if (action.startsWith('fav:')) return this.cmd('favoriteByIndex', Number(action.slice(4)));
    this.cmd(action);
  }

  // ----- every command, from keys, menus, the sidebar and the command bar -----
  cmd(name, ...a) {
    const wc = this.activeWc();
    const nav = wc && (wc.navigationHistory || wc);
    const sp = this.space();
    const flat = () => { const out = []; const w = (l) => l.forEach((i) => (i.type === 'folder' ? (i.open ? w(i.children) : null) : out.push(i.id))); w(this.isPrivate ? [] : this.state.favorites); w(sp.pinned); w(sp.today); return out; };
    switch (name) {
      case 'newTab': case 'commandBar': return this.commandBarOpen ? this.closeCommandBar() : this.openCommandBar('new');
      case 'editUrl': return this.openCommandBar(wc ? 'edit' : 'new');
      case 'closeCommandBar': return this.closeCommandBar();
      case 'selectTab': return this.showTab(a[0]);
      case 'closeTab': return this.closeTab(a[0] || this.activeTabId());
      case 'closeActive': return this.activeTabId() && this.closeTab(this.activeTabId());
      case 'reopenClosed': {
        const last = this.state.archive.shift();
        if (last) this.openUrl(last.url);
        return;
      }
      case 'back': return nav && nav.canGoBack() && nav.goBack();
      case 'forward': return nav && nav.canGoForward() && nav.goForward();
      case 'reload': return wc && wc.reload();
      case 'hardReload': return wc && wc.reloadIgnoringCache();
      case 'stop': return wc && wc.stop();
      case 'goHome': { const at = S.locate(this.state, a[0]); if (at && at.item.pinnedUrl) { const v = this.ensureView(a[0]); v.webContents.loadURL(at.item.pinnedUrl); this.showTab(a[0]); } return; }
      case 'togglePin': { const id = a[0] || this.activeTabId(); if (id && S.togglePin(this.state, id)) this.changed(); return; }
      case 'move': { if (S.move(this.state, a[0], a[1] || {})) this.changed(); return; }
      case 'rename': {
        const [id, title] = a;
        const at = S.locate(this.state, id);
        if (at && typeof title === 'string') { if (at.item.type === 'folder') at.item.title = title.trim() || 'Folder'; else at.item.customTitle = title.trim() || undefined; this.changed(); }
        return;
      }
      case 'renameSpace': { const s = this.state.spaces.find((x) => x.id === a[0]); if (s) { s.title = (a[1] || '').trim() || s.title; if (typeof a[2] === 'string') s.emoji = a[2]; this.changed(); } return; }
      case 'newFolder': {
        const o = a[0] || {};
        const f = S.newFolder();
        if (o.folderId) { const at = S.locate(this.state, o.folderId); if (at) at.item.children.push(f); } else (this.state.spaces.find((s) => s.id === o.spaceId) || sp).pinned.push(f);
        this.changed(); this.send('rename', { id: f.id });
        return;
      }
      case 'toggleFolder': { const at = S.locate(this.state, a[0]); if (at && at.item.type === 'folder') { at.item.open = !at.item.open; this.changed(); } return; }
      case 'ungroup': {
        const at = S.locate(this.state, a[0]);
        if (at && at.item.type === 'folder') { at.list.splice(at.index, 1, ...at.item.children); this.changed(); }
        return;
      }
      case 'deleteItem': {
        const at = S.locate(this.state, a[0]);
        if (!at) return;
        const ids = []; const w = (i) => (i.type === 'folder' ? i.children.forEach(w) : ids.push(i.id)); w(at.item);
        ids.forEach((id) => { if (this.activeTabId() === id) sp.activeTabId = null; this.dropView(id); });
        S.detach(this.state, a[0]);
        this.attach(); this.changed();
        return;
      }
      case 'toggleMute': { const v = this.views.get(a[0] || this.activeTabId()); if (v) { const m = !v.webContents.isAudioMuted(); v.webContents.setAudioMuted(m); this.live.get(a[0] || this.activeTabId()).muted = m; this.sendState(); } return; }
      case 'selectSpace': return this.selectSpace(a[0]);
      case 'spaceByIndex': { const s = this.state.spaces[a[0]]; if (s) this.selectSpace(s.id); return; }
      case 'nextSpace': case 'prevSpace': {
        const i = this.state.spaces.findIndex((s) => s.id === sp.id);
        const n = this.state.spaces.length;
        return this.selectSpace(this.state.spaces[(i + (name === 'nextSpace' ? 1 : n - 1)) % n].id);
      }
      case 'nextTab': case 'prevTab': {
        const ids = flat(); if (!ids.length) return;
        const i = ids.indexOf(this.activeTabId());
        return this.showTab(ids[(i + (name === 'nextTab' ? 1 : ids.length - 1) + (i < 0 ? 1 : 0)) % ids.length]);
      }
      case 'favoriteByIndex': { const f = this.state.favorites[a[0]]; if (f && !this.isPrivate) this.showTab(f.id); return; }
      case 'newSpace': {
        if (this.isPrivate) return;
        const s = S.newSpace('Space ' + (this.state.spaces.length + 1), '', this.state.spaces.length);
        this.state.spaces.push(s);
        this.selectSpace(s.id);
        this.send('rename', { spaceId: s.id });
        return;
      }
      case 'deleteSpace': {
        if (this.state.spaces.length < 2) return;
        const s = this.state.spaces.find((x) => x.id === a[0]);
        if (!s) return;
        const r = dialog.showMessageBoxSync(this.win, { type: 'warning', buttons: ['Delete', 'Cancel'], defaultId: 1, cancelId: 1, message: `Delete the space “${s.title}”?`, detail: 'Its pinned tabs are deleted and its Today tabs go to the archive.' });
        if (r !== 0) return;
        const ids = []; const w = (i) => (i.type === 'folder' ? i.children.forEach(w) : ids.push(i.id)); s.pinned.forEach(w); s.today.forEach(w);
        ids.forEach((id) => this.dropView(id));
        s.today.forEach((t) => S.archiveTab(this.state, t, s.title));
        this.state.spaces = this.state.spaces.filter((x) => x !== s);
        this.selectSpace(this.state.spaces[0].id);
        return;
      }
      case 'setTheme': { const s = this.state.spaces.find((x) => x.id === a[0]); if (s) { s.theme = { ...S.THEMES[a[1]] }; this.applyTheme(); this.changed(); } return; }
      case 'clearToday': {
        const s = this.state.spaces.find((x) => x.id === (a[0] || sp.id)) || sp;
        s.today.forEach((t) => { this.dropView(t.id); if (!this.isPrivate) S.archiveTab(this.state, t, s.title); });
        if (s.today.some((t) => t.id === s.activeTabId)) s.activeTabId = null;
        s.today = [];
        this.attach(); this.changed();
        return;
      }
      case 'toggleSidebar': this.state.settings.sidebarHidden = !this.state.settings.sidebarHidden; this.layout(); this.changed(); return;
      case 'setSidebarWidth': this.state.settings.sidebarWidth = Math.max(180, Math.min(440, Math.round(a[0]))); this.layout(); this.changed(); return;
      case 'splitView': {
        if (this.split) { this.split = null; this.attach(); this.sendState(); return; }
        const cur = this.activeTabId();
        if (cur && this.lastTabId && this.lastTabId !== cur && S.locate(this.state, this.lastTabId)) { this.split = { a: this.lastTabId, b: cur }; this.attach(); this.sendState(); return; }
        return this.openCommandBar('split');
      }
      case 'splitWith': { const cur = this.activeTabId(); if (cur && a[0] && a[0] !== cur) { this.split = { a: cur, b: a[0] }; this.showTab(a[0]); } return; }
      case 'closeSplit': this.split = null; this.attach(); this.sendState(); return;
      case 'copyUrl': if (wc) { clipboard.writeText(wc.getURL()); this.send('toast', { text: 'Copied the address' }); } return;
      case 'find': return this.openFind();
      case 'findText': { if (wc && a[0]) wc.findInPage(a[0], { forward: a[1] !== false, findNext: !!a[2] }); else if (wc) wc.stopFindInPage('clearSelection'); return; }
      case 'closeFind': return this.closeFind();
      case 'zoomIn': if (wc) wc.setZoomLevel(Math.min(5, wc.getZoomLevel() + 0.5)); return;
      case 'zoomOut': if (wc) wc.setZoomLevel(Math.max(-5, wc.getZoomLevel() - 0.5)); return;
      case 'zoomReset': if (wc) wc.setZoomLevel(0); return;
      case 'print': return wc && wc.print();
      case 'devtools': return wc && (wc.isDevToolsOpened() ? wc.closeDevTools() : wc.openDevTools({ mode: 'right' }));
      case 'fullscreen': return this.win.setFullScreen(!this.win.isFullScreen());
      case 'littleWindow': return openLittle(a[0] || null);
      case 'privateWindow': return new CraWindow({ isPrivate: true });
      case 'library': return this.send('panel', 'library');
      case 'settings': return this.send('panel', 'settings');
      case 'importArc': return this.importArc(a[0]);
      case 'loadExtension': return this.loadExtension();
      // Windows 11 opens on Cra itself, which the installer registered (installer/installer.nsh).
      case 'defaultBrowser': {
        const forMe = process.execPath.toLowerCase().startsWith(String(process.env.LOCALAPPDATA).toLowerCase());
        return shell.openExternal(`ms-settings:defaultapps?${forMe ? 'registeredAppUser' : 'registeredAppMachine'}=Cra`);
      }
      case 'setSetting': this.state.settings[a[0]] = a[1]; this.changed(); if (a[0] === 'adBlock') adblock.update(); return;
      case 'toggleAdPause': return this.toggleAdPause(wc);
      case 'updateBlockLists': return adblock.update(true);
      case 'openArchived': { const e = this.state.archive.splice(a[0], 1)[0]; if (e) this.openUrl(e.url); return; }
      case 'clearArchive': this.state.archive = []; this.changed(); return;
      case 'itemMenu': return this.itemMenu(a[0]);
      case 'spaceMenu': return this.spaceMenu(a[0]);
      case 'quit': return app.quit();
      // Peek
      case 'closePeek': return this.closePeek();
      case 'expandPeek': return this.expandPeek();
      // Boosts
      case 'editBoost': return this.openBoostEditor(wc, a[0]);
      case 'toggleBoost': {
        const b = a[0] ? state.boosts.find((x) => x.id === a[0]) : wc && state.boosts.find((x) => B.matches(x, wc.getURL()));
        if (!b) return this.openBoostEditor(wc);
        b.enabled = !b.enabled; save(); reapplyBoosts(); this.send('toast', { text: `Boost ${b.enabled ? 'on' : 'off'} for ${b.host}` });
        return;
      }
      case 'deleteBoost': {
        state.boosts = state.boosts.filter((x) => x.id !== a[0]); save(); reapplyBoosts();
        if (this.boostEditor && !this.boostEditor.isDestroyed() && this.boostTarget === a[0]) this.boostEditor.close();
        return;
      }
      // Easels
      case 'newEasel': return this.newEasel(true);
      case 'captureToEasel': return this.captureToEasel(a[0] || null);
      case 'openEasel': return this.openEasel(a[0]);
      case 'deleteEasel': {
        const e = state.easels.find((x) => x.id === a[0]);
        if (!e) return;
        const r = dialog.showMessageBoxSync(this.win, { type: 'warning', buttons: ['Delete', 'Cancel'], defaultId: 1, cancelId: 1, message: `Delete the easel “${e.title}”?` });
        if (r !== 0) return;
        for (const it of e.items) if (it.src) fs.rm(path.join(easelDir(), it.src), () => {});
        state.easels = state.easels.filter((x) => x !== e);
        for (const { tab } of S.allTabs(this.state)) if (tab.url === `cra://easel/${e.id}`) this.cmd('deleteItem', tab.id);
        this.changed();
        return;
      }
      // Extensions and updates
      case 'webStore': return this.openUrl('https://chromewebstore.google.com/');
      case 'uninstallExtension': return X.uninstall(this.session, a[0]).then(() => this.sendState());
      case 'checkUpdates': updater.check(); return;
      case 'installUpdate': return updater.installNow();
      default: return undefined;
    }
  }

  // ----- Peek: a page over the page, closed with Esc, kept with Ctrl+O -----
  openPeek(url) {
    if (this.peek) this.closePeek({ refocus: false });
    const view = new WebContentsView({ webPreferences: { session: this.session, sandbox: true, contextIsolation: true, spellcheck: true } });
    view.setBackgroundColor('#FFFFFF');
    const chrome = new WebContentsView({ webPreferences: { preload: PRELOAD, contextIsolation: true, sandbox: true } });
    chrome.setBackgroundColor('#00000000');
    chrome.webContents.loadFile(UI('peek.html'));
    const wc = view.webContents;
    this.peek = { view, chrome };
    owners.set(chrome.webContents.id, { w: this, peek: true });
    owners.set(wc.id, { w: this, peekPage: true });
    const tell = () => { if (!chrome.webContents.isDestroyed() && this.peek && this.peek.view === view) chrome.webContents.send('cra:peek', { url: wc.getURL(), title: wc.getTitle(), theme: this.space().theme }); };
    wc.on('did-navigate', tell); wc.on('did-navigate-in-page', tell); wc.on('page-title-updated', tell);
    chrome.webContents.on('did-finish-load', tell);
    wc.on('before-input-event', (e, input) => this.onKey(e, input, 'peek'));
    chrome.webContents.on('before-input-event', (e, input) => this.onKey(e, input, 'peek'));
    wc.setWindowOpenHandler(({ url: u }) => { if (this.mayOpen(wc, u)) this.openUrl(u); return { action: 'deny' }; });
    wc.on('will-navigate', (e, u) => { if (isInternal(u)) e.preventDefault(); });
    onLoadError(wc);
    wc.on('context-menu', (_e, p) => this.pageMenu(wc, p));
    wc.on('dom-ready', () => { this.applyBoosts(wc); runBoostScripts(wc); });
    wc.on('destroyed', () => { if (this.peek && this.peek.view === view && !this.win.isDestroyed()) this.closePeek(); });
    wc.loadURL(url).catch(() => {});
    this.attach();
    wc.focus();
  }

  closePeek({ refocus = true } = {}) {
    if (!this.peek) return;
    const { view, chrome } = this.peek;
    this.peek = null;
    for (const v of [chrome, view]) {
      try { this.win.contentView.removeChildView(v); } catch { /* not attached */ }
      closePage(v);
    }
    if (refocus) { const a = this.activeWc(); if (a) a.focus(); else this.win.webContents.focus(); }
  }

  // The peeked page becomes a Today tab, as it is (same page, same scroll, same sign-in).
  expandPeek() {
    if (!this.peek) return;
    const { view, chrome } = this.peek;
    this.peek = null;
    try { this.win.contentView.removeChildView(chrome); } catch { /* gone */ }
    owners.delete(chrome.webContents.id);
    try { chrome.webContents.close(); } catch { /* gone */ }
    const wc = view.webContents;
    const t = S.newTab(wc.getURL(), wc.getTitle() || hostOf(wc.getURL()));
    this.space().today.unshift(t);
    this.views.set(t.id, view);
    this.live.set(t.id, { loading: wc.isLoading(), audible: false, muted: false });
    owners.set(wc.id, { w: this, tabId: t.id });
    this.wire(wc, t.id);
    if (!this.isPrivate) X.addTab(wc, this.win);
    this.showTab(t.id);
  }

  // A page that breaks without its ads: off on this site until turned on again, then a fresh load.
  toggleAdPause(wc) {
    const url = wc && wc.getURL();
    if (!/^https?:/.test(url || '')) { this.send('toast', { text: 'Open a site to pause ad blocking on it' }); return; }
    state.settings.adBlockPaused = togglePause(state.settings.adBlockPaused, url);
    save(); this.sendState(); wc.reload();
    this.send('toast', { text: `Ad blocking ${isPaused(state.settings.adBlockPaused, url) ? 'paused' : 'on'} for ${siteOf(url)}` });
  }

  // ----- Boosts -----
  applyBoosts(wc) { applyBoostCss(wc); }

  openBoostEditor(wc, boostId) {
    let b = boostId && state.boosts.find((x) => x.id === boostId);
    if (!b) {
      wc = wc || this.activeWc();
      const url = wc && wc.getURL();
      if (!url || !/^https?:/.test(url)) { this.send('toast', { text: 'Open a site to boost it' }); return; }
      b = state.boosts.find((x) => B.matches(x, url));
      if (!b) { b = B.newBoost(url); state.boosts.push(b); save(); this.sendState(); }
    }
    this.boostTarget = b.id;
    if (this.boostEditor && !this.boostEditor.isDestroyed()) {
      this.boostEditor.webContents.send('cra:boost', { boost: b });
      this.boostEditor.focus();
      return;
    }
    const wb = this.win.getBounds();
    const ed = new BrowserWindow({
      parent: this.win, width: 340, height: 660, x: wb.x + wb.width - 360, y: wb.y + 56, minWidth: 300, minHeight: 420,
      title: 'Boost', icon: ICON, backgroundColor: '#1E1F24', show: false, minimizable: false, maximizable: false, fullscreenable: false,
      titleBarStyle: 'hidden', titleBarOverlay: { color: '#00000000', symbolColor: '#EEEEEE', height: 36 }, autoHideMenuBar: true,
      webPreferences: { preload: PRELOAD, contextIsolation: true, sandbox: true },
    });
    ed.loadFile(UI('boost.html'));
    const edId = ed.webContents.id;
    owners.set(edId, { w: this, boostEditor: true });
    ed.once('ready-to-show', () => ed.show());
    ed.on('closed', () => { owners.delete(edId); if (this.boostEditor === ed) this.boostEditor = null; });
    this.boostEditor = ed;
  }

  async boostCmd(name, args) {
    const b = state.boosts.find((x) => x.id === this.boostTarget);
    if (name === 'boostGet') return b ? { boost: b, fonts: ['As Is', 'Serif', 'Sans', 'Mono', 'Comic'] } : null;
    if (!b) return null;
    if (name === 'boostUpdate') {
      const patch = args[0] || {};
      for (const k of ['name', 'host', 'css', 'js', 'textCase']) if (typeof patch[k] === 'string') b[k] = patch[k];
      for (const k of ['hue', 'contrast', 'brightness', 'saturation', 'textScale', 'font']) if (Number.isFinite(patch[k])) b[k] = patch[k];
      for (const k of ['invert', 'enabled']) if (typeof patch[k] === 'boolean') b[k] = patch[k];
      if (Array.isArray(patch.zapped)) b.zapped = patch.zapped.filter((x) => typeof x === 'string');
      save(); reapplyBoosts(); this.sendState();
      return b;
    }
    if (name === 'boostZap') {
      const wc = this.activeWc();
      if (!wc) return b;
      this.win.focus(); wc.focus();
      const sel = await wc.executeJavaScript(B.ZAP_SCRIPT, true).catch(() => null);
      if (sel && !b.zapped.includes(sel)) { b.zapped.push(sel); save(); reapplyBoosts(); }
      if (this.boostEditor && !this.boostEditor.isDestroyed()) this.boostEditor.focus();
      return b;
    }
    if (name === 'boostReload') { const wc = this.activeWc(); if (wc) wc.reload(); return b; }
    if (name === 'boostDelete') { this.cmd('deleteBoost', b.id); return null; }
    return null;
  }

  // ----- Easels -----
  newEasel(open) {
    const e = S.newEasel(`Easel ${state.easels.length + 1}`);
    state.easels.unshift(e);
    state.lastEaselId = e.id;
    save();
    if (open) this.openEasel(e.id); else this.sendState();
    return e;
  }

  openEasel(id) {
    const url = `cra://easel/${id}`;
    const found = S.allTabs(this.state).find(({ tab }) => tab.url === url);
    if (found) return this.showTab(found.tab.id);
    const e = state.easels.find((x) => x.id === id);
    const t = this.openUrl(url);
    if (t && e) { t.title = e.title; this.changed(); }
    return t;
  }

  // The visible part of a page, pinned to the last easel used (or a new one).
  async captureToEasel(easelId, fromWc) {
    if (this.isPrivate) return null;
    const wc = fromWc || this.webWc();
    if (!wc) { this.send('toast', { text: 'Open a page to capture it' }); return null; }
    const img = await wc.capturePage();
    if (img.isEmpty()) return null;
    fs.mkdirSync(easelDir(), { recursive: true });
    const file = S.uid() + '.png';
    fs.writeFileSync(path.join(easelDir(), file), img.toPNG());
    let e = state.easels.find((x) => x.id === (easelId || state.lastEaselId)) || state.easels[0];
    if (!e) e = this.newEasel(false);
    state.lastEaselId = e.id;
    const size = img.getSize();
    const w = Math.min(560, size.width);
    const item = { id: S.uid(), type: 'image', src: file, url: wc.getURL(), title: wc.getTitle(), ...S.nextEaselSpot(e, w, Math.round(w * size.height / size.width)) };
    e.items.push(item);
    save(); this.sendState(); tellEasel(e.id);
    if (!easelId) this.send('toast', { text: `Captured to ${e.title}` });
    return item;
  }

  // The page shown that is a web page (not an Easel), else the last one looked at.
  webWc() {
    const a = this.activeWc();
    if (a && !isInternal(a.getURL())) return a;
    for (const id of [this.lastTabId, ...this.views.keys()]) {
      const v = id && this.views.get(id);
      if (v && !isInternal(v.webContents.getURL())) return v.webContents;
    }
    return null;
  }

  easelCmd(name, args, senderUrl) {
    const id = (senderUrl.match(/^cra:\/\/easel\/([\w-]+)/i) || [])[1];
    const e = state.easels.find((x) => x.id === id);
    if (!e) return null;
    if (name === 'easelGet') return e;
    if (name === 'easelSave') {
      const d = args[0] || {};
      if (typeof d.title === 'string') {
        e.title = d.title.slice(0, 120) || 'Easel';
        for (const { tab } of S.allTabs(this.state)) if (tab.url === `cra://easel/${e.id}`) tab.title = e.title;
      }
      if (Array.isArray(d.items)) {
        const kept = new Set(d.items.map((i) => i.src).filter(Boolean));
        for (const it of e.items) if (it.src && !kept.has(it.src)) fs.rm(path.join(easelDir(), it.src), () => {});
        e.items = d.items.filter((i) => i && ['text', 'image', 'link'].includes(i.type)).map((i) => ({
          id: String(i.id || S.uid()), type: i.type, x: +i.x || 0, y: +i.y || 0, w: +i.w || 200, h: +i.h || 120,
          text: typeof i.text === 'string' ? i.text.slice(0, 20000) : undefined, color: typeof i.color === 'string' ? i.color.slice(0, 20) : undefined,
          src: typeof i.src === 'string' && /^[\w-]+\.png$/.test(i.src) ? i.src : undefined,
          url: typeof i.url === 'string' ? i.url : undefined, title: typeof i.title === 'string' ? i.title : undefined,
        }));
      }
      state.lastEaselId = e.id;
      this.changed();
      return true;
    }
    if (name === 'easelImage') {
      const m = /^data:image\/(png|jpeg|webp|gif);base64,(.+)$/.exec(String(args[0] || ''));
      if (!m) return null;
      const { nativeImage } = require('electron');
      const img = nativeImage.createFromBuffer(Buffer.from(m[2], 'base64'));
      if (img.isEmpty()) return null;
      fs.mkdirSync(easelDir(), { recursive: true });
      const file = S.uid() + '.png';
      fs.writeFileSync(path.join(easelDir(), file), img.toPNG());
      return { src: file, ...img.getSize() };
    }
    if (name === 'easelCapture') return this.captureToEasel(e.id).then(() => e);
    if (name === 'easelOpen') { if (/^https?:/i.test(args[0] || '')) this.openUrl(args[0]); return null; }
    return null;
  }

  // The command bar's choice.
  open(choice, mode) {
    this.closeCommandBar();
    if (!choice) return;
    if (choice.kind === 'action') return this.cmd(choice.action);
    if (choice.kind === 'tab' && mode !== 'split') return this.showTab(choice.id);
    const url = choice.url || S.resolveInput(choice.text, this.state.settings.searchEngine);
    if (!url) return;
    const wc = this.activeWc();
    if (mode === 'edit' && wc && staysInTab(wc.getURL(), url)) { wc.loadURL(url).catch(() => {}); return; }
    if (mode === 'split') { this.openUrl(url, { split: true }); return; }
    this.openUrl(url);
  }

  async importArc(fromFile) {
    let file = fromFile ? null : arcSidebarCandidates()[0];
    if (!file) {
      const r = await dialog.showOpenDialog(this.win, { title: "Choose Arc's StorableSidebar.json", filters: [{ name: 'Arc sidebar', extensions: ['json'] }], properties: ['openFile'] });
      if (r.canceled || !r.filePaths[0]) return;
      file = r.filePaths[0];
    }
    try {
      const plan = planFromSidebar(fs.readFileSync(file, 'utf8'));
      const added = mergePlan(this.state, plan);
      this.changed();
      this.selectSpace(this.state.activeSpaceId);
      dialog.showMessageBox(this.win, { type: 'info', message: 'Arc sidebar imported', detail: `${plan.spaces.length} spaces, ${added} tabs and favorites added${plan.skipped ? `, ${plan.skipped} left out (Arc pages, notes or easels)` : ''}.` });
    } catch (e) {
      dialog.showMessageBox(this.win, { type: 'error', message: "Couldn't import Arc's sidebar", detail: String(e.message || e) });
    }
  }

  async loadExtension() {
    const r = await dialog.showOpenDialog(this.win, { title: 'Choose an unpacked extension folder (with manifest.json)', properties: ['openDirectory'] });
    if (r.canceled || !r.filePaths[0]) return;
    try {
      const ext = await loadExt(this.session, r.filePaths[0]);
      if (!state.settings.extensions.includes(r.filePaths[0])) state.settings.extensions.push(r.filePaths[0]);
      save();
      this.send('toast', { text: `Loaded ${ext.name}` });
    } catch (e) { dialog.showMessageBox(this.win, { type: 'error', message: "Couldn't load the extension", detail: String(e.message || e) }); }
  }
}

function safeList(ses) { try { return X.list(ses); } catch { return []; } }

function applyBoostCss(wc) {
  if (!wc || wc.isDestroyed()) return;
  for (const k of boostKeys.get(wc.id) || []) wc.removeInsertedCSS(k).catch(() => {});
  const keys = [];
  boostKeys.set(wc.id, keys);
  for (const b of B.boostsFor(state.boosts, wc.getURL())) {
    const css = B.cssFor(b);
    if (css) wc.insertCSS(css).then((k) => keys.push(k)).catch(() => {});
  }
}
function runBoostScripts(wc) {
  for (const b of B.boostsFor(state.boosts, wc.getURL())) if (b.js && b.js.trim()) wc.executeJavaScript(b.js).catch(() => {});
}
// After an edit, every open page takes its boosts' new look (scripts run on the next load).
function reapplyBoosts() {
  for (const w of windows) {
    for (const v of w.views.values()) applyBoostCss(v.webContents);
    if (w.peek) applyBoostCss(w.peek.view.webContents);
  }
}
// Open Easel pages reload what changed (a capture added from elsewhere).
function tellEasel(id) {
  for (const w of windows) for (const v of w.views.values()) {
    if (v.webContents.getURL() === `cra://easel/${id}`) v.webContents.send('cra:easel', { id });
  }
}

function loadExt(ses, dir) {
  const api = ses.extensions && ses.extensions.loadExtension ? ses.extensions : ses;
  // No allowFileAccess: as in Chrome, an extension doesn't read local files unless told it may.
  return api.loadExtension(dir);
}

// ---------- sessions: permissions and downloads ----------
const sessionsDone = new WeakSet();

function windowFor(wc) {
  const o = wc && owners.get(wc.id);
  if (o) return o.w;
  return mainWindow || [...windows][0];
}

// A page's link to another program (mailto:, tel:, zoommtg:). Asked every time from a new window.
async function askToOpenApp(w, fromUrl, url) {
  const r = await dialog.showMessageBox(w.win, { type: 'question', buttons: ['Open', 'Cancel'], defaultId: 1, cancelId: 1, message: `${hostOf(fromUrl)} wants to open ${P.labelOf('openExternal', { externalURL: url })}`, detail: url.slice(0, 300) });
  if (r.response === 0) shell.openExternal(url).catch(() => {});
}

function setupSession(ses, w) {
  if (sessionsDone.has(ses)) return;
  sessionsDone.add(ses);
  ses.setUserAgent(app.userAgentFallback);
  google.installOnSession(ses);
  adblock.attach(ses);
  handleCraScheme(ses);
  // Every page: no Windows Security passkey dialog on page load (see page-preload.js).
  ses.registerPreloadScript({ id: 'cra-page', type: 'frame', filePath: path.join(__dirname, 'page-preload.js') });
  const remember = () => (w.isPrivate ? {} : (state.settings.permissions = state.settings.permissions || {}));
  ses.setPermissionRequestHandler(async (wc, permission, callback, details) => {
    if (P.ALWAYS.has(permission)) return callback(true);
    const url = details.requestingUrl || wc.getURL();
    const origin = P.originOf(url);
    if (!origin) return callback(false);
    const saved = P.answerFor(remember(), url, permission, details);
    if (saved !== null) return callback(saved);
    const owner = windowFor(wc);
    // Block is the default button: the dialog can come up under someone typing, and Enter mustn't say yes.
    const r = await dialog.showMessageBox(owner && owner.win, { type: 'question', buttons: ['Allow', 'Block'], defaultId: 1, cancelId: 1, message: `${hostOf(origin)} wants to use ${P.labelOf(permission, details)}`, checkboxLabel: 'Remember for this site', checkboxChecked: true });
    const ok = r.response === 0;
    if (r.checkboxChecked) { remember()[`${origin} ${P.kindOf(permission, details)}`] = ok; save(); }
    callback(ok);
  });
  ses.setPermissionCheckHandler((_wc, permission, origin, details) => P.ALWAYS.has(permission) || P.isGranted(remember(), origin, permission, details));
  ses.on('will-download', (_e, item, wc) => {
    const dir = app.getPath('downloads');
    const base = item.getFilename();
    const ext = path.extname(base); const stem = path.basename(base, ext);
    let target = path.join(dir, base); let n = 1;
    while (fs.existsSync(target)) target = path.join(dir, `${stem} (${n++})${ext}`);
    item.setSavePath(target);
    const owner = windowFor(wc);
    if (owner) owner.send('toast', { text: `Downloading ${path.basename(target)}…` });
    item.once('done', (_ev, st) => {
      const o = windowFor(wc) || mainWindow;
      if (!o) return;
      if (st === 'completed') o.send('toast', { text: `Downloaded ${path.basename(target)}`, file: target });
      else if (st !== 'cancelled') o.send('toast', { text: `Download failed: ${path.basename(target)}` });
    });
  });
  if (!w.isPrivate) for (const dir of state.settings.extensions || []) loadExt(ses, dir).catch((e) => console.warn('extension', dir, e.message));
}

// ---------- Little Windows ----------
function openLittle(url) {
  const lw = new BrowserWindow({
    width: 900, height: 680, minWidth: 360, minHeight: 300, icon: ICON, title: 'Cra', backgroundColor: '#1E1F24', show: false,
    titleBarStyle: 'hidden', titleBarOverlay: { color: '#00000000', symbolColor: '#EEEEEE', height: 36 }, autoHideMenuBar: true,
    webPreferences: { preload: PRELOAD, contextIsolation: true, sandbox: true },
  });
  const ses = session.fromPartition('persist:cra');
  const page = new WebContentsView({ webPreferences: { session: ses, sandbox: true, contextIsolation: true, spellcheck: true } });
  page.setBackgroundColor('#FFFFFF');
  lw.loadFile(UI('little.html'));
  lw.contentView.addChildView(page);
  const lay = () => { const [w, h] = lw.getContentSize(); page.setBounds({ x: 6, y: 36, width: w - 12, height: h - 42 }); if (page.setBorderRadius) page.setBorderRadius(8); };
  lw.on('resize', lay); lay();
  const wc = page.webContents;
  const tell = () => { if (!lw.isDestroyed()) lw.webContents.send('cra:little', { url: wc.getURL(), title: wc.getTitle() }); };
  wc.on('did-navigate', tell); wc.on('page-title-updated', tell); wc.on('did-navigate-in-page', tell);
  wc.setWindowOpenHandler(({ url: u }) => { const m = mainWindow || ensureMain(); if (m.mayOpen(wc, u)) m.openUrl(u); return { action: 'deny' }; });
  wc.on('will-navigate', (e, u) => { if (isInternal(u)) e.preventDefault(); });
  onLoadError(wc);
  const toMain = () => {
    const m = mainWindow || ensureMain();
    m.openUrl(wc.getURL() || url);
    m.win.focus();
    lw.close();
  };
  const onKey = (e, input) => {
    if (input.type !== 'keyDown') return;
    const c = chordOf(input);
    if (c === 'Ctrl+O') { e.preventDefault(); toMain(); } else if (c === 'Ctrl+W') { e.preventDefault(); lw.close(); } else if (c === 'Ctrl+L') { e.preventDefault(); lw.webContents.send('cra:little', { url: wc.getURL(), title: wc.getTitle(), edit: true }); lw.webContents.focus(); } else if (c === 'Ctrl+R' || c === 'F5') { e.preventDefault(); wc.reload(); } else if (c === 'Alt+ArrowLeft') { e.preventDefault(); (wc.navigationHistory || wc).goBack(); }
  };
  wc.on('before-input-event', onKey);
  lw.webContents.on('before-input-event', onKey);
  wc.on('destroyed', () => { if (!lw.isDestroyed()) lw.close(); });
  const barId = lw.webContents.id; // a closed window can't be asked any more
  owners.set(barId, { little: { toMain, wc, lw } });
  lw.on('closed', () => { owners.delete(barId); closePage(page); });
  lw.once('ready-to-show', () => lw.show());
  if (url) wc.loadURL(url).catch(() => {}); else lw.webContents.once('did-finish-load', () => lw.webContents.send('cra:little', { url: '', title: '', edit: true }));
  return lw;
}

// ---------- IPC ----------
ipcMain.handle('cra:cmd', (e, name, ...args) => {
  const o = owners.get(e.sender.id);
  if (!o) return null;
  if (o.little) {
    const { toMain, wc, lw } = o.little;
    if (name === 'toMain') return toMain();
    if (name === 'go') { const u = S.resolveInput(args[0], state.settings.searchEngine); if (u) wc.loadURL(u).catch(() => {}); wc.focus(); return null; }
    if (name === 'close') return lw.close();
    return null;
  }
  const w = o.w;
  // Cra's own pages in tabs (Easels) only reach their easel's commands.
  if (o.tabId || o.peekPage) {
    const url = e.sender.getURL();
    if (!isInternal(url) || !/^easel[A-Z]/.test(name)) return null;
    return w.easelCmd(name, args, url);
  }
  if (o.boostEditor) {
    if (/^boost[A-Z]/.test(name)) return w.boostCmd(name, args);
    return null;
  }
  if (o.peek) {
    if (name === 'expandPeek') return w.expandPeek();
    if (name === 'closePeek') return w.closePeek();
    return null;
  }
  if (name === 'suggest') {
    const text = String(args[0] || '');
    const items = S.suggest(w.state, text, 7);
    return { items, resolved: S.resolveInput(text, w.state.settings.searchEngine) };
  }
  if (name === 'open') return w.open(args[0], args[1]);
  if (name === 'ready') { w.sendState(); return null; }
  if (name === 'revealDownload') { shell.showItemInFolder(args[0]); return null; }
  if (name === 'openDownload') { shell.openPath(args[0]); return null; }
  return w.cmd(name, ...args) ?? null;
});

// ---------- app ----------

function ensureMain() {
  if (!mainWindow || mainWindow.win.isDestroyed()) mainWindow = new CraWindow();
  return mainWindow;
}

app.on('second-instance', (_e, argv) => {
  const url = addressIn(argv);
  // Links from other apps open in a Little Window, as in Arc.
  if (url) { openLittle(url); return; }
  const m = ensureMain();
  if (m.win.isMinimized()) m.win.restore();
  m.win.focus();
});

// What extensions ask of the browser: tabs and windows (electron-chrome-extensions).
const extHooks = {
  window: () => mainWindow && mainWindow.win,
  changed: () => { for (const w of windows) w.sendState(); },
  createTab: async (details) => {
    const m = ensureMain();
    const t = m.openUrl(details.url || 'about:blank', { background: details.active === false });
    return [m.ensureView(t.id).webContents, m.win];
  },
  selectTab: (wc) => { const o = owners.get(wc.id); if (o && o.tabId) o.w.showTab(o.tabId); },
  removeTab: (wc) => { const o = owners.get(wc.id); if (o && o.tabId) o.w.closeTab(o.tabId); },
  createWindow: async (details) => openLittle((Array.isArray(details.url) ? details.url[0] : details.url) || null),
};

app.whenReady().then(async () => {
  load();
  Menu.setApplicationMenu(null);
  // Not awaited: the window opens at once, and the last build is read back in milliseconds.
  adblock.start({
    dir: path.join(app.getPath('userData'), 'Blocklists'),
    bundledDir: app.isPackaged ? path.join(process.resourcesPath, 'blocklist') : path.join(__dirname, '..', '..', 'resources', 'blocklist'),
    settings: () => state.settings,
    changed: () => { for (const w of windows) w.sendState(); },
  });
  try { await X.setupExtensions(session.fromPartition('persist:cra'), extHooks); } catch (e) { console.error('extensions:', e); }
  const m = ensureMain();
  m.win.once('show', () => tellDataProblem(m.win));
  updater.startUpdater((st) => {
    for (const w of windows) w.sendState();
    if (st.state === 'ready' && mainWindow) mainWindow.send('toast', { text: `Cra ${st.version} is ready`, action: 'installUpdate', actionLabel: 'Restart' });
    if (st.state === 'available-portable' && mainWindow) mainWindow.send('toast', { text: `Cra ${st.version} is out: download it from the releases page` });
  });
  // Today tabs not looked at for a while go to the archive (12 hours unless changed).
  const sweep = () => {
    const keep = new Set([...windows].flatMap((w) => w.visibleTabIds()));
    const gone = S.archiveStale(state, Date.now(), keep);
    if (gone.length) { for (const w of windows) if (!w.isPrivate) { gone.forEach((id) => w.dropView(id)); w.sendState(); } save(); }
  };
  sweep();
  setInterval(sweep, 15 * 60 * 1000);
  const url = addressIn(process.argv);
  if (url) m.win.webContents.once('did-finish-load', () => m.openUrl(url));
});

app.on('window-all-closed', () => { saveNow(); app.quit(); });
app.on('before-quit', () => saveNow());
app.on('web-contents-created', (_e, wc) => {
  // Every page, popups included, turns Firefox on Google's sign-in pages (google-signin.js).
  google.watchContents(wc, app.userAgentFallback);
  // Popup windows a page opens (sign-in flows) get the same keys for closing and devtools.
  wc.on('will-attach-webview', (ev) => ev.preventDefault());
});

