'use strict';
// Reads and writes sidebar.json so that a crash, a power cut or a full disk never costs
// someone their spaces: a file that can't be read is set aside, never overwritten, and the
// last one that opened comes back in its place.

const fs = require('fs');

const backupOf = (file) => file.replace(/\.json$/, '') + '.backup.json';

function parse(file) {
  const raw = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) throw new Error('not a sidebar');
  return raw;
}

// { raw, problem }: raw is null on a first launch; problem says what happened to a broken file.
function read(file, now = Date.now()) {
  if (!fs.existsSync(file)) return { raw: null, problem: null };
  try {
    const raw = parse(file);
    fs.copyFileSync(file, backupOf(file));
    return { raw, problem: null };
  } catch (e) {
    const kept = file.replace(/\.json$/, '') + `.broken-${now}.json`;
    try { fs.copyFileSync(file, kept); } catch { return { raw: null, problem: { kept: null, restored: false, message: e.message } }; }
    let raw = null;
    try { raw = parse(backupOf(file)); } catch { /* no earlier copy */ }
    return { raw, problem: { kept, restored: !!raw, message: e.message } };
  }
}

// Written beside the file, flushed to the disk, then swapped in.
function write(file, value) {
  const tmp = file + '.tmp';
  const fd = fs.openSync(tmp, 'w');
  try { fs.writeFileSync(fd, JSON.stringify(value)); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
  fs.renameSync(tmp, file);
}

module.exports = { read, write, backupOf };
