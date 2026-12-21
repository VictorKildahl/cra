'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { destination, staysInTab, addressIn } = require('../src/links');

const web = 'https://site.example/page';

test('a web page opens web pages, and asks before another program', () => {
  assert.equal(destination(web, 'https://other.example/'), 'tab');
  assert.equal(destination(web, 'about:blank'), 'tab');
  assert.equal(destination(web, 'mailto:a@b.c'), 'app');
  assert.equal(destination(web, 'zoommtg://join'), 'app');
});

test("a web page can't open a file, a script or Cra's own pages", () => {
  for (const u of ['file:///C:/Users/', 'cra://easel/1', 'CRA://ui/app.js', 'javascript:alert(1)', 'data:text/html,x', 'chrome://gpu', 'chrome-extension://abc/x.html', '', null]) {
    assert.equal(destination(web, u), 'no', String(u));
  }
});

test('a file opens files, an extension its own pages, an Easel Easels', () => {
  assert.equal(destination('file:///C:/a.html', 'file:///C:/b.html'), 'tab');
  assert.equal(destination('chrome-extension://abc/a.html', 'chrome-extension://abc/b.html'), 'tab');
  assert.equal(destination('cra://easel/1', 'cra://easel/2'), 'tab');
});

test('an address typed over an Easel gets a tab of its own', () => {
  assert.ok(staysInTab(web, 'https://other.example'));
  assert.ok(!staysInTab('cra://easel/1', web));
  assert.ok(!staysInTab(web, 'cra://easel/1'));
});

test('Windows starts Cra with a link or with the path of a page', () => {
  assert.equal(addressIn(['Cra.exe', '--', 'https://a.example/?q=1']), 'https://a.example/?q=1');
  assert.equal(addressIn(['Cra.exe', '--allow-file-access', 'C:\\Mes pages\\été #1.html']), 'file:///C:/Mes%20pages/%C3%A9t%C3%A9%20%231.html');
  assert.equal(addressIn(['electron.exe', 'C:\\dev\\cra\\windows']), undefined);
  assert.equal(addressIn(['https://not-an-argument.example']), undefined);
  assert.equal(addressIn(['Cra.exe', 'javascript:alert(1)', 'cra://easel/1']), undefined);
});
