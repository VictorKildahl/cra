'use strict';
// Arc for Windows' keys (⌘ becomes Ctrl). Matched in before-input-event, so they work while a
// page has focus, without a menu bar.

const CODE_KEYS = {
  Equal: '=', Minus: '-', BracketLeft: '[', BracketRight: ']', Comma: ',', Period: '.', Slash: '/', Backquote: '`',
  NumpadAdd: '=', NumpadSubtract: '-',
};

// "Ctrl+Shift+T" from an Electron input event; null for a key alone that is not a function key.
function chordOf(input) {
  const code = input.code || '';
  let key;
  if (/^Key[A-Z]$/.test(code)) key = code.slice(3);
  else if (/^Digit\d$/.test(code)) key = code.slice(5);
  else if (/^Numpad\d$/.test(code)) key = code.slice(6);
  else if (CODE_KEYS[code]) key = CODE_KEYS[code];
  else if (/^(Arrow(Left|Right|Up|Down)|Tab|Escape|Enter|F\d{1,2}|Backspace|Delete|Home|End|PageUp|PageDown)$/.test(code)) key = code;
  else return null;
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
