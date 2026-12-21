'use strict';
const test = require('node:test');
const assert = require('node:assert');
const P = require('../src/permissions');

test('a page sees "granted" for what was allowed, though Chromium ends the origin with a slash', () => {
  const saved = { 'https://chat.example notifications': true, 'https://no.example notifications': false };
  assert.ok(P.isGranted(saved, 'https://chat.example/', 'notifications'));
  assert.ok(P.isGranted(saved, 'https://chat.example', 'notifications'));
  assert.ok(!P.isGranted(saved, 'https://no.example/', 'notifications'));
  assert.ok(!P.isGranted(saved, 'https://chat.example.evil/', 'notifications'));
  assert.ok(!P.isGranted(saved, 'https://chat.example/', 'geolocation'));
  assert.ok(!P.isGranted(saved, 'about:blank', 'notifications'));
});

test('allowing the microphone does not allow the camera', () => {
  const saved = { 'https://call.example media:audio': true };
  assert.ok(P.isGranted(saved, 'https://call.example/', 'media', { mediaType: 'audio' }));
  assert.ok(!P.isGranted(saved, 'https://call.example/', 'media', { mediaType: 'video' }));
  assert.equal(P.answerFor(saved, 'https://call.example/room', 'media', { mediaTypes: ['video', 'audio'] }), null);
  assert.equal(P.answerFor(saved, 'https://call.example/room', 'media', { mediaTypes: ['audio'] }), true);
});

test('allowing mailto: does not allow every other program', () => {
  const saved = { 'https://a.example openExternal:mailto': true };
  assert.equal(P.answerFor(saved, 'https://a.example/', 'openExternal', { externalURL: 'mailto:x@y.z' }), true);
  assert.equal(P.answerFor(saved, 'https://a.example/', 'openExternal', { externalURL: 'ms-settings:privacy' }), null);
});

test('the question names what is asked for', () => {
  assert.equal(P.labelOf('media', { mediaTypes: ['audio'] }), 'your microphone');
  assert.equal(P.labelOf('media', { mediaTypes: ['audio', 'video'] }), 'your camera and microphone');
  assert.equal(P.labelOf('openExternal', { externalURL: 'MAILTO:x@y.z' }), 'the app for mailto: links');
  assert.equal(P.labelOf('geolocation'), 'your location');
});
