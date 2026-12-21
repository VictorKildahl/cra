'use strict';
// Google refuses to sign in from browsers built on Electron ("This browser or app may not be
// secure"), whatever the user agent says, but lets Firefox in. On Google's sign-in pages only,
// Cra introduces itself as Firefox: the request headers (no Chromium client hints) and the
// page's own navigator.userAgent. Everywhere else it stays Chrome.

const major = String(process.versions.chrome || '140').split('.')[0];
const FIREFOX_UA = `Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:${major}.0) Gecko/20100101 Firefox/${major}.0`;
const SIGNIN_URLS = ['https://accounts.google.com/*', 'https://accounts.youtube.com/*'];

function isGoogleSignIn(url) {
  try {
    const h = new URL(url).hostname;
    return h === 'accounts.google.com' || h === 'accounts.youtube.com';
  } catch { return false; }
}

// Rewrites the headers of requests to the sign-in hosts.
function headersFor(requestHeaders) {
  const h = { ...requestHeaders, 'User-Agent': FIREFOX_UA };
  for (const k of Object.keys(h)) if (/^sec-ch-ua/i.test(k)) delete h[k];
  return h;
}

function installOnSession(ses) {
  ses.webRequest.onBeforeSendHeaders({ urls: SIGNIN_URLS }, (details, callback) => {
    callback({ requestHeaders: headersFor(details.requestHeaders) });
  });
}

// Each page switches to Firefox while it is on a sign-in page and back after.
function watchContents(wc, chromeUA) {
  wc.on('did-start-navigation', (e, legacyUrl, _inPlace, legacyMainFrame) => {
    const url = (e && e.url) || legacyUrl;
    const isMain = e && typeof e.isMainFrame === 'boolean' ? e.isMainFrame : legacyMainFrame;
    if (!isMain || !url) return;
    const want = isGoogleSignIn(url) ? FIREFOX_UA : chromeUA;
    if (wc.getUserAgent() !== want) wc.setUserAgent(want);
  });
}

module.exports = { FIREFOX_UA, isGoogleSignIn, headersFor, installOnSession, watchContents };
