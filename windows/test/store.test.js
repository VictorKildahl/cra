'use strict';
const test = require('node:test');
const assert = require('node:assert');
const S = require('../src/store');
const { planFromSidebar, mergePlan } = require('../src/arc-import');

test('a Today tab pinned keeps its address; unpinned it forgets it', () => {
  const s = S.emptyState();
  const sp = S.activeSpace(s);
  const t = S.newTab('https://example.com');
  sp.today.push(t);
  assert.ok(S.togglePin(s, t.id));
  assert.equal(sp.pinned[0].id, t.id);
  assert.equal(sp.pinned[0].pinnedUrl, 'https://example.com');
  assert.ok(S.togglePin(s, t.id));
  assert.equal(sp.today[0].id, t.id);
  assert.equal(sp.today[0].pinnedUrl, undefined);
});

test('a folder never moves into itself or into Today', () => {
  const s = S.emptyState();
  const sp = S.activeSpace(s);
  const inner = S.newFolder('inner');
  const outer = S.newFolder('outer', [inner]);
  sp.pinned.push(outer);
  assert.equal(S.move(s, outer.id, { section: 'pinned', spaceId: sp.id, folderId: inner.id }), false);
  assert.equal(S.move(s, outer.id, { section: 'today', spaceId: sp.id }), false);
  assert.equal(sp.pinned[0].id, outer.id);
});

test('stale Today tabs go to the archive, the shown one stays', () => {
  const s = S.emptyState();
  const sp = S.activeSpace(s);
  const old = S.newTab('https://old.example'); old.lastActive = 0;
  const shown = S.newTab('https://shown.example'); shown.lastActive = 0;
  const fresh = S.newTab('https://fresh.example');
  sp.today.push(old, shown, fresh);
  const gone = S.archiveStale(s, Date.now(), new Set([shown.id]));
  assert.deepEqual(gone, [old.id]);
  assert.equal(s.archive[0].url, 'https://old.example');
  assert.deepEqual(sp.today.map((t) => t.id), [shown.id, fresh.id]);
});

test('typed text becomes an address or a search', () => {
  assert.equal(S.resolveInput('example.com'), 'https://example.com');
  assert.equal(S.resolveInput('localhost:3000/x'), 'http://localhost:3000/x');
  assert.equal(S.resolveInput('https://a.b/c'), 'https://a.b/c');
  assert.equal(S.resolveInput('hello world', 'duckduckgo'), 'https://duckduckgo.com/?q=hello%20world');
  assert.equal(S.resolveInput('   '), null);
});

test('the command bar finds open tabs before history', () => {
  const s = S.emptyState();
  const sp = S.activeSpace(s);
  sp.today.push(S.newTab('https://github.com/crabrowser/cra', 'Cra'));
  S.recordVisit(s, 'https://github.com/other', 'Other');
  const r = S.suggest(s, 'git');
  assert.equal(r[0].kind, 'tab');
  assert.equal(r[1].kind, 'history');
});

const arc = {
  sidebar: { containers: [
    { global: {} },
    { spaces: ['s1', { title: 'Work', customInfo: { iconType: { emoji_v2: '💼' } }, containerIDs: ['pinned', 'p1', 'unpinned', 'u1'] }],
      items: [
        'p1', { id: 'p1', childrenIds: ['t1', 'f1'], data: { itemContainer: { containerType: { spaceItems: {} } } } },
        'u1', { id: 'u1', childrenIds: ['t3', 'n1'], data: { itemContainer: { containerType: { spaceItems: {} } } } },
        't1', { id: 't1', data: { tab: { savedURL: 'https://mail.example', savedTitle: 'Mail' } } },
        'f1', { id: 'f1', title: 'Docs', childrenIds: ['t2'], data: { list: {} } },
        't2', { id: 't2', title: 'Spec', data: { tab: { savedURL: 'https://docs.example/spec', savedTitle: 'Spec doc' } } },
        't3', { id: 't3', data: { tab: { savedURL: 'https://news.example', savedTitle: 'News' } } },
        'n1', { id: 'n1', data: { tab: { savedURL: 'arc://notes/1', savedTitle: 'Note' } } },
        'top', { id: 'top', childrenIds: ['fav'], data: { itemContainer: { containerType: { topApps: { _0: { default: true } } } } } },
        'fav', { id: 'fav', data: { tab: { savedURL: 'https://cal.example', savedTitle: 'Calendar' } } },
      ] },
  ] },
};

test("Arc's sidebar comes over as spaces, folders and favorites", () => {
  const plan = planFromSidebar(JSON.stringify(arc));
  assert.equal(plan.spaces.length, 1);
  const sp = plan.spaces[0];
  assert.equal(sp.title, 'Work');
  assert.equal(sp.emoji, '💼');
  assert.equal(sp.pinned[0].url, 'https://mail.example');
  assert.equal(sp.pinned[1].type, 'folder');
  assert.equal(sp.pinned[1].children[0].customTitle, 'Spec');
  assert.equal(sp.pinned[1].children[0].title, 'Spec doc');
  assert.deepEqual(sp.today.map((t) => t.url), ['https://news.example']);
  assert.equal(plan.skipped, 1);
  assert.equal(plan.favorites[0].url, 'https://cal.example');
});

test('importing twice adds nothing the second time', () => {
  const s = S.emptyState();
  const first = mergePlan(s, planFromSidebar(arc));
  assert.ok(first > 0);
  assert.equal(s.spaces.length, 1);
  assert.equal(s.spaces[0].title, 'Work');
  assert.equal(mergePlan(s, planFromSidebar(arc)), 0);
});
