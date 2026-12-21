'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { read, write, backupOf } = require('../src/datafile');

function folder(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cra-data-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return path.join(dir, 'sidebar.json');
}

test('a first launch has nothing to read and nothing wrong', (t) => {
  assert.deepEqual(read(folder(t)), { raw: null, problem: null });
});

test('what is written comes back, and leaves no temporary file', (t) => {
  const f = folder(t);
  write(f, { spaces: [{ title: 'Work' }] });
  assert.equal(read(f).raw.spaces[0].title, 'Work');
  assert.ok(!fs.existsSync(f + '.tmp'));
});

test('a damaged file is kept, and the last good one comes back', (t) => {
  const f = folder(t);
  write(f, { spaces: [{ title: 'Work' }] });
  read(f); // a launch that went well
  fs.writeFileSync(f, '{"spaces":[{"title":"Work, and mo');
  const { raw, problem } = read(f, 42);
  assert.equal(raw.spaces[0].title, 'Work');
  assert.ok(problem.restored);
  assert.match(fs.readFileSync(problem.kept, 'utf8'), /and mo/);
  assert.equal(JSON.parse(fs.readFileSync(backupOf(f), 'utf8')).spaces[0].title, 'Work', 'the good copy is not replaced by the bad one');
});

test('a damaged file without an earlier copy is still kept', (t) => {
  const f = folder(t);
  for (const bad of ['', 'null', '[]', '{"spaces"']) {
    fs.writeFileSync(f, bad);
    const { raw, problem } = read(f, 7);
    assert.equal(raw, null);
    assert.equal(problem.restored, false);
    assert.equal(fs.readFileSync(problem.kept, 'utf8'), bad);
  }
});
