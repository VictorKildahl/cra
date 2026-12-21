'use strict';
// What a person must not lose, and what a page must not reach, in the real app.
const { describe, test } = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const { launch } = require('./app');

// Two at a time: each test is an app of its own, and most of its time is the launch.
describe('safety', { concurrency: 2 }, () => {
  test("a site that can't be reached keeps its address, and says why", async (t) => {
    const c = await launch(t);
    const dead = 'http://127.0.0.1:9/inbox';
    await c.cmd('open', { kind: 'go', url: dead }, 'new');
    const p = await c.page(/chrome-error|127\.0\.0\.1:9/);
    await p.waitForFunction(() => /Can't open this page/.test(document.body.innerText));
    assert.equal((await c.active()).url, dead);
    await c.until('the saved sidebar', () => { try { return fs.readFileSync(path.join(c.dir, 'sidebar.json'), 'utf8').includes(dead); } catch { return false; } });
    assert.ok(!fs.readFileSync(path.join(c.dir, 'sidebar.json'), 'utf8').includes('data:text/html'));
  });

  test('a page sees the permission it was given', async (t) => {
    const c = await launch(t, { sidebar: (port) => ({ settings: { permissions: { [`http://127.0.0.1:${port} notifications`]: true } } }) });
    const p = await c.open(c.url('127.0.0.1'));
    assert.equal(await p.evaluate(() => Notification.permission), 'granted');
  });

  test("a web page never gets the bridge, not even over an Easel's address, and can't open files", async (t) => {
    const c = await launch(t, { sidebar: { easels: [{ id: 'e1', title: 'Board', items: [] }] } });
    await c.cmd('openEasel', 'e1');
    const easel = await c.page('cra://easel/e1');
    assert.equal(await easel.evaluate(() => typeof window.cra), 'object');
    await c.cmd('open', { kind: 'go', url: c.url('site.test') }, 'edit');
    const web = await c.page(c.url('site.test'));
    await web.waitForLoadState();
    assert.equal(await web.evaluate(() => typeof window.cra), 'undefined');
    const before = (await c.tabs()).length;
    await web.evaluate(() => { window.open('file:///C:/Windows/win.ini'); window.open('cra://easel/e1'); window.open('/next'); });
    await c.page(c.url('site.test', '/next'));
    assert.equal((await c.tabs()).length, before + 1, 'only the web page opened');
  });

  test('a damaged sidebar.json comes back from the last launch, and is kept', async (t) => {
    const good = { spaces: [{ id: 's1', title: 'Mes espaces', pinned: [], today: [] }] };
    const c = await launch(t, { files: { 'sidebar.json': '{"spaces":[{"title":"Mes esp', 'sidebar.backup.json': JSON.stringify(good) } });
    assert.equal(await c.side.evaluate('S.spaces[0].title'), 'Mes espaces');
    assert.equal(fs.readdirSync(c.dir).filter((f) => /^sidebar\.broken-\d+\.json$/.test(f)).length, 1);
  });
});
