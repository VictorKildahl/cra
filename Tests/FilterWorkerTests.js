const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../resources/blocklist/chromium/filters.js'), 'utf8');
const previous = { id: 2 };
const pause = host => ({ id: 3, condition: { requestDomains: [host] } });
const loaderRule = { id: 1, action: { type: 'block' }, condition: { requestDomains: ['html-load.com'] } };

function worker() {
    const state = { dynamic: [previous], session: [pause('first.example')], scripts: [], cache: {}, replies: [] };
    let receive;
    let onCommand;
    const event = { addListener() {} };
    const port = {
        onMessage: { addListener(fn) { receive = fn; } }, onDisconnect: event,
        postMessage(message) { state.replies.push(structuredClone(message)); },
    };
    function update(key, value) {
        if (state.fail === key) throw Error('simulated ' + key);
        state[key] = structuredClone(value);
    }
    function updateDNR(key, next) {
        if (state.fail === key) throw Error('simulated ' + key);
        const remove = new Set(next.removeRuleIds || []);
        const kept = state[key].filter(rule => !remove.has(rule.id));
        state[key] = kept.concat(structuredClone(next.addRules || []));
    }
    const runtime = vm.createContext({
        console: { error() {}, warn() {} }, TextDecoder, atob, chrome: {
            runtime: { connectNative: () => port, onStartup: event, onInstalled: event },
            alarms: { onAlarm: event },
            commands: { onCommand: { addListener(fn) { onCommand = fn; } } },
            scripting: {
                getRegisteredContentScripts: async () => state.scripts,
                registerContentScripts: async next => update('scripts', next),
                unregisterContentScripts: async () => update('scripts', []),
                updateContentScripts: async ([next]) => update('scripts', [{ ...state.scripts[0], ...next }]),
            },
            declarativeNetRequest: {
                getDynamicRules: async () => state.dynamic, getSessionRules: async () => state.session,
                updateDynamicRules: async next => updateDNR('dynamic', next),
                updateSessionRules: async next => updateDNR('session', next),
            },
            storage: { session: {
                get: async () => state.cache, remove: async key => { delete state.cache[key]; },
                set: async fields => update('cache', fields),
            } },
        },
    });
    vm.runInContext(source, runtime);
    state.apply = async (revision, rules = [loaderRule], siteExceptions = [pause('new.example')]) => {
        receive({ revision });
        const payload = Buffer.from(JSON.stringify({ revision, rules, siteExceptions }));
        receive({ id: revision, chunk: payload.toString('base64') });
        receive({ id: revision, done: true });
        await vm.runInContext('updates', runtime);
        return state.replies.at(-1);
    };
    state.applyHeaders = async (headerRevision, headerRules = [], keepSentinel = false) => {
        receive({ headerRevision });
        const payload = Buffer.from(JSON.stringify({ headerRevision, headerRules, keepSentinel }));
        receive({ headerId: headerRevision, chunk: payload.toString('base64') });
        receive({ headerId: headerRevision, done: true });
        await vm.runInContext('updates', runtime);
        return state.replies.at(-1);
    };
    state.triggerCommand = (command, tab) => {
        if (onCommand) onCommand(command, tab);
        return state.replies.at(-1);
    };
    return state;
}

for (const stage of ['scripts', 'session', 'dynamic']) {
    test('retains previous filters and retries after failure updating ' + stage, async () => {
        const state = worker();
        state.fail = stage;
        assert.deepEqual(await state.apply('next'), { failed: 'next' });
        assert.deepEqual(state.dynamic, [previous]);
        assert.deepEqual(state.session, [pause('first.example')]);
        assert.deepEqual(state.scripts, []);
        assert.deepEqual(state.cache, {});
        delete state.fail;
        assert.deepEqual(await state.apply('next'), { applied: 'next' });
        assert.deepEqual(state.dynamic, [loaderRule]);
        assert.deepEqual(state.session, [pause('new.example')]);
        assert.deepEqual(state.scripts[0].excludeMatches, ['*://new.example/*']);
    });
}

test('empty selection and cached acknowledgement after a failed replacement', async () => {
    const state = worker();
    await state.apply('first');
    state.fail = 'dynamic';
    assert.deepEqual(await state.apply('empty', [], []), { failed: 'empty' });
    assert.deepEqual(state.scripts[0].excludeMatches, ['*://new.example/*']);
    delete state.fail;
    await state.apply('empty', [], []);
    assert.deepEqual([state.dynamic, state.session, state.scripts], [[], [], []]);
    state.fail = 'dynamic';
    assert.deepEqual(await state.apply('empty', [], []), { applied: 'empty' });
});

test('a cache failure reports the applied revision and allows reconciliation', async () => {
    const state = worker();
    state.fail = 'cache';
    assert.deepEqual(await state.apply('next'), { applied: 'next' });
    assert.deepEqual(state.cache, {});
    delete state.fail;
    await state.apply('next');
    assert.equal(state.cache.appliedFilterRevision, 'next');
});

test('a newer queued revision supersedes an earlier selection', async () => {
    const state = worker();
    const first = state.apply('first');
    const second = state.apply('second', [], []);
    await Promise.all([first, second]);
    assert.deepEqual(state.replies, [{ applied: 'second' }]);
    assert.deepEqual([state.dynamic, state.session, state.scripts], [[], [], []]);
    assert.equal(state.cache.appliedFilterRevision, 'second');
});

test('failed update of an existing registration restores its exact host exclusions', async () => {
    const state = worker();
    await state.apply('first');
    state.fail = 'dynamic';
    assert.deepEqual(await state.apply('second', [loaderRule], [pause('second.example')]), { failed: 'second' });
    assert.deepEqual(state.scripts[0].excludeMatches, ['*://new.example/*']);
    assert.deepEqual(state.session, [pause('new.example')]);
    delete state.fail;
    await state.apply('second', [loaderRule], [pause('second.example')]);
    assert.deepEqual(state.scripts[0].excludeMatches, ['*://second.example/*']);
});

test('an allow rule with only excluded initiators keeps recovery on those sites', async () => {
    const state = worker();
    const except = (...domains) => ({
        id: 4, action: { type: 'allow' },
        condition: { requestDomains: ['html-load.com'], excludedInitiatorDomains: domains },
    });
    await state.apply('global');
    await state.apply('limited', [except('news.example', 'press.example'), loaderRule, except('local.news.example', 'press.example')]);
    assert.deepEqual(state.scripts[0].matches, ['*://*.local.news.example/*', '*://*.press.example/*']);
    state.fail = 'dynamic';
    assert.deepEqual(await state.apply('global-again'), { failed: 'global-again' });
    assert.deepEqual(state.scripts[0].matches, ['*://*.local.news.example/*', '*://*.press.example/*']);
    delete state.fail;
    await state.apply('allow-everywhere', [loaderRule, except()]);
    assert.deepEqual(state.scripts, []);
});

test('a document exception excludes the site and its subdomains from recovery', async () => {
    const state = worker();
    const allowPage = condition => ({ id: 4, action: { type: 'allowAllRequests' },
        condition: { resourceTypes: ['main_frame', 'sub_frame'], ...condition } });
    await state.apply('before', [loaderRule], []);
    await state.apply('except-news', [allowPage({requestDomains: ['news.example']}), loaderRule], []);
    assert.deepEqual(state.scripts[0].matches, ['http://*/*', 'https://*/*']);
    assert.deepEqual(state.scripts[0].excludeMatches, ['*://*.news.example/*']);
    await state.apply('unbounded', [loaderRule, allowPage({urlFilter: '/preview/'})], []);
    assert.deepEqual(state.scripts, []);
    await state.apply('removed', [loaderRule], []);
    assert.deepEqual(state.scripts[0].excludeMatches, []);
});

test('headerRules live in session rules with tabIds, isolated from ad blocking and dynamic rules', async () => {
    const state = worker();
    const headerSession = {
        id: 100000, priority: 100,
        action: { type: 'modifyHeaders', requestHeaders: [{ header: 'x-canary-env', operation: 'set', value: 'canary-1' }] },
        condition: { tabIds: [42], resourceTypes: ['main_frame', 'xmlhttprequest'] },
    };
    assert.deepEqual(await state.apply('block-v1', [loaderRule], [pause('new.example')]), { applied: 'block-v1' });
    assert.deepEqual(await state.applyHeaders('hdr-v1', [headerSession]), { headerApplied: 'hdr-v1' });
    assert.deepEqual(state.dynamic, [loaderRule]);
    assert.deepEqual(state.session, [pause('new.example'), headerSession]);

    assert.deepEqual(await state.apply('block-v2', [loaderRule], [pause('other.example')]), { applied: 'block-v2' });
    assert.deepEqual(state.session, [headerSession, pause('other.example')]);

    state.fail = 'session';
    const failed = await state.applyHeaders('hdr-bad', [{ ...headerSession, id: 100001 }]);
    assert.equal(failed.headerFailed, 'hdr-bad');
    assert.deepEqual(state.session, [headerSession, pause('other.example')]);

    delete state.fail;
    assert.deepEqual(await state.apply('block-v3', [loaderRule], [pause('third.example')]), { applied: 'block-v3' });
    assert.deepEqual(state.dynamic, [loaderRule]);
    assert.deepEqual(await state.applyHeaders('hdr-clear', []), { headerApplied: 'hdr-clear' });
    assert.deepEqual(state.session, [pause('third.example')]);
});

test('empty dynamic rules install and clean up session sentinel without keeping agent headers', async () => {
    const state = worker();
    const headerSession = {
        id: 100000, priority: 100,
        action: { type: 'modifyHeaders', requestHeaders: [{ header: 'x-canary-env', operation: 'set', value: 'canary-1' }] },
        condition: { tabIds: [7], resourceTypes: ['main_frame'] },
    };
    assert.deepEqual(await state.apply('empty-block', [], []), { applied: 'empty-block' });
    assert.deepEqual(state.dynamic, []);

    assert.deepEqual(await state.applyHeaders('hdr-1', [headerSession]), { headerApplied: 'hdr-1' });
    assert.equal(state.dynamic.length, 1);
    assert.equal(state.dynamic[0].id, 99999);
    assert.deepEqual(state.session, [headerSession]);

    assert.deepEqual(await state.apply('real-block', [loaderRule], []), { applied: 'real-block' });
    assert.deepEqual(state.dynamic, [loaderRule]);
    assert.deepEqual(state.session, [headerSession]);

    assert.deepEqual(await state.apply('back-to-empty', [], []), { applied: 'back-to-empty' });
    assert.equal(state.dynamic.length, 1);
    assert.equal(state.dynamic[0].id, 99999);

    assert.deepEqual(await state.applyHeaders('hdr-clear', []), { headerApplied: 'hdr-clear' });
    assert.deepEqual(state.dynamic, []);
    assert.deepEqual(state.session, []);

    // Another profile closed to agents receives headerRules: [] with keepSentinel: true,
    // installing only the inert sentinel without ever receiving agent header rules.
    assert.deepEqual(await state.applyHeaders('other-profile-on', [], true), { headerApplied: 'other-profile-on' });
    assert.equal(state.dynamic.length, 1);
    assert.equal(state.dynamic[0].id, 99999);
    assert.deepEqual(state.session, []);
    assert.deepEqual(await state.apply('other-profile-empty', [], []), { applied: 'other-profile-empty' });
    assert.equal(state.dynamic.length, 1);
    assert.equal(state.dynamic[0].id, 99999);
    assert.deepEqual(await state.applyHeaders('other-profile-off', [], false), { headerApplied: 'other-profile-off' });
    assert.deepEqual(state.dynamic, []);
    assert.deepEqual(state.session, []);
});

test('pausing header rules clears active session rules while keeping sentinel warm until resume', async () => {
    const state = worker();
    const headerSession = {
        id: 100000, priority: 100,
        action: { type: 'modifyHeaders', requestHeaders: [{ header: 'x-canary-env', operation: 'set', value: 'canary-1' }] },
        condition: { tabIds: [12], resourceTypes: ['main_frame', 'xmlhttprequest'] },
    };
    assert.deepEqual(await state.apply('empty', [], []), { applied: 'empty' });
    assert.deepEqual(await state.applyHeaders('hdr-active', [headerSession], true), { headerApplied: 'hdr-active' });
    assert.deepEqual(state.session, [headerSession]);
    assert.equal(state.dynamic.length, 1);
    assert.equal(state.dynamic[0].id, 99999);

    // Pausing pushes empty headerRules with keepSentinel=true: strips DNR session rules immediately, keeps sentinel.
    assert.deepEqual(await state.applyHeaders('hdr-paused', [], true), { headerApplied: 'hdr-paused' });
    assert.deepEqual(state.session, []);
    assert.equal(state.dynamic.length, 1);
    assert.equal(state.dynamic[0].id, 99999);

    // Resuming re-applies the exact stored session rule.
    assert.deepEqual(await state.applyHeaders('hdr-resumed', [headerSession], true), { headerApplied: 'hdr-resumed' });
    assert.deepEqual(state.session, [headerSession]);
    assert.equal(state.dynamic.length, 1);

    // Aborting clears both session rules and sentinel.
    assert.deepEqual(await state.applyHeaders('hdr-aborted', [], false), { headerApplied: 'hdr-aborted' });
    assert.deepEqual(state.session, []);
    assert.deepEqual(state.dynamic, []);
});

test('tab probe command replies with the extension tab id', async () => {
    const state = worker();
    assert.deepEqual(state.triggerCommand('cra-tab-probe:abc', { id: 77 }), { tabProbe: 'cra-tab-probe:abc', tabId: 77 });
    state.triggerCommand('unrelated-command', { id: 88 });
    assert.deepEqual(state.replies, [{ tabProbe: 'cra-tab-probe:abc', tabId: 77 }]);
});

test('a header rule without tab IDs is refused and changes nothing (PR #1721)', async () => {
    const state = worker();
    const scoped = {
        id: 100000, priority: 100,
        action: { type: 'modifyHeaders', requestHeaders: [{ header: 'x-canary-env', operation: 'set', value: 'canary-1' }] },
        condition: { tabIds: [42], resourceTypes: ['main_frame'] },
    };
    assert.deepEqual(await state.applyHeaders('hdr-ok', [scoped]), { headerApplied: 'hdr-ok' });
    const before = structuredClone(state.session);
    for (const [label, rule] of [
        ['no tabIds', { ...scoped, id: 100001, condition: { resourceTypes: ['main_frame'] } }],
        ['empty tabIds', { ...scoped, id: 100001, condition: { tabIds: [], resourceTypes: ['main_frame'] } }],
        ['tab -1', { ...scoped, id: 100001, condition: { tabIds: [-1], resourceTypes: ['main_frame'] } }],
        ['excludedTabIds', { ...scoped, id: 100001, condition: { tabIds: [42], excludedTabIds: [1], resourceTypes: ['main_frame'] } }],
        ['ad-block id range', { ...scoped, id: 5 }],
        ['not modifyHeaders', { ...scoped, id: 100001, action: { type: 'block' } }],
    ]) {
        const reply = await state.applyHeaders('hdr-' + label, [scoped, rule]);
        assert.equal(reply.headerFailed, 'hdr-' + label, label);
        assert.deepEqual(state.session, before, label);
    }
});

test('a header rule that changes a protected header is refused and changes nothing (PR #1721)', async () => {
    const state = worker();
    const rule = (side, header) => ({
        id: 100000, priority: 100,
        action: { type: 'modifyHeaders', [side]: [{ header, operation: 'set', value: 'x' }] },
        condition: { tabIds: [42], resourceTypes: ['main_frame'] },
    });
    assert.deepEqual(await state.applyHeaders('hdr-ok', [rule('responseHeaders', 'X-Canary-Env')]), { headerApplied: 'hdr-ok' });
    const before = structuredClone(state.session);
    for (const [side, header] of [
        ['responseHeaders', 'Access-Control-Expose-Headers'], ['responseHeaders', 'X-Content-Type-Options'],
        ['responseHeaders', 'Permissions-Policy'], ['responseHeaders', 'Content-Security-Policy'],
        ['responseHeaders', 'Access-Control-Allow-Origin'], ['responseHeaders', 'Set-Cookie'],
        ['requestHeaders', 'Cookie'], ['requestHeaders', 'Origin'], ['requestHeaders', 'Sec-Fetch-Site'],
    ]) {
        const reply = await state.applyHeaders('hdr-' + header, [rule(side, header)]);
        assert.equal(reply.headerFailed, 'hdr-' + header, header);
        assert.deepEqual(state.session, before, header);
    }
});

function timedWorker() {
    const state = {
        dynamic: [], session: [], scripts: [], cache: {}, replies: [],
        connects: 0, disconnects: 0, alarms: [], now: 1000,
    };
    let receive;
    let onDisconnect;
    let onCommand;
    let nextTimer = 1;
    const timers = new Map();
    const event = { addListener() {} };
    function makePort() {
        state.connects++;
        let closed = false;
        return {
            onMessage: { addListener(fn) { receive = fn; } },
            onDisconnect: { addListener(fn) { onDisconnect = fn; } },
            postMessage(message) { state.replies.push(structuredClone(message)); },
            disconnect() {
                if (closed) return;
                closed = true;
                state.disconnects++;
                if (onDisconnect) onDisconnect();
            },
        };
    }
    const runtime = vm.createContext({
        console: { error() {}, warn() {} }, TextDecoder, atob,
        Date: { now: () => state.now },
        setTimeout(fn, ms) {
            const id = nextTimer++;
            timers.set(id, { at: state.now + ms, fn });
            return id;
        },
        clearTimeout(id) { timers.delete(id); },
        chrome: {
            runtime: { connectNative: () => makePort(), onStartup: event, onInstalled: event },
            alarms: { onAlarm: event, create(name, info) { state.alarms.push({ name, info }); } },
            commands: { onCommand: { addListener(fn) { onCommand = fn; } } },
            scripting: {
                getRegisteredContentScripts: async () => state.scripts,
                registerContentScripts: async next => { state.scripts = structuredClone(next); },
                unregisterContentScripts: async () => { state.scripts = []; },
                updateContentScripts: async ([next]) => { state.scripts = [{ ...state.scripts[0], ...next }]; },
            },
            declarativeNetRequest: {
                getDynamicRules: async () => state.dynamic, getSessionRules: async () => state.session,
                updateDynamicRules: async next => {
                    const remove = new Set(next.removeRuleIds || []);
                    state.dynamic = state.dynamic.filter(r => !remove.has(r.id)).concat(structuredClone(next.addRules || []));
                },
                updateSessionRules: async next => {
                    const remove = new Set(next.removeRuleIds || []);
                    state.session = state.session.filter(r => !remove.has(r.id)).concat(structuredClone(next.addRules || []));
                },
            },
            storage: { session: {
                get: async () => state.cache,
                remove: async key => { delete state.cache[key]; },
                set: async fields => { state.cache = structuredClone(fields); },
            } },
        },
    });
    vm.runInContext(source, runtime);
    state.advance = ms => {
        state.now += ms;
        for (const [id, t] of [...timers.entries()]) {
            if (t.at <= state.now) { timers.delete(id); t.fn(); }
        }
    };
    state.apply = async (revision, rules = [loaderRule], siteExceptions = []) => {
        receive({ revision });
        const payload = Buffer.from(JSON.stringify({ revision, rules, siteExceptions }));
        receive({ id: revision, chunk: payload.toString('base64') });
        receive({ id: revision, done: true });
        await vm.runInContext('updates', runtime);
        return state.replies.at(-1);
    };
    state.applyHeaders = async (headerRevision, headerRules = [], keepSentinel = false) => {
        receive({ headerRevision });
        const payload = Buffer.from(JSON.stringify({ headerRevision, headerRules, keepSentinel }));
        receive({ headerId: headerRevision, chunk: payload.toString('base64') });
        receive({ headerId: headerRevision, done: true });
        await vm.runInContext('updates', runtime);
        return state.replies.at(-1);
    };
    state.triggerCommand = (command, tab) => { if (onCommand) onCommand(command, tab); };
    state.dropPort = () => { if (onDisconnect) onDisconnect(); };
    return state;
}

test('disconnects native port when idle without scheduling reconnect alarm and wakes on cra-filter-sync', async () => {
    const state = timedWorker();
    assert.equal(state.connects, 1);
    assert.deepEqual(await state.apply('rev-1'), { applied: 'rev-1' });
    state.advance(4999);
    assert.equal(state.disconnects, 0);
    state.advance(1);
    assert.equal(state.disconnects, 1);
    assert.deepEqual(state.alarms, []);

    state.triggerCommand('cra-filter-sync', { id: 5 });
    assert.equal(state.connects, 2);
    assert.deepEqual(await state.apply('rev-2', [], []), { applied: 'rev-2' });
    state.advance(5000);
    assert.equal(state.disconnects, 2);
    assert.deepEqual(state.alarms, []);
});

test('unexpected disconnect still schedules reconnect alarm', async () => {
    const state = timedWorker();
    state.dropPort();
    assert.equal(state.alarms.length, 1);
    assert.equal(state.alarms[0].name, 'reconnect');
});

test('active browser_headers and tab probes hold port open until cleared', async () => {
    const state = timedWorker();
    const headerSession = {
        id: 100000, priority: 100,
        action: { type: 'modifyHeaders', requestHeaders: [{ header: 'x-canary-env', operation: 'set', value: '1' }] },
        condition: { tabIds: [11], resourceTypes: ['main_frame'] },
    };
    assert.deepEqual(await state.apply('rev-1'), { applied: 'rev-1' });
    state.triggerCommand('cra-tab-probe:tok1', { id: 11 });
    state.advance(5000);
    assert.equal(state.disconnects, 0);

    assert.deepEqual(await state.applyHeaders('hdr-1', [headerSession], true), { headerApplied: 'hdr-1' });
    state.advance(30000);
    assert.equal(state.disconnects, 0);

    assert.deepEqual(await state.applyHeaders('hdr-clear', [], false), { headerApplied: 'hdr-clear' });
    state.advance(5000);
    assert.equal(state.disconnects, 1);
    assert.deepEqual(state.alarms, []);
});

test('skips dynamic DNR re-index after restart when local cache and rule counts match, reconciles when dropped', async () => {
    const persistent = { dynamic: [], local: {}, scripts: [] };
    function restartedWorker() {
        const state = { session: [], sessionCache: {}, replies: [], dynamicUpdates: 0 };
        let receive;
        const event = { addListener() {} };
        const port = {
            onMessage: { addListener(fn) { receive = fn; } }, onDisconnect: event,
            postMessage(message) { state.replies.push(structuredClone(message)); },
        };
        const runtime = vm.createContext({
            console: { error() {}, warn() {} }, TextDecoder, atob, chrome: {
                runtime: { connectNative: () => port, onStartup: event, onInstalled: event },
                alarms: { onAlarm: event },
                commands: { onCommand: event },
                scripting: {
                    getRegisteredContentScripts: async () => persistent.scripts,
                    registerContentScripts: async next => { persistent.scripts = structuredClone(next); },
                    unregisterContentScripts: async () => { persistent.scripts = []; },
                    updateContentScripts: async ([next]) => { persistent.scripts = [{ ...persistent.scripts[0], ...next }]; },
                },
                declarativeNetRequest: {
                    getDynamicRules: async () => persistent.dynamic,
                    getSessionRules: async () => state.session,
                    updateDynamicRules: async next => {
                        state.dynamicUpdates++;
                        const remove = new Set(next.removeRuleIds || []);
                        persistent.dynamic = persistent.dynamic.filter(r => !remove.has(r.id)).concat(structuredClone(next.addRules || []));
                    },
                    updateSessionRules: async next => {
                        const remove = new Set(next.removeRuleIds || []);
                        state.session = state.session.filter(r => !remove.has(r.id)).concat(structuredClone(next.addRules || []));
                    },
                },
                storage: {
                    session: {
                        get: async () => state.sessionCache,
                        remove: async key => { delete state.sessionCache[key]; },
                        set: async fields => { Object.assign(state.sessionCache, structuredClone(fields)); },
                    },
                    local: {
                        get: async () => persistent.local,
                        remove: async keys => { for (const k of Array.isArray(keys) ? keys : [keys]) delete persistent.local[k]; },
                        set: async fields => { Object.assign(persistent.local, structuredClone(fields)); },
                    },
                },
            },
        });
        vm.runInContext(source, runtime);
        state.apply = async (revision, rules = [loaderRule], siteExceptions = [pause('new.example')]) => {
            receive({ revision });
            const payload = Buffer.from(JSON.stringify({ revision, rules, siteExceptions }));
            receive({ id: revision, chunk: payload.toString('base64') });
            receive({ id: revision, done: true });
            await vm.runInContext('updates', runtime);
            return state.replies.at(-1);
        };
        return state;
    }

    // First launch applies dynamic rules and persists revision metadata in chrome.storage.local.
    const first = restartedWorker();
    assert.deepEqual(await first.apply('rev-same'), { applied: 'rev-same' });
    assert.equal(first.dynamicUpdates, 1);
    assert.equal(persistent.local.appliedDynamicRevision, 'rev-same');

    // Second launch (session storage cleared, dynamic rules + local storage intact) skips updateDynamicRules
    // while still restoring session siteExceptions and reporting dynamicReused.
    const second = restartedWorker();
    assert.deepEqual(await second.apply('rev-same'), { applied: 'rev-same', dynamicReused: true });
    assert.equal(second.dynamicUpdates, 0);
    assert.deepEqual(second.session, [pause('new.example')]);

    // If Chromium dropped dynamic rules across restart, worker detects the mismatch and re-applies.
    persistent.dynamic = [];
    const third = restartedWorker();
    assert.deepEqual(await third.apply('rev-same'), { applied: 'rev-same' });
    assert.equal(third.dynamicUpdates, 1);
    assert.deepEqual(persistent.dynamic, [loaderRule]);
});
