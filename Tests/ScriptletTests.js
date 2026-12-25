// Cra's scriptlets (Resources/blocklist/scriptlets.js) on stand-ins for YouTube's and X's data (#845).
// Run by scripts/test.sh; the scenario filter-page-scripts and CraCore ScriptletsTests lock #845.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
// Values from the page's realm, compared as data.
const plain = v => JSON.parse(JSON.stringify(v));
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../resources/blocklist/scriptlets.js'), 'utf8');
const hostGateSource = fs.readFileSync(path.join(__dirname, '../resources/blocklist/scriptlet-host-gate.js'), 'utf8').trim();

// CraCore ScriptletTable.json's format: {host: [[name, args…]]} and the rest as its lines.
function encode(calls, exceptions, excluded, paused) {
    const index = new Map();
    let h = '\n', r = '\n', x = '\n', e = '\n';
    for (const host of Object.keys(calls).sort()) {
        const numbers = [];
        for (const call of calls[host]) {
            const key = JSON.stringify(call);
            if (!index.has(key)) { index.set(key, index.size); r += index.get(key) + '\t' + key + '\n'; }
            const i = index.get(key);
            numbers.push(i);
            const out = excluded[host] && excluded[host][call.join('\u001f')];
            if (out) e += host + '\t' + i + '\t' + JSON.stringify(out) + '\n';
        }
        h += host + '\t' + numbers.join(',') + '\n';
    }
    for (const host of Object.keys(exceptions)) x += host + '\t' + JSON.stringify(exceptions[host]) + '\n';
    return { h, r, x, e, p: paused };
}

// A page's global on `host` with the table's calls run; `responses` answers its fetch and XHR by URL.
function page(host, calls, { exceptions = {}, excluded = {}, paused = [], responses = {}, before = () => {}, document } = {}) {
    const requests = [];
    class FakeXHR {
        open(method, url) { this._url = url; }
        send() {
            requests.push(this._url);
            this.readyState = 4;
            this._text = responses[this._url] || '';
        }
        dispatchEvent() {}
    }
    Object.defineProperty(FakeXHR.prototype, 'responseText', { configurable: true, get() { return this._text; } });
    Object.defineProperty(FakeXHR.prototype, 'response', { configurable: true, get() { return this.responseType === 'json' ? JSON.parse(this._text) : this._text; } });
    FakeXHR.prototype.responseType = '';
    // Its own Response, so one page's wrapped Response.prototype.json stays its own.
    const PageResponse = class extends Response {};
    const context = vm.createContext({
        location: { hostname: host, href: 'https://' + host + '/', pathname: '/', search: '' },
        URL, Response: PageResponse, document, WeakMap, Promise, setTimeout, clearTimeout, Event: class {}, XMLHttpRequest: FakeXHR,
        fetch: async url => { requests.push(String(url)); return new PageResponse(responses[String(url)] || '{}'); },
    });
    before(context);
    const table = encode(calls, exceptions, excluded, paused);
    vm.runInContext('(' + source + ')(' + JSON.stringify(table) + ', globalThis)', context);
    context.requests = requests;
    return context;
}

const ytResponse = JSON.stringify({
    playerResponse: { adPlacements: [{ ad: 1 }], playerAds: [{ ad: 2 }], videoDetails: { videoId: 'v' } },
    adSlots: [1], streamingData: { formats: [] },
});

test('json-prune takes YouTube’s ads out of the player data the page parses', () => {
    const g = page('www.youtube.com', {
        'youtube.com': [['json-prune', 'playerResponse.adPlacements playerResponse.playerAds adPlacements playerAds adSlots']],
    });
    const parsed = vm.runInContext('JSON.parse(' + JSON.stringify(ytResponse) + ')', g);
    assert.equal(parsed.playerResponse.adPlacements, undefined);
    assert.equal(parsed.playerResponse.playerAds, undefined);
    assert.equal(parsed.adSlots, undefined);
    assert.equal(parsed.playerResponse.videoDetails.videoId, 'v');
    assert.equal(vm.runInContext('JSON.parse.toString().includes("native code")', g), true);
});

test('set-constant keeps ytInitialPlayerResponse.adPlacements undefined when the page sets it', () => {
    const g = page('www.youtube.com', { 'youtube.com': [['set-constant', 'ytInitialPlayerResponse.adPlacements', 'undefined']] });
    vm.runInContext('globalThis.ytInitialPlayerResponse = { adPlacements: [1], videoDetails: { videoId: "v" } }', g);
    assert.equal(vm.runInContext('ytInitialPlayerResponse.adPlacements', g), undefined);
    assert.equal(vm.runInContext('ytInitialPlayerResponse.videoDetails.videoId', g), 'v');
});

test('json-prune-fetch-response prunes only the requests it names', async () => {
    const player = 'https://www.youtube.com/youtubei/v1/player?key=1';
    const other = 'https://www.youtube.com/youtubei/v1/next';
    const g = page('www.youtube.com', {
        'www.youtube.com': [['json-prune-fetch-response', 'adPlacements adSlots playerResponse.adPlacements', '', 'propsToMatch', '/\\/player(\\?|$)/']],
    }, { responses: { [player]: ytResponse, [other]: ytResponse } });
    const pruned = await vm.runInContext('fetch(' + JSON.stringify(player) + ').then(r => r.json())', g);
    assert.equal(pruned.playerResponse.adPlacements, undefined);
    assert.equal(pruned.adSlots, undefined);
    const left = await vm.runInContext('fetch(' + JSON.stringify(other) + ').then(r => r.json())', g);
    assert.equal(left.adSlots.length, 1);
});

test('trusted-replace-xhr-response rewrites the player response text (uBlock filters’ own YouTube rule)', () => {
    const player = 'https://www.youtube.com/youtubei/v1/player';
    // www.youtube.com##+js(trusted-replace-xhr-response, /"adPlacements.*?([A-Z]"\}|"\}{2\,4})\}\]\,/, , /playlist\?list=|\/player(?:\?.+)?$|watch\?[tv]=/)
    const g = page('www.youtube.com', {
        'www.youtube.com': [['trusted-replace-xhr-response', '/"adPlacements.*?([A-Z]"\\}|"\\}{2,4})\\}\\],/', '', '/playlist\\?list=|\\/player(?:\\?.+)?$|watch\\?[tv]=/']],
    }, { responses: { [player]: '{"adPlacements":[{"r":{"k":"X"}}],"videoId":"v"}' } });
    const text = vm.runInContext('(() => { const x = new XMLHttpRequest(); x.open("GET", ' + JSON.stringify(player) + '); x.send(); return x.responseText; })()', g);
    assert.equal(text, '{"videoId":"v"}');
});

const timeline = () => JSON.stringify({
    data: { home: { home_timeline_urt: { instructions: [{ entries: [
        { entryId: 'tweet-1', content: { content: { tweet: 1 } } },
        { entryId: 'promoted-2', content: { content: { promoted_metadata: { advertiser: 'x' } } } },
        { entryId: 'tweet-3', content: { content: { tweet: 3 } } },
    ] }] } } },
});

test('json-prune takes X’s promoted posts out of the timeline (uBlock Origin’s [-] path)', () => {
    const g = page('x.com', {
        'x.com': [['json-prune', 'data.*.home_timeline_urt.instructions.*.entries.[-].content.content.promoted_metadata']],
    });
    const parsed = vm.runInContext('JSON.parse(' + JSON.stringify(timeline()) + ')', g);
    assert.deepEqual(plain(parsed.data.home.home_timeline_urt.instructions[0].entries.map(e => e.entryId)), ['tweet-1', 'tweet-3']);
});

test('json-prune takes X’s promoted posts out of the timeline (JSONPath)', () => {
    const g = page('x.com', { 'x.com': [['json-prune', '$.data..["entries","items"][?(@.*.content.promoted_metadata)]']] });
    const parsed = vm.runInContext('JSON.parse(' + JSON.stringify(timeline()) + ')', g);
    assert.deepEqual(plain(parsed.data.home.home_timeline_urt.instructions[0].entries.map(e => e.entryId)), ['tweet-1', 'tweet-3']);
});

test('trusted-edit-inbound-object edits what the page sends, as uBlock filters asks for YouTube', () => {
    const g = page('www.youtube.com', { 'www.youtube.com': [['trusted-edit-inbound-object', 'JSON.stringify', '0',
        '[?.attestationRequest][?.context.client.userAgent*="channel"].context.client[?.clientName=="WEB"]+={"clientScreen":"CHANNEL"}']] });
    const sent = JSON.parse(vm.runInContext('JSON.stringify({ attestationRequest: {}, context: { client: { clientName: "WEB", userAgent: "Mozilla; channel" } } })', g));
    assert.equal(sent.context.client.clientScreen, 'CHANNEL');
    const other = JSON.parse(vm.runInContext('JSON.stringify({ context: { client: { clientName: "WEB", userAgent: "channel" } } })', g));
    assert.equal(other.context.client.clientScreen, undefined);
});

test('a site’s exception, an excluded subdomain and a paused site run nothing', () => {
    const call = ['json-prune', 'adSlots'];
    const key = call.join('\u001f');
    const run = (host, options) => plain(vm.runInContext('JSON.parse(\'{"adSlots":[1]}\').adSlots', page(host, { 'example.com': [call] }, options)) ?? null);
    assert.equal(run('www.example.com'), null);
    assert.deepEqual(run('www.example.com', { exceptions: { 'www.example.com': [key] } }), [1]);
    assert.deepEqual(run('www.example.com', { exceptions: { 'example.com': [''] } }), [1]);
    assert.deepEqual(run('a.example.com', { excluded: { 'example.com': { [key]: ['a.example.com'] } } }), [1]);
    assert.deepEqual(run('www.example.com', { paused: ['www.example.com'] }), [1]);
    assert.deepEqual(plain(vm.runInContext('JSON.parse(\'{"adSlots":[1]}\').adSlots', page('other.org', { 'example.com': [call] }))), [1]);
});

test('abort-on-property-read stops a script that reads the property, and the page sees no error', () => {
    const g = page('ads.example', { 'ads.example': [['abort-on-property-read', 'adLoader.start']] });
    assert.throws(() => vm.runInContext('adLoader.start', g));
    vm.runInContext('globalThis.adLoader = { start: 1 }', g);
    assert.throws(() => vm.runInContext('adLoader.start', g));
});

test('an entity rule (site.*) runs on any top-level domain', () => {
    const g = page('www.example.co', { 'example.*': [['json-prune', 'adSlots']] });
    assert.equal(vm.runInContext('JSON.parse(\'{"adSlots":[1]}\').adSlots', g), undefined);
});

test('no-fetch-if answers a request it stops without sending it', async () => {
    const g = page('news.example', { 'news.example': [['no-fetch-if', 'pagead2']] });
    const text = await vm.runInContext('fetch("https://pagead2.googlesyndication.com/x").then(r => r.text())', g);
    assert.equal(text, '');
    assert.equal(g.requests.length, 0);
});

test('several set-constant rules under one object all hold, as uBlock filters sets YouTube’s three', () => {
    const calls = ['playerAds', 'adPlacements', 'adSlots'].map(k => ['set-constant', 'ytInitialPlayerResponse.' + k, 'undefined']);
    const g = page('www.youtube.com', { 'www.youtube.com': calls });
    vm.runInContext('globalThis.ytInitialPlayerResponse = { playerAds: [1], adPlacements: [2], adSlots: [3], videoDetails: { videoId: "v" } }', g);
    assert.equal(vm.runInContext('[ytInitialPlayerResponse.playerAds, ytInitialPlayerResponse.adPlacements, ytInitialPlayerResponse.adSlots].join("|")', g), '||');
    assert.equal(vm.runInContext('ytInitialPlayerResponse.videoDetails.videoId', g), 'v');
});

// YouTube shows some signed-in accounts an inline script that takes an untouched fetch out of an empty frame, to see
// whether an ad blocker changed the page's own, and then refuses to play (GitHub #2667). What uBlock filters' rules do
// about it, on stand-ins for the page's DOM.
function domPage(calls) {
    const observers = [];
    const g = page('www.youtube.com', { 'www.youtube.com': calls }, { before: context => {
        context.MutationObserver = class { constructor(f) { observers.push(f); } observe() {} disconnect() {} };
        context.document = { readyState: 'loading', addEventListener() {} };
        vm.runInContext(`
            globalThis.Node = class { appendChild(node) {
                for (const n of node.nodeType === 11 ? node.kids : [node]) {
                    if (n.nodeName === 'IFRAME') n.contentWindow = n.makeWindow();
                    for (const k of n.kids || []) if (k.nodeName === 'IFRAME') k.contentWindow = k.makeWindow();
                }
                return node;
            } };
            globalThis.Element = class extends Node {
                nodeType = 1; kids = [];
                constructor(name) { super(); this.nodeName = name; }
                querySelectorAll() { return this.kids.filter(k => k.nodeName === 'IFRAME'); }
            };
            globalThis.DocumentFragment = class extends Node {
                nodeType = 11; kids = [];
                querySelectorAll() { return this.kids.filter(k => k.nodeName === 'IFRAME'); }
            };
            globalThis.frame = (href, real) => {
                const f = new Element('IFRAME');
                f.makeWindow = () => ({ fetch: real, JSON: { parse: real }, location: { get href() {
                    if (href === 'cross-origin') throw new Error('SecurityError'); return href; } } });
                return f;
            };`, context);
    } });
    return { g, insert: node => { for (const f of observers) f([{ addedNodes: [node] }]); } };
}
const checkScript = '(function(w,f){w.checked=w[f]})(window,"fetch");more()';

test('remove-node-text empties the script it names, as uBlock Origin’s, and leaves the others', () => {
    const { insert } = domPage([['remove-node-text', 'script', 'window,"fetch"']]);
    const check = { nodeType: 1, nodeName: 'SCRIPT', textContent: checkScript };
    const other = { nodeType: 1, nodeName: 'SCRIPT', textContent: 'play()' };
    insert(check); insert(other);
    assert.equal(check.textContent, '');
    assert.equal(other.textContent, 'play()');
    // The parser hands a long script over in pieces: what follows the emptied part stays out too.
    check.textContent = 'rest()';
    insert({ nodeType: 3, nodeName: '#text', textContent: 'rest()', parentNode: check });
    assert.equal(check.textContent, '');
});

test('replace-node-text replaces every match, a line’s start too, as uBlock Origin’s', () => {
    const { insert } = domPage([['replace-node-text', 'script', '/^ad\\(\\);/', 'x();']]);
    const node = { nodeType: 1, nodeName: 'SCRIPT', textContent: 'a();\nad();\nad();' };
    insert(node);
    assert.equal(node.textContent, 'a();\nx();\nx();');
});

test('trusted-prevent-dom-bypass gives an empty frame the page’s own fetch, whichever way it is inserted', () => {
    const { g } = domPage([['trusted-prevent-dom-bypass', 'Node.prototype.appendChild', 'fetch JSON.parse']]);
    const same = make => vm.runInContext(`(() => { const real = () => 'real'; const root = new Element('DIV'); let f;
        ${make}; root.appendChild(node);
        return [f.contentWindow.fetch === fetch, f.contentWindow.JSON.parse === JSON.parse].join(); })()`, g);
    assert.equal(same(`f = frame('about:blank', real); const node = f`), 'true,true');
    assert.equal(same(`f = frame('about:blank', real); const node = new Element('DIV'); node.kids.push(f)`), 'true,true');
    assert.equal(same(`f = frame('about:blank', real); const node = new DocumentFragment(); node.kids.push(f)`), 'true,true');
    // A frame with a page of its own, or another site's, stays as it is.
    assert.equal(same(`f = frame('https://www.youtube.com/embed/x', real); const node = f`), 'false,false');
    assert.equal(same(`f = frame('cross-origin', real); const node = f`), 'false,false');
});

test('trusted-prevent-dom-bypass without names makes the empty frame’s window the page’s', () => {
    const { g } = domPage([['trusted-prevent-dom-bypass', 'Node.prototype.appendChild']]);
    assert.equal(vm.runInContext(`(() => { const f = frame('about:blank', () => {}); new Element('DIV').appendChild(f);
        return f.contentWindow === globalThis; })()`, g), true);
});

test('a function a scriptlet wraps prints as the page’s own', () => {
    const g = page('www.youtube.com', { 'www.youtube.com': [
        ['json-prune', 'adSlots'], ['json-prune-xhr-response', 'adSlots'],
        ['trusted-edit-inbound-object', 'JSON.stringify', '0', '[?.a]+={"b":1}'],
        ['trusted-edit-inbound-object', 'JSON.stringify', '0', '[?.c]+={"d":1}'],
    ] });
    const print = f => vm.runInContext(`[${f}.toString(), Function.prototype.toString.call(${f}), String(${f})].join('|')`, g);
    const native = name => Array(3).fill(`function ${name}() { [native code] }`).join('|');
    assert.equal(print('JSON.parse'), native('parse'));
    assert.equal(print('JSON.stringify'), native('stringify'));  // wrapped twice
    assert.equal(print('Function.prototype.toString'), native('toString'));
    assert.equal(vm.runInContext('(function own() { return 1 }).toString()', g), 'function own() { return 1 }');
    assert.throws(() => vm.runInContext('Function.prototype.toString.call({})', g));
});

test('a fetch rule reads the address as the page wrote it too, as uBlock Origin', async () => {
    const calls = { 'www.youtube.com': [['trusted-replace-fetch-response', '"adSlots"', '"no_ads"', '/^\\W+$/']] };
    const responses = { '?': '{"adSlots":1}', '/player': '{"adSlots":1}' };
    const read = url => vm.runInContext(`fetch(${JSON.stringify(url)}).then(r => r.text())`, page('www.youtube.com', calls, { responses }));
    assert.equal(await read('?'), '{"no_ads":1}');
    assert.equal(await read('/player'), '{"adSlots":1}');
});

// Mirrors ScriptletTable.hostGateExpression so Tests/ScriptletTests.js exercises the checked-in gate resource directly.
function buildHostGate(table) {
    if (!table || typeof table.h !== 'string') return null;
    const exact = [];
    const wildcard = [];
    for (const rawLine of table.h.split('\n')) {
        if (!rawLine) continue;
        const tab = rawLine.indexOf('\t');
        if (tab < 0) continue;
        const key = rawLine.slice(0, tab);
        if (!key) return null;
        if (key.endsWith('.*')) wildcard.push(key.slice(0, -2));
        else exact.push(key);
        if (exact.length + wildcard.length > 24) return null;
    }
    if (!exact.length && !wildcard.length) return 'false';
    return hostGateSource + '(' + JSON.stringify(exact) + ',' + JSON.stringify(wildcard) + ')';
}

function runHostGate(expr, host) {
    if (expr === null) return true;
    const ctx = vm.createContext({ location: { hostname: host } });
    return Boolean(vm.runInContext(expr, ctx));
}

test('host gate resource matches every host the scriptlets runtime runs on and rejects lookalikes', () => {
    const call = [['json-prune', 'adSlots']];
    const tableCases = [
        { name: 'exact, wildcard, and parent domain', calls: { 'youtube.com': call, 'foo.*': call, 'parent.example': call } },
        { name: '24 exact hosts (gated)', calls: Object.fromEntries(Array.from({ length: 24 }, (_, i) => [`h${i + 1}.example`, call])) },
        { name: '25 exact hosts (ungated)', calls: Object.fromEntries(Array.from({ length: 25 }, (_, i) => [`h${i + 1}.example`, call])) },
        { name: 'global rule (ungated)', calls: { '': call, 'youtube.com': call } },
    ];
    const hosts = [
        'youtube.com',
        'www.youtube.com',
        'm.music.youtube.com',
        'WWW.YOUTUBE.COM',
        'notyoutube.com',
        'fake-youtube.com',
        'youtube.com.evil.org',
        'foo.com',
        'www.foo.co.uk',
        'a.b.foo.org',
        'notfoo.com',
        'fooish.com',
        'parent.example',
        'sub.parent.example',
        'deep.sub.parent.example',
        'notparent.example',
        'h1.example',
        'www.h24.example',
        'h25.example',
        'unrelated.org',
        '',
    ];
    for (const tc of tableCases) {
        const table = encode(tc.calls, {}, {}, []);
        const expr = buildHostGate(table);
        if (tc.name.includes('(ungated)')) {
            assert.equal(expr, null, tc.name);
        } else {
            assert.ok(expr && expr.startsWith(hostGateSource), tc.name);
        }
        for (const host of hosts) {
            const gatedIn = runHostGate(expr, host);
            const g = page(host, tc.calls);
            const pruned = vm.runInContext('JSON.parse(\'{"adSlots":[1]}\').adSlots', g) === undefined;
            if (pruned) {
                assert.equal(gatedIn, true, `${tc.name}: gate skipped matching host ${JSON.stringify(host)}`);
            }
        }
    }
    const lookalikeTable = encode({ 'youtube.com': call, 'foo.*': call, 'parent.example': call }, {}, {}, []);
    const expr = buildHostGate(lookalikeTable);
    for (const miss of ['notyoutube.com', 'fake-youtube.com', 'youtube.com.evil.org', 'notfoo.com', 'fooish.com', 'notparent.example', '']) {
        assert.equal(runHostGate(expr, miss), false, `expected gate to skip ${JSON.stringify(miss)}`);
    }
});

// Cra's own: Prime Video's HLS stream on Safari's engine, ads as segments under /interstitial/.
test('hls-skip jumps over the ad segments once, with picture and sound off until it lands', async () => {
    const listeners = {};
    const document = { addEventListener: (type, f) => { listeners[type] = f; } };
    const master = 'https://cdn.example/show/a.m3u8';
    const media = ['#EXTM3U', '#EXTINF:10,', 'https://cdn.example/interstitial/1.ts', '#EXTINF:5,', 'https://cdn.example/interstitial/2.ts',
        '#EXT-X-DISCONTINUITY', '#EXTINF:30,', 'show.mp4', '#EXT-X-DISCONTINUITY', '#EXTINF:8,', 'https://cdn.example/interstitial/3.ts',
        '#EXTINF:20,', 'show.mp4', '#EXT-X-ENDLIST'].join('\n');
    page('www.primevideo.com', { 'primevideo.com': [['hls-skip', '/interstitial/']] }, {
        document,
        responses: { [master]: '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nv1.m3u8\n', 'https://cdn.example/show/v1.m3u8': media },
    });
    let at = 0.2;
    // As a real video: moving the playhead is a seek under way until 'seeked'.
    const video = {
        currentSrc: master, muted: false, paused: true, seeking: false, style: { opacity: '' },
        get currentTime() { return at; }, set currentTime(t) { at = t; this.seeking = true; },
    };
    const event = async type => {
        listeners[type]({ target: video });
        await new Promise(r => setTimeout(r, 5));
        return video.currentTime;
    };
    assert.equal(await event('timeupdate'), 15.1);
    assert.deepEqual([video.style.opacity, video.muted], ['0', true]);
    video.seeking = false;
    await event('seeked');
    assert.deepEqual([video.style.opacity, video.muted], ['', false]);
    // Not while the person is still dragging; on where the drag ends.
    video.currentTime = 46;
    assert.equal(await event('timeupdate'), 46);
    // Already out of sight and silent while it gets there: the ad's first frame there never shows.
    assert.equal(await event('seeking'), 46);
    assert.deepEqual([video.style.opacity, video.muted], ['0', true]);
    video.seeking = false;
    assert.equal(await event('seeked'), 53.1);
});

// The jump must never leave the player black, silent or stopped: no frame may arrive for a hidden video.
test('hls-skip turns picture and sound back on and resumes, also when no frame callback comes', async () => {
    const listeners = {};
    const document = { addEventListener: (type, f) => { listeners[type] = f; } };
    const master = 'https://cdn.example/show/a.m3u8';
    const media = ['#EXTM3U', '#EXTINF:10,', 'https://cdn.example/interstitial/1.ts', '#EXTINF:30,', 'show.mp4', '#EXT-X-ENDLIST'].join('\n');
    page('www.primevideo.com', { 'primevideo.com': [['hls-skip', '/interstitial/']] }, { document, responses: { [master]: media } });
    let at = 0, plays = 0;
    const video = {
        currentSrc: master, muted: false, paused: false, seeking: false, style: { opacity: '' },
        requestVideoFrameCallback() {}, play() { plays++; this.paused = false; return Promise.resolve(); },
        get currentTime() { return at; }, set currentTime(to) { at = to; this.seeking = true; },
    };
    listeners.timeupdate({ target: video });
    await new Promise(r => setTimeout(r, 5));
    assert.deepEqual([at, video.style.opacity, video.muted], [10.1, '0', true]);
    // The player stopped during the seek.
    Object.assign(video, { seeking: false, paused: true });
    listeners.seeked({ target: video });
    await new Promise(r => setTimeout(r, 600));
    assert.deepEqual([video.style.opacity, video.muted, plays], ['', false, 1]);
});

// The picture is off while the playlist is read. One that never answers must not leave the video black and silent.
test('hls-skip shows the video when its playlist never answers', async () => {
    const listeners = {}, waits = [];
    const document = { addEventListener: (type, f) => { listeners[type] = f; } };
    page('www.primevideo.com', { 'primevideo.com': [['hls-skip', '/interstitial/']] }, {
        document,
        before: context => {
            context.fetch = () => new Promise(() => {});
            context.setTimeout = (f, ms) => { waits.push({ f, ms }); return waits.length; };
        },
    });
    const video = {
        currentSrc: 'https://cdn.example/show/a.m3u8', muted: false, paused: false, seeking: false, style: { opacity: '' }, currentTime: 0,
        play() { return Promise.resolve(); },
    };
    listeners.loadstart({ target: video });
    assert.deepEqual([video.style.opacity, video.muted], ['0', true]);
    const limit = waits.find(w => w.ms >= 1000 && w.ms <= 5000);
    assert.ok(limit, 'a limit on the wait for the playlist');
    limit.f();
    assert.deepEqual([video.style.opacity, video.muted], ['', false]);
});

// Review of the skipper: nothing left over from an earlier stream or jump may turn the picture on.
function hlsPage() {
    const listeners = {};
    const document = { addEventListener: (type, f) => { listeners[type] = f; } };
    const context = page('www.primevideo.com', { 'primevideo.com': [['hls-skip', '/interstitial/']] }, { document });
    const answers = {};
    context.fetch = url => new Promise(answer => { answers[url] = text => answer({ text: async () => text }); });
    let at = 0;
    const video = {
        currentSrc: '', muted: false, paused: false, seeking: false, style: { opacity: '' }, frames: [],
        requestVideoFrameCallback(f) { this.frames.push(f); }, play: () => Promise.resolve(),
        get currentTime() { return at; }, set currentTime(to) { at = to; this.seeking = true; },
    };
    const settle = (ms = 5) => new Promise(r => setTimeout(r, ms));
    const event = async type => { listeners[type]({ target: video }); await settle(); };
    return { video, answers, event, settle, hidden: () => [video.style.opacity, video.muted] };
}
const hlsMedia = ['#EXTM3U', '#EXTINF:10,', 'show.mp4', '#EXTINF:10,', 'https://cdn.example/interstitial/1.ts',
    '#EXTINF:10,', 'show.mp4', '#EXTINF:10,', 'https://cdn.example/interstitial/2.ts', '#EXTINF:10,', 'show.mp4', '#EXT-X-ENDLIST'].join('\n');

test('hls-skip ignores a late answer about the stream the video has left', async () => {
    const { video, answers, event, settle, hidden } = hlsPage();
    video.currentSrc = 'https://cdn.example/1.m3u8';
    await event('loadstart');
    video.currentSrc = 'https://cdn.example/2.m3u8';
    await event('loadstart');
    answers['https://cdn.example/1.m3u8'](hlsMedia);
    await settle(600);
    video.frames.splice(0).forEach(f => f());
    assert.deepEqual(hidden(), ['0', true]);
});

test('hls-skip keeps a jump hidden when the reveal of the one before is still pending', async () => {
    const { video, answers, event, settle, hidden } = hlsPage();
    video.currentSrc = 'https://cdn.example/1.m3u8';
    await event('timeupdate');
    answers[video.currentSrc](hlsMedia);
    await settle(600);
    video.currentTime = 10;
    video.seeking = false;
    await event('timeupdate');
    video.seeking = false;
    await event('seeked');
    const stale = video.frames.splice(0);
    stale.forEach(f => f());
    assert.deepEqual(hidden(), ['', false]);
    // The next break, within the first reveal's half second.
    video.currentTime = 30;
    video.seeking = false;
    await event('timeupdate');
    stale.forEach(f => f());
    await settle(600);
    assert.deepEqual(hidden(), ['0', true]);
});

// A person's own pause or mute during a jump is theirs: the end of the jump must not undo it.
function hlsJump(rule = ['hls-skip', '/interstitial/'], currentSrc = 'https://cdn.example/1.m3u8') {
    const listeners = {}, asked = [];
    const document = { addEventListener: (type, f) => { listeners[type] = f; } };
    let context;
    class HTMLMediaElement {
        constructor() { Object.assign(this, { native: false, paused: false, seeking: false, at: 10, plays: 0, style: { opacity: '' }, currentSrc }); }
        get muted() { return this.native; } set muted(on) { this.native = !!on; }
        get currentTime() { return this.at; } set currentTime(to) { this.at = to; this.seeking = true; }
        play() { this.plays++; this.paused = false; return Promise.resolve(); }
    }
    page('www.amazon.com', { 'amazon.com': [rule] }, {
        document, before: c => { context = c; c.HTMLMediaElement = HTMLMediaElement; c.fetch = async url => { asked.push(url); return { text: async () => hlsMedia }; }; },
    });
    const video = new HTMLMediaElement();
    const event = async (type, more = {}) => { if (listeners[type]) listeners[type]({ target: video, ...more }); await new Promise(r => setTimeout(r, 5)); };
    const land = async () => { video.seeking = false; await event('seeked'); await new Promise(r => setTimeout(r, 20)); };
    return { video, event, land, asked };
}

test('hls-skip leaves the player its own mute state during a jump, and keeps a mute made then', async () => {
    const { video, event, land } = hlsJump();
    await event('timeupdate');
    assert.deepEqual([video.at, video.style.opacity, video.native, video.muted], [20.1, '0', true, false], 'silent, and the page reads it as not muted');
    video.muted = true;
    await land();
    assert.deepEqual([video.style.opacity, video.native, video.muted], ['', true, true]);
    video.muted = false;
    assert.equal(video.native, false, 'the page\'s own switch works again');
});

test('hls-skip keeps a pause made during a jump, and resumes a player that stopped by itself', async () => {
    for (const person of [true, false]) {
        const { video, event, land } = hlsJump();
        await event('timeupdate');
        assert.equal(video.style.opacity, '0');
        if (person) await event('keydown', { isTrusted: true });
        video.paused = true;
        await event('pause');
        await land();
        assert.deepEqual([video.style.opacity, video.native, video.plays], ['', false, person ? 0 : 1]);
    }
});

test('hls-skip never touches a stream the rule leaves out (the shop\'s own videos)', async () => {
    const shop = 'https://m.media-amazon.com/images/S/clip/default.jobtemplate.hls.m3u8';
    const { video, event, asked } = hlsJump(['hls-skip', '/interstitial/', 'm.media-amazon.com/images/'], shop);
    await event('loadstart');
    await event('timeupdate');
    assert.deepEqual([video.at, video.style.opacity, video.native, asked.length], [10, '', false, 0]);
});
