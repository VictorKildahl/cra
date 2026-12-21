'use strict';
const test = require('node:test');
const assert = require('node:assert');
const g = require('../src/google-signin');

test("Google's sign-in hosts, and only those, count as sign-in pages", () => {
  assert.ok(g.isGoogleSignIn('https://accounts.google.com/v3/signin/identifier?x=1'));
  assert.ok(g.isGoogleSignIn('https://accounts.youtube.com/accounts/SetSID'));
  assert.ok(!g.isGoogleSignIn('https://mail.google.com/'));
  assert.ok(!g.isGoogleSignIn('https://accounts.google.com.evil.example/'));
  assert.ok(!g.isGoogleSignIn('not a url'));
});

test('sign-in requests go out as Firefox, without Chromium client hints', () => {
  const h = g.headersFor({ 'User-Agent': 'Chrome', 'sec-ch-ua': '"Chromium"', 'Sec-CH-UA-Platform': '"Windows"', Accept: '*/*' });
  assert.equal(h['User-Agent'], g.FIREFOX_UA);
  assert.match(g.FIREFOX_UA, /Firefox\/\d+\.0$/);
  assert.equal(h['sec-ch-ua'], undefined);
  assert.equal(h['Sec-CH-UA-Platform'], undefined);
  assert.equal(h.Accept, '*/*');
});
