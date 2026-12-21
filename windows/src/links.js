'use strict';
// Where a link a page opens may go. A page opens tabs through main.js, which loads the address
// itself, so Chromium's own rules (no web page opens a file or an app's page) are kept here.

const { pathToFileURL } = require('url');

const isInternal = (url) => /^cra:/i.test(url || '');

// 'tab', 'app' (mailto:, tel:, another program's scheme: ask first) or 'no'.
function destination(fromUrl, toUrl) {
  if (isInternal(toUrl)) return isInternal(fromUrl) ? 'tab' : 'no';
  if (/^(https?|blob|about):/i.test(toUrl || '')) return 'tab';
  if (/^chrome-extension:/i.test(toUrl || '') && /^chrome-extension:/i.test(fromUrl || '')) return 'tab';
  if (/^file:/i.test(toUrl || '')) return /^file:/i.test(fromUrl || '') ? 'tab' : 'no';
  if (/^(javascript|data|chrome|chrome-extension|devtools|view-source|filesystem|vbscript):/i.test(toUrl || '')) return 'no';
  return /^[a-z][a-z0-9+.-]*:/i.test(toUrl || '') ? 'app' : 'no';
}

// Cra's own pages get the bridge (preload.js) when their tab is made, so an address typed over
// one opens in a tab of its own: a web page must never load where the bridge is.
function staysInTab(currentUrl, nextUrl) { return !isInternal(currentUrl) && !isInternal(nextUrl); }

// The address Windows starts Cra with: a link, or a web page's file opened from Explorer.
function addressIn(argv) {
  for (const a of argv.slice(1)) {
    if (/^(https?|file):/i.test(a)) return a;
    if (/^([a-z]:[\\/]|\\\\).*\.html?$/i.test(a)) return pathToFileURL(a).href;
  }
  return undefined;
}

module.exports = { isInternal, destination, staysInTab, addressIn };
