const test = require('node:test');
const assert = require('node:assert');
const { EMOJIS, findEmojis } = require('../ui/emoji.js');

test('findEmojis: empty query gives every emoji, words narrow it', () => {
  assert.strictEqual(findEmojis('').length, EMOJIS.length);
  assert.deepStrictEqual(findEmojis('house'), ['🏠', '🏡']);
  assert.ok(findEmojis('hea bl').includes('💙'));
  assert.deepStrictEqual(findEmojis('zzzz'), []);
});

test('findEmojis: a typed emoji is offered as it is', () => {
  assert.deepStrictEqual(findEmojis('🦀'), ['🦀']);
  assert.deepStrictEqual(findEmojis(' 👨‍💻 '), ['👨‍💻']);
});

test('EMOJIS: no duplicates', () => {
  const all = EMOJIS.map((e) => e[0]);
  assert.strictEqual(new Set(all).size, all.length);
});
