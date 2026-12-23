// Cra's page-recovery script (resources/blocklist/page-recovery.js), typed-input sleep probe
// (PageScript.swift + BrowserManager.swift) and video watch across a hidden page (PageScript.swift).
// Run by scripts/test.sh; filter-dialog-reuse and tab-sleep-probe scenarios lock the browser paths.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const recoverySource = fs.readFileSync(path.join(__dirname, '../resources/blocklist/page-recovery.js'), 'utf8');
const pageScriptSwift = fs.readFileSync(path.join(__dirname, '../Sources/Cra/Services/PageScript.swift'), 'utf8');
const browserManagerSwift = fs.readFileSync(path.join(__dirname, '../Sources/Cra/Services/BrowserManager.swift'), 'utf8');

const Node = { ELEMENT_NODE: 1, TEXT_NODE: 3 };
const NodeFilter = {
    SHOW_ELEMENT: 1,
    SHOW_TEXT: 4,
    FILTER_ACCEPT: 1,
    FILTER_REJECT: 2,
    FILTER_SKIP: 3,
};

function matchesSelector(el, rawSelector) {
    const sel = rawSelector.trim();
    if (!sel) return false;
    if (sel.includes(',')) return sel.split(',').some(part => matchesSelector(el, part));
    if (sel === '*') return true;
    let rest = sel;
    const tagMatch = /^[a-zA-Z][a-zA-Z0-9-]*/.exec(rest);
    if (tagMatch) {
        if (el.tagName.toLowerCase() !== tagMatch[0].toLowerCase()) return false;
        rest = rest.slice(tagMatch[0].length);
    }
    while (rest.length) {
        if (rest.startsWith(':modal')) {
            if (!el._modal) return false;
            rest = rest.slice(':modal'.length);
        } else if (rest[0] === '.') {
            const m = /^\.([a-zA-Z0-9_-]+)/.exec(rest);
            if (!m || !el.classList.contains(m[1])) return false;
            rest = rest.slice(m[0].length);
        } else if (rest[0] === '#') {
            const m = /^#([a-zA-Z0-9_-]+)/.exec(rest);
            if (!m || el.id !== m[1]) return false;
            rest = rest.slice(m[0].length);
        } else if (rest[0] === '[') {
            const m = /^\[([a-zA-Z0-9_-]+)(?:(\*?=)(?:"([^"]*)"|'([^']*)'|([^\]]*))\s*(i)?)?\]/.exec(rest);
            if (!m) return false;
            const val = el.getAttribute(m[1]);
            if (val === null) return false;
            if (m[2]) {
                let want = m[3] ?? m[4] ?? m[5] ?? '';
                let actual = val;
                if (m[6]) { want = want.toLowerCase(); actual = actual.toLowerCase(); }
                if (m[2] === '*=' ? !actual.includes(want) : actual !== want) return false;
            }
            rest = rest.slice(m[0].length);
        } else {
            return false;
        }
    }
    return true;
}

class FakeText {
    constructor(data) {
        this.nodeType = Node.TEXT_NODE;
        this.data = String(data);
        this.parentElement = null;
    }
    get length() { return this.data.length; }
    get textContent() { return this.data; }
    get isConnected() { return Boolean(this.parentElement && this.parentElement.isConnected); }
    contains(other) { return other === this; }
}

class FakeElement {
    constructor(tag, attrs = {}, opts = {}) {
        this.nodeType = Node.ELEMENT_NODE;
        this.tagName = tag.toUpperCase();
        this.parentElement = null;
        this.childNodes = [];
        this._attrs = new Map();
        this._classes = new Set();
        this._modal = Boolean(opts.modal);
        this.open = Boolean(opts.open);
        this._style = { display: opts.display ?? 'block', position: opts.position ?? 'static', overflowY: opts.overflowY ?? '' };
        this._rects = opts.rects ?? [{}];
        this._doc = null;
        this.style = {
            get overflowY() { return this._el._style.overflowY; },
            set overflowY(v) { this._el._style.overflowY = v; },
            _el: this,
        };
        this.classList = {
            add: (...names) => names.forEach(n => this._classes.add(n)),
            remove: (...names) => names.forEach(n => this._classes.delete(n)),
            contains: n => this._classes.has(n),
        };
        for (const [k, v] of Object.entries(attrs)) this.setAttribute(k, v);
    }
    get id() { return this._attrs.get('id') || ''; }
    get children() { return this.childNodes.filter(n => n.nodeType === Node.ELEMENT_NODE); }
    get childElementCount() { return this.children.length; }
    get firstChild() { return this.childNodes[0] || null; }
    get isConnected() {
        for (let cur = this; cur; cur = cur.parentElement) if (cur._isRoot) return true;
        return false;
    }
    get textContent() { return this.childNodes.map(c => c.textContent).join(''); }
    set textContent(v) {
        for (const c of this.childNodes) c.parentElement = null;
        this.childNodes = [];
        if (v !== '') this.append(new FakeText(v));
    }
    get innerText() { return this.textContent; }
    append(...nodes) {
        for (const n of nodes) {
            if (n.parentElement) n.remove();
            n.parentElement = this;
            this.childNodes.push(n);
        }
        return this;
    }
    remove() {
        if (!this.parentElement) return;
        const idx = this.parentElement.childNodes.indexOf(this);
        if (idx >= 0) this.parentElement.childNodes.splice(idx, 1);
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
    toggleAttribute(name, force) {
        if (force) this.setAttribute(name, '');
        else this.removeAttribute(name);
    }
    getClientRects() { return this._style.display === 'none' ? [] : this._rects; }
    showModal() { this.open = true; this._modal = true; }
    close() { this.open = false; this._modal = false; }
    matches(sel) { return matchesSelector(this, sel); }
    closest(sel) {
        if (this._stats) this._stats.closestCalls.push(sel);
        for (let cur = this; cur; cur = cur.parentElement) if (cur.matches(sel)) return cur;
        return null;
    }
    contains(other) {
        for (let cur = other; cur; cur = cur.parentElement) if (cur === this) return true;
        return false;
    }
    querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
    querySelectorAll(sel) {
        if (this._stats) this._stats.qsaCalls.push({ tag: this.tagName, id: this.id, sel });
        const out = [];
        const walk = node => {
            for (const c of node.children) {
                if (c.matches(sel)) out.push(c);
                walk(c);
            }
        };
        walk(this);
        return out;
    }
}

function createRecoveryEnv(buildTree, { cookieBanners = true, warnings = true, bannerSelector = '.cc-window' } = {}) {
    const stats = {
        observers: [],
        qsaCalls: [],
        closestCalls: [],
        walkedTextNodes: [],
        timers: new Map(),
        nextTimerId: 1,
    };
    const makeEl = (tag, attrs, opts) => {
        const el = new FakeElement(tag, attrs, opts);
        el._stats = stats;
        return el;
    };
    const html = makeEl('html');
    html._isRoot = true;
    const body = makeEl('body');
    html.append(body);
    buildTree(body, makeEl, data => new FakeText(data), html);

    class FakeMutationObserver {
        constructor(cb) {
            this.cb = cb;
            this.observations = [];
            this.disconnected = false;
            stats.observers.push(this);
        }
        observe(target, options) {
            this.disconnected = false;
            this.observations.push({ target, options });
        }
        disconnect() { this.disconnected = true; }
        deliver(records) { if (!this.disconnected) this.cb(records); }
    }

    class FakeCSSStyleSheet { replaceSync(css) { this.css = css; } }

    const docListeners = new Map();
    const winListeners = new Map();
    const doc = {
        documentElement: html,
        body,
        adoptedStyleSheets: [],
        addEventListener(name, fn) { docListeners.set(name, fn); },
        removeEventListener(name) { docListeners.delete(name); },
        getElementById(id) {
            let found = null;
            const walk = node => {
                if (found) return;
                if (node.id === id) { found = node; return; }
                for (const c of node.children) walk(c);
            };
            walk(html);
            return found;
        },
        getElementsByTagName(tag) {
            const want = tag.toUpperCase();
            const collect = () => {
                const out = [];
                const walk = node => {
                    if (node.tagName === want) out.push(node);
                    for (const c of node.children) walk(c);
                };
                walk(html);
                return out;
            };
            return new Proxy([], {
                get(_, prop) {
                    const arr = collect();
                    if (prop === 'length') return arr.length;
                    if (typeof prop === 'string' && /^\d+$/.test(prop)) return arr[Number(prop)];
                    const val = arr[prop];
                    return typeof val === 'function' ? val.bind(arr) : val;
                },
            });
        },
        querySelector(sel) { return doc.querySelectorAll(sel)[0] || null; },
        querySelectorAll(sel) {
            stats.qsaCalls.push({ tag: '#document', id: '', sel });
            const out = [];
            const walk = node => {
                if (node.matches(sel)) out.push(node);
                for (const c of node.children) walk(c);
            };
            walk(html);
            return out;
        },
        createTreeWalker(root, whatToShow, filter) {
            // Collect yielded nodes following WHATWG TreeWalker FILTER_ACCEPT/FILTER_SKIP/FILTER_REJECT semantics.
            const accept = typeof filter === 'function' ? filter : (filter?.acceptNode?.bind(filter) || (() => NodeFilter.FILTER_ACCEPT));
            const nodes = [];
            const walk = parent => {
                for (const child of parent.childNodes) {
                    const bit = child.nodeType === Node.ELEMENT_NODE ? NodeFilter.SHOW_ELEMENT
                        : child.nodeType === Node.TEXT_NODE ? NodeFilter.SHOW_TEXT : 0;
                    if (child.nodeType === Node.TEXT_NODE) stats.walkedTextNodes.push(child.data);
                    if (!(whatToShow & bit)) {
                        if (child.nodeType === Node.ELEMENT_NODE) walk(child);
                        continue;
                    }
                    const verdict = accept(child);
                    if (verdict === NodeFilter.FILTER_REJECT) continue;
                    if (verdict === NodeFilter.FILTER_ACCEPT) nodes.push(child);
                    if (child.nodeType === Node.ELEMENT_NODE) walk(child);
                }
            };
            walk(root);
            let idx = 0;
            return { nextNode: () => (idx < nodes.length ? nodes[idx++] : null) };
        },
    };

    const win = {
        document: doc,
        Node,
        NodeFilter,
        MutationObserver: FakeMutationObserver,
        CSSStyleSheet: FakeCSSStyleSheet,
        getComputedStyle: el => el._style,
        setTimeout(fn) {
            const id = stats.nextTimerId++;
            stats.timers.set(id, fn);
            return id;
        },
        clearTimeout(id) { stats.timers.delete(id); },
        addEventListener(name, fn) { winListeners.set(name, fn); },
        removeEventListener(name) { winListeners.delete(name); },
    };
    win.window = win;

    const ctx = vm.createContext(win);
    vm.runInContext(`(${recoverySource})(${JSON.stringify(cookieBanners)}, ${JSON.stringify(warnings)}, ${JSON.stringify(bannerSelector)})`, ctx);

    const flushTimers = () => {
        const entries = [...stats.timers.entries()];
        stats.timers.clear();
        for (const [, fn] of entries) fn();
    };
    const docObserver = stats.observers.find(o => o.observations.some(obs => obs.target === doc));
    const classObserver = stats.observers.find(o => o.observations.some(obs => obs.options.attributeFilter?.includes('class') && obs.options.attributeFilter.length === 1))
        || stats.observers.find(o => o !== docObserver && o.observations.length === 0 && cookieBanners && o === stats.observers[1]);

    return { win, doc, html, body, stats, flushTimers, docObserver, classObserver, makeEl, text: d => new FakeText(d) };
}

test('document observer omits class while dedicated classObserver handles late dialog and iubenda classes', () => {
    const env = createRecoveryEnv((body, el, text, html) => {
        html.style.overflowY = 'hidden';
        const iubenda = el('div', { id: 'iubenda-cs-banner' }, { display: 'none' });
        const regular = el('div', { id: 'plain' });
        body.append(iubenda, regular);
    });

    // Document-wide observer must not watch `class`.
    const docObsConfig = env.docObserver.observations[0].options;
    assert.deepEqual([...docObsConfig.attributeFilter], ['open', 'aria-modal']);
    assert.equal(docObsConfig.characterData, true);

    // Initial scan attaches classObserver to #iubenda-cs-banner, not to ordinary divs.
    const classObs = env.stats.observers[1];
    assert.equal(classObs.observations.length, 1);
    assert.equal(classObs.observations[0].target.id, 'iubenda-cs-banner');

    env.flushTimers();
    assert.equal(env.html.hasAttribute('data-cra-blocker-scroll'), false);

    // Mutating class on #iubenda-cs-banner to iubenda-cs-visible unlocks scroll.
    const iubenda = env.doc.getElementById('iubenda-cs-banner');
    iubenda.classList.add('iubenda-cs-visible');
    classObs.deliver([{ type: 'attributes', attributeName: 'class', target: iubenda }]);
    env.flushTimers();
    assert.equal(env.html.hasAttribute('data-cra-blocker-scroll'), true);

    // Dynamically inserted <dialog> gets observed by classObserver and closed when classified later.
    const late = env.makeEl('dialog', {}, { display: 'none' });
    late.append(env.text('Options'));
    env.body.append(late);
    late.showModal();
    env.docObserver.deliver([{ type: 'childList', target: env.body, addedNodes: [late], removedNodes: [] }]);
    env.flushTimers();
    assert.equal(late.open, true);
    assert.equal(classObs.observations.some(o => o.target === late), true);

    late.classList.add('cc-window');
    classObs.deliver([{ type: 'attributes', attributeName: 'class', target: late }]);
    env.flushTimers();
    assert.equal(late.open, false);

    // Teardown disconnects every observer including classObserver.
    env.win.__craPageRecovery();
    for (const obs of env.stats.observers) assert.equal(obs.disconnected, true);
});

test('inspect skips dialog:modal QSA when no dialogs exist and skips QSA on leaf nodes', () => {
    const env = createRecoveryEnv((body, el, text) => {
        const leaf = el('span', { id: 'leaf' });
        leaf.append(text('Hello world'));
        body.append(leaf);
    });
    env.flushTimers();

    // No <dialog> in document -> no dialog:modal selector queried.
    assert.equal(env.stats.qsaCalls.some(c => c.sel.includes('dialog:modal')), false);

    // Queue a leaf element and flush -> zero querySelectorAll calls on that leaf.
    env.stats.qsaCalls.length = 0;
    const leaf = env.doc.getElementById('leaf');
    env.docObserver.deliver([{ type: 'childList', target: env.body, addedNodes: [leaf], removedNodes: [] }]);
    env.flushTimers();
    assert.equal(env.stats.qsaCalls.some(c => c.id === 'leaf'), false);
});

test('warning pre-filter catches shortest 17-char match and TreeWalker skips excluded subtrees', () => {
    const env = createRecoveryEnv((body, el, text) => {
        const article = el('article', { id: 'story' });
        const innerP = el('p');
        innerP.append(text('Please disable your ad blocker inside article should be skipped'));
        article.append(innerP);

        const editable = el('div', { contenteditable: 'true' });
        editable.append(text('Please disable your ad blocker inside editor'));

        const wall = el('div', { id: 'wall' }, { position: 'fixed' });
        const msg = el('p');
        msg.append(text('disable adblocker')); // length 17: shortest valid branch of `warning`
        wall.append(msg);

        body.append(article, editable, wall);
    });

    env.flushTimers();
    assert.equal(env.doc.getElementById('wall').hasAttribute('data-cra-hidden-blocker-notice'), true);
    assert.equal(env.doc.getElementById('story').hasAttribute('data-cra-hidden-blocker-notice'), false);
    // FILTER_REJECT must skip descending into <article> and [contenteditable=true].
    assert.equal(env.stats.walkedTextNodes.some(t => t.includes('inside article')), false);
    assert.equal(env.stats.walkedTextNodes.some(t => t.includes('inside editor')), false);
});

test('flush collapses documentElement inspections and avoids hidden-notice checks when nothing is hidden', () => {
    const env = createRecoveryEnv((body, el, text) => {
        for (let i = 0; i < 10; i++) {
            const p = el('p', { id: 'p' + i });
            p.append(text('Normal paragraph ' + i));
            body.append(p);
        }
    });

    // While documentElement is already queued, added nodes and removed nodes do not trigger extra closest() lookups.
    let removedNodesIterated = false;
    const removedNodes = {
        length: 1,
        [Symbol.iterator]() {
            removedNodesIterated = true;
            return [][Symbol.iterator]();
        },
    };
    env.docObserver.deliver([{
        type: 'childList',
        target: env.body,
        addedNodes: [env.body.children[0], env.body.children[1]],
        removedNodes,
    }]);
    env.stats.closestCalls.length = 0;
    env.flushTimers();

    assert.equal(removedNodesIterated, false);
    assert.equal(env.stats.closestCalls.some(sel => sel.includes('data-cra-hidden-blocker-notice')), false);
});

test('recycled notice via characterData un-hides when changed to legitimate dialog', () => {
    const env = createRecoveryEnv((body, el, text) => {
        const notice = el('div', { id: 'notice' }, { position: 'fixed' });
        notice.append(text('Please turn off your ad blocker'));
        body.append(notice);
    });

    env.flushTimers();
    const notice = env.doc.getElementById('notice');
    assert.equal(notice.hasAttribute('data-cra-hidden-blocker-notice'), true);

    notice.firstChild.data = 'Sign in to continue';
    env.docObserver.deliver([{ type: 'characterData', target: notice.firstChild }]);
    env.flushTimers();
    assert.equal(notice.hasAttribute('data-cra-hidden-blocker-notice'), false);
});

test('PageScript isolatedWorld typed WeakRef tracking + BrowserManager sleepProbe handle all edge cases', () => {
    // Extract the actual JS snippets from PageScript.swift and BrowserManager.swift so syntax + semantics stay locked.
    const isoStart = pageScriptSwift.indexOf('static let isolatedWorld = videoPlayback + "\\n" + """');
    assert.ok(isoStart > 0);
    const isoBodyStart = pageScriptSwift.indexOf('(() => {', isoStart);
    const isoBodyEnd = pageScriptSwift.indexOf('\n    """', isoBodyStart);
    const isolatedSnippet = pageScriptSwift.slice(isoBodyStart, isoBodyEnd)
        .replace(/\\\(channel\)/g, 'testchan')
        .replace(/\\\(WidevineSignal\.isolatedWorld\(channel: channel\)\)/g, '');

    const probeStart = browserManagerSwift.indexOf('private static let sleepProbe: String = {');
    assert.ok(probeStart > 0);
    const probeBodyStart = browserManagerSwift.indexOf('(() => {', probeStart);
    const probeBodyEnd = browserManagerSwift.indexOf('\n        """', probeBodyStart);
    const sleepProbeJS = browserManagerSwift.slice(probeBodyStart, probeBodyEnd);

    class Element {
        constructor(value = '') {
            this.tagName = 'INPUT';
            this.type = 'text';
            this.value = value;
            this.isConnected = true;
            this.isContentEditable = false;
        }
    }
    class HTMLMediaElement {}
    class CustomEvent { constructor(name, init) { this.name = name; this.detail = init?.detail; } }

    const listeners = new Map();
    const location = { href: 'https://app.example/compose' };
    const sandbox = {
        Element,
        HTMLMediaElement,
        CustomEvent,
        location,
        WeakMap,
        WeakRef,
        Set,
        top: null,
        addEventListener(name, fn) { listeners.set(name, fn); },
        removeEventListener(name, fn) { if (listeners.get(name) === fn) listeners.delete(name); },
        dispatchEvent() {},
    };
    sandbox.window = sandbox;
    sandbox.top = sandbox;
    const ctx = vm.createContext(sandbox);
    vm.runInContext(isolatedSnippet, ctx);

    // 'input' stays unregistered until a trusted user interaction arms it.
    assert.equal(listeners.has('input'), false);
    assert.equal(listeners.has('keydown'), true);
    assert.equal(listeners.has('pointerdown'), true);
    assert.equal(listeners.has('beforeinput'), true);

    // Untrusted synthetic events do not arm 'input'.
    listeners.get('keydown')({ isTrusted: false });
    listeners.get('pointerdown')({ isTrusted: false });
    listeners.get('beforeinput')({ isTrusted: false });
    assert.equal(listeners.has('input'), false);

    // First trusted user interaction arms 'input' and removes arming listeners.
    listeners.get('keydown')({ isTrusted: true });
    assert.equal(listeners.has('input'), true);
    assert.equal(listeners.has('keydown'), false);
    assert.equal(listeners.has('pointerdown'), false);
    assert.equal(listeners.has('beforeinput'), false);

    const fireInput = (el, isTrusted = true) => {
        listeners.get('input')({ isTrusted, composedPath: () => [el] });
    };
    const probe = () => vm.runInContext(sleepProbeJS, ctx);

    // Untrusted script input is ignored.
    const scripted = new Element('autofilled');
    fireInput(scripted, false);
    assert.equal(probe(), '');
    assert.equal(sandbox.__cra.typed.size, 0);

    // Trusted input keeps page awake and deduplicates repeated keystrokes.
    const field = new Element('draft');
    fireInput(field, true);
    fireInput(field, true);
    assert.equal(sandbox.__cra.typed.size, 1);
    assert.equal(probe(), 'typed');

    // Temporarily detached SPA input does not keep page awake while detached, but stays tracked if reattached.
    field.isConnected = false;
    assert.equal(probe(), '');
    assert.equal(sandbox.__cra.typed.size, 1);
    field.isConnected = true;
    assert.equal(probe(), 'typed');

    // SPA navigation to another URL drops stale entry; typing again on the new URL re-adds it.
    location.href = 'https://app.example/inbox';
    assert.equal(probe(), '');
    assert.equal(sandbox.__cra.typed.size, 0);
    fireInput(field, true);
    assert.equal(sandbox.__cra.typed.size, 1);
    assert.equal(probe(), 'typed');

    // Dead WeakRefs are pruned when typed.size > 16 on new input, and deleted on sleepProbe.
    for (let i = 0; i < 16; i++) {
        sandbox.__cra.typed.add({ ref: { deref: () => undefined }, href: location.href });
    }
    assert.equal(sandbox.__cra.typed.size, 17);
    const fresh = new Element('second');
    fireInput(fresh, true);
    assert.equal(sandbox.__cra.typed.size, 2);

    // A single dead ref added directly is cleaned up by sleepProbe without throwing.
    sandbox.__cra.typed.add({ ref: { deref: () => undefined }, href: location.href });
    assert.equal(sandbox.__cra.typed.size, 3);
    field.value = '';
    fresh.value = '';
    assert.equal(probe(), '');
    assert.equal(sandbox.__cra.typed.size, 2);
});

function createVideoEnv() {
    class FakeNode {
        constructor() {
            this.childNodes = [];
            this.parentNode = null;
            this.listeners = [];
        }
        get ownerDocument() { return document; }
        get childElementCount() { return this.childNodes.length; }
        get isConnected() {
            let root = this.getRootNode();
            while (root.host) root = root.host.getRootNode();
            return root === document;
        }
        getRootNode() { return this.parentNode ? this.parentNode.getRootNode() : this; }
        append(node) { node.parentNode = this; this.childNodes.push(node); }
        addEventListener(type, fn) { this.listeners.push({ type, fn }); }
        fire(type, target = this) {
            for (const l of this.listeners) if (l.type === type) l.fn({ type, target, currentTarget: this, isTrusted: true });
        }
    }
    class Element extends FakeNode {
        attachShadow() {
            this.shadowRoot = new ShadowRoot();
            this.shadowRoot.host = this;
            return this.shadowRoot;
        }
    }
    class ShadowRoot extends FakeNode {}
    class HTMLVideoElement extends Element {
        constructor() {
            super();
            Object.assign(this, { videoWidth: 640, readyState: 4, paused: true, ended: false });
        }
        play() { this.paused = false; this.getRootNode().fire('playing', this); }
        pause() { this.paused = true; this.getRootNode().fire('pause', this); }
    }
    const observers = [];
    class MutationObserver {
        constructor(cb) { this.cb = cb; this.targets = new Set(); observers.push(this); }
        observe(target) { this.targets.add(target); }
        disconnect() { this.targets.clear(); }
    }

    let walks = 0;
    const document = new FakeNode();
    Object.assign(document, {
        hidden: false,
        readyState: 'complete',
        createTreeWalker(root) {
            walks++;
            const nodes = [];
            const collect = node => { for (const child of node.childNodes) { nodes.push(child); collect(child); } };
            collect(root);
            return { nextNode: () => nodes.shift() ?? null };
        },
    });
    const body = new Element();
    document.append(body);

    const win = {
        document, Element, ShadowRoot, HTMLVideoElement, MutationObserver,
        NodeFilter,
        addEventListener() {},
    };
    win.window = win.top = win;
    const start = pageScriptSwift.indexOf('(() => {', pageScriptSwift.indexOf('static let videoPlayback = """'));
    const source = pageScriptSwift.slice(start, pageScriptSwift.indexOf('\n    """', start)).replace(/\\\(channel\)/g, 'testchan');
    vm.runInContext(source, vm.createContext(win));

    return {
        body, Element, HTMLVideoElement,
        state: () => win.__craVideo.debug(),
        walks: () => walks,
        // Only an observer watching the document hears of the insertion.
        insert(node) {
            body.append(node);
            for (const o of observers) if (o.targets.has(document)) o.cb([{ addedNodes: [node], removedNodes: [] }]);
        },
        setHidden(hidden) { document.hidden = hidden; document.fire('visibilitychange'); },
    };
}

test('video watch sees a shadow root added while the page was hidden', () => {
    for (const stopsWhileHidden of [false, true]) {
        const env = createVideoEnv();
        const first = new env.HTMLVideoElement();
        env.body.append(first);
        first.play();
        assert.equal(env.state(), 'watching playing');

        env.setHidden(true);
        const host = new env.Element();
        const shadow = host.attachShadow();
        const added = new env.HTMLVideoElement();
        shadow.append(added);
        env.insert(host);
        if (stopsWhileHidden) first.pause();
        env.setHidden(false);
        if (!stopsWhileHidden) first.pause();
        assert.equal(env.state(), 'waiting idle');

        added.play();
        assert.equal(env.state(), 'waiting playing');

        // Another round trip adds no second set of listeners to the root.
        const listeners = shadow.listeners.length;
        env.setHidden(true);
        env.setHidden(false);
        assert.equal(shadow.listeners.length, listeners);
        assert.equal(env.state(), 'waiting playing');
    }
});

test('video watch does not walk a page on show when no video played in it', () => {
    const env = createVideoEnv();
    env.body.append(new env.HTMLVideoElement());
    const walks = env.walks();
    env.setHidden(true);
    env.setHidden(false);
    assert.equal(env.walks(), walks);
    assert.equal(env.state(), 'waiting idle');
});

test('video watch reports idle on show when the video stopped while hidden', () => {
    const env = createVideoEnv();
    const video = new env.HTMLVideoElement();
    env.body.append(video);
    video.play();
    env.setHidden(true);
    video.paused = true; // Its pause event never reached the watch.
    env.setHidden(false);
    assert.equal(env.state(), 'waiting idle');
});

test('video watch starts on show for a video that began while hidden', () => {
    const env = createVideoEnv();
    const video = new env.HTMLVideoElement();
    env.body.append(video);
    env.setHidden(true);
    video.play();
    assert.equal(env.state(), 'waiting playing');
    env.setHidden(false);
    assert.equal(env.state(), 'watching playing');

    // The watch is live again: a shadow root added now is captured.
    const host = new env.Element();
    const added = new env.HTMLVideoElement();
    host.attachShadow().append(added);
    env.insert(host);
    video.pause();
    added.play();
    assert.equal(env.state(), 'waiting playing');
});
