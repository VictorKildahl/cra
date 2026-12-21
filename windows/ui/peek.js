'use strict';
/* global cra */
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
cra.on('peek', (p) => {
  let host = p.url;
  try { host = new URL(p.url).host.replace(/^www\./, ''); } catch { /* keep */ }
  document.getElementById('host').innerHTML = `<b>${esc(host)}</b>${p.title ? ' · ' + esc(p.title) : ''}`;
});
document.getElementById('open').onclick = () => cra.cmd('expandPeek');
document.getElementById('close').onclick = () => cra.cmd('closePeek');
document.getElementById('veil').onmousedown = () => cra.cmd('closePeek');
