'use strict';
// Drives the real app for test/app/*.app.js: its own data folder and a web server on this PC, so a
// run touches neither your Cra nor the network. *.test names all lead to that server.

const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const { _electron } = require('playwright-core');

const ROOT = path.join(__dirname, '..', '..');

const pause = (ms) => new Promise((r) => setTimeout(r, ms));
const limit = (ms) => new Promise((r) => setTimeout(r, ms).unref()); // doesn't keep a finished run open

async function until(what, probe, ms = 10000) {
  const end = Date.now() + ms;
  for (;;) {
    // An app stopped at an error box never answers: the test has to fail, not wait for it.
    const v = await Promise.race([probe(), limit(end - Date.now())]);
    if (v) return v;
    if (Date.now() >= end) throw new Error(`waited ${ms / 1000} s for ${what}`);
    await pause(50);
  }
}

// pages: { '/path': html or { type, body } }. files: what the data folder holds before the launch.
async function launch(t, { pages = {}, files = {}, sidebar = null } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cra-app-'));
  const asked = [];
  const server = http.createServer((q, r) => {
    asked.push(`http://${q.headers.host}${q.url}`);
    const p = pages[q.url.split('?')[0]] ?? '<title>Page</title>';
    r.setHeader('content-type', p.type || 'text/html; charset=utf-8');
    r.end(p.body ?? p);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const port = server.address().port;
  // The lists count as fresh, so nothing is downloaded unless a test says otherwise.
  const lists = Object.fromEntries(['easylist', 'easyprivacy', 'ublock-filters', 'ublock-quick-fixes', 'adguard-base'].map((id) => [`Blocklists/${id}.txt`, '! empty\n']));
  const all = { ...lists, 'Blocklists/scriptlets-5ce0ce483f0e.json': '{"scriptlets":[],"redirects":[]}', ...files };
  if (sidebar) all['sidebar.json'] = JSON.stringify(typeof sidebar === 'function' ? sidebar(port) : sidebar);
  for (const [name, text] of Object.entries(all)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), text);
  }
  const app = await _electron.launch({
    executablePath: require('electron'), timeout: 30000,
    args: [`--user-data-dir=${dir}`, '--host-resolver-rules=MAP *.test 127.0.0.1', ROOT],
  });
  t.after(async () => {
    const main = app.process();
    const gone = new Promise((r) => (main.exitCode !== null ? r() : main.once('exit', r)));
    const closed = await Promise.race([app.close().then(() => true, () => true), limit(10000)]);
    if (!closed) { spawnSync('taskkill', ['/PID', String(main.pid), '/T', '/F']); await gone; }
    server.closeAllConnections(); server.close();
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
  });
  const page = (match) => until(`a page at ${match}`, () => app.windows().find((w) => (match instanceof RegExp ? match.test(w.url()) : w.url().startsWith(match))));
  const side = await page(/ui\/index\.html$/);
  // Asked again from here: the sidebar's own rules (CSP) refuse a script that waits inside it.
  const settled = (expression) => until(expression, () => side.evaluate(expression));
  await settled('typeof S !== "undefined" && !!S && !!S.spaces');
  const cmd = (...a) => side.evaluate((x) => cra.cmd(...x), a);
  return {
    app, dir, side, asked, page, cmd, until, settled, port,
    url: (host, p = '/') => `http://${host}:${port}${p}`,
    open: async (url) => { await cmd('open', { kind: 'go', url }, 'new'); const p = await page(url); await p.waitForLoadState(); return p; },
    tabs: () => side.evaluate('S.spaces.flatMap((s) => [...s.pinned, ...s.today]).map((x) => x.url)'),
    active: () => side.evaluate('findTab(activeSpace().activeTabId)'),
  };
}

module.exports = { launch, until };
