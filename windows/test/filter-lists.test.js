'use strict';
const test = require('node:test');
const assert = require('node:assert');
const vm = require('node:vm');
const F = require('../src/filter-lists');

test('a hosts file blocks its domains inside other sites', () => {
  assert.deepEqual(F.hostRules('# comment\n127.0.0.1 ads.example.org\n0.0.0.0 t.example # why\ntracker.example.net\r\n\nlocalhost\n127.0.0.1 localhost\n<html>'),
    ['||ads.example.org^$third-party', '||t.example^$third-party', '||tracker.example.net^$third-party']);
});

test("Standard takes only YouTube's rules from uBlock's lists", () => {
  const list = [
    '! youtube.com notes', 'youtube.com##+js(json-prune, ads)', 'www.youtube.com,example.org#@#.x', 'm.youtube.com##.promo', 'notyoutube.com##.y',
    'example.org##+js(foo, youtube.com)', '||youtube.com/api/stats/ads$xhr', '||ads.example^$domain=youtube.com|a.b', '||ads.example^', '##.ad',
  ].join('\n');
  assert.deepEqual(F.youtubeRules(list), [
    'youtube.com##+js(json-prune, ads)', 'www.youtube.com,example.org#@#.x', 'm.youtube.com##.promo', '||youtube.com/api/stats/ads$xhr', '||ads.example^$domain=youtube.com|a.b',
  ]);
});

test('pop-up rules keep who they apply to, not what else they block', () => {
  assert.deepEqual(F.popupRules([
    '||pop.example^$popup', '/earn.php?z=$popup,subdocument', '||a.example^$popup,third-party,domain=b.c', '@@||good.example^$popup', '||not.example^$script', '##.popup', '! x$popup', '$popup-x',
  ].join('\n')), ['||pop.example^', '/earn.php?z=', '||a.example^$third-party,domain=b.c', '@@||good.example^']);
});

test('Standard works before any download; Off has no rules', () => {
  assert.match(F.rulesFor('standard', { adaway: 'ads.example.org' }), /ads\.example\.org/);
  assert.equal(F.rulesFor('off', { adaway: 'ads.example.org', easylist: '||x.y^' }), '');
  assert.ok(!F.rulesFor('standard', { easylist: '||x.y^' }).includes('x.y'), 'Standard takes only pop-ups from EasyList');
  assert.ok(F.rulesFor('strict', { easylist: '||x.y^' }).includes('x.y'));
  assert.equal(F.levelOf('nonsense'), 'standard');
  assert.equal(F.levelOf('constructor'), 'standard');
  assert.deepEqual(F.downloadsFor('off'), []);
  assert.deepEqual(F.downloadsFor('strict').filter((l) => l.id === 'easylist').length, 1);
});

test("an error page or a hotel's sign-in page never replaces a list", () => {
  assert.ok(!F.looksLikeList('<!DOCTYPE html>' + 'x'.repeat(5000)));
  assert.ok(!F.looksLikeList('Not found'));
  assert.ok(F.looksLikeList('! Title: list\n' + '||a.b^\n'.repeat(500)));
});

test('lists are a day old at most, also after the clock was wrong', () => {
  const now = 1e12;
  assert.ok(F.isStale(0, now));
  assert.ok(!F.isStale(now - 3600e3, now));
  assert.ok(F.isStale(now - 25 * 3600e3, now));
  assert.ok(F.isStale(now + 3600e3, now));
});

test('a pause covers the site and what is under it, and ends the same way', () => {
  let p = F.togglePause([], 'https://www.example.com/a');
  assert.deepEqual(p, ['example.com']);
  assert.ok(F.isPaused(p, 'https://docs.example.com/'));
  assert.ok(!F.isPaused(p, 'https://notexample.com/'));
  assert.ok(!F.isPaused(p, 'not a url'));
  p = F.togglePause(p, 'https://docs.example.com/');
  assert.deepEqual(p, []);
});

// Shaped as uBlock's: helpers of the same name in each, and safeSelf() keeping the browser's own functions.
const scriptlet = (n) => `if (typeof scriptletGlobals === 'undefined') { var scriptletGlobals = {}; };
  function safeSelf() { if (safeSelf.safe) return safeSelf.safe; return safeSelf.safe = { parse: JSON.parse }; }
  class Path {} function helper() { return ${n}; }
  (() => { const safe = safeSelf(); const before = JSON.parse; JSON.parse = (s) => { ran.push(helper()); safe.parse('0'); return before(s); }; })() // end`;

test("scriptlets keep their helpers to themselves, and out of the page", () => {
  const page = vm.createContext({ ran: [] });
  vm.runInContext(F.scriptletBundle([1, 2, 3].map(scriptlet)), page);
  assert.equal(vm.runInContext("JSON.parse('7')", page), 7);
  // Once each: a safe.parse that went through the scriptlets before it would add to these.
  assert.equal(page.ran.join(), '3,2,1');
  assert.equal(vm.runInContext('typeof helper + typeof Path + typeof safeSelf', page), 'undefinedundefinedundefined');
});

test("a scriptlet that doesn't parse, or throws, leaves the others running", () => {
  const page = vm.createContext({ ran: [] });
  vm.runInContext(F.scriptletBundle(['ran.push(1', 'throw new Error()', 'ran.push(3)']), page);
  assert.equal(page.ran.join(), '3');
  assert.equal(F.scriptletBundle([]), '');
});
