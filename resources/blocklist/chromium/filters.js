// Chromium loads this code from the signed app. The native host sends only
// the selected rule snapshot and never receives browsing URLs.
let port;
let resetIdle;
let updates = Promise.resolve();
let sentinelNeeded = false;
let hasHeaderRules = false;
let probeHoldUntil = 0;

const IDLE_DISCONNECT_MS = 5000;
const PROBE_GRACE_MS = 10000;
const SYNC_COMMAND = 'cra-filter-sync';

// Install the recovery handler only for selections that block this SDK across sites.
// Exact host exclusions mirror the top-level pause for the network filters.
const loaderID = 'adshield-load-error';
function loaderSettings(snapshot) {
    const pauses = new Set((snapshot.siteExceptions || []).flatMap(rule => rule.condition.requestDomains || []));
    const excludeMatches = new Set(Array.from(pauses, host => `*://${host}/*`));
    let blocksLoader = false;
    // Outside these domain subtrees an exception allows the loader.
    let remainingHosts;
    const within = (host, root) => host === root || host.endsWith('.' + root);
    for (const { action, condition } of snapshot.rules) {
        if (action.type === 'allowAllRequests') {
            // Frame exceptions apply to their descendant requests too. A document
            // pattern without a bounded host cannot safely scope a registration.
            if (!condition.requestDomains?.length) return null;
            for (const host of condition.requestDomains) excludeMatches.add(`*://*.${host}/*`);
            continue;
        }
        if (condition.domainType === 'firstParty'
            || (condition.resourceTypes && !condition.resourceTypes.includes('script'))
            || condition.excludedResourceTypes?.includes('script')) continue;
        const domainRule = condition.requestDomains?.includes('html-load.com');
        if (action.type === 'allow' && (domainRule || condition.urlFilter?.startsWith('||html-load.com/'))) {
            // Respect an explicit loader exception even if it only allows some SDK paths.
            if (!condition.initiatorDomains?.length) {
                const roots = condition.excludedInitiatorDomains || [];
                if (!roots.length) return null;
                if (!remainingHosts) remainingHosts = roots;
                else {
                    const intersection = new Set();
                    for (const a of remainingHosts) for (const b of roots) {
                        if (within(a, b)) intersection.add(a);
                        else if (within(b, a)) intersection.add(b);
                    }
                    remainingHosts = [...intersection];
                }
                continue;
            }
            for (const host of condition.initiatorDomains) excludeMatches.add(`*://*.${host}/*`);
        }
        if (action.type === 'block' && domainRule && !condition.urlFilter
            && !condition.initiatorDomains && !condition.excludedInitiatorDomains) blocksLoader = true;
    }
    if (!blocksLoader || remainingHosts?.length === 0) return null;
    return {
        id: loaderID, matches: remainingHosts ? remainingHosts.map(host => `*://*.${host}/*`).sort() : ['http://*/*', 'https://*/*'], excludeMatches: [...excludeMatches].sort(),
        js: ['adshield.js'], runAt: 'document_start',
    };
}

async function setLoader(previous, next) {
    const scripting = chrome.scripting;
    if (previous && !next) await scripting.unregisterContentScripts({ ids: [loaderID] });
    else if (!previous && next) await scripting.registerContentScripts([next]);
    else if (previous && next) {
        const oldHosts = [...(previous.excludeMatches || [])].sort();
        if (JSON.stringify(oldHosts) !== JSON.stringify(next.excludeMatches || [])
            || JSON.stringify([...(previous.matches || [])].sort()) !== JSON.stringify([...next.matches].sort())) {
            await scripting.updateContentScripts([{ id: loaderID, matches: next.matches, excludeMatches: next.excludeMatches || [] }]);
        }
    }
}

const HEADER_RULE_ID_START = 100000;
// Bridge's profileIsStartingFilters waits on kDynamicRulesetID when the bundled filter is active;
// keep one inert .invalid sentinel while session header rules are active without ad-block dynamic rules.
const SESSION_SENTINEL_ID = 99999;
const SESSION_SENTINEL_RULE = {
    id: SESSION_SENTINEL_ID,
    priority: 1,
    action: { type: 'allow' },
    condition: { requestDomains: ['cra-session-sentinel.invalid'], resourceTypes: ['other'] },
};

function replacement(old, next) {
    return { removeRuleIds: old.map(rule => rule.id), addRules: next };
}

async function applySnapshot(snapshot) {
    const { revision, rules = [], siteExceptions = [] } = snapshot;
    const storage = chrome.storage.session;
    const localStorage = chrome.storage && chrome.storage.local;
    if ((await storage.get('appliedFilterRevision')).appliedFilterRevision === revision) return false;
    const dnr = chrome.declarativeNetRequest;
    const [dynamic, session, registered, localState] = await Promise.all([
        dnr.getDynamicRules(), dnr.getSessionRules(),
        chrome.scripting.getRegisteredContentScripts({ ids: [loaderID] }),
        localStorage ? localStorage.get(['appliedDynamicRevision', 'appliedDynamicCount']).catch(() => ({})) : Promise.resolve({}),
    ]);
    // Keep runtime browser_headers session rules (id >= HEADER_RULE_ID_START) untouched.
    const existingExceptions = session.filter(rule => rule.id < HEADER_RULE_ID_START);
    hasHeaderRules = session.some(rule => rule.id >= HEADER_RULE_ID_START);
    const needSentinel = sentinelNeeded || hasHeaderRules;
    const nextDynamic = rules.length || !needSentinel ? rules : [SESSION_SENTINEL_RULE];
    const loader = loaderSettings(snapshot);
    const dynamicUnchanged = Boolean(
        localStorage &&
        localState &&
        localState.appliedDynamicRevision === revision &&
        localState.appliedDynamicCount === nextDynamic.length &&
        dynamic.length === nextDynamic.length &&
        (nextDynamic.length === 0 || (
            dynamic[0] && nextDynamic[0] && dynamic[0].id === nextDynamic[0].id &&
            dynamic[dynamic.length - 1] && nextDynamic[nextDynamic.length - 1] &&
            dynamic[dynamic.length - 1].id === nextDynamic[nextDynamic.length - 1].id
        ))
    );
    // Invalidate before changing anything. After an interrupted service worker
    // the next connection reconciles all three parts against Chromium itself.
    await storage.remove('appliedFilterRevision');
    if (!dynamicUnchanged && localStorage) {
        try { await localStorage.remove(['appliedDynamicRevision', 'appliedDynamicCount']); } catch (_) {}
    }
    await setLoader(registered[0], loader);
    let changedSession = false;
    try {
        if (existingExceptions.length || siteExceptions.length) {
            await dnr.updateSessionRules(replacement(existingExceptions, siteExceptions));
            changedSession = true;
        }
        // Chromium applies each DNR update atomically. Commit persistent rules last,
        // skipping full teardown/re-index when the exact same dynamic rules survived restart.
        if (!dynamicUnchanged) {
            await dnr.updateDynamicRules(replacement(dynamic, nextDynamic));
        }
    } catch (error) {
        try {
            if (changedSession) await dnr.updateSessionRules(replacement(siteExceptions, existingExceptions));
        } finally {
            await setLoader(loader, registered[0]);
        }
        throw error;
    }
    if (!dynamicUnchanged && localStorage) {
        try { await localStorage.set({ appliedDynamicRevision: revision, appliedDynamicCount: nextDynamic.length }); }
        catch (error) { console.warn('Cra filter dynamic revision cache:', error.message); }
    }
    // A cache write failure only means the next connection will reconcile again.
    try { await storage.set({ appliedFilterRevision: revision }); }
    catch (error) { console.warn('Cra filter revision cache:', error.message); }
    return dynamicUnchanged;
}

// An agent's header rule reaches only the tabs it names (PR #1721): one without tab IDs would change
// every tab in the profile, so the worker refuses it whatever the app sent.
function scopedHeaderRule(rule) {
    const tabIds = rule && rule.condition && rule.condition.tabIds;
    return Number.isInteger(rule && rule.id) && rule.id >= HEADER_RULE_ID_START
        && rule.action && rule.action.type === 'modifyHeaders'
        && Array.isArray(tabIds) && tabIds.length > 0 && tabIds.every(id => Number.isInteger(id) && id > 0)
        && !rule.condition.excludedTabIds;
}

// The same headers BrowserHeaders.swift refuses: the worker refuses them too, whatever the app sent.
const FORBIDDEN_REQUEST_HEADERS = new Set([
    'host', 'content-length', 'transfer-encoding', 'connection', 'keep-alive', 'upgrade', 'te',
    'cookie', 'authorization', 'proxy-authorization', 'origin', 'referer',
]);
const FORBIDDEN_RESPONSE_HEADERS = new Set([
    'transfer-encoding', 'connection', 'keep-alive', 'upgrade', 'set-cookie',
    'content-security-policy', 'content-security-policy-report-only', 'access-control-expose-headers',
    'x-frame-options', 'x-content-type-options', 'permissions-policy', 'strict-transport-security',
    'cross-origin-opener-policy', 'cross-origin-embedder-policy', 'cross-origin-resource-policy',
    'clear-site-data', 'location', 'refresh',
]);

function allowedHeaders(rule) {
    const names = list => (Array.isArray(list) ? list : []).map(entry => String(entry && entry.header).toLowerCase());
    return names(rule.action.requestHeaders).every(name => !FORBIDDEN_REQUEST_HEADERS.has(name) && !name.startsWith('sec-'))
        && names(rule.action.responseHeaders).every(name =>
            !FORBIDDEN_RESPONSE_HEADERS.has(name) && !name.startsWith('access-control-allow-'));
}

async function applyHeaderRules(headerRules, keepSentinel = false) {
    if (!headerRules.every(scopedHeaderRule)) throw new Error('Header rule without tab scope');
    if (!headerRules.every(allowedHeaders)) throw new Error('Header rule changes a protected header');
    const dnr = chrome.declarativeNetRequest;
    const [session, dynamic] = await Promise.all([dnr.getSessionRules(), dnr.getDynamicRules()]);
    const existingHeaders = session.filter(rule => rule.id >= HEADER_RULE_ID_START);
    if (existingHeaders.length || headerRules.length) {
        await dnr.updateSessionRules(replacement(existingHeaders, headerRules));
    }
    hasHeaderRules = headerRules.length > 0;
    sentinelNeeded = Boolean(keepSentinel || hasHeaderRules);
    const hasSentinel = dynamic.some(rule => rule.id === SESSION_SENTINEL_ID);
    const hasBlockRules = dynamic.some(rule => rule.id !== SESSION_SENTINEL_ID);
    const localStorage = chrome.storage && chrome.storage.local;
    if (sentinelNeeded && !hasBlockRules && !hasSentinel) {
        if (localStorage) {
            try { await localStorage.remove(['appliedDynamicRevision', 'appliedDynamicCount']); } catch (_) {}
        }
        await dnr.updateDynamicRules({ removeRuleIds: [], addRules: [SESSION_SENTINEL_RULE] });
    } else if (!sentinelNeeded && hasSentinel) {
        if (localStorage) {
            try { await localStorage.remove(['appliedDynamicRevision', 'appliedDynamicCount']); } catch (_) {}
        }
        await dnr.updateDynamicRules({ removeRuleIds: [SESSION_SENTINEL_ID], addRules: [] });
    }
}

function connect() {
    if (port) {
        if (resetIdle) resetIdle();
        return;
    }
    const connection = chrome.runtime.connectNative('dk.kildahl.cra.filters');
    port = connection;
    let revision;
    let decoder;
    let parts;
    let headerRevision;
    let headerDecoder;
    let headerParts;
    let idleTimer;
    let intentionalDisconnect = false;
    let inFlight = 0;

    function clearIdle() {
        if (idleTimer && typeof clearTimeout === 'function') {
            clearTimeout(idleTimer);
        }
        idleTimer = undefined;
    }

    // Release the native port once idle so Chromium can suspend the MV3 service worker
    // while DNR rules stay active in C++. Keep it open while browser_headers is active.
    function scheduleIdleDisconnect(delay = IDLE_DISCONNECT_MS) {
        clearIdle();
        if (typeof setTimeout !== 'function') return;
        if (port !== connection || inFlight > 0 || sentinelNeeded || hasHeaderRules) return;
        const wait = Math.max(delay, probeHoldUntil - Date.now());
        idleTimer = setTimeout(() => {
            idleTimer = undefined;
            if (port !== connection || inFlight > 0 || sentinelNeeded || hasHeaderRules) return;
            const remaining = probeHoldUntil - Date.now();
            if (remaining > 0) {
                scheduleIdleDisconnect(remaining);
                return;
            }
            intentionalDisconnect = true;
            port = undefined;
            if (typeof connection.disconnect === 'function') connection.disconnect();
        }, wait);
    }
    resetIdle = () => {
        if (port === connection) scheduleIdleDisconnect();
    };

    function enqueue(id, task) {
        const current = () => port === connection && revision === id;
        inFlight++;
        updates = updates.then(async () => {
            if (current()) await task(current);
        }).catch(error => {
            console.error('Cra network filters:', error.message);
            if (current()) connection.postMessage({ failed: id });
        }).finally(() => {
            inFlight--;
            scheduleIdleDisconnect();
        });
    }

    function enqueueHeaders(id, task) {
        const current = () => port === connection && headerRevision === id;
        inFlight++;
        updates = updates.then(async () => {
            if (current()) await task(current);
        }).catch(error => {
            console.error('Cra header rules:', error.message);
            if (current()) connection.postMessage({ headerFailed: id, error: String(error && error.message || error).slice(0, 200) });
        }).finally(() => {
            inFlight--;
            scheduleIdleDisconnect();
        });
    }

    connection.onMessage.addListener(message => {
        clearIdle();
        if (message.revision) {
            revision = message.revision;
            decoder = new TextDecoder();
            parts = [];
        } else if (message.id === revision && parts) {
            if (message.chunk) {
                const bytes = Uint8Array.from(atob(message.chunk), ch => ch.charCodeAt(0));
                parts.push(decoder.decode(bytes, { stream: true }));
            } else if (message.done) {
                parts.push(decoder.decode());
                const json = parts.join('');
                const id = revision;
                parts = undefined;
                enqueue(id, async current => {
                    const snapshot = JSON.parse(json);
                    if (snapshot.revision !== id) throw new Error('Unexpected filter revision');
                    const dynamicReused = await applySnapshot(snapshot);
                    if (current()) {
                        connection.postMessage(dynamicReused ? { applied: id, dynamicReused: true } : { applied: id });
                    }
                });
            } else if (message.error) {
                parts = undefined;
                connection.postMessage({ failed: revision });
            }
        } else if (message.headerRevision) {
            headerRevision = message.headerRevision;
            headerDecoder = new TextDecoder();
            headerParts = [];
        } else if (message.headerId === headerRevision && headerParts) {
            if (message.chunk) {
                const bytes = Uint8Array.from(atob(message.chunk), ch => ch.charCodeAt(0));
                headerParts.push(headerDecoder.decode(bytes, { stream: true }));
            } else if (message.done) {
                headerParts.push(headerDecoder.decode());
                const json = headerParts.join('');
                const id = headerRevision;
                headerParts = undefined;
                enqueueHeaders(id, async current => {
                    const payload = JSON.parse(json);
                    if (payload.headerRevision !== id) throw new Error('Unexpected header revision');
                    await applyHeaderRules(payload.headerRules || [], Boolean(payload.keepSentinel));
                    if (current()) connection.postMessage({ headerApplied: id });
                });
            } else if (message.error) {
                headerParts = undefined;
                connection.postMessage({ headerFailed: headerRevision, error: 'Header stream error' });
            }
        }
    });
    connection.onDisconnect.addListener(() => {
        clearIdle();
        void chrome.runtime.lastError;
        if (port === connection) {
            port = undefined;
            resetIdle = undefined;
        }
        if (!intentionalDisconnect) {
            chrome.alarms.create('reconnect', { delayInMinutes: 0.5 });
        }
    });
}
if (chrome.commands && chrome.commands.onCommand) {
    chrome.commands.onCommand.addListener((command, tab) => {
        if (typeof command !== 'string') return;
        if (command === SYNC_COMMAND) {
            connect();
            return;
        }
        if (!command.startsWith('cra-tab-probe:')) return;
        const tabId = tab && typeof tab.id === 'number' ? tab.id : -1;
        probeHoldUntil = Date.now() + PROBE_GRACE_MS;
        connect();
        if (port) {
            try { port.postMessage({ tabProbe: command, tabId }); } catch (_) {}
        }
    });
}
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
chrome.alarms.onAlarm.addListener(connect);
connect();
