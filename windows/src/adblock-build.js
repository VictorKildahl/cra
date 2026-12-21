'use strict';
// Turns filter lists into engines, in a worker: Strict is about 10 MB of rules, and parsing them
// where the window lives would freeze it.
const { parentPort, workerData } = require('worker_threads');
const fs = require('fs');
const path = require('path');
const { FiltersEngine } = require('@ghostery/adblocker');
const { rulesFor, popupRules, POPUPS } = require('./filter-lists');

function build({ level, files, resources }) {
  const texts = {};
  for (const [id, file] of Object.entries(files)) { try { texts[id] = fs.readFileSync(file, 'utf8'); } catch { /* not downloaded yet */ } }
  const engine = FiltersEngine.parse(rulesFor(level, texts), { loadPreprocessors: true });
  // Lists carry blocks for one browser only (!#if env_chromium).
  engine.updateEnv(new Map([['env_chromium', true], ['ext_ublock', true]]));
  if (resources) engine.updateResources(fs.readFileSync(resources, 'utf8'), path.basename(resources));
  const popups = FiltersEngine.parse(popupRules(texts[POPUPS.id]).join('\n'), { loadCosmeticFilters: false });
  const { networkFilters, cosmeticFilters } = engine.getFilters();
  return { engine: engine.serialize(), popups: popups.serialize(), rules: networkFilters.length + cosmeticFilters.length };
}

if (parentPort) parentPort.postMessage(build(workerData));
module.exports = { build };
