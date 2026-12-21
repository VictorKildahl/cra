'use strict';
/* global cra, ICONS */
// The sidebar: favorites, the space's pinned and Today tabs, spaces, the library and settings.

const $ = (id) => document.getElementById(id);
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const hostOf = (u) => { if (/^cra:\/\/easel/.test(u || '')) return 'Easel'; try { return new URL(u).host.replace(/^www\./, ''); } catch { return u || ''; } };

let S = null; // last state from main
let renaming = null; // { id } or { spaceId }
let panel = null; // 'library' | 'settings' | null
let libraryFilter = '';
let pending = false;

for (const [id, icon] of Object.entries({ btnSidebar: 'sidebar', btnShowSidebar: 'sidebar', btnBack: 'back', btnForward: 'forward', btnReload: 'reload', btnLibrary: 'archive', btnNewSpace: 'plus', btnSettings: 'gear', findPrev: 'up', findNext: 'down', findClose: 'close' })) $(id).innerHTML = ICONS[icon];

$('btnSidebar').onclick = () => cra.cmd('toggleSidebar');
$('btnShowSidebar').onclick = () => cra.cmd('toggleSidebar');
$('btnBack').onclick = () => cra.cmd('back');
$('btnForward').onclick = () => cra.cmd('forward');
$('btnReload').onclick = () => cra.cmd(activeLive().loading ? 'stop' : 'reload');
$('urlpill').onclick = () => cra.cmd('editUrl');
$('btnNewSpace').onclick = () => cra.cmd('newSpace');
$('btnLibrary').onclick = () => togglePanel('library');
$('btnSettings').onclick = () => togglePanel('settings');
$('btnImportEmpty').onclick = () => cra.cmd('importArc');

function togglePanel(p) { panel = panel === p ? null : p; render(); }

function activeSpace() { return S.spaces.find((s) => s.id === S.activeSpaceId) || S.spaces[0]; }
function activeLive() { const id = activeSpace().activeTabId; return (id && S.live[id]) || {}; }
function findTab(id) {
  const walk = (l) => { for (const i of l) { if (i.id === id) return i; if (i.type === 'folder') { const r = walk(i.children); if (r) return r; } } return null; };
  return walk(S.favorites) || S.spaces.map((s) => walk(s.pinned) || walk(s.today)).find(Boolean) || null;
}

function favicon(tab, size = 16) {
  const letter = esc((hostOf(tab.url) || '?')[0]);
  if (tab.favicon && /^(https?|data):/.test(tab.favicon)) return `<img src="${esc(tab.favicon)}" width="${size}" height="${size}" alt="" data-letter="${letter}">`;
  return `<span class="letter">${letter}</span>`;
}

// A favicon that fails to load becomes the site's first letter (inline handlers are blocked by the CSP).
document.addEventListener('error', (e) => {
  const img = e.target;
  if (img.tagName !== 'IMG' || !img.dataset.letter) return;
  const span = document.createElement('span');
  span.className = 'letter'; span.textContent = img.dataset.letter;
  img.replaceWith(span);
}, true);

cra.on('state', (st) => {
  S = st;
  if (renaming) { pending = true; return; }
  render();
});
cra.on('rename', (r) => { renaming = r; panel = null; render(); });
cra.on('panel', (p) => togglePanel(p));
cra.on('toast', (t) => toast(t));
cra.on('find', (f) => {
  $('find').hidden = !f.open;
  if (!f.open) { $('findInput').value = ''; $('findCount').textContent = ''; return; }
  if (f.focus) { $('findInput').focus(); $('findInput').select(); }
  if (f.matches != null) $('findCount').textContent = f.matches ? `${f.active}/${f.matches}` : '0/0';
});
cra.cmd('ready');

// ---------- find bar ----------
$('findInput').addEventListener('input', () => cra.cmd('findText', $('findInput').value, true, false));
$('findInput').addEventListener('keydown', (e) => {
  if (e.key === 'Enter') { e.preventDefault(); cra.cmd('findText', $('findInput').value, !e.shiftKey, true); }
  if (e.key === 'Escape') cra.cmd('closeFind');
});
$('findNext').onclick = () => cra.cmd('findText', $('findInput').value, true, true);
$('findPrev').onclick = () => cra.cmd('findText', $('findInput').value, false, true);
$('findClose').onclick = () => cra.cmd('closeFind');

// ---------- toast ----------
let toastTimer;
function toast(t) {
  const el = $('toast');
  el.innerHTML = esc(t.text) + (t.file ? ' <button data-a="open">Open</button><button data-a="show">Show in folder</button>' : '') + (t.action ? ` <button data-a="act">${esc(t.actionLabel || 'OK')}</button>` : '');
  el.hidden = false;
  el.onclick = (e) => {
    const a = e.target.dataset.a;
    if (a === 'open') cra.cmd('openDownload', t.file);
    if (a === 'show') cra.cmd('revealDownload', t.file);
    if (a === 'act') cra.cmd(t.action);
  };
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { el.hidden = true; }, t.file || t.action ? 9000 : 2500);
}

// ---------- render ----------
function render() {
  if (!S) return;
  const sp = activeSpace();
  const th = sp.theme;
  document.body.style.setProperty('--c0', th.colors[0]);
  document.body.style.setProperty('--c1', th.colors[1] || th.colors[0]);
  document.body.classList.toggle('light', th.appearance === 'light');
  document.body.classList.toggle('sidebar-hidden', !!S.settings.sidebarHidden);
  document.body.style.setProperty('--sw', S.settings.sidebarWidth + 'px');
  $('btnShowSidebar').hidden = !S.settings.sidebarHidden;

  const active = sp.activeTabId ? findTab(sp.activeTabId) : null;
  const live = activeLive();
  $('btnBack').disabled = !S.canGoBack;
  $('btnForward').disabled = !S.canGoForward;
  $('btnReload').innerHTML = live.loading ? ICONS.stop : ICONS.reload;
  const boost = S.activeBoost && S.boosts.find((b) => b.id === S.activeBoost);
  $('urlpill').innerHTML = active ? `${/^https:/.test(active.url) ? ICONS.lock : ''}<span class="host">${esc(hostOf(active.url))}</span>`
    + (boost ? `<span class="boost${boost.enabled ? '' : ' off'}" data-a="boost" title="Boost: click to edit, right-click to turn ${boost.enabled ? 'off' : 'on'}">⚡</span>` : '') : '<span>Search or enter address…</span>';
  const bolt = $('urlpill').querySelector('[data-a="boost"]');
  if (bolt) { bolt.onclick = (e) => { e.stopPropagation(); cra.cmd('editBoost', boost.id); }; bolt.oncontextmenu = (e) => { e.preventDefault(); e.stopPropagation(); cra.cmd('toggleBoost', boost.id); }; }
  document.body.classList.toggle('private', !!S.isPrivate);
  $('pagetitle').innerHTML = active ? esc(active.customTitle || active.title) : '';
  $('empty').hidden = !!active;
  $('btnImportEmpty').hidden = S.isPrivate || S.spaces.some((s) => s.pinned.length || s.today.length) || S.favorites.length > 0;
  document.title = active ? `${active.customTitle || active.title} - Cra` : 'Cra';

  renderFavorites(sp);
  renderSpaceHeader(sp);
  if (panel) { $('lists').hidden = true; $('panel').hidden = false; renderPanel(); } else { $('panel').hidden = true; $('lists').hidden = false; renderLists(sp); }
  renderDots();
}

function isActive(id) { const sp = activeSpace(); return sp.activeTabId === id || (S.split && (S.split.a === id || S.split.b === id) && (S.split.a === sp.activeTabId || S.split.b === sp.activeTabId)); }

function renderFavorites(sp) {
  const el = $('favorites');
  el.innerHTML = '';
  if (S.isPrivate) return;
  for (const f of S.favorites) {
    const d = document.createElement('div');
    d.className = 'fav' + (isActive(f.id) ? ' active' : '') + (S.live[f.id] ? '' : ' unloaded');
    d.title = (f.customTitle || f.title) + '\n' + f.url;
    d.innerHTML = favicon(f, 20) + (S.live[f.id] && S.live[f.id].audible ? `<span class="badge">${ICONS.speaker}</span>` : '');
    d.draggable = true;
    d.dataset.id = f.id;
    d.onclick = () => cra.cmd('selectTab', f.id);
    d.onauxclick = (e) => { if (e.button === 1) cra.cmd('closeTab', f.id); };
    d.oncontextmenu = (e) => { e.preventDefault(); cra.cmd('itemMenu', f.id); };
    dragSource(d, f.id);
    dropOn(d, (pos) => ({ section: 'favorites', beforeId: pos === 'after' ? nextId(S.favorites, f.id) : f.id }), 'horizontal');
    el.appendChild(d);
  }
  dropZone(el, () => ({ section: 'favorites' }));
}

function renderSpaceHeader(sp) {
  const el = $('spaceHeader');
  if (renaming && renaming.spaceId === sp.id) {
    // The icon button opens a picker under the header: a search field and a grid of emojis.
    // State updates wait while renaming (see 'state' above), so this DOM is built once.
    let emoji = sp.emoji || '';
    el.innerHTML = `<button id="spaceEmoji" class="emoji-btn" title="Choose an icon"></button><input id="spaceTitle" value="${esc(sp.title)}">
      <div id="emojiPicker" hidden><input id="emojiSearch" placeholder="Search, or type an emoji"><div class="emoji-grid"></div><button class="emoji-none">No icon</button></div>`;
    const t = $('spaceTitle'), btn = $('spaceEmoji'), picker = $('emojiPicker'), search = $('emojiSearch'), grid = picker.querySelector('.emoji-grid');
    const showEmoji = () => { btn.innerHTML = emoji ? esc(emoji) : '<span class="d"></span>'; };
    const fill = () => { grid.innerHTML = findEmojis(search.value).map((e) => `<button data-e="${esc(e)}">${esc(e)}</button>`).join(''); };
    const choose = (e) => { emoji = e; showEmoji(); picker.hidden = true; t.focus(); };
    showEmoji(); t.focus(); t.select();
    const done = (ok) => { if (!renaming) return; const title = t.value; renaming = null; if (ok) cra.cmd('renameSpace', sp.id, title, emoji); flush(); };
    // Clicks in the picker keep the focus where it is, so the rename doesn't end on blur.
    btn.onmousedown = picker.onmousedown = (e) => { if (e.target !== search) e.preventDefault(); };
    btn.onclick = () => { picker.hidden = !picker.hidden; if (picker.hidden) t.focus(); else { search.value = ''; fill(); search.focus(); } };
    grid.onclick = (e) => { const b = e.target.closest('[data-e]'); if (b) choose(b.dataset.e); };
    picker.querySelector('.emoji-none').onclick = () => choose('');
    search.oninput = fill;
    search.onkeydown = (e) => {
      if (e.key === 'Enter') { e.preventDefault(); const first = grid.querySelector('[data-e]'); if (first) choose(first.dataset.e); }
      if (e.key === 'Escape') { e.preventDefault(); picker.hidden = true; t.focus(); }
    };
    t.onkeydown = (e) => { if (e.key === 'Enter') done(true); if (e.key === 'Escape') done(false); };
    [t, search].forEach((i) => { i.onblur = () => setTimeout(() => { if (renaming && !el.contains(document.activeElement)) done(true); }, 0); });
    return;
  }
  el.innerHTML = `${sp.emoji ? `<span class="emoji">${esc(sp.emoji)}</span>` : ''}<span class="title">${esc(sp.title)}</span>${S.isPrivate ? '<span class="private-badge">Private</span>' : ''}`;
  el.ondblclick = () => { if (!S.isPrivate) { renaming = { spaceId: sp.id }; render(); } };
  el.oncontextmenu = (e) => { e.preventDefault(); if (!S.isPrivate) cra.cmd('spaceMenu', sp.id); };
}

function nextId(list, id) { const i = list.findIndex((x) => x.id === id); return list[i + 1] ? list[i + 1].id : undefined; }

function renderLists(sp) {
  const el = $('lists');
  const scroll = $('scroller').scrollTop;
  el.innerHTML = '';
  const pinned = document.createElement('div');
  pinned.className = 'section';
  if (!sp.pinned.length && !S.isPrivate) pinned.innerHTML = '<div class="pin-hint">Drag tabs here to pin them</div>';
  renderTree(pinned, sp.pinned, sp, 'pinned', 0, null);
  dropZone(pinned, () => ({ section: 'pinned', spaceId: sp.id }));
  el.appendChild(pinned);

  const div = document.createElement('div');
  div.className = 'divider';
  div.innerHTML = `<span class="line"></span>${sp.today.length ? '<button id="btnClear" title="Archive every Today tab">↓ Clear</button>' : ''}`;
  el.appendChild(div);
  const clear = div.querySelector('#btnClear');
  if (clear) clear.onclick = () => cra.cmd('clearToday', sp.id);

  const nt = document.createElement('div');
  nt.className = 'row newtab';
  nt.innerHTML = `<span class="fi">${ICONS.plus}</span><span class="title">New Tab</span><span class="dim" style="font-size:11px">Ctrl T</span>`;
  nt.onclick = () => cra.cmd('newTab');
  el.appendChild(nt);

  const today = document.createElement('div');
  today.className = 'section';
  renderTree(today, sp.today, sp, 'today', 0, null);
  dropZone(today, () => ({ section: 'today', spaceId: sp.id }));
  el.appendChild(today);
  $('scroller').scrollTop = scroll;
}

function renderTree(container, list, sp, section, depth, folder) {
  list.forEach((it) => {
    const row = document.createElement('div');
    row.style.setProperty('--depth', depth);
    row.dataset.id = it.id;
    const target = (pos) => {
      if (pos === 'into') return { section, spaceId: sp.id, folderId: it.id };
      return { section, spaceId: sp.id, folderId: folder ? folder.id : undefined, beforeId: pos === 'after' ? nextId(list, it.id) : it.id };
    };
    if (it.type === 'folder') {
      row.className = 'row folder' + (it.open ? ' open' : '');
      row.innerHTML = `<span class="chev">${ICONS.chevron}</span><span class="fi">${ICONS.folder}</span><span class="title">${titleHtml(it, it.title)}</span>`;
      row.onclick = (e) => { if (!e.target.closest('input')) cra.cmd('toggleFolder', it.id); };
      row.oncontextmenu = (e) => { e.preventDefault(); cra.cmd('itemMenu', it.id); };
      row.ondblclick = () => { renaming = { id: it.id }; render(); };
      dragSource(row, it.id);
      dropOn(row, target, 'folder');
      container.appendChild(row);
      wireRename(row, it);
      if (it.open) renderTree(container, it.children, sp, section, depth + 1, it);
      return;
    }
    const live = S.live[it.id];
    const changed = it.pinnedUrl && it.url !== it.pinnedUrl && section !== 'today';
    row.className = 'row' + (isActive(it.id) ? ' active' : '') + (live ? '' : ' unloaded') + (S.split && (S.split.a === it.id || S.split.b === it.id) ? ' split-member' : '');
    row.title = (it.customTitle || it.title) + '\n' + it.url;
    const ind = live && live.loading ? '<span class="ind"><span class="spinner"></span></span>'
      : live && live.audible ? `<button class="icon ind" data-a="mute" title="${live.muted ? 'Unmute' : 'Mute'} (Ctrl+Shift+M)">${live.muted ? ICONS.muted : ICONS.speaker}</button>` : '';
    const close = section === 'today' ? `<button class="icon" data-a="close" title="Close (Ctrl+W)">${ICONS.close}</button>`
      : live ? `<button class="icon" data-a="close" title="Unload">${ICONS.close}</button>` : '';
    row.innerHTML = `<span class="fi">${changed ? `<span class="home" data-a="home" title="Back to ${esc(hostOf(it.pinnedUrl))}">${favicon(it)}</span>` : favicon(it)}</span>`
      + `<span class="title">${titleHtml(it, it.customTitle || it.title)}</span>${ind}<span class="acts">${close}</span>`;
    row.onclick = (e) => {
      const a = e.target.closest('[data-a]');
      if (a && a.dataset.a === 'close') { e.stopPropagation(); cra.cmd('closeTab', it.id); return; }
      if (a && a.dataset.a === 'mute') { e.stopPropagation(); cra.cmd('toggleMute', it.id); return; }
      if (a && a.dataset.a === 'home') { e.stopPropagation(); cra.cmd('goHome', it.id); return; }
      if (e.target.closest('input')) return;
      cra.cmd('selectTab', it.id);
    };
    row.onauxclick = (e) => { if (e.button === 1) cra.cmd('closeTab', it.id); };
    row.oncontextmenu = (e) => { e.preventDefault(); cra.cmd('itemMenu', it.id); };
    row.ondblclick = (e) => { if (!e.target.closest('[data-a]')) { renaming = { id: it.id }; render(); } };
    dragSource(row, it.id);
    dropOn(row, target, 'row');
    container.appendChild(row);
    wireRename(row, it);
  });
}

function titleHtml(it, title) {
  if (renaming && renaming.id === it.id) return `<input value="${esc(title)}">`;
  return esc(title);
}

function wireRename(row, it) {
  const input = row.querySelector('.title input');
  if (!input) return;
  setTimeout(() => { input.focus(); input.select(); }, 0);
  const done = (ok) => { if (!renaming) return; renaming = null; if (ok) cra.cmd('rename', it.id, input.value); flush(); };
  input.onkeydown = (e) => { e.stopPropagation(); if (e.key === 'Enter') done(true); if (e.key === 'Escape') done(false); };
  input.onblur = () => done(true);
  input.onclick = (e) => e.stopPropagation();
}

function flush() { if (pending) { pending = false; } render(); }

function renderDots() {
  const el = $('spaceDots');
  el.innerHTML = '';
  if (S.isPrivate) return;
  S.spaces.forEach((s, i) => {
    const d = document.createElement('button');
    d.className = 'dot' + (s.id === S.activeSpaceId ? ' active' : '');
    d.title = `${s.title} (Ctrl+${i + 1})`;
    d.innerHTML = s.emoji ? esc(s.emoji) : '<span class="d"></span>';
    d.onclick = () => cra.cmd('selectSpace', s.id);
    d.oncontextmenu = (e) => { e.preventDefault(); cra.cmd('spaceMenu', s.id); };
    d.addEventListener('dragover', (e) => { if (dragging) { e.preventDefault(); d.classList.add('droptarget'); } });
    d.addEventListener('dragleave', () => d.classList.remove('droptarget'));
    d.addEventListener('drop', (e) => {
      e.preventDefault(); d.classList.remove('droptarget');
      if (dragging) cra.cmd('move', dragging, { spaceId: s.id, section: 'today', atTop: true });
    });
    el.appendChild(d);
  });
}

// ---------- drag and drop ----------
let dragging = null;
function dragSource(el, id) {
  el.draggable = true;
  el.addEventListener('dragstart', (e) => { dragging = id; e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', id); });
  el.addEventListener('dragend', () => { dragging = null; clearDrop(); });
}
function clearDrop() { document.querySelectorAll('.drop-before,.drop-after,.drop-into,.droptarget').forEach((x) => x.classList.remove('drop-before', 'drop-after', 'drop-into', 'droptarget')); }
function dropOn(el, target, kind) {
  const pos = (e) => {
    const r = el.getBoundingClientRect();
    if (kind === 'horizontal') return e.clientX < r.left + r.width / 2 ? 'before' : 'after';
    const y = (e.clientY - r.top) / r.height;
    if (kind === 'folder' && y > 0.25 && y < 0.75) return 'into';
    return y < 0.5 ? 'before' : 'after';
  };
  el.addEventListener('dragover', (e) => {
    if (!dragging || dragging === el.dataset.id) return;
    e.preventDefault(); e.stopPropagation(); clearDrop();
    const p = pos(e);
    el.classList.add(p === 'into' ? 'drop-into' : p === 'before' ? 'drop-before' : 'drop-after');
  });
  el.addEventListener('drop', (e) => {
    if (!dragging) return;
    e.preventDefault(); e.stopPropagation();
    const t = target(pos(e));
    const id = dragging; dragging = null; clearDrop();
    cra.cmd('move', id, t);
  });
}
function dropZone(el, target) {
  el.addEventListener('dragover', (e) => { if (!dragging) return; e.preventDefault(); clearDrop(); el.classList.add('droptarget'); });
  el.addEventListener('dragleave', (e) => { if (!el.contains(e.relatedTarget)) el.classList.remove('droptarget'); });
  el.addEventListener('drop', (e) => {
    if (!dragging) return;
    e.preventDefault();
    const id = dragging; dragging = null; clearDrop();
    cra.cmd('move', id, target());
  });
}

// ---------- sidebar width ----------
(() => {
  const r = $('resizer');
  let start = 0; let w0 = 0; let raf = 0;
  r.addEventListener('pointerdown', (e) => { r.setPointerCapture(e.pointerId); start = e.clientX; w0 = S.settings.sidebarWidth; });
  r.addEventListener('pointermove', (e) => {
    if (!r.hasPointerCapture(e.pointerId)) return;
    const w = Math.max(180, Math.min(440, w0 + e.clientX - start));
    document.body.style.setProperty('--sw', w + 'px');
    cancelAnimationFrame(raf); raf = requestAnimationFrame(() => cra.cmd('setSidebarWidth', w));
  });
  r.addEventListener('pointerup', (e) => r.releasePointerCapture(e.pointerId));
})();

// ---------- panels ----------
function renderPanel() {
  const el = $('panel');
  el.className = 'panel';
  if (panel === 'library' && libraryTab === 'easels') return renderEasels(el);
  if (panel === 'library' && libraryTab === 'boosts') return renderBoosts(el);
  if (panel === 'library') {
    const q = libraryFilter.toLowerCase();
    const rows = S.archive.map((a, i) => ({ a, i })).filter(({ a }) => !q || (a.title || '').toLowerCase().includes(q) || a.url.toLowerCase().includes(q)).slice(0, 200);
    el.innerHTML = `${libraryHead('archive')}${S.archive.length ? '<div class="btn-row"><button id="pClear">Empty the archive</button></div>' : ''}
      <input type="search" id="pFilter" placeholder="Search the archive" value="${esc(libraryFilter)}">
      ${rows.length ? rows.map(({ a, i }) => `<div class="arch" data-i="${i}" title="${esc(a.url)}">${favicon(a)}<div class="t"><div>${esc(a.title || a.url)}</div><div class="u">${esc(hostOf(a.url))} · ${esc(a.spaceTitle || '')} · ${ago(a.archivedAt)}</div></div></div>`).join('') : '<p class="dim" style="padding:8px">Closed and auto-archived Today tabs show up here.</p>'}`;
    wireLibraryHead();
    const f = $('pFilter');
    f.oninput = () => { libraryFilter = f.value; render(); const g = $('pFilter'); g.focus(); g.setSelectionRange(g.value.length, g.value.length); };
    if ($('pClear')) $('pClear').onclick = () => cra.cmd('clearArchive');
    el.querySelectorAll('.arch').forEach((r) => { r.onclick = () => cra.cmd('openArchived', Number(r.dataset.i)); });
    return;
  }
  const st = S.settings;
  const opt = (v, cur, label) => `<option value="${v}" ${String(cur) === String(v) ? 'selected' : ''}>${label}</option>`;
  el.innerHTML = `<div class="panel-head"><button class="icon" id="pBack">${ICONS.back}</button>Settings</div>
    <div class="setting"><label>Import</label><button class="btn" id="sImport">Import from Arc…</button><p>Reads Arc for Windows' sidebar by itself, or a StorableSidebar.json you pick (from a Mac: ~/Library/Application Support/Arc).</p></div>
    <div class="setting"><label>Archive Today tabs after</label><select id="sArchive">${opt(0, st.archiveAfterHours, 'Never')}${opt(12, st.archiveAfterHours, '12 hours')}${opt(24, st.archiveAfterHours, '24 hours')}${opt(168, st.archiveAfterHours, '7 days')}${opt(720, st.archiveAfterHours, '30 days')}</select></div>
    <div class="setting"><label>Search engine</label><select id="sEngine">${opt('google', st.searchEngine, 'Google')}${opt('duckduckgo', st.searchEngine, 'DuckDuckGo')}${opt('bing', st.searchEngine, 'Bing')}${opt('kagi', st.searchEngine, 'Kagi')}${opt('ecosia', st.searchEngine, 'Ecosia')}</select></div>
    <div class="setting"><label>Block ads and trackers</label><select id="sAds">${opt('standard', S.adblock.level, 'Standard')}${opt('strict', S.adblock.level, 'Strict')}${opt('off', S.adblock.level, 'Off')}</select><p>${esc(adblockHint(S.adblock))}</p>
      ${(st.adBlockPaused || []).length ? `<p>Paused on: ${esc(st.adBlockPaused.join(', '))}</p>` : ''}</div>
    <div class="setting"><label>Extensions</label>
      <button class="btn" id="sStore">Open the Chrome Web Store</button>
      <p>Add any extension with its “Add to Chrome” button. Their buttons show at the bottom of the sidebar.</p>
      ${(S.extensions || []).map((x) => `<div class="arch" style="height:32px"><div class="t"><div>${esc(x.name)} <span class="dim">${esc(x.version)}</span></div></div><button class="icon mini" data-ext="${esc(x.id)}" title="Remove">${ICONS.close}</button></div>`).join('')}
      <button class="btn" id="sExt" style="margin-top:6px">Load unpacked extension…</button></div>
    <div class="setting"><label>Updates</label><button class="btn" id="sUpdate">${updateLabel(S.update)}</button><p>${esc(updateHint(S.update))}</p></div>
    <div class="setting"><label>Default browser</label><button class="btn" id="sDefault">Open Windows default apps…</button><p>Links from other apps open in a Little Window.</p></div>
    <div class="setting"><label>Windows</label><button class="btn" id="sPrivate">New private window (Ctrl+Shift+N)</button></div>
    <div class="setting"><p>Cra for Windows ${esc(S.version)} (preview) · MIT · crabrowser.app</p></div>`;
  $('pBack').onclick = () => togglePanel('settings');
  $('sImport').onclick = () => cra.cmd('importArc');
  $('sExt').onclick = () => cra.cmd('loadExtension');
  $('sStore').onclick = () => cra.cmd('webStore');
  $('sUpdate').onclick = () => cra.cmd(S.update && S.update.state === 'ready' ? 'installUpdate' : 'checkUpdates');
  el.querySelectorAll('[data-ext]').forEach((b) => { b.onclick = () => cra.cmd('uninstallExtension', b.dataset.ext); });
  $('sDefault').onclick = () => cra.cmd('defaultBrowser');
  $('sPrivate').onclick = () => cra.cmd('privateWindow');
  $('sArchive').onchange = (e) => cra.cmd('setSetting', 'archiveAfterHours', Number(e.target.value));
  $('sAds').onchange = (e) => cra.cmd('setSetting', 'adBlock', e.target.value);
  $('sEngine').onchange = (e) => cra.cmd('setSetting', 'searchEngine', e.target.value);
}

let libraryTab = 'archive';
function libraryHead(on) {
  const tab = (k, label) => `<button data-tab="${k}" class="${on === k ? 'on' : ''}">${label}</button>`;
  return `<div class="panel-head"><button class="icon" id="pBack">${ICONS.back}</button>Library</div><div class="tabs">${tab('archive', 'Archive')}${tab('easels', 'Easels')}${tab('boosts', 'Boosts')}</div>`;
}
function wireLibraryHead() {
  $('pBack').onclick = () => togglePanel('library');
  document.querySelectorAll('[data-tab]').forEach((b) => { b.onclick = () => { libraryTab = b.dataset.tab; render(); }; });
}
function renderEasels(el) {
  el.innerHTML = `${libraryHead('easels')}<div class="btn-row"><button id="eNew">+ New Easel</button><button id="eCap" title="Ctrl+Shift+2">Capture page</button></div>
    ${S.easels.length ? S.easels.map((e) => `<div class="arch" data-easel="${esc(e.id)}"><span class="letter">E</span><div class="t"><div>${esc(e.title)}</div><div class="u">${e.count} item${e.count === 1 ? '' : 's'} · ${ago(e.createdAt)}</div></div><button class="icon mini" data-del="${esc(e.id)}" title="Delete">${ICONS.close}</button></div>`).join('')
      : '<p class="dim" style="padding:8px">Easels hold captures, pictures, links and notes. Ctrl+Shift+2 on a page pins what it shows.</p>'}`;
  wireLibraryHead();
  $('eNew').onclick = () => cra.cmd('newEasel');
  $('eCap').onclick = () => cra.cmd('captureToEasel');
  el.querySelectorAll('[data-easel]').forEach((r) => { r.onclick = (ev) => { if (ev.target.closest('[data-del]')) return; cra.cmd('openEasel', r.dataset.easel); }; });
  el.querySelectorAll('[data-del]').forEach((b) => { b.onclick = () => cra.cmd('deleteEasel', b.dataset.del); });
}
function renderBoosts(el) {
  el.innerHTML = `${libraryHead('boosts')}<div class="btn-row"><button id="bNew" title="Ctrl+Shift+B">⚡ Boost this site</button></div>
    ${S.boosts.length ? S.boosts.map((b) => `<div class="arch" data-boost="${esc(b.id)}"><span style="color:${b.enabled ? '#FFD45C' : 'var(--dim)'}">⚡</span><div class="t"><div>${esc(b.name || b.host)}</div><div class="u">${esc(b.host)} · ${b.enabled ? 'on' : 'off'}</div></div><button class="icon mini" data-toggle="${esc(b.id)}" title="Turn ${b.enabled ? 'off' : 'on'}">${b.enabled ? '●' : '○'}</button><button class="icon mini" data-del="${esc(b.id)}" title="Delete">${ICONS.close}</button></div>`).join('')
      : '<p class="dim" style="padding:8px">A Boost changes a site for you: colours, font, hidden elements, your own CSS and JavaScript.</p>'}`;
  wireLibraryHead();
  $('bNew').onclick = () => cra.cmd('editBoost');
  el.querySelectorAll('[data-boost]').forEach((r) => { r.onclick = (ev) => { if (ev.target.closest('[data-del],[data-toggle]')) return; cra.cmd('editBoost', r.dataset.boost); }; });
  el.querySelectorAll('[data-toggle]').forEach((b) => { b.onclick = () => cra.cmd('toggleBoost', b.dataset.toggle); });
  el.querySelectorAll('[data-del]').forEach((b) => { b.onclick = () => cra.cmd('deleteBoost', b.dataset.del); });
}
function adblockHint(a) {
  if (a.level === 'off') return 'Pages show their ads.';
  if (a.state === 'error') return "Couldn't read the block lists. Cra tries again at the next launch.";
  const what = a.level === 'strict' ? 'Catches more. Now and then a page needs it paused.' : "Rarely gets in a page's way.";
  return `${what} ${a.rules ? `${a.rules.toLocaleString('en-US')} rules from ${a.lists} lists.` : 'Getting the lists…'} Right-click a page to pause it there.`;
}
function updateLabel(u) {
  if (!u) return 'Check for updates';
  if (u.state === 'ready') return `Restart to update to ${u.version}`;
  if (u.state === 'downloading') return `Downloading ${u.version || ''} ${u.percent != null ? u.percent + '%' : ''}`;
  if (u.state === 'checking') return 'Checking…';
  return 'Check for updates';
}
function updateHint(u) {
  if (!u) return '';
  if (u.state === 'dev') return 'Updates only run in the installed app.';
  if (u.state === 'off') return `Cra ${u.version}. This build doesn't update itself.`;
  if (u.portable) return `Portable ${u.version}: it can't update itself. Install Cra-Setup.exe to get updates.`;
  if (u.state === 'current') return `Cra ${u.version} is up to date. Checks every 4 hours.`;
  if (u.state === 'error') return `Couldn't check: ${u.message || 'unknown error'}`;
  return `Cra ${u.version}. Checks every 4 hours.`;
}

function ago(t) {
  const m = Math.round((Date.now() - t) / 60000);
  if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 48) return `${h} h ago`;
  return `${Math.round(h / 24)} days ago`;
}
