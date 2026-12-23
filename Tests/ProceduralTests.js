// Cra's procedural element hiding (resources/blocklist/procedural.js).
// Run by scripts/test.sh; filter-page-scripts.scenario locks the browser path.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../resources/blocklist/procedural.js'), 'utf8');

function matchesSimple(el, rawSelector) {
    const sel = rawSelector.trim();
    if (!sel) return false;
    if (sel.includes(',')) return sel.split(',').some(part => matchesSimple(el, part));
    if (sel === '*') return true;
    // Reject pseudo-classes or combinators this lightweight matcher doesn't implement unless handled below.
    if (sel.includes(' ')) {
        const parts = sel.split(/\s*>\s*|\s+/).filter(Boolean);
        if (!matchesSimple(el, parts[parts.length - 1])) return false;
        let cur = el.parentElement;
        for (let i = parts.length - 2; i >= 0; i--) {
            while (cur && !matchesSimple(cur, parts[i])) cur = cur.parentElement;
            if (!cur) return false;
            cur = cur.parentElement;
        }
        return true;
    }
    let rest = sel;
    const tagMatch = /^[a-zA-Z][a-zA-Z0-9-]*/.exec(rest);
    if (tagMatch) {
        if (el.tagName.toLowerCase() !== tagMatch[0].toLowerCase()) return false;
        rest = rest.slice(tagMatch[0].length);
    }
    while (rest.length) {
        if (rest[0] === '.') {
            const m = /^\.([a-zA-Z0-9_-]+)/.exec(rest);
            if (!m || !el.classList.contains(m[1])) return false;
            rest = rest.slice(m[0].length);
        } else if (rest[0] === '#') {
            const m = /^#([a-zA-Z0-9_-]+)/.exec(rest);
            if (!m || el.id !== m[1]) return false;
            rest = rest.slice(m[0].length);
        } else if (rest[0] === '[') {
            const m = /^\[([a-zA-Z0-9_-]+)(?:=(?:"([^"]*)"|'([^']*)'|([^\]]*)))?\]/.exec(rest);
            if (!m) return false;
            const val = el.getAttribute(m[1]);
            if (val === null) return false;
            const want = m[2] ?? m[3] ?? m[4];
            if (want !== undefined && val !== want) return false;
            rest = rest.slice(m[0].length);
        } else {
            throw new SyntaxError('Unsupported selector: ' + rawSelector);
        }
    }
    return true;
}

class FakeElement {
    constructor(tag, attrs = {}, text = '', computed = {}) {
        this.nodeType = 1;
        this.tagName = tag.toUpperCase();
        this.parentElement = null;
        this.children = [];
        this._attrs = new Map();
        this._text = text;
        this._computed = computed;
        this._classes = new Set();
        this.style = {
            _props: new Map(),
            cssText: '',
            setProperty(k, v) { this._props.set(k, v); },
        };
        this.classList = {
            add: (...names) => names.forEach(n => this._classes.add(n)),
            remove: (...names) => names.forEach(n => this._classes.delete(n)),
            contains: n => this._classes.has(n),
        };
        for (const [k, v] of Object.entries(attrs)) {
            if (k === 'class') String(v).split(/\s+/).filter(Boolean).forEach(n => this._classes.add(n));
            else this._attrs.set(k, String(v));
        }
    }
    get id() { return this._attrs.get('id') || ''; }
    get attributes() {
        const list = [];
        for (const [name, value] of this._attrs) list.push({ name, value });
        if (this._classes.size) list.push({ name: 'class', value: [...this._classes].join(' ') });
        return list;
    }
    get textContent() {
        if (!this.children.length) return this._text;
        return this._text + this.children.map(c => c.textContent).join('');
    }
    set textContent(v) { this._text = String(v); this.children = []; }
    append(...nodes) {
        for (const n of nodes) {
            if (n.parentElement) n.remove();
            n.parentElement = this;
            this.children.push(n);
        }
        return this;
    }
    remove() {
        if (!this.parentElement) return;
        const idx = this.parentElement.children.indexOf(this);
        if (idx >= 0) this.parentElement.children.splice(idx, 1);
        this.parentElement = null;
    }
    setAttribute(name, value) {
        if (name === 'class') { this._classes = new Set(String(value).split(/\s+/).filter(Boolean)); return; }
        this._attrs.set(name, String(value));
    }
    getAttribute(name) {
        if (name === 'class') return this._classes.size ? [...this._classes].join(' ') : null;
        return this._attrs.has(name) ? this._attrs.get(name) : null;
    }
    hasAttribute(name) { return this.getAttribute(name) !== null; }
    removeAttribute(name) {
        if (name === 'class') { this._classes.clear(); return; }
        this._attrs.delete(name);
    }
    matches(sel) { return matchesSimple(this, sel); }
    closest(sel) {
        for (let cur = this; cur; cur = cur.parentElement) if (cur.matches(sel)) return cur;
        return null;
    }
    contains(other) {
        for (let cur = other; cur; cur = cur.parentElement) if (cur === this) return true;
        return false;
    }
    querySelectorAll(rawSel) {
        const sel = rawSel.trim();
        const directOnly = sel.startsWith(':scope >');
        const cleaned = directOnly ? sel.slice(':scope >'.length).trim() : sel.replace(/^:scope\s+/, '');
        const out = [];
        if (directOnly) {
            for (const c of this.children) if (c.matches(cleaned)) out.push(c);
            return out;
        }
        const walk = node => {
            for (const c of node.children) {
                if (c.matches(cleaned)) out.push(c);
                walk(c);
            }
        };
        walk(this);
        return out;
    }
}

function createEnv(buildTree, { pathname = '/feed', search = '?tab=home' } = {}) {
    const html = new FakeElement('html');
    const body = new FakeElement('body');
    html.append(body);
    buildTree(body, (tag, attrs, text, computed) => new FakeElement(tag, attrs, text, computed));

    const stats = { qsaCalls: [], observers: [], timers: new Map(), nextTimerId: 1, clearedTimers: [] };

    class FakeMutationObserver {
        constructor(cb) {
            this.cb = cb;
            this.observed = [];
            this.disconnected = false;
            stats.observers.push(this);
        }
        observe(target, options) {
            this.disconnected = false;
            this.observed.push({ target, options });
        }
        disconnect() { this.disconnected = true; }
        trigger(records = []) { if (!this.disconnected) this.cb(records); }
    }

    class FakeCSSStyleSheet {
        replaceSync(css) { this.css = css; }
    }

    const docListeners = new Map();
    const doc = {
        documentElement: html,
        body,
        hidden: false,
        adoptedStyleSheets: [],
        addEventListener(name, fn) { docListeners.set(name, fn); },
        removeEventListener(name, fn) { if (docListeners.get(name) === fn) docListeners.delete(name); },
        dispatchVisibility() { const fn = docListeners.get('visibilitychange'); if (fn) fn(); },
        createDocumentFragment() {
            return {
                querySelector(sel) {
                    const probe = new FakeElement('div');
                    matchesSimple(probe, sel.replace(/^:scope\s*>\s*/, ''));
                    return null;
                },
            };
        },
        querySelectorAll(sel) {
            stats.qsaCalls.push(sel);
            const out = [];
            const walk = node => {
                if (node.matches(sel)) out.push(node);
                for (const c of node.children) walk(c);
            };
            walk(html);
            return out;
        },
    };

    const win = {
        document: doc,
        location: { pathname, search },
        MutationObserver: FakeMutationObserver,
        CSSStyleSheet: FakeCSSStyleSheet,
        getComputedStyle(el, pseudo) {
            const key = pseudo || 'normal';
            const map = (el._computed && el._computed[key]) || el._computed || {};
            return { getPropertyValue: prop => map[prop] || '' };
        },
        setTimeout(fn, delay) {
            const id = stats.nextTimerId++;
            stats.timers.set(id, { fn, delay });
            return id;
        },
        clearTimeout(id) {
            stats.clearedTimers.push(id);
            stats.timers.delete(id);
        },
    };

    const ctx = vm.createContext({ win, Date, Math, Set, Array, RegExp, Number, String });
    const runSelectors = selectors => vm.runInContext('(' + source + ')(' + JSON.stringify(selectors) + ', win)', ctx);
    const isHidden = el => {
        const attr = win.__craProcedural?.attr;
        return Boolean(attr && el.hasAttribute(attr));
    };
    return { win, doc, body, stats, runSelectors, isHidden };
}

test(':has() matches elements by procedural child and descendant predicates', () => {
    const env = createEnv((body, el) => {
        const adCard = el('article', { id: 'ad', class: 'post' });
        adCard.append(el('span', { class: 'badge' }, 'Promoted'));
        const okCard = el('article', { id: 'ok', class: 'post' });
        okCard.append(el('span', { class: 'badge' }, 'Organic'));
        const nestedAd = el('article', { id: 'nested', class: 'post' });
        const wrap = el('div');
        wrap.append(el('span', { class: 'badge' }, 'Promoted'));
        nestedAd.append(wrap);
        body.append(adCard, okCard, nestedAd);
    });

    const count = env.runSelectors(['article.post:has(> span.badge:has-text(Promoted))']);
    assert.equal(count, 1);
    assert.equal(env.isHidden(env.body.children[0]), true);
    assert.equal(env.isHidden(env.body.children[1]), false);
    assert.equal(env.isHidden(env.body.children[2]), false);

    const descCount = env.runSelectors(['article.post:has(span.badge:has-text(Promoted))']);
    assert.equal(descCount, 2);
    assert.equal(env.isHidden(env.body.children[0]), true);
    assert.equal(env.isHidden(env.body.children[1]), false);
    assert.equal(env.isHidden(env.body.children[2]), true);
});

test(':not(:has-text(...)) evaluates directly on candidate nodes without querying the whole document', () => {
    const env = createEnv((body, el) => {
        body.append(
            el('div', { id: 'a', class: 'item' }, 'Keep this post'),
            el('div', { id: 'b', class: 'item' }, 'Sponsored offer'),
            el('div', { id: 'c', class: 'item keep-class' }, 'Keep special'),
            el('section', { id: 'unrelated' }, 'Keep unrelated')
        );
    });

    env.stats.qsaCalls.length = 0;
    const count = env.runSelectors(['div.item:not(:has-text(Keep))']);
    assert.equal(count, 1);
    assert.equal(env.isHidden(env.body.children[0]), false);
    assert.equal(env.isHidden(env.body.children[1]), true);
    assert.equal(env.isHidden(env.body.children[2]), false);
    // Direct :not() must not fall back to doc.querySelectorAll('*').
    assert.deepEqual(env.stats.qsaCalls, ['div.item']);

    // Direct :not() with a non-* inner base selector filters candidate nodes via matches().
    env.stats.qsaCalls.length = 0;
    const count2 = env.runSelectors(['div.item:not(div.keep-class:has-text(Keep))']);
    assert.equal(count2, 2);
    assert.equal(env.isHidden(env.body.children[0]), true);
    assert.equal(env.isHidden(env.body.children[1]), true);
    assert.equal(env.isHidden(env.body.children[2]), false);
    assert.deepEqual(env.stats.qsaCalls, ['div.item']);
});

test(':not(a:upward(1)) uses full run() when inner contains upward', () => {
    const env = createEnv((body, el) => {
        const withLink = el('div', { id: 'with-link', class: 'card' });
        withLink.append(el('a', { href: '/story' }, 'Read'));
        const withoutLink = el('div', { id: 'no-link', class: 'card' });
        withoutLink.append(el('span', {}, 'Ad only'));
        body.append(withLink, withoutLink);
    });

    const count = env.runSelectors(['div.card:not(a:upward(1))']);
    assert.equal(count, 1);
    assert.equal(env.isHidden(env.body.children[0]), false);
    assert.equal(env.isHidden(env.body.children[1]), true);
});

test('/regex/gi flags are stripped so pre-compiled patterns stay stateless across elements and passes', () => {
    const env = createEnv((body, el) => {
        for (let i = 0; i < 6; i++) {
            body.append(el('div', { class: 'slot', 'data-kind': 'PROMO' }, 'Sponsored #' + i));
        }
    });

    const selectors = [
        'div.slot:has-text(/sponsored/gi)',
        'div.slot:matches-attr(data-kind=/^promo$/gi)',
    ];
    // Run across 6 matching nodes and re-run via observer timer: a stateful /g regex would alternate true/false.
    assert.equal(env.runSelectors(selectors), 12);
    for (const child of env.body.children) assert.equal(env.isHidden(child), true);

    env.stats.observers[0].trigger();
    const timer = [...env.stats.timers.values()][0];
    assert.ok(timer);
    timer.fn();
    assert.equal(env.win.__craProcedural.count, 12);
    for (const child of env.body.children) assert.equal(env.isHidden(child), true);
});

test('pre-compiled matches-css, matches-path, min-text-length and upward operators work accurately', () => {
    const env = createEnv((body, el) => {
        const wrap = el('section', { class: 'wrap' });
        const inner = el('div', { class: 'banner' }, 'Buy now limited deal', {
            normal: { 'background-color': 'rgb(255, 0, 0)' },
            '::before': { content: '"Ad"' },
        });
        wrap.append(inner);
        const short = el('div', { class: 'banner' }, 'Hi', {
            normal: { 'background-color': 'rgb(0, 0, 0)' },
        });
        body.append(wrap, short);
    }, { pathname: '/news/today', search: '?src=home' });

    const count = env.runSelectors([
        'div.banner:matches-path(/\\/news\\//gi):min-text-length(10):matches-css(background-color: /255, 0, 0/g):matches-css-before(content: /Ad/gi):upward(1)',
    ]);
    assert.equal(count, 1);
    assert.equal(env.isHidden(env.body.children[0]), true);
    assert.equal(env.isHidden(env.body.children[1]), false);
});

// #2490, with Tests/Scenarios/filter-path-rules.scenario (locked)
test('a rule that starts with :matches-path() asks the document once and hides the same elements', () => {
    let link, other, elementQueries = 0;
    const env = createEnv((body, el) => {
        const main = el('div', { role: 'main' });
        const card = el('section', { class: 'card' });
        link = el('a', { class: 'ad' }, 'Sponsored');
        other = el('a', { class: 'ad' }, 'Story');
        card.append(link);
        main.append(card, other);
        body.append(main);
        for (const node of [body, main, card, link, other]) {
            const all = node.querySelectorAll;
            node.querySelectorAll = function (sel) { elementQueries++; return all.call(this, sel); };
        }
    }, { pathname: '/search/', search: '?q=x' });

    env.stats.qsaCalls.length = 0;
    assert.equal(env.runSelectors([':matches-path(/search/) div[role="main"] a.ad:has-text(Sponsored)']), 1);
    assert.equal(env.isHidden(link), true);
    assert.equal(env.isHidden(other), false);
    assert.deepEqual(env.stats.qsaCalls, ['div[role="main"] a.ad']);
    assert.equal(elementQueries, 0);

    // Operators after the selector still work, here its card.
    assert.equal(env.runSelectors([':matches-path(/search/) div[role="main"] a.ad:has-text(Sponsored):upward(.card)']), 1);
    assert.equal(env.isHidden(link.parentElement), true);
    assert.equal(env.isHidden(link), false);
});

test('a rule for another path asks the page nothing', () => {
    const env = createEnv((body, el) => body.append(el('a', { class: 'ad' }, 'Sponsored')), { pathname: '/feed' });
    assert.equal(env.runSelectors([
        ':matches-path(/marketplace) a.ad', 'a.ad:matches-path(/marketplace)', ':matches-path(/marketplace):has-text(Sponsored)',
    ]), 0);
    assert.deepEqual(env.stats.qsaCalls, []);
    assert.equal(env.isHidden(env.body.children[0]), false);
});

test(':matches-path() before other operators, a child selector, and inside :has() and :not()', () => {
    const build = (body, el) => {
        const card = el('div', { class: 'card' });
        card.append(el('span', { class: 'ad' }, 'Sponsored'));
        body.append(card);
    };
    const hidden = (rule, pathname) => {
        const env = createEnv(build, { pathname });
        env.runSelectors([rule]);
        const card = env.body.children[0];
        return [env.isHidden(card), env.isHidden(card.children[0])];
    };
    assert.deepEqual(hidden(':matches-path(/search) > span.ad', '/search'), [false, true]);
    assert.deepEqual(hidden(':matches-path(/search):matches-attr(class=ad)', '/search'), [false, true]);
    assert.deepEqual(hidden('div.card:has(:matches-path(/search) span.ad)', '/search'), [true, false]);
    assert.deepEqual(hidden('div.card:has(:matches-path(/search) span.ad)', '/feed'), [false, false]);
    assert.deepEqual(hidden('div.card:not(:matches-path(/search))', '/search'), [false, false]);
    assert.deepEqual(hidden('div.card:not(:matches-path(/search))', '/feed'), [true, false]);
    assert.deepEqual(hidden('span.ad:not(:matches-path(/search) span.ad)', '/search'), [false, false]);
    assert.deepEqual(hidden('span.ad:not(:matches-path(/search) span.ad)', '/feed'), [false, true]);
});

test('empty selectors disconnect the observer, clear pending timers, unhide elements, and re-attach when resumed', () => {
    const env = createEnv((body, el) => {
        body.append(el('div', { class: 'ad' }, 'Sponsored'));
    });

    assert.equal(env.runSelectors(['div.ad:has-text(Sponsored)']), 1);
    assert.equal(env.isHidden(env.body.children[0]), true);
    assert.equal(env.stats.observers.length, 1);
    assert.equal(env.stats.observers[0].disconnected, false);

    // Queue a pending debounce timer, then clear selectors (site paused / lists removed).
    env.stats.observers[0].trigger();
    assert.equal(env.stats.timers.size, 1);

    assert.equal(env.runSelectors([]), 0);
    assert.equal(env.isHidden(env.body.children[0]), false);
    assert.equal(env.stats.observers[0].disconnected, true);
    assert.equal(env.win.__craProcedural.observer, null);
    assert.equal(env.win.__craProcedural.timer, 0);
    assert.equal(env.stats.timers.size, 0);
    assert.equal(env.stats.clearedTimers.length, 1);

    // Resuming with non-empty selectors re-attaches a fresh observer and hides again.
    assert.equal(env.runSelectors(['div.ad:has-text(Sponsored)']), 1);
    assert.equal(env.isHidden(env.body.children[0]), true);
    assert.equal(env.stats.observers.length, 2);
    assert.equal(env.stats.observers[1].disconnected, false);
});

test('repeated passes over 400 elements stay fast with pre-compiled operators', () => {
    const env = createEnv((body, el) => {
        for (let i = 0; i < 400; i++) {
            const card = el('article', { class: 'card', 'data-slot': i % 10 === 0 ? 'ad' : 'post' });
            card.append(el('span', { class: 'label' }, i % 10 === 0 ? 'Sponsored' : 'Story ' + i));
            body.append(card);
        }
    });

    const selectors = [
        'article.card:has(> span.label:has-text(/sponsored/gi))',
        'article.card:matches-attr(data-slot=/^ad$/gi):not(:has-text(Exempt))',
    ];
    assert.equal(env.runSelectors(selectors), 80);

    const t0 = performance.now();
    for (let pass = 0; pass < 50; pass++) {
        env.stats.observers[0].trigger();
        const timer = [...env.stats.timers.values()][0];
        env.stats.timers.clear();
        timer.fn();
    }
    const elapsedMs = performance.now() - t0;
    assert.equal(env.win.__craProcedural.count, 80);
    assert.ok(elapsedMs < 2000, `50 passes took ${elapsedMs.toFixed(1)} ms`);
});

test('visibilitychange pauses observer and timers while hidden and catches up on return', () => {
    const env = createEnv((body, el) => {
        body.append(el('div', { class: 'ad' }, 'Sponsored'));
    });

    assert.equal(env.runSelectors(['div.ad:has-text(Sponsored)']), 1);
    assert.equal(env.stats.observers[0].disconnected, false);

    // Queue a timer, then hide the document: timer is cancelled and observer disconnected.
    env.stats.observers[0].trigger();
    assert.equal(env.stats.timers.size, 1);
    env.win.document.hidden = true;
    env.win.document.dispatchVisibility();
    assert.equal(env.stats.observers[0].disconnected, true);
    assert.equal(env.stats.timers.size, 0);

    // New ad inserted while hidden is not processed until the tab becomes visible.
    const lateAd = new FakeElement('div', { class: 'ad' }, 'Sponsored');
    env.body.append(lateAd);
    env.stats.observers[0].trigger();
    assert.equal(env.stats.timers.size, 0);
    assert.equal(env.isHidden(lateAd), false);

    // Returning to visible hides the ad immediately and reconnects the observer.
    env.win.document.hidden = false;
    env.win.document.dispatchVisibility();
    assert.equal(env.isHidden(lateAd), true);
    assert.equal(env.stats.observers[0].disconnected, false);
});
