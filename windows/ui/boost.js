'use strict';
/* global cra */
const $ = (id) => document.getElementById(id);
let boost = null;
let timer = null;

const NUM = ['hue', 'brightness', 'contrast', 'saturation', 'textScale'];

function fill(b) {
  boost = b;
  $('name').value = b.name || '';
  $('host').textContent = b.host;
  $('title').textContent = `Boost · ${b.host}`;
  $('enabled').checked = b.enabled;
  for (const k of NUM) $(k).value = b[k];
  $('invert').checked = !!b.invert;
  $('font').value = String(b.font || 0);
  $('textCase').value = b.textCase || 'none';
  if (document.activeElement !== $('css')) $('css').value = b.css || '';
  if (document.activeElement !== $('js')) $('js').value = b.js || '';
  $('zapped').innerHTML = '';
  (b.zapped || []).forEach((sel, i) => {
    const c = document.createElement('span');
    c.className = 'chip';
    c.innerHTML = '<code></code><button title="Show it again">×</button>';
    c.querySelector('code').textContent = sel;
    c.querySelector('button').onclick = () => { const z = boost.zapped.slice(); z.splice(i, 1); push({ zapped: z }); };
    $('zapped').appendChild(c);
  });
}

async function push(patch) { const b = await cra.cmd('boostUpdate', patch); if (b) fill(b); }
function collect() {
  const p = { name: $('name').value, enabled: $('enabled').checked, invert: $('invert').checked, font: Number($('font').value), textCase: $('textCase').value, css: $('css').value, js: $('js').value };
  for (const k of NUM) p[k] = Number($(k).value);
  return p;
}
function later() { clearTimeout(timer); timer = setTimeout(() => push(collect()), 120); }

(async () => {
  const r = await cra.cmd('boostGet');
  if (!r) return;
  $('font').innerHTML = r.fonts.map((f, i) => `<option value="${i}">${f}</option>`).join('');
  fill(r.boost);
})();
cra.on('boost', (r) => fill(r.boost));

document.querySelectorAll('input, select, textarea').forEach((el) => el.addEventListener('input', later));
$('zap').onclick = async () => { $('zap').textContent = 'Click an element on the page…'; const b = await cra.cmd('boostZap'); $('zap').textContent = 'Zap an element…'; if (b) fill(b); };
$('reload').onclick = () => cra.cmd('boostReload');
$('delete').onclick = () => cra.cmd('boostDelete');
