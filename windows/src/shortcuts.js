'use strict';
// Arc for Windows' keys (⌘ becomes Ctrl). Matched in before-input-event, so they work while a
// page has focus, without a menu bar.

const PUNCTUATION = new Set(['=', '-', '[', ']', ',', '.', '/', '`']);
const UNSHIFTED = { '+': '=', _: '-', '{': '[', '}': ']', '<': ',', '>': '.', '?': '/', '~': '`' };
const NAMED = /^(Arrow(Left|Right|Up|Down)|Tab|Escape|Enter|F\d{1,2}|Backspace|Delete|Home|End|PageUp|PageDown)$/;
const BY_POSITION = {
  Equal: '=', Minus: '-', BracketLeft: '[', BracketRight: ']', Comma: ',', Period: '.', Slash: '/', Backquote: '`',
};

// The letter a key types names it, not where it sits: on AZERTY the key QWERTY calls Q types A,
// so by position Ctrl+A (select all) quit Cra and Ctrl+Z (undo) closed the tab.
function keyOf({ code = '', key = '' }) {
  if (NAMED.test(code)) return code;
  // Digits go by position: AZERTY's number row types them only with Shift.
  if (/^(Digit|Numpad)\d$/.test(code)) return code.slice(-1);
  if (code === 'NumpadAdd') return '=';
  if (code === 'NumpadSubtract') return '-';
  if (/^[a-z]$/i.test(key)) return key.toUpperCase();
  const mark = UNSHIFTED[key] || key;
  if (PUNCTUATION.has(mark)) return mark;
  // A layout without Latin letters (Russian, Greek) has only positions to go by, as in Chrome.
  const known = key && key !== 'Unidentified' && !(/^\p{L}$/u.test(key) && !/^\p{Script=Latin}$/u.test(key));
  if (known) return null;
  if (/^Key[A-Z]$/.test(code)) return code.slice(3);
  return BY_POSITION[code] || null;
}

// AltGr types a character (€ on AZERTY, ń on Polish), and Windows reports it as Ctrl+Alt.
function typesWithAltGr(input) {
  if (!input.control || !input.alt || NAMED.test(input.code || '')) return false;
  return (input.modifiers || []).includes('altgr') || (String(input.key || '').length === 1 && !/^[\w]$/.test(input.key));
}

// "Ctrl+Shift+T" from an Electron input event; null for a key alone that is not a function key.
function chordOf(input) {
  if (typesWithAltGr(input)) return null;
  const key = keyOf(input);
  if (!key) return null;
  const mods = [];
  if (input.control || input.meta) mods.push('Ctrl');
  if (input.alt) mods.push('Alt');
  if (input.shift) mods.push('Shift');
  if (!mods.length && !/^(F\d{1,2}|Escape)$/.test(key)) return null;
  if (mods.length === 1 && mods[0] === 'Shift' && !/^F\d/.test(key)) return null;
  return [...mods, key].join('+');
}

const SHORTCUTS = {
  'Ctrl+T': 'newTab',
  'Ctrl+L': 'editUrl',
  'Ctrl+W': 'closeActive',
  'Ctrl+Shift+T': 'reopenClosed',
  'Ctrl+S': 'toggleSidebar',
  'Ctrl+D': 'togglePin',
  'Ctrl+Shift+C': 'copyUrl',
  'Ctrl+R': 'reload',
  F5: 'reload',
  'Ctrl+Shift+R': 'hardReload',
  'Ctrl+F5': 'hardReload',
  'Alt+ArrowLeft': 'back',
  'Alt+ArrowRight': 'forward',
  'Ctrl+[': 'back',
  'Ctrl+]': 'forward',
  'Ctrl+Tab': 'nextTab',
  'Ctrl+Shift+Tab': 'prevTab',
  'Ctrl+Alt+ArrowDown': 'nextTab',
  'Ctrl+Alt+ArrowUp': 'prevTab',
  'Ctrl+Alt+ArrowRight': 'nextSpace',
  'Ctrl+Alt+ArrowLeft': 'prevSpace',
  'Ctrl+Shift+=': 'splitView',
  'Ctrl+F': 'find',
  'Ctrl+Alt+N': 'littleWindow',
  'Ctrl+N': 'littleWindow',
  'Ctrl+Shift+N': 'privateWindow',
  'Ctrl+=': 'zoomIn',
  'Ctrl+-': 'zoomOut',
  'Ctrl+0': 'zoomReset',
  'Ctrl+P': 'print',
  F11: 'fullscreen',
  F12: 'devtools',
  'Ctrl+Shift+I': 'devtools',
  'Ctrl+Alt+I': 'devtools',
  'Ctrl+,': 'settings',
  'Ctrl+Shift+L': 'library',
  'Ctrl+Shift+M': 'toggleMute',
  'Ctrl+Q': 'quit',
  'Ctrl+Shift+2': 'captureToEasel',
  'Ctrl+Shift+B': 'editBoost',
  'Ctrl+Shift+E': 'newEasel',
};
for (let i = 1; i <= 9; i++) { SHORTCUTS[`Ctrl+${i}`] = `space:${i - 1}`; SHORTCUTS[`Alt+${i}`] = `fav:${i - 1}`; }

module.exports = { chordOf, SHORTCUTS };
