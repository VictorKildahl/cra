'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { chordOf, SHORTCUTS } = require('../src/shortcuts');

const ctrl = (code, key, more = {}) => chordOf({ code, key, control: true, ...more });
const action = (...a) => SHORTCUTS[ctrl(...a)];

test('on AZERTY, Ctrl+A and Ctrl+Z are left to the page, and Ctrl+W closes the tab', () => {
  assert.equal(ctrl('KeyQ', 'a'), 'Ctrl+A');
  assert.equal(action('KeyQ', 'a'), undefined, 'Ctrl+A quit Cra');
  assert.equal(action('KeyW', 'z'), undefined, 'Ctrl+Z closed the tab');
  assert.equal(action('KeyZ', 'w'), 'closeActive');
  assert.equal(action('KeyA', 'q'), 'quit');
  assert.equal(action('KeyM', ','), 'settings');
});

test('the number row works with and without the digits on it', () => {
  assert.equal(action('Digit1', '&'), 'space:0');
  assert.equal(action('Digit1', '1'), 'space:0');
  assert.equal(action('Digit2', 'é'), 'space:1');
  assert.equal(action('Digit2', '2', { shift: true }), 'captureToEasel');
  assert.equal(action('Numpad3', '3'), 'space:2');
});

test('a character typed with AltGr is not a shortcut', () => {
  assert.equal(chordOf({ code: 'KeyE', key: '€', control: true, alt: true }), null);
  assert.equal(chordOf({ code: 'KeyN', key: 'ń', control: true, alt: true }), null);
  assert.equal(chordOf({ code: 'KeyN', key: 'n', control: true, alt: true, modifiers: ['altgr'] }), null);
  assert.equal(SHORTCUTS[chordOf({ code: 'KeyN', key: 'n', control: true, alt: true })], 'littleWindow');
  assert.equal(SHORTCUTS[chordOf({ code: 'ArrowRight', key: 'ArrowRight', control: true, alt: true })], 'nextSpace');
});

test('QWERTY keeps its keys, shifted signs included', () => {
  assert.equal(action('KeyT', 't'), 'newTab');
  assert.equal(action('KeyT', 'T', { shift: true }), 'reopenClosed');
  assert.equal(action('Equal', '+', { shift: true }), 'splitView');
  assert.equal(action('Equal', '='), 'zoomIn');
  assert.equal(action('Minus', '-'), 'zoomOut');
  assert.equal(action('BracketLeft', '['), 'back');
});

test('a layout without Latin letters goes by position', () => {
  assert.equal(action('KeyT', 'е'), 'newTab');
  assert.equal(action('KeyW', 'ц'), 'closeActive');
  assert.equal(action('KeyT', ''), 'newTab');
});

test('typing is never a chord', () => {
  assert.equal(chordOf({ code: 'KeyA', key: 'a' }), null);
  assert.equal(chordOf({ code: 'KeyA', key: 'A', shift: true }), null);
  assert.equal(chordOf({ code: 'F5', key: 'F5' }), 'F5');
  assert.equal(ctrl('BracketLeft', 'ü'), null);
});
