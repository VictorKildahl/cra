'use strict';
/* global cra */
// An Easel: pictures, captures, links and notes on a board. Saved through main.js (easelSave).

const board = document.getElementById('board');
const scroller = document.getElementById('scroll');
const titleEl = document.getElementById('title');
let easel = null;
let selected = null;
let saveTimer = null;
let pointer = { x: 80, y: 80 };
const uid = () => (crypto.randomUUID ? crypto.randomUUID() : String(Date.now() + Math.random()));
const hostOf = (u) => { try { return new URL(u).host.replace(/^www\./, ''); } catch { return u || ''; } };

async function load() {
  easel = await cra.cmd('easelGet');
  if (!easel) { document.body.innerHTML = '<p style="padding:40px">This easel was deleted.</p>'; return; }
  titleEl.value = easel.title;
  document.title = easel.title;
  render();
}

function save() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => { saveTimer = null; cra.cmd('easelSave', { title: easel.title, items: easel.items }); }, 300);
}

function spot(w, h) {
  const x = Math.max(20, Math.round(pointer.x - w / 2));
  const y = Math.max(20, Math.round(pointer.y - h / 2));
  return { x, y, w, h };
}

function render() {
  board.querySelectorAll('.item').forEach((n) => n.remove());
  document.getElementById('empty').style.display = easel.items.length ? 'none' : '';
  for (const it of easel.items) board.appendChild(view(it));
}

function view(it) {
  const el = document.createElement('div');
  el.className = 'item ' + it.type + (selected === it.id ? ' sel' : '');
  Object.assign(el.style, { left: it.x + 'px', top: it.y + 'px', width: it.w + 'px', height: it.h + 'px' });
  if (it.type === 'image') {
    const img = document.createElement('img');
    img.src = 'cra://easel-image/' + it.src;
    el.appendChild(img);
    if (it.url) {
      const s = document.createElement('div');
      s.className = 'src'; s.textContent = it.title || hostOf(it.url); s.title = it.url;
      s.onclick = (e) => { e.stopPropagation(); cra.cmd('easelOpen', it.url); };
      el.appendChild(s);
    }
  } else if (it.type === 'link') {
    el.innerHTML = '<div class="t"></div><div class="u"></div>';
    el.querySelector('.t').textContent = it.title || hostOf(it.url);
    el.querySelector('.u').textContent = it.url;
    el.ondblclick = () => cra.cmd('easelOpen', it.url);
  } else {
    if (it.color) el.style.background = it.color;
    const body = document.createElement('div');
    body.className = 'body';
    body.contentEditable = 'plaintext-only';
    body.textContent = it.text || '';
    body.oninput = () => { it.text = body.textContent; save(); };
    body.onmousedown = (e) => e.stopPropagation();
    el.appendChild(body);
    el.ondblclick = () => { const colors = [undefined, '#FFF4B8', '#DFF5E1', '#E3ECFF', '#FDE2E4']; it.color = colors[(colors.indexOf(it.color) + 1) % colors.length]; el.style.background = it.color || ''; save(); };
  }
  const x = document.createElement('button');
  x.className = 'x'; x.textContent = '×'; x.title = 'Remove';
  x.onmousedown = (e) => e.stopPropagation();
  x.onclick = () => remove(it.id);
  const grip = document.createElement('div');
  grip.className = 'grip';
  el.append(x, grip);
  drag(el, it, grip);
  return el;
}

function drag(el, it, grip) {
  el.addEventListener('mousedown', (e) => {
    if (e.button !== 0) return;
    const resizing = e.target === grip;
    selected = it.id;
    board.querySelectorAll('.item.sel').forEach((n) => n.classList.remove('sel'));
    el.classList.add('sel', 'dragging');
    const sx = e.clientX; const sy = e.clientY;
    const o = { x: it.x, y: it.y, w: it.w, h: it.h };
    const ratio = it.type === 'image' ? o.h / o.w : 0;
    const move = (ev) => {
      const dx = ev.clientX - sx; const dy = ev.clientY - sy;
      if (resizing) {
        it.w = Math.max(80, o.w + dx);
        it.h = ratio ? Math.round(it.w * ratio) : Math.max(50, o.h + dy);
      } else { it.x = Math.max(0, o.x + dx); it.y = Math.max(0, o.y + dy); }
      Object.assign(el.style, { left: it.x + 'px', top: it.y + 'px', width: it.w + 'px', height: it.h + 'px' });
    };
    const up = () => { el.classList.remove('dragging'); window.removeEventListener('mousemove', move); window.removeEventListener('mouseup', up); save(); };
    window.addEventListener('mousemove', move);
    window.addEventListener('mouseup', up);
    e.preventDefault();
  });
}

function add(item) { easel.items.push(item); selected = item.id; render(); save(); }
function remove(id) { easel.items = easel.items.filter((i) => i.id !== id); if (selected === id) selected = null; render(); save(); }

function addText(text = '') {
  add({ id: uid(), type: 'text', text, ...spot(260, 140), color: '#FFF4B8' });
  const last = board.querySelector('.item.sel .body');
  if (last) last.focus();
}

async function addImageData(dataUrl) {
  const r = await cra.cmd('easelImage', dataUrl);
  if (!r) return;
  const w = Math.min(480, r.width); const h = Math.round(w * r.height / r.width);
  add({ id: uid(), type: 'image', src: r.src, ...spot(w, h) });
}

function readFile(file) { return new Promise((res) => { const fr = new FileReader(); fr.onload = () => res(fr.result); fr.readAsDataURL(file); }); }

board.addEventListener('mousemove', (e) => { const r = board.getBoundingClientRect(); pointer = { x: e.clientX - r.left, y: e.clientY - r.top }; });
board.addEventListener('mousedown', (e) => { if (e.target === board) { selected = null; board.querySelectorAll('.item.sel').forEach((n) => n.classList.remove('sel')); } });
board.addEventListener('dblclick', (e) => { if (e.target === board) addText(); });
document.getElementById('addText').onclick = () => { pointer = { x: scroller.scrollLeft + 200, y: scroller.scrollTop + 120 }; addText(); };
document.getElementById('capture').onclick = async () => { const e = await cra.cmd('easelCapture'); if (e) { easel = e; render(); } };
titleEl.addEventListener('input', () => { easel.title = titleEl.value; document.title = easel.title; save(); });

document.addEventListener('paste', async (e) => {
  if (document.activeElement && (document.activeElement.isContentEditable || document.activeElement === titleEl)) return;
  const items = [...(e.clipboardData.items || [])];
  const img = items.find((i) => i.type.startsWith('image/'));
  e.preventDefault();
  if (img) return addImageData(await readFile(img.getAsFile()));
  const text = e.clipboardData.getData('text/plain').trim();
  if (!text) return;
  if (/^https?:\/\/\S+$/i.test(text)) add({ id: uid(), type: 'link', url: text, title: hostOf(text), ...spot(300, 72) });
  else addText(text);
});
board.addEventListener('dragover', (e) => e.preventDefault());
board.addEventListener('drop', async (e) => {
  e.preventDefault();
  const r = board.getBoundingClientRect(); pointer = { x: e.clientX - r.left, y: e.clientY - r.top };
  const file = [...e.dataTransfer.files].find((f) => f.type.startsWith('image/'));
  if (file) return addImageData(await readFile(file));
  const url = (e.dataTransfer.getData('text/uri-list') || e.dataTransfer.getData('text/plain')).split('\n')[0].trim();
  if (/^https?:/i.test(url)) add({ id: uid(), type: 'link', url, title: hostOf(url), ...spot(300, 72) });
});
document.addEventListener('keydown', (e) => {
  if ((e.key === 'Delete' || e.key === 'Backspace') && selected && !(document.activeElement && (document.activeElement.isContentEditable || document.activeElement.tagName === 'INPUT'))) { e.preventDefault(); remove(selected); }
});
cra.on('easel', async () => { if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; await cra.cmd('easelSave', { title: easel.title, items: easel.items }); } load(); });

load();
