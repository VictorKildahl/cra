'use strict';
// Updates for the installed app (Cra-…-Setup.exe), with electron-updater (MIT): checks at launch
// and every four hours, downloads in the background, and asks to restart once it's ready.
// The portable exe can't replace itself, so it only says a new version exists.

const { app } = require('electron');
const fs = require('fs');
const path = require('path');

let notify = () => {};
let updater = null;
let lastStatus = { state: 'idle' };

function isPortable() { return !!process.env.PORTABLE_EXECUTABLE_DIR; }

function setStatus(s) { lastStatus = s; notify(s); }

function startUpdater(onStatus) {
  notify = onStatus;
  if (!app.isPackaged || process.platform !== 'win32') { setStatus({ state: 'dev' }); return; }
  // A build made without a feed (npm run dist:test) stays as it is.
  if (!fs.existsSync(path.join(process.resourcesPath, 'app-update.yml'))) { setStatus({ state: 'off' }); return; }
  try { ({ autoUpdater: updater } = require('electron-updater')); } catch (e) { setStatus({ state: 'error', message: e.message }); return; }
  updater.autoDownload = !isPortable();
  updater.autoInstallOnAppQuit = true;
  updater.logger = null;
  updater.on('checking-for-update', () => setStatus({ state: 'checking' }));
  updater.on('update-not-available', () => setStatus({ state: 'current', version: app.getVersion() }));
  updater.on('update-available', (i) => setStatus({ state: isPortable() ? 'available-portable' : 'downloading', version: i.version }));
  updater.on('download-progress', (p) => setStatus({ state: 'downloading', percent: Math.round(p.percent) }));
  updater.on('update-downloaded', (i) => setStatus({ state: 'ready', version: i.version }));
  updater.on('error', (e) => setStatus({ state: 'error', message: String((e && e.message) || e).split('\n')[0] }));
  check();
  setInterval(check, 4 * 3600 * 1000);
}

function check() { if (updater) updater.checkForUpdates().catch(() => {}); }
function installNow() { if (updater && lastStatus.state === 'ready') updater.quitAndInstall(true, true); } // silent: the wizard is for the first install
function status() { return { ...lastStatus, portable: isPortable(), version: app.getVersion() }; }

module.exports = { startUpdater, check, installNow, status };
