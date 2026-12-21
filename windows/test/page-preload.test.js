'use strict';
const test = require('node:test');
const assert = require('node:assert');

// A page's WebAuthn surface, as far as page-preload.js touches it.
function fakePage() {
  const calls = [];
  class CredentialsContainer { get(o) { calls.push(['get', o]); return Promise.resolve('picked'); } create(o) { calls.push(['create', o]); return Promise.resolve('made'); } }
  const PublicKeyCredential = { isConditionalMediationAvailable: () => Promise.resolve(true), getClientCapabilities: () => Promise.resolve({ conditionalGet: true, conditionalCreate: true, passkeyPlatformAuthenticator: true }) };
  globalThis.window = { PublicKeyCredential, CredentialsContainer };
  return { calls, creds: new CredentialsContainer(), PublicKeyCredential };
}

test('sites are told conditional passkeys are not available', async () => {
  const { PublicKeyCredential } = fakePage();
  require('../src/page-preload').quietConditionalPasskeys();
  assert.equal(await PublicKeyCredential.isConditionalMediationAvailable(), false);
  const caps = await PublicKeyCredential.getClientCapabilities();
  assert.equal(caps.conditionalGet, false);
  assert.equal(caps.passkeyPlatformAuthenticator, true);
});

test('a conditional request never reaches Windows and ends when the page aborts it', async () => {
  const { calls, creds } = fakePage();
  require('../src/page-preload').quietConditionalPasskeys();
  const ac = new AbortController();
  const p = creds.get({ mediation: 'conditional', publicKey: {}, signal: ac.signal });
  ac.abort();
  await assert.rejects(p, (e) => e.name === 'AbortError');
  assert.deepEqual(calls, []);
});

test('a passkey the person asks for still goes through', async () => {
  const { calls, creds } = fakePage();
  require('../src/page-preload').quietConditionalPasskeys();
  assert.equal(await creds.get({ publicKey: {} }), 'picked');
  assert.equal(await creds.create({ publicKey: {} }), 'made');
  await assert.rejects(creds.create({ mediation: 'conditional', publicKey: {} }), (e) => e.name === 'NotAllowedError');
  assert.equal(calls.length, 2);
});

test("Google's sign-in page sees Firefox, not Chromium", () => {
  class Navigator {}
  Object.defineProperty(Navigator.prototype, 'userAgentData', { get: () => ({ brands: [{ brand: 'Chromium' }] }), configurable: true });
  globalThis.Navigator = Navigator;
  globalThis.window = { chrome: {} };
  require('../src/page-preload').lookLikeFirefox('146');
  const nav = new Navigator();
  assert.equal(nav.userAgent, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:146.0) Gecko/20100101 Firefox/146.0');
  assert.equal(nav.userAgentData, undefined);
  assert.equal(nav.vendor, '');
  assert.equal('chrome' in globalThis.window, false);
});
