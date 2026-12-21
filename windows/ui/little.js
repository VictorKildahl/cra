'use strict';
/* global cra */
const addr = document.getElementById('addr');
const input = document.getElementById('addrInput');
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
let current = '';

function edit() { addr.hidden = true; input.hidden = false; input.value = current; input.focus(); input.select(); }
function show() { addr.hidden = false; input.hidden = true; }

cra.on('little', (o) => {
  current = o.url || '';
  let host = current;
  try { host = new URL(current).host.replace(/^www\./, ''); } catch { /* not a URL yet */ }
  addr.innerHTML = current ? `<b>${esc(host)}</b> · ${esc(o.title || '')}` : '';
  document.title = o.title || 'Little Window';
  if (o.edit) edit(); else show();
});
addr.onclick = edit;
input.addEventListener('keydown', (e) => {
  if (e.key === 'Enter') { cra.cmd('go', input.value); show(); }
  if (e.key === 'Escape') { if (current) show(); else cra.cmd('close'); }
});
input.addEventListener('blur', () => { if (current) show(); });
document.getElementById('toMain').onclick = () => cra.cmd('toMain');
