'use strict';
// The sidebar model: spaces, pinned and Today tabs, favorites, the archive and history.
// Pure on purpose (no Electron): main.js owns the windows, this file owns the decisions,
// and test/store.test.js runs it under plain Node.

const crypto = require('crypto');

const THEMES = [
  { name: 'Graphite', colors: ['#1E1F24', '#2C2E36'], appearance: 'dark' },
  { name: 'Ink', colors: ['#1C242B', '#3A3660'], appearance: 'dark' },
  { name: 'Moss', colors: ['#0F2420', '#2F6F5E'], appearance: 'dark' },
  { name: 'Ember', colors: ['#2A1A14', '#A2481D'], appearance: 'dark' },
  { name: 'Gold', colors: ['#2A2310', '#7A5C0F'], appearance: 'dark' },
  { name: 'Brand', colors: ['#241C3A', '#6944AE'], appearance: 'dark' },
  { name: 'Phantom', colors: ['#181818', '#262626'], appearance: 'dark' },
  { name: 'Sky', colors: ['#DCEBFF', '#F2F7FF'], appearance: 'light' },
  { name: 'Lilac', colors: ['#C7CAFF', '#FFE5E5'], appearance: 'light' },
  { name: 'Parchment', colors: ['#F4F1EA', '#E6DCC8'], appearance: 'light' },
];

const HISTORY_LIMIT = 5000;
const ARCHIVE_LIMIT = 2000;

const uid = () => crypto.randomUUID();

function newSpace(title = 'Space', emoji = '', themeIndex = 0) {
  return { id: uid(), title, emoji, theme: { ...THEMES[themeIndex % THEMES.length] }, pinned: [], today: [], activeTabId: null };
}

function newTab(url, title = '') {
  return { id: uid(), type: 'tab', url, title: title || url, favicon: null, lastActive: Date.now() };
}

function newFolder(title = 'New Folder', children = []) {
  return { id: uid(), type: 'folder', title, open: true, children };
}

function emptyState() {
  const first = newSpace('Home', '', 0);
  return {
    version: 1,
    spaces: [first],
    favorites: [],
    activeSpaceId: first.id,
    archive: [],
    history: [],
    boosts: [],
    easels: [],
    settings: { sidebarWidth: 250, sidebarHidden: false, archiveAfterHours: 12, searchEngine: 'google', extensions: [], adBlock: 'standard', adBlockPaused: [] },
  };
}

// Fills in whatever an older or hand-edited file leaves out, so the rest of the app can trust it.
function normalize(raw) {
  const base = emptyState();
  if (!raw || typeof raw !== 'object') return base;
  const s = { ...base, ...raw, settings: { ...base.settings, ...(raw.settings || {}) } };
  const fixItems = (list) => (Array.isArray(list) ? list : []).filter((i) => i && (i.type === 'tab' ? typeof i.url === 'string' : i.type === 'folder'))
    .map((i) => (i.type === 'folder' ? { ...i, id: i.id || uid(), children: fixItems(i.children) } : { ...i, id: i.id || uid() }));
  s.spaces = (Array.isArray(raw.spaces) ? raw.spaces : []).map((sp, n) => ({
    ...newSpace(sp.title || 'Space', sp.emoji || '', n), ...sp,
    id: sp.id || uid(), pinned: fixItems(sp.pinned), today: fixItems(sp.today).filter((i) => i.type === 'tab'),
  }));
  if (!s.spaces.length) s.spaces = base.spaces;
  s.favorites = fixItems(raw.favorites).filter((i) => i.type === 'tab');
  if (!s.spaces.some((sp) => sp.id === s.activeSpaceId)) s.activeSpaceId = s.spaces[0].id;
  s.archive = Array.isArray(raw.archive) ? raw.archive : [];
  s.history = Array.isArray(raw.history) ? raw.history : [];
  s.boosts = (Array.isArray(raw.boosts) ? raw.boosts : []).filter((b) => b && b.id && typeof b.host === 'string');
  s.easels = (Array.isArray(raw.easels) ? raw.easels : []).filter((e) => e && e.id)
    .map((e) => ({ title: 'Easel', createdAt: Date.now(), ...e, items: Array.isArray(e.items) ? e.items : [] }));
  return s;
}

function activeSpace(s) { return s.spaces.find((sp) => sp.id === s.activeSpaceId) || s.spaces[0]; }

// Where an item lives: its list, its index, its space (null for favorites) and its section.
function locate(s, id) {
  const walk = (list, space, section, parent) => {
    for (let i = 0; i < list.length; i++) {
      const it = list[i];
      if (it.id === id) return { item: it, list, index: i, space, section, parent };
      if (it.type === 'folder') { const r = walk(it.children, space, section, it); if (r) return r; }
    }
    return null;
  };
  const fav = walk(s.favorites, null, 'favorites', null);
  if (fav) return fav;
  for (const sp of s.spaces) {
    const r = walk(sp.pinned, sp, 'pinned', null) || walk(sp.today, sp, 'today', null);
    if (r) return r;
  }
  return null;
}

function allTabs(s) {
  const out = [];
  const walk = (list, space, section) => list.forEach((it) => (it.type === 'folder' ? walk(it.children, space, section) : out.push({ tab: it, space, section })));
  walk(s.favorites, null, 'favorites');
  s.spaces.forEach((sp) => { walk(sp.pinned, sp, 'pinned'); walk(sp.today, sp, 'today'); });
  return out;
}

function detach(s, id) {
  const at = locate(s, id);
  if (!at) return null;
  at.list.splice(at.index, 1);
  return at;
}

// Moves an item to a section of a space (or favorites), into a folder, before another item.
// Pinned tabs and favorites keep the address they were pinned at; Today tabs forget it.
function move(s, id, target) {
  const at = locate(s, id);
  if (!at) return false;
  const item = at.item;
  if (target.beforeId === id || target.folderId === id) return false;
  if (item.type === 'folder' && target.folderId && folderContains(item, target.folderId)) return false;
  if (item.type === 'folder' && (target.section === 'today' || target.section === 'favorites')) return false;
  detach(s, id);
  let list;
  if (target.section === 'favorites') list = s.favorites;
  else {
    const sp = s.spaces.find((x) => x.id === target.spaceId) || activeSpace(s);
    list = target.section === 'today' ? sp.today : sp.pinned;
  }
  if (target.folderId) {
    const f = locate(s, target.folderId);
    if (f && f.item.type === 'folder') { list = f.item.children; f.item.open = true; }
  }
  if (item.type === 'tab') {
    if (target.section === 'today') { delete item.pinnedUrl; delete item.pinnedTitle; }
    else if (!item.pinnedUrl) { item.pinnedUrl = item.url; item.pinnedTitle = item.title; }
  }
  const before = target.beforeId ? list.findIndex((x) => x.id === target.beforeId) : -1;
  if (before >= 0) list.splice(before, 0, item); else if (target.atTop) list.unshift(item); else list.push(item);
  return true;
}

function folderContains(folder, id) {
  return folder.children.some((c) => c.id === id || (c.type === 'folder' && folderContains(c, id)));
}

function togglePin(s, id) {
  const at = locate(s, id);
  if (!at || at.item.type !== 'tab') return false;
  const spaceId = (at.space || activeSpace(s)).id;
  if (at.section === 'today') return move(s, id, { spaceId, section: 'pinned' });
  return move(s, id, { spaceId, section: 'today', atTop: true });
}

function archiveTab(s, tab, spaceTitle, now = Date.now()) {
  if (!tab || !/^https?:|^file:/.test(tab.url)) return;
  s.archive.unshift({ url: tab.url, title: tab.title, favicon: tab.favicon || null, spaceTitle, archivedAt: now });
  if (s.archive.length > ARCHIVE_LIMIT) s.archive.length = ARCHIVE_LIMIT;
}

// Today tabs not looked at for `archiveAfterHours` go to the archive, as in Arc. Returns their ids.
function archiveStale(s, now = Date.now(), keepIds = new Set()) {
  const hours = Number(s.settings.archiveAfterHours);
  if (!hours || hours <= 0) return [];
  const limit = now - hours * 3600 * 1000;
  const gone = [];
  for (const sp of s.spaces) {
    sp.today = sp.today.filter((t) => {
      if (keepIds.has(t.id) || (t.lastActive ?? now) > limit) return true;
      archiveTab(s, t, sp.title, now);
      gone.push(t.id);
      return false;
    });
    if (gone.includes(sp.activeTabId)) sp.activeTabId = null;
  }
  return gone;
}

function recordVisit(s, url, title, now = Date.now()) {
  if (!/^https?:/.test(url)) return;
  const i = s.history.findIndex((h) => h.url === url);
  const prev = i >= 0 ? s.history.splice(i, 1)[0] : { url, title, visits: 0 };
  s.history.unshift({ url, title: title || prev.title || url, visits: prev.visits + 1, lastVisit: now });
  if (s.history.length > HISTORY_LIMIT) s.history.length = HISTORY_LIMIT;
}

// What the command bar typed means: an address, or a search.
function resolveInput(text, engine = 'google') {
  const t = String(text || '').trim();
  if (!t) return null;
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(t) || /^(about|file|chrome|view-source):/i.test(t)) return t;
  if (/^localhost(:\d+)?(\/.*)?$/i.test(t) || /^\d{1,3}(\.\d{1,3}){3}(:\d+)?(\/.*)?$/.test(t)) return 'http://' + t;
  if (!/\s/.test(t) && /^[^/]+\.[a-z]{2,}(:\d+)?(\/.*)?$/i.test(t)) return 'https://' + t;
  const q = encodeURIComponent(t);
  const engines = {
    google: `https://www.google.com/search?q=${q}`,
    duckduckgo: `https://duckduckgo.com/?q=${q}`,
    bing: `https://www.bing.com/search?q=${q}`,
    kagi: `https://kagi.com/search?q=${q}`,
    ecosia: `https://www.ecosia.org/search?q=${q}`,
  };
  return engines[engine] || engines.google;
}

// Ranks open tabs, pinned tabs, favorites, history and the archive for the command bar.
function suggest(s, text, limit = 8) {
  const q = String(text || '').trim().toLowerCase();
  if (!q) return [];
  const score = (title, url) => {
    const t = (title || '').toLowerCase(); const u = (url || '').toLowerCase().replace(/^https?:\/\/(www\.)?/, '');
    if (u.startsWith(q)) return 100;
    if (t.startsWith(q)) return 90;
    if (t.split(/\W+/).some((w) => w.startsWith(q))) return 70;
    if (u.includes(q)) return 50;
    if (t.includes(q)) return 40;
    return 0;
  };
  const seen = new Set();
  const out = [];
  for (const { tab, space, section } of allTabs(s)) {
    const sc = score(tab.title, tab.url);
    if (sc) { out.push({ kind: 'tab', id: tab.id, title: tab.title, url: tab.url, favicon: tab.favicon, detail: section === 'favorites' ? 'Favorite' : `${space.title} · ${section === 'pinned' ? 'Pinned' : 'Today'}`, score: sc + 20 }); seen.add(tab.url); }
  }
  for (const h of s.history) {
    if (seen.has(h.url)) continue;
    const sc = score(h.title, h.url);
    if (sc) { out.push({ kind: 'history', title: h.title, url: h.url, detail: 'History', score: sc + Math.min(15, h.visits) }); seen.add(h.url); }
  }
  for (const a of s.archive) {
    if (seen.has(a.url)) continue;
    const sc = score(a.title, a.url);
    if (sc) { out.push({ kind: 'archive', title: a.title, url: a.url, favicon: a.favicon, detail: 'Archive', score: sc - 5 }); seen.add(a.url); }
  }
  return out.sort((a, b) => b.score - a.score).slice(0, limit);
}

function newEasel(title = 'Easel') {
  return { id: uid(), title, createdAt: Date.now(), items: [] };
}

// Where the next thing added to an easel goes: below what is already there, left-aligned.
function nextEaselSpot(easel, w = 480, h = 300) {
  const bottom = easel.items.reduce((m, it) => Math.max(m, (it.y || 0) + (it.h || 0)), 0);
  return { x: 40, y: bottom ? bottom + 24 : 40, w, h };
}

module.exports = {
  newEasel, nextEaselSpot,
  THEMES, newSpace, newTab, newFolder, emptyState, normalize, activeSpace, locate, allTabs, detach, move,
  togglePin, archiveTab, archiveStale, recordVisit, resolveInput, suggest, uid,
};
