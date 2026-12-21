'use strict';
// Blocks ads and trackers on this PC, with filter lists (filter-lists.js) and Ghostery's engine
// (MPL-2.0). Lists and engines live in the data folder's Blocklists/. The lists come from their
// authors' own addresses, as on the Mac, and nothing about the pages you open is sent anywhere.

const { ipcMain, net } = require('electron');
const { Worker } = require('worker_threads');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { FiltersEngine, Request } = require('@ghostery/adblocker');
const F = require('./filter-lists');

// uBlock Origin's scriptlets (GPL-3.0, so downloaded, not shipped), as packaged for this version of
// the engine. They run inside pages: the hash means only the file that was looked at ever does.
const SCRIPTLETS = {
  url: 'https://raw.githubusercontent.com/ghostery/adblocker/v2.20.3/packages/adblocker/assets/ublock-origin/resources.json',
  sha256: '5ce0ce483f0e5514308ccb0240960a9dd7bfeab417debeef96960dce2c95f690',
};
const CHECK_EVERY = 6 * 3600 * 1000;

let dir = null;
let bundledDir = null;
let settings = () => ({});
let notify = () => {};
let engine = null;
let popups = null;
let building = 0; // the newest build asked for; an older one that ends later is dropped
let status = { state: 'off', rules: 0, lists: 0, updatedAt: null };

const setStatus = (s) => { status = { ...status, ...s }; notify(); };
const listFile = (l) => (l.bundled ? path.join(bundledDir, `${l.id}.txt`) : path.join(dir, `${l.id}.txt`));
const scriptletsFile = () => path.join(dir, `scriptlets-${SCRIPTLETS.sha256.slice(0, 12)}.json`);
const mtime = (file) => { try { return fs.statSync(file).mtimeMs; } catch { return 0; } };
const sha256 = (data) => crypto.createHash('sha256').update(data).digest('hex');

async function download(url, file, accept) {
  const r = await net.fetch(url, { signal: AbortSignal.timeout(60000), cache: 'no-cache' });
  if (!r.ok) throw new Error(`${new URL(url).host} answered ${r.status}`);
  const text = await r.text();
  if (!accept(text)) throw new Error(`${new URL(url).host} sent something that isn't the list`);
  fs.writeFileSync(file + '.tmp', text);
  fs.renameSync(file + '.tmp', file);
}

// Fetches what is missing or a day old. A list that fails keeps its last copy.
async function refresh(level, force = false) {
  const jobs = F.downloadsFor(level).filter((l) => force || F.isStale(mtime(listFile(l)))).map((l) => download(l.url, listFile(l), F.looksLikeList));
  if (level !== 'off' && !fs.existsSync(scriptletsFile())) jobs.push(download(SCRIPTLETS.url, scriptletsFile(), (t) => sha256(t) === SCRIPTLETS.sha256));
  const done = await Promise.allSettled(jobs);
  const failed = done.filter((d) => d.status === 'rejected');
  failed.forEach((d) => console.warn('block list:', d.reason && d.reason.message));
  return { changed: failed.length < jobs.length, failed: failed.length };
}

function sources(level) {
  const files = {};
  for (const l of [...F.LEVELS[level], F.POPUPS]) if (mtime(listFile(l))) files[l.id] = listFile(l);
  const resources = fs.existsSync(scriptletsFile()) ? scriptletsFile() : null;
  // The engine's own version counts: a build made by another one can't be read back.
  const key = sha256(JSON.stringify([level, Object.entries(files).map(([id, f]) => [id, mtime(f)]), resources, FiltersEngine.name, require('@ghostery/adblocker/package.json').version, 1]));
  return { files, resources, key };
}

function use(built, meta) {
  engine = FiltersEngine.deserialize(built.engine);
  popups = FiltersEngine.deserialize(built.popups);
  setStatus({ state: 'on', ...meta });
}

// Makes the engine for a level, from the last build when no list changed since.
async function apply(level) {
  const mine = ++building;
  if (level === 'off') { engine = popups = null; setStatus({ state: 'off', rules: 0, lists: 0, updatedAt: null }); return; }
  const { files, resources, key } = sources(level);
  const built = { engine: path.join(dir, `engine-${level}.bin`), popups: path.join(dir, `popups-${level}.bin`), meta: path.join(dir, `engine-${level}.json`) };
  try {
    const meta = JSON.parse(fs.readFileSync(built.meta, 'utf8'));
    if (meta.key === key) { use({ engine: fs.readFileSync(built.engine), popups: fs.readFileSync(built.popups) }, { rules: meta.rules, lists: meta.lists, updatedAt: meta.updatedAt }); return; }
  } catch { /* no build yet, or one that can't be read */ }
  const r = await new Promise((resolve, reject) => {
    const w = new Worker(path.join(__dirname, 'adblock-build.js'), { workerData: { level, files, resources } });
    w.once('message', resolve); w.once('error', reject);
    w.once('exit', (code) => reject(new Error(`the build stopped (${code})`)));
  });
  if (mine !== building) return;
  const updatedAt = Math.max(0, ...F.downloadsFor(level).map((l) => mtime(listFile(l)))) || null;
  const meta = { rules: r.rules, lists: F.LEVELS[level].filter((l) => files[l.id]).length, updatedAt };
  use(r, meta);
  fs.writeFileSync(built.engine, r.engine);
  fs.writeFileSync(built.popups, r.popups);
  fs.writeFileSync(built.meta, JSON.stringify({ key, ...meta })); // last: it vouches for the other two
}

const level = () => F.levelOf(settings().adBlock);

// Blocks with what is on the disk at once, then with today's lists.
async function update(force = false) {
  const l = level();
  try { await apply(l); } catch (e) { console.error('ad blocking:', e); setStatus({ state: 'error' }); }
  if (l === 'off') return;
  const r = await refresh(l, force);
  if (r.changed && level() === l) try { await apply(l); } catch (e) { console.error('ad blocking:', e); setStatus({ state: 'error' }); }
}

function start(options) {
  ({ dir, bundledDir, settings } = options);
  notify = options.changed;
  fs.mkdirSync(dir, { recursive: true });
  ipcMain.on('cra:adblock', (e, url) => { e.returnValue = pageRules(e, url); });
  ipcMain.handle('cra:adblock-dom', (e, url, classes, ids) => domRules(e, url, classes, ids));
  setInterval(() => update(), CHECK_EVERY);
  return update();
}

const paused = (url) => F.isPaused(settings().adBlockPaused, url);
const pageOf = (url) => { const hostname = new URL(url).hostname; return { url, hostname, domain: Request.fromRawDetails({ url, type: 'main_frame' }).domain }; };
// What pauses blocking is the site in the address bar, not the frame inside it.
const topOf = (e, url) => (e.senderFrame && e.senderFrame.parent ? e.sender.getURL() : url);

// The styles and scriptlets a page gets before its own scripts run (page-preload.js asks).
function pageRules(e, url) {
  try {
    if (!engine || paused(topOf(e, url))) return null;
    const { scripts, styles } = engine.getCosmeticsFilters({ ...pageOf(url), getRulesFromDOM: false });
    return { script: F.scriptletBundle(scripts), styles, watch: level() === 'strict' };
  } catch (err) { console.warn('ad blocking:', err.message); return null; }
}

// Rules for any site that name a class or an id, once the page turns out to have it.
function domRules(e, url, classes, ids) {
  try {
    if (!engine || paused(topOf(e, url))) return '';
    return engine.getCosmeticsFilters({ ...pageOf(url), classes, ids, getBaseRules: false, getInjectionRules: false, getExtendedRules: false, getRulesFromHostname: false }).styles;
  } catch { return ''; }
}

function attach(ses) {
  ses.webRequest.onBeforeRequest({ urls: ['http://*/*', 'https://*/*', 'ws://*/*', 'wss://*/*'] }, (d, callback) => {
    let answer = {};
    try {
      if (engine && d.resourceType !== 'mainFrame') {
        const top = (d.webContents && !d.webContents.isDestroyed() && d.webContents.getURL()) || d.referrer || '';
        if (!paused(top)) {
          const source = (d.frame && d.frame.url) || d.referrer || top;
          const r = engine.match(Request.fromRawDetails({ url: d.url, sourceUrl: /^https?:/.test(source) ? source : top, type: d.resourceType }));
          if (r.redirect) answer = { redirectURL: r.redirect.dataUrl };
          else if (r.match) answer = { cancel: true };
        }
      }
    } catch { /* a page on its way out: let the request go */ }
    callback(answer);
  });
}

// Whether a new tab a page asks for is an ad.
function blocksPopup(fromUrl, url) {
  if (!popups || !/^https?:/.test(url) || paused(fromUrl)) return false;
  return popups.match(Request.fromRawDetails({ url, sourceUrl: fromUrl, type: 'other' })).match;
}

module.exports = { start, update, attach, blocksPopup, status: () => ({ ...status, level: level() }) };
