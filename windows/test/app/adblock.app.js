'use strict';
// Ad blocking on real pages: requests, hidden boxes, scriptlets, ad tabs, and the pause.
const { describe, test } = require('node:test');
const assert = require('node:assert');
const { launch } = require('./app');

const pages = {
  '/': `<title>News</title><script>window.seenByPage = window.adsOff === true;</script>
    <div class="promo">promo</div><div class="ad-banner">banner</div><p id="text">text</p><script src="//ads.tracker.test:PORT/ad.js"></script>`,
  '/ad.js': { type: 'text/javascript', body: 'window.adRan = true;' },
};
const lists = {
  'Blocklists/easylist.txt': '||tracker.test^$third-party\n##.ad-banner\nnews.test##.promo\nnews.test##+js(ads-off)\n||popads.test^$popup\n',
  'Blocklists/scriptlets-5ce0ce483f0e.json': JSON.stringify({ redirects: [], scriptlets: [{ name: 'ads-off.js', aliases: [], body: 'function adsOff() { window.adsOff = true; }', dependencies: [], executionWorld: 'MAIN', requiresTrust: false }] }),
};
const withPort = (c) => { pages['/'] = pages['/'].replace(/tracker\.test:(PORT|\d+)/, `tracker.test:${c.port}`); };
const hidden = (p, sel) => p.waitForFunction((s) => getComputedStyle(document.querySelector(s)).display === 'none', sel);
const ready = (c, on = true) => c.settled(on ? "S.adblock.state === 'on' && S.adblock.rules > 0" : "S.adblock.state === 'off'");

// Two at a time: each test is an app of its own, and most of its time is the launch.
describe('adblock', { concurrency: 2 }, () => {
  test('Strict blocks the request, hides the boxes and runs the scriptlet before the page', async (t) => {
    const c = await launch(t, { pages, files: lists, sidebar: { settings: { adBlock: 'strict' } } });
    withPort(c); await ready(c);
    const p = await c.open(c.url('news.test'));
    assert.equal(await p.evaluate(() => window.adRan), undefined);
    assert.ok(!c.asked.some((u) => u.includes('ads.tracker.test')), 'the ad was asked for');
    assert.equal(await p.evaluate(() => window.seenByPage), true, 'the scriptlet ran after the page');
    await hidden(p, '.promo');
    await hidden(p, '.ad-banner');
    assert.notEqual(await p.evaluate(() => getComputedStyle(document.querySelector('#text')).display), 'none');
    await p.evaluate(() => { const d = document.createElement('div'); d.className = 'late ad-banner'; document.body.append(d); });
    await hidden(p, '.late');

    // An ad tab stays shut, a real one opens.
    const before = (await c.tabs()).length;
    await p.evaluate((port) => { window.open(`http://popads.test:${port}/x`); window.open('/article'); }, c.port);
    await c.page(c.url('news.test', '/article'));
    assert.equal((await c.tabs()).length, before + 1);
  });

  test('paused on a site, its ads are back; elsewhere they stay away', async (t) => {
    const c = await launch(t, { pages, files: lists, sidebar: { settings: { adBlock: 'strict' } } });
    withPort(c); await ready(c);
    const p = await c.open(c.url('news.test'));
    await c.cmd('toggleAdPause');
    await p.waitForFunction(() => window.adRan === true);
    assert.deepEqual(await c.side.evaluate('S.settings.adBlockPaused'), ['news.test']);
    const other = await c.open(c.url('other.test'));
    assert.equal(await other.evaluate(() => window.adRan), undefined);
  });

  test('on by default as Standard, and Off lets everything through', async (t) => {
    const c = await launch(t, { pages, files: lists });
    withPort(c); await ready(c);
    assert.equal(await c.side.evaluate('S.adblock.level'), 'standard');
    assert.ok(await c.side.evaluate('S.adblock.rules') > 20000, 'the lists that ship with Cra');
    await c.cmd('setSetting', 'adBlock', 'off');
    await ready(c, false);
    const p = await c.open(c.url('news.test'));
    await p.waitForFunction(() => window.adRan === true);
  });
});
