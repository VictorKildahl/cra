'use strict';
// Chrome extensions: the Chrome Web Store's "Add to Chrome" button (electron-chrome-web-store),
// the chrome.tabs / windows / action APIs and the toolbar buttons (electron-chrome-extensions).
// Both MIT. Only the normal browsing session gets them; private windows stay without.

const { app, dialog, session: electronSession } = require('electron');
const path = require('path');

let ext = null;
let store = null;

async function setupExtensions(ses, hooks) {
  const { ElectronChromeExtensions } = require('electron-chrome-extensions');
  store = require('electron-chrome-web-store');
  ext = new ElectronChromeExtensions({
    license: 'MIT',
    session: ses,
    createTab: (details) => hooks.createTab(details),
    selectTab: (wc) => hooks.selectTab(wc),
    removeTab: (wc) => hooks.removeTab(wc),
    createWindow: (details) => hooks.createWindow(details),
    removeWindow: (win) => { if (!win.isDestroyed()) win.close(); },
  });
  // The sidebar shows the buttons, from the app's own session: their icons come over crx://.
  ElectronChromeExtensions.handleCRXProtocol(electronSession.defaultSession);
  ElectronChromeExtensions.handleCRXProtocol(ses);
  await store.installChromeWebStore({
    session: ses,
    extensionsPath: path.join(app.getPath('userData'), 'Extensions'),
    autoUpdate: true,
    loadExtensions: true,
    beforeInstall: async ({ localizedName, manifest, browserWindow }) => {
      const perms = [...(manifest.permissions || []), ...(manifest.host_permissions || [])].filter((p) => typeof p === 'string');
      const r = await dialog.showMessageBox(browserWindow || hooks.window(), {
        type: 'question', buttons: ['Add extension', 'Cancel'], defaultId: 0, cancelId: 1,
        message: `Add “${localizedName}” to Cra?`,
        detail: perms.length ? `It can: ${perms.slice(0, 8).join(', ')}${perms.length > 8 ? '…' : ''}` : undefined,
      });
      if (r.response === 0) setTimeout(() => hooks.changed(), 1500);
      return { action: r.response === 0 ? 'allow' : 'deny' };
    },
  });
  return ext;
}

function addTab(wc, win) { if (ext) try { ext.addTab(wc, win); } catch (e) { console.warn('addTab', e.message); } }
function selectTab(wc) { if (ext) try { ext.selectTab(wc); } catch (e) { console.warn('selectTab', e.message); } }
function menuItems(wc, params) { try { return ext ? ext.getContextMenuItems(wc, params) : []; } catch { return []; } }

function list(ses) {
  const api = ses.extensions && ses.extensions.getAllExtensions ? ses.extensions : ses;
  return api.getAllExtensions().map((e) => ({ id: e.id, name: e.name, version: e.version }));
}

async function uninstall(ses, id) {
  try {
    await store.uninstallExtension(id, { session: ses, extensionsPath: path.join(app.getPath('userData'), 'Extensions') });
  } catch {
    const api = ses.extensions && ses.extensions.removeExtension ? ses.extensions : ses;
    api.removeExtension(id);
  }
}

module.exports = { setupExtensions, addTab, selectTab, menuItems, list, uninstall };
