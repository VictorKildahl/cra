'use strict';
// The bridge for Cra's own pages (sidebar, command bar, Peek bar, Boost editor, Easels).
// Web pages never get it: tabs load it only for cra:// pages, and main.js checks the sender.
const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('cra', {
  cmd: (name, ...args) => ipcRenderer.invoke('cra:cmd', name, ...args),
  on: (channel, fn) => {
    const ok = ['state', 'commandbar', 'rename', 'toast', 'find', 'panel', 'little', 'peek', 'boost', 'easel'];
    if (!ok.includes(channel)) return;
    ipcRenderer.on('cra:' + channel, (_e, payload) => fn(payload));
  },
  platform: process.platform,
});

// The sidebar (not sandboxed, see main.js) shows the extensions' toolbar buttons.
if (/\/ui\/index\.html$/.test(location.pathname)) {
  try { require('electron-chrome-extensions/browser-action').injectBrowserAction(); } catch (e) { console.warn('extension buttons:', e.message); }
}
