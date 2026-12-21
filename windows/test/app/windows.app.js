'use strict';
// Windows and pages closing: by you, or by themselves (window.close(), as a sign-in page does when
// it is done). An error there stops Cra at a box, so each test ends by asking whether it still answers.
const { describe, test } = require('node:test');
const assert = require('node:assert');
const { launch } = require('./app');

const closing = (p) => p.evaluate(() => { setTimeout(() => window.close(), 50); });
const alive = (c) => Promise.race([c.app.evaluate(() => true), new Promise((r) => setTimeout(r, 4000, false).unref())]);

describe('closing', { concurrency: 2 }, () => {
  test('a tab goes with its page, and Cra shows the one before', async (t) => {
    const c = await launch(t);
    await c.open(c.url('one.test')); const p = await c.open(c.url('two.test'));
    await closing(p);
    await c.settled(`!S.spaces.some((s) => s.today.some((x) => x.url.includes('two.test')))`);
    assert.ok(await alive(c), 'Cra stopped at an error');
    assert.match((await c.active()).url, /one\.test/);
  });

  test('closing a Little Window leaves Cra running', async (t) => {
    const c = await launch(t);
    await c.app.evaluate(({ app }, u) => { app.emit('second-instance', {}, ['Cra.exe', '--', u]); }, c.url('three.test'));
    await c.page(c.url('three.test')); await c.page(/little\.html/);
    await c.app.evaluate(({ BrowserWindow }) => { BrowserWindow.getAllWindows().find((w) => /little\.html/.test(w.webContents.getURL())).close(); });
    await c.until('the Little Window to close', () => !c.app.windows().some((w) => /little\.html/.test(w.url())));
    assert.ok(await alive(c), 'Cra stopped at an error');
  });

  test('a Peek and a Little Window go with their page', async (t) => {
    const c = await launch(t);
    const p = await c.open(c.url('one.test'));
    await p.evaluate((u) => { document.body.innerHTML = `<a id="a" href="${u}">two</a>`; }, c.url('two.test'));
    await p.click('#a', { modifiers: ['Shift'] });
    await closing(await c.page(c.url('two.test')));
    await c.until('Peek to close', () => !c.app.windows().some((w) => /peek\.html/.test(w.url())));
    assert.ok(await alive(c), 'Cra stopped at an error, closing Peek');

    await c.app.evaluate(({ app }, u) => { app.emit('second-instance', {}, ['Cra.exe', '--', u]); }, c.url('three.test'));
    await closing(await c.page(c.url('three.test')));
    await c.until('the Little Window to close', () => !c.app.windows().some((w) => /little\.html/.test(w.url())));
    assert.ok(await alive(c), 'Cra stopped at an error, closing the Little Window');
    assert.match((await c.active()).url, /one\.test/);
  });
});
