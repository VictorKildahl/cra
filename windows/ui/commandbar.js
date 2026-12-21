'use strict';
/* global cra, ICONS */
// Ctrl+T / Ctrl+L: open tabs, pinned tabs, favorites, history, the archive, a search, and actions.

const q = document.getElementById('q');
const list = document.getElementById('list');
const modeEl = document.getElementById('mode');
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const hostOf = (u) => { try { return new URL(u).host.replace(/^www\./, ''); } catch { return u || ''; } };

const ACTIONS = [
  ['New Space', 'newSpace', ''], ['Toggle Sidebar', 'toggleSidebar', 'Ctrl S'], ['Split View', 'splitView', 'Ctrl Shift ='],
  ['Close Split View', 'closeSplit', ''], ['Pin or Unpin Tab', 'togglePin', 'Ctrl D'], ['Copy URL', 'copyUrl', 'Ctrl Shift C'],
  ['Clear Today Tabs', 'clearToday', ''], ['Reopen Closed Tab', 'reopenClosed', 'Ctrl Shift T'], ['New Little Window', 'littleWindow', 'Ctrl Alt N'],
  ['New Private Window', 'privateWindow', 'Ctrl Shift N'], ['Import from Arc', 'importArc', ''], ['Library: Archive', 'library', 'Ctrl Shift L'],
  ['Settings', 'settings', 'Ctrl ,'], ['Developer Tools', 'devtools', 'F12'], ['Find on Page', 'find', 'Ctrl F'], ['Print', 'print', 'Ctrl P'],
  ['Mute Tab', 'toggleMute', 'Ctrl Shift M'], ['Load Unpacked Extension', 'loadExtension', ''], ['Set as Default Browser', 'defaultBrowser', ''],
  ['Next Space', 'nextSpace', 'Ctrl Alt →'], ['Previous Space', 'prevSpace', 'Ctrl Alt ←'], ['Zoom In', 'zoomIn', 'Ctrl ='], ['Zoom Out', 'zoomOut', 'Ctrl -'],
  ['Actual Size', 'zoomReset', 'Ctrl 0'], ['Hard Reload', 'hardReload', 'Ctrl Shift R'], ['Full Screen', 'fullscreen', 'F11'],
  ['New Easel', 'newEasel', 'Ctrl Shift E'], ['Capture to Easel', 'captureToEasel', 'Ctrl Shift 2'], ['Boost This Site', 'editBoost', 'Ctrl Shift B'],
  ['Turn Boost On or Off', 'toggleBoost', ''], ['Chrome Web Store: Add Extensions', 'webStore', ''], ['Check for Updates', 'checkUpdates', ''],
  ['Pause or Resume Ad Blocking on This Site', 'toggleAdPause', ''], ['Update Block Lists', 'updateBlockLists', ''],
].map(([title, action, keys]) => ({ kind: 'action', title, action, keys }));

let mode = 'new';
let items = [];
let sel = 0;
let seq = 0;

cra.on('commandbar', (o) => {
  mode = o.mode;
  document.body.classList.toggle('dark', !o.theme || o.theme.appearance !== 'light');
  modeEl.hidden = mode === 'new';
  modeEl.textContent = mode === 'edit' ? 'Edit address' : mode === 'split' ? 'Open in split view' : '';
  q.value = o.text || '';
  q.placeholder = o.isPrivate ? 'Search or enter address (private)…' : 'Search or enter address…';
  q.focus(); q.select();
  update();
});

function close() { cra.cmd('closeCommandBar'); list.innerHTML = ''; items = []; }

async function update() {
  const text = q.value;
  const mine = ++seq;
  if (!text.trim()) { items = []; draw(); return; }
  const r = await cra.cmd('suggest', text);
  if (mine !== seq) return;
  const t = text.trim().toLowerCase();
  const first = r.resolved ? [{ kind: 'go', text, url: r.resolved, title: r.resolved.includes('/search?') || r.resolved.includes('?q=') ? `Search for “${text.trim()}”` : r.resolved }] : [];
  const actions = mode === 'edit' ? [] : ACTIONS.filter((a) => a.title.toLowerCase().includes(t) || a.title.toLowerCase().split(' ').some((w) => w.startsWith(t))).slice(0, 4);
  const sugg = r.items || [];
  // An exact page match goes first; otherwise the typed text's own row does.
  const top = sugg[0] && sugg[0].score >= 100 ? [sugg[0], ...first, ...sugg.slice(1)] : [...first, ...sugg];
  items = [...top, ...actions].slice(0, 10);
  sel = 0;
  draw();
}

function icon(it) {
  if (it.kind === 'action') return ICONS.bolt;
  if (it.kind === 'go') return /\/search\?|\?q=/.test(it.url) ? ICONS.search : ICONS.globe;
  if (it.favicon) return `<img src="${esc(it.favicon)}" alt="">`;
  return `<span class="letter">${esc(hostOf(it.url)[0] || '?')}</span>`;
}

function draw() {
  list.innerHTML = items.map((it, i) => {
    const right = it.kind === 'action' ? `<span class="k">${esc(it.keys)}</span>` : it.kind === 'tab' ? `<span class="k">${mode === 'split' ? 'Open' : 'Switch to tab'} · ${esc(it.detail)}</span>` : it.detail ? `<span class="k">${esc(it.detail)}</span>` : '';
    const sub = it.kind === 'tab' || it.kind === 'history' || it.kind === 'archive' ? `<span class="u">${esc(hostOf(it.url))}</span>` : '';
    return `<div class="it${i === sel ? ' sel' : ''}" data-i="${i}"><span class="ic">${icon(it)}</span><span class="t">${esc(it.title)}${sub}</span>${right}</div>`;
  }).join('');
}

function choose(i) {
  const it = items[i];
  if (!it) { const text = q.value.trim(); if (text) cra.cmd('open', { kind: 'go', text }, mode); else close(); return; }
  cra.cmd('open', it, mode);
  list.innerHTML = ''; items = [];
}

q.addEventListener('input', update);
q.addEventListener('keydown', (e) => {
  if (e.key === 'ArrowDown') { e.preventDefault(); sel = Math.min(items.length - 1, sel + 1); draw(); }
  else if (e.key === 'ArrowUp') { e.preventDefault(); sel = Math.max(0, sel - 1); draw(); }
  else if (e.key === 'Enter') { e.preventDefault(); choose(sel); }
  else if (e.key === 'Escape') { e.preventDefault(); close(); }
});
list.addEventListener('mousemove', (e) => { const r = e.target.closest('.it'); if (r && Number(r.dataset.i) !== sel) { sel = Number(r.dataset.i); draw(); } });
list.addEventListener('mousedown', (e) => { const r = e.target.closest('.it'); if (r) { e.preventDefault(); choose(Number(r.dataset.i)); } });
document.getElementById('veil').addEventListener('mousedown', close);
document.addEventListener('error', (e) => { if (e.target.tagName === 'IMG') e.target.replaceWith(Object.assign(document.createElement('span'), { className: 'letter', textContent: '•' })); }, true);
