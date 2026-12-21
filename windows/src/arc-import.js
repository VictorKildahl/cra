'use strict';
// Arc's StorableSidebar.json (Arc for Windows or a copy from a Mac) as Cra spaces.
// Same reading as the Mac app's ArcImporter.plan (Sources/Cra/Services/Import/Importers.swift):
// the spaces container holding the most items, pinned and unpinned containers per space,
// topApps containers as favorites, folders and split views.

const fs = require('fs');
const path = require('path');
const { newSpace, newFolder, THEMES, uid } = require('./store');

// Arc for Windows keeps its sidebar inside its MSIX package's LocalCache.
function arcSidebarCandidates(env = process.env) {
  const out = [];
  const local = env.LOCALAPPDATA;
  if (local) {
    const pkgs = path.join(local, 'Packages');
    try {
      for (const d of fs.readdirSync(pkgs)) {
        if (/^TheBrowserCompany\.Arc/i.test(d)) out.push(path.join(pkgs, d, 'LocalCache', 'Local', 'Arc', 'StorableSidebar.json'));
      }
    } catch { /* no Packages folder */ }
    out.push(path.join(local, 'Arc', 'StorableSidebar.json'));
  }
  if (env.HOME) out.push(path.join(env.HOME, 'Library', 'Application Support', 'Arc', 'StorableSidebar.json'));
  return out.filter((p) => { try { return fs.statSync(p).isFile(); } catch { return false; } });
}

// Arc stores [key, value, key, value…] arrays where a dictionary would do.
function pairs(v) {
  const out = [];
  if (!Array.isArray(v)) return out;
  for (let i = 0; i + 1 < v.length; i += 2) if (typeof v[i] === 'string' && v[i + 1] && typeof v[i + 1] === 'object') out.push([v[i], v[i + 1]]);
  return out;
}

const keeps = (u) => typeof u === 'string' && /^(https?|file):/i.test(u);

function hex(c) {
  if (!c) return null;
  const n = (k) => Math.max(0, Math.min(255, Math.round((Number(c[k]) || 0) * 255)));
  return '#' + [n('red'), n('green'), n('blue')].map((x) => x.toString(16).padStart(2, '0')).join('').toUpperCase();
}

function themeOf(space, fallbackIndex) {
  try {
    const bg = space.customInfo.windowTheme.background;
    const half = (bg.appearanceBased && (bg.appearanceBased.dark || bg.appearanceBased.light)) || (bg.single && bg.single._0);
    const c0 = half.style.color._0;
    const g = c0.blendedGradient && c0.blendedGradient._0;
    let colors = g && Array.isArray(g.baseColors) ? g.baseColors.map(hex).filter(Boolean) : [];
    if (!colors.length && c0.blendedSingleColor) colors = [hex(c0.blendedSingleColor._0.color)].filter(Boolean);
    if (!colors.length) throw new Error('no colors');
    if (colors.length === 1) colors.push(colors[0]);
    const lum = (h) => { const v = parseInt(h.slice(1), 16); return (0.299 * (v >> 16) + 0.587 * ((v >> 8) & 255) + 0.114 * (v & 255)) / 255; };
    const appearance = half.contentOverBackgroundAppearance || (lum(colors[0]) > 0.6 ? 'light' : 'dark');
    return { name: 'Arc', colors: colors.slice(0, 2), appearance: appearance === 'light' ? 'light' : 'dark' };
  } catch {
    return { ...THEMES[fallbackIndex % THEMES.length] };
  }
}

function emojiOf(space) {
  const it = space.customInfo && space.customInfo.iconType;
  if (!it) return '';
  if (typeof it.emoji_v2 === 'string') return it.emoji_v2;
  if (typeof it.emoji === 'number') { try { return String.fromCodePoint(it.emoji); } catch { return ''; } }
  return '';
}

function planFromSidebar(json) {
  const root = typeof json === 'string' ? JSON.parse(json) : json;
  const containers = root && root.sidebar && root.sidebar.containers;
  if (!Array.isArray(containers)) throw new Error("This isn't Arc's sidebar file (StorableSidebar.json).");
  const main = containers.filter((c) => c && c.spaces).sort((a, b) => pairs(b.items).length - pairs(a.items).length)[0];
  const plan = { spaces: [], favorites: [], skipped: 0 };
  if (!main) return plan;
  const items = new Map(pairs(main.items));

  const convert = (id) => {
    const it = items.get(id);
    if (!it || !it.data) return null;
    const custom = typeof it.title === 'string' ? it.title : null;
    const kids = Array.isArray(it.childrenIds) ? it.childrenIds : [];
    if (it.data.tab) {
      const u = it.data.tab.savedURL;
      if (!keeps(u)) { plan.skipped++; return null; }
      const title = it.data.tab.savedTitle || u;
      return { id: uid(), type: 'tab', url: u, pinnedUrl: u, pinnedTitle: title, title, customTitle: custom || undefined, favicon: null, lastActive: Date.now() };
    }
    if (it.data.list) return newFolder(custom || 'Folder', kids.map(convert).filter(Boolean));
    if (it.data.splitView || it.data.tabGroup) {
      // Split views come over as their panes, side by side in a folder named after them.
      const panes = kids.map(convert).filter(Boolean);
      if (panes.length <= 1) return panes[0] || null;
      return newFolder(custom || panes.map((p) => p.title).join(' | ').slice(0, 60), panes);
    }
    return null;
  };

  const favoriteUrls = new Set();
  for (const [, it] of items) {
    const ct = it && it.data && it.data.itemContainer && it.data.itemContainer.containerType;
    if (!ct || !ct.topApps) continue;
    for (const fid of it.childrenIds || []) {
      const t = convert(fid);
      if (t && t.type === 'tab' && !favoriteUrls.has(t.url)) { favoriteUrls.add(t.url); plan.favorites.push(t); }
    }
  }

  let n = 0;
  for (const [, space] of pairs(main.spaces)) {
    const sp = newSpace(space.title || 'Space', emojiOf(space), n);
    sp.theme = themeOf(space, n);
    n++;
    let pinnedID = null; let todayID = null;
    const ids = Array.isArray(space.containerIDs) ? space.containerIDs : [];
    for (let i = 0; i + 1 < ids.length; i += 2) {
      if (ids[i] === 'pinned') pinnedID = ids[i + 1]; else if (ids[i] === 'unpinned') todayID = ids[i + 1];
    }
    const kidsOf = (cid) => ((cid && items.get(cid) && items.get(cid).childrenIds) || []).map(convert).filter(Boolean);
    sp.pinned = kidsOf(pinnedID);
    sp.today = kidsOf(todayID).flatMap(function flat(t) { return t.type === 'folder' ? t.children.flatMap(flat) : [t]; })
      .map((t) => { const { pinnedUrl, pinnedTitle, ...rest } = t; return rest; });
    plan.spaces.push(sp);
  }
  return plan;
}

// Spaces with the same name merge, and tabs already there are skipped, as on the Mac.
function mergePlan(state, plan) {
  let added = 0;
  const urlsIn = (list) => { const s = new Set(); const w = (l) => l.forEach((i) => (i.type === 'folder' ? w(i.children) : s.add(i.url))); w(list); return s; };
  const favUrls = urlsIn(state.favorites);
  for (const f of plan.favorites) if (!favUrls.has(f.url)) { state.favorites.push(f); added++; }
  for (const sp of plan.spaces) {
    const existing = state.spaces.find((x) => x.title.trim().toLowerCase() === sp.title.trim().toLowerCase());
    if (!existing) {
      // A fresh install's only space, still empty, makes way for Arc's.
      const lone = state.spaces.length === 1 && !state.spaces[0].pinned.length && !state.spaces[0].today.length ? state.spaces[0] : null;
      if (lone && state.spaces[0].title === 'Home') { state.spaces = [sp]; state.activeSpaceId = sp.id; } else state.spaces.push(sp);
      added += urlsIn(sp.pinned).size + sp.today.length;
      continue;
    }
    const have = new Set([...urlsIn(existing.pinned), ...urlsIn(existing.today)]);
    const prune = (list) => list.map((i) => (i.type === 'folder' ? { ...i, children: prune(i.children) } : i))
      .filter((i) => (i.type === 'folder' ? i.children.length > 0 : !have.has(i.url)));
    const pinned = prune(sp.pinned); const today = prune(sp.today);
    existing.pinned.push(...pinned); existing.today.push(...today);
    added += urlsIn(pinned).size + today.length;
  }
  return added;
}

module.exports = { arcSidebarCandidates, planFromSidebar, mergePlan, pairs };
