'use strict';
// Which filter lists block ads, and what is taken from each. Same choice as the Mac app
// (docs/filter-lists.md): Standard rarely gets in a page's way, Strict adds the lists that catch
// more. Pure, so test/filter-lists.test.js runs it under Node; adblock.js downloads and applies them.

const vm = require('vm');

const HOUR = 3600 * 1000;
const MAX_AGE = 24 * HOUR;

const EASYLIST = { id: 'easylist', name: 'EasyList', url: 'https://easylist.to/easylist/easylist.txt' };
const UBLOCK = { id: 'ublock-filters', name: 'uBlock filters – Ads', url: 'https://ublockorigin.github.io/uAssetsCDN/filters/filters.min.txt' };
const QUICK_FIXES = { id: 'ublock-quick-fixes', name: 'uBlock filters – Quick fixes', url: 'https://ublockorigin.github.io/uAssets/filters/quick-fixes.txt' };
// These two ship with Cra (resources/blocklist), so blocking works from the first page, offline too.
const BUNDLED = [
  { id: 'adaway', name: 'AdAway', bundled: true, take: 'hosts' },
  { id: 'anudeep', name: "Anudeep's Blacklist", bundled: true, take: 'hosts' },
];

const LEVELS = {
  off: [],
  standard: [...BUNDLED, { ...UBLOCK, take: 'youtube' }, { ...QUICK_FIXES, take: 'youtube' }],
  strict: [...BUNDLED, EASYLIST, { id: 'easyprivacy', name: 'EasyPrivacy', url: 'https://easylist.to/easylist/easyprivacy.txt' }, UBLOCK, QUICK_FIXES,
    { id: 'adguard-base', name: 'AdGuard – Ads', url: 'https://filters.adtidy.org/extension/ublock/filters/2_without_easylist.txt' }],
};
// Both levels stop the ad tabs a click opens, with EasyList's $popup rules alone.
const POPUPS = EASYLIST;

const levelOf = (v) => (Object.hasOwn(LEVELS, v) ? v : 'standard');

// Every list a level downloads, each once.
function downloadsFor(level) {
  const l = levelOf(level);
  if (l === 'off') return [];
  const all = [...LEVELS[l].filter((x) => x.url), POPUPS];
  return all.filter((x, i) => all.findIndex((y) => y.id === x.id) === i);
}

const lines = (text) => String(text || '').split(/\r?\n/);

// "127.0.0.1 ads.example.org", or the domain alone: blocked as part of another site's page, so
// going to the domain itself still works.
function hostRules(text) {
  const out = [];
  for (const line of lines(text)) {
    const words = line.replace(/#.*/, '').trim().split(/\s+/);
    const host = (words.length > 1 ? words[1] : words[0]).toLowerCase();
    if (/^(?:[a-z0-9_-]+\.)+[a-z][a-z0-9-]+$/.test(host)) out.push(`||${host}^$third-party`);
  }
  return out;
}

// The rules written for YouTube's own sites, exceptions included.
const YOUTUBE = /^(?:(?:www|m|music|tv)\.)?(?:youtube(?:-nocookie|kids)?\.com)$/;
function youtubeRules(text) {
  return lines(text).filter((line) => {
    const cosmetic = /^([^#\s]+)#@?[?$%]*#/.exec(line);
    if (cosmetic) return cosmetic[1].split(',').some((d) => YOUTUBE.test(d));
    if (!line || line.startsWith('!')) return false;
    const domains = /[$,](?:domain|from)=([^,]+)/.exec(line);
    if (domains) return domains[1].split('|').some((d) => YOUTUBE.test(d));
    const host = /^(?:@@)?\|\|([a-z0-9.-]+)/.exec(line);
    return !!host && YOUTUBE.test(host[1]);
  });
}

// $popup rules, without the word: the engine has no pop-up type, so they get an engine of their
// own that is only asked about new tabs (adblock.js).
function popupRules(text) {
  const out = [];
  for (const line of lines(text)) {
    if (!line || line.startsWith('!') || /#@?[?$%]*#/.test(line)) continue;
    const at = line.lastIndexOf('$');
    if (at < 0) continue;
    const options = line.slice(at + 1).split(',');
    if (!options.includes('popup')) continue;
    // What else the rule applies to (scripts, frames) says nothing about a new tab.
    const kept = options.filter((o) => /^(~?third-party|~?3p|~?1p|~?first-party|domain=.*|from=.*|important|match-case)$/.test(o));
    out.push(line.slice(0, at) + (kept.length ? '$' + kept.join(',') : ''));
  }
  return out;
}

// The rules a level takes from the lists it has ({ id: text }).
function rulesFor(level, texts) {
  const out = [];
  for (const l of LEVELS[levelOf(level)]) {
    const text = texts[l.id];
    if (!text) continue;
    if (l.take === 'hosts') out.push(...hostRules(text));
    else if (l.take === 'youtube') out.push(...youtubeRules(text));
    else out.push(text);
  }
  return out.join('\n');
}

// A captive portal or an error page answers 200 with HTML; that never replaces a list.
const looksLikeList = (text) => typeof text === 'string' && text.length > 1000 && !/^\s*</.test(text);

const isStale = (downloadedAt, now = Date.now()) => !downloadedAt || now - downloadedAt >= MAX_AGE || downloadedAt > now;

const hostOf = (url) => { try { return new URL(url).hostname.replace(/^www\./, ''); } catch { return ''; } };

// Paused on example.com also means docs.example.com.
function isPaused(paused, url) {
  const h = hostOf(url);
  return !!h && (paused || []).some((p) => h === p || h.endsWith('.' + p));
}

function togglePause(paused, url) {
  const h = hostOf(url);
  if (!h) return paused || [];
  return isPaused(paused, url) ? paused.filter((p) => h !== p && !h.endsWith('.' + p)) : [...(paused || []), h];
}

// A page's scriptlets as one script. Each brings its own copy of the same helpers, so each gets a
// scope: side by side in the page they replaced each other's, and YouTube, which has 35, never
// loaded. But safeSelf(), the browser's own functions as they were before any scriptlet, is taken
// once for all of them, as in uBlock: with one each, every JSON.parse went through all the
// scriptlets before it, again at each one, and YouTube's video took 8 s to start instead of 2.
const compiles = (code) => { try { new vm.Script(code); return true; } catch { return false; } };
function scriptletBundle(scripts) {
  const share = "scriptletGlobals = craGlobals; if (typeof safeSelf === 'function') { if (craSafe) safeSelf.safe = craSafe; else craSafe = safeSelf(); }";
  // One that doesn't parse would take the others down with it.
  const own = scripts.map((code) => `try { (() => { ${share}\n${code}\n})(); } catch {}`).filter(compiles);
  return own.length ? `(() => { const craGlobals = {}; let scriptletGlobals, craSafe;\n${own.join('\n')}\n})();` : '';
}

module.exports = { scriptletBundle, LEVELS, POPUPS, levelOf, downloadsFor, hostRules, youtubeRules, popupRules, rulesFor, looksLikeList, isStale, isPaused, togglePause, hostOf };
