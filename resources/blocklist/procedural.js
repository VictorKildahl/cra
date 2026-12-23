// Cra's procedural element hiding (#845). Copyright Cra contributors, MIT License (written for Cra; the operator
// names are the filter lists' syntax).
//
// Runs in Cra's isolated world on a page. Cra calls it with the selectors of the lists in use for the page's host
// (CraCore ProceduralTable): uBlock Origin's procedural operators (:has-text, :upward, :xpath, :matches-css,
// :min-text-length, :matches-attr, :matches-path, :remove, :remove-attr, :remove-class, :style), AdGuard's and
// Adblock Plus's names for them (:contains, :-abp-contains, :-abp-has, :if, :if-not, :nth-ancestor), and selectors
// too complex for Cra's stylesheet. What they select is hidden (or removed, or restyled), again as the page changes.
// A second call on the same document replaces the selectors.
(function craProcedural(selectors, scope) {
    'use strict';
    const win = scope;
    const doc = win.document;
    if (!doc) return 0;
    const state = win.__craProcedural || (win.__craProcedural = { tasks: [], hidden: new Set(), timer: 0, observer: null });

    const proceduralOps = new Set(['has-text', 'contains', '-abp-contains', 'has', '-abp-has', 'if', 'if-not', 'not',
        'upward', 'nth-ancestor', 'xpath', 'matches-css', 'matches-css-before', 'matches-css-after', 'min-text-length',
        'matches-attr', 'matches-path', 'remove', 'remove-attr', 'remove-class', 'watch-attr', 'style']);
    const actions = new Set(['remove', 'remove-attr', 'remove-class', 'style']);

    function textPattern(arg) {
        const t = String(arg).trim().replace(/^(['"])(.*)\1$/s, '$2');
        const m = /^\/(.+)\/([gimsu]*)$/s.exec(t);
        if (m) { try { return new RegExp(m[1], m[2].replace(/g/g, '')); } catch (_) { return /(?!)/; } }
        return { test: s => String(s).includes(t) };
    }

    function compileOp(op, arg) {
        switch (op) {
            case 'has-text': case 'contains': case '-abp-contains':
            case 'matches-path':
                return [op, textPattern(arg)];
            case 'has': case '-abp-has': case 'if':
                return [op, compile(arg)];
            case 'not': case 'if-not': {
                const inner = compile(arg);
                const direct = !inner.ops.some(o => o[0] === 'css' || o[0] === 'upward' || o[0] === 'nth-ancestor' || o[0] === 'xpath');
                return [op, { inner, direct }];
            }
            case 'upward': case 'nth-ancestor':
                return [op, { n: Number(arg), selector: arg }];
            case 'matches-css': case 'matches-css-before': case 'matches-css-after': {
                const colon = arg.indexOf(':');
                if (colon < 0) return [op, null];
                return [op, {
                    prop: arg.slice(0, colon).trim(),
                    pattern: textPattern(arg.slice(colon + 1).trim()),
                    pseudo: op === 'matches-css-before' ? '::before' : op === 'matches-css-after' ? '::after' : null,
                }];
            }
            case 'min-text-length':
                return [op, Number(arg) || 0];
            case 'matches-attr': {
                const m = /^\s*("[^"]*"|'[^']*'|\/[^=]*\/|[^=]+)\s*(?:=\s*(.*))?$/s.exec(arg);
                if (!m) return [op, null];
                return [op, { name: textPattern(m[1]), value: m[2] != null ? textPattern(m[2]) : null }];
            }
            default:
                return [op, arg];
        }
    }

    // `div.a:has-text(Ad):upward(2) > span` → {base: 'div.a', paths: [], ops: [['has-text', pattern], ['upward', {n: 2, ...}], ['css', '> span']]}.
    // Leading path conditions go in `paths`, answered before anything is queried, and a selector right after them is
    // the base: `:matches-path(/search) div a` asks the document for `div a` once, not every element for it (#2490).
    function compile(text) {
        let s = text.trim();
        if (s.startsWith('#?#')) s = s.slice(3);
        const ops = [], paths = [];
        let base = '', implied = false;
        let i = 0, plain = '';
        const flushPlain = () => {
            if (!plain.trim()) { plain = ''; return; }
            if (!ops.length && base === '') base = plain.trim(); else ops.push(['css', plain.trim()]);
            plain = '';
        };
        while (i < s.length) {
            const c = s[i];
            if (c === '"' || c === "'") {
                const end = s.indexOf(c, i + 1);
                plain += s.slice(i, end < 0 ? s.length : end + 1);
                i = end < 0 ? s.length : end + 1;
                continue;
            }
            if (c === '[') {
                let depth = 0, j = i;
                for (; j < s.length; j++) { if (s[j] === '[') depth++; else if (s[j] === ']' && --depth === 0) break; }
                plain += s.slice(i, j + 1);
                i = j + 1;
                continue;
            }
            if (c === ':') {
                const m = /^:(-?[a-z][a-z-]*)\(/.exec(s.slice(i));
                if (m && proceduralOps.has(m[1]) && !(m[1] === 'has' || m[1] === 'not') || m && (m[1] === 'has' || m[1] === 'not') && needsProcedural(argAt(s, i + m[0].length - 1))) {
                    const open = i + m[0].length - 1;
                    const arg = argAt(s, open);
                    flushPlain();
                    if (!ops.length && base === '') { base = '*'; implied = true; }
                    ops.push(compileOp(m[1], arg));
                    i = open + arg.length + 2;
                    continue;
                }
            }
            plain += c;
            i++;
        }
        flushPlain();
        while (ops.length && ops[0][0] === 'matches-path') paths.push(ops.shift()[1]);
        if (implied && paths.length && ops.length && ops[0][0] === 'css' && !/^[>+~]/.test(ops[0][1])) base = ops.shift()[1];
        return { base: base || '*', paths, ops };
    }
    // The text between the parenthesis at `open` and its match.
    function argAt(s, open) {
        let depth = 0, quote = '';
        for (let j = open; j < s.length; j++) {
            const c = s[j];
            if (quote) { if (c === '\\') j++; else if (c === quote) quote = ''; continue; }
            if (c === '"' || c === "'") { quote = c; continue; }
            if (c === '(') depth++;
            else if (c === ')' && --depth === 0) return s.slice(open + 1, j);
        }
        return s.slice(open + 1);
    }
    function needsProcedural(arg) {
        for (const op of proceduralOps) if (arg.includes(':' + op + '(') && op !== 'has' && op !== 'not') return true;
        try { doc.createDocumentFragment().querySelector(arg.startsWith('>') ? ':scope ' + arg : arg); return false; } catch (_) { return true; }
    }

    function query(root, css) {
        try {
            if (root === doc) return Array.from(doc.querySelectorAll(css));
            const rel = /^[>+~]/.test(css) ? ':scope ' + css : css;
            if (/^[+~]/.test(css)) return Array.from(root.parentElement ? root.parentElement.querySelectorAll(':scope > *') : []).filter(e => e.matches(css.replace(/^[+~]\s*/, '')) && root.compareDocumentPosition(e) & 4);
            return Array.from(root.querySelectorAll(rel));
        } catch (_) { return []; }
    }

    function matchesSafe(el, css) {
        try { return el.matches(css); } catch (_) { return false; }
    }

    function onPath(pattern) { return pattern.test(win.location.pathname + win.location.search); }

    function applyOps(ops, nodes, base) {
        let action = null;
        for (const [op, arg] of ops) {
            if (!nodes.length) break;
            switch (op) {
                case 'css': nodes = unique(nodes.flatMap(n => query(n, arg))); break;
                case 'has-text': case 'contains': case '-abp-contains':
                    nodes = nodes.filter(n => arg.test(n.textContent || ''));
                    break;
                case 'has': case '-abp-has': case 'if':
                    nodes = nodes.filter(n => within(n, arg));
                    break;
                case 'not': case 'if-not': {
                    const { inner, direct } = arg;
                    if (!inner.paths.every(onPath)) break;
                    if (direct) {
                        const matched = inner.base === '*' ? nodes : nodes.filter(n => matchesSafe(n, inner.base));
                        if (matched.length) {
                            const out = new Set(applyOps(inner.ops, matched, inner.base).nodes);
                            if (out.size) nodes = nodes.filter(n => !out.has(n));
                        }
                    } else {
                        const out = new Set(run(inner).nodes);
                        if (out.size) nodes = nodes.filter(n => !out.has(n));
                    }
                    break;
                }
                case 'upward': case 'nth-ancestor': {
                    const { n, selector } = arg;
                    nodes = unique(nodes.map(node => {
                        if (n > 0 && n < 256) { let p = node; for (let k = 0; k < n && p; k++) p = p.parentElement; return p; }
                        try { return node.parentElement && node.parentElement.closest(selector); } catch (_) { return null; }
                    }).filter(Boolean));
                    break;
                }
                case 'xpath': {
                    const out = [];
                    for (const n of nodes) {
                        try {
                            const r = doc.evaluate(arg, n === doc.documentElement && base === '*' ? doc : n, null, 7, null);
                            for (let k = 0; k < r.snapshotLength; k++) { const e = r.snapshotItem(k); if (e && e.nodeType === 1) out.push(e); }
                        } catch (_) {}
                        if (base === '*') break;
                    }
                    nodes = unique(out);
                    break;
                }
                case 'matches-css': case 'matches-css-before': case 'matches-css-after': {
                    if (!arg) { nodes = []; break; }
                    const { prop, pattern, pseudo } = arg;
                    nodes = nodes.filter(n => { try { return pattern.test(win.getComputedStyle(n, pseudo).getPropertyValue(prop)); } catch (_) { return false; } });
                    break;
                }
                case 'min-text-length':
                    nodes = nodes.filter(e => (e.textContent || '').length >= arg);
                    break;
                case 'matches-attr': {
                    if (!arg) { nodes = []; break; }
                    const { name, value } = arg;
                    nodes = nodes.filter(e => Array.from(e.attributes).some(a => name.test(a.name) && (!value || value.test(a.value))));
                    break;
                }
                case 'matches-path':
                    if (!onPath(arg)) nodes = [];
                    break;
                case 'watch-attr': break;
                default:
                    if (actions.has(op)) action = [op, arg];
            }
        }
        return { nodes, action };
    }

    // The elements a compiled selector selects, and the action its last operator asks for.
    function run(c, root) {
        if (!c.paths.every(onPath)) return { nodes: [], action: null };
        return applyOps(c.ops, query(root || doc, c.base), c.base);
    }
    // Whether `inner` selects anything under `node` (`> x` its children, `x` its descendants).
    function within(node, inner) {
        return run(inner, node).nodes.some(e => e !== node && node.contains(e));
    }
    function unique(list) { return Array.from(new Set(list)); }

    const attr = state.attr || (state.attr = 'cra-h' + Math.random().toString(36).slice(2, 10));
    if (!state.sheet) {
        try {
            state.sheet = new win.CSSStyleSheet();
            state.sheet.replaceSync('[' + attr + ']{display:none!important}');
            doc.adoptedStyleSheets = [...doc.adoptedStyleSheets, state.sheet];
        } catch (_) { state.sheet = null; }
    }

    function hide(el) {
        if (state.sheet) el.setAttribute(attr, '');
        else el.style.setProperty('display', 'none', 'important');
        state.hidden.add(el);
    }

    function pass() {
        const keep = new Set();
        let n = 0;
        for (const task of state.tasks) {
            let result;
            try { result = run(task); } catch (_) { continue; }
            for (const el of result.nodes) {
                if (!el || el.nodeType !== 1 || el === doc.documentElement || el === doc.body) continue;
                const a = result.action;
                if (!a) { hide(el); keep.add(el); n++; }
                else if (a[0] === 'remove') { el.remove(); n++; }
                else if (a[0] === 'remove-attr') { for (const name of a[1].split('|')) el.removeAttribute(name.trim()); n++; }
                else if (a[0] === 'remove-class') { for (const name of a[1].split('|')) el.classList.remove(name.trim()); n++; }
                else if (a[0] === 'style') { el.style.cssText += ';' + a[1].replace(/;?\s*$/, '').split(';').map(d => d.includes('!important') ? d : d + ' !important').join(';'); n++; }
            }
        }
        // What a changed rule no longer selects comes back.
        for (const el of state.hidden) if (!keep.has(el)) { el.removeAttribute(attr); state.hidden.delete(el); }
        state.count = n;
        return n;
    }

    state.tasks = (selectors || []).map(s => { try { return compile(s); } catch (_) { return null; } }).filter(Boolean);
    function pauseObserver() {
        if (state.observer) state.observer.disconnect();
        if (state.timer) { if (win.clearTimeout) win.clearTimeout(state.timer); state.timer = 0; }
    }
    function resumeObserver() {
        if (!state.observer || !state.tasks.length || doc.hidden) return;
        state.observer.observe(doc, { childList: true, subtree: true, characterData: true });
    }
    if (!state.tasks.length) {
        pauseObserver();
        state.observer = null;
        if (state.onVisibility && doc.removeEventListener) {
            doc.removeEventListener('visibilitychange', state.onVisibility);
            state.onVisibility = null;
        }
    } else {
        if (!state.observer && win.MutationObserver) {
            state.observer = new win.MutationObserver(() => {
                if (doc.hidden || state.timer) return;
                state.timer = win.setTimeout(() => {
                    state.timer = 0;
                    if (doc.hidden) return;
                    const t0 = Date.now();
                    pass();
                    // A page that changes all the time doesn't get a pass on every change.
                    state.delay = Date.now() - t0 > 30 ? 500 : 100;
                }, state.delay || 100);
            });
            resumeObserver();
        }
        if (!state.onVisibility && doc.addEventListener) {
            state.onVisibility = () => {
                if (doc.hidden) { pauseObserver(); return; }
                if (!state.tasks.length) return;
                pass();
                resumeObserver();
            };
            doc.addEventListener('visibilitychange', state.onVisibility);
        }
    }
    return pass();
})
