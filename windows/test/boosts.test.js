'use strict';
const test = require('node:test');
const assert = require('node:assert');
const B = require('../src/boosts');

test('a boost runs on its site and its subdomains, not on look-alikes', () => {
  const b = B.newBoost('https://www.example.com/page');
  assert.equal(b.host, 'example.com');
  assert.ok(B.matches(b, 'https://example.com/'));
  assert.ok(B.matches(b, 'https://docs.example.com/x'));
  assert.ok(!B.matches(b, 'https://notexample.com/'));
  assert.ok(!B.matches(b, 'https://example.com.evil.net/'));
});

test('a boost turned off does nothing', () => {
  const b = B.newBoost('https://example.com');
  b.enabled = false;
  assert.deepEqual(B.boostsFor([b], 'https://example.com'), []);
});

test("a boost's CSS: colours, zapped elements and its own rules", () => {
  const b = B.newBoost('https://example.com');
  assert.equal(B.cssFor(b), '');
  b.invert = true; b.hue = 40; b.zapped = ['#ads', 'div.banner']; b.css = 'body { color: red }';
  const css = B.cssFor(b);
  assert.match(css, /html \{ filter: invert\(1\) hue-rotate\(180deg\) hue-rotate\(40deg\) !important; \}/);
  assert.match(css, /img, video/);
  assert.match(css, /#ads \{ display: none !important; \}/);
  assert.match(css, /div\.banner \{ display: none !important; \}/);
  assert.ok(css.endsWith('body { color: red }'));
});
