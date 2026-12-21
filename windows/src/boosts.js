'use strict';
// Boosts, as on the Mac (Packages/CraCore/Sources/CraCore/Boost.swift): per-site colours, font,
// zapped elements, CSS and JavaScript. Pure, so test/boosts.test.js runs it under Node.

const crypto = require('crypto');

const FONTS = [null, 'Georgia, serif', '"Segoe UI", system-ui, sans-serif', '"Cascadia Code", Consolas, monospace', '"Comic Sans MS", cursive'];

function hostOf(url) { try { return new URL(url).hostname.replace(/^www\./, ''); } catch { return ''; } }

function newBoost(url) {
  const host = hostOf(url);
  return {
    id: crypto.randomUUID(), host, name: host || 'Boost', enabled: true,
    hue: 0, invert: false, contrast: 1, brightness: 1, saturation: 1,
    font: 0, textScale: 1, textCase: 'none', zapped: [], css: '', js: '',
  };
}

// A boost for example.com also runs on www.example.com and docs.example.com.
function matches(boost, url) {
  const h = hostOf(url);
  if (!h || !boost.host) return false;
  const b = boost.host.replace(/^www\./, '').toLowerCase();
  return h === b || h.endsWith('.' + b);
}

function boostsFor(boosts, url) { return (boosts || []).filter((b) => b.enabled && matches(b, url)); }

// The CSS a boost adds: its filter (colours), font, text size and case, zapped elements, own CSS.
function cssFor(b) {
  const out = [];
  const f = [];
  if (b.invert) f.push('invert(1) hue-rotate(180deg)');
  if (b.hue) f.push(`hue-rotate(${Math.round(b.hue)}deg)`);
  if (b.contrast !== 1) f.push(`contrast(${b.contrast})`);
  if (b.brightness !== 1) f.push(`brightness(${b.brightness})`);
  if (b.saturation !== 1) f.push(`saturate(${b.saturation})`);
  if (f.length) {
    out.push(`html { filter: ${f.join(' ')} !important; }`);
    // Inverted pages keep their photos and videos the right way round.
    if (b.invert) out.push('img, video, picture, canvas, iframe, [style*="background-image"] { filter: invert(1) hue-rotate(180deg) !important; }');
  }
  const font = FONTS[b.font || 0];
  if (font) out.push(`body, body *:not(pre):not(code):not(kbd):not([class*="icon"]):not([class*="Icon"]) { font-family: ${font} !important; }`);
  if (b.textScale && b.textScale !== 1) out.push(`html { zoom: ${b.textScale}; }`);
  if (b.textCase && b.textCase !== 'none') out.push(`body { text-transform: ${b.textCase === 'upper' ? 'uppercase' : b.textCase === 'lower' ? 'lowercase' : 'capitalize'} !important; }`);
  for (const sel of b.zapped || []) out.push(`${sel} { display: none !important; }`);
  if (b.css && b.css.trim()) out.push(b.css);
  return out.join('\n');
}

// Runs in the page: highlights what's under the pointer, and resolves with a CSS selector for
// the element clicked (null on Escape). Used by the Boost editor's Zap button.
const ZAP_SCRIPT = `new Promise((resolve) => {
  const box = document.createElement('div');
  box.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;background:rgba(255,80,80,.25);outline:2px solid #ff5050;border-radius:3px;transition:all .05s';
  document.documentElement.appendChild(box);
  let cur = null;
  const sel = (el) => {
    if (el.id && /^[A-Za-z][\\w-]*$/.test(el.id)) return '#' + el.id;
    const parts = [];
    for (let e = el; e && e.nodeType === 1 && e !== document.body && parts.length < 5; e = e.parentElement) {
      if (e.id && /^[A-Za-z][\\w-]*$/.test(e.id)) { parts.unshift('#' + e.id); break; }
      let p = e.tagName.toLowerCase();
      const cls = [...e.classList].filter((c) => /^[A-Za-z][\\w-]*$/.test(c) && !/^(active|hover|focus|open|selected)$/.test(c)).slice(0, 2);
      if (cls.length) p += '.' + cls.join('.');
      const sibs = e.parentElement ? [...e.parentElement.children].filter((s) => s.tagName === e.tagName) : [];
      if (sibs.length > 1 && !cls.length) p += ':nth-of-type(' + (sibs.indexOf(e) + 1) + ')';
      parts.unshift(p);
    }
    return parts.join(' > ');
  };
  const move = (ev) => { cur = ev.target; const r = cur.getBoundingClientRect(); Object.assign(box.style, { left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' }); };
  const done = (v) => { document.removeEventListener('mousemove', move, true); document.removeEventListener('click', click, true); document.removeEventListener('keydown', key, true); box.remove(); resolve(v); };
  const click = (ev) => { ev.preventDefault(); ev.stopPropagation(); done(cur ? sel(cur) : null); };
  const key = (ev) => { if (ev.key === 'Escape') { ev.preventDefault(); done(null); } };
  document.addEventListener('mousemove', move, true);
  document.addEventListener('click', click, true);
  document.addEventListener('keydown', key, true);
})`;

module.exports = { FONTS, newBoost, matches, boostsFor, cssFor, hostOf, ZAP_SCRIPT };
