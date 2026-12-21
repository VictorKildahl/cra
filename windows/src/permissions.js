'use strict';
// What a site may use, remembered per site as "<origin> <kind>": true or false.
// Pure, so test/permissions.test.js runs it under Node; main.js asks the person.

const LABEL = {
  media: 'your camera or microphone', geolocation: 'your location', notifications: 'notifications', midi: 'MIDI devices',
  midiSysex: 'MIDI devices', 'clipboard-read': 'your clipboard', 'display-capture': 'your screen', hid: 'HID devices',
  serial: 'serial ports', usb: 'USB devices', idleDetection: 'idle detection', 'storage-access': 'cookies on other sites',
  'top-level-storage-access': 'cookies on other sites',
};
const ALWAYS = new Set(['fullscreen', 'clipboard-sanitized-write', 'pointerLock', 'keyboardLock', 'speaker-selection', 'window-management']);

function originOf(url) {
  try { const o = new URL(url).origin; return o === 'null' ? null : o; } catch { return null; }
}
const schemeOf = (url) => (/^([a-z][a-z0-9+.-]*):/i.exec(url || '') || [])[1]?.toLowerCase() || 'unknown';

// What is remembered: a camera is not a microphone, and an app for mailto: is not every app.
function kindOf(permission, details = {}) {
  if (permission === 'media' && details.mediaTypes && details.mediaTypes.length) return 'media:' + [...details.mediaTypes].sort().join(',');
  if (permission === 'openExternal') return 'openExternal:' + schemeOf(details.externalURL);
  return permission;
}

function labelOf(permission, details = {}) {
  if (permission === 'openExternal') return `the app for ${schemeOf(details.externalURL)}: links`;
  const types = (permission === 'media' && details.mediaTypes) || [];
  if (types.includes('video')) return types.includes('audio') ? 'your camera and microphone' : 'your camera';
  if (types.includes('audio')) return 'your microphone';
  return LABEL[permission] || permission;
}

// The earlier answer for this request: true, false, or null when nobody was asked yet.
function answerFor(saved, url, permission, details) {
  const v = (saved || {})[`${originOf(url)} ${kindOf(permission, details)}`];
  return typeof v === 'boolean' ? v : null;
}

// Whether a page that only looks (Notification.permission, permissions.query) sees "granted".
// Chromium hands the origin over with a slash at the end.
function isGranted(saved, url, permission, details = {}) {
  const origin = originOf(url);
  if (!origin) return false;
  const all = saved || {};
  if (permission !== 'media') return all[`${origin} ${kindOf(permission, details)}`] === true;
  const wants = details.mediaType === 'audio' || details.mediaType === 'video' ? details.mediaType : null;
  return Object.keys(all).some((k) => all[k] === true && k.startsWith(`${origin} media:`) && (!wants || k.slice(origin.length + 7).split(',').includes(wants)));
}

module.exports = { ALWAYS, originOf, schemeOf, kindOf, labelOf, answerFor, isGranted };
